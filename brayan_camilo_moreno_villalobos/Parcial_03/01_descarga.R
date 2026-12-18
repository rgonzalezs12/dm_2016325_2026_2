# ==============================================================================
# 01_descarga.R
# Descarga iterativa e incremental de microdatos SIH-RD (DATASUS) para los
# 27 estados (UF) de Brasil y los 24 meses de 2024 y 2025.
#
# - Filtra inmediatamente por diagnóstico principal (DIAG_PRINC) CIE-10 N20–N23
#   (Urolitiasis) para evitar acumular datos crudos en memoria RAM.
# - Guarda chunks filtrados y el consolidado final en `data_filtrada/`
#   (carpeta excluida en `.gitignore`).
# - Registra un log detallado y verifica si faltó algún estado o mes.
# ==============================================================================

suppressPackageStartupMessages({
  if (!requireNamespace("microdatasus", quietly = TRUE)) {
    stop(
      "El paquete 'microdatasus' no está instalado. ",
      "Instálalo con: remotes::install_github('rfsaldanha/microdatasus')",
      call. = FALSE
    )
  }
  if (!requireNamespace("dplyr", quietly = TRUE)) {
    stop(
      "El paquete 'dplyr' no está instalado. Instálalo con: install.packages('dplyr')",
      call. = FALSE
    )
  }
})

# ------------------------------------------------------------------------------
# Configuración general
# ------------------------------------------------------------------------------
ANIOS <- 2024:2025
MESES <- 1:12
UFS <- c(
  "AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
  "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
  "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"
)

PATRON_DIAG_UROLITIASIS <- "^N2[0-3]"
MAX_INTENTOS <- 3L
TIMEOUT_SEG <- 600L
PAUSA_BASE_SEG <- 5L
FORZAR_REDESCARGA <- FALSE

options(timeout = max(getOption("timeout", 60), TIMEOUT_SEG))

# ------------------------------------------------------------------------------
# Funciones auxiliares
# ------------------------------------------------------------------------------

