# =============================================================================
# Taller 3 · Configuración común
# -----------------------------------------------------------------------------
# Todos los scripts empiezan con source("R/00_config.R"). Aquí se fijan la
# enfermedad (códigos CID-10), el periodo, las rutas y las funciones auxiliares.
# Para cambiar de enfermedad basta con editar ENFERMEDAD y CID_PREFIJOS.
# =============================================================================

suppressPackageStartupMessages({
  library(data.table)
})

# ---- Enfermedad seleccionada ------------------------------------------------
# Diabetes mellitus: CID-10, capítulo IV (Enfermedades endocrinas,
# nutricionales y metabólicas), bloque E10-E14 (Diabetes mellitus):
#   E10 insulinodependiente (tipo 1), E11 no insulinodependiente (tipo 2),
#   E12 asociada a desnutrición, E13 otras especificadas, E14 no especificada.
# El cuarto carácter indica la complicación (.0 coma, .1 cetoacidosis,
# .2 renal, .3 oftálmica, .4 neurológica, .5 circulatoria periférica,
# .6 otras especificadas, .7 múltiples, .8 no especificadas, .9 sin complicaciones).
# Se excluyen O24 (diabetes en el embarazo) y R73 (hiperglucemia), que la CIE-10
# clasifica en otros capítulos.
# Fuente: OMS, CIE-10 2019, https://icd.who.int/browse10/2019/en#/E10-E14
ENFERMEDAD   <- "Diabetes mellitus"
CID_PREFIJOS <- c("E10", "E11", "E12", "E13", "E14")

# Expresión regular que se aplica a DIAG_PRINC (códigos sin punto, p. ej. E119)
CID_REGEX <- paste0("^(", paste(CID_PREFIJOS, collapse = "|"), ")")

# ---- Periodo y cobertura -----------------------------------------------------
ANIOS <- 2024:2025
MESES <- 1:12
UFS <- c("AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", "MA", "MT", "MS",
         "MG", "PA", "PB", "PR", "PE", "PI", "RJ", "RN", "RS", "RO", "RR", "SC",
         "SP", "SE", "TO")
stopifnot(length(UFS) == 27)

# Mes de referencia para las características de los hospitales (CNES)
CNES_ANIO <- 2024
CNES_MES  <- 12

# ---- Rutas ----------------------------------------------------------------------
# Los datos NUNCA se suben al repositorio (ver .gitignore).
DIR_DATOS    <- "datos"
DIR_SIH      <- file.path(DIR_DATOS, "sih_filtrado")   # un .rds por UF-mes
DIR_CNES     <- file.path(DIR_DATOS, "cnes")
DIR_AUX      <- file.path(DIR_DATOS, "auxiliares")
DIR_RES      <- "resultados"                            # objetos y tablas
DIR_FIG      <- file.path(DIR_RES, "figuras")
for (d in c(DIR_DATOS, DIR_SIH, DIR_CNES, DIR_AUX, DIR_RES, DIR_FIG)) {
  dir.create(d, showWarnings = FALSE, recursive = TRUE)
}

ARCHIVO_LOG_DESCARGA <- file.path(DIR_DATOS, "log_descarga.csv")
ARCHIVO_BASE_CRUDA   <- file.path(DIR_DATOS, "sih_crudo.rds")
ARCHIVO_BASE_LIMPIA  <- file.path(DIR_DATOS, "sih_limpio.rds")

SEMILLA <- 20261204

# Variables clínicas que se derivan del código CID (4 caracteres sin punto)
MAP_TIPO_DM <- c(E10 = "Tipo 1 (E10)", E11 = "Tipo 2 (E11)", E12 = "Por desnutrición (E12)",
                 E13 = "Otras especificadas (E13)", E14 = "No especificada (E14)")
MAP_COMPLIC_DM <- c("0" = "Coma", "1" = "Cetoacidosis", "2" = "Renal", "3" = "Oftálmica",
                    "4" = "Neurológica", "5" = "Circulatoria periférica",
                    "6" = "Otras especificadas", "7" = "Múltiples", "8" = "No especificadas",
                    "9" = "Sin complicaciones")
marcadores_cid <- function(d) {
  d[, `:=`(
    tipo_dm   = fifelse(substr(diag4, 1, 3) %in% names(MAP_TIPO_DM), MAP_TIPO_DM[substr(diag4, 1, 3)], "Sin dato"),
    complic_dm = fifelse(substr(diag4, 4, 4) %in% names(MAP_COMPLIC_DM), MAP_COMPLIC_DM[substr(diag4, 4, 4)], "Sin dato")
  )]
  d[, complic_aguda := as.integer(substr(diag4, 4, 4) %in% c("0", "1"))]       # coma o cetoacidosis
  d[, complic_circ  := as.integer(substr(diag4, 4, 4) == "5")]                  # pie diabético / vascular
  invisible(d)
}
VARS_CID <- c("tipo_dm", "complic_dm", "complic_aguda", "complic_circ")

# ---- Funciones auxiliares -------------------------------------------------------
wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae  <- function(y, yhat) mean(abs(y - yhat))
rmse <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

metricas <- function(y, yhat, modelo, conjunto) {
  data.table(modelo = modelo, conjunto = conjunto,
             WAPE = wape(y, yhat), MAE = mae(y, yhat),
             RMSE = rmse(y, yhat), R2 = r2(y, yhat))
}

msg <- function(...) message(format(Sys.time(), "%H:%M:%S"), " | ", ...)
