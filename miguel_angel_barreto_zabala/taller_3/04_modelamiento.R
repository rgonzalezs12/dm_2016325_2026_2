# ==============================================================================
# Taller 3 - Mineria de Datos (2016325)
# Script 04: Modelamiento predictivo de VAL_TOT (sin variables proxy),
#            comparacion de 5 familias de modelos, validacion temporal 2024->2025
#            y analisis de sensibilidad ex-ante (al ingreso)
# ==============================================================================
# Meta obligatoria del taller: WAPE < 15% en conjunto de prueba no usado
# para entrenar ni ajustar hiperparametros, sin ninguna variable proxy.
# ==============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(dplyr)
  library(ggplot2)
  library(scales)
  library(patchwork)
  library(Matrix)
  library(glmnet)
  library(rpart)
  library(ranger)
  library(xgboost)
  library(lightgbm)
})

get_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/")))
  }
  return(getwd())
}

BASE_DIR    <- get_script_dir()
DATA_DIR    <- file.path(BASE_DIR, "data")
OUT_TAB_DIR <- file.path(BASE_DIR, "output", "tablas")
OUT_FIG_DIR <- file.path(BASE_DIR, "output", "figuras")
dir.create(OUT_TAB_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG_DIR, recursive = TRUE, showWarnings = FALSE)

# Metricas de evaluacion
eval_metricas <- function(y, yhat, modelo = "") {
  yhat <- pmax(0, as.numeric(yhat))
  y    <- as.numeric(y)
  data.table(
    modelo         = modelo,
    WAPE_pct       = round(100 * sum(abs(y - yhat)) / sum(y), 3),
    MAE_BRL        = round(mean(abs(y - yhat)), 2),
    MedAE_BRL      = round(median(abs(y - yhat)), 2),
    RMSE_BRL       = round(sqrt(mean((y - yhat)^2)), 2),
    R2             = round(1 - sum((y - yhat)^2) / sum((y - mean(y))^2), 4),
    MAPE_pct       = round(100 * mean(abs(y - yhat) / pmax(y, 1)), 2),
    Sesgo_tot_pct  = round(100 * (sum(yhat) - sum(y)) / sum(y), 3)
  )
}

# ==============================================================================
# 1. CARGA DE BASE LIMPIA Y VERIFICACION DE AUSENCIA DE PROXIES
# ==============================================================================
dt <- as.data.table(readRDS(file.path(DATA_DIR, "sih_d25_limpio.rds")))

proxies_prohibidas <- c(
  "VAL_SH", "VAL_SP", "US_TOT", "VAL_UTI", "VAL_UCI",
  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
  "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
  "TOT_PT_SP", "QT_DIARIAS"
)
stopifnot(length(intersect(proxies_prohibidas, names(dt))) == 0)
cat(sprintf("Base limpia cargada: %s internaciones (0 proxies monetarias).\n",
            format(nrow(dt), big.mark = ",")))

# ==============================================================================
# 2. PARTICION ESTRATIFICADA: TRAIN (80% -> 64% FIT / 16% VAL) Y TEST (20%)
# ==============================================================================
set.seed(2026)
dt[, estrato := paste0(ANO_CMPT, "_", cut(VAL_TOT, breaks = quantile(VAL_TOT, probs = seq(0, 1, 0.1)),
                                          include.lowest = TRUE, labels = FALSE))]
idx_test <- dt[, .I[sample(.N, size = max(1L, round(0.20 * .N)))], by = estrato]$V1
idx_train_full <- setdiff(seq_len(nrow(dt)), idx_test)

# Sub-particion dentro de train para early stopping y seleccion de hiperparametros
set.seed(2027)
dt_tr_tmp <- dt[idx_train_full, .(estrato)]
rel_val <- dt_tr_tmp[, .I[sample(.N, size = max(1L, round(0.20 * .N)))], by = estrato]$V1
idx_val <- idx_train_full[rel_val]
idx_fit <- setdiff(idx_train_full, idx_val)
dt[, estrato := NULL]

cat(sprintf("Particion -> Fit: %s | Validacion: %s | Prueba (holdout): %s\n",
            format(length(idx_fit), big.mark = ","),
            format(length(idx_val), big.mark = ","),
            format(length(idx_test), big.mark = ",")))

# ==============================================================================
# 3. CODIFICACION OUT-OF-FOLD (SIN FUGA) PARA ALTA CARDINALIDAD Y MATRIZ FINAL
# ==============================================================================
# Variables de alta cardinalidad (PROC_REA, PROC_SOLIC, CNES, MUNIC_MOV) se
# representan mediante:
#   a) Frecuencia logaritmica calculada estrictamente en train (sin usar VAL_TOT).
#   b) Target encoding suavizado out-of-fold (5 folds dentro de train, suavizado
#      bayesiano empirico m = 20) ajustado exclusivamente en train.
# Los valores faltantes numericos se imputan con la mediana de train.

