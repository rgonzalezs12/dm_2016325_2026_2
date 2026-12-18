# =============================================================================
# 06_modelamiento.R
# Entrenamiento, evaluación y comparación de modelos para VAL_TOT.
#
#   M1. Regresión lineal sobre log(VAL_TOT) con corrección de Duan (línea base
#       estadística, interpretable).
#   M2. Random Forest (ranger).
#   M3. LightGBM (gradient boosting). Se comparan en VALIDACIÓN la pérdida L1
#       sobre log(VAL_TOT) (predice la mediana, que minimiza el WAPE) y sobre
#       la escala original, más varios hiperparámetros.
#
# El conjunto de PRUEBA (20 %) se usa una sola vez, al final.
# También se reporta:
#   * intervalo bootstrap del WAPE en prueba;
#   * WAPE por subgrupos;
#   * validación fuera de tiempo (entrena hasta jun-2025, prueba jul-dic 2025).
# =============================================================================

source("R/00_setup.R")
source("R/funciones_modelo.R")

dt <- readRDS(file.path(DIR_PROC, "s82_variables.rds"))
sp <- obtener_split(dt)
dt <- merge(dt, sp, by = "N_AIH")

train <- dt[conjunto == "train"]
valid <- dt[conjunto == "valid"]
test  <- dt[conjunto == "test"]

te <- calcular_te(train, list(valid, test))   # codificaciones fuera de pliegue
train[, (VARS_TE) := te$train]
valid[, (VARS_TE) := te$otros[[1]]]
test[,  (VARS_TE) := te$otros[[2]]]

resultados <- list()
pred_test  <- data.table(N_AIH = test$N_AIH, y = test$VAL_TOT)

# ---- Preparación para lm y ranger (sin NA, factores con niveles de train) --------
preparar_df <- function(d, ref) {
  out <- data.table(VAL_TOT = d$VAL_TOT)
  for (v in FEAT_NUM) {
    x <- as.numeric(d[[v]])
    med <- median(as.numeric(ref[[v]]), na.rm = TRUE)
    x[is.na(x)] <- if (is.na(med)) 0 else med
    out[, (v) := x]
  }
  for (v in FEAT_CAT) {
    r <- fcoalesce(as.character(ref[[v]]), "Sin dato")
    x <- fcoalesce(as.character(d[[v]]), "Sin dato")
    moda <- names(which.max(table(r)))
    x[!x %in% r] <- moda
    out[, (v) := factor(x, levels = sort(unique(r)))]
  }
  out
}
tr_df <- preparar_df(train, train)
va_df <- preparar_df(valid, train)
te_df <- preparar_df(test,  train)

# ---- M1. Regresión lineal log ------------------------------------------------------
# log(VAL_TOT) es mucho más simétrico; se agregan log(1+x) de las variables de
# conteo para capturar relaciones multiplicativas.
# Solo variables con variación en entrenamiento (un factor de un nivel rompe lm)
var_ok <- names(tr_df)[vapply(tr_df, function(x) uniqueN(x) > 1, logical(1))]
f_lm <- as.formula(paste(
  "log(VAL_TOT) ~", paste(c(setdiff(intersect(FEAT_NUM, var_ok), c("dias_perm", "uci_dias")),
                            "log1p(dias_perm)", "log1p(uci_dias)",
                            intersect(FEAT_CAT, var_ok)),
                          collapse = " + ")))
m1 <- lm(f_lm, data = tr_df)
smear <- mean(exp(residuals(m1)))                 # corrección de Duan
pred_m1 <- function(d) exp(predict(m1, newdata = d)) * smear

resultados$valid_m1 <- metricas(valid$VAL_TOT, pred_m1(va_df), "M1 Regresión lineal (log)")
pred_test[, M1 := pred_m1(te_df)]
message("M1 listo")

# ---- M2. Random Forest ---------------------------------------------------------------
m2 <- ranger::ranger(
  VAL_TOT ~ ., data = tr_df,
  # 150 árboles sobre submuestras del 50 %: con ~300.000 internaciones de
  # entrenamiento, más árboles casi no cambian el error y multiplican el tiempo
  num.trees = 150, min.node.size = 10, sample.fraction = 0.5,
  respect.unordered.factors = "order",
  num.threads = max(1, parallel::detectCores() - 1), seed = SEMILLA
)
resultados$valid_m2 <- metricas(valid$VAL_TOT, predict(m2, va_df)$predictions,
                                 "M2 Random Forest")
pred_test[, M2 := predict(m2, te_df)$predictions]
rm(m2); gc()
message("M2 listo")

# ---- M3. LightGBM: búsqueda de hiperparámetros en validación -------------------------
# log_y = TRUE: L1 sobre log(VAL_TOT) (mediana); FALSE: escala original
# Grilla reducida (cada ajuste tarda varios minutos con la base completa);
# tasa de aprendizaje 0.1 con parada temprana.
grilla <- data.table(
  log_y            = c(TRUE, TRUE, FALSE),
  objective        = c("regression_l1", "regression_l1", "regression_l1"),
  num_leaves       = c(127, 255, 127),
  min_data_in_leaf = c(30, 50, 30),
  learning_rate    = c(0.1, 0.1, 0.1)
)
res_grilla <- list(); ajustes <- list()
for (i in seq_len(nrow(grilla))) {
  g <- as.list(grilla[i])
  aj <- ajustar_lgb(train, valid, FEATURES, params = g[setdiff(names(g), "log_y")],
                    log_y = g$log_y, early = 100)
  ajustes[[i]] <- aj
  res_grilla[[i]] <- cbind(grilla[i],
                           mejor_iteracion = aj$modelo$best_iter,
                           metricas(valid$VAL_TOT, predecir_lgb(aj, valid)))
  message(sprintf("Grilla %d/%d: WAPE valid = %.2f", i, nrow(grilla), res_grilla[[i]]$WAPE))
}
res_grilla <- rbindlist(res_grilla)
fwrite(res_grilla, file.path(DIR_OUT, "lgb_grilla.csv"))

