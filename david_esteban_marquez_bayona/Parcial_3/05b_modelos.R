# =============================================================================
# 05b_modelos.R — Random Forest cuantílico como modelo final
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
#
# Reconstruye EXACTAMENTE la misma partición, variables y codificación del
# hospital de 05_modelos.R (misma semilla y mismo orden de operaciones), reentrena
# solo el Random Forest y lo compara con el XGBoost ya guardado. No reentrena
# XGBoost ni LightGBM (sus resultados están en resultados/modelos_comparacion.csv).
#
# Entrada : data_limpia/k80_variables.parquet, data_limpia/modelo_final.rds (XGBoost)
# Salida  : resultados/rf_vs_xgb_diagnostico.csv, resultados/bootstrap_wape.csv,
#           resultados/wape_subgrupos_rf.csv, resultados/wape_temporal_rf.csv,
#           data_limpia/rf_final.rds (modelo + datos para 06b_shap.R)
# Tiempo  : ~10 minutos
# =============================================================================

library(arrow)
library(dplyr)
library(ranger)

set.seed(2026)
dir.create("resultados", showWarnings = FALSE)
t0 <- Sys.time()

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

# -----------------------------------------------------------------------------
# 1. Mismos datos, partición y variables que 05_modelos.R
#    (el orden de las llamadas aleatorias es idéntico: runif → sample(fold))
# -----------------------------------------------------------------------------
v <- read_parquet("data_limpia/k80_variables.parquet")

predictores <- c(
  "edad_anios", "sexo", "raza_color",
  "region", "uf_hosp", "fuera_municipio", "fuera_uf",
  "vol_hosp_k80", "NAT_JUR", "GESTAO", "REGCT",
  "anio_inter", "mes_inter", "dia_semana",
  "ESPEC", "caracter", "DIAS_PERM", "uso_uci", "UTI_MES_TO", "MARCA_UTI",
  "UTI_INT_TO", "muerte", "COBRANCA",
  "PROC_SOLIC", "PROC_REA", "proc_cambio", "COMPLEX",
  "diag_sub", "n_diag_sec", "cap_diag_sec1"
)

v <- v |> mutate(conjunto = if_else(runif(n()) < 0.8, "train", "test"))

agrupar_raras <- function(x, conjunto, min_n = 30) {
  frec <- table(x[conjunto == "train"])
  comunes <- names(frec)[frec >= min_n]
  if_else(x %in% comunes, x, "OTRO")
}
v <- v |>
  mutate(across(c(PROC_REA, PROC_SOLIC, COBRANCA, ESPEC, NAT_JUR, MARCA_UTI,
                  FINANC, FAEC_TP, REGCT, diag_sub, cap_diag_sec1),
                ~ agrupar_raras(coalesce(as.character(.x), "NA"), conjunto)))

k_suav <- 20
media_global <- mean(v$VAL_TOT[v$conjunto == "train"])
codif <- function(cnes_fit, y_fit, cnes_apl) {
  tab <- tibble(CNES = cnes_fit, y = y_fit) |>
    group_by(CNES) |>
    summarise(n = n(), m = mean(y), .groups = "drop") |>
    mutate(te = (n * m + k_suav * media_global) / (n + k_suav))
  coalesce(tab$te[match(cnes_apl, tab$CNES)], media_global)
}

tr <- which(v$conjunto == "train")
te <- which(v$conjunto == "test")
fold <- sample(rep(1:5, length.out = length(tr)))

v$cnes_te <- NA_real_
for (f in 1:5) {
  dentro <- tr[fold != f]; fuera <- tr[fold == f]
  v$cnes_te[fuera] <- codif(v$CNES[dentro], v$VAL_TOT[dentro], v$CNES[fuera])
}
v$cnes_te[te] <- codif(v$CNES[tr], v$VAL_TOT[tr], v$CNES[te])
predictores <- c(predictores, "cnes_te")

df <- v |>
  select(all_of(predictores)) |>
  mutate(across(where(is.character), factor),
         across(where(is.logical), as.numeric))
y <- v$VAL_TOT

# Comprobación: el conjunto de prueba es el mismo que el del XGBoost guardado
xgb <- readRDS("data_limpia/modelo_final.rds")
stopifnot(identical(xgb$datos_test$N_AIH, v$N_AIH[te]))
pred_xgb <- xgb$pred_test
rm(xgb); gc()

# -----------------------------------------------------------------------------
# 2. Random Forest cuantílico (mismo código y semilla que en 05_modelos.R)
# -----------------------------------------------------------------------------
n_hilos <- max(1, parallel::detectCores() - 1)

set.seed(2026)
tr_rf <- sample(tr, min(150000, length(tr)))
fit_rf <- ranger(VAL_TOT ~ ., data = cbind(VAL_TOT = y[tr_rf], df[tr_rf, ]),
                 num.trees = 300, mtry = floor(sqrt(ncol(df))) * 2,
                 min.node.size = 10, quantreg = TRUE,
                 respect.unordered.factors = "order",
                 num.threads = n_hilos, seed = 2026)
