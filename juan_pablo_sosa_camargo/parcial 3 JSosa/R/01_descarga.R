# =============================================================================
# 01_descarga.R — Descarga reproducible del SIH-RD (DATASUS) para Dengue
# -----------------------------------------------------------------------------
# Población: internaciones con diagnóstico principal CIE-10 A90 (dengue
# clásico) o A91 (dengue hemorrágico), 27 UF, competencias 2024-01 a 2025-12.
# Se guardan también los registros A97 (codificación de dengue de la CIE-10
# revisión 2016+ / clasificación OMS 2009) por si aparecen, para documentarlo.
#
# Estrategia para datos que no caben en memoria/disco:
#   - Se descarga UN archivo (UF x mes) a la vez con microdatasus::fetch_datasus
#   - Se filtra de inmediato por DIAG_PRINC y se guarda solo el subconjunto
#     (data/dengue_raw/RDuuaamm.rds). El .dbc temporal se elimina.
#   - Se registra en data/log_descarga.csv el total de filas del archivo y las
#     de dengue, lo que permite verificar la completitud 27 UF x 24 meses.
#   - El script es reanudable: si el .rds ya existe, el archivo se omite.
#
# Uso:  Rscript R/01_descarga.R            (desde la carpeta parcial 3 JSosa/)
# =============================================================================

suppressPackageStartupMessages({
  library(microdatasus)
  library(data.table)
})

options(timeout = 900)

UFS   <- c("AC","AL","AM","AP","BA","CE","DF","ES","GO","MA","MG","MS","MT",
           "PA","PB","PE","PI","PR","RJ","RN","RO","RR","RS","SC","SE","SP","TO")
ANOS  <- 2024:2025
MESES <- 1:12
CID_DENGUE <- c("A90", "A91", "A97")

dir_raw <- file.path("data", "dengue_raw")
dir.create(dir_raw, recursive = TRUE, showWarnings = FALSE)
log_file <- file.path("data", "log_descarga.csv")

descargar_uno <- function(uf, ano, mes, intentos = 4) {
  for (i in seq_len(intentos)) {
    res <- tryCatch(
      suppressMessages(fetch_datasus(year_start = ano, month_start = mes,
                                     year_end = ano, month_end = mes,
                                     uf = uf, information_system = "SIH-RD",
                                     timeout = 900, quiet = TRUE)),
      error = function(e) e)
    if (!inherits(res, "error") && is.data.frame(res) && nrow(res) > 0) return(res)
    message(sprintf("  intento %d fallido (%s %d-%02d): %s", i, uf, ano, mes,
                    if (inherits(res, "error")) conditionMessage(res) else "vacío"))
    Sys.sleep(10 * i)
  }
  NULL
}

grid <- CJ(ano = ANOS, mes = MESES, uf = UFS)
t0 <- Sys.time()
for (k in seq_len(nrow(grid))) {
  uf <- grid$uf[k]; ano <- grid$ano[k]; mes <- grid$mes[k]
  nombre <- sprintf("RD%s%02d%02d", uf, ano %% 100, mes)
  destino <- file.path(dir_raw, paste0(nombre, ".rds"))
  if (file.exists(destino)) next

  df <- descargar_uno(uf, ano, mes)
  if (is.null(df)) {
    fwrite(data.table(archivo = nombre, uf = uf, ano = ano, mes = mes,
                      n_total = NA_integer_, n_dengue = NA_integer_,
                      estado = "fallido", hora = format(Sys.time())),
           log_file, append = file.exists(log_file))
    next
  }
  setDT(df)
  # todas las columnas como texto, tal como vienen del DBF (se tipan en 02_)
  df[, names(df) := lapply(.SD, as.character)]
  dengue <- df[substr(DIAG_PRINC, 1, 3) %in% CID_DENGUE]
  dengue[, ARCHIVO := nombre]
  saveRDS(dengue, destino, compress = "xz")

  fwrite(data.table(archivo = nombre, uf = uf, ano = ano, mes = mes,
                    n_total = nrow(df), n_dengue = nrow(dengue),
                    estado = "ok", hora = format(Sys.time())),
         log_file, append = file.exists(log_file))
  cat(sprintf("[%3d/%d] %s  total=%7d  dengue=%6d  (%.1f min)\n", k, nrow(grid),
              nombre, nrow(df), nrow(dengue),
              as.numeric(difftime(Sys.time(), t0, units = "mins"))))
  rm(df, dengue); invisible(gc(verbose = FALSE))
  unlink(list.files(tempdir(), pattern = "\\.(dbc|DBC|dbf)$", full.names = TRUE))
}

# Consolidación ---------------------------------------------------------------
archivos <- list.files(dir_raw, pattern = "\\.rds$", full.names = TRUE)
dengue_all <- rbindlist(lapply(archivos, readRDS), use.names = TRUE, fill = TRUE)
saveRDS(dengue_all, file.path("data", "dengue_sih_rd_2024_2025.rds"), compress = "xz")

lg <- unique(fread(log_file)[estado == "ok"], by = "archivo")
cat("\nArchivos OK:", nrow(lg), "de", nrow(grid), "\n")
cat("Registros de dengue consolidados:", nrow(dengue_all), "\n")
faltan <- setdiff(sprintf("RD%s%02d%02d", grid$uf, grid$ano %% 100, grid$mes), lg$archivo)
if (length(faltan)) cat("Faltan:", paste(faltan, collapse = ", "), "\n")