mejor <- which.min(res_grilla$WAPE)
m3 <- ajustes[[mejor]]
resultados$valid_m3 <- metricas(valid$VAL_TOT, predecir_lgb(m3, valid), "M3 LightGBM")
pred_test[, M3 := predecir_lgb(m3, test)]

lightgbm::lgb.save(m3$modelo, file.path(DIR_OUT, "modelo_lgb_final.txt"))
saveRDS(m3[c("niveles", "vars", "params", "log_y")], file.path(DIR_OUT, "modelo_lgb_meta.rds"))

# ---- Evaluación en PRUEBA ----------------------------------------------------------------
comp <- rbindlist(list(
  metricas(pred_test$y, pred_test$M1, "M1 Regresión lineal (log)"),
  metricas(pred_test$y, pred_test$M2, "M2 Random Forest"),
  metricas(pred_test$y, pred_test$M3, "M3 LightGBM")
))
comp_valid <- rbindlist(resultados[c("valid_m1", "valid_m2", "valid_m3")])
comp <- merge(comp_valid[, .(modelo, WAPE_valid = WAPE)], comp, by = "modelo")
fwrite(comp, file.path(DIR_OUT, "comparacion_modelos.csv"))

# Intervalo bootstrap del WAPE (M3)
set.seed(SEMILLA)
boot <- replicate(500, {
  i <- sample(nrow(pred_test), replace = TRUE)
  wape(pred_test$y[i], pred_test$M3[i])
})
ic_wape <- quantile(boot, c(.025, .975))

# WAPE por subgrupos (M3)
eval_test <- cbind(test[, .(N_AIH, subcategoria, region, uf_hosp, cirugia, uso_uci,
                            caracter, grupo_edad, desenlace)], pred = pred_test$M3,
                   y = pred_test$y)
eval_test[, decil_costo := cut(y, unique(quantile(y, 0:10 / 10)), include.lowest = TRUE,
                               labels = FALSE)]
por_grupo <- function(v) eval_test[, .(n = .N, costo_medio = mean(y),
                                        WAPE = wape(y, pred)), by = v][order(-n)]
subgrupos <- lapply(c("subcategoria", "region", "cirugia", "uso_uci", "caracter",
                      "decil_costo"), por_grupo)
names(subgrupos) <- c("subcategoria", "region", "cirugia", "uso_uci", "caracter", "decil_costo")
saveRDS(eval_test, file.path(DIR_OUT, "predicciones_test.rds"))

# ---- Validación fuera de tiempo -------------------------------------------------------------
# Entrena con competencias hasta 2025-06 y evalúa en 2025-07 a 2025-12:
# simula usar el modelo en un periodo que no conoció.
dt[, periodo := ANO_ARQ * 100L + MES_ARQ]
pasado <- dt[periodo <= 202506]
futuro <- dt[periodo >  202506]
set.seed(SEMILLA)
idx_va <- sample(nrow(pasado), round(0.1 * nrow(pasado)))
tr_t <- pasado[-idx_va]; va_t <- pasado[idx_va]
te_t <- calcular_te(tr_t, list(va_t, futuro))
tr_t[, (VARS_TE) := te_t$train]
va_t[, (VARS_TE) := te_t$otros[[1]]]
futuro[, (VARS_TE) := te_t$otros[[2]]]
g_mejor <- as.list(grilla[mejor])
aj_t <- ajustar_lgb(tr_t, va_t, FEATURES, params = g_mejor[setdiff(names(g_mejor), "log_y")],
                    log_y = g_mejor$log_y, early = 100)
fuera_tiempo <- metricas(futuro$VAL_TOT, predecir_lgb(aj_t, futuro),
                         "M3 LightGBM fuera de tiempo (jul-dic 2025)")

# ---- Guardar --------------------------------------------------------------------------------
saveRDS(list(
  comparacion = comp, grilla = res_grilla, mejor = grilla[mejor],
  ic_wape = ic_wape, subgrupos = subgrupos, fuera_tiempo = fuera_tiempo,
  n = c(train = nrow(train), valid = nrow(valid), test = nrow(test)),
  lm_r2 = summary(m1)$r.squared
), file.path(DIR_OUT, "resultados_modelos.rds"))

# Gráfico observado vs predicho (prueba)
p <- ggplot(eval_test, aes(y, pred)) +
  geom_point(alpha = .15, size = .6, colour = COLOR_PRINCIPAL) +
  geom_abline(linetype = 2) +
  scale_x_log10(labels = scales::label_number(prefix = "R$ ", big.mark = ".")) +
  scale_y_log10(labels = scales::label_number(prefix = "R$ ", big.mark = ".")) +
  labs(x = "Costo observado", y = "Costo predicho",
       title = "LightGBM: costo observado vs. predicho (conjunto de prueba)")
guardar_fig(p, "obs_vs_pred", w = 7, h = 6)

print(comp)
message(sprintf("WAPE prueba M3 = %.2f %% (IC95 %%: %.2f - %.2f)",
                comp[modelo == "M3 LightGBM", WAPE], ic_wape[1], ic_wape[2]))
