# =============================================================================
# 04_proxies.R
# Taller 3 - Minería de Datos (2016325)
#
# Evidencia para identificar variables proxy del costo (sección 4.3):
#   1. Relaciones exactas: ¿VAL_TOT se reconstruye sumando componentes?
#      ¿US_TOT es VAL_TOT en dólares?
#   2. Correlación de cada variable de valor con VAL_TOT.
#   3. Poder predictivo de cada variable candidata por sí sola: se predice
#      VAL_TOT con la mediana por grupo (calculada en entrenamiento) y se mide
#      el WAPE en prueba. Una variable que sola logra un WAPE muy bajo
#      "contiene" el costo.
# También fija la partición entrenamiento/prueba que usarán los modelos
# (data/particion.rds), para que todas las comparaciones sean sobre el mismo
# conjunto de prueba.
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/04_proxies.R")
# =============================================================================

library(dplyr)

acv <- readRDS(file.path("data", "acv_limpio.rds"))
acv <- acv |> filter(!is.na(edad))          # decisión 5.2: 37 edades inválidas
y   <- acv$VAL_TOT

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
dir.create("tablas", showWarnings = FALSE)

# --- Partición fija (80/20) ---------------------------------------------------
set.seed(2026)
en_train <- seq_len(nrow(acv)) %in% sample(nrow(acv), round(0.8 * nrow(acv)))
saveRDS(data.frame(N_AIH = acv$N_AIH, train = en_train),
        file.path("data", "particion.rds"))
train <- acv[en_train, ]
test  <- acv[!en_train, ]
cat("Entrenamiento:", nrow(train), "| prueba:", nrow(test), "\n")

# =============================================================================
# 1. Relaciones exactas
# =============================================================================
vals <- intersect(c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED",
                    "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "US_TOT"),
                  names(acv))
cat("\n== Variables de valor presentes ==\n"); print(vals)

cat("\n== ¿VAL_TOT = suma de componentes? (% de registros con diferencia < R$ 0,01) ==\n")
z <- function(v) if (v %in% names(acv)) acv[[v]] else 0
combinaciones <- list(
  "VAL_SH + VAL_SP"                      = z("VAL_SH") + z("VAL_SP"),
  "VAL_SH + VAL_SP + VAL_UTI"            = z("VAL_SH") + z("VAL_SP") + z("VAL_UTI"),
  "VAL_SH + VAL_SP + complementos"       = z("VAL_SH") + z("VAL_SP") +
                                           z("VAL_SH_FED") + z("VAL_SP_FED") +
                                           z("VAL_SH_GES") + z("VAL_SP_GES"),
  "VAL_SH + VAL_SP + UTI + complementos" = z("VAL_SH") + z("VAL_SP") + z("VAL_UTI") +
                                           z("VAL_SH_FED") + z("VAL_SP_FED") +
                                           z("VAL_SH_GES") + z("VAL_SP_GES")
)
identidades <- sapply(combinaciones, function(s) round(100 * mean(abs(y - s) < 0.01), 2))
print(identidades)
write.csv(data.frame(combinacion = names(identidades), pct_exacto = identidades),
          file.path("tablas", "proxy_identidades.csv"), row.names = FALSE)

if ("US_TOT" %in% names(acv)) {
  cat("\n== US_TOT / VAL_TOT (tasa de cambio implícita) ==\n")
  r <- acv$US_TOT / y
  print(summary(r))
  cat("Variación de la tasa dentro de cada competencia (desv. estándar media):",
      round(mean(tapply(r, acv$anio_cmpt * 100 + acv$mes_cmpt, sd), na.rm = TRUE), 5), "\n")
}

# =============================================================================
# 2. Correlaciones con VAL_TOT
# =============================================================================
cand_num <- intersect(c(vals, "DIAS_PERM", "QT_DIARIAS", "UTI_MES_TO",
                        "UTI_INT_TO", "DIAR_ACOM", "edad", "n_diag_sec"),
                      names(acv))
cat("\n== Correlación con VAL_TOT ==\n")
cors <- data.frame(
  variable = cand_num,
  pct_no_cero = sapply(cand_num, function(v) round(100 * mean(acv[[v]] != 0, na.rm = TRUE), 1)),
  pearson  = sapply(cand_num, function(v) round(suppressWarnings(
    cor(acv[[v]], y, use = "complete.obs")), 3)),
  spearman = sapply(cand_num, function(v) round(suppressWarnings(
    cor(acv[[v]], y, use = "complete.obs", method = "spearman")), 3)),
  row.names = NULL
)
cors <- cors[order(-abs(cors$pearson)), ]
print(cors, row.names = FALSE)
write.csv(cors, file.path("tablas", "proxy_correlaciones.csv"), row.names = FALSE)

