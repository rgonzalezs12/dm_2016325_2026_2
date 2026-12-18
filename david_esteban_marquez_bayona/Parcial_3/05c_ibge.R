# =============================================================================
# 05c_ibge.R — Sensibilidad: ¿mejoran el modelo final las variables del IBGE?
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
#
# Reconstruye EXACTAMENTE la partición, las variables y la codificación del
# hospital de 05_modelos.R / 05b_modelos.R (misma semilla, mismo orden de
# llamadas aleatorias) y reentrena el Random Forest cuantílico agregando las
# variables del municipio (03b_ibge.R). Compara con el modelo final guardado.
# El modelo final NO cambia: este script solo mide el aporte de la fuente.
#
# Entrada : data_limpia/k80_variables.parquet, data_limpia/k80_ibge.parquet,
#           data_limpia/rf_final.rds (predicciones del modelo final, 05b)
# Salida  : resultados/ibge_sensibilidad.csv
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
# 1. Mismos datos, partición y variables que 05b_modelos.R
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
y  <- v$VAL_TOT
yt <- y[te]

# mtry del modelo final; se fija para que la única diferencia sean las variables
MTRY <- floor(sqrt(ncol(df))) * 2
stopifnot(MTRY == 10)

# Predicciones del modelo final (sin IBGE) sobre el mismo conjunto de prueba
rf <- readRDS("data_limpia/rf_final.rds")
stopifnot(identical(rf$datos_test$N_AIH, v$N_AIH[te]))
pred_sin <- rf$pred_test
rm(rf); gc()

# -----------------------------------------------------------------------------
# 2. Variables del IBGE
#    Población en log10 (muy asimétrica). Los pocos municipios sin cruce se
#    imputan con la mediana de entrenamiento.
# -----------------------------------------------------------------------------
ib <- read_parquet("data_limpia/k80_ibge.parquet")
ib <- ib[match(v$N_AIH, ib$N_AIH), ]
stopifnot(identical(ib$N_AIH, v$N_AIH))

imputar <- function(x) { m <- median(x[tr], na.rm = TRUE); if_else(is.na(x), m, x) }
vars_ibge <- c("log_pob_res", "log_pob_hosp", "log_pib_pc_res", "capital_hosp")

df_ibge <- df |>
  mutate(log_pob_res    = imputar(log10(ib$pob_res)),
         log_pob_hosp   = imputar(log10(ib$pob_hosp)),
         log_pib_pc_res = imputar(log10(ib$pib_pc_res)),
         capital_hosp   = as.numeric(coalesce(ib$capital_hosp, FALSE)))

# -----------------------------------------------------------------------------
# 3. Random Forest cuantílico con IBGE (mismas filas, semilla e hiperparámetros)
# -----------------------------------------------------------------------------
n_hilos <- max(1, parallel::detectCores() - 1)

set.seed(2026)
tr_rf <- sample(tr, min(150000, length(tr)))
fit_ibge <- ranger(VAL_TOT ~ ., data = cbind(VAL_TOT = y[tr_rf], df_ibge[tr_rf, ]),
                   num.trees = 300, mtry = MTRY,
                   min.node.size = 10, quantreg = TRUE,
                   respect.unordered.factors = "order",
                   num.threads = n_hilos, seed = 2026)
pred_med <- function(X) predict(fit_ibge, data = X, type = "quantiles", quantiles = 0.5,
                                num.threads = n_hilos)$predictions[, 1]
pred_con <- pred_med(df_ibge[te, ])

# Permutación conjunta de las variables IBGE en prueba: cuánto empeora el modelo
# con IBGE si esas variables dejan de tener información
set.seed(2026)
X_perm <- df_ibge[te, ]
X_perm[vars_ibge] <- X_perm[sample(nrow(X_perm)), vars_ibge]
pred_perm <- pred_med(X_perm)
rm(fit_ibge, X_perm); gc()

# -----------------------------------------------------------------------------
# 4. Comparación con IC bootstrap pareado de la diferencia
# -----------------------------------------------------------------------------
B <- 1000
set.seed(2026)
e_sin <- abs(pred_sin - yt); e_con <- abs(pred_con - yt)
dif_boot <- replicate(B, {
  i <- sample.int(length(yt), replace = TRUE)
  100 * (sum(e_con[i]) - sum(e_sin[i])) / sum(yt[i])
})

sens <- tibble(
  modelo   = c("RF final (sin IBGE)", "RF + IBGE",
               "Diferencia (con IBGE − sin IBGE)",
               "RF + IBGE con variables IBGE permutadas"),
  WAPE     = c(wape(yt, pred_sin), wape(yt, pred_con),
               wape(yt, pred_con) - wape(yt, pred_sin), wape(yt, pred_perm)),
  ic_inf   = c(NA, NA, quantile(dif_boot, 0.025), NA),
  ic_sup   = c(NA, NA, quantile(dif_boot, 0.975), NA)
) |> mutate(across(where(is.numeric), ~ round(.x, 2)))
sens
write.csv(sens, "resultados/ibge_sensibilidad.csv", row.names = FALSE)

Sys.time() - t0
