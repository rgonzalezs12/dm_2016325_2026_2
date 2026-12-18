# =============================================================================
# 05_modelos.R — Entrenamiento, evaluación y comparación de modelos
# -----------------------------------------------------------------------------
# Modelos (objetivo: VAL_TOT; se modela log(VAL_TOT) salvo donde se indica):
#   1. Mediana por procedimiento solicitado (referencia ingenua)
#   2. Regresión lineal sobre log(VAL_TOT)
#   3. Random Forest (ranger) sobre log(VAL_TOT)
#   4. XGBoost sobre log(VAL_TOT)
#   5. XGBoost con pérdida absoluta sobre VAL_TOT (optimiza directamente el
#      numerador del WAPE)
# Selección del modelo con un conjunto de VALIDACIÓN (10 % de entrenamiento);
# el conjunto de PRUEBA (20 %) solo se usa una vez, al final.
# Robustez: validación temporal (entrena 2024 -> prueba 2025) e intervalo
# bootstrap del WAPE de prueba.
# =============================================================================

source("R/00_utils.R")
suppressPackageStartupMessages({ library(xgboost); library(ranger) })
set.seed(2026)
tab <- function(x, nombre) fwrite(x, file.path("output/tablas", paste0(nombre, ".csv")))
dir.create("output/modelos", recursive = TRUE, showWarnings = FALSE)

d <- readRDS("data/dengue_modelo.rds")
VARS <- readRDS("output/tablas/variables_base.rds")      # sin proxies (ver 04_)

tr_all <- d[particion == "train"]
ts     <- d[particion == "test"]
tr_all[, valid := runif(.N) < 0.1]
tr <- tr_all[valid == FALSE]; va <- tr_all[valid == TRUE]

cod  <- ajustar_codif(tr, VARS)
Xtr  <- aplicar_codif(tr, VARS, cod)
Xva  <- aplicar_codif(va, VARS, cod)
Xts  <- aplicar_codif(ts, VARS, cod)
res  <- list()
pred_test <- data.table(N_AIH = ts$N_AIH, y = ts$VAL_TOT)

# --- 1. Referencia: mediana por procedimiento solicitado ----------------------
ref <- tr[, .(p = median(VAL_TOT)), by = proc_solic]
f_ref <- function(x) { r <- ref[x, on = "proc_solic"]$p; r[is.na(r)] <- median(tr$VAL_TOT); r }
res$referencia <- c(valid = wape(va$VAL_TOT, f_ref(va)), test = wape(ts$VAL_TOT, f_ref(ts)))
pred_test[, referencia := f_ref(ts)]

# --- 2. Regresión lineal (log) -------------------------------------------------
prep_lm <- function(x) {
  df <- aplicar_codif_df(x, VARS, cod)
  for (v in c("camas_total","camas_uci","pob_mun_res","pob_mun_hosp","vol_hosp","vol_hosp_mes"))
    if (v %in% names(df)) df[[v]] <- log1p(ifelse(is.na(df[[v]]), 0, df[[v]]))
  for (v in names(df)) if (is.numeric(df[[v]])) df[[v]][is.na(df[[v]])] <- median(df[[v]], na.rm = TRUE)
  df$dias_perm2 <- pmin(df$dias_perm, 60)^2
  df
}
df_tr <- prep_lm(tr); df_tr$y <- log(tr$VAL_TOT)
m_lm <- lm(y ~ ., data = df_tr)
p_lm <- function(x) exp(predict(m_lm, prep_lm(x)))
res$lineal <- c(valid = wape(va$VAL_TOT, p_lm(va)), test = wape(ts$VAL_TOT, p_lm(ts)))
pred_test[, lineal := p_lm(ts)]
rm(df_tr); invisible(gc())

# --- 3. Random Forest (log) ----------------------------------------------------
n_rf <- min(nrow(tr), 60000)             # submuestra por memoria (3,7 GB RAM)
i_rf <- sample(nrow(tr), n_rf)
Xrf <- Xtr[i_rf, ]; Xrf[is.na(Xrf)] <- -1
m_rf <- ranger(x = Xrf, y = log(tr$VAL_TOT[i_rf]), num.trees = 200, max.depth = 20,
               min.node.size = 20, mtry = floor(sqrt(ncol(Xrf))) * 2,
               num.threads = 2, seed = 2026, write.forest = TRUE, verbose = FALSE)
p_rf <- function(X) { X[is.na(X)] <- -1; exp(predict(m_rf, X, num.threads = 2)$predictions) }
res$random_forest <- c(valid = wape(va$VAL_TOT, p_rf(Xva)), test = wape(ts$VAL_TOT, p_rf(Xts)))
pred_test[, random_forest := p_rf(Xts)]
rm(Xrf, m_rf); invisible(gc())

# --- 4. XGBoost (log) ----------------------------------------------------------
params_log <- list(objective = "reg:squarederror", eta = 0.05, max_depth = 8,
                   min_child_weight = 5, subsample = 0.8, colsample_bytree = 0.8,
                   lambda = 1, nthread = 2)
dtr <- xgb.DMatrix(Xtr, label = log(tr$VAL_TOT))
dva <- xgb.DMatrix(Xva, label = log(va$VAL_TOT))
m_xgb <- xgb.train(params_log, dtr, nrounds = 3000, evals = list(valid = dva),
                   early_stopping_rounds = 100, verbose = 0)
p_xgb <- function(X) exp(predict(m_xgb, X))
res$xgboost_log <- c(valid = wape(va$VAL_TOT, p_xgb(Xva)), test = wape(ts$VAL_TOT, p_xgb(Xts)))
pred_test[, xgboost_log := p_xgb(Xts)]

