library(arrow)
library(data.table)
library(lightgbm)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))
wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
rmse_fn <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

# Función 100% sin fuga: calcula estadísticas históricas (mediana suavizada Empirical Bayes)
# usando 5-fold out-of-fold DENTRO de train, y el mapa completo de train para test.
# Para la partición temporal, además calcula el perfil reciente (últimos 6 meses de train, 2025-S1)
# para reflejar la tarifa vigente de cada hospital sin tocar jamás el conjunto test.
agregar_te_sin_fuga <- function(dt_all, split_col, es_temporal = TRUE) {
  d <- copy(dt_all)
  d[, row_id := .I]
  idx_tr <- which(d[[split_col]] == "train")
  idx_te <- which(d[[split_col]] == "test")

  tr <- d[idx_tr]
  te <- d[idx_te]

  # Folds estratificados aleatorios dentro de train (5 folds)
  set.seed(2026)
  tr[, fold_te := sample(rep(1:5, length.out = .N))]

  # Función de suavizado Empirical Bayes: (n * stat + m * prior) / (n + m)
  fit_map <- function(df_src, grp_cols, prior_val, m = 10) {
    df_src[, .(
      n_g = .N,
      med_g = median(VAL_TOT),
      mean_g = mean(VAL_TOT)
    ), by = grp_cols][, `:=`(
      val_med = (n_g * med_g + m * prior_val) / (n_g + m),
      val_mean = (n_g * mean_g + m * prior_val) / (n_g + m)
    )]
  }

  # Excluir casos extremos con UCI al estimar la tarifa base hospitalaria para no contaminar la tarifa quirúrgica base
  global_med_no_uci <- median(tr[uso_uci_bin == 0L, VAL_TOT])

  # 1) Calcular out-of-fold para train
  tr[, `:=`(
    te_proc = NA_real_,
    te_uf_fin_proc = NA_real_,
    te_ufzi_fin_proc = NA_real_,
    te_cnes_fin_proc = NA_real_,
    te_cnes_fin = NA_real_,
    te_cnes_reciente = NA_real_
  )]

  for (k in 1:5) {
    src <- tr[fold_te != k & uso_uci_bin == 0L]
    tgt_idx <- which(tr$fold_te == k)
    tgt <- tr[tgt_idx]

    m_proc <- fit_map(src, "PROC_REA", global_med_no_uci, m = 5)
    m_uf   <- fit_map(src, c("UF_ARCHIVO", "FINANC", "PROC_REA"), global_med_no_uci, m = 8)
    m_ufzi <- fit_map(src, c("UF_ZI", "FINANC", "PROC_REA"), global_med_no_uci, m = 8)
    m_cf   <- fit_map(src, c("cnes7", "FINANC"), global_med_no_uci, m = 8)
    m_cfp  <- fit_map(src, c("cnes7", "FINANC", "PROC_REA"), global_med_no_uci, m = 6)

    # Reciente: últimos 6 meses de train (si temporal: tiempo_mes_idx >= 13, i.e., 2025-S1)
    src_rec <- if (es_temporal) src[tiempo_mes_idx >= 13L] else src
    m_rec <- fit_map(src_rec, c("cnes7", "FINANC", "PROC_REA"), global_med_no_uci, m = 4)

    v_proc <- m_proc[tgt, on = "PROC_REA", val_med]
    v_proc[is.na(v_proc)] <- global_med_no_uci

    v_uf <- m_uf[tgt, on = c("UF_ARCHIVO", "FINANC", "PROC_REA"), val_med]
    v_uf[is.na(v_uf)] <- v_proc[is.na(v_uf)]

    v_ufzi <- m_ufzi[tgt, on = c("UF_ZI", "FINANC", "PROC_REA"), val_med]
    v_ufzi[is.na(v_ufzi)] <- v_uf[is.na(v_ufzi)]

    v_cf <- m_cf[tgt, on = c("cnes7", "FINANC"), val_med]
    v_cf[is.na(v_cf)] <- v_ufzi[is.na(v_cf)]

    v_cfp <- m_cfp[tgt, on = c("cnes7", "FINANC", "PROC_REA"), val_med]
    v_cfp[is.na(v_cfp)] <- v_ufzi[is.na(v_cfp)]

    v_rec <- m_rec[tgt, on = c("cnes7", "FINANC", "PROC_REA"), val_med]
    v_rec[is.na(v_rec)] <- v_cfp[is.na(v_rec)]

    tr[tgt_idx, `:=`(
      te_proc = v_proc,
      te_uf_fin_proc = v_uf,
      te_ufzi_fin_proc = v_ufzi,
      te_cnes_fin = v_cf,
      te_cnes_fin_proc = v_cfp,
      te_cnes_reciente = v_rec
    )]
  }

  # 2) Ajustar mapas completos con TODO train (sin UCI) y aplicar a test
  src_full <- tr[uso_uci_bin == 0L]
  m_proc <- fit_map(src_full, "PROC_REA", global_med_no_uci, m = 5)
  m_uf   <- fit_map(src_full, c("UF_ARCHIVO", "FINANC", "PROC_REA"), global_med_no_uci, m = 8)
  m_ufzi <- fit_map(src_full, c("UF_ZI", "FINANC", "PROC_REA"), global_med_no_uci, m = 8)
  m_cf   <- fit_map(src_full, c("cnes7", "FINANC"), global_med_no_uci, m = 8)
  m_cfp  <- fit_map(src_full, c("cnes7", "FINANC", "PROC_REA"), global_med_no_uci, m = 6)
  src_rec_full <- if (es_temporal) src_full[tiempo_mes_idx >= 13L] else src_full
  m_rec  <- fit_map(src_rec_full, c("cnes7", "FINANC", "PROC_REA"), global_med_no_uci, m = 4)

  v_proc <- m_proc[te, on = "PROC_REA", val_med]; v_proc[is.na(v_proc)] <- global_med_no_uci
  v_uf   <- m_uf[te, on = c("UF_ARCHIVO", "FINANC", "PROC_REA"), val_med]; v_uf[is.na(v_uf)] <- v_proc[is.na(v_uf)]
  v_ufzi <- m_ufzi[te, on = c("UF_ZI", "FINANC", "PROC_REA"), val_med]; v_ufzi[is.na(v_ufzi)] <- v_uf[is.na(v_ufzi)]
  v_cf   <- m_cf[te, on = c("cnes7", "FINANC"), val_med]; v_cf[is.na(v_cf)] <- v_ufzi[is.na(v_cf)]
  v_cfp  <- m_cfp[te, on = c("cnes7", "FINANC", "PROC_REA"), val_med]; v_cfp[is.na(v_cfp)] <- v_ufzi[is.na(v_cfp)]
  v_rec  <- m_rec[te, on = c("cnes7", "FINANC", "PROC_REA"), val_med]; v_rec[is.na(v_rec)] <- v_cfp[is.na(v_rec)]

  te[, `:=`(
    te_proc = v_proc,
    te_uf_fin_proc = v_uf,
    te_ufzi_fin_proc = v_ufzi,
    te_cnes_fin = v_cf,
    te_cnes_fin_proc = v_cfp,
    te_cnes_reciente = v_rec
  )]

  tr[, fold_te := NULL]
  res <- rbindlist(list(tr, te), use.names = TRUE)[order(row_id)]
  res[, row_id := NULL]
  res
}