construir_features <- function(df_all, idx_tr, idx_te, modo = c("completo", "ex_ante")) {
  modo <- match.arg(modo)
  tr <- copy(df_all[idx_tr])
  te <- copy(df_all[idx_te])

  # Imputacion con medianas estrictamente de train
  num_imp <- c("EDAD_ANIOS", "DIAS_PERM", "UTI_MES_TO", "DIAR_ACOM",
               "PROP_UTI_ESTANCIA", "N_DIAGSEC", "DIST_HOSP_KM",
               "LOG_POB_MUNIC_HOSP", "CNES_LEITOS_TOT", "CNES_LEITOS_SUS",
               "CNES_LEITOS_QUIR", "CNES_LEITOS_UTI", "CNES_PROP_SUS")
  num_imp <- intersect(num_imp, names(tr))
  for (col in num_imp) {
    med_tr <- median(tr[[col]], na.rm = TRUE)
    if (is.na(med_tr)) med_tr <- 0
    tr[is.na(get(col)), (col) := med_tr]
    te[is.na(get(col)), (col) := med_tr]
  }
  for (bcol in c("CNES_ES_ENSENANZA", "CNES_TIENE_URGEMERG", "CNES_TIENE_CENTRCIR",
                 "CNES_TIENE_CENTROBS", "CNES_TIENE_UTI", "USO_UTI", "TIENE_ACOMP",
                 "TIENE_DIAGSEC", "TIENE_ANEMIA_SEC", "TIENE_COMPL_ADQ",
                 "TIENE_INFEHOSP", "CAMBIO_PROCEDIMIENTO", "MORTE",
                 "FUERA_MUNICIPIO", "FUERA_UF", "FIN_SEMANA_INTER", "ES_2025")) {
    if (bcol %in% names(tr)) {
      tr[is.na(get(bcol)), (bcol) := 0L]
      te[is.na(get(bcol)), (bcol) := 0L]
    }
  }

  # Out-of-fold target encoding (5 folds dentro de train) + log-volumen en train
  set.seed(2026)
  folds <- sample(rep(1:5, length.out = nrow(tr)))
  global_mean <- mean(tr$VAL_TOT)
  global_med  <- median(tr$VAL_TOT)

  oof_encode <- function(col, m = 20, prefix = "TE_") {
    col_te_mean <- paste0(prefix, col)
    col_vol     <- paste0("LOG_VOL_", col)
    tr[, (col_te_mean) := NA_real_]
    for (k in 1:5) {
      in_k <- which(folds != k)
      out_k <- which(folds == k)
      stats_k <- tr[in_k, .(n = .N, s = sum(VAL_TOT)), by = col]
      stats_k[, enc := (s + m * global_mean) / (n + m)]
      vals <- stats_k$enc[match(tr[[col]][out_k], stats_k[[col]])]
      vals[is.na(vals)] <- global_mean
      tr[out_k, (col_te_mean) := vals]
    }
    stats_full <- tr[, .(n = .N, s = sum(VAL_TOT)), by = col]
    stats_full[, enc := (s + m * global_mean) / (n + m)]

    vals_te <- stats_full$enc[match(te[[col]], stats_full[[col]])]
    vals_te[is.na(vals_te)] <- global_mean
    te[, (col_te_mean) := vals_te]

    vol_tr <- log1p(stats_full$n[match(tr[[col]], stats_full[[col]])])
    vol_te <- log1p(stats_full$n[match(te[[col]], stats_full[[col]])])
    vol_te[is.na(vol_te)] <- 0
    tr[, (col_vol) := vol_tr]
    te[, (col_vol) := vol_te]
  }

  oof_encode("CNES", m = 20)
  oof_encode("PROC_SOLIC", m = 15)
  oof_encode("UF_HOSP", m = 20)
  oof_encode("UF_ZI_COD", m = 20)
  oof_encode("MUNIC_MOV", m = 20)
  if (modo == "completo") {
    oof_encode("PROC_REA", m = 15)
    # Interaccion clave de politica tarifaria SUS (procedimiento x tipo de financiamiento FAEC/MAC)
    tr[, PROC_X_FINANC := paste0(PROC_REA, "__", FAEC_TP_DESC)]
    te[, PROC_X_FINANC := paste0(PROC_REA, "__", FAEC_TP_DESC)]
    oof_encode("PROC_X_FINANC", m = 15)
    # Interaccion hospital x financiamiento (captura adhesion del hospital al PNRF/FAEC)
    tr[, CNES_X_FINANC := paste0(CNES, "__", FINANC_DESC)]
    te[, CNES_X_FINANC := paste0(CNES, "__", FINANC_DESC)]
    oof_encode("CNES_X_FINANC", m = 15)
  }

  # Variables categoricas de baja/media cardinalidad (one-hot limpio basado en niveles de train)
  cat_cols <- if (modo == "completo") {
    c("SUBTIPO_D25", "CAR_INT_DESC", "ESPEC_DESC", "COMPLEX_DESC",
      "FINANC_DESC", "FAEC_TP_DESC", "REGCT_COD", "GESTAO_DESC", "GESTOR_TP_C",
      "NAT_JUR_GRUPO", "REGION_HOSP", "RACA_COR_DESC", "DESENLACE_DESC",
      "DIAGSEC1_CAPITULO", "CNES_TIPO_UNID", "GRUPO_PROC_REA")
  } else {
    c("SUBTIPO_D25", "CAR_INT_DESC", "ESPEC_DESC", "COMPLEX_DESC",
      "FINANC_DESC", "FAEC_TP_DESC", "REGCT_COD", "GESTAO_DESC",
      "NAT_JUR_GRUPO", "REGION_HOSP", "RACA_COR_DESC", "CNES_TIPO_UNID")
  }

  num_cols <- if (modo == "completo") {
    c(
      "TE_PROC_REA", "LOG_VOL_PROC_REA", "TE_PROC_X_FINANC", "TE_CNES_X_FINANC",
      "TE_PROC_SOLIC", "TE_CNES", "LOG_VOL_CNES", "TE_UF_HOSP", "TE_UF_ZI_COD", "TE_MUNIC_MOV",
      "DIAS_PERM", "UTI_MES_TO", "USO_UTI", "PROP_UTI_ESTANCIA",
      "DIAR_ACOM", "TIENE_ACOMP", "MORTE", "CAMBIO_PROCEDIMIENTO",
      "EDAD_ANIOS", "N_DIAGSEC", "TIENE_DIAGSEC", "TIENE_ANEMIA_SEC",
      "TIENE_COMPL_ADQ", "TIENE_INFEHOSP",
      "FUERA_MUNICIPIO", "FUERA_UF", "DIST_HOSP_KM", "LOG_POB_MUNIC_HOSP",
      "CNES_LEITOS_TOT", "CNES_LEITOS_SUS", "CNES_LEITOS_QUIR",
      "CNES_LEITOS_UTI", "CNES_PROP_SUS", "CNES_TIENE_UTI",
      "CNES_ES_ENSENANZA", "CNES_TIENE_URGEMERG", "CNES_TIENE_CENTRCIR",
      "MES_CMPT", "DIA_SEMANA_INTER", "FIN_SEMANA_INTER", "ES_2025"
    )
  } else {
    c(
      "TE_PROC_SOLIC", "LOG_VOL_PROC_SOLIC", "TE_CNES", "LOG_VOL_CNES",
      "TE_UF_HOSP", "TE_UF_ZI_COD", "TE_MUNIC_MOV",
      "EDAD_ANIOS", "FUERA_MUNICIPIO", "FUERA_UF", "DIST_HOSP_KM", "LOG_POB_MUNIC_HOSP",
      "CNES_LEITOS_TOT", "CNES_LEITOS_SUS", "CNES_LEITOS_QUIR",
      "CNES_LEITOS_UTI", "CNES_PROP_SUS", "CNES_TIENE_UTI",
      "CNES_ES_ENSENANZA", "CNES_TIENE_URGEMERG", "CNES_TIENE_CENTRCIR",
      "MES_CMPT", "DIA_SEMANA_INTER", "FIN_SEMANA_INTER", "ES_2025"
    )
  }
  num_cols <- intersect(num_cols, names(tr))

  # Asegurar niveles identicos entre train y test para dummies y descartar factores constantes (<2 niveles)
  cat_cols_ok <- character()
  for (cc in cat_cols) {
    v_tr <- as.character(tr[[cc]])
    v_te <- as.character(te[[cc]])
    v_tr[is.na(v_tr) | v_tr == ""] <- "Sin_info"
    v_te[is.na(v_te) | v_te == ""] <- "Sin_info"
    lvls <- sort(unique(v_tr))
    if (length(lvls) < 2L) next
    v_te[!v_te %in% lvls] <- lvls[1]
    tr[, (cc) := factor(v_tr, levels = lvls)]
    te[, (cc) := factor(v_te, levels = lvls)]
    cat_cols_ok <- c(cat_cols_ok, cc)
  }
  cat_cols <- cat_cols_ok

  f_str <- paste("~ 0 +", paste(c(num_cols, cat_cols), collapse = " + "))
  # Matriz numerica densa (pocas columnas ~85, muy rapida para XGBoost, LightGBM, Ranger, GLMNET)
  X_tr <- model.matrix(as.formula(f_str), data = tr)
  X_te <- model.matrix(as.formula(f_str), data = te)

  # Alinear columnas exactas y sanitizar nombres para compatibilidad JSON con LightGBM
  cols_com <- intersect(colnames(X_tr), colnames(X_te))
  X_tr <- X_tr[, cols_com, drop = FALSE]
  X_te <- X_te[, cols_com, drop = FALSE]
  clean_cn <- make.unique(gsub("[^A-Za-z0-9_]+", "_", cols_com), sep = "_")
  colnames(X_tr) <- clean_cn
  colnames(X_te) <- clean_cn

  # Tambien devolver data.frame con categoricas nativas (para LightGBM y rpart)
  df_cols <- c(num_cols, cat_cols)
  list(
    X_tr = X_tr, X_te = X_te,
    y_tr = tr$VAL_TOT, y_te = te$VAL_TOT,
    df_tr = tr[, ..df_cols], df_te = te[, ..df_cols],
    cat_cols = cat_cols, num_cols = num_cols
  )
}

