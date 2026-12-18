# =============================================================================
# 02_descarga_fuentes_externas.R
# Fuentes complementarias:
#   1. CNES-LT (camas por establecimiento): total de camas, camas SUS y camas
#      de UCI de cada hospital.
#   2. CNES-ST (establecimientos): tipo de unidad (hospital general,
#      especializado, etc.).
#   3. IBGE / SIDRA: población estimada de cada municipio (tabla 6579).
#
# Se usa un mes de referencia (junio de 2025, mitad del periodo). La
# capacidad instalada de un hospital cambia poco de un mes a otro; se
# documenta como limitación.
# =============================================================================

source("R/00_setup.R")

ANIO_REF <- 2025
MES_REF  <- 6

# Misma fuente que 01_descarga_sih.R: espejo del FTP + microdatasus::read_dbc()
FUENTE     <- "espejo"   # o "ftp" (fetch_datasus, solo desde Brasil)
URL_ESPEJO <- "https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com"
options(timeout = max(1200, getOption("timeout")))

leer_cnes <- function(sistema, uf) {
  x <- tryCatch({
    if (FUENTE == "espejo") {
      sub  <- sub("CNES-", "", sistema)                 # "LT" o "ST"
      ruta <- sprintf("CNES/200508_/Dados/%s/%s%s%02d%02d.dbc",
                      sub, sub, uf, ANIO_REF %% 100, MES_REF)
      tmp <- tempfile(fileext = ".dbc"); on.exit(unlink(tmp))
      utils::download.file(paste0(URL_ESPEJO, "/", ruta), tmp, mode = "wb", quiet = TRUE)
      microdatasus::read_dbc(tmp)
    } else {
      microdatasus::fetch_datasus(
        year_start = ANIO_REF, month_start = MES_REF,
        year_end = ANIO_REF, month_end = MES_REF,
        uf = uf, information_system = sistema, timeout = 900)
    }
  }, error = function(e) { message(sistema, " ", uf, ": ", conditionMessage(e)); NULL })
  if (is.null(x)) return(NULL)
  setDT(x)
  for (v in names(x)) set(x, j = v, value = as.character(x[[v]]))
  x
}

# ---- 1. CNES-LT: camas -------------------------------------------------------
# CODLEITO de UCI (tabla de tipos de cama del CNES):
# 74-76 UTI adulto I-III, 77-79 UTI infantil I-III, 80-82 UTI neonatal I-III,
# 83 UTI de quemados, 85-86 UTI coronaria II-III.
COD_UCI <- c("74", "75", "76", "77", "78", "79", "80", "81", "82", "83", "85", "86")

f_camas <- file.path(DIR_EXT, "cnes_camas.rds")
if (!file.exists(f_camas)) {
  camas <- rbindlist(lapply(UFS, function(uf) {
    x <- leer_cnes("CNES-LT", uf)
    if (is.null(x)) return(NULL)
    x[, .(CNES, CODLEITO = trimws(CODLEITO),
          QT_EXIST = as.numeric(QT_EXIST), QT_SUS = as.numeric(QT_SUS))]
  }))
  camas <- camas[, .(
    camas_total = sum(QT_EXIST, na.rm = TRUE),
    camas_sus   = sum(QT_SUS,   na.rm = TRUE),
    camas_uci   = sum(QT_EXIST[CODLEITO %in% COD_UCI], na.rm = TRUE)
  ), by = CNES]
  saveRDS(camas, f_camas)
}

# ---- 2. CNES-ST: tipo de establecimiento ------------------------------------
f_estab <- file.path(DIR_EXT, "cnes_estab.rds")
if (!file.exists(f_estab)) {
  estab <- rbindlist(lapply(UFS, function(uf) {
    x <- leer_cnes("CNES-ST", uf)
    if (is.null(x)) return(NULL)
    x[, .(CNES, TP_UNID = trimws(TP_UNID))]
  }))
  estab <- unique(estab, by = "CNES")
  saveRDS(estab, f_estab)
}

# ---- 3. IBGE: población municipal -------------------------------------------
# Tabla 6579 = estimaciones de población residente (variable 9324).
# Si la API no responde, se usa el Censo 2022 (tabla 4709, variable 93).
f_pob <- file.path(DIR_EXT, "ibge_poblacion.rds")
if (!file.exists(f_pob)) {
  pob <- tryCatch(
    sidrar::get_sidra(x = 6579, variable = 9324, period = "2024", geo = "City"),
    error = function(e) NULL
  )
  fuente <- "IBGE estimativa 2024 (tabla 6579)"
  if (is.null(pob) || nrow(pob) == 0) {
    pob <- sidrar::get_sidra(x = 4709, variable = 93, geo = "City")
    fuente <- "IBGE Censo 2022 (tabla 4709)"
  }
  setDT(pob)
  pob <- pob[, .(
    cod_mun7  = as.character(`Município (Código)`),
    poblacion = as.numeric(Valor)
  )]
  # SIH usa el código IBGE de 6 dígitos (sin dígito verificador)
  pob[, cod_mun6 := substr(cod_mun7, 1, 6)]
  attr(pob, "fuente") <- fuente
  saveRDS(pob, f_pob)
}

message("Fuentes externas listas en ", DIR_EXT)
