# =============================================================================
# Taller 3 · 05 Entrenamiento, evaluación y comparación de modelos
# -----------------------------------------------------------------------------
# Partición: 80 % entrenamiento / 20 % prueba, aleatoria con semilla fija.
# La prueba no se usa para nada hasta la evaluación final: la selección de
# hiperparámetros se hace con validación cruzada de 5 pliegues en entrenamiento.
# Validación adicional temporal: entrenar con 2024 y evaluar en 2025.
#
# Modelos: (0) línea base: mediana; (1) regresión lineal sobre log(costo);
# (2) árbol de decisión (rpart); (3) Random Forest (ranger); (4) XGBoost con
# pérdida cuadrática y con pérdida absoluta.
#
# Entrada : datos/sih_limpio.rds
# Salidas : resultados/modelos.rds, resultados/modelo_final.rds
# Uso:  Rscript R/05_modelos.R
# =============================================================================

source("R/00_config.R")
source("R/funciones_modelo.R")
suppressPackageStartupMessages({ library(xgboost); library(ranger); library(rpart) })

base <- readRDS(ARCHIVO_BASE_LIMPIA)
setDT(base)
NT <- max(1, parallel::detectCores() - 1)
out <- list()

set.seed(SEMILLA)
idx_tr <- sample(nrow(base), floor(0.8 * nrow(base)))
tr <- base[idx_tr]; te <- base[-idx_tr]
out$n <- c(entrenamiento = nrow(tr), prueba = nrow(te))
msg("Entrenamiento: ", nrow(tr), " | prueba: ", nrow(te))

vars <- VARS_COMPLETO
p_tr <- preparar_x(tr, vars)
p_te <- preparar_x(te, vars, p_tr$niveles)
Xtr <- matriz_xgb(p_tr$x); Xte <- alinear(matriz_xgb(p_te$x), colnames(Xtr))
ytr <- tr$VAL_TOT; yte <- te$VAL_TOT

# Para lm, rpart y ranger: imputación de numéricas con la mediana de entrenamiento
imputar <- function(x, med) {
  for (v in names(med)) { x[[v]][is.na(x[[v]])] <- med[[v]] }
  x
}
num_vars <- names(Filter(is.numeric, p_tr$x))
medianas <- lapply(p_tr$x[num_vars], median, na.rm = TRUE)
dtr <- imputar(p_tr$x, medianas); dte <- imputar(p_te$x, medianas)
# Se quitan las variables sin variación en entrenamiento (lm no las admite)
con_var <- names(dtr)[sapply(dtr, function(v) length(unique(v)) > 1)]
dtr <- droplevels(dtr[, con_var, drop = FALSE]); dte <- dte[, con_var, drop = FALSE]
for (v in names(Filter(is.factor, dtr))) {
  x <- as.character(dte[[v]]); x[!x %in% levels(dtr[[v]])] <- levels(dtr[[v]])[1]
  dte[[v]] <- factor(x, levels = levels(dtr[[v]]))
}

resultados <- list()
preds <- data.table(y = yte)

# ---- (0) Línea base ------------------------------------------------------------------
preds$base_mediana <- median(ytr)
resultados$base <- metricas(yte, preds$base_mediana, "Línea base (mediana)", "prueba")

# ---- (1) Regresión lineal sobre log(VAL_TOT) ----------------------------------------
# Se predice en log y se vuelve a reales con el factor de corrección de Duan.
t0 <- Sys.time()
dtr_lm <- dtr; dtr_lm$y_log <- log(ytr)
fit_lm <- lm(y_log ~ ., data = dtr_lm)
smear <- mean(exp(residuals(fit_lm)))
# La predicción en log se acota al rango observado en entrenamiento: sin esto,
# valores extremos de los predictores (p. ej. estancias muy largas) producen
# predicciones absurdas al volver a reales con exp().
pred_log <- pmin(pmax(predict(fit_lm, newdata = dte), min(dtr_lm$y_log)), max(dtr_lm$y_log))
preds$lineal <- exp(pred_log)   # mediana condicional
resultados$lineal <- metricas(yte, preds$lineal, "Regresión lineal (log)", "prueba")
out$tiempo_lm <- difftime(Sys.time(), t0, units = "secs")