cat("\nConstruyendo matrices de predictores (sin fuga de informacion)...\n")
# 1) Matrices para ajuste/validacion (fit vs val)
ds_fv <- construir_features(dt, idx_fit, idx_val, modo = "completo")
# 2) Matrices finales (train_full vs test holdout)
ds_ft <- construir_features(dt, idx_train_full, idx_test, modo = "completo")

cat(sprintf("Dimension matriz de modelamiento: %s x %d predictores.\n",
            format(nrow(ds_ft$X_tr), big.mark = ","), ncol(ds_ft$X_tr)))

# ==============================================================================
# 4. ENTRENAMIENTO Y COMPARACION DE 5 MODELOS DISTINTOS (Seccion 4.5)
# ==============================================================================
cat("\n======================================================================\n")
cat("ENTRENANDO Y COMPARANDO 5 FAMILIAS DE MODELOS (META: WAPE < 15%)\n")
cat("======================================================================\n")

res_modelos <- list()
preds_test  <- list()

# --- MODELO 1: Regresion Penalizada Elastic Net (glmnet en escala log1p) ---
cat("\n[1/5] Entrenando Regresion Regularizada Elastic Net (glmnet, escala log)...\n")
set.seed(2026)
cv_glm <- cv.glmnet(
  x = ds_ft$X_tr, y = log1p(ds_ft$y_tr),
  alpha = 0.5, nfolds = 5, type.measure = "mae"
)
# Factor de correccion de Duan (smearing) calculado en train para evitar sesgo al volver a R$
log_pred_tr <- as.numeric(predict(cv_glm, newx = ds_ft$X_tr, s = "lambda.min"))
smearing <- mean(exp(log1p(ds_ft$y_tr) - log_pred_tr))
pred_glm <- pmax(0, exp(as.numeric(predict(cv_glm, newx = ds_ft$X_te, s = "lambda.min"))) * smearing - 1)
# Recortar predicciones explosivas si hubiera en escala exp (por seguridad numerica)
pred_glm <- pmin(pred_glm, max(ds_ft$y_tr) * 1.5)

