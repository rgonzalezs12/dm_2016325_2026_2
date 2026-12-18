# =============================================================================
# 02_limpieza_auditoria.R | Auditoría de calidad de datos y cribado de variables
#
# No modifica los datos: documenta cobertura, identificadores repetidos, faltantes,
# columnas constantes, coherencia de fechas y estancia, evidencia sobre componentes
# monetarios y clasifica las 115 columnas (excluir / revisar / candidata).
# Todas las salidas van a outputs/tables/.
# =============================================================================

source("scripts/00_config.R")
suppressPackageStartupMessages({
  library(tidyr)
  library(lubridate)
})

dat_raw <- readRDS(file.path(DIR_RAW, "J21_nacional_2024_2025.rds"))
cat("Base nacional:", nrow(dat_raw), "filas x", ncol(dat_raw), "columnas\n")

# -----------------------------------------------------------------------------
# 1. Cobertura: 27 UF y 24 meses
# -----------------------------------------------------------------------------
cob_uf  <- dat_raw |> count(UF_DESCARGA, name = "n") |> arrange(UF_DESCARGA)
cob_mes <- dat_raw |> count(ANO_CMPT, MES_CMPT, name = "n") |> arrange(ANO_CMPT, MES_CMPT)
guardar_tabla(cob_uf, "cobertura_uf")
guardar_tabla(cob_mes, "cobertura_mes")

stopifnot("No están las 27 UF" = n_distinct(dat_raw$UF_DESCARGA) == 27,
          "No están los 24 meses" = nrow(cob_mes) == 24)

uf_mes_vacias <- dat_raw |>
  mutate(periodo = paste0(ANO_CMPT, "-", MES_CMPT)) |>
  count(UF_DESCARGA, periodo) |>
  complete(UF_DESCARGA, periodo, fill = list(n = 0)) |>
  filter(n == 0)
guardar_tabla(uf_mes_vacias, "uf_mes_vacias")
cat("Celdas UF x mes sin registros:", nrow(uf_mes_vacias), "\n")

# -----------------------------------------------------------------------------
# 2. Identificador N_AIH repetido (decisión: se conservan ambos registros)
# -----------------------------------------------------------------------------
aih_rep <- dat_raw |> count(N_AIH, name = "frecuencia") |> filter(frecuencia > 1)

resumen_aih <- tibble(
  registros = nrow(dat_raw),
  identificadores_distintos = n_distinct(dat_raw$N_AIH),
  identificadores_repetidos = nrow(aih_rep)
)
guardar_tabla(resumen_aih, "n_aih_resumen")

pares_aih <- dat_raw |>
  semi_join(aih_rep, by = "N_AIH") |>
  arrange(N_AIH) |>
  select(UF_DESCARGA, ANO_CMPT, MES_CMPT, N_AIH, IDENT, SEQ_AIH5, DT_INTER, DT_SAIDA,
         DIAG_PRINC, MUNIC_MOV, CNES, VAL_TOT, DIAS_PERM)
guardar_tabla(pares_aih, "n_aih_repetido")
print(pares_aih)

# -----------------------------------------------------------------------------
# 3. Faltantes, columnas constantes y casi constantes
# -----------------------------------------------------------------------------
faltantes <- dat_raw |>
  summarise(across(everything(), ~ mean(es_vacio(.x)))) |>
  pivot_longer(everything(), names_to = "variable", values_to = "prop_faltante") |>
  arrange(desc(prop_faltante))
guardar_tabla(faltantes, "faltantes_columnas")

resumen_cols <- lapply(names(dat_raw), function(v) {
  x <- as.character(dat_raw[[v]])
  tb <- sort(table(x, useNA = "no"), decreasing = TRUE)
  tibble(
    variable = v,
    n_distintos = length(tb),
    valor_top = if (length(tb) > 0) names(tb)[1] else NA_character_,
    prop_top = if (length(tb) > 0) as.numeric(tb[1]) / sum(tb) else NA_real_
  )
}) |> bind_rows() |>
  mutate(valor_top = iconv(valor_top, from = "", to = "UTF-8", sub = "byte"))
guardar_tabla(resumen_cols, "resumen_columnas")

cat("Columnas constantes (<= 1 valor):", sum(resumen_cols$n_distintos <= 1), "\n")
cat("Columnas casi constantes (> 99 % un valor):",
    sum(resumen_cols$n_distintos > 1 & resumen_cols$prop_top > 0.99), "\n")

# -----------------------------------------------------------------------------
# 4. Evidencia sobre los componentes monetarios de VAL_TOT
#    (se excluyen del modelo; aquí se documenta la relación exacta)
# -----------------------------------------------------------------------------
evidencia_monetaria <- dat_raw |>
  mutate(across(c(VAL_TOT, VAL_SH, VAL_SP, VAL_UTI, VAL_UCI), as.numeric)) |>
  summarise(
    exacto_SH_SP         = mean(abs(VAL_TOT - (VAL_SH + VAL_SP)) < 0.01),
    exacto_SH_SP_UTI     = mean(abs(VAL_TOT - (VAL_SH + VAL_SP + VAL_UTI)) < 0.01),
    exacto_SH_SP_UTI_UCI = mean(abs(VAL_TOT - (VAL_SH + VAL_SP + VAL_UTI + VAL_UCI)) < 0.01),
    cor_VAL_TOT_SH = cor(VAL_TOT, VAL_SH),
    cor_VAL_TOT_SP = cor(VAL_TOT, VAL_SP)
  )
guardar_tabla(evidencia_monetaria, "evidencia_monetaria")
print(evidencia_monetaria)

