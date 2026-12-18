# =============================================================================
# 05_modelado.R | Modelos, afinación, sensibilidad y evaluación en test
#
# Flujo:
#   1. Referencias: constante (mediana) y GLM Gamma (valid)
#   2. Afinación de xgboost SOLO con valid (rejilla aleatoria de 12 configuraciones)
#   3. Modelo principal + modelos de sensibilidad (misma configuración)
#   4. Evaluación en test, UNA sola vez, del modelo principal
# El test no se usa para elegir variables, hiperparámetros ni modelo.
# =============================================================================

source("scripts/00_config.R")
source("scripts/funciones_modelado.R")
library(glm2)

datos <- preparar_datos()
tr <- datos$tr; va <- datos$va; te <- datos$te
cat("train:", nrow(tr), "| valid:", nrow(va), "| test:", nrow(te), "\n")

# -----------------------------------------------------------------------------
# 1. Referencias (evaluadas en valid)
# -----------------------------------------------------------------------------
glm_res <- ajustar_glm(vars_all, tr, va)
cat("GLM convergió:", glm_res$convergio, "\n")

comparacion <- tibble(
  modelo = c("Constante (mediana de train)", "GLM Gamma (log1p en conteos)"),
  wape_train = c(wape(tr$VAL_TOT, median(tr$VAL_TOT)), glm_res$wape[["train"]]),
  wape_valid = c(wape(va$VAL_TOT, median(tr$VAL_TOT)), glm_res$wape[["valid"]])
)

# -----------------------------------------------------------------------------
# 2. Afinación de xgboost con valid
#    RUN_AFINACION = FALSE reutiliza outputs/tables/afinacion_xgb.csv (resultado ya
#    obtenido); TRUE vuelve a correr la rejilla (tarda bastante).
# -----------------------------------------------------------------------------
RUN_AFINACION <- FALSE
f_afin <- file.path(DIR_TAB, "afinacion_xgb.csv")

if (RUN_AFINACION || !file.exists(f_afin)) {
  set.seed(SEMILLA_PARTICION)
  rejilla <- expand.grid(objective = c("reg:absoluteerror", "reg:gamma"),
                         max_depth = c(4, 6, 8),
                         min_child_weight = c(1, 5, 20),
                         colsample_bytree = c(0.5, 0.8),
                         eta = 0.05, subsample = 0.8,
                         stringsAsFactors = FALSE)
  rejilla <- rejilla[sample(nrow(rejilla), 12), ]

  dtr <- xgb.DMatrix(mm(tr, vars_all), label = tr$VAL_TOT)
  dva <- xgb.DMatrix(mm(va, vars_all), label = va$VAL_TOT)

  afinacion <- lapply(seq_len(nrow(rejilla)), function(i) {
    p <- as.list(rejilla[i, ]); p$eval_metric <- "mae"
    m <- xgb.train(params = p, data = dtr, nrounds = 3000,
                   evals = list(valid = dva), early_stopping_rounds = 50, verbose = 0)
    ri <- as.integer(xgb.attr(m, "best_iteration")) + 1L
    pr <- predict(m, dva, iterationrange = c(1, ri))
    cat("configuración", i, "de", nrow(rejilla), "lista\n")
    data.frame(rejilla[i, ], rondas = ri,
               wape_valid = wape(va$VAL_TOT, pr),
               sesgo_pct = 100 * (sum(pr) - sum(va$VAL_TOT)) / sum(va$VAL_TOT))
  }) |> bind_rows() |> arrange(wape_valid)

  guardar_tabla(afinacion, "afinacion_xgb")
} else {
  afinacion <- read.csv(f_afin, stringsAsFactors = FALSE)
}

mejor <- afinacion[which.min(afinacion$wape_valid), ]
p_best <- list(objective = mejor$objective, max_depth = mejor$max_depth,
               min_child_weight = mejor$min_child_weight,
               colsample_bytree = mejor$colsample_bytree,
               eta = mejor$eta, subsample = mejor$subsample, eval_metric = "mae")
cat("Configuración elegida (valid):\n"); print(unlist(p_best))

