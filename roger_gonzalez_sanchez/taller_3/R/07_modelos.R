# =============================================================================
# 07_modelos.R
# Modelamiento predictivo (sección 4.5).
#   Partición: 80 % entrenamiento / 20 % prueba (la prueba no se toca hasta el final).
#   Modelos comparados:
#     0. Línea base: mediana del costo por procedimiento realizado.
#     1. Regresión lineal sobre log(VAL_TOT).
#     2. Random Forest (ranger) sobre log(VAL_TOT).
#     3. LightGBM (gradient boosting) con pérdida L1 sobre VAL_TOT.
#   Validación: ajuste de hiperparámetros de LightGBM con una validación interna,
#   validación cruzada de 5 pliegues en entrenamiento, intervalo bootstrap del
#   WAPE en prueba, validación temporal (2024 -> 2025) y error por subgrupos.
#   Extra: "modelo al ingreso" (solo información disponible al internar).
# =============================================================================

source("R/00_configuracion.R")
message("== 07 Modelos ==")

base <- arrow::read_parquet(file.path(DIR_PROCESADOS, "base_modelo.parquet"))
feats_alta <- features_utiles(base, FEATURES_ALTA)
feats_ingreso <- features_utiles(base, FEATURES_INGRESO)
feats_lm <- features_utiles(base, FEATURES_LM)

idx_test <- particion_test(nrow(base))
train <- base[-idx_test, ]
test  <- base[idx_test, ]
saveRDS(list(idx_test = idx_test, N_AIH_test = test$N_AIH),
        file.path(DIR_MODELOS, "particion.rds"))
message(sprintf("Entrenamiento: %d | prueba: %d", nrow(train), nrow(test)))

# ---- 1. Ajuste de hiperparámetros de LightGBM ------------------------------------
set.seed(SEMILLA)
idx_val <- sample.int(nrow(train), round(0.15 * nrow(train)))
ptr <- preparar_lgb(train[-idx_val, ], feats_alta, CATEGORICAS)
pva <- preparar_lgb(train[idx_val, ], feats_alta, CATEGORICAS, ptr$niveles)

grilla <- tidyr::expand_grid(num_leaves = c(31L, 127L),
                             min_data_in_leaf = c(20L, 100L),
                             feature_fraction = c(0.7, 0.9))
resultados_grilla <- pmap(grilla, function(num_leaves, min_data_in_leaf, feature_fraction) {
  params <- modifyList(PARAMS_LGB_BASE, list(num_leaves = num_leaves,
                                             min_data_in_leaf = min_data_in_leaf,
                                             feature_fraction = feature_fraction))
  fit <- ajustar_lgb(ptr$X, train$VAL_TOT[-idx_val], ptr$categoricas, params,
                     Xva = pva$X, yva = train$VAL_TOT[idx_val])
  pred <- predecir_lgb(fit, pva$X)
  tibble(num_leaves, min_data_in_leaf, feature_fraction,
         mejor_iteracion = fit$best_iter,
         WAPE_validacion = wape(train$VAL_TOT[idx_val], pred))
}) |>
  bind_rows() |>
  arrange(WAPE_validacion)
guardar_tab(resultados_grilla, "modelos_grilla_lgbm")
print(resultados_grilla)

mejor <- resultados_grilla[1, ]
PARAMS_FINAL <- modifyList(PARAMS_LGB_BASE, list(num_leaves = mejor$num_leaves,
                                                 min_data_in_leaf = mejor$min_data_in_leaf,
                                                 feature_fraction = mejor$feature_fraction))
NROUNDS_FINAL <- max(100L, as.integer(mejor$mejor_iteracion))

# ---- 2. Validación cruzada (5 pliegues) en entrenamiento --------------------------
ajustar_todos <- function(tr, te) {
  list(
    "Línea base: mediana por procedimiento" = modelo_mediana_proc(tr, te)$pred,
    "Regresión lineal (log)" = modelo_lm(tr, te, feats_lm, CATEGORICAS)$pred,
    "Random Forest (log)" = modelo_rf(tr, te, feats_alta, CATEGORICAS)$pred,
    "LightGBM (L1)" = modelo_lgb(tr, te, feats_alta, CATEGORICAS, PARAMS_FINAL, NROUNDS_FINAL)$pred
  )
}

set.seed(SEMILLA)
pliegue <- sample(rep(1:5, length.out = nrow(train)))
cv <- map(1:5, function(k) {
  message("   pliegue ", k)
  tr <- train[pliegue != k, ]
  te <- train[pliegue == k, ]
  preds <- ajustar_todos(tr, te)
  imap(preds, function(p, m) tibble(pliegue = k, modelo = m, WAPE = wape(te$VAL_TOT, p))) |>
    bind_rows()
}) |>
  bind_rows()