pred_rf <- predict(fit_rf, data = df[te, ], type = "quantiles", quantiles = 0.5,
                   num.threads = n_hilos)$predictions[, 1]
wape(y[te], pred_rf)          # debe coincidir con modelos_comparacion.csv (8,88 %)

# -----------------------------------------------------------------------------
# 3. Diagnóstico: ¿por qué gana el Random Forest?
# -----------------------------------------------------------------------------
yt   <- y[te]
caro <- yt > quantile(yt, 0.95)
diag_modelo <- function(p, nombre) tibble(
  modelo                    = nombre,
  WAPE                      = wape(yt, p),
  pct_casi_exacto_5         = 100 * mean(abs(p - yt) <= 5),
  mediana_error_abs         = median(abs(p - yt)),
  WAPE_5pct_mas_caros       = wape(yt[caro], p[caro]),
  total_predicho_sobre_real = sum(p) / sum(yt)
)
diagnostico <- bind_rows(diag_modelo(pred_rf, "Random Forest (mediana)"),
                         diag_modelo(pred_xgb, "XGBoost (MAE)")) |>
  mutate(across(where(is.numeric), ~ round(.x, 3)))
diagnostico
write.csv(diagnostico, "resultados/rf_vs_xgb_diagnostico.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 4. Bootstrap del conjunto de prueba: IC 95 % del WAPE y de la diferencia
# -----------------------------------------------------------------------------
B <- 1000
set.seed(2026)
err_rf  <- abs(pred_rf - yt)
err_xgb <- abs(pred_xgb - yt)
boot <- t(replicate(B, {
  i <- sample.int(length(yt), replace = TRUE)
  s <- sum(yt[i])
  c(rf = 100 * sum(err_rf[i]) / s, xgb = 100 * sum(err_xgb[i]) / s)
}))
boot <- cbind(boot, dif = boot[, "xgb"] - boot[, "rf"])
ic <- tibble(
  medida   = c("WAPE Random Forest", "WAPE XGBoost", "Diferencia (XGBoost − RF)"),
  estimado = c(wape(yt, pred_rf), wape(yt, pred_xgb), wape(yt, pred_xgb) - wape(yt, pred_rf)),
  ic_inf   = apply(boot, 2, quantile, 0.025),
  ic_sup   = apply(boot, 2, quantile, 0.975)
) |> mutate(across(where(is.numeric), ~ round(.x, 2)))
ic
write.csv(ic, "resultados/bootstrap_wape.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 5. WAPE del Random Forest por subgrupo
# -----------------------------------------------------------------------------
wape_sub_rf <- v[te, ] |>
  mutate(pred = pred_rf) |>
  group_by(caracter, uso_uci) |>
  summarise(n = n(), WAPE = round(wape(VAL_TOT, pred), 2), .groups = "drop")
wape_sub_rf
write.csv(wape_sub_rf, "resultados/wape_subgrupos_rf.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 6. Robustez temporal: entrenar hasta jun-2025 y probar en jul–dic 2025
# -----------------------------------------------------------------------------
t_tr <- which(v$DT_INTER <  as.Date("2025-07-01"))
t_te <- which(v$DT_INTER >= as.Date("2025-07-01"))
set.seed(2026)
t_tr_m <- sample(t_tr, min(150000, length(t_tr)))
fit_t <- ranger(VAL_TOT ~ ., data = cbind(VAL_TOT = y[t_tr_m], df[t_tr_m, ]),
                num.trees = 300, mtry = floor(sqrt(ncol(df))) * 2,
                min.node.size = 10, quantreg = TRUE,
                respect.unordered.factors = "order",
                num.threads = n_hilos, seed = 2026)
pred_t <- predict(fit_t, data = df[t_te, ], type = "quantiles", quantiles = 0.5,
                  num.threads = n_hilos)$predictions[, 1]
wape_temporal_rf <- wape(y[t_te], pred_t)
round(wape_temporal_rf, 2)
write.csv(data.frame(entrenamiento = "DT_INTER < 2025-07-01",
                     prueba = "DT_INTER >= 2025-07-01",
                     WAPE = round(wape_temporal_rf, 2)),
          "resultados/wape_temporal_rf.csv", row.names = FALSE)
rm(fit_t); gc()

# -----------------------------------------------------------------------------
# 7. Guardar para SHAP (fuera del repo: data_limpia/ está en .gitignore)
# -----------------------------------------------------------------------------
set.seed(2026)
fondo <- sample(tr_rf, 1000)           # muestra de entrenamiento para el fondo de SHAP
saveRDS(list(modelo = fit_rf, df_test = df[te, ], datos_test = v[te, ],
             pred_test = pred_rf, df_fondo = df[fondo, ], predictores = predictores),
        "data_limpia/rf_final.rds")

Sys.time() - t0