# =============================================================================
# 05_modelos.R
# Taller 3 - Minería de Datos (2016325)
#
# Entrena y compara modelos para predecir VAL_TOT (sección 4.5):
#   - Regresión lineal sobre log(VAL_TOT) (línea base interpretable).
#   - XGBoost sobre log(VAL_TOT).
# Cada uno en dos escenarios:
#   - "Al ingreso": solo información disponible al admitir al paciente.
#   - "Al alta": agrega procedimiento realizado, días de estancia, UCI y
#     desenlace.
# Además (ABLACION = TRUE) reentrena el XGBoost "al alta" quitando, una por
# una, las variables discutidas como posible proxy, para medir cuánto aporta
# cada una (evidencia de la sección 4.3).
#
# Todos los modelos usan la partición fija de data/particion.rds; el conjunto
# de prueba se usa solo para la evaluación final.
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/05_modelos.R")
# =============================================================================

library(dplyr)
library(Matrix)
library(xgboost)
source(file.path("R", "funciones.R"))

ABLACION <- TRUE   # FALSE para ahorrar tiempo (omite 3 reentrenamientos)
dir.create(file.path("data", "modelos"), showWarnings = FALSE)

# --- Datos y partición --------------------------------------------------------
acv <- readRDS(file.path("data", "acv_limpio.rds")) |> filter(!is.na(edad))
part <- readRDS(file.path("data", "particion.rds"))
stopifnot(identical(acv$N_AIH, part$N_AIH))
en_train <- part$train

X <- preparar_features(acv, en_train)
y <- acv$VAL_TOT
saveRDS(list(X = X, y = y, en_train = en_train, N_AIH = acv$N_AIH),
        file.path("data", "features.rds"))
cat("Entrenamiento:", sum(en_train), "| prueba:", sum(!en_train),
    "| variables al ingreso:", length(VARS_INGRESO),
    "| al alta:", length(VARS_ALTA), "\n")

resultados <- list()
predicciones <- data.frame(N_AIH = acv$N_AIH[!en_train], y = y[!en_train])
registrar <- function(modelo, escenario, yhat, extra = "") {
  m <- metricas(y[!en_train], yhat)
  resultados[[length(resultados) + 1]] <<- data.frame(
    modelo = modelo, escenario = escenario,
    WAPE = round(m["WAPE"], 2), MAE = round(m["MAE"], 1),
    RMSE = round(m["RMSE"], 1), R2 = round(m["R2"], 4),
    detalle = extra, row.names = NULL)
  cat(sprintf("  %-28s %-12s WAPE = %6.2f %%  %s\n", modelo, escenario,
              m["WAPE"], extra))
}

# =============================================================================
# 1. Regresión lineal sobre log(VAL_TOT)
# =============================================================================
cat("\n== Regresión lineal ==\n")
formula_lm <- function(vars) {
  terminos <- vars
  # transformaciones para las variables numéricas muy asimétricas
  terminos[terminos == "dias_perm"] <- "log1p(dias_perm)"
  terminos[terminos == "dias_uci"]  <- "log1p(dias_uci)"
  terminos[terminos == "vol_hosp"]  <- "log1p(vol_hosp)"
  as.formula(paste("log(y) ~", paste(terminos, collapse = " + ")))
}
datos_lm <- cbind(y = y, X)

for (esc in c("Al ingreso", "Al alta")) {
  vars <- vars_validas(X, if (esc == "Al ingreso") VARS_INGRESO else VARS_ALTA,
                       en_train)
  t0 <- Sys.time()
  m_lm <- lm(formula_lm(vars), data = datos_lm[en_train, ],
             model = FALSE, x = FALSE, y = FALSE)
  yhat <- exp(predict(m_lm, newdata = datos_lm[!en_train, ]))
  registrar("Regresión lineal (log)", esc, yhat,
            sprintf("R2 log entrenamiento = %.3f; %.1f min",
                    summary(m_lm)$r.squared,
                    as.numeric(difftime(Sys.time(), t0, units = "mins"))))
  predicciones[[paste0("lm_", ifelse(esc == "Al ingreso", "ingreso", "alta"))]] <- yhat
  # se guarda sin la descomposición QR completa para ahorrar espacio
  m_lm$qr$qr <- NULL; m_lm$residuals <- NULL; m_lm$fitted.values <- NULL
  m_lm$effects <- NULL
  saveRDS(m_lm, file.path("data", "modelos",
                          paste0("lm_", ifelse(esc == "Al ingreso", "ingreso", "alta"), ".rds")))
  rm(m_lm); gc(verbose = FALSE)
}

# =============================================================================
# 2. XGBoost sobre log(VAL_TOT)
# =============================================================================
cat("\n== XGBoost ==\n")
params <- list(objective = "reg:squarederror", eval_metric = "mae",
               eta = 0.08, max_depth = 8, min_child_weight = 10,
               subsample = 0.8, colsample_bytree = 0.8,
               nthread = max(1, parallel::detectCores() - 1))

ajustar_xgb <- function(vars, etiqueta, escenario, guardar = NULL) {
  t0 <- Sys.time()
  vars <- vars_validas(X, vars, en_train)
  M <- matriz_xgb(X, vars)
  fit <- entrenar_xgb(M[en_train, ], y[en_train], params)
  yhat <- exp(predict(fit$modelo, xgb.DMatrix(M[!en_train, ])))
  registrar(etiqueta, escenario, yhat,
            sprintf("%d rondas; %.1f min", fit$rondas,
                    as.numeric(difftime(Sys.time(), t0, units = "mins"))))
  if (!is.null(guardar)) {
    xgb.save(fit$modelo, file.path("data", "modelos", paste0(guardar, ".json")))
    saveRDS(colnames(M), file.path("data", "modelos", paste0(guardar, "_columnas.rds")))
  }
  invisible(yhat)
}

predicciones$xgb_ingreso <- ajustar_xgb(VARS_INGRESO, "XGBoost (log)", "Al ingreso",
                                        guardar = "xgb_ingreso")
predicciones$xgb_alta    <- ajustar_xgb(VARS_ALTA, "XGBoost (log)", "Al alta",
                                        guardar = "xgb_alta")

# =============================================================================
# 3. Ablación: XGBoost "al alta" sin cada variable discutida como proxy
# =============================================================================
if (ABLACION) {
  cat("\n== Ablación (XGBoost al alta sin cada variable) ==\n")
  quitar <- list("sin proc_rea"            = c("proc_rea", "complejidad", "financiamiento"),
                 "sin dias_perm"           = "dias_perm",
                 "sin días y tipo de UCI"  = c("dias_uci", "tipo_uci"))
  for (nm in names(quitar)) {
    ajustar_xgb(setdiff(VARS_ALTA, quitar[[nm]]), paste("XGBoost (log)", nm), "Al alta")
  }
}

# =============================================================================
# Resumen
# =============================================================================
res <- bind_rows(resultados)
write.csv(res, file.path("data", "resultados_modelos.csv"), row.names = FALSE)
saveRDS(predicciones, file.path("data", "predicciones_prueba.rds"))
cat("\n== Resultados en prueba (meta: WAPE < 15 %) ==\n")
print(res[, c("modelo", "escenario", "WAPE", "MAE", "RMSE", "R2")], row.names = FALSE)