fp <- readRDS("resultados/resumen_features_proxies.rds")

probar <- function(split_col, es_temp) {
  d2 <- agregar_te_sin_fuga(dt, split_col, es_temporal = es_temp)
  vars_num <- unique(c(
    fp$vars_num_modelo,
    "te_proc", "te_uf_fin_proc", "te_ufzi_fin_proc",
    "te_cnes_fin", "te_cnes_fin_proc", "te_cnes_reciente"
  ))
  vars_cat <- unique(c(fp$vars_cat_modelo, "MARCA_UTI"))
  vars_use <- c(vars_num, vars_cat)

  for (vc in vars_cat) {
    vals <- as.character(d2[[vc]])
    vals[is.na(vals)] <- "DESCONOCIDO"
    set(d2, j = vc, value = as.integer(factor(vals)))
  }

  tr <- d2[get(split_col) == "train"]
  te <- d2[get(split_col) == "test"]
  X_tr <- as.matrix(tr[, ..vars_use]); y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use]); y_te <- te$VAL_TOT

  dtrain <- lgb.Dataset(data = X_tr, label = y_tr, categorical_feature = vars_cat)
  params <- list(
    objective = "regression_l1",
    metric = "l1",
    learning_rate = 0.05,
    num_leaves = 63L,
    min_data_in_leaf = 40L,
    feature_fraction = 0.85,
    bagging_fraction = 0.85,
    bagging_freq = 1L,
    seed = 2026L,
    num_threads = 6L,
    verbose = -1L
  )
  mod <- lgb.train(params = params, data = dtrain, nrounds = 500L, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))
  cat(sprintf("Split %-15s | WAPE: %6.3f%% | MAE: R$ %6.2f | RMSE: R$ %6.2f | R2: %.4f\n",
              split_col, wape_fn(y_te, pred), mae_fn(y_te, pred), rmse_fn(y_te, pred), r2_fn(y_te, pred)))
}

probar("split_temporal", TRUE)
probar("split_aleatorio", FALSE)
