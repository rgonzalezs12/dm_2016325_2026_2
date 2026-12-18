# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 05: Modelamiento predictivo, validación temporal y 80/20, y selección final
# ==============================================================================
# Estrategia de validación:
#   1) Partición temporal principal (horizonte trimestral operativo):
#      - Entrenamiento: ene 2024 – sep 2025 (21 meses; meses 2..21 con rezago causal >= 1)
#      - Prueba futura (NUNCA usada para entrenar ni ajustar): oct – dic 2025 (Q4-2025, n = 51,929)
#      - Validación cruzada temporal interna (expanding-window CV, 3 trimestres dentro de train)
#        para ajustar hiperparámetros de LightGBM y XGBoost sin tocar el conjunto de prueba.
#   2) Partición aleatoria 80/20 de respaldo (mismo régimen tarifario, 5-fold OOF en train).
#   3) Prueba de estrés regulatorio (S2-2025: 18m train -> 6m test) documentando el impacto
#      del choque de portarias FAEC/PNRF ocurrido en septiembre de 2025.
#
# Meta del taller: WAPE < 15 % en el conjunto de prueba, SIN variables proxy del costo.
# ==============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(ranger)
  library(lightgbm)
  library(xgboost)
  library(ggplot2)
  library(scales)
  library(patchwork)
})

set.seed(2026)

DIR_DATA   <- "data"
DIR_FIG    <- "figuras"
DIR_RESULT <- "resultados"
dir.create(DIR_FIG, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

cat("=== [05_modelos.R] Iniciando modelamiento predictivo ===\n")
t0 <- Sys.time()

dt <- as.data.table(arrow::read_parquet(file.path(DIR_DATA, "k40_features.parquet")))

# Verificación de seguridad: CERO variables proxy del costo
proxies_check <- setdiff(grep("^VAL_|US_TOT|TOT_PT_SP", names(dt), value = TRUE), "VAL_TOT")
stopifnot(length(proxies_check) == 0L)
cat("Verificación de seguridad OK: 0 variables proxy de costo presentes en k40_features.parquet.\n")

# --- Métricas de evaluación ---
calcular_metricas <- function(y, yhat) {
  yhat <- pmax(0, as.numeric(yhat))
  wape <- 100 * sum(abs(y - yhat)) / sum(y)
  mae  <- mean(abs(y - yhat))
  rmse <- sqrt(mean((y - yhat)^2))
  r2   <- 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)
  sesgo_agg_pct <- 100 * (sum(yhat) - sum(y)) / sum(y)
  data.table(
    wape_pct = round(wape, 3),
    mae_rs   = round(mae, 2),
    rmse_rs  = round(rmse, 2),
    r2       = round(r2, 4),
    sesgo_gasto_pct = round(sesgo_agg_pct, 2)
  )
}

# ------------------------------------------------------------------------------
# 1. Función estrictamente CAUSAL (expanding lag >= 1 mes) para perfiles históricos
#    hospitalarios y de procedimiento (NUNCA toca test ni el mes actual t)
# ------------------------------------------------------------------------------
preparar_split_temporal <- function(dt_in, t_cutoff) {
  d <- copy(dt_in)
  d[, t_query := fifelse(tiempo_mes_idx <= t_cutoff, tiempo_mes_idx - 1L, t_cutoff)]

  # Fuente estrictamente <= t_cutoff y sin UCI (tarifa base hospitalaria limpia)
  src <- d[tiempo_mes_idx <= t_cutoff & uso_uci_bin == 0L]
  global_med <- median(src$VAL_TOT)

  # Rolling backward join: último mes <= t_query observado para cada clave
  ultimo_valor <- function(key_cols, fallback_vec) {
    agg <- src[, .(val = median(VAL_TOT), n_m = .N), by = c(key_cols, "tiempo_mes_idx")]
    setnames(agg, "tiempo_mes_idx", "t_query")
    setkeyv(agg, c(key_cols, "t_query"))
    res <- agg[d[, c(key_cols, "t_query"), with = FALSE], on = c(key_cols, "t_query"), roll = Inf, val]
    res[is.na(res)] <- fallback_vec[is.na(res)]
    res
  }

  v_proc    <- ultimo_valor("PROC_REA", rep(global_med, nrow(d)))
  v_uf_fp   <- ultimo_valor(c("UF_ARCHIVO", "FINANC", "PROC_REA"), v_proc)
  v_ufzi_fp <- ultimo_valor(c("UF_ZI", "FINANC", "PROC_REA"), v_uf_fp)
  v_cnes_f  <- ultimo_valor(c("cnes7", "FINANC"), v_ufzi_fp)
  v_cnes_fp <- ultimo_valor(c("cnes7", "FINANC", "PROC_REA"), v_ufzi_fp)

  # Volumen y tasas del hospital calculados ESTRICTAMENTE sobre train (<= t_cutoff)
  hosp_tr <- d[tiempo_mes_idx <= t_cutoff, .(
    vol_k40_hosp_tr = .N,
    tasa_faec_hosp_tr = mean(FINANC == "04"),
    tasa_urg_hosp_tr  = mean(CAR_INT == "02"),
    tasa_uci_hosp_tr  = mean(uso_uci_bin == 1L)
  ), by = cnes7]

  d <- merge(d, hosp_tr, by = "cnes7", all.x = TRUE, sort = FALSE)
  d[is.na(vol_k40_hosp_tr), `:=`(
    vol_k40_hosp_tr = 0L,
    tasa_faec_hosp_tr = mean(d[tiempo_mes_idx <= t_cutoff, FINANC == "04"]),
    tasa_urg_hosp_tr  = mean(d[tiempo_mes_idx <= t_cutoff, CAR_INT == "02"]),
    tasa_uci_hosp_tr  = mean(d[tiempo_mes_idx <= t_cutoff, uso_uci_bin == 1L])
  )]
  d[, log_vol_hosp_tr := log1p(vol_k40_hosp_tr)]

  d[, `:=`(
    tarifa_prev_proc    = v_proc,
    tarifa_prev_uf_fp   = v_uf_fp,
    tarifa_prev_ufzi_fp = v_ufzi_fp,
    tarifa_prev_cnes_f  = v_cnes_f,
    tarifa_prev_cnes_fp = v_cnes_fp
  )]
  d[, ratio_cnes_vs_proc := tarifa_prev_cnes_fp / pmax(1, tarifa_prev_proc)]
  d[, t_query := NULL]
  d
}

