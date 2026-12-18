# =============================================================================
# 00_config.R | Configuración común del proyecto
# Todos los scripts se ejecutan desde la carpeta raíz taller_3/ (ver README.md)
# =============================================================================

if (!file.exists("scripts/00_config.R")) {
  stop("Ejecuta los scripts desde la carpeta raíz del proyecto (taller_3/).")
}

suppressPackageStartupMessages({
  library(dplyr)
})

# Parámetros del análisis -----------------------------------------------------
SEMILLA_PARTICION <- 2026          # semilla de la partición train/valid/test
GRUPO_CIE <- "J21"                 # bronquiolitis aguda (CIE-10)
PERIODO <- list(anio_ini = 2024, mes_ini = 1, anio_fin = 2025, mes_fin = 12)

# Las 27 unidades federativas (mismo orden que en la descarga original)
UFS <- c(
  "AC", "AL", "AP", "AM", "BA", "CE", "DF",
  "ES", "GO", "MA", "MT", "MS", "MG", "PA",
  "PB", "PR", "PE", "PI", "RJ", "RN", "RS",
  "RO", "RR", "SC", "SP", "SE", "TO"
)

# Rutas (relativas a la raíz del proyecto) ------------------------------------
DIR_RAW  <- "data/raw"          # microdatos descargados (NO se suben al repo)
DIR_PROC <- "data/processed"    # bases y modelos intermedios (NO se suben)
DIR_FIG  <- "outputs/figures"
DIR_TAB  <- "outputs/tables"

invisible(lapply(c(DIR_RAW, DIR_PROC, DIR_FIG, DIR_TAB),
                 dir.create, recursive = TRUE, showWarnings = FALSE))

# Utilidades ------------------------------------------------------------------
guardar_tabla <- function(x, nombre) {
  write.csv(x, file.path(DIR_TAB, paste0(nombre, ".csv")),
            row.names = FALSE, fileEncoding = "UTF-8")
  invisible(x)
}

guardar_figura <- function(g, nombre, ancho = 7, alto = 5) {
  ggplot2::ggsave(file.path(DIR_FIG, paste0(nombre, ".png")), g,
                  width = ancho, height = alto, dpi = 150)
}

# Convierte todas las columnas a texto UTF-8 (algunas columnas de DATASUS traen
# bytes inválidos, p. ej. AUD_JUST)
a_utf8 <- function(d) {
  d |> mutate(across(everything(),
                     ~ iconv(as.character(.x), from = "", to = "UTF-8", sub = "byte")))
}

# Detecta vacíos (NA o cadena en blanco) sin fallar con bytes inválidos
es_vacio <- function(x) {
  x <- as.character(x)
  is.na(x) | grepl("^\\s*$", x, useBytes = TRUE)
}
