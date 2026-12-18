# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 01: Descarga reproducible de SIH-RD (DATASUS) para Hernia Inguinal (K40)
# Población: 27 UF de Brasil, competencias enero 2024 a diciembre 2025 (24 meses)
# ==============================================================================
# Estrategia de descarga y contingencia FTP:
#   El servidor FTP de DATASUS (ftp.datasus.gov.br:21) solo es accesible desde
#   Brasil y restablece las conexiones externas (Recv failure: Connection was
#   reset). Por ello, el script intenta primero detectar conectividad FTP con
#   microdatasus::fetch_datasus() y, si el FTP rechaza la conexión, conmuta
#   automáticamente al espejo S3 mantenido por Raphael Saldanha, autor de
#   microdatasus (https://rfsaldanha.github.io/data-projects/s3-datasus-ftp-mirror.html),
#   leyendo los archivos .dbc mediante microdatasus:::read_dbc().
#
# Uso desde PowerShell (dentro de taller_3/):
#   Piloto (1 UF, 1 mes):
#     Rscript R/01_descarga.R --piloto --uf SC --anio 2024 --mes 1
#   Descarga completa (27 UF x 24 meses = 648 archivos):
#     Rscript R/01_descarga.R --completo --workers 6
#   Forzar fuente específica (--fuente auto|ftp|mirror):
#     Rscript R/01_descarga.R --completo --fuente mirror --workers 6
#   Solo consolidar parquets ya descargados:
#     Rscript R/01_descarga.R --solo-consolidar
# ==============================================================================

suppressPackageStartupMessages({
  library(microdatasus)
  library(data.table)
  library(arrow)
  library(curl)
  library(parallel)
})

# --- Configuración general ---
set.seed(2026)
options(timeout = 600)

UFS_BRASIL <- c(
  "AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
  "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
  "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"
)

ANIOS <- c(2024L, 2025L)
MESES <- 1L:12L
PREFIJO_CID <- "K40"

URL_ESPEJO_SIH <- "https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com/SIHSUS/200801_/Dados"

DIR_RAW_K40 <- file.path("data", "raw_k40")
DIR_META    <- file.path("data", "meta_conteos")
DIR_RESULT  <- "resultados"
ARCHIVO_LOG <- file.path("data", "descarga_k40.log")
ARCHIVO_CONSOLIDADO <- file.path("data", "k40_2024_2025.parquet")
ARCHIVO_COMPLETITUD <- file.path(DIR_RESULT, "completitud_descarga.csv")