# --- 5. XGBoost pérdida absoluta (escala original) ----------------------------
params_abs <- modifyList(params_log, list(objective = "reg:absoluteerror"))
dtr_a <- xgb.DMatrix(Xtr, label = tr$VAL_TOT)
dva_a <- xgb.DMatrix(Xva, label = va$VAL_TOT)
m_abs <- xgb.train(params_abs, dtr_a, nrounds = 3000, evals = list(valid = dva_a),
                   early_stopping_rounds = 100, verbose = 0)
p_abs <- function(X) pmax(predict(m_abs, X), 0)
res$xgboost_abs <- c(valid = wape(va$VAL_TOT, p_abs(Xva)), test = wape(ts$VAL_TOT, p_abs(Xts)))
pred_test[, xgboost_abs := p_abs(Xts)]

# --- Comparación ---------------------------------------------------------------
otras <- function(y, p) c(MAE = mean(abs(y - p)), RMSE = sqrt(mean((y - p)^2)),
                          R2 = 1 - sum((y - p)^2) / sum((y - mean(y))^2),
                          MdAPE = 100 * median(abs(y - p) / y))
comp <- rbindlist(lapply(names(res), function(n) {
  m <- otras(ts$VAL_TOT, pred_test[[n]])
  data.table(modelo = n, wape_valid = res[[n]]["valid"], wape_test = res[[n]]["test"],
             MAE = m["MAE"], RMSE = m["RMSE"], R2 = m["R2"], MdAPE = m["MdAPE"])
}))
comp[, modelo := c(referencia = "Mediana por procedimiento", lineal = "Regresión lineal (log)",
                   random_forest = "Random Forest (log)", xgboost_log = "XGBoost (log)",
                   xgboost_abs = "XGBoost (pérdida absoluta)")[modelo]]
tab(comp, "comparacion_modelos")
print(comp)

# Modelo final: el de menor WAPE en VALIDACIÓN entre los XGBoost (SHAP exacto)
final <- if (res$xgboost_abs["valid"] < res$xgboost_log["valid"]) "xgboost_abs" else "xgboost_log"
m_final <- if (final == "xgboost_abs") m_abs else m_xgb
cat("Modelo final:", final, "\n")

# --- Bootstrap del WAPE de prueba ---------------------------------------------
pf <- pred_test[[final]]
boot <- replicate(500, { i <- sample(length(pf), replace = TRUE); wape(ts$VAL_TOT[i], pf[i]) })
ic <- quantile(boot, c(.025, .975))

# --- Error por segmentos ---------------------------------------------------------
pred_test[, `:=`(pred_final = pf, region = ts$region_hosp, uci = ts$uso_uci,
                 cid3 = ts$cid3, anio = ts$anio_cmpt,
                 tramo_costo = cut(ts$VAL_TOT, quantile(ts$VAL_TOT, c(0, .5, .9, .99, 1)),
                                   include.lowest = TRUE,
                                   labels = c("<= p50", "p50-p90", "p90-p99", "> p99")))]
seg <- rbindlist(lapply(c("region", "uci", "cid3", "anio", "tramo_costo"), function(v)
  pred_test[, .(N = .N, wape = wape(y, pred_final), costo_real = sum(y),
                costo_predicho = sum(pred_final)), by = c(v)][, segmento := v]
  [, setnames(.SD, v, "nivel")][, nivel := as.character(nivel)]))
tab(seg, "error_por_segmento")

# --- Validación temporal: entrena con 2024, prueba con 2025 --------------------
tr24 <- d[anio_cmpt == 2024]; ts25 <- d[anio_cmpt == 2025]
wape_temporal <- NA_real_
if (nrow(ts25) > 0 && nrow(tr24) > 0) {
vars_t <- setdiff(VARS, c("te_hosp", "anio_cmpt"))
cod_t <- ajustar_codif(tr24, vars_t)
m_t <- xgb.train(modifyList(if (final == "xgboost_abs") params_abs else params_log, list()),
                 xgb.DMatrix(aplicar_codif(tr24, vars_t, cod_t),
                             label = if (final == "xgboost_abs") tr24$VAL_TOT else log(tr24$VAL_TOT)),
                 nrounds = xgb.attr(m_final, "best_iteration") %||% 500, verbose = 0)
p_t <- predict(m_t, aplicar_codif(ts25, vars_t, cod_t))
if (final == "xgboost_log") p_t <- exp(p_t)
wape_temporal <- wape(ts25$VAL_TOT, p_t)
}

resumen <- list(final = final, comparacion = comp, wape_test = res[[final]]["test"],
                ic95 = ic, wape_temporal = wape_temporal, n_train = nrow(tr),
                n_valid = nrow(va), n_test = nrow(ts), n_rf = n_rf,
                n_2024 = nrow(tr24), n_2025 = nrow(ts25),
                best_iter = xgb.attr(m_final, "best_iteration"))
saveRDS(resumen, "output/modelos/resumen_modelos.rds")
saveRDS(pred_test, "output/modelos/predicciones_test.rds")
xgb.save(m_final, "output/modelos/modelo_final.ubj")
saveRDS(list(vars = VARS, codif = cod, tipo = final), "output/modelos/modelo_final_meta.rds")
cat(sprintf("WAPE prueba = %.2f %% (IC95 %.2f-%.2f); temporal 2024->2025 = %.2f %%\n",
            res[[final]]["test"], ic[1], ic[2], wape_temporal))
