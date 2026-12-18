# =============================================================================
# funciones.R
# Funciones compartidas por los scripts de modelamiento e interpretación.
# =============================================================================

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

metricas <- function(y, yhat) {
  c(WAPE = wape(y, yhat),
    MAE  = mean(abs(y - yhat)),
    RMSE = sqrt(mean((y - yhat)^2)),
    R2   = 1 - sum((y - yhat)^2) / sum((y - mean(y))^2))
}

# -----------------------------------------------------------------------------
# Variables del modelo
#   - "al ingreso": lo que se sabe al admitir al paciente (paciente, hospital,
#     municipio, diagnóstico, procedimiento solicitado).
#   - "al alta": además, lo que se sabe al cerrar la internación (procedimiento
#     realizado, días de estancia, días y tipo de UCI, desenlace).
# Excluidas siempre por ser proxy del costo: VAL_*, US_TOT (ver 04_proxies.R)
# y los conteos de facturación QT_DIARIAS y DIAR_ACOM.
# Las categorías raras se agrupan en "Otro" usando SOLO el conjunto de
# entrenamiento, igual que el volumen de cada hospital.
# -----------------------------------------------------------------------------
preparar_features <- function(acv, en_train, min_n = 200) {
  tr <- acv[en_train, ]

  agrupar <- function(v, etiqueta_na = "Otro") {
    x <- as.character(acv[[v]])
    frec <- table(as.character(tr[[v]]))
    conservar <- names(frec)[frec >= min_n]
    factor(ifelse(is.na(x) | trimws(x) == "", etiqueta_na,
                  ifelse(x %in% conservar, x, "Otro")))
  }
  con_dato <- function(x, etiqueta = "Sin dato") {
    x <- as.character(x)
    x[is.na(x) | trimws(x) == ""] <- etiqueta
    factor(x)
  }
  vol <- table(tr$CNES)
  vol_hosp <- as.numeric(vol[as.character(acv$CNES)])
  vol_hosp[is.na(vol_hosp)] <- 0

  data.frame(
    # --- Al ingreso ---
    edad            = acv$edad,
    sexo            = factor(acv$sexo),
    raza_color      = factor(acv$raza_color),
    caracter_int    = agrupar("caracter_int"),
    especialidad    = agrupar("especialidad"),
    diag3           = factor(acv$diag3),
    proc_solic      = agrupar("PROC_SOLIC"),
    uf_hosp         = factor(acv$uf_hosp),
    nat_juridica    = factor(acv$nat_juridica),
    gestion         = con_dato(acv$GESTAO),
    vol_hosp        = vol_hosp,
    fuera_municipio = acv$fuera_municipio,
    fuera_uf        = acv$fuera_uf,
    mes_inter       = factor(acv$mes_inter),
    dia_semana      = factor(acv$dia_semana),
    n_diag_sec      = acv$n_diag_sec,
    cap_diag_sec1   = agrupar("cap_diag_sec1", "Sin diag. secundario"),
    hta             = acv$hta,
    diabetes        = acv$diabetes,
    fibrilacion     = acv$fibrilacion,
    # --- Al alta ---
    proc_rea        = agrupar("PROC_REA"),
    dias_perm       = acv$DIAS_PERM,
    dias_uci        = acv$UTI_MES_TO,
    tipo_uci        = agrupar("MARCA_UTI"),
    desenlace       = factor(acv$desenlace),
    complejidad     = con_dato(acv$COMPLEX),
    financiamiento  = con_dato(acv$FINANC)
  )
}

VARS_INGRESO <- c("edad", "sexo", "raza_color", "caracter_int", "especialidad",
                  "diag3", "proc_solic", "uf_hosp", "nat_juridica", "gestion",
                  "vol_hosp", "fuera_municipio", "fuera_uf", "mes_inter",
                  "dia_semana", "n_diag_sec", "cap_diag_sec1", "hta",
                  "diabetes", "fibrilacion")
VARS_ALTA <- c(VARS_INGRESO, "proc_rea", "dias_perm", "dias_uci", "tipo_uci",
               "desenlace", "complejidad", "financiamiento")

# Matriz dispersa con variables indicadoras (para XGBoost)
matriz_xgb <- function(X, vars) {
  op <- options(na.action = "na.pass"); on.exit(options(op))
  Matrix::sparse.model.matrix(~ . - 1, data = X[, vars, drop = FALSE])
}

# Registro de evaluación de un modelo XGBoost (cambia entre versiones)
log_xgb <- function(m) {
  l <- tryCatch(m$evaluation_log, error = function(e) NULL)
  if (is.null(l)) l <- attributes(m)$evaluation_log
  l
}

# Entrena XGBoost sobre log(VAL_TOT):
#   1. early stopping con una validación interna (15 % del entrenamiento);
#   2. reentrena con todo el entrenamiento y el número óptimo de rondas.
# Compatible con xgboost 1.7 (watchlist) y 2.x/3.x (evals).
entrenar_xgb <- function(M_tr, y_tr, params, max_rondas = 3000, paciencia = 50,
                         semilla = 2026) {
  set.seed(semilla)
  val <- sample(nrow(M_tr), round(0.15 * nrow(M_tr)))
  d_fit <- xgboost::xgb.DMatrix(M_tr[-val, ], label = log(y_tr[-val]))
  d_val <- xgboost::xgb.DMatrix(M_tr[val, ],  label = log(y_tr[val]))

  args <- list(params = params, data = d_fit, nrounds = max_rondas,
               early_stopping_rounds = paciencia, verbose = 0)
  if (utils::packageVersion("xgboost") >= "2.0.0") {
    args$evals <- list(val = d_val)
  } else {
    args$watchlist <- list(val = d_val)
  }
  m0 <- do.call(xgboost::xgb.train, args)
  registro <- log_xgb(m0)
  rondas <- which.min(registro[[ncol(registro)]])

  d_todo <- xgboost::xgb.DMatrix(M_tr, label = log(y_tr))
  m <- xgboost::xgb.train(params = params, data = d_todo, nrounds = rondas,
                          verbose = 0)
  list(modelo = m, rondas = rondas,
       mae_log_val = min(registro[[ncol(registro)]]))
}

# Quita variables sin variación en entrenamiento (un solo valor)
vars_validas <- function(X, vars, en_train) {
  ok <- vapply(vars, function(v) length(unique(X[en_train, v])) > 1, logical(1))
  if (any(!ok)) cat("  Variables sin variación (se omiten):",
                    paste(vars[!ok], collapse = ", "), "\n")
  vars[ok]
}