# -----------------------------------------------------------------------------
# 5. Coherencia de fechas, estancia, edad, UCI y mes de competencia
# -----------------------------------------------------------------------------
dat <- a_utf8(dat_raw)

coherencia_fechas <- dat |>
  mutate(d = as.numeric(as.Date(DT_SAIDA, "%Y%m%d") - as.Date(DT_INTER, "%Y%m%d")),
         dp = as.numeric(DIAS_PERM)) |>
  summarise(coinciden = mean(d == dp, na.rm = TRUE),
            fechas_negativas = sum(d < 0, na.rm = TRUE),
            ingreso_min = min(as.Date(DT_INTER, "%Y%m%d")),
            ingreso_max = max(as.Date(DT_INTER, "%Y%m%d")))
guardar_tabla(coherencia_fechas, "coherencia_fechas")

# DIAS_PERM frente a la suma de componentes de estancia
estancia_dif <- dat |>
  mutate(dif = as.numeric(DIAS_PERM) -
           (as.numeric(QT_DIARIAS) + as.numeric(UTI_MES_TO) + as.numeric(UTI_INT_TO))) |>
  count(dif) |> arrange(desc(n)) |> head(15)
guardar_tabla(estancia_dif, "estancia_dif_componentes")

lag_cmpt <- dat |>
  mutate(mes_ingreso = month(as.Date(DT_INTER, "%Y%m%d")),
         lag_meses = (as.integer(MES_CMPT) - mes_ingreso) %% 12) |>
  count(lag_meses)
guardar_tabla(lag_cmpt, "lag_mes_competencia")

guardar_tabla(count(dat, COD_IDADE), "cod_idade")
guardar_tabla(count(dat, MARCA_UTI), "marca_uti")
guardar_tabla(dat |> filter(COD_IDADE == "5") |> count(IDADE), "cod_idade5_idade")

# -----------------------------------------------------------------------------
# 6. Cribado de variables (excluir / revisar / candidata)
#    Nota: el R2 por validación cruzada usa toda la base (cribado univariante,
#    sin ajustar ningún modelo); se menciona como limitación en el informe.
# -----------------------------------------------------------------------------
monetarias <- c("VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP",
                "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
                "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES",
                "VAL_SP_GES", "US_TOT")
identificadores <- c("N_AIH", "SEQ_AIH5", "SEQUENCIA", "REMESSA", "CPF_AUT",
                     "GESTOR_CPF", "CNPJ_MANT", "CGC_HOSP")
objetivo  <- "VAL_TOT"
a_derivar <- c("DT_INTER", "DT_SAIDA", "NASC")   # generan variables, no entran directo

y <- as.numeric(dat_raw$VAL_TOT)

# R2 fuera de muestra (5 folds) de predecir VAL_TOT solo con la media por grupo
cv_r2 <- function(g, y, k = 5, seed = 1) {
  set.seed(seed)
  g <- as.character(g); g[is.na(g)] <- "NA"
  fold <- sample(rep(seq_len(k), length.out = length(y)))
  pred <- numeric(length(y))
  for (f in seq_len(k)) {
    tr <- fold != f
    m  <- tapply(y[tr], g[tr], mean)
    p  <- unname(m[g[!tr]])
    p[is.na(p)] <- mean(y[tr])
    pred[!tr] <- p
  }
  1 - sum((y - pred)^2) / sum((y - mean(y))^2)
}

# Si la variable es numérica con muchos valores se agrupa en cuantiles
agrupar <- function(x) {
  x <- iconv(as.character(x), from = "", to = "UTF-8", sub = "byte")
  xn <- suppressWarnings(as.numeric(x))
  if (sum(!is.na(xn)) > 0.95 * length(x) && length(unique(xn)) > 50) {
    as.character(cut(xn, unique(quantile(xn, seq(0, 1, 0.05), na.rm = TRUE)),
                     include.lowest = TRUE))
  } else x
}

vars <- setdiff(names(dat_raw), objetivo)

tabla <- lapply(vars, function(v) {
  x <- as.character(dat_raw[[v]])
  tibble(
    variable    = v,
    prop_falt   = mean(es_vacio(x)),
    n_distintos = n_distinct(x[!es_vacio(x)]),
    prop_top    = { t <- table(x[!es_vacio(x)]); if (length(t)) max(t) / sum(t) else NA_real_ },
    cv_r2       = if (v %in% c(monetarias, identificadores, a_derivar)) NA_real_
                  else tryCatch(cv_r2(agrupar(x), y), error = function(e) NA_real_)
  )
}) |> bind_rows()

tabla <- tabla |>
  mutate(decision = case_when(
    variable %in% monetarias             ~ "EXCLUIR: componente monetario",
    variable %in% identificadores        ~ "EXCLUIR: identificador administrativo",
    prop_falt >= 0.99 | n_distintos <= 1 ~ "EXCLUIR: vacía o constante",
    variable %in% a_derivar              ~ "DERIVAR: crear variables (mes, día, etc.)",
    !is.na(cv_r2) & cv_r2 >= 0.80        ~ "REVISAR: posible proxy (R2 CV >= 0.80)",
    n_distintos > 500                    ~ "REVISAR: alta cardinalidad (memoriza)",
    prop_top > 0.99                      ~ "REVISAR: casi constante",
    TRUE                                 ~ "CANDIDATA"
  )) |>
  arrange(factor(decision), desc(cv_r2))

guardar_tabla(tabla, "clasificacion_variables")
print(count(tabla, decision))