dir.create(DIR_RAW_K40, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_META, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

# --- Utilidades de logging ---
escribir_log <- function(msg, archivo = ARCHIVO_LOG) {
  linea <- sprintf("[%s] %s", format(Sys.time(), "%Y-%m-%d %H:%M:%S"), msg)
  cat(linea, "\n")
  cat(linea, "\n", file = archivo, append = TRUE)
}

# --- Parseo de argumentos CLI ---
args <- commandArgs(trailingOnly = TRUE)
modo_piloto     <- "--piloto" %in% args
solo_consolidar <- "--solo-consolidar" %in% args

obtener_arg <- function(flag, default = NULL) {
  idx <- which(args == flag)
  if (length(idx) == 1 && length(args) >= idx + 1) return(args[idx + 1])
  default
}

n_workers   <- as.integer(obtener_arg("--workers", "1"))
if (is.na(n_workers) || n_workers < 1L) n_workers <- 1L
fuente_arg  <- tolower(obtener_arg("--fuente", "auto"))
uf_piloto   <- toupper(obtener_arg("--uf", "SC"))
anio_piloto <- as.integer(obtener_arg("--anio", "2024"))
mes_piloto  <- as.integer(obtener_arg("--mes", "1"))

# --- Diagnóstico rápido de conectividad al FTP oficial de DATASUS ---
probar_ftp_oficial <- function() {
  ok <- tryCatch({
    h <- curl::new_handle(connecttimeout = 10, timeout = 15, dirlistonly = TRUE)
    con <- curl::curl(
      "ftp://ftp.datasus.gov.br/dissemin/publicos/SIHSUS/200801_/Dados/RDAC2401.dbc",
      handle = h
    )
    open(con, "rb")
    close(con)
    TRUE
  }, error = function(e) {
    escribir_log(sprintf(
      "Diagnóstico FTP DATASUS (ftp.datasus.gov.br): no accesible fuera de Brasil (%s). Se usará el espejo S3 mantenido por Raphael Saldanha, autor de microdatasus (https://rfsaldanha.github.io/data-projects/s3-datasus-ftp-mirror.html) + microdatasus:::read_dbc().",
      conditionMessage(e)
    ))
    FALSE
  })
  ok
}

# --- Descarga de un archivo UF-AAAAMM desde FTP o espejo S3 ---
leer_sih_uf_mes <- function(uf, anio, mes, fuente = "mirror") {
  if (fuente == "ftp") {
    df <- microdatasus::fetch_datasus(
      year_start = anio, month_start = mes,
      year_end = anio, month_end = mes,
      uf = uf, information_system = "SIH-RD",
      stop_on_error = TRUE, quiet = TRUE
    )
    return(df)
  }

  # Espejo S3 mantenido por Raphael Saldanha, autor de microdatasus
  # (https://rfsaldanha.github.io/data-projects/s3-datasus-ftp-mirror.html)
  aa <- sprintf("%02d", anio %% 100L)
  mm <- sprintf("%02d", mes)
  nombre_dbc <- sprintf("RD%s%s%s.dbc", uf, aa, mm)
  url_dbc <- sprintf("%s/%s", URL_ESPEJO_SIH, nombre_dbc)

  tmp_dbc <- tempfile(pattern = paste0("RD", uf, aa, mm, "_"), fileext = ".dbc")
  on.exit(if (file.exists(tmp_dbc)) unlink(tmp_dbc), add = TRUE)

  h <- curl::new_handle(connecttimeout = 30, timeout = 300)
  curl::curl_download(url_dbc, destfile = tmp_dbc, handle = h, quiet = TRUE)

  if (!file.exists(tmp_dbc) || file.info(tmp_dbc)$size < 100L) {
    stop("Archivo .dbc descargado vacío o corrupto: ", nombre_dbc)
  }

  # Lectura oficial del archivo .dbc usando el motor nativo de microdatasus 3.0
  read_dbc_fn <- getFromNamespace("read_dbc", "microdatasus")
  df <- read_dbc_fn(tmp_dbc)
  df
}

# --- Procesamiento completo de un archivo UF-AAAAMM (descarga + filtro + parquet) ---
procesar_uf_mes <- function(uf, anio, mes, fuente = "mirror", max_reintentos = 4L) {
  etiqueta <- sprintf("%s_%04d%02d", uf, anio, mes)
  ruta_parquet <- file.path(DIR_RAW_K40, paste0(etiqueta, ".parquet"))
  ruta_meta    <- file.path(DIR_META, paste0(etiqueta, ".csv"))

  # Reanudable: si ya existe parquet y metadata con estado OK, se omite
  if (file.exists(ruta_parquet) && file.exists(ruta_meta)) {
    meta_existente <- fread(ruta_meta, showProgress = FALSE)
    if (nrow(meta_existente) == 1 && isTRUE(meta_existente$estado == "OK")) {
      return(list(
        uf = uf, anio = anio, mes = mes, etiqueta = etiqueta,
        estado = "OMITIDO_YA_EXISTE",
        n_total = meta_existente$n_total,
        n_k40 = meta_existente$n_k40,
        n_cols = meta_existente$n_cols,
        duracion_seg = 0,
        mensaje = "Archivo previamente descargado"
      ))
    }
  }

  ultimo_error <- ""
  for (intento in seq_len(max_reintentos)) {
    res <- tryCatch({
      t0 <- Sys.time()
      df <- leer_sih_uf_mes(uf, anio, mes, fuente = fuente)

      if (is.null(df) || nrow(df) == 0L) {
        stop("Lectura devolvió NULL o 0 registros")
      }

      n_total <- nrow(df)
      n_cols  <- ncol(df)

      # Filtrado inmediato por prefijo K40 en DIAG_PRINC
      diag_limpio <- trimws(toupper(as.character(df$DIAG_PRINC)))
      idx_k40 <- !is.na(diag_limpio) & startsWith(diag_limpio, PREFIJO_CID)
      df_k40 <- df[idx_k40, , drop = FALSE]
      n_k40 <- nrow(df_k40)

      # Convertir factores a carácter y añadir trazabilidad del archivo fuente
      df_k40 <- as.data.table(df_k40)
      for (col in names(df_k40)) {
        if (is.factor(df_k40[[col]])) {
          set(df_k40, j = col, value = as.character(df_k40[[col]]))
        }
      }
      df_k40[, UF_ARCHIVO := uf]
      df_k40[, ANIO_ARCHIVO := as.integer(anio)]
      df_k40[, MES_ARCHIVO := as.integer(mes)]

      # Escritura atómica en formato Parquet
      ruta_tmp <- paste0(ruta_parquet, ".tmp")
      arrow::write_parquet(df_k40, ruta_tmp, compression = "snappy")
      file.rename(ruta_tmp, ruta_parquet)

      duracion_s <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)

      meta_dt <- data.table(
        uf = uf,
        anio = as.integer(anio),
        mes = as.integer(mes),
        etiqueta = etiqueta,
        estado = "OK",
        fuente = fuente,
        n_total = as.integer(n_total),
        n_k40 = as.integer(n_k40),
        n_cols = as.integer(n_cols),
        duracion_seg = duracion_s,
        fecha_descarga = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
      )
      fwrite(meta_dt, ruta_meta)

      # Liberación explícita de memoria
      rm(df, df_k40, diag_limpio, idx_k40)
      gc(verbose = FALSE)

      list(
        uf = uf, anio = anio, mes = mes, etiqueta = etiqueta,
        estado = "OK", n_total = n_total, n_k40 = n_k40,
        n_cols = n_cols, duracion_seg = duracion_s, mensaje = ""
      )
    }, error = function(e) {
      ultimo_error <<- conditionMessage(e)
      NULL
    })

    if (!is.null(res)) return(res)

    espera <- min(20, 2 * (2^(intento - 1)))
    Sys.sleep(espera)
  }

  meta_err <- data.table(
    uf = uf, anio = as.integer(anio), mes = as.integer(mes),
    etiqueta = etiqueta, estado = "ERROR", fuente = fuente,
    n_total = NA_integer_, n_k40 = NA_integer_, n_cols = NA_integer_,
    duracion_seg = NA_real_,
    fecha_descarga = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  )
  fwrite(meta_err, ruta_meta)

  list(
    uf = uf, anio = anio, mes = mes, etiqueta = etiqueta,
    estado = "ERROR", n_total = NA_integer_, n_k40 = NA_integer_,
    n_cols = NA_integer_, duracion_seg = NA_real_, mensaje = ultimo_error
  )
}

