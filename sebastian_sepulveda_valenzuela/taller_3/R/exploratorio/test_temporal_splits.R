library(arrow)
library(data.table)
library(lightgbm)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))
wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
rmse_fn <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

fp <- readRDS("resultados/resumen_features_proxies.rds")

# Split temporal Q4 2025 (21 meses train -> 3 meses futuros test: 2025-10 a 2025-12)
dt[, split_q4 := fifelse(ANO_CMPT == 2025 & MES_CMPT >= 10, "test", "train")]

vars_num_base <- unique(c(fp$vars_num_modelo))
vars_cat_base <- unique(c(fp$vars_cat_modelo, "cnes7", "UF_ZI", "mun_mov6", "PROC_REA", "PROC_SOLIC", "NAT_JUR", "COBRANCA", "MARCA_UTI"))

probar_lgb <- function(split_col, incluir_tiempo = FALSE, obj = "regression_l1", nrounds = 600L, label = "") {
  vnum <- if (incluir_tiempo) unique(c(vars_num_base, "tiempo_mes_idx", "anio_cmpt_int")) else setdiff(vars_num_base, c("tiempo_mes_idx", "anio_cmpt_int"))
  vcat <- vars_cat_base
  vars_use <- c(vnum, vcat)

  d_sub <- copy(dt[, c("VAL_TOT", split_col, vars_use), with = FALSE])
  for (vc in vcat) {
    vals <- as.character(d_sub[[vc]])
    vals[is.na(vals)] <- "DESCONOCIDO"
    set(d_sub, j = vc, value = as.integer(factor(vals)))
  }
  tr <- d_sub[get(split_col) == "train"]
  te <- d_sub[get(split_col) == "test"]
  X_tr <- as.matrix(tr[, ..vars_use]); y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use]); y_te <- te$VAL_TOT

  dtrain <- lgb.Dataset(data = X_tr, label = y_tr, categorical_feature = vcat)
  params <- list(
    objective = obj,
    metric = "l1",
    learning_rate = 0.05,
    num_leaves = 127L,
    min_data_in_leaf = 30L,
    cat_smooth = 15,
    feature_fraction = 0.85,
    bagging_fraction = 0.85,
    bagging_freq = 1L,
    seed = 2026L,
    num_threads = 6L,
    verbose = -1L
  )
  mod <- lgb.train(params = params, data = dtrain, nrounds = nrounds, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))
  cat(sprintf("%-50s | WAPE: %6.3f%% | MAE: R$ %6.2f | RMSE: R$ %6.2f | R2: %.4f\n",
              label, wape_fn(y_te, pred), mae_fn(y_te, pred), rmse_fn(y_te, pred), r2_fn(y_te, pred)))
}

probar_lgb("split_temporal", FALSE, "regression_l1", 600L, "Temporal S2-2025 (18m/6m) SIN tiempo_mes_idx")
probar_lgb("split_q4",       TRUE,  "regression_l1", 600L, "Temporal Q4-2025 (21m/3m) CON tiempo_mes_idx")
probar_lgb("split_q4",       FALSE, "regression_l1", 600L, "Temporal Q4-2025 (21m/3m) SIN tiempo_mes_idx")
