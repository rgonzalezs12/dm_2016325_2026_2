# =============================================================================
# 00_setup.R
# Configuración común: paquetes, rutas, parámetros del estudio y funciones
# utilitarias. Todos los demás scripts empiezan con source("R/00_setup.R").
#
# Taller 3 - Minería de Datos
# Enfermedad: Fractura de la pierna, inclusive el tobillo (CIE-10 S82)
# =============================================================================

# ---- Paquetes ---------------------------------------------------------------
paquetes <- c(
  "microdatasus", # descarga de DATASUS
  "data.table",   # manejo eficiente de datos
  "ggplot2",      # gráficos
  "scales",       # formatos de ejes
  "lightgbm",     # gradient boosting (modelo final)
  "ranger",       # random forest
  "shapviz",      # gráficos SHAP
  "sidrar",       # población IBGE (API SIDRA)
  "knitr",        # tablas en el informe
  "rmarkdown"     # motor knitr de Quarto
)

faltantes <- paquetes[!vapply(paquetes, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltantes) > 0) {
  stop(
    "Faltan paquetes: ", paste(faltantes, collapse = ", "),
    "\nEjecute renv::restore() (ver README.md) o install.packages().",
    call. = FALSE
  )
}

suppressPackageStartupMessages({
  library(data.table)
  library(ggplot2)
})

# ---- Parámetros del estudio -------------------------------------------------
ANIOS      <- 2024:2025
MESES      <- 1:12
UFS        <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA",
                "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN",
                "RO", "RR", "RS", "SC", "SE", "SP", "TO")
CID_PREFIJO <- "S82"   # Fractura de la pierna, inclusive el tobillo
SEMILLA     <- 2026

# ---- Rutas ------------------------------------------------------------------
# Todo lo que está bajo data/ queda fuera del repositorio (.gitignore).
DIR_RAW   <- file.path("data", "raw_s82")      # un .rds filtrado por UF-mes
DIR_EXT   <- file.path("data", "externos")     # CNES e IBGE
DIR_PROC  <- file.path("data", "procesados")   # bases limpias
DIR_OUT   <- "output"                          # tablas y modelos (sí se suben)
DIR_FIG   <- file.path(DIR_OUT, "figuras")

for (d in c(DIR_RAW, DIR_EXT, DIR_PROC, DIR_OUT, DIR_FIG)) {
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
}

# ---- Tema gráfico -----------------------------------------------------------
theme_set(theme_minimal(base_size = 11))
COLOR_PRINCIPAL <- "#2a6f97"

# ---- Funciones utilitarias --------------------------------------------------

#' Error porcentual absoluto ponderado (métrica objetivo del taller)
wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

#' Métricas de error en un solo data.table
metricas <- function(y, yhat, modelo = NA_character_) {
  data.table(
    modelo = modelo,
    WAPE   = wape(y, yhat),
    MAE    = mean(abs(y - yhat)),
    RMSE   = sqrt(mean((y - yhat)^2)),
    R2     = 1 - sum((y - yhat)^2) / sum((y - mean(y))^2),
    MedAPE = 100 * median(abs(y - yhat) / y)
  )
}

#' Convierte texto vacío o solo espacios en NA
#  Algunos campos de texto libre de DATASUS (p. ej. AUD_JUST, SIS_JUST) traen
#  caracteres en Latin-1 que no son UTF-8 válido: se convierten antes de usar
#  funciones de texto (trimws, sub), que fallan con UTF-8 inválido.
vacio_a_na <- function(x) {
  x <- as.character(x)
  malos <- !is.na(x) & !validUTF8(x)
  if (any(malos)) x[malos] <- iconv(x[malos], from = "latin1", to = "UTF-8", sub = "")
  x <- trimws(x)
  x[x %in% c("", "NA")] <- NA_character_
  x
}

#' Agrupa niveles poco frecuentes de un vector categórico
agrupar_raros <- function(x, min_n = 200, otros = "Otros") {
  tab <- table(x, useNA = "no")
  raros <- names(tab)[tab < min_n]
  x[x %in% raros] <- otros
  x
}

#' Fecha AAAAMMDD (texto) a Date
a_fecha <- function(x) as.IDate(as.character(x), format = "%Y%m%d")

#' Formato de reales para tablas
fmt_brl <- function(x) paste0("R$ ", format(round(x, 0), big.mark = ".", decimal.mark = ","))

#' Guarda una figura en output/figuras
guardar_fig <- function(p, nombre, w = 8, h = 5) {
  ggsave(file.path(DIR_FIG, paste0(nombre, ".png")), p, width = w, height = h, dpi = 150)
  invisible(p)
}