# --- Función de consolidación segura (armonizando tipos entre 2024 y 2025) ---
consolidar_parquets <- function() {
  archivos_meta <- sort(list.files(DIR_META, pattern = "\\.csv$", full.names = TRUE))
  if (length(archivos_meta) > 0) {
    completitud <- rbindlist(lapply(archivos_meta, fread, showProgress = FALSE), fill = TRUE)
    setorder(completitud, uf, anio, mes)
    fwrite(completitud, ARCHIVO_COMPLETITUD)
    escribir_log(sprintf(
      "Tabla de completitud guardada en %s (%d archivos registrados, %d OK, %d ERROR).",
      ARCHIVO_COMPLETITUD, nrow(completitud),
      sum(completitud$estado == "OK", na.rm = TRUE),
      sum(completitud$estado != "OK", na.rm = TRUE)
    ))
  }

  archivos_pq <- sort(list.files(DIR_RAW_K40, pattern = "\\.parquet$", full.names = TRUE))
  if (length(archivos_pq) == 0L) {
    stop("No se encontraron archivos parquet en ", DIR_RAW_K40)
  }

  escribir_log(sprintf("Consolidando %d archivos parquet...", length(archivos_pq)))

  cols_numericas_conocidas <- c(
    "ANO_CMPT", "MES_CMPT", "UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL", "UTI_MES_TO",
    "UTI_INT_IN", "UTI_INT_AN", "UTI_INT_AL", "UTI_INT_TO", "DIAR_ACOM", "QT_DIARIAS",
    "VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
    "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "VAL_TOT", "VAL_UTI",
    "US_TOT", "IDADE", "DIAS_PERM", "MORTE", "TOT_PT_SP", "NUM_FILHOS",
    "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI",
    "ANIO_ARCHIVO", "MES_ARCHIVO"
  )

  lista_dt <- vector("list", length(archivos_pq))
  for (i in seq_along(archivos_pq)) {
    dt <- as.data.table(arrow::read_parquet(archivos_pq[i]))
    for (col in names(dt)) {
      if (col %in% cols_numericas_conocidas) {
        if (!is.numeric(dt[[col]])) {
          set(dt, j = col, value = suppressWarnings(as.numeric(as.character(dt[[col]]))))
        } else if (is.integer(dt[[col]])) {
          set(dt, j = col, value = as.numeric(dt[[col]]))
        }
      } else {
        if (!is.character(dt[[col]])) {
          set(dt, j = col, value = as.character(dt[[col]]))
        }
      }
    }
    lista_dt[[i]] <- dt
  }

  consolidado <- rbindlist(lista_dt, use.names = TRUE, fill = TRUE)
  rm(lista_dt)
  gc(verbose = FALSE)

  arrow::write_parquet(consolidado, ARCHIVO_CONSOLIDADO, compression = "snappy")
  tam_mb <- round(file.info(ARCHIVO_CONSOLIDADO)$size / (1024^2), 2)
  escribir_log(sprintf(
    "Consolidado guardado en %s: %s registros K40, %d columnas, %.2f MB.",
    ARCHIVO_CONSOLIDADO, format(nrow(consolidado), big.mark = ","), ncol(consolidado), tam_mb
  ))

  invisible(consolidado)
}