res_modelos[[1]] <- eval_metricas(ds_ft$y_te, pred_glm, "1. Regresion Elastic Net (log-lineal)")
preds_test[["glmnet"]] <- pred_glm
print(res_modelos[[1]])

# --- MODELO 2: Arbol de Decision (rpart) ---
cat("\n[2/5] Entrenando Arbol de Decision (rpart)...\n")
df_rpart_tr <- cbind(VAL_TOT = ds_ft$y_tr, as.data.frame(ds_ft$df_tr))
df_rpart_te <- as.data.frame(ds_ft$df_te)
mod_rpart <- rpart(
  VAL_TOT ~ ., data = df_rpart_tr,
  method = "anova",
  control = rpart.control(cp = 0.0005, maxdepth = 12, minsplit = 50)
)
pred_rpart <- pmax(0, predict(mod_rpart, newdata = df_rpart_te))
res_modelos[[2]] <- eval_metricas(ds_ft$y_te, pred_rpart, "2. Arbol de Decision (rpart)")
preds_test[["rpart"]] <- pred_rpart
print(res_modelos[[2]])

# --- MODELO 3: Random Forest (ranger) ---
cat("\n[3/5] Entrenando Random Forest (ranger, 300 arboles)...\n")
set.seed(2026)
mod_rf <- ranger(
  dependent.variable.name = "VAL_TOT",
  data = df_rpart_tr,
  num.trees = 300,
  min.node.size = 15,
  max.depth = 18,
  num.threads = 4,
  seed = 2026
)
pred_rf <- pmax(0, predict(mod_rf, data = df_rpart_te)$predictions)
res_modelos[[3]] <- eval_metricas(ds_ft$y_te, pred_rf, "3. Random Forest (ranger)")
preds_test[["ranger"]] <- pred_rf
print(res_modelos[[3]])

