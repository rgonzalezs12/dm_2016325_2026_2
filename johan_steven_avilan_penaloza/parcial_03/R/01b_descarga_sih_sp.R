# =============================================================================
# 01b_descarga_sih_sp.R
# Descarga de SIH-SP (servicios profesionales: una fila por procedimiento,
# acto o material de cada AIH) para las internaciones S82.
#
# ¿Por qué?  El diagnóstico del modelo mostró que ~70 % del error se concentra
# en "cirugías múltiples" (0415010012), "politraumatizado" (0415030013) y
# osteosíntesis (0408050500). En esas AIH el SUS paga la suma de varios
# procedimientos y del material implantado (OPME: placas, tornillos, clavos),
# y el archivo RD solo trae el procedimiento principal.
#
# Qué se guarda: SOLO cantidades y códigos (qué procedimientos y cuántas
# unidades de cada material), NUNCA valores en reales (SP_VALATO), para no
# introducir proxies del costo.
#
# Uso: requiere que el RD del mismo UF-mes ya esté en data/raw_s82/ (de ahí
# salen los N_AIH S82). Se puede lanzar VARIAS VECES EN PARALELO (por ejemplo
# 3 trabajos en segundo plano): cada proceso "reserva" un archivo con un
# candado (carpeta), así que nunca dos procesos bajan el mismo.
# Si un proceso se cae y deja candados, borre data/raw_sp_s82/_candados/.
# =============================================================================

source("R/00_setup.R")

URL_ESPEJO <- "https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com"
DIR_SP     <- file.path("data", "raw_sp_s82")
DIR_LOCK   <- file.path(DIR_SP, "_candados")
dir.create(DIR_LOCK, recursive = TRUE, showWarnings = FALSE)
options(timeout = max(1800, getOption("timeout")))
archivo_log <- file.path(DIR_OUT, "log_descarga_sp.csv")

VARS_SP <- c("SP_NAIH", "SP_ATOPROF", "SP_QTD_ATO", "SP_TP_ATO")

leer_sp <- function(ruta) {
  tmp <- tempfile(fileext = ".dbc")
  on.exit(unlink(tmp))
  utils::download.file(paste0(URL_ESPEJO, "/", ruta), tmp, mode = "wb", quiet = TRUE)
  # Lee solo las columnas necesarias (mucho menos memoria); si el nombre de
  # alguna columna no coincide, lee todo y se queda con las que existan.
  x <- tryCatch(microdatasus::read_dbc(tmp, vars = VARS_SP),
                error = function(e) microdatasus::read_dbc(tmp))
  setDT(x)
  x[, intersect(VARS_SP, names(x)), with = FALSE]
}

procesar <- function(uf, anio, mes, intentos = 3) {
  destino <- file.path(DIR_SP, sprintf("SP_%s_%d%02d.rds", uf, anio, mes))
  rd      <- file.path(DIR_RAW, sprintf("RD_%s_%d%02d.rds", uf, anio, mes))
  if (file.exists(destino) || !file.exists(rd)) return(invisible(FALSE))

  candado <- file.path(DIR_LOCK, basename(destino))
  if (!dir.create(candado, showWarnings = FALSE)) return(invisible(FALSE))  # otro proceso lo tiene
  on.exit(unlink(candado, recursive = TRUE))

  aih_s82 <- unique(readRDS(rd)$N_AIH)
  ruta <- sprintf("SIHSUS/200801_/Dados/SP%s%02d%02d.dbc", uf, anio %% 100, mes)

  x <- NULL; t0 <- Sys.time()
  for (k in seq_len(intentos)) {
    x <- tryCatch(leer_sp(ruta), error = function(e) {
      message(sprintf("  [SP %s %d-%02d] intento %d falló: %s", uf, anio, mes, k,
                      conditionMessage(e))); NULL })
    if (!is.null(x)) break
    Sys.sleep(5 * k)
  }
  if (is.null(x)) {
    fwrite(data.table(uf = uf, anio = anio, mes = mes, n_total = NA, n_s82 = NA,
                      estado = "ERROR", fecha = format(Sys.time())),
           archivo_log, append = file.exists(archivo_log))
    return(invisible(FALSE))
  }

  n_total <- nrow(x)
  x <- x[trimws(SP_NAIH) %in% aih_s82]
  saveRDS(x, destino, compress = "xz")
  fwrite(data.table(uf = uf, anio = anio, mes = mes, n_total = n_total, n_s82 = nrow(x),
                    estado = "OK", fecha = format(Sys.time())),
         archivo_log, append = file.exists(archivo_log))
  message(sprintf("[SP %s %d-%02d] %s filas, %s de AIH S82 (%.0f s)", uf, anio, mes,
                  format(n_total, big.mark = "."), nrow(x),
                  as.numeric(difftime(Sys.time(), t0, units = "secs"))))
  rm(x); gc(verbose = FALSE)
  invisible(TRUE)
}

# Orden aleatorio: así varios procesos en paralelo no compiten por el mismo archivo
plan <- CJ(anio = ANIOS, mes = MESES, uf = UFS)
plan <- plan[sample(.N)]
for (i in seq_len(nrow(plan))) procesar(plan$uf[i], plan$anio[i], plan$mes[i])

esperados <- sprintf("SP_%s_%d%02d.rds", plan$uf, plan$anio, plan$mes)
faltan <- setdiff(esperados, list.files(DIR_SP, pattern = "^SP_.*\\.rds$"))
if (length(faltan) == 0) {
  message("SIH-SP completo: 648 archivos.")
} else {
  message("Faltan ", length(faltan), " archivos SP (o su RD aún no se ha descargado). ",
          "Vuelva a ejecutar el script cuando termine la descarga del RD.")
}