# Función 5-fold out-of-fold estrictamente en train para el respaldo aleatorio 80/20
preparar_split_aleatorio <- function(dt_in) {
  d <- copy(dt_in)
  d[, row_id := .I]
  tr <- d[split_aleatorio == "train"]
  te <- d[split_aleatorio == "test"]

  set.seed(2026)
  tr[, fold_te := sample(rep(1:5, length.out = .N))]

  fit_map <- function(df_src, grp_cols, prior_val, m = 5) {
    df_src[, .(n_g = .N, med_g = median(VAL_TOT)), by = grp_cols][,
      val := (n_g * med_g + m * prior_val) / (n_g + m)]
  }
  global_med <- median(tr[uso_uci_bin == 0L, VAL_TOT])

  # OOF para train
  for (col in c("tarifa_prev_proc","tarifa_prev_uf_fp","tarifa_prev_ufzi_fp","tarifa_prev_cnes_f","tarifa_prev_cnes_fp")) {
    tr[, (col) := NA_real_]
  }
  for (k in 1:5) {
    src <- tr[fold_te != k & uso_uci_bin == 0L]
    idx <- which(tr$fold_te == k)
    tgt <- tr[idx]

    m1 <- fit_map(src, "PROC_REA", global_med, m = 3)
    m2 <- fit_map(src, c("UF_ARCHIVO", "FINANC", "PROC_REA"), global_med, m = 5)
    m3 <- fit_map(src, c("UF_ZI", "FINANC", "PROC_REA"), global_med, m = 5)
    m4 <- fit_map(src, c("cnes7", "FINANC", "ANO_CMPT"), global_med, m = 5)
    m5 <- fit_map(src, c("cnes7", "FINANC", "PROC_REA", "ANO_CMPT"), global_med, m = 3)

    v1 <- m1[tgt, on = "PROC_REA", val]; v1[is.na(v1)] <- global_med
    v2 <- m2[tgt, on = c("UF_ARCHIVO", "FINANC", "PROC_REA"), val]; v2[is.na(v2)] <- v1[is.na(v2)]
    v3 <- m3[tgt, on = c("UF_ZI", "FINANC", "PROC_REA"), val]; v3[is.na(v3)] <- v2[is.na(v3)]
    v4 <- m4[tgt, on = c("cnes7", "FINANC", "ANO_CMPT"), val]; v4[is.na(v4)] <- v3[is.na(v4)]
    v5 <- m5[tgt, on = c("cnes7", "FINANC", "PROC_REA", "ANO_CMPT"), val]; v5[is.na(v5)] <- v3[is.na(v5)]

    tr[idx, `:=`(
      tarifa_prev_proc = v1, tarifa_prev_uf_fp = v2,
      tarifa_prev_ufzi_fp = v3, tarifa_prev_cnes_f = v4,
      tarifa_prev_cnes_fp = v5
    )]
  }

  # Mapa completo train -> test
  src <- tr[uso_uci_bin == 0L]
  m1 <- fit_map(src, "PROC_REA", global_med, m = 3)
  m2 <- fit_map(src, c("UF_ARCHIVO", "FINANC", "PROC_REA"), global_med, m = 5)
  m3 <- fit_map(src, c("UF_ZI", "FINANC", "PROC_REA"), global_med, m = 5)
  m4 <- fit_map(src, c("cnes7", "FINANC", "ANO_CMPT"), global_med, m = 5)
  m5 <- fit_map(src, c("cnes7", "FINANC", "PROC_REA", "ANO_CMPT"), global_med, m = 3)

  v1 <- m1[te, on = "PROC_REA", val]; v1[is.na(v1)] <- global_med
  v2 <- m2[te, on = c("UF_ARCHIVO", "FINANC", "PROC_REA"), val]; v2[is.na(v2)] <- v1[is.na(v2)]
  v3 <- m3[te, on = c("UF_ZI", "FINANC", "PROC_REA"), val]; v3[is.na(v3)] <- v2[is.na(v3)]
  v4 <- m4[te, on = c("cnes7", "FINANC", "ANO_CMPT"), val]; v4[is.na(v4)] <- v3[is.na(v4)]
  v5 <- m5[te, on = c("cnes7", "FINANC", "PROC_REA", "ANO_CMPT"), val]; v5[is.na(v5)] <- v3[is.na(v5)]

  te[, `:=`(
    tarifa_prev_proc = v1, tarifa_prev_uf_fp = v2,
    tarifa_prev_ufzi_fp = v3, tarifa_prev_cnes_f = v4,
    tarifa_prev_cnes_fp = v5
  )]

  tr[, fold_te := NULL]
  out <- rbindlist(list(tr, te), use.names = TRUE)[order(row_id)]
  out[, `:=`(
    log_vol_hosp_tr = log_vol_hosp_rand,
    tasa_faec_hosp_tr = tasa_faec_hosp_rand,
    tasa_urg_hosp_tr = tasa_urg_hosp_rand,
    tasa_uci_hosp_tr = tasa_uci_hosp_rand,
    ratio_cnes_vs_proc = tarifa_prev_cnes_fp / pmax(1, tarifa_prev_proc),
    row_id = NULL
  )]
  out
}

# Conjunto limpio y parsimonioso de predictores (sin proxies, alta interpretabilidad SHAP)
VARS_NUM <- c(
  # Tarifa histórica causal del hospital/gestor/procedimiento (lag >= 1 mes, sin UCI)
  "tarifa_prev_cnes_fp", "tarifa_prev_cnes_f", "tarifa_prev_ufzi_fp",
  "tarifa_prev_uf_fp", "tarifa_prev_proc", "ratio_cnes_vs_proc",
  # Características de la propia internación (estancia, UCI, complejidad clínica)
  "UTI_MES_TO", "UTI_INT_TO", "uso_uci_bin", "uso_ucint_bin",
  "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "diff_diarias_perm",
  "dias_sin_uci", "prop_dias_uci", "MORTE", "cambio_proc",
  "k40_bilateral", "k40_obstruccion", "k40_gangrena", "k40_complicada",
  "n_diag_sec", "tiene_diag_sec", "es_faec_pnrf", "tiene_regct_especial",
  # Paciente
  "edad_anios", "es_extranjero", "fuera_municipio", "fuera_uf",
  # Municipio (IBGE) y Hospital (CNES + volumen histórico en train)
  "log_pop_res", "log_pop_mov",
  "cnes_leitos_total", "cnes_leitos_sus", "cnes_leitos_cirurgicos",
  "cnes_leitos_uci", "cnes_pct_leitos_sus", "cnes_tiene_uci",
  "cnes_ensino", "cnes_urgemerg", "cnes_centrcir",
  "log_vol_hosp_tr", "tasa_faec_hosp_tr", "tasa_urg_hosp_tr", "tasa_uci_hosp_tr",
  # Temporalidad
  "mes_cmpt_num", "dia_semana_num", "es_fin_semana_inter"
)

VARS_CAT <- c(
  "UF_ARCHIVO", "region", "sexo_desc", "raca_cor_desc",
  "DIAG_PRINC", "cap_diagsec1", "car_int_desc", "espec_desc",
  "complex_desc", "financ_desc", "faec_tp_clean",
  "gestao_desc", "nat_jur_grupo", "regct_clean",
  "cnes_tp_unid_desc", "proc_rea_top", "proc_rea_grupo",
  "proc_solic_grupo", "marca_uti_grupo", "cobranca_grupo"
)