# =============================================================================
# 3. WAPE de cada variable por sí sola (mediana por grupo)
# =============================================================================
pred_grupo <- function(vars) {
  g <- train |>
    group_by(across(all_of(vars))) |>
    summarise(p = median(VAL_TOT), .groups = "drop")
  p <- test |> select(all_of(vars)) |> left_join(g, by = vars) |> pull(p)
  cobertura <- mean(!is.na(p))
  p[is.na(p)] <- median(train$VAL_TOT)
  c(wape = round(wape(test$VAL_TOT, p), 2),
    grupos = nrow(g),
    pct_prueba_con_grupo = round(100 * cobertura, 1))
}

candidatas <- list(
  "Línea base: mediana global" = NULL,
  # Candidatas a proxy
  "PROC_REA"                     = "PROC_REA",
  "PROC_SOLIC"                   = "PROC_SOLIC",
  "DIAS_PERM"                    = "DIAS_PERM",
  "QT_DIARIAS"                   = "QT_DIARIAS",
  "UTI_MES_TO"                   = "UTI_MES_TO",
  "COMPLEX"                      = "COMPLEX",
  "FINANC"                       = "FINANC",
  "PROC_REA + DIAS_PERM"         = c("PROC_REA", "DIAS_PERM"),
  "PROC_REA + UTI_MES_TO"        = c("PROC_REA", "UTI_MES_TO"),
  "PROC_REA + DIAS_PERM + UTI"   = c("PROC_REA", "DIAS_PERM", "UTI_MES_TO"),
  "DIAS_PERM + UTI_MES_TO"       = c("DIAS_PERM", "UTI_MES_TO"),
  # Variables que no son proxy (referencia)
  "diag3"                        = "diag3",
  "uci"                          = "uci",
  "desenlace"                    = "desenlace",
  "uf_hosp"                      = "uf_hosp",
  "grupo_edad"                   = "grupo_edad",
  "especialidad"                 = "especialidad"
)
candidatas <- candidatas[sapply(candidatas, function(v) is.null(v) || all(v %in% names(acv)))]

res <- t(sapply(names(candidatas), function(nm) {
  v <- candidatas[[nm]]
  if (is.null(v)) {
    c(wape = round(wape(test$VAL_TOT, rep(median(train$VAL_TOT), nrow(test))), 2),
      grupos = 1, pct_prueba_con_grupo = 100)
  } else pred_grupo(v)
}))
cat("\n== WAPE en prueba prediciendo con la mediana por grupo ==\n")
print(as.data.frame(res))
write.csv(data.frame(variables = rownames(res), res, row.names = NULL),
          file.path("tablas", "proxy_wape_grupos.csv"), row.names = FALSE)

# =============================================================================
# 4. PROC_REA: qué tan concentrado está y cuánto varía el costo dentro
# =============================================================================
if ("PROC_REA" %in% names(acv)) {
  cat("\n== PROC_REA: 15 procedimientos más frecuentes ==\n")
  top_proc <- acv |>
          group_by(PROC_REA) |>
          summarise(n = n(),
                    pct = round(100 * n() / nrow(acv), 2),
                    mediana = round(median(VAL_TOT)),
                    p10 = round(quantile(VAL_TOT, 0.1)),
                    p90 = round(quantile(VAL_TOT, 0.9)),
                    pct_uci = round(100 * mean(uci), 1),
                    .groups = "drop") |>
          arrange(desc(n)) |>
          head(15)
  print(top_proc, n = 15)
  write.csv(top_proc, file.path("tablas", "proxy_procedimientos.csv"), row.names = FALSE)
  cat("PROC_REA distintos:", n_distinct(acv$PROC_REA), "\n")
  cat("PROC_REA == PROC_SOLIC:", round(100 * mean(acv$PROC_REA == acv$PROC_SOLIC), 2), "%\n")
}

# =============================================================================
# 5. Tarifa diaria de UCI: VAL_UTI / días de UCI según tipo de UCI
#    Si es casi constante dentro de cada tipo, días x tipo de UCI
#    reconstruyen el componente de UCI del costo.
# =============================================================================
if (all(c("VAL_UTI", "UTI_MES_TO", "MARCA_UTI") %in% names(acv))) {
  tarifa <- acv |>
    filter(UTI_MES_TO > 0) |>
    mutate(tarifa = VAL_UTI / UTI_MES_TO) |>
    group_by(MARCA_UTI) |>
    summarise(n = n(),
              mediana = round(median(tarifa), 2),
              p10 = round(quantile(tarifa, 0.1), 2),
              p90 = round(quantile(tarifa, 0.9), 2),
              pct_igual_mediana = round(100 * mean(abs(tarifa - median(tarifa)) < 1), 1),
              .groups = "drop") |>
    arrange(desc(n))
  cat("\n== Tarifa diaria de UCI (VAL_UTI / UTI_MES_TO) por tipo de UCI ==\n")
  print(tarifa, n = 20)
  write.csv(tarifa, file.path("tablas", "proxy_tarifa_uci.csv"), row.names = FALSE)

  # ¿Qué parte del costo total es UCI?
  cat("Participación de VAL_UTI en el gasto total:",
      round(100 * sum(acv$VAL_UTI) / sum(acv$VAL_TOT), 1), "%\n")
}
