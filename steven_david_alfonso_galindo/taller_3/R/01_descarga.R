# =============================================================================
# Taller 3 · 01 Descarga de los datos
# -----------------------------------------------------------------------------
# Descarga del FTP de DATASUS, con microdatasus, los 648 archivos SIH-RD
# (27 UF x 24 meses de 2024 y 2025). Estrategia para no llenar la memoria:
#
#   1. Se descarga un archivo UF-mes a la vez (a lo sumo unos 250 mil registros
#      en São Paulo).
#   2. En ese momento se guarda cuántos registros tenía el archivo completo y se
#      filtran solo las internaciones con DIAG_PRINC en el grupo CID elegido.
#   3. Se guarda el pedazo filtrado en datos/sih_filtrado/RD_UF_AAAAMM.rds y se
#      libera la memoria.
#
# Así la base de trabajo pasa de decenas de millones de filas a unos cientos de
# miles. El script es reanudable: si se corta, al volver a correrlo salta los
# archivos ya guardados. Se puede paralelizar con la variable de entorno
# T3_WORKERS (por defecto 4 descargas simultáneas).
#
# Además descarga, para el mes de referencia (dic. 2024), los archivos CNES-ST
# (establecimientos) y CNES-LT (camas) de los 27 estados, y la población
# municipal estimada del IBGE (API SIDRA).
#
# Uso:  Rscript R/01_descarga.R
# =============================================================================

source("R/00_config.R")
suppressPackageStartupMessages({
  library(microdatasus)
  library(future.apply)
})

options(timeout = 1200)
N_WORKERS <- as.integer(Sys.getenv("T3_WORKERS", "4"))

# ---- 1. SIH-RD ------------------------------------------------------------------

archivo_destino <- function(uf, anio, mes) {
  file.path(DIR_SIH, sprintf("RD_%s_%d%02d.rds", uf, anio, mes))
}

descargar_uf_mes <- function(uf, anio, mes, destino, regex, intentos = 3) {
  if (file.exists(destino)) return(invisible("ya_existia"))
  for (i in seq_len(intentos)) {
    res <- tryCatch({
      d <- microdatasus::fetch_datasus(
        year_start = anio, month_start = mes,
        year_end   = anio, month_end   = mes,
        uf = uf, information_system = "SIH-RD"
      )
      data.table::setDT(d)
      n_total <- nrow(d)
      if (n_total == 0) stop("archivo vacío")
      # Filtro por diagnóstico principal (sin punto, mayúsculas)
      diag <- toupper(gsub("[^A-Za-z0-9]", "", as.character(d$DIAG_PRINC)))
      f <- d[grepl(regex, diag)]
      # Todas las columnas como texto: se tipan en la limpieza (02)
      for (col in names(f)) data.table::set(f, j = col, value = as.character(f[[col]]))
      f[, `:=`(ARQ_UF = uf, ARQ_ANO = anio, ARQ_MES = mes)]
      attr(f, "n_total_archivo") <- n_total
      attr(f, "columnas_archivo") <- names(d)
      tmp <- paste0(destino, ".tmp")
      saveRDS(f, tmp)
      file.rename(tmp, destino)       # escritura atómica
      rm(d, f); gc(verbose = FALSE)
      "ok"
    }, error = function(e) conditionMessage(e))
    if (identical(res, "ok")) return(invisible("ok"))
    Sys.sleep(5 * i)
  }
  warning(sprintf("No se pudo descargar %s %d-%02d: %s", uf, anio, mes, res))
  invisible(res)
}

tareas <- CJ(uf = UFS, anio = ANIOS, mes = MESES)
pendientes <- tareas[!file.exists(archivo_destino(uf, anio, mes))]
msg("Archivos SIH-RD: ", nrow(tareas), " en total, ", nrow(pendientes), " pendientes")

if (nrow(pendientes) > 0) {
  plan(multisession, workers = N_WORKERS)
  # Primero los estados grandes, para que el tiempo total sea menor
  orden <- c("SP", "MG", "RJ", "BA", "PR", "RS", "PE", "CE", "PA", "SC", "GO", "MA")
  pendientes[, prioridad := match(uf, orden, nomatch = 99L)]
  setorder(pendientes, prioridad, anio, mes)
  future_mapply(descargar_uf_mes, pendientes$uf, pendientes$anio, pendientes$mes,
                archivo_destino(pendientes$uf, pendientes$anio, pendientes$mes),
                MoreArgs = list(regex = CID_REGEX),
                future.seed = TRUE, future.scheduling = Inf,
                future.packages = c("data.table", "microdatasus"))
  plan(sequential)
}