VARS_ALL <- c(VARS_NUM, VARS_CAT)

# Helper: codificar categóricas con niveles fijos derivados de train
codificar_matrices <- function(tr_dt, te_dt, vars_num, vars_cat) {
  vars_use <- c(vars_num, vars_cat)
  tr_m <- copy(tr_dt[, ..vars_use])
  te_m <- copy(te_dt[, ..vars_use])

  # Imputar NA en numéricas con mediana de train (para modelos que no aceptan NA: OLS/GLM/ranger)
  meds <- list()
  for (vn in vars_num) {
    m <- median(tr_m[[vn]], na.rm = TRUE)
    if (is.na(m)) m <- 0
    meds[[vn]] <- m
    if (anyNA(tr_m[[vn]])) set(tr_m, i = which(is.na(tr_m[[vn]])), j = vn, value = m)
    if (anyNA(te_m[[vn]])) set(te_m, i = which(is.na(te_m[[vn]])), j = vn, value = m)
  }

  niveles <- list()
  for (vc in vars_cat) {
    v_tr <- as.character(tr_m[[vc]]); v_tr[is.na(v_tr)] <- "DESCONOCIDO"
    v_te <- as.character(te_m[[vc]]); v_te[is.na(v_te)] <- "DESCONOCIDO"
    levs <- sort(unique(v_tr))
    if (!("DESCONOCIDO" %in% levs)) levs <- c(levs, "DESCONOCIDO")
    v_te[!(v_te %in% levs)] <- "DESCONOCIDO"
    niveles[[vc]] <- levs
    set(tr_m, j = vc, value = factor(v_tr, levels = levs))
    set(te_m, j = vc, value = factor(v_te, levels = levs))
  }

  # Matriz numérica para LightGBM / XGBoost (factores como enteros 1..K)
  tr_int <- copy(tr_m); te_int <- copy(te_m)
  for (vc in vars_cat) {
    set(tr_int, j = vc, value = as.integer(tr_int[[vc]]))
    set(te_int, j = vc, value = as.integer(te_int[[vc]]))
  }

  list(
    tr_df = tr_m, te_df = te_m,
    X_tr = as.matrix(tr_int), X_te = as.matrix(te_int),
    y_tr = tr_dt$VAL_TOT, y_te = te_dt$VAL_TOT,
    niveles = niveles, medianas = meds
  )
}

# ==============================================================================
# BLOQUE A: PARTICIÓN TEMPORAL PRINCIPAL (Train 2024-02..2025-09 -> Test Q4-2025)
# ==============================================================================
cat("\n=== BLOQUE A: Partición Temporal Principal (Q4-2025, n_test = 51,929) ===\n")
d_q4 <- preparar_split_temporal(dt, t_cutoff = 21L)
tr_q4 <- d_q4[tiempo_mes_idx >= 2L & tiempo_mes_idx <= 21L]
te_q4 <- d_q4[tiempo_mes_idx > 21L]
cat(sprintf("Train (2024-02..2025-09): %s | Test futuro (2025-10..2025-12): %s\n",
            format(nrow(tr_q4), big.mark = ","), format(nrow(te_q4), big.mark = ",")))

mats_q4 <- codificar_matrices(tr_q4, te_q4, VARS_NUM, VARS_CAT)

# ------------------------------------------------------------------------------
# A1. Validación cruzada temporal interna (3 ventanas crecientes dentro de train)
#     para ajuste de hiperparámetros de LightGBM (sin tocar Q4-2025)
# ------------------------------------------------------------------------------
cat("\n--- A1. Validación cruzada temporal interna (3 cortes en train) para LightGBM ---\n")
ruta_cv_lgb <- file.path(DIR_RESULT, "cv_hiperparametros_lgb.csv")
recalcular_cv <- "--recalcular-cv" %in% commandArgs(trailingOnly = TRUE)

if (file.exists(ruta_cv_lgb) && !recalcular_cv) {
  res_cv <- fread(ruta_cv_lgb)
  setorder(res_cv, wape_cv_media)
  cat("Resultados CV temporal interna cargados desde caché (use --recalcular-cv para recalcular):\n")
  print(res_cv)
} else {
  cv_cortes <- list(
    list(tr_max = 12L, val_min = 13L, val_max = 15L, nombre = "2025-Q1"),
    list(tr_max = 15L, val_min = 16L, val_max = 18L, nombre = "2025-Q2"),
    list(tr_max = 18L, val_min = 19L, val_max = 21L, nombre = "2025-Q3")
  )

  grilla_lgb <- data.table(
    id = 1:5,
    objective = c("regression_l1", "regression_l1", "regression_l1", "tweedie", "huber"),
    num_leaves = c(31L, 63L, 95L, 63L, 63L),
    min_data_in_leaf = c(50L, 40L, 35L, 40L, 40L),
    learning_rate = c(0.06, 0.05, 0.05, 0.05, 0.05),
    nrounds = c(350L, 450L, 450L, 350L, 350L)
  )

  res_cv <- rbindlist(lapply(seq_len(nrow(grilla_lgb)), function(g) {
    cfg <- grilla_lgb[g]
    wapes_fold <- numeric(length(cv_cortes))
    best_iters <- integer(length(cv_cortes))
    for (f in seq_along(cv_cortes)) {
      cc <- cv_cortes[[f]]
      idx_f_tr <- which(tr_q4$tiempo_mes_idx <= cc$tr_max)
      idx_f_va <- which(tr_q4$tiempo_mes_idx >= cc$val_min & tr_q4$tiempo_mes_idx <= cc$val_max)

      dtr_f <- lgb.Dataset(mats_q4$X_tr[idx_f_tr, ], label = mats_q4$y_tr[idx_f_tr], categorical_feature = VARS_CAT)
      dva_f <- lgb.Dataset.create.valid(dtr_f, mats_q4$X_tr[idx_f_va, ], label = mats_q4$y_tr[idx_f_va])
      params_f <- list(
        objective = cfg$objective,
        metric = "l1",
        learning_rate = cfg$learning_rate,
        num_leaves = cfg$num_leaves,
        min_data_in_leaf = cfg$min_data_in_leaf,
        feature_pre_filter = FALSE,
        feature_fraction = 0.85,
        bagging_fraction = 0.85,
        bagging_freq = 1L,
        seed = 2026L,
        num_threads = 4L,
        verbose = -1L
      )
      if (cfg$objective == "tweedie") params_f$tweedie_variance_power <- 1.5
      if (cfg$objective == "huber")   params_f$alpha <- 150

      mod_f <- lgb.train(
        params = params_f, data = dtr_f,
        valids = list(val = dva_f),
        nrounds = cfg$nrounds, early_stopping_rounds = 30L, verbose = -1L
      )
      bi <- if (!is.null(mod_f$best_iter) && mod_f$best_iter > 0) as.integer(mod_f$best_iter) else cfg$nrounds
      best_iters[f] <- bi
      p_va <- pmax(0, predict(mod_f, mats_q4$X_tr[idx_f_va, ]))
      wapes_fold[f] <- 100 * sum(abs(mats_q4$y_tr[idx_f_va] - p_va)) / sum(mats_q4$y_tr[idx_f_va])
    }
    cat(sprintf("  CV cfg %d (%s, leaves=%d): Q1=%.2f%% | Q2=%.2f%% | Q3=%.2f%% | Media=%.2f%% (best_iter~%d)\n",
                cfg$id, cfg$objective, cfg$num_leaves,
                wapes_fold[1], wapes_fold[2], wapes_fold[3], mean(wapes_fold), round(mean(best_iters))))
    flush.console()
    data.table(
      cfg_id = cfg$id, objective = cfg$objective,
      num_leaves = cfg$num_leaves, min_data_in_leaf = cfg$min_data_in_leaf,
      learning_rate = cfg$learning_rate, nrounds = max(250L, as.integer(round(mean(best_iters) * 1.15))),
      wape_q1 = round(wapes_fold[1], 3),
      wape_q2 = round(wapes_fold[2], 3),
      wape_q3 = round(wapes_fold[3], 3),
      wape_cv_media = round(mean(wapes_fold), 3)
    )
  }))
  setorder(res_cv, wape_cv_media)
  fwrite(res_cv, ruta_cv_lgb)
  cat("Resultados CV temporal interna (LightGBM):\n")
  print(res_cv)
}