# --- Ejecución principal ---
if (solo_consolidar) {
  escribir_log("=== Modo SOLO CONSOLIDAR ===")
  consolidar_parquets()
  quit(save = "no", status = 0L)
}

# Determinar fuente efectiva
fuente_efectiva <- fuente_arg
if (fuente_efectiva == "auto") {
  fuente_efectiva <- if (probar_ftp_oficial()) "ftp" else "mirror"
}
escribir_log(sprintf("Fuente seleccionada: %s", fuente_efectiva))

if (modo_piloto) {
  escribir_log(sprintf("=== Modo PILOTO: UF=%s, %04d-%02d ===", uf_piloto, anio_piloto, mes_piloto))
  res <- procesar_uf_mes(uf_piloto, anio_piloto, mes_piloto, fuente = fuente_efectiva)
  escribir_log(sprintf(
    "Resultado piloto %s: estado=%s | total_SIH=%s | K40=%s | cols=%s | tiempo=%.2fs | msg=%s",
    res$etiqueta, res$estado,
    format(res$n_total, big.mark = ","),
    format(res$n_k40, big.mark = ","),
    res$n_cols, ifelse(is.na(res$duracion_seg), 0, res$duracion_seg), res$mensaje
  ))

  if (res$estado %in% c("OK", "OMITIDO_YA_EXISTE")) {
    dt_piloto <- as.data.table(arrow::read_parquet(
      file.path(DIR_RAW_K40, paste0(res$etiqueta, ".parquet"))
    ))
    cat("\n--- Vista rápida del piloto ---\n")
    cat("Dimensiones:", nrow(dt_piloto), "filas x", ncol(dt_piloto), "columnas\n")
    cat("Subcategorías DIAG_PRINC encontradas:\n")
    print(dt_piloto[, .N, by = DIAG_PRINC][order(-N)])
    cat("\nResumen VAL_TOT (R$):\n")
    print(summary(as.numeric(dt_piloto$VAL_TOT)))
    cat("\nPrimeras 15 columnas:", paste(head(names(dt_piloto), 15), collapse = ", "), "\n")
  }
  quit(save = "no", status = 0L)
}

# --- Modo COMPLETO: 27 UF x 24 meses = 648 archivos ---
grilla <- CJ(uf = UFS_BRASIL, anio = ANIOS, mes = MESES)
setorder(grilla, anio, mes, uf)

escribir_log(sprintf(
  "=== INICIO DESCARGA COMPLETA: %d archivos (27 UF x 24 meses) | fuente=%s | workers=%d ===",
  nrow(grilla), fuente_efectiva, n_workers
))

t_inicio <- Sys.time()

