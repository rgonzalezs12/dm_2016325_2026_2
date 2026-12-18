library(arrow)
library(data.table)
library(lightgbm)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))
wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
rmse_fn <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

fp <- readRDS("resultados/resumen_features_proxies.rds")
dt[, split_q4 := fifelse(ANO_CMPT == 2025 & MES_CMPT >= 10, "test", "train")]

# Verificar primero: para 2025-Q4 (Oct-Dic 2025), si predecimos con la tarifa más reciente del hospital
# observada en train (<= 2025-09, priorizando 2025-09 > 2025-08 > ...), ¿cuál es el WAPE?
tr_q4 <- dt[split_q4 == "train"]
te_q4 <- dt[split_q4 == "test"]

# Para cada (cnes7, FINANC, PROC_REA) en train, obtener la mediana del ÚLTIMO mes observado en train (sin UCI)
last_cfp <- tr_q4[uso_uci_bin == 0L, .(
  med_m = median(VAL_TOT),
  n_m = .N
), by = .(cnes7, FINANC, PROC_REA, tiempo_mes_idx)][order(cnes7, FINANC, PROC_REA, -tiempo_mes_idx)]
last_cfp <- last_cfp[, .SD[1], by = .(cnes7, FINANC, PROC_REA)]

last_cf <- tr_q4[uso_uci_bin == 0L, .(
  med_m = median(VAL_TOT),
  n_m = .N
), by = .(cnes7, FINANC, tiempo_mes_idx)][order(cnes7, FINANC, -tiempo_mes_idx)]
last_cf <- last_cf[, .SD[1], by = .(cnes7, FINANC)]

# Probar LightGBM en Q4-2025 con pesos de recencia fuertes (alpha = 0.25 y 0.40) + sin tiempo_mes_idx vs con
vars_num <- unique(c(fp$vars_num_modelo, "tiempo_mes_idx"))
vars_cat <- unique(c(fp$vars_cat_modelo, "cnes7", "UF_ZI", "PROC_REA", "NAT_JUR", "COBRANCA", "MARCA_UTI"))
vars_use <- c(vars_num, vars_cat)

d_sub <- copy(dt[, c("VAL_TOT", "split_q4", "split_temporal", "split_aleatorio", "ANO_CMPT", "MES_CMPT", vars_use), with = FALSE])
for (vc in vars_cat) {
  vals <- as.character(d_sub[[vc]])
  vals[is.na(vals)] <- "DESCONOCIDO"
  set(d_sub, j = vc, value = as.integer(factor(vals)))
}

for (alpha in c(0.20, 0.35, 0.50)) {
  tr <- d_sub[split_q4 == "train"]
  te <- d_sub[split_q4 == "test"]
  X_tr <- as.matrix(tr[, ..vars_use]); y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use]); y_te <- te$VAL_TOT
  w_tr <- exp(alpha * (tr$tiempo_mes_idx - max(tr$tiempo_mes_idx)))

  dtrain <- lgb.Dataset(data = X_tr, label = y_tr, weight = w_tr, categorical_feature = vars_cat)
  params <- list(
    objective = "regression_l1", metric = "l1",
    learning_rate = 0.05, num_leaves = 127L, min_data_in_leaf = 25L,
    cat_smooth = 10, feature_fraction = 0.85, bagging_fraction = 0.85, bagging_freq = 1L,
    seed = 2026L, num_threads = 6L, verbose = -1L
  )
  mod <- lgb.train(params = params, data = dtrain, nrounds = 500L, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))
  cat(sprintf("Q4-2025 (21m/3m) alpha=%.2f | WAPE: %6.3f%% | MAE: R$ %6.2f | RMSE: R$ %6.2f | R2: %.4f\n",
              alpha, wape_fn(y_te, pred), mae_fn(y_te, pred), rmse_fn(y_te, pred), r2_fn(y_te, pred)))
  # WAPE por mes dentro de Q4-2025
  tmp <- data.table(mes = te$MES_CMPT, y = y_te, yhat = pred)
  print(tmp[, .(n=.N, wape=round(wape_fn(y, yhat), 2)), by=mes][order(mes)])
}