# --- MODELO 4: LightGBM (boosting con perdida L1 / MAE alineada con WAPE) ---
cat("\n[4/5] Entrenando LightGBM (L1 / MAE, tuning con early stopping en validacion)...\n")
d_lgb_fit <- lgb.Dataset(data = ds_fv$X_tr, label = ds_fv$y_tr,
                         params = list(feature_pre_filter = FALSE))
d_lgb_val <- lgb.Dataset.create.valid(d_lgb_fit, data = ds_fv$X_te, label = ds_fv$y_te)

grid_lgb <- list(
  list(num_leaves = 63L,  learning_rate = 0.06, min_data_in_leaf = 30L, feature_fraction = 0.8),
  list(num_leaves = 127L, learning_rate = 0.05, min_data_in_leaf = 25L, feature_fraction = 0.75)
)

best_lgb_wape <- Inf
best_lgb_cfg  <- NULL
best_lgb_iter <- 500L

for (g in grid_lgb) {
  params_lgb <- list(
    objective = "regression_l1",
    metric = "l1",
    feature_pre_filter = FALSE,
    learning_rate = g$learning_rate,
    num_leaves = g$num_leaves,
    min_data_in_leaf = g$min_data_in_leaf,
    feature_fraction = g$feature_fraction,
    bagging_fraction = 0.8,
    bagging_freq = 1L,
    num_threads = 4L,
    verbosity = -1L,
    seed = 2026L
  )
  m_val <- lgb.train(
    params = params_lgb,
    data = d_lgb_fit,
    nrounds = 2500L,
    valids = list(val = d_lgb_val),
    early_stopping_rounds = 60L,
    verbose = -1L
  )
  p_val <- pmax(0, predict(m_val, ds_fv$X_te))
  w_val <- 100 * sum(abs(ds_fv$y_te - p_val)) / sum(ds_fv$y_te)
  cat(sprintf("  LGB leaves=%d lr=%.2f -> best_iter=%d | Val WAPE=%.3f%%\n",
              g$num_leaves, g$learning_rate, m_val$best_iter, w_val))
  if (w_val < best_lgb_wape) {
    best_lgb_wape <- w_val
    best_lgb_cfg  <- params_lgb
    best_lgb_iter <- m_val$best_iter
  }
}

# Reentrenar LightGBM con todo el train (80%) usando el mejor numero de arboles
d_lgb_full <- lgb.Dataset(data = ds_ft$X_tr, label = ds_ft$y_tr,
                          params = list(feature_pre_filter = FALSE))
mod_lgb <- lgb.train(
  params = best_lgb_cfg,
  data = d_lgb_full,
  nrounds = best_lgb_iter,
  verbose = -1L
)
pred_lgb <- pmax(0, predict(mod_lgb, ds_ft$X_te))
res_modelos[[4]] <- eval_metricas(ds_ft$y_te, pred_lgb, "4. LightGBM (perdida L1 / MAE)")
preds_test[["lightgbm"]] <- pred_lgb
print(res_modelos[[4]])

# --- MODELO 5: XGBoost (boosting con perdida L1 / MAE alineada con WAPE) ---
cat("\n[5/5] Entrenando XGBoost (reg:absoluteerror, tuning con early stopping en validacion)...\n")
d_xgb_fit <- xgb.DMatrix(data = ds_fv$X_tr, label = ds_fv$y_tr)
d_xgb_val <- xgb.DMatrix(data = ds_fv$X_te, label = ds_fv$y_te)

grid_xgb <- list(
  list(max_depth = 6L, eta = 0.05, min_child_weight = 15, colsample_bytree = 0.8),
  list(max_depth = 8L, eta = 0.04, min_child_weight = 15, colsample_bytree = 0.75)
)

