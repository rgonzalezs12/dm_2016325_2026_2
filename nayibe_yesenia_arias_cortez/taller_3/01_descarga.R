# =============================================================================
# 01_descarga.R · Taller 3 · Minería de Datos (2016325)
# Descarga del SIH-RD (AIH reducida) de DATASUS, 27 UF x 24 meses (2024-2025),
# con filtro inmediato de las internaciones por insuficiencia cardíaca (CID I50).
#
# Reglas que cumple (ver CLAUDE.md, "Reglas de descarga"):
#   1. Un archivo (UF-mes) a la vez: se descarga, se filtra I50 y se guarda solo
#      eso en Parquet en data/raw_i50/. El archivo completo no se conserva.
#   2. Cada intento queda en data/log_descarga.csv
#      (uf, ano, mes, filas_totales, filas_i50, estado, fecha, intentos, segundos, mensaje).
#   3. Es reanudable: salta los UF-mes que ya tienen su Parquet y reintenta los que fallan.
#   4. data/ nunca se sube al repositorio (está en .gitignore).
#
# Uso (desde la carpeta taller_3/):
#   Rscript 01_descarga.R                 # todo: 27 UF x 24 meses
#   Rscript 01_descarga.R AC 2024 1       # prueba: un solo archivo (UF, año, mes)
#   Rscript 01_descarga.R AC,RR           # solo esas UF, los 24 meses
#
# Se puede interrumpir (Ctrl+C) y volver a lanzar: retoma donde quedó.
# =============================================================================

suppressPackageStartupMessages({
  library(microdatasus)   # fetch_datasus(): descarga y lee el .dbc de DATASUS
  library(arrow)          # escritura en Parquet
})

# ---- Parámetros -------------------------------------------------------------
UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
         "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
         "SE", "SP", "TO")
ANOS  <- 2024:2025
MESES <- 1:12

CID_PREFIJO   <- "I50"   # en DATASUS el CID viene sin punto: I500, I501, I509
MAX_INTENTOS  <- 3       # intentos por archivo dentro de una misma ejecución
ESPERA_BASE   <- 30      # segundos; la espera crece con cada intento (30, 60, 90)
TIMEOUT_DESC  <- 600     # segundos máximos por descarga (los archivos de SP son grandes)

DIR_DATOS <- "data"
DIR_RAW   <- file.path(DIR_DATOS, "raw_i50")
LOG_CSV   <- file.path(DIR_DATOS, "log_descarga.csv")

dir.create(DIR_RAW, recursive = TRUE, showWarnings = FALSE)
options(timeout = max(TIMEOUT_DESC, getOption("timeout")))

# ---- Argumentos opcionales (modo prueba o subconjunto de UF) ----------------
args <- commandArgs(trailingOnly = TRUE)
if (length(args) >= 1) UFS   <- toupper(strsplit(args[1], ",")[[1]])
if (length(args) >= 2) ANOS  <- as.integer(args[2])
if (length(args) >= 3) MESES <- as.integer(args[3])
stopifnot(all(UFS %in% c("AC","AL","AM","AP","BA","CE","DF","ES","GO","MA","MG",
                         "MS","MT","PA","PB","PE","PI","PR","RJ","RN","RO","RR",
                         "RS","SC","SE","SP","TO")))

# ---- Funciones auxiliares ---------------------------------------------------
ruta_parquet <- function(uf, ano, mes) {
  file.path(DIR_RAW, sprintf("RD_%s_%d_%02d.parquet", uf, ano, mes))
}

registrar <- function(uf, ano, mes, filas_totales, filas_i50, estado,
                      intentos, segundos, mensaje = "") {
  fila <- data.frame(
    uf = uf, ano = ano, mes = mes,
    filas_totales = filas_totales, filas_i50 = filas_i50,
    estado = estado,
    fecha = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    intentos = intentos, segundos = round(segundos, 1),
    mensaje = gsub("[\r\n,]+", " ", mensaje),
    stringsAsFactors = FALSE
  )
  existe <- file.exists(LOG_CSV)
  write.table(fila, LOG_CSV, sep = ",", row.names = FALSE,
              col.names = !existe, append = existe, qmethod = "double")
}

