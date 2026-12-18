# =============================================================================
# 05_proxies.R
# Identificación de variables proxy del costo (sección 4.3). Para cada
# candidata se muestra evidencia de tres tipos:
#   1. Relación exacta: ¿VAL_TOT se reconstruye sumando columnas? ¿US_TOT es
#      VAL_TOT en otra moneda?
#   2. Correlación con VAL_TOT.
#   3. Modelo con y sin la variable (LightGBM) y su peso en SHAP.
# Las decisiones se resumen en outputs/tablas/proxies_decision.csv.
# =============================================================================

source("R/00_configuracion.R")
message("== 05 Variables proxy ==")

base <- arrow::read_parquet(file.path(DIR_PROCESADOS, "base_modelo.parquet"))
y <- base$VAL_TOT
v0 <- function(v) if (v %in% names(base)) coalesce(base[[v]], 0) else rep(0, nrow(base))

# ---- 1. Relaciones exactas ------------------------------------------------------
historicos <- c("VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
                "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC")
suma_hist <- Reduce(`+`, lapply(historicos, v0))
complementos <- v0("VAL_SH_FED") + v0("VAL_SP_FED") + v0("VAL_SH_GES") + v0("VAL_SP_GES")

formulas <- list(
  "VAL_SH + VAL_SP" = v0("VAL_SH") + v0("VAL_SP"),
  "VAL_SH + VAL_SP + VAL_UTI" = v0("VAL_SH") + v0("VAL_SP") + v0("VAL_UTI"),
  "VAL_SH + VAL_SP + históricos (SADT, RN, ACOMP, ORTP, SANGUE...)" = v0("VAL_SH") + v0("VAL_SP") + suma_hist,
  "VAL_SH + VAL_SP + complementos (FED y GES)" = v0("VAL_SH") + v0("VAL_SP") + complementos,
  "VAL_SH + VAL_SP + VAL_UTI + complementos" = v0("VAL_SH") + v0("VAL_SP") + v0("VAL_UTI") + complementos
)

relaciones <- imap(formulas, function(f, nombre) {
  dif <- abs(y - f)
  tibble(formula = nombre,
         pct_exacta = 100 * mean(dif <= 0.01),
         pct_dentro_1pct = 100 * mean(dif <= 0.01 * y),
         mediana_dif_abs = median(dif),
         max_dif_abs = max(dif))
}) |>
  bind_rows() |>
  arrange(desc(pct_exacta))
guardar_tab(relaciones, "proxies_relaciones_exactas")

# US_TOT: si es una conversión de moneda, VAL_TOT / US_TOT es constante dentro
# de cada mes de competencia (la tasa de cambio usada).
tasa_cambio <- base |>
  filter(!is.na(US_TOT), US_TOT > 0) |>
  mutate(tasa = VAL_TOT / US_TOT) |>
  group_by(anio_cmpt, mes_cmpt) |>
  summarise(n = n(), tasa_media = mean(tasa),
            cv_pct = 100 * sd(tasa) / mean(tasa), .groups = "drop")
guardar_tab(tasa_cambio, "proxies_us_tot_tasa")

# ---- 2. Correlaciones ---------------------------------------------------------------
candidatas <- intersect(c(PROXIES_COSTO, CANTIDADES_FACTURADAS, "estancia_dias", "dias_uci"),
                        names(base))
correlaciones <- map(candidatas, function(v) {
  x <- base[[v]]
  ok <- !is.na(x)
  varia <- sum(ok) > 2 && isTRUE(sd(x[ok]) > 0)
  tibble(variable = v,
         pct_distinto_de_cero = 100 * mean(x[ok] != 0),
         pearson = if (varia) cor(x[ok], y[ok]) else NA_real_,
         spearman = if (varia) cor(x[ok], y[ok], method = "spearman") else NA_real_)
}) |>
  bind_rows() |>
  arrange(desc(abs(pearson)))
guardar_tab(correlaciones, "proxies_correlaciones")

p_cor <- correlaciones |>
  filter(!is.na(pearson)) |>
  mutate(tipo = case_when(variable %in% PROXIES_COSTO ~ "Valor monetario",
                          variable %in% CANTIDADES_FACTURADAS ~ "Cantidad facturada",
                          TRUE ~ "Uso de recursos (se conserva)"),
         variable = fct_reorder(variable, pearson)) |>
  ggplot(aes(pearson, variable, fill = tipo)) +
  geom_col() +
  geom_vline(xintercept = 0, linewidth = 0.3) +
  labs(title = "Correlación de Pearson con VAL_TOT",
       x = "Correlación", y = NULL, fill = NULL) +
  tema_taller()
guardar_fig(p_cor, "proxies_correlaciones", ancho = 8, alto = 5)

# ---- 3. Modelos con y sin las variables ---------------------------------------------
idx_test <- particion_test(nrow(base))
train <- base[-idx_test, ]
test  <- base[idx_test, ]
set.seed(SEMILLA)
idx_val <- sample.int(nrow(train), round(0.15 * nrow(train)))