cv_resumen <- cv |>
  group_by(modelo) |>
  summarise(WAPE_cv_media = mean(WAPE), WAPE_cv_de = sd(WAPE), .groups = "drop") |>
  arrange(WAPE_cv_media)
guardar_tab(cv, "modelos_cv_pliegues")
guardar_tab(cv_resumen, "modelos_cv_resumen")
print(cv_resumen)

# ---- 3. Entrenamiento final y evaluación en prueba ---------------------------------
m_base <- modelo_mediana_proc(train, test)
m_lm   <- modelo_lm(train, test, feats_lm, CATEGORICAS)
m_rf   <- modelo_rf(train, test, feats_alta, CATEGORICAS, num_arboles = 500)
m_lgb  <- modelo_lgb(train, test, feats_alta, CATEGORICAS, PARAMS_FINAL, NROUNDS_FINAL)

preds_test <- list(
  "Línea base: mediana por procedimiento" = m_base$pred,
  "Regresión lineal (log)" = m_lm$pred,
  "Random Forest (log)" = m_rf$pred,
  "LightGBM (L1)" = m_lgb$pred
)
metricas_test <- imap(preds_test, function(p, m) {
  ic <- ic_bootstrap_wape(test$VAL_TOT, p)
  metricas(test$VAL_TOT, p, m) |> mutate(WAPE_ic_inf = ic[1], WAPE_ic_sup = ic[2])
}) |>
  bind_rows() |>
  arrange(WAPE)
guardar_tab(metricas_test, "modelos_metricas_test")
print(metricas_test)

# Coeficientes del modelo lineal (para interpretar efectos en %).
coef_lm <- tibble(termino = names(coef(m_lm$modelo)),
                  coeficiente = unname(coef(m_lm$modelo))) |>
  filter(!is.na(coeficiente), termino != "(Intercept)") |>
  mutate(efecto_pct = 100 * (exp(coeficiente) - 1)) |>
  arrange(desc(abs(coeficiente)))
guardar_tab(coef_lm, "modelos_coeficientes_lm")
r2_lm_log <- summary(m_lm$modelo)$r.squared

# Guardar el modelo final (LightGBM) y sus metadatos para 08_shap.R.
lightgbm::lgb.save(m_lgb$modelo, file.path(DIR_MODELOS, "lgbm_final.txt"))
saveRDS(list(features = feats_alta, categoricas = intersect(feats_alta, CATEGORICAS),
             niveles = m_lgb$niveles, params = PARAMS_FINAL, nrounds = NROUNDS_FINAL),
        file.path(DIR_MODELOS, "lgbm_meta.rds"))

pred_df <- test |>
  select(N_AIH, VAL_TOT, proc_rea, proc_rea_etiqueta, region_hosp, uf_hosp,
         uso_uci, car_int, estancia_dias, costo_extremo) |>
  mutate(pred_lgb = m_lgb$pred, pred_rf = m_rf$pred, pred_lm = m_lm$pred,
         pred_base = m_base$pred)
arrow::write_parquet(pred_df, file.path(DIR_MODELOS, "predicciones_test.parquet"))

# Importancia por ganancia (complementa a SHAP).
imp_gain <- lightgbm::lgb.importance(m_lgb$modelo) |> as_tibble()
guardar_tab(imp_gain, "modelos_importancia_ganancia")

# ---- 4. Gráficos de diagnóstico del modelo final ----------------------------------
p_obs_pred <- ggplot(pred_df, aes(pred_lgb, VAL_TOT)) +
  geom_point(alpha = 0.15, size = 0.7, color = "#1f4e79") +
  geom_abline(slope = 1, intercept = 0, color = "#c00000") +
  scale_x_log10(labels = eje_rs) +
  scale_y_log10(labels = eje_rs) +
  labs(title = "LightGBM: costo observado vs predicho (conjunto de prueba)",
       x = "Predicho (escala log)", y = "Observado (escala log)") +
  tema_taller()
guardar_fig(p_obs_pred, "modelos_observado_vs_predicho", ancho = 7, alto = 6)

p_comp <- metricas_test |>
  mutate(modelo = fct_reorder(modelo, -WAPE)) |>
  ggplot(aes(WAPE, modelo)) +
  geom_col(fill = "#9dc3e6") +
  geom_errorbar(aes(xmin = WAPE_ic_inf, xmax = WAPE_ic_sup), width = 0.2) +
  geom_vline(xintercept = 15, linetype = "dashed", color = "#c00000") +
  geom_text(aes(label = fmt_pct(WAPE)), hjust = -0.3, size = 3.5) +
  labs(title = "WAPE en el conjunto de prueba (IC bootstrap 95 %)",
       subtitle = "Línea roja = meta del 15 %", x = "WAPE (%)", y = NULL) +
  tema_taller()