# ---- Registro de la descarga (completitud 27 UF x 24 meses) -------------------
log_desc <- tareas[, {
  a <- archivo_destino(uf, anio, mes)
  if (file.exists(a)) {
    x <- readRDS(a)
    list(descargado = TRUE, n_total_archivo = attr(x, "n_total_archivo"),
         n_enfermedad = nrow(x), n_columnas = length(attr(x, "columnas_archivo")))
  } else {
    list(descargado = FALSE, n_total_archivo = NA_integer_,
         n_enfermedad = NA_integer_, n_columnas = NA_integer_)
  }
}, by = .(uf, anio, mes)]
fwrite(log_desc, ARCHIVO_LOG_DESCARGA)
msg("Descargados: ", sum(log_desc$descargado), " de ", nrow(log_desc),
    " | internaciones totales: ", format(sum(log_desc$n_total_archivo, na.rm = TRUE), big.mark = "."),
    " | de la enfermedad: ", format(sum(log_desc$n_enfermedad, na.rm = TRUE), big.mark = "."))
if (!all(log_desc$descargado)) {
  print(log_desc[descargado == FALSE])
  stop("Faltan archivos. Vuelva a correr el script para completar la descarga.")
}

# Unión de todos los pedazos en una sola tabla
base <- rbindlist(lapply(log_desc[, archivo_destino(uf, anio, mes)], readRDS),
                  use.names = TRUE, fill = TRUE)
saveRDS(base, ARCHIVO_BASE_CRUDA)
msg("Base cruda guardada: ", nrow(base), " filas x ", ncol(base), " columnas")

# ---- 2. CNES: características de los hospitales -----------------------------
# CNES-ST: tipo de unidad, naturaleza jurídica. CNES-LT: camas por tipo.
descargar_cnes <- function(uf, sistema, destino, anio, mes) {
  if (file.exists(destino)) return(invisible("ya_existia"))
  for (i in 1:3) {
    ok <- tryCatch({
      d <- microdatasus::fetch_datasus(year_start = anio, month_start = mes,
                                       year_end = anio, month_end = mes,
                                       uf = uf, information_system = sistema)
      data.table::setDT(d)
      cols <- intersect(names(d), c("CNES", "CODUFMUN", "TP_UNID", "NAT_JUR", "ESFERA_A",
                                     "TPGESTAO", "TP_LEITO", "CODLEITO", "QT_EXIST",
                                     "QT_CONTR", "QT_SUS", "NIV_HIER", "VINC_SUS"))
      d <- d[, cols, with = FALSE]
      for (col in names(d)) data.table::set(d, j = col, value = as.character(d[[col]]))
      saveRDS(d, destino); TRUE
    }, error = function(e) FALSE)
    if (ok) return(invisible("ok"))
    Sys.sleep(5 * i)
  }
  warning("No se pudo descargar ", sistema, " ", uf)
}

plan(multisession, workers = N_WORKERS)
cn <- CJ(uf = UFS, sistema = c("CNES-ST", "CNES-LT"))
cn[, destino := file.path(DIR_CNES, sprintf("%s_%s_%d%02d.rds", sistema, uf, CNES_ANIO, CNES_MES))]
future_mapply(descargar_cnes, cn$uf, cn$sistema, cn$destino,
              MoreArgs = list(anio = CNES_ANIO, mes = CNES_MES),
              future.seed = TRUE, future.packages = c("data.table", "microdatasus"))
plan(sequential)

leer_cnes <- function(sistema) {
  arch <- list.files(DIR_CNES, pattern = paste0("^", sistema, "_"), full.names = TRUE)
  rbindlist(lapply(arch, readRDS), use.names = TRUE, fill = TRUE)
}
st <- leer_cnes("CNES-ST")
lt <- leer_cnes("CNES-LT")
msg("CNES-ST: ", nrow(st), " establecimientos | CNES-LT: ", nrow(lt), " registros de camas")