best_xgb_wape <- Inf
best_xgb_cfg  <- NULL
best_xgb_iter <- 500L

for (g in grid_xgb) {
  params_xgb <- list(
    objective = "reg:absoluteerror",
    eval_metric = "mae",
    eta = g$eta,
    max_depth = g$max_depth,
    min_child_weight = g$min_child_weight,
    subsample = 0.8,
    colsample_bytree = g$colsample_bytree,
    tree_method = "hist",
    nthread = 4L
  )
  set.seed(2026)
  m_val <- xgb.train(
    params = params_xgb,
    data = d_xgb_fit,
    nrounds = 2000L,
    evals = list(val = d_xgb_val),
    early_stopping_rounds = 60L,
    verbose = 0L
  )
  p_val <- pmax(0, predict(m_val, d_xgb_val))
  w_val <- 100 * sum(abs(ds_fv$y_te - p_val)) / sum(ds_fv$y_te)
  b_it  <- xgb.attr(m_val, "best_iteration")
  b_it  <- if (!is.null(b_it)) as.integer(b_it) + 1L else xgboost::xgb.get.num.boosted.rounds(m_val)
  cat(sprintf("  XGB depth=%d eta=%.2f -> best_iter=%d | Val WAPE=%.3f%%\n",
              g$max_depth, g$eta, b_it, w_val))
  if (w_val < best_xgb_wape) {
    best_xgb_wape <- w_val
    best_xgb_cfg  <- params_xgb
    best_xgb_iter <- b_it
  }
}

# Reentrenar XGBoost con todo el train (80%)
d_xgb_full <- xgb.DMatrix(data = ds_ft$X_tr, label = ds_ft$y_tr)
d_xgb_test <- xgb.DMatrix(data = ds_ft$X_te)
set.seed(2026)
mod_xgb <- xgb.train(
  params = best_xgb_cfg,
  data = d_xgb_full,
  nrounds = best_xgb_iter,
  verbose = 0L
)
pred_xgb <- pmax(0, predict(mod_xgb, d_xgb_test))
res_modelos[[5]] <- eval_metricas(ds_ft$y_te, pred_xgb, "5. XGBoost (perdida L1 / MAE)")
preds_test[["xgboost"]] <- pred_xgb
print(res_modelos[[5]])

# Tabla comparativa final
tabla_comp <- rbindlist(res_modelos)
setorder(tabla_comp, WAPE_pct)
fwrite(tabla_comp, file.path(OUT_TAB_DIR, "modelos_comparacion_test.csv"))
cat("\n=== RESUMEN COMPARATIVO EN CONJUNTO DE PRUEBA (20% HOLDOUT) ===\n")
print(tabla_comp)

# Seleccionar ganador entre LightGBM y XGBoost (ambos soportan TreeSHAP exacto)
# Si la diferencia es minima, usar el de menor WAPE
ganador_nombre <- tabla_comp$modelo[1]
usar_xgb <- grepl("XGBoost", ganador_nombre)
pred_ganador <- if (usar_xgb) pred_xgb else pred_lgb
cat(sprintf("\nModelo ganador: %s (WAPE = %.3f%%)\n", ganador_nombre, tabla_comp$WAPE_pct[1]))

# ==============================================================================
# 5. PRUEBAS ADICIONALES DE ROBUSTEZ: VALIDACION TEMPORAL (2024->2025) Y EX-ANTE
# ==============================================================================
cat("\n======================================================================\n")
cat("VALIDACION TEMPORAL (ENTRENAR 2024 -> PREDECIR 2025) Y ANALISIS EX-ANTE\n")
cat("======================================================================\n")

# 5.1 Validacion temporal estricta: entrenar con 2024, probar en 2025
idx_2024 <- which(dt$ANO_CMPT == 2024)
idx_2025 <- which(dt$ANO_CMPT == 2025)
ds_temp  <- construir_features(dt, idx_2024, idx_2025, modo = "completo")

if (usar_xgb) {
  set.seed(2026)
  m_temp <- xgb.train(
    params = best_xgb_cfg,
    data = xgb.DMatrix(ds_temp$X_tr, label = ds_temp$y_tr),
    nrounds = best_xgb_iter, verbose = 0L
  )
  p_temp <- pmax(0, predict(m_temp, xgb.DMatrix(ds_temp$X_te)))
} else {
  m_temp <- lgb.train(
    params = best_lgb_cfg,
    data = lgb.Dataset(ds_temp$X_tr, label = ds_temp$y_tr, params = list(feature_pre_filter = FALSE)),
    nrounds = best_lgb_iter, verbose = -1L
  )
  p_temp <- pmax(0, predict(m_temp, ds_temp$X_te))
}
met_temp <- eval_metricas(ds_temp$y_te, p_temp, "Validacion temporal estricta (Train 2024 -> Test 2025)")

