library(arrow)
library(data.table)
library(lightgbm)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))
wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
rmse_fn <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

# Función estrictamente CAUSAL (expanding lag >= 1 mes) para la tarifa histórica del hospital:
# Para una observación en el mes t (con tope en t_cutoff para el conjunto de prueba):
#   solo se usa información de meses estrictamente anteriores (< min(t, t_cutoff + 1)),
#   es decir, para test (t > t_cutoff) SOLO se usan meses <= t_cutoff (NUNCA test!).
# Se toma la mediana del mes más reciente disponible (rolling join backward de data.table).
construir_tarifas_causales <- function(dt_in, t_cutoff) {
  d <- copy(dt_in)
  d[, t_query := fifelse(tiempo_mes_idx <= t_cutoff, tiempo_mes_idx - 1L, t_cutoff)]
  d[, row_id := .I]

  # Fuente estrictamente <= t_cutoff y sin UCI (para estimar tarifa base hospitalaria limpia)
  src <- d[tiempo_mes_idx <= t_cutoff & uso_uci_bin == 0L]
  global_med <- median(src$VAL_TOT)

  # Helper rolling backward join: último mes <= t_query en que existió esa clave
  ultimo_valor <- function(key_cols, col_out, fallback_vec) {
    agg <- src[, .(val = median(VAL_TOT), n_m = .N), by = c(key_cols, "tiempo_mes_idx")]
    # Rolling join por key_cols + tiempo_mes_idx <= t_query
    setnames(agg, "tiempo_mes_idx", "t_query")
    setkeyv(agg, c(key_cols, "t_query"))
    res <- agg[d[, c(key_cols, "t_query"), with = FALSE], on = c(key_cols, "t_query"), roll = Inf, val]
    res[is.na(res)] <- fallback_vec[is.na(res)]
    res
  }

  # Nivel 1: PROC_REA
  v_proc <- ultimo_valor("PROC_REA", "tarifa_prev_proc", rep(global_med, nrow(d)))
  # Nivel 2: UF + FINANC + PROC_REA
  v_uf_fp <- ultimo_valor(c("UF_ARCHIVO", "FINANC", "PROC_REA"), "tarifa_prev_uf_fp", v_proc)
  # Nivel 3: UF_ZI + FINANC + PROC_REA
  v_ufzi_fp <- ultimo_valor(c("UF_ZI", "FINANC", "PROC_REA"), "tarifa_prev_ufzi_fp", v_uf_fp)
  # Nivel 4: CNES + FINANC
  v_cnes_f <- ultimo_valor(c("cnes7", "FINANC"), "tarifa_prev_cnes_f", v_ufzi_fp)
  # Nivel 5: CNES + FINANC + PROC_REA (más específico)
  v_cnes_fp <- ultimo_valor(c("cnes7", "FINANC", "PROC_REA"), "tarifa_prev_cnes_fp", v_ufzi_fp)

  # Además: mediana histórica acumulada de todo train (hasta t_query) de CNES+FINANC+PROC
  # para distinguir hospitales estables vs volátiles
  d[, `:=`(
    tarifa_prev_proc    = v_proc,
    tarifa_prev_uf_fp   = v_uf_fp,
    tarifa_prev_ufzi_fp = v_ufzi_fp,
    tarifa_prev_cnes_f  = v_cnes_f,
    tarifa_prev_cnes_fp = v_cnes_fp
  )]
  d[, ratio_cnes_vs_proc := tarifa_prev_cnes_fp / pmax(1, tarifa_prev_proc)]
  d[, `:=`(t_query = NULL, row_id = NULL)]
  d
}

fp <- readRDS("resultados/resumen_features_proxies.rds")

evaluar_causal <- function(t_cutoff, nombre) {
  d2 <- construir_tarifas_causales(dt, t_cutoff)
  vars_num <- unique(c(
    fp$vars_num_modelo,
    "tarifa_prev_proc", "tarifa_prev_uf_fp", "tarifa_prev_ufzi_fp",
    "tarifa_prev_cnes_f", "tarifa_prev_cnes_fp", "ratio_cnes_vs_proc"
  ))
  vars_cat <- unique(c(fp$vars_cat_modelo, "MARCA_UTI"))
  vars_use <- c(vars_num, vars_cat)

  for (vc in vars_cat) {
    vals <- as.character(d2[[vc]])
    vals[is.na(vals)] <- "DESCONOCIDO"
    set(d2, j = vc, value = as.integer(factor(vals)))
  }

  # Entrenar con meses 2..t_cutoff (mes 1 tiene lag NA/fallback) y probar en > t_cutoff
  tr <- d2[tiempo_mes_idx >= 2L & tiempo_mes_idx <= t_cutoff]
  te <- d2[tiempo_mes_idx > t_cutoff]
  X_tr <- as.matrix(tr[, ..vars_use]); y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use]); y_te <- te$VAL_TOT

  dtrain <- lgb.Dataset(data = X_tr, label = y_tr, categorical_feature = vars_cat)
  params <- list(
    objective = "regression_l1", metric = "l1",
    learning_rate = 0.05, num_leaves = 63L, min_data_in_leaf = 40L,
    feature_fraction = 0.85, bagging_fraction = 0.85, bagging_freq = 1L,
    seed = 2026L, num_threads = 6L, verbose = -1L
  )
  mod <- lgb.train(params = params, data = dtrain, nrounds = 500L, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))
  cat(sprintf("%-40s | WAPE: %6.3f%% | MAE: R$ %6.2f | RMSE: R$ %6.2f | R2: %.4f\n",
              nombre, wape_fn(y_te, pred), mae_fn(y_te, pred), rmse_fn(y_te, pred), r2_fn(y_te, pred)))
  tmp <- data.table(mes = te$MES_CMPT, y = y_te, yhat = pred)
  print(tmp[, .(n=.N, wape=round(wape_fn(y, yhat), 2)), by=mes][order(mes)])
}

evaluar_causal(21L, "Q4-2025 (21m train -> Oct-Dic 2025)")
evaluar_causal(18L, "S2-2025 (18m train -> Jul-Dic 2025)")
