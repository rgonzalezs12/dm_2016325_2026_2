# =============================================================================
# helpers_t3.R · Funciones propias del Taller 3 (sobre helpers.R copiado del Taller 1)
# =============================================================================
if (!exists("tabla_interactiva")) source("helpers.R", encoding = "UTF-8")

# Error porcentual ponderado (WAPE, %)
wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
# Métricas estándar en una fila
metricas <- function(y, yhat, nombre = "modelo")
  data.frame(modelo = nombre, WAPE = wape(y, yhat), MAE = mean(abs(y - yhat)),
             RMSE = sqrt(mean((y - yhat)^2)), R2 = 1 - sum((y - yhat)^2) / sum((y - mean(y))^2))
fmt_brl <- function(x) paste0("R$ ", formatC(x, format = "f", digits = 0, big.mark = ".", decimal.mark = ","))
# Partición reproducible por HOSPITAL (evita fuga entre entrenamiento y prueba): grupos = CNES
particion_por_grupo <- function(d, grupo = "CNES", prop_prueba = 0.2, semilla = 2026) {
  set.seed(semilla); g <- unique(d[[grupo]]); test <- sample(g, ceiling(prop_prueba * length(g)))
  list(train = d[!d[[grupo]] %in% test, ], test = d[d[[grupo]] %in% test, ])
}