if (n_workers == 1L) {
  resultados <- vector("list", nrow(grilla))
  for (i in seq_len(nrow(grilla))) {
    r <- procesar_uf_mes(grilla$uf[i], grilla$anio[i], grilla$mes[i], fuente = fuente_efectiva)
    resultados[[i]] <- r
    if (r$estado != "OMITIDO_YA_EXISTE" || i %% 50 == 0) {
      escribir_log(sprintf(
        "[%03d/%03d] %s | %s | total=%s | K40=%s | %.1fs | %s",
        i, nrow(grilla), r$etiqueta, r$estado,
        ifelse(is.na(r$n_total), "NA", format(r$n_total, big.mark = ",")),
        ifelse(is.na(r$n_k40), "NA", format(r$n_k40, big.mark = ",")),
        ifelse(is.na(r$duracion_seg), 0, r$duracion_seg),
        r$mensaje
      ))
    }
  }
} else {
  n_tareas <- nrow(grilla)
  cl <- makeCluster(n_workers)
  on.exit(stopCluster(cl), add = TRUE)

  clusterEvalQ(cl, {
    suppressPackageStartupMessages({
      library(microdatasus)
      library(data.table)
      library(arrow)
      library(curl)
    })
    options(timeout = 600)
  })
  clusterExport(
    cl,
    c("procesar_uf_mes", "leer_sih_uf_mes", "URL_ESPEJO_SIH",
      "DIR_RAW_K40", "DIR_META", "PREFIJO_CID", "fuente_efectiva"),
    envir = environment()
  )

  # Procesar en lotes de 27 (un mes completo por lote) para reportar avance claro
  tamanio_lote <- 27L
  n_lotes <- ceiling(n_tareas / tamanio_lote)

  for (lote in seq_len(n_lotes)) {
    i1 <- (lote - 1L) * tamanio_lote + 1L
    i2 <- min(lote * tamanio_lote, n_tareas)
    sub_grilla <- grilla[i1:i2]

    filas_lote <- split(sub_grilla, seq_len(nrow(sub_grilla)))
    res_lote <- parLapply(cl, filas_lote, function(fila) {
      procesar_uf_mes(
        fila$uf[1], fila$anio[1], fila$mes[1],
        fuente = fuente_efectiva
      )
    })

    n_ok_lote  <- sum(vapply(res_lote, function(x) x$estado %in% c("OK", "OMITIDO_YA_EXISTE"), logical(1)))
    n_err_lote <- sum(vapply(res_lote, function(x) x$estado == "ERROR", logical(1)))
    k40_lote   <- sum(vapply(res_lote, function(x) ifelse(is.na(x$n_k40), 0L, as.integer(x$n_k40)), integer(1)))
    tot_lote   <- sum(vapply(res_lote, function(x) ifelse(is.na(x$n_total), 0L, as.integer(x$n_total)), integer(1)))

    escribir_log(sprintf(
      "Lote %02d/%02d (%04d-%02d): OK=%d, ERROR=%d | SIH total=%s | K40=%s",
      lote, n_lotes, sub_grilla$anio[1], sub_grilla$mes[1],
      n_ok_lote, n_err_lote,
      format(tot_lote, big.mark = ","),
      format(k40_lote, big.mark = ",")
    ))
  }
}

dur_min <- round(as.numeric(difftime(Sys.time(), t_inicio, units = "mins")), 2)
escribir_log(sprintf("Descarga finalizada en %.2f minutos.", dur_min))

# Consolidar resultados y generar tabla de completitud
consolidar_parquets()

# Resumen final de completitud
comp <- fread(ARCHIVO_COMPLETITUD)
cat("\n=== RESUMEN DE COMPLETITUD (27 UF x 24 MESES) ===\n")
cat("Archivos esperados:", 27L * 24L, "\n")
cat("Archivos OK:       ", sum(comp$estado == "OK"), "\n")
cat("Archivos ERROR:    ", sum(comp$estado != "OK"), "\n")
cat("Total SIH-RD:      ", format(sum(comp$n_total, na.rm = TRUE), big.mark = ","), "\n")
cat("Total K40:         ", format(sum(comp$n_k40, na.rm = TRUE), big.mark = ","), "\n")
if (any(comp$estado != "OK")) {
  cat("Archivos con error:\n")
  print(comp[estado != "OK", .(uf, anio, mes, estado)])
}