escenarios <- list(
  "A. Final + proxies monetarios" = c(FEATURES_ALTA, PROXIES_COSTO),
  "B. Final + cantidades facturadas" = c(FEATURES_ALTA, CANTIDADES_FACTURADAS),
  "C. Final (sin proxies)" = FEATURES_ALTA,
  "D. Final sin procedimiento realizado" = setdiff(FEATURES_ALTA, VARS_PROCEDIMIENTO)
)

ajustes <- imap(escenarios, function(feats, nombre) {
  message("   escenario ", nombre)
  feats <- features_utiles(train, feats)
  ptr <- preparar_lgb(train[-idx_val, ], feats, CATEGORICAS)
  pva <- preparar_lgb(train[idx_val, ], feats, CATEGORICAS, ptr$niveles)
  pte <- preparar_lgb(test, feats, CATEGORICAS, ptr$niveles)
  fit <- ajustar_lgb(ptr$X, train$VAL_TOT[-idx_val], ptr$categoricas, PARAMS_LGB_BASE,
                     Xva = pva$X, yva = train$VAL_TOT[idx_val])
  pred <- predecir_lgb(fit, pte$X)
  list(tabla = tibble(escenario = nombre, n_variables = length(feats),
                      WAPE = wape(test$VAL_TOT, pred), R2 = r2(test$VAL_TOT, pred)),
       fit = fit, X_test = pte$X)
})
comparacion <- map(ajustes, "tabla") |> bind_rows()
guardar_tab(comparacion, "proxies_comparacion_modelos")

# Peso SHAP de los proxies en el escenario A (muestra de 2.000 internaciones de prueba).
set.seed(SEMILLA)
filas <- sample.int(nrow(ajustes[[1]]$X_test), min(2000, nrow(ajustes[[1]]$X_test)))
shp_a <- shapviz::shapviz(ajustes[[1]]$fit, X_pred = ajustes[[1]]$X_test[filas, , drop = FALSE])
imp_a <- colMeans(abs(shapviz::get_shap_values(shp_a)))
imp_a <- tibble(variable = names(imp_a), media_abs_shap = unname(imp_a)) |>
  mutate(es_proxy = variable %in% PROXIES_COSTO,
         pct_importancia = 100 * media_abs_shap / sum(media_abs_shap)) |>
  arrange(desc(media_abs_shap))
guardar_tab(imp_a, "proxies_shap_escenario_A")

p_shap_a <- shapviz::sv_importance(shp_a, kind = "bar", max_display = 12) +
  labs(title = "Escenario A: importancia SHAP cuando se dejan los proxies",
       x = "Media de |SHAP| (R$)") +
  tema_taller()
guardar_fig(p_shap_a, "proxies_shap_escenario_A", ancho = 8, alto = 5)

# ---- 4. Decisión ------------------------------------------------------------------------------
decision <- tibble::tribble(
  ~variables, ~que_es, ~evidencia, ~decision,
  "VAL_SH, VAL_SP", "Valor de servicios hospitalarios y profesionales",
  "Su suma reproduce VAL_TOT (tabla de relaciones exactas)", "Eliminar",
  "VAL_UTI, VAL_UCI", "Valor pagado por la UCI", "Es una parte del costo, en reales", "Eliminar",
  "US_TOT", "VAL_TOT en dólares", "VAL_TOT / US_TOT es casi constante en cada mes (tasa de cambio)", "Eliminar",
  "VAL_SH_FED, VAL_SP_FED, VAL_SH_GES, VAL_SP_GES", "Complementos federales y del gestor",
  "Son valores en reales que se suman al pago", "Eliminar",
  "VAL_SADT ... VAL_PED1AC, TOT_PT_SP", "Componentes históricos descontinuados",
  "Vacíos o en cero; si tuvieran dato, serían partes del costo", "Eliminar",
  "QT_DIARIAS, DIAR_ACOM", "Diarias cobradas (paciente y acompañante)",
  "Registran lo facturado; la estancia real ya está en estancia_dias", "Eliminar",
  "PROC_REA y derivadas (COMPLEX, FINANC, FAEC_TP)", "Procedimiento realizado",
  "No contiene dinero; define la tarifa, por eso pesa mucho (escenario D)", "Conservar",
  "estancia_dias, dias_uci, dias_ui", "Uso de recursos durante la internación",
  "Correlación alta pero no reproducen el valor; son características de la internación", "Conservar",
  "Tarifa SIGTAP del procedimiento", "Precio oficial del procedimiento",
  "Unirla reconstruiría el costo; solo se usa el nombre del procedimiento", "No incorporar"
)
guardar_tab(decision, "proxies_decision")

guardar_resumen(list(
  relaciones = relaciones,
  formula_exacta = relaciones$formula[1],
  pct_formula_exacta = relaciones$pct_exacta[1],
  tasa_cv_max = if (nrow(tasa_cambio) > 0) max(tasa_cambio$cv_pct, na.rm = TRUE) else NA_real_,
  cor_val_sh = correlaciones$pearson[correlaciones$variable == "VAL_SH"],
  cor_us_tot = correlaciones$pearson[correlaciones$variable == "US_TOT"],
  comparacion = comparacion,
  pct_shap_proxies_A = sum(imp_a$pct_importancia[imp_a$es_proxy]),
  top_shap_A = head(imp_a$variable, 3)
), "proxies")

message("Proxies: listo.")
