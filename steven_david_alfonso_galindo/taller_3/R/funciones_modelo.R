# =============================================================================
# Taller 3 · Funciones para preparar datos y entrenar modelos
# =============================================================================

# Conjuntos de predictores ------------------------------------------------------
# "ingreso": lo que se sabe al momento de autorizar la internación.
VARS_INGRESO <- c("edad", "sexo", "raza", "caracter", "espec_cama", "uf_hosp", "region",
                  "fuera_municipio", "fuera_uf", "mes", "dia_semana", "fin_semana",
                  "cid_sub", VARS_CID, "n_diag_sec",
                  "cap_diag_sec", "proc_sol", "nat_jur", "gestion", "tipo_unidad",
                  "camas_total", "camas_uti", "hosp_tiene_uti", "vol_hosp",
                  "pob_mun_res", "pob_mun_hosp")
# "completo" (modelo final): agrega lo que ocurrió en la internación, sin
# ninguna variable que contenga o reconstruya el valor pagado.
VARS_COMPLETO <- c(VARS_INGRESO, "proc_rea", "proc_cambio", "DIAS_PERM", "dias_uti",
                   "uso_uti", "desenlace", "complejidad", "financ", "n_registros_aih")

# Proxies directas: componentes del costo, el costo en otra unidad o los puntos
# con que se calcula. Solo se usan para MOSTRAR que reconstruyen VAL_TOT.
VARS_PROXY_DIRECTAS <- c("VAL_SH", "VAL_SP", "VAL_UTI", "US_TOT", "TOT_PT_SP")
# Cantidades facturadas: se evalúan y se excluyen (ver 03_proxies.R)
VARS_PROXY_CANTIDAD <- c("QT_DIARIAS", "DIAR_ACOM")

# Agrupa categorías poco frecuentes (aprendido solo en entrenamiento) -------
top_niveles <- function(x, k = 30, min_n = 50) {
  t <- sort(table(x), decreasing = TRUE)
  names(t)[seq_len(min(k, length(t)))][t[seq_len(min(k, length(t)))] >= min_n]
}

preparar_x <- function(d, vars, niveles = NULL, k_alta = 30) {
  d <- as.data.frame(d)[, vars, drop = FALSE]
  cat_vars <- vars[sapply(d, function(v) is.character(v) || is.factor(v))]
  if (is.null(niveles)) {
    niveles <- lapply(setNames(cat_vars, cat_vars), function(v) {
      k <- if (v %in% c("proc_rea", "proc_sol")) k_alta else 60
      top_niveles(as.character(d[[v]]), k = k, min_n = 30)
    })
  }
  for (v in cat_vars) {
    x <- as.character(d[[v]])
    x[is.na(x)] <- "Sin dato"
    x[!x %in% niveles[[v]]] <- "Otros"
    d[[v]] <- factor(x, levels = unique(c(niveles[[v]], "Otros", "Sin dato")))
  }
  list(x = d, niveles = niveles)
}

# Matriz numérica (one-hot completo) y mapa columna -> variable original
matriz_xgb <- function(x) {
  mf <- model.frame(~ ., data = x, na.action = na.pass)
  mm <- model.matrix(~ . - 1, data = mf, na.action = na.pass,
                     contrasts.arg = lapply(Filter(is.factor, x), contrasts, contrasts = FALSE))
  asg <- attr(mm, "assign")
  attr(mm, "variable") <- names(x)[asg]
  mm
}

# Alinea columnas de prueba con las de entrenamiento
alinear <- function(mm, cols) {
  faltan <- setdiff(cols, colnames(mm))
  if (length(faltan)) mm <- cbind(mm, matrix(0, nrow(mm), length(faltan), dimnames = list(NULL, faltan)))
  mm[, cols, drop = FALSE]
}

# XGBoost robusto a versiones 1.7 y 3.x ---------------------------------------
mejor_iter <- function(cv) {
  b <- cv$best_iteration
  if (is.null(b)) b <- cv$early_stop$best_iteration
  if (is.null(b)) b <- nrow(cv$evaluation_log)
  b
}

entrenar_xgb <- function(X, y, params, nrounds_max = 2000, nfold = 5, seed = SEMILLA,
                         nthread = max(1, parallel::detectCores() - 1)) {
  set.seed(seed)
  dtr <- xgboost::xgb.DMatrix(X, label = y, nthread = nthread)
  params <- modifyList(list(eta = 0.05, max_depth = 6, subsample = 0.8,
                            colsample_bytree = 0.8, min_child_weight = 5,
                            objective = "reg:squarederror", eval_metric = "mae",
                            nthread = nthread), params)
  cv <- xgboost::xgb.cv(params = params, data = dtr, nrounds = nrounds_max, nfold = nfold,
                        early_stopping_rounds = 50, verbose = FALSE)
  n <- mejor_iter(cv)
  log <- as.data.frame(cv$evaluation_log)
  cv_mae <- log[n, grep("^test.*mae.*mean$", names(log))[1]]
  set.seed(seed)
  bst <- xgboost::xgb.train(params = params, data = dtr, nrounds = n, verbose = 0)
  list(modelo = bst, nrounds = n, cv_mae = cv_mae, cv_wape = 100 * cv_mae / mean(y),
       params = params, columnas = colnames(X))
}

predecir_xgb <- function(fit, X) {
  predict(fit$modelo, xgboost::xgb.DMatrix(alinear(X, fit$columnas)))
}

# Ajuste rápido para comparar conjuntos de variables (proxies) ---------------
ajuste_rapido <- function(tr, te, vars, y = "VAL_TOT", params = list()) {
  p <- preparar_x(tr, vars)
  Xtr <- matriz_xgb(p$x)
  Xte <- matriz_xgb(preparar_x(te, vars, p$niveles)$x)
  fit <- entrenar_xgb(Xtr, tr[[y]], modifyList(list(eta = 0.1, max_depth = 6), params),
                      nrounds_max = 600, nfold = 3)
  pred <- predecir_xgb(fit, Xte)
  list(fit = fit, pred = pred, wape = wape(te[[y]], pred))
}
