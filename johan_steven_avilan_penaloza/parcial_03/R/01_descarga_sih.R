# =============================================================================
# 01_descarga_sih.R
# Descarga reproducible de SIH-RD (AIH reducida) para los 27 estados y los
# 24 meses de competencia 2024-2025, leída con el paquete microdatasus.
#
# Fuente de los archivos:
#   El FTP oficial (ftp.datasus.gov.br) restringe las conexiones desde fuera
#   de Brasil (advertencia de la documentación de microdatasus); desde
#   Colombia no responde. Por eso, por defecto, los .dbc se bajan del ESPEJO
#   público del FTP que mantiene el autor de microdatasus (Raphael Saldanha,
#   Fiocruz), que replica a diario la misma estructura de carpetas:
#     https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com
#   y se leen con microdatasus::read_dbc(). Desde Brasil (o con VPN) puede
#   usarse el FTP oficial con fetch_datasus() poniendo FUENTE <- "ftp".
#
# Estrategia para no llenar la memoria:
#   * Un archivo a la vez (UF x mes): 648 archivos.
#   * Se filtra DIAG_PRINC que empieza por "S82" y se guarda solo ese
#     subconjunto (todas las columnas) en data/raw_s82/RD_UF_AAAAMM.rds.
#   * Reanudable: si el .rds ya existe, se salta.
#   * output/log_descarga.csv registra filas totales y filas S82 por archivo.
# =============================================================================

source("R/00_setup.R")

FUENTE <- "espejo"   # "espejo" (por defecto) o "ftp" (fetch_datasus, solo desde Brasil)
URL_ESPEJO <- "https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com"

if (FUENTE == "espejo" && !"read_dbc" %in% getNamespaceExports("microdatasus")) {
  stop("Se necesita microdatasus >= 3.0.0 (función read_dbc). ",
       "Actualice con install.packages('microdatasus').", call. = FALSE)
}
options(timeout = max(1200, getOption("timeout")))
archivo_log <- file.path(DIR_OUT, "log_descarga.csv")

#' Baja un .dbc del espejo y lo lee con microdatasus::read_dbc()
leer_espejo <- function(ruta) {
  tmp <- tempfile(fileext = ".dbc")
  on.exit(unlink(tmp))
  utils::download.file(paste0(URL_ESPEJO, "/", ruta), tmp, mode = "wb", quiet = TRUE)
  microdatasus::read_dbc(tmp)          # todas las columnas como texto
}

leer_uf_mes <- function(uf, anio, mes) {
  if (FUENTE == "espejo") {
    ruta <- sprintf("SIHSUS/200801_/Dados/RD%s%02d%02d.dbc", uf, anio %% 100, mes)
    leer_espejo(ruta)
  } else {
    microdatasus::fetch_datasus(
      year_start = anio, month_start = mes, year_end = anio, month_end = mes,
      uf = uf, information_system = "SIH-RD", timeout = 900, stop_on_error = TRUE)
  }
}

descargar_uf_mes <- function(uf, anio, mes, intentos = 3) {
  destino <- file.path(DIR_RAW, sprintf("RD_%s_%d%02d.rds", uf, anio, mes))
  if (file.exists(destino)) return(invisible(NULL))

  datos <- NULL
  for (k in seq_len(intentos)) {
    t0 <- Sys.time()
    datos <- tryCatch(leer_uf_mes(uf, anio, mes), error = function(e) {
      message(sprintf("  [%s %d-%02d] intento %d falló: %s",
                      uf, anio, mes, k, conditionMessage(e)))
      NULL
    })
    if (!is.null(datos) && nrow(datos) > 0) break
    Sys.sleep(5 * k)
  }

  if (is.null(datos) || nrow(datos) == 0) {
    fwrite(data.table(uf = uf, anio = anio, mes = mes, n_total = NA_integer_,
                      n_s82 = NA_integer_, n_columnas = NA_integer_,
                      estado = "ERROR", segundos = NA_real_,
                      fecha = format(Sys.time())),
           archivo_log, append = file.exists(archivo_log))
    return(invisible(NULL))
  }

  setDT(datos)
  n_total <- nrow(datos)
  for (v in names(datos)) set(datos, j = v, value = as.character(datos[[v]]))

  s82 <- datos[startsWith(trimws(DIAG_PRINC), CID_PREFIJO)]
  s82[, `:=`(UF_ARQ = uf, ANO_ARQ = anio, MES_ARQ = mes)]
  saveRDS(s82, destino, compress = "xz")

  fwrite(data.table(uf = uf, anio = anio, mes = mes, n_total = n_total,
                    n_s82 = nrow(s82), n_columnas = ncol(datos),
                    estado = "OK",
                    segundos = round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1),
                    fecha = format(Sys.time())),
         archivo_log, append = file.exists(archivo_log))

  message(sprintf("[%s %d-%02d] %s filas, %s S82",
                  uf, anio, mes, format(n_total, big.mark = "."), nrow(s82)))
  rm(datos, s82); gc(verbose = FALSE)
  invisible(NULL)
}

# ---- Bucle principal --------------------------------------------------------
plan <- CJ(anio = ANIOS, mes = MESES, uf = UFS)
message("Fuente: ", FUENTE, " | archivos a procesar: ", nrow(plan))

for (i in seq_len(nrow(plan))) {
  descargar_uf_mes(plan$uf[i], plan$anio[i], plan$mes[i])
}

# ---- Verificación de completitud --------------------------------------------
existentes <- list.files(DIR_RAW, pattern = "^RD_.*\\.rds$")
esperados  <- sprintf("RD_%s_%d%02d.rds", plan$uf, plan$anio, plan$mes)
faltan     <- setdiff(esperados, existentes)

if (length(faltan) == 0) {
  message("Descarga completa: 27 estados x 24 meses = ", length(esperados), " archivos.")
} else {
  warning("Faltan ", length(faltan), " archivos. Vuelva a ejecutar el script:\n",
          paste(head(faltan, 30), collapse = "\n"))
}