# 5.2 Sensibilidad ex-ante (solo variables conocidas al ingreso: PROC_SOLIC, paciente, hospital, municipio)
ds_exante <- construir_features(dt, idx_train_full, idx_test, modo = "ex_ante")
if (usar_xgb) {
  set.seed(2026)
  m_ex <- xgb.train(
    params = best_xgb_cfg,
    data = xgb.DMatrix(ds_exante$X_tr, label = ds_exante$y_tr),
    nrounds = min(best_xgb_iter, 600L), verbose = 0L
  )
  p_ex <- pmax(0, predict(m_ex, xgb.DMatrix(ds_exante$X_te)))
} else {
  m_ex <- lgb.train(
    params = best_lgb_cfg,
    data = lgb.Dataset(ds_exante$X_tr, label = ds_exante$y_tr, params = list(feature_pre_filter = FALSE)),
    nrounds = min(best_lgb_iter, 600L), verbose = -1L
  )
  p_ex <- pmax(0, predict(m_ex, ds_exante$X_te))
}
met_ex <- eval_metricas(ds_exante$y_te, p_ex, "Sensibilidad ex-ante (solo variables al ingreso, sin estancia/UCI/PROC_REA)")

tabla_robustez <- rbindlist(list(
  tabla_comp[1][, .(modelo = paste0("Principal (Holdout 20%): ", modelo),
                    WAPE_pct, MAE_BRL, MedAE_BRL, RMSE_BRL, R2, MAPE_pct, Sesgo_tot_pct)],
  met_temp,
  met_ex
))
fwrite(tabla_robustez, file.path(OUT_TAB_DIR, "modelos_robustez_temporal_exante.csv"))
print(tabla_robustez)

# ==============================================================================
# 6. ANALISIS DE ERRORES POR SUBGRUPO EN TEST Y GRAFICOS DE DESEMPENO
# ==============================================================================
dt_eval <- copy(dt[idx_test])
dt_eval[, PRED := pred_ganador]
dt_eval[, ERR_ABS := abs(VAL_TOT - PRED)]
dt_eval[, ERR := PRED - VAL_TOT]

err_region <- dt_eval[, .(
  n = .N,
  media_obs = round(mean(VAL_TOT), 2),
  media_pred = round(mean(PRED), 2),
  WAPE_pct = round(100 * sum(ERR_ABS) / sum(VAL_TOT), 2),
  MAE_BRL = round(mean(ERR_ABS), 2),
  Sesgo_pct = round(100 * sum(ERR) / sum(VAL_TOT), 2)
), by = .(grupo = REGION_HOSP)][, dimension := "Macro-region"]

err_uci <- dt_eval[, .(
  n = .N,
  media_obs = round(mean(VAL_TOT), 2),
  media_pred = round(mean(PRED), 2),
  WAPE_pct = round(100 * sum(ERR_ABS) / sum(VAL_TOT), 2),
  MAE_BRL = round(mean(ERR_ABS), 2),
  Sesgo_pct = round(100 * sum(ERR) / sum(VAL_TOT), 2)
), by = .(grupo = fifelse(USO_UTI == 1, "Con UCI", "Sin UCI"))][, dimension := "Uso de UCI"]

dt_eval[, CUARTIL_COSTO := cut(VAL_TOT, breaks = quantile(VAL_TOT, probs = c(0, 0.25, 0.5, 0.75, 0.95, 1)),
                               labels = c("Q1 (mas bajo)", "Q2", "Q3", "P75-P95", "Top 5% (alto costo)"),
                               include.lowest = TRUE)]
err_cuartil <- dt_eval[, .(
  n = .N,
  media_obs = round(mean(VAL_TOT), 2),
  media_pred = round(mean(PRED), 2),
  WAPE_pct = round(100 * sum(ERR_ABS) / sum(VAL_TOT), 2),
  MAE_BRL = round(mean(ERR_ABS), 2),
  Sesgo_pct = round(100 * sum(ERR) / sum(VAL_TOT), 2)
), by = .(grupo = as.character(CUARTIL_COSTO))][, dimension := "Tramo de costo"]

err_subgrupos <- rbindlist(list(err_region, err_uci, err_cuartil))
fwrite(err_subgrupos, file.path(OUT_TAB_DIR, "modelos_error_subgrupos.csv"))