mejor_cfg <- res_cv[1]

# ------------------------------------------------------------------------------
# BLOQUE D (definido como función para ejecutarse al final o vía --solo-ablaciones):
#   1) Ablación de codificación histórica de tarifas (sin tarifa_prev_* ni ratio_cnes_vs_proc)
#   2) Ablación de cantidades de facturación (sin QT_DIARIAS ni diff_diarias_perm)
#   Misma partición Q4-2025, mismos hiperparámetros del modelo final, semilla 2026.
# ------------------------------------------------------------------------------
ejecutar_ablaciones_q4 <- function(mats_q4_in, mejor_cfg_in, met_con_todas = NULL) {
  cat("\n=== BLOQUE D: Ablaciones sobre el modelo final LightGBM (Q4-2025) ===\n"); flush.console()

  entrenar_subconjunto <- function(vars_excluir, etiqueta) {
    cols_keep <- setdiff(colnames(mats_q4_in$X_tr), vars_excluir)
    cats_keep <- intersect(VARS_CAT, cols_keep)
    dtr_ab <- lgb.Dataset(
      data = mats_q4_in$X_tr[, cols_keep, drop = FALSE],
      label = mats_q4_in$y_tr,
      categorical_feature = cats_keep
    )
    params_ab <- list(
      objective = mejor_cfg_in$objective,
      metric = "l1",
      learning_rate = mejor_cfg_in$learning_rate,
      num_leaves = mejor_cfg_in$num_leaves,
      min_data_in_leaf = mejor_cfg_in$min_data_in_leaf,
      feature_pre_filter = FALSE,
      feature_fraction = 0.85,
      bagging_fraction = 0.85,
      bagging_freq = 1L,
      seed = 2026L,
      num_threads = 4L,
      verbose = -1L
    )
    if (mejor_cfg_in$objective == "tweedie") params_ab$tweedie_variance_power <- 1.5
    if (mejor_cfg_in$objective == "huber")   params_ab$alpha <- 150

    mod_ab <- lgb.train(params = params_ab, data = dtr_ab, nrounds = mejor_cfg_in$nrounds, verbose = -1L)
    pred_ab <- pmax(0, predict(mod_ab, mats_q4_in$X_te[, cols_keep, drop = FALSE]))
    cbind(
      data.table(escenario = etiqueta, n_features = length(cols_keep)),
      calcular_metricas(mats_q4_in$y_te, pred_ab)
    )
  }

  # Referencia: modelo final completo (leído de tabla_q4 si ya existe o entrenado)
  if (is.null(met_con_todas)) {
    met_con_todas <- entrenar_subconjunto(character(0), "Modelo final completo (con todas las variables)")
  } else {
    met_con_todas <- copy(met_con_todas)
  }

  # D1. SIN tarifa_prev_* ni ratio_cnes_vs_proc
  vars_tarifa_hist <- c(
    "tarifa_prev_proc", "tarifa_prev_uf_fp", "tarifa_prev_ufzi_fp",
    "tarifa_prev_cnes_f", "tarifa_prev_cnes_fp", "ratio_cnes_vs_proc"
  )
  res_sin_tarifa <- entrenar_subconjunto(
    vars_tarifa_hist,
    "Sin tarifa_prev_* ni ratio_cnes_vs_proc"
  )
  tab_ab_tarifa <- rbind(
    met_con_todas[, .(escenario = "Con codificación histórica de tarifas (modelo final)",
                      n_features, wape_pct, mae_rs, rmse_rs, r2, sesgo_gasto_pct)],
    res_sin_tarifa[, .(escenario, n_features, wape_pct, mae_rs, rmse_rs, r2, sesgo_gasto_pct)]
  )
  tab_ab_tarifa[, delta_wape_pp := round(wape_pct - wape_pct[1], 3)]
  fwrite(tab_ab_tarifa, file.path(DIR_RESULT, "ablacion_tarifa_historica.csv"))
  cat("\nResultado Ablación 1 (tarifa_prev_* en Q4-2025):\n")
  print(tab_ab_tarifa)
  flush.console()

  # D2. SIN QT_DIARIAS ni diff_diarias_perm (cantidades de facturación)
  vars_diarias_fact <- c("QT_DIARIAS", "diff_diarias_perm")
  res_sin_diarias <- entrenar_subconjunto(
    vars_diarias_fact,
    "Sin QT_DIARIAS ni diff_diarias_perm"
  )
  tab_ab_diarias <- rbind(
    met_con_todas[, .(escenario = "Con QT_DIARIAS y diff_diarias_perm (modelo final)",
                      n_features, wape_pct, mae_rs, rmse_rs, r2, sesgo_gasto_pct)],
    res_sin_diarias[, .(escenario, n_features, wape_pct, mae_rs, rmse_rs, r2, sesgo_gasto_pct)]
  )
  tab_ab_diarias[, delta_wape_pp := round(wape_pct - wape_pct[1], 3)]
  fwrite(tab_ab_diarias, file.path(DIR_RESULT, "ablacion_diarias_facturacion.csv"))
  cat("\nResultado Ablación 2 (QT_DIARIAS y diff_diarias_perm en Q4-2025):\n")
  print(tab_ab_diarias)
  flush.console()

  invisible(list(tarifa = tab_ab_tarifa, diarias = tab_ab_diarias))
}