# Descarga UN archivo UF-mes, filtra I50 y escribe el Parquet.
# Devuelve una lista con las filas totales y las filas I50.
procesar_archivo <- function(uf, ano, mes) {
  datos <- fetch_datasus(
    year_start = ano, month_start = mes,
    year_end   = ano, month_end   = mes,
    uf = uf, information_system = "SIH-RD",
    timeout = TIMEOUT_DESC
  )
  if (is.null(datos) || nrow(datos) == 0) {
    stop("fetch_datasus no devolvió datos (¿archivo aún no publicado?)")
  }
  filas_totales <- nrow(datos)

  # Filtro inmediato: solo diagnóstico principal I50.
  diag <- trimws(as.character(datos$DIAG_PRINC))
  i50  <- datos[startsWith(diag, CID_PREFIJO), , drop = FALSE]
  rm(datos); invisible(gc())

  # Todo se guarda como texto para que los 648 Parquet tengan el mismo esquema.
  # La conversión de tipos y la decodificación se hacen en 02_limpieza.
  # Algunos campos de texto libre (p. ej. AUD_JUST) traen bytes que no son UTF-8
  # válido (vienen en latin1) y Parquet/arrow los rechaza ("input string ... is
  # invalid UTF-8"). Solo esos valores se convierten de latin1 a UTF-8; si aun así
  # quedan inválidos, el byte problemático se reemplaza por "?".
  a_utf8 <- function(x) {
    x <- as.character(x)
    malos <- !is.na(x) & !validUTF8(x)
    if (any(malos)) {
      x[malos] <- iconv(x[malos], from = "latin1", to = "UTF-8", sub = "?")
    }
    trimws(x)
  }
  i50[] <- lapply(i50, a_utf8)
  i50$UF_ARCHIVO <- uf   # la UF del archivo de origen

  # Escritura atómica: primero a un temporal y luego se renombra, para que un
  # corte a mitad de escritura no deje un Parquet incompleto que se salte.
  destino <- ruta_parquet(uf, ano, mes)
  tmp <- paste0(destino, ".tmp")
  write_parquet(i50, tmp, compression = "zstd")
  file.rename(tmp, destino)

  list(filas_totales = filas_totales, filas_i50 = nrow(i50))
}

# ---- Bucle principal --------------------------------------------------------
tareas <- expand.grid(mes = MESES, ano = ANOS, uf = UFS, stringsAsFactors = FALSE)
tareas <- tareas[, c("uf", "ano", "mes")]

cat(sprintf("Archivos a revisar: %d\n", nrow(tareas)))
n_ok <- 0; n_salto <- 0; n_fallo <- 0

for (i in seq_len(nrow(tareas))) {
  uf <- tareas$uf[i]; ano <- tareas$ano[i]; mes <- tareas$mes[i]
  etiqueta <- sprintf("[%3d/%d] %s %d-%02d", i, nrow(tareas), uf, ano, mes)

  # Reanudar: si el Parquet ya existe, este UF-mes se terminó en una corrida anterior.
  if (file.exists(ruta_parquet(uf, ano, mes))) {
    n_salto <- n_salto + 1
    next
  }

  inicio <- Sys.time()
  resultado <- NULL; ultimo_error <- ""
  for (intento in seq_len(MAX_INTENTOS)) {
    resultado <- tryCatch(procesar_archivo(uf, ano, mes),
                          error = function(e) { ultimo_error <<- conditionMessage(e); NULL })
    if (!is.null(resultado)) break
    if (intento < MAX_INTENTOS) {
      cat(sprintf("%s intento %d falló: %s. Reintento en %d s\n",
                  etiqueta, intento, ultimo_error, ESPERA_BASE * intento))
      Sys.sleep(ESPERA_BASE * intento)
    }
  }
  segundos <- as.numeric(difftime(Sys.time(), inicio, units = "secs"))

  if (!is.null(resultado)) {
    n_ok <- n_ok + 1
    registrar(uf, ano, mes, resultado$filas_totales, resultado$filas_i50,
              "ok", intento, segundos)
    cat(sprintf("%s ok: %d filas, %d I50 (%.0f s)\n", etiqueta,
                resultado$filas_totales, resultado$filas_i50, segundos))
  } else {
    n_fallo <- n_fallo + 1
    registrar(uf, ano, mes, NA, NA, "error", MAX_INTENTOS, segundos, ultimo_error)
    cat(sprintf("%s ERROR: %s\n", etiqueta, ultimo_error))
  }
}

# ---- Resumen y verificación de completitud ----------------------------------
esperados <- with(expand.grid(mes = 1:12, ano = 2024:2025, uf = sort(unique(c(
  "AC","AL","AM","AP","BA","CE","DF","ES","GO","MA","MG","MS","MT","PA","PB","PE",
  "PI","PR","RJ","RN","RO","RR","RS","SC","SE","SP","TO"))), stringsAsFactors = FALSE),
  ruta_parquet(uf, ano, mes))
faltan <- sum(!file.exists(esperados))

cat("\n---- Resumen de esta corrida ----\n")
cat(sprintf("Descargados ahora: %d · ya existían: %d · con error: %d\n",
            n_ok, n_salto, n_fallo))
cat(sprintf("Completitud global: %d de %d archivos (faltan %d)\n",
            length(esperados) - faltan, length(esperados), faltan))
if (faltan > 0) cat("Vuelva a ejecutar el script para reintentar los que faltan.\n")
