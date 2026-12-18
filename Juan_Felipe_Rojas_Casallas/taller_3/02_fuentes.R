# 02_fuentes.R - fuentes adicionales para complementar el SIH
# Juan Felipe Rojas - 2016325
#
# 1. CNES (DATASUS): camas totales, camas SUS y camas de UCI de cada hospital
#    (archivo LT) y el tipo de establecimiento (archivo ST). Uso diciembre de
#    2024 porque es la mitad del periodo que se analiza.
# 2. IBGE: poblacion estimada de cada municipio en 2024 (API de SIDRA, tabla 6579).
# 3. SIGTAP: tabla de procedimientos del SUS, para poner el nombre de los
#    codigos de PROC_SOLIC / PROC_REA. Uso la version de diciembre de 2025.
# 4. SIGTAP: valores de tabla de diciembre 2024 y enero 2025, para ver el cambio
#    de precios de las artroplastias en 2025.
#
# Todo queda en data/aux/ (no se sube al repo).

library(microdatasus)
library(dplyr)
library(jsonlite)

options(timeout = 900)
dir.create("data/aux", recursive = TRUE, showWarnings = FALSE)

estados <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
             "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
             "RS", "SC", "SE", "SP", "TO")

# funcion para bajar un archivo del CNES con reintentos
bajar_cnes <- function(sistema, uf, columnas) {
  for (intento in 1:3) {
    datos <- tryCatch(
      fetch_datasus(year_start = 2024, month_start = 12, year_end = 2024,
                    month_end = 12, uf = uf, information_system = sistema,
                    vars = columnas, timeout = 900, quiet = TRUE),
      error = function(e) NULL)
    if (!is.null(datos) && nrow(datos) > 0) return(datos)
    Sys.sleep(20 * intento)
  }
  cat("FALLO", sistema, uf, "\n")
  NULL
}

# ---- 1a. CNES camas (LT) ----
# codigos de cama de UCI en el CNES: UTI adulto, infantil y neonatal tipo I a III,
# quemados, coronaria y las UTI COVID (51 y 52)
codigos_uci <- c(51, 52, 74:83, 85, 86)

if (!file.exists("data/aux/cnes_camas.rds")) {
  camas <- list()
  for (uf in estados) {
    lt <- bajar_cnes("CNES-LT", uf, c("CNES", "CODLEITO", "QT_EXIST", "QT_SUS"))
    if (is.null(lt)) next
    camas[[uf]] <- lt %>%
      mutate(CODLEITO = as.numeric(CODLEITO), QT_EXIST = as.numeric(QT_EXIST),
             QT_SUS = as.numeric(QT_SUS)) %>%
      group_by(CNES) %>%
      summarise(camas_total = sum(QT_EXIST, na.rm = TRUE),
                camas_sus = sum(QT_SUS, na.rm = TRUE),
                camas_uci = sum(QT_EXIST[CODLEITO %in% codigos_uci], na.rm = TRUE))
    cat("CNES-LT", uf, "listo\n")
  }
  saveRDS(bind_rows(camas), "data/aux/cnes_camas.rds")
}

# ---- 1b. CNES establecimientos (ST): tipo de unidad ----
if (!file.exists("data/aux/cnes_tipo.rds")) {
  tipos <- list()
  for (uf in estados) {
    st <- bajar_cnes("CNES-ST", uf, c("CNES", "TP_UNID"))
    if (is.null(st)) next
    tipos[[uf]] <- distinct(st, CNES, .keep_all = TRUE)
    cat("CNES-ST", uf, "listo\n")
  }
  saveRDS(bind_rows(tipos), "data/aux/cnes_tipo.rds")
}

# ---- 2. IBGE poblacion 2024 ----
if (!file.exists("data/aux/ibge_poblacion.rds")) {
  url <- paste0("https://servicodados.ibge.gov.br/api/v3/agregados/6579/",
                "periodos/2024/variaveis/9324?localidades=N6[all]")
  js <- fromJSON(url)
  series <- js$resultados[[1]]$series[[1]]
  poblacion <- data.frame(cod_mun = series$localidade$id,
                          municipio = series$localidade$nome,
                          poblacion = as.numeric(series$serie$`2024`))
  # el SIH usa el codigo del municipio sin el ultimo digito (6 digitos)
  poblacion$cod_mun6 <- substr(poblacion$cod_mun, 1, 6)
  saveRDS(poblacion, "data/aux/ibge_poblacion.rds")
  cat("IBGE listo:", nrow(poblacion), "municipios\n")
}

# ---- 3. SIGTAP nombres de procedimientos ----
if (!file.exists("data/aux/sigtap_procedimientos.rds")) {
  url <- "ftp://ftp2.datasus.gov.br/pub/sistemas/tup/downloads/TabelaUnificada_202512_v2602261637.zip"
  zip <- file.path(tempdir(), "sigtap.zip")
  download.file(url, zip, mode = "wb")
  unzip(zip, files = "tb_procedimento.txt", exdir = tempdir())
  lineas <- readLines(file.path(tempdir(), "tb_procedimento.txt"), encoding = "latin1")
  lineas <- iconv(lineas, from = "latin1", to = "UTF-8")
  # archivo de ancho fijo: codigo en 1-10 y nombre en 11-260 (ver layout del SIGTAP)
  sigtap <- data.frame(proc = substr(lineas, 1, 10),
                       nombre_proc = trimws(substr(lineas, 11, 260)))
  saveRDS(sigtap, "data/aux/sigtap_procedimientos.rds")
  cat("SIGTAP listo:", nrow(sigtap), "procedimientos\n")
}

# ---- 4. SIGTAP valores de tabla en diciembre 2024 y enero 2025 ----
# en el SIH el costo de 2025 casi se duplica; con estas dos versiones de la tabla
# se compara el precio oficial de cada procedimiento antes y despues de enero 2025.
# Valores en centavos: VL_SH 283-292, VL_SA 293-302, VL_SP 303-312 (layout del SIGTAP)
if (!file.exists("data/aux/sigtap_valores.rds")) {
  versiones <- c("202412" = "TabelaUnificada_202412_v2501172121.zip",
                 "202501" = "TabelaUnificada_202501_v2501172128.zip")
  valores <- list()
  for (competencia in names(versiones)) {
    zip <- file.path(tempdir(), versiones[competencia])
    download.file(paste0("ftp://ftp2.datasus.gov.br/pub/sistemas/tup/downloads/",
                         versiones[competencia]), zip, mode = "wb")
    carpeta <- file.path(tempdir(), competencia)
    unzip(zip, files = "tb_procedimento.txt", exdir = carpeta)
    lineas <- readLines(file.path(carpeta, "tb_procedimento.txt"), encoding = "latin1")
    valores[[competencia]] <- data.frame(proc = substr(lineas, 1, 10), competencia = competencia,
                                         vl_sh = as.numeric(substr(lineas, 283, 292)) / 100,
                                         vl_sa = as.numeric(substr(lineas, 293, 302)) / 100,
                                         vl_sp = as.numeric(substr(lineas, 303, 312)) / 100)
  }
  saveRDS(bind_rows(valores), "data/aux/sigtap_valores.rds")
  cat("SIGTAP valores listo\n")
}