# ---- (2) Árbol de decisión ---------------------------------------------------------
t0 <- Sys.time()
dtr_y <- dtr; dtr_y$y <- ytr
fit_tree <- rpart(y ~ ., data = dtr_y, method = "anova",
                  control = rpart.control(cp = 1e-4, minbucket = 50, xval = 5, maxdepth = 15))
cpt <- as.data.table(fit_tree$cptable)
cp_opt <- cpt[xerror <= min(xerror) + xstd[which.min(xerror)], CP][1]   # regla 1-SE
fit_tree <- prune(fit_tree, cp = cp_opt)
preds$arbol <- predict(fit_tree, newdata = dte)
resultados$arbol <- metricas(yte, preds$arbol, "Árbol de decisión", "prueba")
out$arbol_hojas <- sum(fit_tree$frame$var == "<leaf>")
out$tiempo_arbol <- difftime(Sys.time(), t0, units = "secs")

# ---- (3) Random Forest -------------------------------------------------------------
# Muestra de hasta 200 mil filas de entrenamiento para que quepa en memoria.
t0 <- Sys.time()
set.seed(SEMILLA)
i_rf <- sample(nrow(dtr), min(nrow(dtr), 200000))
grid_rf <- CJ(mtry = c(6, 12), min.node.size = c(5, 20))
grid_rf$oob_mae <- sapply(seq_len(nrow(grid_rf)), function(i) {
  f <- ranger(x = dtr[i_rf, ], y = ytr[i_rf], num.trees = 150, mtry = grid_rf$mtry[i],
              min.node.size = grid_rf$min.node.size[i], num.threads = NT, seed = SEMILLA,
              respect.unordered.factors = "order")
  mean(abs(f$predictions - ytr[i_rf]))
})
mejor_rf <- grid_rf[which.min(oob_mae)]
fit_rf <- ranger(x = dtr[i_rf, ], y = ytr[i_rf], num.trees = 400, mtry = mejor_rf$mtry,
                 min.node.size = mejor_rf$min.node.size, importance = "impurity",
                 respect.unordered.factors = "order",
                 num.threads = NT, seed = SEMILLA)
preds$rf <- predict(fit_rf, data = dte, num.threads = NT)$predictions
resultados$rf <- metricas(yte, preds$rf, "Random Forest", "prueba")
out$grid_rf <- grid_rf
out$tiempo_rf <- difftime(Sys.time(), t0, units = "secs")

# ---- (4) XGBoost --------------------------------------------------------------------
# Pequeña grilla con validación cruzada de 5 pliegues en entrenamiento. La
# pérdida absoluta apunta a la mediana condicional, que es lo que minimiza el
# WAPE; la cuadrática, a la media.
t0 <- Sys.time()
grid_xgb <- CJ(objective = c("reg:squarederror", "reg:absoluteerror"), max_depth = c(6, 10))
fits <- lapply(seq_len(nrow(grid_xgb)), function(i) {
  msg("XGBoost ", grid_xgb$objective[i], " profundidad ", grid_xgb$max_depth[i])
  entrenar_xgb(Xtr, ytr, list(objective = grid_xgb$objective[i], max_depth = grid_xgb$max_depth[i],
                              eta = 0.05), nthread = NT)
})
grid_xgb$nrounds <- sapply(fits, `[[`, "nrounds")
grid_xgb$cv_WAPE <- sapply(fits, `[[`, "cv_wape")
out$grid_xgb <- grid_xgb
print(grid_xgb)
for (obj in unique(grid_xgb$objective)) {
  i <- grid_xgb[, which(objective == obj)][which.min(grid_xgb[objective == obj, cv_WAPE])]
  nm <- if (obj == "reg:squarederror") "xgb_cuadratica" else "xgb_absoluta"
  preds[[nm]] <- predecir_xgb(fits[[i]], Xte)
  resultados[[nm]] <- metricas(yte, preds[[nm]],
                               paste0("XGBoost (", sub("reg:", "", obj), ", prof. ", grid_xgb$max_depth[i], ")"), "prueba")
}
i_final <- which.min(grid_xgb$cv_WAPE)          # se elige por CV, no por la prueba
fit_final <- fits[[i_final]]
out$tiempo_xgb <- difftime(Sys.time(), t0, units = "secs")