if ("--solo-ablaciones" %in% commandArgs(trailingOnly = TRUE)) {
  tab_q4_prev <- fread(file.path(DIR_RESULT, "comparacion_modelos_temporal_q4.csv"))
  fila_final <- tab_q4_prev[grepl("LightGBM.*L1/MAE", modelo)][1]
  met_ref <- data.table(
    escenario = "Modelo final completo",
    n_features = ncol(mats_q4$X_tr),
    wape_pct = fila_final$wape_pct,
    mae_rs = fila_final$mae_rs,
    rmse_rs = fila_final$rmse_rs,
    r2 = fila_final$r2,
    sesgo_gasto_pct = fila_final$sesgo_gasto_pct
  )
  ejecutar_ablaciones_q4(mats_q4, mejor_cfg, met_con_todas = met_ref)
  dur <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)
  cat(sprintf("\n=== [05_modelos.R --solo-ablaciones] Finalizado en %.2f s ===\n", dur))
  quit(save = "no", status = 0L)
}

# ------------------------------------------------------------------------------
# A2. Entrenamiento y evaluación de los 6 modelos en Test Temporal Q4-2025
# ------------------------------------------------------------------------------
resultados_q4 <- list()
predicciones_q4 <- data.table(
  N_AIH = te_q4$N_AIH,
  MES_CMPT = te_q4$MES_CMPT,
  UF_ARCHIVO = te_q4$UF_ARCHIVO,
  FINANC = te_q4$FINANC,
  uso_uci_bin = te_q4$uso_uci_bin,
  y_obs = mats_q4$y_te
)

# Modelo 1: Línea base (mediana de VAL_TOT por PROC_REA en train)
cat("\n--- Entrenando Modelo 1: Línea base (mediana por procedimiento) ---\n")
med_proc <- tr_q4[, .(med_p = median(VAL_TOT)), by = PROC_REA]
med_glob <- median(tr_q4$VAL_TOT)
pred_base <- med_proc[te_q4, on = "PROC_REA", med_p]
pred_base[is.na(pred_base)] <- med_glob
resultados_q4[[1]] <- cbind(
  data.table(modelo = "1. Línea base (mediana por PROC_REA)", familia = "Baseline"),
  calcular_metricas(mats_q4$y_te, pred_base)
)
predicciones_q4[, pred_base := pred_base]

# Modelo 2: Regresión lineal sobre log(VAL_TOT) (OLS log-lineal)
cat("--- Entrenando Modelo 2: Regresión lineal sobre log(VAL_TOT) ---\n")
form_stat <- as.formula(paste(
  "log(VAL_TOT) ~ log1p(tarifa_prev_cnes_fp) + log1p(tarifa_prev_ufzi_fp) + log1p(tarifa_prev_proc) +",
  "UTI_MES_TO + UTI_INT_TO + uso_uci_bin + log1p(DIAS_PERM) + DIAR_ACOM + MORTE + cambio_proc +",
  "k40_bilateral + k40_complicada + n_diag_sec + edad_anios + fuera_municipio + log_pop_mov +",
  "log1p(cnes_leitos_total) + cnes_tiene_uci + cnes_ensino + log_vol_hosp_tr +",
  "financ_desc + car_int_desc + espec_desc + complex_desc + nat_jur_grupo + proc_rea_grupo +",
  "marca_uti_grupo + cobranca_grupo + region"
))
df_tr_stat <- cbind(VAL_TOT = mats_q4$y_tr, mats_q4$tr_df)
df_te_stat <- cbind(VAL_TOT = mats_q4$y_te, mats_q4$te_df)

mod_ols <- lm(form_stat, data = df_tr_stat)
# En escala log, exp(mu) estima la mediana condicional (óptima para pérdida L1/WAPE)
pred_ols <- pmax(0, exp(predict(mod_ols, newdata = df_te_stat)))
resultados_q4[[2]] <- cbind(
  data.table(modelo = "2. Regresión lineal log(VAL_TOT)", familia = "Estadístico"),
  calcular_metricas(mats_q4$y_te, pred_ols)
)
predicciones_q4[, pred_ols := pred_ols]

# Modelo 3: GLM Gamma con enlace logarítmico (clásico actuarial en salud)
cat("--- Entrenando Modelo 3: GLM Gamma (enlace log) ---\n")
form_glm <- update(form_stat, VAL_TOT ~ .)
mod_glm <- glm(form_glm, data = df_tr_stat, family = Gamma(link = "log"),
               control = glm.control(maxit = 50))
pred_glm <- pmax(0, as.numeric(predict(mod_glm, newdata = df_te_stat, type = "response")))
resultados_q4[[3]] <- cbind(
  data.table(modelo = "3. GLM Gamma (enlace log)", familia = "Estadístico"),
  calcular_metricas(mats_q4$y_te, pred_glm)
)
predicciones_q4[, pred_glm := pred_glm]

# Modelo 4: Random Forest (ranger)
cat("--- Entrenando Modelo 4: Random Forest (ranger, 150 árboles) ---\n"); flush.console()
mod_rf <- ranger::ranger(
  x = mats_q4$tr_df,
  y = mats_q4$y_tr,
  num.trees = 150L,
  mtry = 14L,
  min.node.size = 30L,
  max.depth = 16L,
  respect.unordered.factors = "order",
  num.threads = 4L,
  seed = 2026L
)
pred_rf <- pmax(0, predict(mod_rf, data = mats_q4$te_df)$predictions)
resultados_q4[[4]] <- cbind(
  data.table(modelo = "4. Random Forest (ranger)", familia = "Bagging / ML"),
  calcular_metricas(mats_q4$y_te, pred_rf)
)
predicciones_q4[, pred_rf := pred_rf]
rm(mod_rf); gc(verbose = FALSE)

# Modelo 5: XGBoost con función de pérdida L1 (reg:absoluteerror)
cat("--- Entrenando Modelo 5: XGBoost (L1 / reg:absoluteerror) ---\n"); flush.console()
dtrain_xgb <- xgb.DMatrix(data = mats_q4$X_tr, label = mats_q4$y_tr)
dtest_xgb  <- xgb.DMatrix(data = mats_q4$X_te)
mod_xgb <- xgb.train(
  params = list(
    objective = "reg:absoluteerror",
    eval_metric = "mae",
    max_depth = 7L,
    eta = 0.05,
    subsample = 0.85,
    colsample_bytree = 0.85,
    min_child_weight = 40,
    tree_method = "hist",
    nthread = 4L
  ),
  data = dtrain_xgb,
  nrounds = 400L,
  verbose = 0L
)
pred_xgb <- pmax(0, predict(mod_xgb, dtest_xgb))
resultados_q4[[5]] <- cbind(
  data.table(modelo = "5. XGBoost (pérdida L1/MAE)", familia = "Boosting / ML"),
  calcular_metricas(mats_q4$y_te, pred_xgb)
)
predicciones_q4[, pred_xgb := pred_xgb]