guardar_fig(p_comp, "modelos_comparacion_wape", ancho = 8, alto = 4)

# ---- 5. Error por subgrupos (modelo final) -------------------------------------------
wape_grupo <- function(var) {
  pred_df |>
    mutate(grupo = as.character(.data[[var]])) |>
    group_by(grupo) |>
    summarise(n = n(), WAPE = wape(VAL_TOT, pred_lgb),
              costo_medio = mean(VAL_TOT), .groups = "drop") |>
    mutate(variable = var) |>
    arrange(desc(n))
}
top_proc_test <- names(sort(table(pred_df$proc_rea_etiqueta), decreasing = TRUE))[1:min(8, n_distinct(pred_df$proc_rea_etiqueta))]
subgrupos <- bind_rows(
  wape_grupo("region_hosp"),
  wape_grupo("uso_uci"),
  wape_grupo("car_int"),
  wape_grupo("costo_extremo"),
  pred_df |>
    filter(proc_rea_etiqueta %in% top_proc_test) |>
    group_by(grupo = proc_rea_etiqueta) |>
    summarise(n = n(), WAPE = wape(VAL_TOT, pred_lgb), costo_medio = mean(VAL_TOT),
              .groups = "drop") |>
    mutate(variable = "proc_rea")
) |>
  select(variable, grupo, n, costo_medio, WAPE)
guardar_tab(subgrupos, "modelos_wape_subgrupos")

# ---- 6. Validación temporal: entrenar con 2024, probar con 2025 ------------------------
tr_t <- base |> filter(anio_cmpt == 2024)
te_t <- base |> filter(anio_cmpt == 2025)
feats_t <- setdiff(feats_alta, "anio_cmpt")
m_t <- modelo_lgb(tr_t, te_t, feats_t, CATEGORICAS, PARAMS_FINAL, NROUNDS_FINAL)
temporal <- metricas(te_t$VAL_TOT, m_t$pred, "LightGBM: entrenado en 2024, probado en 2025") |>
  mutate(n_train = nrow(tr_t), n_test = nrow(te_t))
guardar_tab(temporal, "modelos_validacion_temporal")

# ---- 7. Modelo al ingreso (¿se puede anticipar el costo al internar?) ----------------------
ptr_i <- preparar_lgb(train[-idx_val, ], feats_ingreso, CATEGORICAS)
pva_i <- preparar_lgb(train[idx_val, ], feats_ingreso, CATEGORICAS, ptr_i$niveles)
fit_i <- ajustar_lgb(ptr_i$X, train$VAL_TOT[-idx_val], ptr_i$categoricas, PARAMS_FINAL,
                     Xva = pva_i$X, yva = train$VAL_TOT[idx_val])
m_ing <- modelo_lgb(train, test, feats_ingreso, CATEGORICAS, PARAMS_FINAL,
                    max(100L, as.integer(fit_i$best_iter)))
ingreso <- bind_rows(
  metricas(test$VAL_TOT, m_ing$pred, "LightGBM al ingreso (sin datos del alta)"),
  metricas_test |> filter(modelo == "LightGBM (L1)") |>
    mutate(modelo = "LightGBM al alta (modelo final)") |>
    select(modelo, WAPE, MAE, RMSE, R2, MdAPE)
)
guardar_tab(ingreso, "modelos_ingreso_vs_alta")

# ---- Resumen para el informe -------------------------------------------------------------------
fila_lgb <- metricas_test |> filter(modelo == "LightGBM (L1)")
guardar_resumen(list(
  n_train = nrow(train), n_test = nrow(test),
  n_features = length(feats_alta), features = feats_alta,
  grilla = resultados_grilla, params = PARAMS_FINAL, nrounds = NROUNDS_FINAL,
  cv_resumen = cv_resumen, metricas_test = metricas_test,
  mejor_modelo_test = metricas_test$modelo[1],
  mejor_modelo_cv = cv_resumen$modelo[1],
  wape_lgb = fila_lgb$WAPE, wape_lgb_ic = c(fila_lgb$WAPE_ic_inf, fila_lgb$WAPE_ic_sup),
  r2_lgb = fila_lgb$R2, mae_lgb = fila_lgb$MAE,
  cumple_meta = fila_lgb$WAPE < 15,
  r2_lm_log = r2_lm_log,
  temporal = temporal, ingreso = ingreso, subgrupos = subgrupos
), "modelos")

message(sprintf("LightGBM en prueba: WAPE = %.2f %% (meta < 15 %%)", fila_lgb$WAPE))
