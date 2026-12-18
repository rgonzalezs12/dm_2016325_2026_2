# =============================================================================
# 00_descarga.R · Descarga reproducible SIH-RD (27 UF x 24 meses = 648 archivos)
# Estrategia de memoria: se descarga UF-mes, se FILTRA por CID de inmediato y solo se
# guarda lo filtrado. Es reanudable (salta lo ya descargado) y deja un log de completitud.
# Uso:  source("00_descarga.R"); descargar_sih()
# =============================================================================
source("config.R")

descargar_sih <- function(ufs = CFG3$ufs, anios = CFG3$anios, meses = CFG3$meses, reintentos = 3) {
  if (!requireNamespace("microdatasus", quietly = TRUE))
    stop("Instale microdatasus: remotes::install_github('rfsaldanha/microdatasus')")
  dir.create(CFG3$dir_filtrado, recursive = TRUE, showWarnings = FALSE)
  log <- data.frame()
  for (uf in ufs) for (a in anios) for (m in meses) {
    id  <- sprintf("%s_%d_%02d", uf, a, m)
    arc <- file.path(CFG3$dir_filtrado, paste0(id, ".rds"))
    if (file.exists(arc)) { message("[ok previo] ", id); next }
    res <- list(id = id, uf = uf, anio = a, mes = m, n_total = NA, n_filtrado = NA, estado = "fallido", detalle = NA)
    for (i in seq_len(reintentos)) {
      r <- tryCatch({
        d <- microdatasus::fetch_datasus(year_start = a, month_start = m, year_end = a, month_end = m,
                                         uf = uf, information_system = CFG3$sistema)
        res$n_total <- nrow(d)
        d <- d[substr(d$DIAG_PRINC, 1, 3) %in% CFG3$cids_3car, , drop = FALSE]
        res$n_filtrado <- nrow(d)
        saveRDS(d, arc, compress = "xz")
        res$estado <- "completo"; TRUE
      }, error = function(e) { res$detalle <<- conditionMessage(e); FALSE })
      if (isTRUE(r)) break
      Sys.sleep(5 * i)
    }
    message(sprintf("[%s] %s | total=%s filtrado=%s", res$estado, id, res$n_total, res$n_filtrado))
    log <- rbind(log, as.data.frame(res))
    write.table(log[nrow(log), ], CFG3$log_descarga, sep = ",", row.names = FALSE,
                col.names = !file.exists(CFG3$log_descarga), append = file.exists(CFG3$log_descarga))
    rm(d); gc(verbose = FALSE)
  }
  invisible(log)
}

# Verificación de completitud (27 UF x 24 meses)
verificar_descarga <- function() {
  esperados <- as.vector(outer(CFG3$ufs, as.vector(outer(CFG3$anios, CFG3$meses, function(a, m) sprintf("%d_%02d", a, m))),
                               paste, sep = "_"))
  hay <- sub("\\.rds$", "", list.files(CFG3$dir_filtrado, pattern = "\\.rds$"))
  cat("Esperados:", length(esperados), "| presentes:", length(hay), "\n")
  faltan <- setdiff(esperados, hay); if (length(faltan)) { cat("Faltan:\n"); print(faltan) }
  invisible(faltan)
}
# --- Descarga de CNES (Leitos y Establecimientos) ---
descargar_cnes <- function(anio = 2025, mes = 1, reintentos = 3) {
  if (!requireNamespace("read.dbc", quietly = TRUE)) {
    stop("Instale read.dbc primero: remotes::install_github('danicat/read.dbc')")
  }
  dir_cnes <- file.path(CFG3$dir_datos, "cnes")
  dir.create(dir_cnes, recursive = TRUE, showWarnings = FALSE)
  
  yyyymm <- sprintf("%d%02d", anio, mes)
  archivo_zip <- sprintf("BASE_DE_DADOS_CNES_%s.ZIP", yyyymm)
  url_zip <- sprintf("ftp://ftp.datasus.gov.br/cnes/%s", archivo_zip)
  
  # Archivos .csv que nos interesan dentro del ZIP
  archivos_interes <- c(
    estabelecimento = sprintf("tbEstabelecimento%s.csv", yyyymm),
    leito           = sprintf("tbLeito%s.csv", yyyymm)
  )
  
  # Comprobar si ya tenemos los .rds procesados para evitar re-descargas
  rds_objetivo <- file.path(dir_cnes, sprintf("%s_%s.rds", names(archivos_interes), yyyymm))
  if (all(file.exists(rds_objetivo))) {
    message("[ok previo] Archivos CNES ya existen para ", yyyymm)
    return(invisible(TRUE))
  }
  
  zip_local <- file.path(dir_cnes, archivo_zip)
  ok <- FALSE
  for (r in seq_len(reintentos)) {
    tryCatch({
      message(sprintf("Descargando %s ...", url_zip))
      # Usar modo binario para FTP
      download.file(url_zip, zip_local, mode = "wb", quiet = TRUE)
      
      # Extraer solo los CSV que nos interesan del ZIP
      for (i in seq_along(archivos_interes)) {
        nm <- names(archivos_interes)[i]
        csv_name <- archivos_interes[i]
        # unzip busca el archivo dentro del zip y lo extrae
        extracted <- unzip(zip_local, files = csv_name, exdir = dir_cnes, overwrite = TRUE)
        if (length(extracted) == 0 || !file.exists(extracted[1])) {
          stop(sprintf("No se encontró %s dentro del ZIP", csv_name))
        }
        # Leer el CSV y guardarlo como .rds (mucho más rápido de cargar después)
        d <- read.csv(extracted[1], sep = ";", stringsAsFactors = FALSE, encoding = "UTF-8")
        saveRDS(d, rds_objetivo[i], compress = "xz")
        message(sprintf("[completo] %s | filas=%d", basename(rds_objetivo[i]), nrow(d)))
        unlink(extracted[1]) # Limpiar el csv temporal
      }
      unlink(zip_local) # Limpiar el zip
      ok <- TRUE
      break
    }, error = function(e) {
      message(sprintf("  [reintento %d/%d] %s", r, reintentos, conditionMessage(e)))
      Sys.sleep(3)
    })
  }
  if (!ok) warning("No se pudo descargar o procesar el archivo CNES para ", yyyymm)
  invisible(ok)
}