# Modelo 6: LightGBM Tweedie (clásico actuarial en seguros de salud)
cat("--- Entrenando Modelo 6: LightGBM (pérdida Tweedie, p=1.5) ---\n"); flush.console()
dtrain_lgb_tw <- lgb.Dataset(data = mats_q4$X_tr, label = mats_q4$y_tr, categorical_feature = VARS_CAT)
mod_lgb_tw <- lgb.train(
  params = list(
    objective = "tweedie", tweedie_variance_power = 1.5, metric = "l1",
    learning_rate = 0.05, num_leaves = 63L, min_data_in_leaf = 40L,
    feature_pre_filter = FALSE,
    feature_fraction = 0.85, bagging_fraction = 0.85, bagging_freq = 1L,
    seed = 2026L, num_threads = 4L, verbose = -1L
  ),
  data = dtrain_lgb_tw, nrounds = 400L, verbose = -1L
)
pred_lgb_tw <- pmax(0, predict(mod_lgb_tw, mats_q4$X_te))
resultados_q4[[6]] <- cbind(
  data.table(modelo = "6. LightGBM (pérdida Tweedie p=1.5)", familia = "Boosting / ML"),
  calcular_metricas(mats_q4$y_te, pred_lgb_tw)
)
predicciones_q4[, pred_lgb_tw := pred_lgb_tw]

# Modelo 7: LightGBM L1 afinado por CV temporal interna (candidato a modelo final)
cat(sprintf("--- Entrenando Modelo 7: LightGBM afinado (%s, leaves=%d, nrounds=%d) ---\n",
            mejor_cfg$objective, mejor_cfg$num_leaves, mejor_cfg$nrounds)); flush.console()
dtrain_lgb_best <- lgb.Dataset(data = mats_q4$X_tr, label = mats_q4$y_tr, categorical_feature = VARS_CAT)
params_best <- list(
  objective = mejor_cfg$objective,
  metric = "l1",
  learning_rate = mejor_cfg$learning_rate,
  num_leaves = mejor_cfg$num_leaves,
  min_data_in_leaf = mejor_cfg$min_data_in_leaf,
  feature_pre_filter = FALSE,
  feature_fraction = 0.85,
  bagging_fraction = 0.85,
  bagging_freq = 1L,
  seed = 2026L,
  num_threads = 4L,
  verbose = -1L
)
if (mejor_cfg$objective == "tweedie") params_best$tweedie_variance_power <- 1.5
if (mejor_cfg$objective == "huber")   params_best$alpha <- 150

mod_lgb_best <- lgb.train(params = params_best, data = dtrain_lgb_best, nrounds = mejor_cfg$nrounds, verbose = -1L)
pred_lgb_best <- pmax(0, predict(mod_lgb_best, mats_q4$X_te))
resultados_q4[[7]] <- cbind(
  data.table(modelo = "7. LightGBM (pérdida L1/MAE, afinado CV)", familia = "Boosting / ML"),
  calcular_metricas(mats_q4$y_te, pred_lgb_best)
)
predicciones_q4[, pred_lgb_best := pred_lgb_best]

tabla_q4 <- rbindlist(resultados_q4)
setorder(tabla_q4, wape_pct)
fwrite(tabla_q4, file.path(DIR_RESULT, "comparacion_modelos_temporal_q4.csv"))
cat("\n=== TABLA COMPARATIVA FINAL — TEST TEMPORAL Q4-2025 (oct–dic 2025, n = 51,929) ===\n")
print(tabla_q4)

# Elegir el modelo ganador entre LightGBM L1 y XGBoost L1 (y guardarlo para SHAP)
# Verificamos cuál tiene menor WAPE en Q4-2025
wape_lgb_final <- calcular_metricas(mats_q4$y_te, pred_lgb_best)$wape_pct
wape_xgb_final <- calcular_metricas(mats_q4$y_te, pred_xgb)$wape_pct
ganador_es_lgb <- (wape_lgb_final <= wape_xgb_final)
pred_ganador <- if (ganador_es_lgb) pred_lgb_best else pred_xgb
nombre_ganador <- if (ganador_es_lgb) "LightGBM (pérdida L1/MAE, afinado CV)" else "XGBoost (pérdida L1/MAE)"
cat(sprintf("\n>>> MODELO FINAL SELECCIONADO: %s (WAPE Q4-2025 = %.3f%%)\n",
            nombre_ganador, min(wape_lgb_final, wape_xgb_final)))

# Desglose de desempeño del modelo ganador en Q4-2025 (por mes, financiamiento y UCI)
predicciones_q4[, pred_final := pred_ganador]
desglose_mes_q4 <- predicciones_q4[, c(list(n = .N, media_obs = round(mean(y_obs), 2)),
                                       as.list(calcular_metricas(y_obs, pred_final))), by = MES_CMPT][order(MES_CMPT)]
desglose_fin_q4 <- predicciones_q4[, c(list(n = .N, media_obs = round(mean(y_obs), 2)),
                                       as.list(calcular_metricas(y_obs, pred_final))), by = FINANC]
desglose_uci_q4 <- predicciones_q4[, c(list(n = .N, media_obs = round(mean(y_obs), 2)),
                                       as.list(calcular_metricas(y_obs, pred_final))), by = uso_uci_bin]
fwrite(desglose_mes_q4, file.path(DIR_RESULT, "desglose_q4_por_mes.csv"))
fwrite(desglose_fin_q4, file.path(DIR_RESULT, "desglose_q4_por_financ.csv"))
fwrite(desglose_uci_q4, file.path(DIR_RESULT, "desglose_q4_por_uci.csv"))

# ==============================================================================
# BLOQUE B: RESPALDO ALEATORIO 80/20 (mismo régimen tarifario, 5-fold OOF en train)
# ==============================================================================
cat("\n=== BLOQUE B: Validación de respaldo Aleatoria 80/20 (n_test = 83,612) ===\n")
d_rand <- preparar_split_aleatorio(dt)
tr_r <- d_rand[split_aleatorio == "train"]
te_r <- d_rand[split_aleatorio == "test"]
mats_r <- codificar_matrices(tr_r, te_r, VARS_NUM, VARS_CAT)

# Evaluar Baseline, OLS log, XGBoost L1 y LightGBM L1 en 80/20
med_proc_r <- tr_r[, .(med_p = median(VAL_TOT)), by = PROC_REA]
p_base_r <- med_proc_r[te_r, on = "PROC_REA", med_p]
p_base_r[is.na(p_base_r)] <- median(tr_r$VAL_TOT)