#' Detecta la propia carpeta taller_3/ buscando taller_3.qmd (--file=, '.', './taller_3')
detectar_dir_taller <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  idx_file <- grep("^--file=", args)
  if (length(idx_file) > 0) {
    ruta_script <- sub("^--file=", "", args[idx_file[1]])
    dir_script <- dirname(normalizePath(ruta_script, winslash = "/", mustWork = FALSE))
    if (file.exists(file.path(dir_script, "taller_3.qmd"))) {
      return(normalizePath(dir_script, winslash = "/", mustWork = TRUE))
    }
  }
  for (cand in c(".", "taller_3")) {
    if (file.exists(file.path(cand, "taller_3.qmd"))) {
      return(normalizePath(cand, winslash = "/", mustWork = TRUE))
    }
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

#' Resuelve data_filtrada/ priorizando taller_3/data_filtrada y luego ../data_filtrada
resolver_dir_datos <- function(dir_taller) {
  cand_interno <- file.path(dir_taller, "data_filtrada")
  cand_padre   <- file.path(dirname(dir_taller), "data_filtrada")
  if (dir.exists(cand_interno)) return(cand_interno)
  if (dir.exists(cand_padre))   return(cand_padre)
  cand_interno
}

#' Resuelve diccionario_sih_rd.csv priorizando taller_3/ y como respaldo ..
resolver_ruta_diccionario <- function(dir_taller) {
  cand_interno <- file.path(dir_taller, "diccionario_sih_rd.csv")
  if (file.exists(cand_interno)) return(cand_interno)
  cand_padre <- file.path(dirname(dir_taller), "diccionario_sih_rd.csv")
  if (file.exists(cand_padre)) return(cand_padre)
  cand_interno
}

#' Lee diccionario_sih_rd.csv para identificar variables numéricas
obtener_vars_numericas <- function(ruta_diccionario) {
  if (!file.exists(ruta_diccionario)) {
    warning("No se encontró diccionario_sih_rd.csv; se usará detección por defecto.")
    return(character(0))
  }
  dicc <- utils::read.csv(
    ruta_diccionario,
    stringsAsFactors = FALSE,
    fileEncoding = "UTF-8"
  )
  trimws(dicc$variable[dicc$tipo == "Numérico"])
}

#' Armoniza los tipos de columna entre meses/UF (p. ej. FONTE_ORC desde 2025-03)
armonizar_tipos <- function(df, vars_numericas) {
  if (ncol(df) == 0) return(df)
  for (col in names(df)) {
    if (col %in% vars_numericas) {
      df[[col]] <- suppressWarnings(as.numeric(trimws(as.character(df[[col]]))))
    } else {
      df[[col]] <- as.character(df[[col]])
    }
  }
  df
}

#' Descarga un único (uf, anio, mes) con reintentos ante fallos de red/FTP
descargar_con_reintentos <- function(uf, anio, mes, max_intentos, timeout_seg, pausa_base) {
  ultimo_error <- NULL
  for (intento in seq_len(max_intentos)) {
    res <- tryCatch(
      {
        df <- microdatasus::fetch_datasus(
          year_start = anio,
          month_start = mes,
          year_end = anio,
          month_end = mes,
          uf = uf,
          information_system = "SIH-RD",
          vars = NULL,
          stop_on_error = TRUE,
          timeout = timeout_seg,
          quiet = TRUE
        )
        list(ok = TRUE, data = df, intentos = intento, error = NA_character_)
      },
      error = function(e) {
        list(ok = FALSE, data = NULL, intentos = intento, error = conditionMessage(e))
      }
    )

    if (isTRUE(res$ok)) {
      return(res)
    }

    ultimo_error <- res$error
    if (intento < max_intentos) {
      Sys.sleep(pausa_base * intento)
    }
  }

  list(ok = FALSE, data = NULL, intentos = max_intentos, error = ultimo_error)
}

#' Filtra inmediatamente por DIAG_PRINC en N20-N23 y libera memoria cruda
filtrar_urolitiasis <- function(df_raw, patron = PATRON_DIAG_UROLITIASIS) {
  if (is.null(df_raw) || !is.data.frame(df_raw) || nrow(df_raw) == 0) {
    return(list(n_raw = 0L, data = NULL))
  }
  if (!"DIAG_PRINC" %in% names(df_raw)) {
    stop("La columna 'DIAG_PRINC' no existe en el archivo descargado.", call. = FALSE)
  }

  n_raw <- nrow(df_raw)
  diag_limpio <- toupper(trimws(as.character(df_raw$DIAG_PRINC)))
  idx <- !is.na(diag_limpio) & grepl(patron, diag_limpio)
  df_filtrado <- df_raw[idx, , drop = FALSE]
  rownames(df_filtrado) <- NULL

  list(n_raw = as.integer(n_raw), data = df_filtrado)
}

#' Procesa un único (uf, anio, mes): descarga, filtra, guarda chunk y retorna log
procesar_unidad <- function(uf, anio, mes, dir_chunks, vars_numericas, log_previo) {
  t_inicio <- Sys.time()
  periodo <- sprintf("%04d-%02d", anio, mes)
  nombre_chunk <- sprintf("sih_rd_%s_%04d_%02d.rds", uf, anio, mes)
  ruta_chunk <- file.path(dir_chunks, nombre_chunk)

  crear_registro <- function(estado, n_raw, n_filtradas, intentos, mensaje) {
    dur <- round(as.numeric(difftime(Sys.time(), t_inicio, units = "secs")), 2)
    data.frame(
      uf = uf,
      anio = as.integer(anio),
      mes = as.integer(mes),
      periodo = periodo,
      estado_descarga = estado,
      n_raw = as.integer(n_raw),
      n_filtradas = as.integer(n_filtradas),
      archivo_chunk = ifelse(file.exists(ruta_chunk), nombre_chunk, NA_character_),
      duracion_seg = dur,
      intentos = as.integer(intentos),
      mensaje = mensaje,
      timestamp = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      stringsAsFactors = FALSE
    )
  }

  # Reanudar sin volver a descargar si el chunk filtrado ya existe y es válido
  if (!FORZAR_REDESCARGA && file.exists(ruta_chunk) && file.info(ruta_chunk)$size > 0) {
    lectura_previa <- tryCatch(readRDS(ruta_chunk), error = function(e) NULL)
    if (is.data.frame(lectura_previa)) {
      n_filt <- nrow(lectura_previa)
      n_raw_prev <- NA_integer_
      if (!is.null(log_previo)) {
        idx_prev <- which(log_previo$uf == uf & log_previo$anio == anio & log_previo$mes == mes)
        if (length(idx_prev) > 0) {
          n_raw_prev <- log_previo$n_raw[idx_prev[1]]
        }
      }
      rm(lectura_previa)
      return(crear_registro("SKIP_EXISTENTE", n_raw_prev, n_filt, 0L, "Chunk existente reutilizado"))
    }
  }

  res_dl <- descargar_con_reintentos(
    uf = uf,
    anio = anio,
    mes = mes,
    max_intentos = MAX_INTENTOS,
    timeout_seg = TIMEOUT_SEG,
    pausa_base = PAUSA_BASE_SEG
  )

  if (!isTRUE(res_dl$ok)) {
    return(crear_registro("ERROR", NA_integer_, NA_integer_, res_dl$intentos, res_dl$error))
  }

  n_intentos <- res_dl$intentos

  if (is.null(res_dl$data) || !is.data.frame(res_dl$data) || nrow(res_dl$data) == 0) {
    rm(res_dl)
    invisible(gc(verbose = FALSE))
    return(crear_registro("VACIO", 0L, 0L, n_intentos, "DATASUS devolvió 0 registros crudos"))
  }

  res_filt <- tryCatch(
    filtrar_urolitiasis(res_dl$data),
    error = function(e) e
  )

  # Liberar inmediatamente los datos crudos de la RAM
  rm(res_dl)
  invisible(gc(verbose = FALSE))

  if (inherits(res_filt, "error")) {
    return(crear_registro("ERROR", NA_integer_, NA_integer_, n_intentos, conditionMessage(res_filt)))
  }

  df_limpio <- armonizar_tipos(res_filt$data, vars_numericas)
  n_raw <- res_filt$n_raw
  n_filt <- nrow(df_limpio)
  rm(res_filt)

  saveRDS(df_limpio, file = ruta_chunk, compress = "gzip")
  rm(df_limpio)
  invisible(gc(verbose = FALSE))

  crear_registro("OK", n_raw, n_filt, n_intentos, "Descarga y filtrado exitosos")
}

#' Genera reporte de verificación de completitud (27 UFs x 24 meses)
verificar_completitud <- function(log_df, ruta_consolidado, ruta_reporte) {
  esperados <- expand.grid(
    uf = UFS,
    anio = ANIOS,
    mes = MESES,
    stringsAsFactors = FALSE
  )
  esperados$periodo <- sprintf("%04d-%02d", esperados$anio, esperados$mes)

  audit <- merge(
    esperados,
    log_df,
    by = c("uf", "anio", "mes", "periodo"),
    all.x = TRUE
  )
  audit <- audit[order(audit$anio, audit$mes, audit$uf), ]

  estados_ok <- c("OK", "SKIP_EXISTENTE")
  completados <- audit[audit$estado_descarga %in% estados_ok, ]
  vacios <- audit[audit$estado_descarga == "VACIO", ]
  fallidos <- audit[is.na(audit$estado_descarga) | audit$estado_descarga == "ERROR", ]

  resumen_uf <- aggregate(
    estado_descarga ~ uf,
    data = audit,
    FUN = function(x) sum(x %in% estados_ok)
  )
  names(resumen_uf)[2] <- "meses_ok"
  ufs_incompletas <- resumen_uf[resumen_uf$meses_ok < length(ANIOS) * length(MESES), ]

  resumen_periodo <- aggregate(
    estado_descarga ~ periodo,
    data = audit,
    FUN = function(x) sum(x %in% estados_ok)
  )
  names(resumen_periodo)[2] <- "ufs_ok"
  periodos_incompletos <- resumen_periodo[resumen_periodo$ufs_ok < length(UFS), ]

  tam_mb <- if (file.exists(ruta_consolidado)) {
    round(file.info(ruta_consolidado)$size / (1024^2), 2)
  } else {
    NA_real_
  }

  lineas <- c(
    "======================================================================",
    "VERIFICACIÓN DE COMPLETITUD - DESCARGA SIH-RD (N20-N23) 2024-2025",
    sprintf("Fecha/hora: %s", format(Sys.time(), "%Y-%m-%d %H:%M:%S")),
    "======================================================================",
    sprintf("Combinaciones esperadas (27 UFs x 24 meses): %d", nrow(esperados)),
    sprintf("Completadas (OK / SKIP_EXISTENTE):          %d", nrow(completados)),
    sprintf("Sin datos crudos en DATASUS (VACIO):        %d", nrow(vacios)),
    sprintf("Con error o faltantes:                      %d", nrow(fallidos)),
    sprintf("Total registros crudos procesados:          %s",
            format(sum(completados$n_raw, na.rm = TRUE), big.mark = ",")),
    sprintf("Total internaciones filtradas (N20-N23):    %s",
            format(sum(completados$n_filtradas, na.rm = TRUE), big.mark = ",")),
    sprintf("Archivo consolidado: %s (%s)", ruta_consolidado,
            ifelse(is.na(tam_mb), "no generado", sprintf("%.2f MB", tam_mb))),
    ""
  )

  if (nrow(fallidos) == 0 && nrow(vacios) == 0) {
    lineas <- c(lineas, "RESULTADO: DESCARGA COMPLETA SIN FALTANTES (648/648).")
  } else {
    lineas <- c(lineas, "ATENCIÓN: Existen combinaciones vacías o con error:")
    if (nrow(fallidos) > 0) {
      lineas <- c(lineas, "", "--- Combinaciones con ERROR / FALTANTES ---")
      for (i in seq_len(nrow(fallidos))) {
        lineas <- c(lineas, sprintf(
          "  - %s %s | msg: %s",
          fallidos$uf[i], fallidos$periodo[i], fallidos$mensaje[i]
        ))
      }
    }
    if (nrow(vacios) > 0) {
      lineas <- c(lineas, "", "--- Combinaciones VACIAS en DATASUS ---")
      for (i in seq_len(nrow(vacios))) {
        lineas <- c(lineas, sprintf("  - %s %s", vacios$uf[i], vacios$periodo[i]))
      }
    }
    if (nrow(ufs_incompletas) > 0) {
      lineas <- c(lineas, "", "--- UFs con menos de 24 meses completos ---")
      for (i in seq_len(nrow(ufs_incompletas))) {
        lineas <- c(lineas, sprintf("  - %s: %d/24 meses", ufs_incompletas$uf[i], ufs_incompletas$meses_ok[i]))
      }
    }
    if (nrow(periodos_incompletos) > 0) {
      lineas <- c(lineas, "", "--- Periodos con menos de 27 UFs completas ---")
      for (i in seq_len(nrow(periodos_incompletos))) {
        lineas <- c(lineas, sprintf("  - %s: %d/27 UFs", periodos_incompletos$periodo[i], periodos_incompletos$ufs_ok[i]))
      }
    }
  }

  writeLines(lineas, con = ruta_reporte, useBytes = FALSE)
  cat(paste(lineas, collapse = "\n"), "\n")
}

# ------------------------------------------------------------------------------
# Ejecución principal
# ------------------------------------------------------------------------------
main <- function() {
  dir_taller <- detectar_dir_taller()
  dir_filtrada <- resolver_dir_datos(dir_taller)
  dir_chunks <- file.path(dir_filtrada, "chunks")
  dir_resultados <- file.path(dir_taller, "resultados")
  dir.create(dir_chunks, recursive = TRUE, showWarnings = FALSE)
  dir.create(dir_resultados, recursive = TRUE, showWarnings = FALSE)

  ruta_diccionario <- resolver_ruta_diccionario(dir_taller)
  ruta_log <- file.path(dir_filtrada, "log_descarga_sih_rd.csv")
  ruta_reporte <- file.path(dir_filtrada, "verificacion_completitud.txt")
  ruta_reporte_res <- file.path(dir_resultados, "verificacion_completitud.txt")
  ruta_consolidado <- file.path(dir_filtrada, "sih_rd_urolitiasis_2024_2025.rds")

  vars_numericas <- obtener_vars_numericas(ruta_diccionario)

  log_previo <- if (file.exists(ruta_log)) {
    tryCatch(utils::read.csv(ruta_log, stringsAsFactors = FALSE), error = function(e) NULL)
  } else {
    NULL
  }

  grilla <- expand.grid(
    uf = UFS,
    mes = MESES,
    anio = ANIOS,
    stringsAsFactors = FALSE
  )
  grilla <- grilla[order(grilla$anio, grilla$mes, grilla$uf), ]
  total_tareas <- nrow(grilla)

  message(sprintf(
    "Iniciando descarga SIH-RD (%d combinaciones UF x mes) -> %s",
    total_tareas, dir_filtrada
  ))

  registros_log <- vector("list", total_tareas)

  for (i in seq_len(total_tareas)) {
    uf_i <- grilla$uf[i]
    anio_i <- grilla$anio[i]
    mes_i <- grilla$mes[i]

    reg <- procesar_unidad(
      uf = uf_i,
      anio = anio_i,
      mes = mes_i,
      dir_chunks = dir_chunks,
      vars_numericas = vars_numericas,
      log_previo = log_previo
    )
    registros_log[[i]] <- reg

    message(sprintf(
      "[%03d/%03d] %s %04d-%02d | %-14s | raw=%s | N20-N23=%s | %.1fs",
      i, total_tareas, uf_i, anio_i, mes_i,
      reg$estado_descarga,
      ifelse(is.na(reg$n_raw), "NA", reg$n_raw),
      ifelse(is.na(reg$n_filtradas), "NA", reg$n_filtradas),
      reg$duracion_seg
    ))

    # Guardar log de forma progresiva cada 10 iteraciones (y al final)
    if (i %% 10 == 0 || i == total_tareas) {
      log_parcial <- dplyr::bind_rows(registros_log[seq_len(i)])
      utils::write.csv(log_parcial, file = ruta_log, row.names = FALSE, fileEncoding = "UTF-8")
    }
  }

  log_final <- dplyr::bind_rows(registros_log)
  utils::write.csv(log_final, file = ruta_log, row.names = FALSE, fileEncoding = "UTF-8")

  # Consolidar únicamente los chunks filtrados con >= 1 fila
  chunks_validos <- log_final[
    log_final$estado_descarga %in% c("OK", "SKIP_EXISTENTE") &
      !is.na(log_final$n_filtradas) &
      log_final$n_filtradas > 0 &
      !is.na(log_final$archivo_chunk),
  ]

  if (nrow(chunks_validos) > 0) {
    message(sprintf("Consolidando %d chunks filtrados...", nrow(chunks_validos)))
    lista_chunks <- lapply(file.path(dir_chunks, chunks_validos$archivo_chunk), function(f) {
      armonizar_tipos(readRDS(f), vars_numericas)
    })
    df_consolidado <- dplyr::bind_rows(lista_chunks)
    rm(lista_chunks)
    invisible(gc(verbose = FALSE))

    saveRDS(df_consolidado, file = ruta_consolidado, compress = "gzip")
    rm(df_consolidado)
    invisible(gc(verbose = FALSE))
  } else {
    warning("No se encontraron chunks filtrados válidos para consolidar.")
  }

  verificar_completitud(log_final, ruta_consolidado, ruta_reporte)
  file.copy(ruta_reporte, ruta_reporte_res, overwrite = TRUE)
}

if (sys.nframe() == 0) {
  main()
}
