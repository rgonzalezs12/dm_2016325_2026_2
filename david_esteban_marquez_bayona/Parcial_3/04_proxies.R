# =============================================================================
# 04_proxies.R — Identificación de variables proxy del costo (sección 4.3)
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data_limpia/k80_variables.parquet (generado por 03_variables.R)
# Salida  : resultados/proxies_relacion.csv, resultados/proxies_modelos.csv
# =============================================================================

library(arrow)
library(dplyr)
library(xgboost)
library(Matrix)

dir.create("resultados", showWarnings = FALSE)
set.seed(2026)

v <- read_parquet("data_limpia/k80_variables.parquet")

proxies <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
             "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES")
v <- v |> mutate(across(all_of(proxies), ~ coalesce(as.numeric(.x), 0)))

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

# -----------------------------------------------------------------------------
# 1. Evidencia 1: relaciones exactas (¿la variable reconstruye VAL_TOT?)
# -----------------------------------------------------------------------------
pct_exacto <- function(x) round(100 * mean(abs(v$VAL_TOT - x) < 0.01), 2)

relacion <- tibble::tribble(
  ~combinacion,                                   ~pct_igual_a_VAL_TOT,
  "VAL_SH + VAL_SP",                              pct_exacto(v$VAL_SH + v$VAL_SP),
  "VAL_SH + VAL_SP + VAL_UTI",                    pct_exacto(v$VAL_SH + v$VAL_SP + v$VAL_UTI),
  "VAL_SH + VAL_SP + complementos FED y GES",     pct_exacto(v$VAL_SH + v$VAL_SP + v$VAL_SH_FED +
                                                               v$VAL_SP_FED + v$VAL_SH_GES + v$VAL_SP_GES),
  "VAL_SH + VAL_SP + VAL_UTI + complementos",     pct_exacto(v$VAL_SH + v$VAL_SP + v$VAL_UTI +
                                                               v$VAL_SH_FED + v$VAL_SP_FED +
                                                               v$VAL_SH_GES + v$VAL_SP_GES)
)
relacion

# US_TOT es VAL_TOT en dólares: la razón es una tasa de cambio casi constante
summary(v$VAL_TOT / v$US_TOT)

# Correlación (Spearman) de cada candidata con VAL_TOT
candidatas <- c(proxies, "QT_DIARIAS", "DIAR_ACOM", "DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO")
correl <- sapply(candidatas, function(x)
  cor(as.numeric(v[[x]]), v$VAL_TOT, method = "spearman", use = "complete.obs"))
round(sort(correl, decreasing = TRUE), 3)

write.csv(relacion, "resultados/proxies_relacion.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 2. Evidencia 2: modelo con y sin cada grupo de variables
#    XGBoost rápido sobre una muestra; mismo split y mismos hiperparámetros.
# -----------------------------------------------------------------------------
base <- c("edad_anios", "sexo", "raza_color", "region", "fuera_municipio",
          "vol_hosp_k80", "NAT_JUR", "GESTAO", "mes_inter", "dia_semana",
          "ESPEC", "caracter", "muerte", "diag_sub", "n_diag_sec", "cap_diag_sec1",
          "DIAS_PERM", "uso_uci", "UTI_MES_TO", "UTI_INT_TO", "COMPLEX", "FINANC")

escenarios <- list(
  "A. Con proxies monetarias"            = c(base, "PROC_REA", "QT_DIARIAS", proxies),
  "B. Sin proxies, con PROC_REA"         = c(base, "PROC_REA", "QT_DIARIAS"),
  "C. Sin proxies ni QT_DIARIAS"         = c(base, "PROC_REA"),
  "D. Sin proxies ni PROC_REA"           = base,
  "E. Sin proxies, PROC_REA ni UCI/días" = setdiff(base, c("DIAS_PERM", "uso_uci",
                                                           "UTI_MES_TO", "UTI_INT_TO"))
)

m <- v |> slice_sample(n = 150000)
idx_train <- sample(nrow(m), 0.8 * nrow(m))

ajustar <- function(vars) {
  df <- m |> select(all_of(vars)) |>
    mutate(across(where(is.character), ~ factor(coalesce(.x, "NA"))),
           across(where(is.logical), as.numeric))
  X <- sparse.model.matrix(~ . - 1, data = df)
  dtr <- xgb.DMatrix(X[idx_train, ], label = m$VAL_TOT[idx_train])
  fit <- xgb.train(params = list(objective = "reg:squarederror", eta = 0.1,
                                 max_depth = 6, subsample = 0.8),
                   data = dtr, nrounds = 300, verbose = 0)
  pred <- predict(fit, X[-idx_train, ])
  wape(m$VAL_TOT[-idx_train], pred)
}

modelos <- tibble(escenario = names(escenarios),
                  WAPE_test = sapply(escenarios, ajustar)) |>
  mutate(WAPE_test = round(WAPE_test, 2))
modelos

write.csv(modelos, "resultados/proxies_modelos.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 3. Decisión (completar con los resultados)
#   - VAL_SH, VAL_SP, VAL_UTI, VAL_UCI, complementos FED/GES: suman VAL_TOT → se eliminan.
#   - US_TOT: VAL_TOT en otra moneda → se elimina.
#   - QT_DIARIAS: diarias pagadas (unidad de pago) → decidir según su aporte.
#   - PROC_REA, DIAS_PERM, UTI_MES_TO: describen la internación, no el dinero →
#     se conservan y se discuten (precio SIGTAP asociado al procedimiento).
# -----------------------------------------------------------------------------

# -----------------------------------------------------------------------------
# 4. Elección de la pérdida para el XGBoost final (citado en la sección de
#    modelamiento): mismo split, pérdida absoluta en lugar de cuadrática y
#    variables adicionales que luego entran al modelo final.
# -----------------------------------------------------------------------------
ajustar_mae <- function(vars) {
  df <- m |> select(all_of(vars)) |>
    mutate(across(where(is.character), ~ factor(coalesce(.x, "NA"))),
           across(where(is.logical), as.numeric))
  X <- sparse.model.matrix(~ . - 1, data = df)
  dtr <- xgb.DMatrix(X[idx_train, ], label = m$VAL_TOT[idx_train])
  fit <- xgb.train(params = list(objective = "reg:absoluteerror", eta = 0.1,
                                 max_depth = 8, subsample = 0.8),
                   data = dtr, nrounds = 500, verbose = 0)
  wape(m$VAL_TOT[-idx_train], predict(fit, X[-idx_train, ]))
}
extra <- c("anio_inter", "uf_hosp", "COBRANCA", "PROC_SOLIC", "proc_cambio",
           "MARCA_UTI", "REGCT", "FAEC_TP")
perdida <- tibble(
  escenario = c("C. Sin proxies ni QT_DIARIAS — pérdida cuadrática",
                "C. Sin proxies ni QT_DIARIAS — pérdida absoluta",
                "C + variables adicionales — pérdida absoluta"),
  WAPE_test = round(c(modelos$WAPE_test[3],
                      ajustar_mae(c(base, "PROC_REA")),            # solo cambio de objetivo
                      ajustar_mae(c(base, "PROC_REA", extra))), 2)  # + variables nuevas
)
perdida
write.csv(perdida, "resultados/proxies_perdida.csv", row.names = FALSE)