out$comparacion <- rbindlist(resultados)[order(WAPE)]
print(out$comparacion)

# Métricas en entrenamiento del modelo final (para ver sobreajuste)
pred_tr_final <- predecir_xgb(fit_final, Xtr)
out$final_train_vs_test <- rbind(
  metricas(ytr, pred_tr_final, "XGBoost final", "entrenamiento"),
  metricas(yte, predecir_xgb(fit_final, Xte), "XGBoost final", "prueba"),
  data.table(modelo = "XGBoost final", conjunto = "validación cruzada (5 pliegues)",
             WAPE = fit_final$cv_wape, MAE = fit_final$cv_mae, RMSE = NA, R2 = NA))

# ---- Errores del modelo final por grupos -------------------------------------------
te[, pred := predecir_xgb(fit_final, Xte)]
por_grupo <- function(var) te[, .(n = .N, costo_medio = mean(VAL_TOT), WAPE = wape(VAL_TOT, pred)), by = c(var)][order(-n)]
out$error_grupos <- list(region = por_grupo("region"), caracter = por_grupo("caracter"),
                         uti = por_grupo("uso_uti"), extremo = por_grupo("extremo"),
                         desenlace = por_grupo("desenlace"), anio = por_grupo("anio_cmpt"))
te[, decil_costo := cut(VAL_TOT, unique(quantile(VAL_TOT, 0:10 / 10)), include.lowest = TRUE, labels = FALSE)]
out$error_deciles <- te[, .(n = .N, real_medio = mean(VAL_TOT), pred_medio = mean(pred),
                            WAPE = wape(VAL_TOT, pred)), by = decil_costo][order(decil_costo)]
out$costo_total_test <- te[, .(real = sum(VAL_TOT), predicho = sum(pred), dif_pct = 100 * (sum(pred) / sum(VAL_TOT) - 1))]

# ---- Validación temporal: entrenar 2024, evaluar 2025 -----------------------------------
msg("Validación temporal")
t24 <- base[anio_cmpt == 2024]; t25 <- base[anio_cmpt == 2025]
p24 <- preparar_x(t24, vars); X24 <- matriz_xgb(p24$x)
X25 <- alinear(matriz_xgb(preparar_x(t25, vars, p24$niveles)$x), colnames(X24))
dtr24 <- xgb.DMatrix(X24, label = t24$VAL_TOT)
set.seed(SEMILLA)
bst24 <- xgb.train(params = fit_final$params, data = dtr24, nrounds = fit_final$nrounds, verbose = 0)
pred25 <- predict(bst24, xgb.DMatrix(X25))
out$temporal <- metricas(t25$VAL_TOT, pred25, "XGBoost entrenado con 2024", "2025 completo")

# ---- Modelo solo con información al ingreso (¿se puede anticipar?) -----------------
msg("Modelo al ingreso")
pi_tr <- preparar_x(tr, VARS_INGRESO); Xi_tr <- matriz_xgb(pi_tr$x)
Xi_te <- alinear(matriz_xgb(preparar_x(te, VARS_INGRESO, pi_tr$niveles)$x), colnames(Xi_tr))
fit_ing <- entrenar_xgb(Xi_tr, ytr, modifyList(fit_final$params, list()), nthread = NT)
out$ingreso <- metricas(yte, predecir_xgb(fit_ing, Xi_te), "XGBoost solo con información al ingreso", "prueba")

out$preds_test <- preds
out$importancia_rf <- sort(fit_rf$variable.importance, decreasing = TRUE)
out$arbol <- fit_tree
saveRDS(out, file.path(DIR_RES, "modelos.rds"))

# Modelo final y lo necesario para SHAP
saveRDS(list(fit = fit_final, niveles = p_tr$niveles, vars = vars,
             var_de_col = attr(Xtr, "variable"),
             Xte = Xte, x_te = p_te$x, te = te[, .(N_AIH, VAL_TOT, pred, proc_rea, proc_nombre,
                                                   DIAS_PERM, dias_uti, edad, sexo, uf_hosp, desenlace, caracter)]),
        file.path(DIR_RES, "modelo_final.rds"))
xgb.save(fit_final$modelo, file.path(DIR_RES, "xgb_final.json"))
msg("Modelos listos. WAPE final en prueba: ", round(wape(yte, te$pred), 2), " %")