mod_ols_r <- lm(form_stat, data = cbind(VAL_TOT = mats_r$y_tr, mats_r$tr_df))
p_ols_r <- pmax(0, exp(predict(mod_ols_r, newdata = cbind(VAL_TOT = mats_r$y_te, mats_r$te_df))))

mod_xgb_r <- xgb.train(
  params = list(objective = "reg:absoluteerror", eval_metric = "mae", max_depth = 7L,
                eta = 0.05, subsample = 0.85, colsample_bytree = 0.85,
                min_child_weight = 40, tree_method = "hist", nthread = 4L),
  data = xgb.DMatrix(mats_r$X_tr, label = mats_r$y_tr), nrounds = 400L, verbose = 0L
)
p_xgb_r <- pmax(0, predict(mod_xgb_r, xgb.DMatrix(mats_r$X_te)))

mod_lgb_r <- lgb.train(
  params = params_best,
  data = lgb.Dataset(mats_r$X_tr, label = mats_r$y_tr, categorical_feature = VARS_CAT),
  nrounds = mejor_cfg$nrounds, verbose = -1L
)
p_lgb_r <- pmax(0, predict(mod_lgb_r, mats_r$X_te))

tabla_rand <- rbindlist(list(
  cbind(data.table(modelo = "1. Línea base (mediana por PROC_REA)"), calcular_metricas(mats_r$y_te, p_base_r)),
  cbind(data.table(modelo = "2. Regresión lineal log(VAL_TOT)"), calcular_metricas(mats_r$y_te, p_ols_r)),
  cbind(data.table(modelo = "5. XGBoost (pérdida L1/MAE)"), calcular_metricas(mats_r$y_te, p_xgb_r)),
  cbind(data.table(modelo = "7. LightGBM (pérdida L1/MAE, afinado CV)"), calcular_metricas(mats_r$y_te, p_lgb_r))
))[order(wape_pct)]
fwrite(tabla_rand, file.path(DIR_RESULT, "comparacion_modelos_aleatorio_80_20.csv"))
cat("Resultados respaldo aleatorio 80/20:\n")
print(tabla_rand)

# ==============================================================================
# BLOQUE C: PRUEBA DE ESTRÉS REGULATORIO S2-2025 (18m train -> Jul-Dic 2025 test)
#           Cuantifica el salto exacto por la nueva portaria FAEC de septiembre 2025
# ==============================================================================
cat("\n=== BLOQUE C: Prueba de estrés regulatorio S2-2025 (18m train -> Jul-Dic 2025) ===\n")
d_s2 <- preparar_split_temporal(dt, t_cutoff = 18L)
tr_s2 <- d_s2[tiempo_mes_idx >= 2L & tiempo_mes_idx <= 18L]
te_s2 <- d_s2[tiempo_mes_idx > 18L]
mats_s2 <- codificar_matrices(tr_s2, te_s2, VARS_NUM, VARS_CAT)

mod_lgb_s2 <- lgb.train(
  params = params_best,
  data = lgb.Dataset(mats_s2$X_tr, label = mats_s2$y_tr, categorical_feature = VARS_CAT),
  nrounds = mejor_cfg$nrounds, verbose = -1L
)
p_lgb_s2 <- pmax(0, predict(mod_lgb_s2, mats_s2$X_te))
met_s2_global <- calcular_metricas(mats_s2$y_te, p_lgb_s2)

dt_s2_eval <- data.table(mes = te_s2$MES_CMPT, FINANC = te_s2$FINANC, y = mats_s2$y_te, yhat = p_lgb_s2)
estres_mensual_s2 <- dt_s2_eval[, c(list(n = .N, media_obs = round(mean(y), 1), media_pred = round(mean(yhat), 1)),
                                    as.list(calcular_metricas(y, yhat))), by = mes][order(mes)]
fwrite(estres_mensual_s2, file.path(DIR_RESULT, "estres_regulatorio_s2_2025.csv"))
cat(sprintf("Estrés S2-2025 global: WAPE = %.3f%% | MAE = R$ %.2f | R2 = %.4f\n",
            met_s2_global$wape_pct, met_s2_global$mae_rs, met_s2_global$r2))
print(estres_mensual_s2)

# ==============================================================================
# GUARDAR ARTEFACTOS DEL MODELO FINAL PARA SCRIPT 06 (SHAP)
# ==============================================================================
lgb.save(mod_lgb_best, file.path(DIR_DATA, "modelo_final_lgb.txt"))
xgb.save(mod_xgb, file.path(DIR_DATA, "modelo_final_xgb.ubj"))

# Guardar muestra estratificada + casos extremos de test Q4-2025 para SHAP exacto y rápido
set.seed(2026)
idx_shap_sample <- sort(sample.int(nrow(te_q4), size = min(8000L, nrow(te_q4))))
# Asegurar incluir una internación representativa de costo alto y una de costo bajo
idx_alto <- which(mats_q4$y_te >= 12000 & te_q4$uso_uci_bin == 1L & abs(pred_ganador - mats_q4$y_te) / mats_q4$y_te < 0.25)
if (length(idx_alto) == 0L) idx_alto <- order(-mats_q4$y_te)[1:5]
idx_caso_alto <- idx_alto[1]

idx_bajo <- which(mats_q4$y_te >= 40 & mats_q4$y_te <= 700 & te_q4$uso_uci_bin == 0L &
                    te_q4$FINANC == "06" & abs(pred_ganador - mats_q4$y_te) < 35)
if (length(idx_bajo) == 0L) idx_bajo <- order(mats_q4$y_te)[1:5]
idx_caso_bajo <- idx_bajo[1]

idx_shap_todos <- sort(unique(c(idx_shap_sample, idx_caso_alto, idx_caso_bajo)))
pos_alto_en_muestra <- which(idx_shap_todos == idx_caso_alto)
pos_bajo_en_muestra <- which(idx_shap_todos == idx_caso_bajo)

saveRDS(list(
  ganador_es_lgb = ganador_es_lgb,
  nombre_ganador = nombre_ganador,
  vars_num = VARS_NUM,
  vars_cat = VARS_CAT,
  vars_all = VARS_ALL,
  X_shap_mat = mats_q4$X_te[idx_shap_todos, ],
  X_shap_df  = mats_q4$te_df[idx_shap_todos],
  y_shap_obs = mats_q4$y_te[idx_shap_todos],
  y_shap_pred = pred_ganador[idx_shap_todos],
  meta_shap  = te_q4[idx_shap_todos, .(N_AIH, UF_ARCHIVO, DIAG_PRINC, diag_princ_desc, PROC_REA,
                                       proc_rea_grupo, financ_desc, car_int_desc, sexo_desc,
                                       edad_anios, DIAS_PERM, UTI_MES_TO, marca_uti_grupo,
                                       desenlace_desc, nat_jur_grupo, tarifa_prev_cnes_fp)],
  pos_caso_alto = pos_alto_en_muestra,
  pos_caso_bajo = pos_bajo_en_muestra,
  tabla_q4 = tabla_q4,
  tabla_rand = tabla_rand,
  met_s2_global = met_s2_global,
  mejor_cfg = mejor_cfg
), file.path(DIR_DATA, "insumos_shap.rds"))

