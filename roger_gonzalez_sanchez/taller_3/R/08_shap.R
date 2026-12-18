# =============================================================================
# 08_shap.R
# Interpretación del modelo final (LightGBM) con valores SHAP (sección 4.6).
#   - Importancia global (barras) y beeswarm.
#   - Gráficos de dependencia de las variables numéricas más relevantes.
#   - Explicación individual (waterfall) de una internación de costo alto y una
#     de costo bajo.
# Los SHAP de LightGBM se calculan con TreeSHAP exacto (predict type = "contrib").
# Como el modelo predice VAL_TOT en reales, cada valor SHAP está en R$: cuánto
# sube o baja la predicción de esa internación respecto al costo base.
# =============================================================================

source("R/00_configuracion.R")
message("== 08 SHAP ==")

base <- arrow::read_parquet(file.path(DIR_PROCESADOS, "base_modelo.parquet"))
particion <- readRDS(file.path(DIR_MODELOS, "particion.rds"))
meta <- readRDS(file.path(DIR_MODELOS, "lgbm_meta.rds"))
modelo <- lightgbm::lgb.load(file.path(DIR_MODELOS, "lgbm_final.txt"))

test <- base[particion$idx_test, ]
stopifnot(identical(test$N_AIH, particion$N_AIH_test))

# Muestra de 5.000 internaciones de prueba (suficiente para los gráficos).
set.seed(SEMILLA)
filas <- sort(sample.int(nrow(test), min(5000, nrow(test))))
muestra <- test[filas, ]

X_pred <- preparar_lgb(muestra, meta$features, meta$categoricas, niveles = meta$niveles)$X

# Versión legible para los gráficos: mismas columnas, con etiquetas.
X_ver <- as.data.frame(muestra[, meta$features, drop = FALSE])
for (v in meta$categoricas) X_ver[[v]] <- factor(as.character(X_ver[[v]]))
if ("proc_rea" %in% names(X_ver)) X_ver$proc_rea <- factor(muestra$proc_rea_etiqueta)
if ("proc_solic" %in% names(X_ver)) X_ver$proc_solic <- factor(muestra$proc_solic_etiqueta)

shp <- shapviz::shapviz(modelo, X_pred = X_pred, X = X_ver)
saveRDS(shp, file.path(DIR_MODELOS, "shap_muestra.rds"))   # contiene microdatos: no va al repo

S <- shapviz::get_shap_values(shp)
base_shap <- shapviz::get_baseline(shp)

# ---- Importancia global ------------------------------------------------------------
imp <- tibble(variable = colnames(S), media_abs_shap = colMeans(abs(S))) |>
  mutate(pct = 100 * media_abs_shap / sum(media_abs_shap)) |>
  arrange(desc(media_abs_shap))
guardar_tab(imp, "shap_importancia")

p_bar <- shapviz::sv_importance(shp, kind = "bar", max_display = 15) +
  labs(title = "Importancia global: media de |SHAP|", x = "Media de |SHAP| (R$)") +
  tema_taller()
guardar_fig(p_bar, "shap_importancia", ancho = 8, alto = 6)

p_bee <- shapviz::sv_importance(shp, kind = "beeswarm", max_display = 15) +
  labs(title = "Beeswarm: efecto de cada variable en cada internación",
       x = "Valor SHAP (R$)") +
  theme_minimal(base_size = 11)
guardar_fig(p_bee, "shap_beeswarm", ancho = 9, alto = 7)

# ---- Dependencia ------------------------------------------------------------------------
# Las dos variables numéricas más importantes, más la edad (de interés clínico).
numericas <- setdiff(meta$features, meta$categoricas)
top_num <- head(imp$variable[imp$variable %in% numericas], 2)
vars_dep <- unique(c(top_num, "edad_anios"))
vars_dep <- vars_dep[vars_dep %in% colnames(S)]

for (v in vars_dep) {
  p <- shapviz::sv_dependence(shp, v = v, color_var = "auto", alpha = 0.4) +
    labs(title = paste("Dependencia SHAP:", v), y = "Valor SHAP (R$)") +
    theme_minimal(base_size = 11)
  guardar_fig(p, paste0("shap_dependencia_", v), ancho = 7, alto = 5)
}

# Dependencia del procedimiento realizado (categórica): SHAP medio por procedimiento.
if ("proc_rea" %in% colnames(S)) {
  dep_proc <- tibble(proc = as.character(X_ver$proc_rea), shap = S[, "proc_rea"]) |>
    group_by(proc) |>
    summarise(n = n(), shap_medio = mean(shap), .groups = "drop") |>
    filter(n >= 20) |>
    arrange(desc(n)) |>
    head(12)
  guardar_tab(dep_proc, "shap_dependencia_proc_rea")
  p_proc <- dep_proc |>
    mutate(proc = fct_reorder(proc, shap_medio)) |>
    ggplot(aes(shap_medio, proc)) +
    geom_col(fill = "#1f4e79") +
    geom_vline(xintercept = 0) +
    scale_x_continuous(labels = eje_rs) +
    labs(title = "Efecto SHAP medio del procedimiento realizado",
         subtitle = "Procedimientos con al menos 20 internaciones en la muestra",
         x = "SHAP medio (R$)", y = NULL) +
    tema_taller()
  guardar_fig(p_proc, "shap_dependencia_proc_rea", ancho = 9, alto = 5)
}

# ---- Explicaciones individuales ---------------------------------------------------------
pred_muestra <- predecir_lgb(modelo, X_pred)
obs <- muestra$VAL_TOT
# Costo alto: la internación más cercana al percentil 99 del costo observado.
# Costo bajo: la más cercana al percentil 5.
i_alto <- which.min(abs(obs - quantile(obs, 0.99)))
i_bajo <- which.min(abs(obs - quantile(obs, 0.05)))

casos <- list(alto = i_alto, bajo = i_bajo)
detalle_casos <- imap(casos, function(i, nombre) {
  p <- shapviz::sv_waterfall(shp, row_id = i, max_display = 12) +
    labs(title = sprintf("Internación de costo %s: observado %s, predicho %s",
                         nombre, fmt_rs(obs[i]), fmt_rs(pred_muestra[i]))) +
    theme_minimal(base_size = 10)
  guardar_fig(p, paste0("shap_waterfall_", nombre), ancho = 9, alto = 6)
  contrib <- sort(S[i, ], decreasing = TRUE)
  tibble(caso = nombre,
         observado = obs[i],
         predicho = pred_muestra[i],
         proc_rea = muestra$proc_rea_etiqueta[i],
         estancia_dias = muestra$estancia_dias[i],
         dias_uci = muestra$dias_uci[i],
         edad = muestra$edad_anios[i],
         uf = muestra$uf_hosp[i],
         sube_1 = names(contrib)[1], sube_1_rs = contrib[[1]],
         baja_1 = names(contrib)[length(contrib)], baja_1_rs = contrib[[length(contrib)]])
}) |>
  bind_rows()
guardar_tab(detalle_casos, "shap_casos_individuales")

guardar_resumen(list(
  n_muestra = nrow(muestra),
  base_shap = base_shap,
  importancia = imp,
  top5 = head(imp$variable, 5),
  pct_top3 = sum(head(imp$pct, 3)),
  vars_dependencia = vars_dep,
  casos = detalle_casos
), "shap")

message("SHAP: listo.")
