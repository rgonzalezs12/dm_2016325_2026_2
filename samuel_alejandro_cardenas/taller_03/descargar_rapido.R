# Ejecutar desde taller_3. Cada partición verificada se conserva para reanudar.
stopifnot(as.character(packageVersion("microdatasus")) == "3.0.0")
ufs <- strsplit("AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO", " ")[[1]]
rejilla <- expand.grid(uf = ufs, mes = 1:12, anio = 2024:2025)
cid <- toupper(Sys.getenv("CID", "N18"))
stopifnot(grepl("^[A-Z][0-9]{2}$", cid))
carpeta <- file.path("datos", cid)
dir.create(carpeta, recursive = TRUE, showWarnings = FALSE)
carpeta <- normalizePath(carpeta, mustWork = TRUE)
claves <- with(rejilla, sprintf("%s_%d_%02d", uf, anio, mes))
rutas <- file.path(carpeta, paste0(claves, ".csv.gz"))
completas <- function() file.exists(rutas) & file.exists(paste0(rutas, ".n"))

descargar_particion <- function(i, rejilla, claves, rutas, cid) {
  p <- rejilla[i, ]
  clave <- claves[i]
  ruta <- rutas[i]
  tryCatch({
    d <- microdatasus::fetch_datasus(
      year_start = p$anio, year_end = p$anio, month_start = p$mes,
      month_end = p$mes, uf = as.character(p$uf), information_system = "SIH-RD",
      stop_on_error = TRUE
    )
    stopifnot(nrow(d) > 0L, "DIAG_PRINC" %in% names(d))
    n <- nrow(d)
    d <- d[which(substr(trimws(toupper(d$DIAG_PRINC)), 1, 3) == cid), ]
    d$UF_ARCHIVO <- rep(p$uf, nrow(d))
    d$COMPETENCIA <- rep(sprintf("%d-%02d", p$anio, p$mes), nrow(d))
    con <- gzfile(paste0(ruta, ".tmp"), "wt", encoding = "UTF-8")
    tryCatch(write.csv(d, con, row.names = FALSE, na = ""), finally = close(con))
    writeLines(as.character(n), paste0(ruta, ".n"))
    stopifnot(file.rename(paste0(ruta, ".tmp"), ruta))
    paste("OK", clave)
  }, error = function(e) paste("ERROR", clave, conditionMessage(e)))
}

pendientes <- which(!completas())
message(sum(completas()), "/648 listas. Faltan ", length(pendientes), ".")
if (length(pendientes)) {
  grupo <- parallel::makeCluster(min(6L, length(pendientes)))
  tryCatch({
    for (lote in split(pendientes, ceiling(seq_along(pendientes) / 12L))) {
      resultado <- parallel::parLapplyLB(
        grupo, lote, descargar_particion, rejilla, claves, rutas, cid
      )
      message(paste(unlist(resultado), collapse = "\n"))
      message(sum(completas()), "/648 listas.")
    }
  }, finally = parallel::stopCluster(grupo))
}
if (!all(completas())) {
  stop("Cobertura incompleta. Revise las líneas ERROR y vuelva a ejecutar.")
}