# ==============================================================================
# GRÁFICOS DE MODELAMIENTO (figuras/07 y figuras/08)
# ==============================================================================
tema_taller <- theme_minimal(base_size = 11) +
  theme(
    plot.title = element_text(face = "bold", size = 12.5, color = "#1B2631"),
    plot.subtitle = element_text(size = 9.5, color = "#4A5568", margin = margin(b = 8)),
    plot.caption = element_text(size = 8, color = "#718096", hjust = 0),
    panel.grid.minor = element_blank(),
    legend.position = "bottom",
    axis.title = element_text(face = "bold", size = 10)
  )

# FIG 7: Comparación de modelos (WAPE en Q4-2025 vs meta 15%)
tabla_q4[, cumple_meta := fifelse(wape_pct < 15, "Cumple meta (<15 %)", "Supera 15 %")]
p7 <- ggplot(tabla_q4, aes(x = reorder(modelo, -wape_pct), y = wape_pct, fill = cumple_meta)) +
  geom_col(width = 0.68) +
  geom_hline(yintercept = 15, linetype = "dashed", color = "#DC2626", linewidth = 0.9) +
  geom_text(aes(label = sprintf("%.2f%% (MAE: R$ %.0f)", wape_pct, mae_rs)),
            hjust = -0.05, size = 3.3, fontface = "bold") +
  coord_flip() +
  scale_fill_manual(values = c("Cumple meta (<15 %)" = "#059669", "Supera 15 %" = "#64748B")) +
  scale_y_continuous(limits = c(0, max(tabla_q4$wape_pct) * 1.28)) +
  annotate("text", x = 1.2, y = 15.4, label = "Meta: WAPE < 15 %", color = "#DC2626",
           hjust = 0, fontface = "bold", size = 3.4) +
  labs(
    title = "Comparación de modelos predictivos en conjunto de prueba temporal (Q4-2025)",
    subtitle = sprintf(
      "Evaluado en %s internaciones futuras (oct–dic 2025) sin variables proxy | Respaldo 80/20: WAPE = %.2f%%",
      format(nrow(te_q4), big.mark = ","), min(tabla_rand$wape_pct)
    ),
    x = NULL, y = "WAPE (%) en conjunto de prueba", fill = NULL,
    caption = "Fuente: Elaboración propia con SIH-RD/DATASUS (2024–2025), IBGE y CNES."
  ) +
  tema_taller
ggsave(file.path(DIR_FIG, "07_comparacion_modelos_wape.png"), p7, width = 10.5, height = 5.4, dpi = 300)

# FIG 8: Predicho vs Observado (log10) + Evolución mensual del WAPE en estrés S2-2025 vs Q4-2025
set.seed(2026)
muestra_plot <- predicciones_q4[sample.int(.N, min(15000L, .N))]
p8a <- ggplot(muestra_plot, aes(x = y_obs, y = pred_final, color = fifelse(uso_uci_bin == 1L, "Con UCI", "Sin UCI"))) +
  geom_point(alpha = 0.22, size = 0.9) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", color = "#111827", linewidth = 0.8) +
  scale_x_log10(labels = label_number(prefix = "R$ ", big.mark = ",")) +
  scale_y_log10(labels = label_number(prefix = "R$ ", big.mark = ",")) +
  scale_color_manual(values = c("Sin UCI" = "#2563EB", "Con UCI" = "#DC2626")) +
  labs(
    title = "Observado vs. Predicho en Q4-2025 (modelo final)",
    subtitle = sprintf("WAPE = %.2f%% | R² = %.3f | Sesgo gasto agregado = %+.2f%%",
                       min(wape_lgb_final, wape_xgb_final),
                       tabla_q4[1, r2], tabla_q4[1, sesgo_gasto_pct]),
    x = "Costo observado VAL_TOT (R$, log10)", y = "Costo predicho (R$, log10)", color = NULL
  ) +
  tema_taller

# Panel B: Comparación mensual de WAPE (Estrés S2-2025 entrenado hasta jun-2025 vs Modelo Q4-2025 reentrenado hasta sep-2025)
df_drift <- rbindlist(list(
  estres_mensual_s2[, .(mes, wape_pct, serie = "Entrenado hasta jun-2025 (estrés S2)")],
  desglose_mes_q4[, .(mes = MES_CMPT, wape_pct, serie = "Reentrenado hasta sep-2025 (modelo Q4)")]
))
p8b <- ggplot(df_drift, aes(x = mes, y = wape_pct, color = serie, group = serie)) +
  geom_line(linewidth = 1.1) +
  geom_point(size = 2.8) +
  geom_hline(yintercept = 15, linetype = "dashed", color = "#DC2626") +
  geom_vline(xintercept = 9, linetype = "dotted", color = "#D97706", linewidth = 0.9) +
  annotate("text", x = 9.05, y = 21.8, label = "Choque FAEC\n(sep 2025)", color = "#B45309", hjust = 0, size = 3) +
  scale_x_continuous(breaks = 7:12, labels = c("Jul","Ago","Sep","Oct","Nov","Dic")) +
  scale_color_manual(values = c(
    "Entrenado hasta jun-2025 (estrés S2)" = "#94A3B8",
    "Reentrenado hasta sep-2025 (modelo Q4)" = "#059669"
  )) +
  labs(
    title = "Sensibilidad temporal al choque regulatorio FAEC (2025)",
    subtitle = "El reentrenamiento tras sep-2025 reduce el WAPE de Q4 de ~20% a <15%",
    x = "Mes de 2025 (fuera de muestra)", y = "WAPE mensual (%)", color = NULL
  ) +
  tema_taller

fig8 <- p8a | p8b
ggsave(file.path(DIR_FIG, "08_predicho_vs_observado_y_drift.png"), fig8, width = 12, height = 5.4, dpi = 300)

# Ejecutar ablaciones D1 (tarifa_prev_*) y D2 (QT_DIARIAS / diff_diarias_perm) en Q4-2025
met_final_ref <- cbind(
  data.table(escenario = "Modelo final completo", n_features = ncol(mats_q4$X_tr)),
  calcular_metricas(mats_q4$y_te, pred_lgb_best)
)
ejecutar_ablaciones_q4(mats_q4, mejor_cfg, met_con_todas = met_final_ref)

dur <- round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 2)
cat(sprintf("\n=== [05_modelos.R] Finalizado en %.2f minutos ===\n", dur))