# -----------------------------------------------------------------------------
# 3. Modelo principal y sensibilidad (misma configuración), evaluados en valid
# -----------------------------------------------------------------------------
ajustes <- lapply(conjuntos_variables, ajustar_xgb, tr = tr, va = va, params = p_best)

sensibilidad <- bind_rows(lapply(names(ajustes), function(n) {
  tibble(modelo = n,
         wape_train = ajustes[[n]]$wape[["train"]],
         wape_valid = ajustes[[n]]$wape[["valid"]],
         rondas = ajustes[[n]]$wape[["rondas"]])
}))
guardar_tabla(sensibilidad, "sensibilidad_valid")
print(sensibilidad)

final <- ajustes$principal

comparacion <- bind_rows(
  comparacion,
  tibble(modelo = "xgboost (principal)", wape_train = final$wape[["train"]],
         wape_valid = final$wape[["valid"]])
)
guardar_tabla(comparacion, "comparacion_modelos_valid")
print(comparacion)

# -----------------------------------------------------------------------------
# 4. Evaluación en test (una sola vez, modelo principal)
# -----------------------------------------------------------------------------
dte <- xgb.DMatrix(mm(te, vars_all), label = te$VAL_TOT)
pred_te <- predict(final$modelo, dte, iterationrange = c(1, final$ronda))

# Intervalo del WAPE por bootstrap sobre las filas de test
set.seed(1)
B <- replicate(1000, { i <- sample(nrow(te), replace = TRUE); wape(te$VAL_TOT[i], pred_te[i]) })

metricas_test <- tibble(
  wape_test = wape(te$VAL_TOT, pred_te),
  ic95_inf = unname(quantile(B, .025)),
  ic95_sup = unname(quantile(B, .975)),
  sesgo_pct = 100 * (sum(pred_te) - sum(te$VAL_TOT)) / sum(te$VAL_TOT),
  n_test = nrow(te)
)
guardar_tabla(metricas_test, "metricas_test")
print(metricas_test)

te_pred <- te |> mutate(pred = pred_te, err = abs(VAL_TOT - pred),
                        grupo = if_else(UTI_MES_TO > 0, "Con UCI", "Sin UCI"))

# Dónde está el error
guardar_tabla(
  te_pred |> group_by(grupo) |>
    summarise(n = n(), wape = 100 * sum(err) / sum(VAL_TOT),
              aporte_error = 100 * sum(err) / sum(te_pred$err),
              sesgo_pct = 100 * (sum(pred) - sum(VAL_TOT)) / sum(VAL_TOT)),
  "test_error_por_uci")

guardar_tabla(
  te_pred |> group_by(region) |>
    summarise(n = n(), wape = 100 * sum(err) / sum(VAL_TOT)),
  "test_error_por_region")

# ¿Depende el modelo de conocer el hospital?
guardar_tabla(
  te_pred |>
    mutate(hospital = if_else(CNES == "otros", "Hospital agrupado (otros)",
                              "Hospital con nivel propio")) |>
    group_by(hospital) |>
    summarise(n = n(), wape = 100 * sum(err) / sum(VAL_TOT)),
  "test_hospital_agrupado")

# ¿Algún procedimiento equivale a "usó UCI"? (train)
guardar_tabla(
  tr |> mutate(uci = UTI_MES_TO > 0) |> group_by(PROC_REA) |>
    summarise(n = n(), prop_uci = mean(uci), costo_medio = mean(VAL_TOT), .groups = "drop") |>
    arrange(desc(n)) |> head(12),
  "train_proc_rea")

# -----------------------------------------------------------------------------
# 5. Guardar el modelo final y las predicciones (no se suben al repositorio)
# -----------------------------------------------------------------------------
xgb.save(final$modelo, file.path(DIR_PROC, "modelo_final.json"))
saveRDS(list(ronda = final$ronda, params = p_best),
        file.path(DIR_PROC, "modelo_final_info.rds"))
saveRDS(tibble(id_fila = te$id_fila, real = te$VAL_TOT, pred = pred_te),
        file.path(DIR_PROC, "pred_test.rds"))

list.files("outputs/tables") ; list.files("outputs/figures")
