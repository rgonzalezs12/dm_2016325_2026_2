library(arrow)
library(data.table)
library(lightgbm)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))
wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

fp <- readRDS("resultados/resumen_features_proxies.rds")

# Agregar features legítimas del hospital/municipio/tiempo que faltaban:
# cnes7, UF_ZI, mun_mov6, PROC_REA completo, tiempo_mes_idx, ANO_CMPT
vars_num <- unique(c(fp$vars_num_modelo, "tiempo_mes_idx", "anio_cmpt_int"))
vars_cat <- unique(c(fp$vars_cat_modelo, "cnes7", "UF_ZI", "mun_mov6", "PROC_REA", "PROC_SOLIC", "NAT_JUR", "COBRANCA", "MARCA_UTI"))

# Test 1: LightGBM L1 con cnes7, UF_ZI, mun_mov6, PROC_REA como categóricas nativas (SIN target encoding!)
run_test <- function(split_col, use_sample_weights = FALSE, label_name = "") {
  vars_use <- c(vars_num, vars_cat)
  d_sub <- copy(dt[, c("VAL_TOT", split_col, "tiempo_mes_idx", vars_use), with = FALSE])
  for (vc in vars_cat) {
    vals <- as.character(d_sub[[vc]])
    vals[is.na(vals)] <- "DESCONOCIDO"
    set(d_sub, j = vc, value = as.integer(factor(vals)))
  }
  tr <- d_sub[get(split_col) == "train"]
  te <- d_sub[get(split_col) == "test"]
  X_tr <- as.matrix(tr[, ..vars_use]); y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use]); y_te <- te$VAL_TOT

  w_tr <- if (use_sample_weights) exp(0.08 * (tr$tiempo_mes_idx - max(tr$tiempo_mes_idx))) else NULL

  dtrain <- lgb.Dataset(data = X_tr, label = y_tr, weight = w_tr, categorical_feature = vars_cat)
  params <- list(
    objective = "regression_l1",
    metric = "l1",
    learning_rate = 0.06,
    num_leaves = 127L,
    min_data_in_leaf = 30L,
    cat_smooth = 15,
    max_bin_by_feature = NULL,
    feature_fraction = 0.85,
    bagging_fraction = 0.85,
    bagging_freq = 1L,
    seed = 2026L,
    num_threads = 6L,
    verbose = -1L
  )
  mod <- lgb.train(params = params, data = dtrain, nrounds = 500L, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))
  cat(sprintf("%-45s | WAPE: %6.3f%% | MAE: R$ %6.2f | R2: %.4f\n",
              label_name, wape_fn(y_te, pred), mae_fn(y_te, pred), r2_fn(y_te, pred)))
}

run_test("split_temporal", FALSE, "Temporal (2025-S2) - Sin pesos temporales")
run_test("split_temporal", TRUE,  "Temporal (2025-S2) - Con pesos recencia")
run_test("split_aleatorio", FALSE, "Aleatorio (80/20)  - Sin pesos")