# --- FIG 9: Comparacion de modelos + Observado vs Predicho ---
tema_mod <- theme_minimal(base_size = 10.5) +
  theme(
    plot.title = element_text(face = "bold", color = "#1C2833"),
    plot.subtitle = element_text(color = "#566573", size = 9.5),
    panel.grid.minor = element_blank()
  )

p9a <- ggplot(tabla_comp, aes(x = reorder(modelo, -WAPE_pct), y = WAPE_pct,
                              fill = WAPE_pct < 15)) +
  geom_col(width = 0.6, show.legend = FALSE) +
  geom_hline(yintercept = 15, linetype = "dashed", color = "#C0392B", linewidth = 0.9) +
  geom_text(aes(label = sprintf("%.2f%%", WAPE_pct)), hjust = -0.12, fontface = "bold", size = 3.3) +
  annotate("text", x = 0.7, y = 15.4, label = "Meta: WAPE < 15%", color = "#C0392B",
           fontface = "bold", hjust = 0, size = 3.2) +
  coord_flip() +
  scale_fill_manual(values = c("TRUE" = "#1E8449", "FALSE" = "#7F8C8D")) +
  scale_y_continuous(limits = c(0, max(18, max(tabla_comp$WAPE_pct) * 1.22))) +
  labs(
    title = "A. Comparacion de modelos en prueba (WAPE %)",
    subtitle = "Menor es mejor | Sin variables proxy monetarias",
    x = NULL, y = "WAPE (%)"
  ) +
  tema_mod

set.seed(42)
sub_eval <- dt_eval[sample.int(.N, min(8000L, .N))]
p9b <- ggplot(sub_eval, aes(x = VAL_TOT, y = pmax(1, PRED), color = fifelse(USO_UTI == 1, "Con UCI", "Sin UCI"))) +
  geom_point(alpha = 0.25, size = 1.2) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", color = "#1C2833", linewidth = 0.8) +
  scale_x_log10(labels = label_number(prefix = "R$ ", big.mark = ".")) +
  scale_y_log10(labels = label_number(prefix = "R$ ", big.mark = ".")) +
  scale_color_manual(values = c("Sin UCI" = "#2980B9", "Con UCI" = "#E74C3C"), name = NULL) +
  labs(
    title = "B. Costo observado vs. predicho (modelo ganador)",
    subtitle = sprintf("%s | WAPE = %.2f%% | R2 = %.3f",
                       ganador_nombre, tabla_comp$WAPE_pct[1], tabla_comp$R2[1]),
    x = "Costo observado VAL_TOT (R$, log10)", y = "Costo predicho (R$, log10)"
  ) +
  tema_mod +
  theme(legend.position = "bottom")

p9 <- p9a | p9b
ggsave(file.path(OUT_FIG_DIR, "fig09_comparacion_modelos_ajuste.png"), p9,
       width = 12, height = 5.4, dpi = 180, bg = "white")

# ==============================================================================
# 7. GUARDAR ARTEFACTOS DEL MODELO FINAL PARA SHAP (Script 05)
# ==============================================================================
# Guardamos tanto XGBoost como el modelo ganador y los datos de prueba exactos
artifacts <- list(
  ganador_nombre = ganador_nombre,
  usar_xgb       = usar_xgb,
  mod_xgb_raw    = tryCatch(xgboost::xgb.save.raw(mod_xgb, raw_format = "ubj"),
                            error = function(e) xgboost::xgb.save.raw(mod_xgb)),
  mod_lgb        = mod_lgb,
  X_test         = ds_ft$X_te,
  y_test         = ds_ft$y_te,
  pred_test      = pred_ganador,
  dt_test_meta   = dt[idx_test, .(
    N_AIH, ANO_CMPT, MES_CMPT, UF_HOSP, REGION_HOSP, EDAD_ANIOS,
    SUBTIPO_D25, PROC_REA, PROC_REA_NOMBRE, GRUPO_PROC_REA,
    CAR_INT_DESC, COMPLEX_DESC, FINANC_DESC, FAEC_TP_DESC, NAT_JUR_GRUPO, DIAS_PERM,
    USO_UTI, UTI_MES_TO, DIAR_ACOM, N_DIAGSEC, TIENE_ANEMIA_SEC,
    DESENLACE_DESC, CNES, CNES_TIPO_UNID, CNES_ES_ENSENANZA,
    CNES_LEITOS_TOT, CNES_LEITOS_UTI, POB_MUNIC_HOSP, VAL_TOT
  )]
)
saveRDS(artifacts, file.path(DATA_DIR, "modelo_final_artifacts.rds"))
cat("\nArtefactos del modelo final guardados en data/modelo_final_artifacts.rds\n")