# Camas por establecimiento. Camas de UTI/UCI: códigos de cama complementaria
# 74 a 86 (UTI adulto, pediátrica, neonatal, coronaria, quemados y UCI) según la
# tabla de tipos de cama del CNES.
lt[, `:=`(QT_EXIST = as.numeric(QT_EXIST), QT_SUS = as.numeric(QT_SUS),
          CODLEITO = as.integer(CODLEITO))]
camas <- lt[, .(camas_total = sum(QT_EXIST, na.rm = TRUE),
                camas_sus   = sum(QT_SUS, na.rm = TRUE),
                camas_uti   = sum(QT_EXIST[CODLEITO %between% c(74, 86)], na.rm = TRUE)),
            by = CNES]
est <- unique(st[, intersect(names(st), c("CNES", "TP_UNID", "NAT_JUR", "ESFERA_A")), with = FALSE],
              by = "CNES")
hospitales <- merge(est, camas, by = "CNES", all = TRUE)
saveRDS(hospitales, file.path(DIR_AUX, "hospitales_cnes.rds"))
msg("Hospitales con características: ", nrow(hospitales))

# ---- 3. IBGE: población municipal estimada (API SIDRA, tabla 6579) ----------
# Variable 9324 = población residente estimada. Se usa 2024. Si la API no
# responde, el análisis sigue sin esta variable (se informa en el documento).
pob <- tryCatch({
  url <- "https://apisidra.ibge.gov.br/values/t/6579/n6/all/v/9324/p/2024?formato=json"
  x <- jsonlite::fromJSON(url)
  x <- as.data.table(x[-1, ])                      # la primera fila es el encabezado
  x[, .(cod_mun7 = D1C, poblacion = as.numeric(V))]
}, error = function(e) { warning("SIDRA no respondió: ", conditionMessage(e)); NULL })
if (!is.null(pob)) {
  pob[, MUNIC := substr(cod_mun7, 1, 6)]          # el SIH usa 6 dígitos
  saveRDS(pob[, .(MUNIC, poblacion)], file.path(DIR_AUX, "poblacion_ibge_2024.rds"))
  msg("Población IBGE: ", nrow(pob), " municipios")
}

# ---- 4. SIGTAP: nombres de los procedimientos ----------------------------------
# Tabla unificada de procedimientos del SUS (competencia dic. 2024). Solo se
# usan los NOMBRES para interpretar PROC_REA; los valores de la tabla (VL_SH,
# VL_SP) no se usan porque reconstruirían el costo.
sigtap <- tryCatch({
  base_ftp <- "ftp://ftp2.datasus.gov.br/public/sistemas/tup/downloads/"
  h <- curl::new_handle(dirlistonly = TRUE)
  lista <- strsplit(rawToChar(curl::curl_fetch_memory(base_ftp, handle = h)$content), "\r?\n")[[1]]
  zipname <- tail(sort(grep("^TabelaUnificada_202412.*\\.zip$", lista, value = TRUE)), 1)
  if (length(zipname) == 0) zipname <- tail(sort(grep("^TabelaUnificada_.*\\.zip$", lista, value = TRUE)), 1)
  zipfile <- file.path(DIR_AUX, zipname)
  if (!file.exists(zipfile)) curl::curl_download(paste0(base_ftp, zipname), zipfile)
  tmpdir <- file.path(DIR_AUX, "sigtap"); dir.create(tmpdir, showWarnings = FALSE)
  unzip(zipfile, files = "tb_procedimento.txt", exdir = tmpdir)
  lin <- readLines(file.path(tmpdir, "tb_procedimento.txt"), encoding = "latin1")
  lin <- iconv(lin, "latin1", "UTF-8")
  data.table(PROC = substr(lin, 1, 10), proc_nombre = trimws(substr(lin, 11, 260)))
}, error = function(e) { warning("SIGTAP no disponible: ", conditionMessage(e)); NULL })
if (!is.null(sigtap)) {
  saveRDS(sigtap, file.path(DIR_AUX, "sigtap_procedimientos.rds"))
  msg("SIGTAP: ", nrow(sigtap), " procedimientos")
}

msg("Descarga terminada.")
