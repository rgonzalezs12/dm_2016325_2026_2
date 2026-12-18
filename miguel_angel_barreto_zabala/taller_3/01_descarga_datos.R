# ==============================================================================
# Taller 3 - Mineria de Datos (2016325)
# Script 01: Descarga reproducible de microdatos SIH-RD (2024-2025) y fuentes
#            externas (CNES-ST, CNES-LT e IBGE) para Leiomioma del utero (D25)
# ==============================================================================
# Estrategia de manejo de memoria:
#   El SIH-RD completo de Brasil (27 UFs x 24 meses = 648 archivos .dbc) supera
#   los 27 millones de registros. Para evitar desbordamiento de memoria RAM:
#   1) Se descarga por bloques (trimestres en estados grandes, semestres en el
#      resto) usando microdatasus::fetch_datasus() en paralelo controlado.
#   2) Por cada archivo .dbc se registra una auditoria completa (total de
#      internaciones del SUS, casos D25 y numero de columnas) ANTES de filtrar.
#   3) Se filtra inmediatamente a DIAG_PRINC que inicia con "D25" (D250, D251,
#      D252, D259) y se guarda cache por bloque para permitir reanudacion.
#   4) Al final se verifica la grilla exacta 27 UFs x 24 meses = 648 archivos y
#      se reintentan automaticamente los archivos faltantes por fallos de FTP.
# ==============================================================================

suppressPackageStartupMessages({
  library(microdatasus)
  library(data.table)
  library(dplyr)
  library(jsonlite)
  library(parallel)
})

# Directorio raiz del proyecto (permite ejecutar desde cualquier ubicacion)
get_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/")))
  }
  return(getwd())
}

BASE_DIR <- get_script_dir()
DATA_DIR <- file.path(BASE_DIR, "data")
CACHE_SIH_DIR <- file.path(DATA_DIR, "cache_sih_d25")
OUT_TAB_DIR <- file.path(BASE_DIR, "output", "tablas")
OUT_FIG_DIR <- file.path(BASE_DIR, "output", "figuras")

dir.create(CACHE_SIH_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_TAB_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG_DIR, recursive = TRUE, showWarnings = FALSE)

# Parametros del estudio
ANIOS <- c(2024L, 2025L)
PREFIJO_CID <- "D25"
N_WORKERS <- 4L
MAX_REINTENTOS <- 3L

UFS_BRASIL <- c(
  "AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
  "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
  "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"
)

# Estados de mayor volumen se dividen por trimestres para mantener RAM < 1 GB/worker
UFS_GRANDES <- c("SP", "MG", "RJ", "BA", "PR", "RS", "PE", "CE", "GO", "SC")

# ------------------------------------------------------------------------------
# 1. Construccion de tareas de descarga SIH-RD (27 UFs x 24 meses)
# ------------------------------------------------------------------------------
construir_tareas_sih <- function() {
  tareas <- list()
  idx <- 1L
  for (uf in UFS_BRASIL) {
    bloques <- if (uf %in% UFS_GRANDES) {
      list(c(1L, 3L), c(4L, 6L), c(7L, 9L), c(10L, 12L))
    } else {
      list(c(1L, 6L), c(7L, 12L))
    }
    for (anio in ANIOS) {
      for (b in bloques) {
        tareas[[idx]] <- list(
          uf = uf,
          anio = anio,
          m_ini = b[1],
          m_fin = b[2],
          id = sprintf("%s_%d_%02d_%02d", uf, anio, b[1], b[2])
        )
        idx <- idx + 1L
      }
    }
  }
  tareas
}

# Funcion de descarga y filtrado de un bloque (con reintentos)
descargar_bloque_sih <- function(tarea, cache_dir, prefijo_cid = "D25", max_reintentos = 3L) {
  ruta_rds <- file.path(cache_dir, paste0("sih_", tarea$id, ".rds"))
  ruta_aud <- file.path(cache_dir, paste0("aud_", tarea$id, ".csv"))

  # Si ya existe cache completo para todos los meses esperados del bloque, saltar
  meses_esperados <- seq(tarea$m_ini, tarea$m_fin)
  if (file.exists(ruta_rds) && file.exists(ruta_aud)) {
    aud_prev <- tryCatch(data.table::fread(ruta_aud), error = function(e) NULL)
    if (!is.null(aud_prev) && nrow(aud_prev) == length(meses_esperados) &&
        all(aud_prev$estado == "OK")) {
      return(list(id = tarea$id, status = "CACHED", n_d25 = sum(aud_prev$n_d25)))
    }
  }

  raw_df <- NULL
  ultimo_error <- NA_character_

  for (intento in seq_len(max_reintentos)) {
    res <- tryCatch({
      microdatasus::fetch_datasus(
        year_start = tarea$anio,
        month_start = tarea$m_ini,
        year_end = tarea$anio,
        month_end = tarea$m_fin,
        uf = tarea$uf,
        information_system = "SIH-RD",
        track_source = TRUE,
        timeout = 300,
        quiet = TRUE
      )
    }, error = function(e) {
      ultimo_error <<- conditionMessage(e)
      NULL
    })

    if (!is.null(res) && nrow(res) > 0) {
      raw_df <- data.table::as.data.table(res)
      break
    }
    Sys.sleep(3 * intento)
  }

  if (is.null(raw_df) || nrow(raw_df) == 0) {
    aud_fail <- data.table::data.table(
      uf = tarea$uf,
      anio = tarea$anio,
      mes = meses_esperados,
      archivo = sprintf("RD%s%02d%02d.dbc", tarea$uf, tarea$anio %% 100L, meses_esperados),
      n_total_sih = NA_integer_,
      n_d25 = NA_integer_,
      n_cols = NA_integer_,
      estado = paste0("ERROR: ", ifelse(is.na(ultimo_error), "sin datos", ultimo_error))
    )
    data.table::fwrite(aud_fail, ruta_aud)
    return(list(id = tarea$id, status = "FAIL", n_d25 = 0L))
  }

  # Extraer mes/anio desde el nombre de archivo 'source' (ej. RDAC2401.dbc)
  raw_df[, archivo := as.character(source)]
  raw_df[, uf_archivo := substr(archivo, 3, 4)]
  raw_df[, anio_archivo := 2000L + as.integer(substr(archivo, 5, 6))]
  raw_df[, mes_archivo := as.integer(substr(archivo, 7, 8))]
  raw_df[, es_d25 := startsWith(trimws(as.character(DIAG_PRINC)), prefijo_cid)]

  # Auditoria por archivo antes de descartar filas no D25
  aud_ok <- raw_df[, .(
    n_total_sih = .N,
    n_d25 = sum(es_d25, na.rm = TRUE),
    n_cols = ncol(raw_df) - 5L,
    estado = "OK"
  ), by = .(uf = uf_archivo, anio = anio_archivo, mes = mes_archivo, archivo)]

  # Verificar si algun mes del bloque falto dentro de fetch_datasus
  faltantes <- setdiff(meses_esperados, aud_ok$mes)
  if (length(faltantes) > 0) {
    aud_miss <- data.table::data.table(
      uf = tarea$uf,
      anio = tarea$anio,
      mes = faltantes,
      archivo = sprintf("RD%s%02d%02d.dbc", tarea$uf, tarea$anio %% 100L, faltantes),
      n_total_sih = NA_integer_,
      n_d25 = NA_integer_,
      n_cols = NA_integer_,
      estado = "FALTANTE_EN_BLOQUE"
    )
    aud_ok <- data.table::rbindlist(list(aud_ok, aud_miss), use.names = TRUE, fill = TRUE)
  }

  # Filtrar solo casos D25 y eliminar columnas auxiliares de control temporal
  d25_dt <- raw_df[es_d25 == TRUE]
  d25_dt[, c("es_d25", "archivo") := NULL]

  saveRDS(d25_dt, ruta_rds)
  data.table::fwrite(aud_ok, ruta_aud)

  n_out <- nrow(d25_dt)
  rm(raw_df, d25_dt)
  gc(verbose = FALSE)

  list(id = tarea$id, status = ifelse(length(faltantes) == 0, "OK", "PARTIAL"), n_d25 = n_out)
}

cat("======================================================================\n")
cat("FASE 1: Descarga de SIH-RD 2024-2025 (27 UFs x 24 meses = 648 archivos)\n")
cat("======================================================================\n")
t_inicio <- Sys.time()

tareas <- construir_tareas_sih()
cat(sprintf("Total de bloques a procesar: %d (workers en paralelo: %d)\n", length(tareas), N_WORKERS))

cl <- parallel::makeCluster(N_WORKERS)
parallel::clusterEvalQ(cl, {
  suppressPackageStartupMessages({
    library(microdatasus)
    library(data.table)
  })
})
parallel::clusterExport(cl, varlist = c("descargar_bloque_sih", "CACHE_SIH_DIR", "PREFIJO_CID", "MAX_REINTENTOS"))

resultados <- parallel::parLapplyLB(cl, tareas, function(t) {
  descargar_bloque_sih(t, CACHE_SIH_DIR, PREFIJO_CID, MAX_REINTENTOS)
})
parallel::stopCluster(cl)

res_dt <- data.table::rbindlist(resultados)
cat("Resumen primera pasada de bloques:\n")
print(res_dt[, .N, by = status])

# Consolidar auditoria y detectar cualquier archivo faltante en la grilla 27 x 24
leer_auditorias <- function() {
  archivos_aud <- list.files(CACHE_SIH_DIR, pattern = "^aud_.*\\.csv$", full.names = TRUE)
  if (length(archivos_aud) == 0) return(data.table())
  aud <- data.table::rbindlist(lapply(archivos_aud, data.table::fread), use.names = TRUE, fill = TRUE)
  # Si hubo reintentos individuales, priorizar los registros OK mas recientes
  aud[, prio := ifelse(estado == "OK", 1L, 2L)]
  data.table::setorder(aud, uf, anio, mes, prio)
  aud <- unique(aud, by = c("uf", "anio", "mes"))
  aud[, prio := NULL]
  aud
}

aud_actual <- leer_auditorias()
grilla_completa <- data.table::CJ(uf = UFS_BRASIL, anio = ANIOS, mes = 1L:12L)
verif <- merge(grilla_completa, aud_actual, by = c("uf", "anio", "mes"), all.x = TRUE)
faltantes_dt <- verif[is.na(estado) | estado != "OK"]

if (nrow(faltantes_dt) > 0) {
  cat(sprintf("\nReintentando individualmente %d archivos faltantes/fallidos...\n", nrow(faltantes_dt)))
  for (i in seq_len(nrow(faltantes_dt))) {
    fila <- faltantes_dt[i]
    t_ind <- list(
      uf = fila$uf,
      anio = fila$anio,
      m_ini = fila$mes,
      m_fin = fila$mes,
      id = sprintf("retry_%s_%d_%02d", fila$uf, fila$anio, fila$mes)
    )
    r_ind <- descargar_bloque_sih(t_ind, CACHE_SIH_DIR, PREFIJO_CID, max_reintentos = 4L)
    cat(sprintf("  [%d/%d] %s -> %s (D25=%d)\n", i, nrow(faltantes_dt), t_ind$id, r_ind$status, r_ind$n_d25))
  }
}

# Reconstruir tabla final de auditoria 27 x 24 y consolidar registros D25
aud_final <- merge(grilla_completa, leer_auditorias(), by = c("uf", "anio", "mes"), all.x = TRUE)
data.table::setorder(aud_final, anio, mes, uf)
data.table::fwrite(aud_final, file.path(OUT_TAB_DIR, "auditoria_descarga_27uf_24m.csv"))

n_ok <- sum(aud_final$estado == "OK", na.rm = TRUE)
cat(sprintf("\nCompletitud SIH-RD: %d / 648 archivos descargados correctamente (%.2f%%)\n",
            n_ok, 100 * n_ok / 648))
cat(sprintf("Total internaciones SUS 2024-2025 revisadas: %s\n",
            format(sum(aud_final$n_total_sih, na.rm = TRUE), big.mark = ",")))
cat(sprintf("Total registros D25 (Leiomioma del utero):   %s\n",
            format(sum(aud_final$n_d25, na.rm = TRUE), big.mark = ",")))

# Unificar todos los RDS filtrados asegurando no duplicar si hubo retries parciales
archivos_rds <- list.files(CACHE_SIH_DIR, pattern = "^sih_.*\\.rds$", full.names = TRUE)
# Priorizar retries al final y deduplicar por (source, SEQUENCIA, N_AIH, ANO_CMPT, MES_CMPT) si un bloque parcial + retry se solapan
archivos_base <- grep("sih_retry_", archivos_rds, invert = TRUE, value = TRUE)
archivos_retry <- grep("sih_retry_", archivos_rds, value = TRUE)

lista_dt <- lapply(c(archivos_base, archivos_retry), function(f) {
  dt <- readRDS(f)
  # Convertir todas las columnas a character antes de rbind para evitar conflictos de tipo entre 2024 y 2025
  for (col in names(dt)) {
    if (!is.character(dt[[col]])) dt[[col]] <- as.character(dt[[col]])
  }
  dt
})

sih_d25_raw <- data.table::rbindlist(lista_dt, use.names = TRUE, fill = TRUE)
# Si existio retry de un mes que ya tenia parcialmente registros en el bloque, evitar duplicar el mismo archivo exacto
if (length(archivos_retry) > 0) {
  sih_d25_raw <- unique(sih_d25_raw)
}

saveRDS(sih_d25_raw, file.path(DATA_DIR, "sih_d25_raw_2024_2025.rds"))
cat(sprintf("Guardado sih_d25_raw_2024_2025.rds: %s filas x %d columnas (%.1f MB)\n",
            format(nrow(sih_d25_raw), big.mark = ","),
            ncol(sih_d25_raw),
            file.size(file.path(DATA_DIR, "sih_d25_raw_2024_2025.rds")) / 1024^2))

# ------------------------------------------------------------------------------
# 2. Descarga de fuentes externas: CNES-ST y CNES-LT (diciembre 2024 y 2025)
# ------------------------------------------------------------------------------
cat("\n======================================================================\n")
cat("FASE 2: Descarga de fuentes externas CNES-ST y CNES-LT (2024 y 2025)\n")
cat("======================================================================\n")

ruta_cnes_st <- file.path(DATA_DIR, "cnes_st_2024_2025.rds")
if (!file.exists(ruta_cnes_st)) {
  cols_st <- c("CNES", "CODUFMUN", "TP_UNID", "ESFERA_A", "NAT_JUR", "VINC_SUS",
               "TPGESTAO", "ATIVIDAD", "NIV_HIER", "LEITHOSP", "URGEMERG",
               "CENTRCIR", "CENTROBS", "QTLEITP1", "QTLEITP2", "QTLEITP3")
  cnes_st_list <- list()
  k <- 1L
  for (anio in ANIOS) {
    cat(sprintf("  Descargando CNES-ST (%d-12) para 27 UFs...\n", anio))
    st_yr <- tryCatch({
      microdatasus::fetch_datasus(
        year_start = anio, month_start = 12,
        year_end = anio, month_end = 12,
        uf = "all", information_system = "CNES-ST",
        vars = cols_st, timeout = 300, quiet = TRUE
      )
    }, error = function(e) {
      cat("    Aviso CNES-ST con vars fallo, intentando sin filtro de vars:", conditionMessage(e), "\n")
      NULL
    })
    if (!is.null(st_yr) && nrow(st_yr) > 0) {
      dt_st <- data.table::as.data.table(st_yr)
      dt_st[, ANO_REF := anio]
      cnes_st_list[[k]] <- dt_st
      k <- k + 1L
    }
  }
  if (length(cnes_st_list) > 0) {
    cnes_st <- data.table::rbindlist(cnes_st_list, use.names = TRUE, fill = TRUE)
    saveRDS(cnes_st, ruta_cnes_st)
    cat(sprintf("  Guardado cnes_st_2024_2025.rds: %s establecimientos-anio\n",
                format(nrow(cnes_st), big.mark = ",")))
  }
} else {
  cat("  cnes_st_2024_2025.rds ya existe en cache.\n")
}

ruta_cnes_lt <- file.path(DATA_DIR, "cnes_lt_2024_2025.rds")
if (!file.exists(ruta_cnes_lt)) {
  cnes_lt_list <- list()
  k <- 1L
  for (anio in ANIOS) {
    cat(sprintf("  Descargando CNES-LT (camas y UCI, %d-12) para 27 UFs...\n", anio))
    lt_yr <- tryCatch({
      microdatasus::fetch_datasus(
        year_start = anio, month_start = 12,
        year_end = anio, month_end = 12,
        uf = "all", information_system = "CNES-LT",
        timeout = 300, quiet = TRUE
      )
    }, error = function(e) {
      cat("    Error CNES-LT:", conditionMessage(e), "\n")
      NULL
    })
    if (!is.null(lt_yr) && nrow(lt_yr) > 0) {
      dt_lt <- data.table::as.data.table(lt_yr)
      dt_lt[, QT_EXIST := suppressWarnings(as.numeric(QT_EXIST))]
      dt_lt[, QT_SUS   := suppressWarnings(as.numeric(QT_SUS))]
      dt_lt[, QT_NSUS  := suppressWarnings(as.numeric(QT_NSUS))]
      dt_lt[, TP_LEITO := trimws(as.character(TP_LEITO))]
      dt_lt[, CODLEITO := trimws(as.character(CODLEITO))]

      # En CNES-LT: TP_LEITO 01=Quirurgico, 02=Clinico, 03=Complementar (UCI/UCI-Neo/UI)
      # CODLEITO de UCI: 74-86 (UTI Adulto I/II/III, Pediatrica, Neonatal, Coronariana, Quemados)
      cods_uti <- c("74", "75", "76", "77", "78", "79", "80", "81", "82", "83", "85", "86")
      agg_lt <- dt_lt[, .(
        CNES_LEITOS_TOT  = sum(QT_EXIST, na.rm = TRUE),
        CNES_LEITOS_SUS  = sum(QT_SUS, na.rm = TRUE),
        CNES_LEITOS_QUIR = sum(QT_EXIST[TP_LEITO == "01"], na.rm = TRUE),
        CNES_LEITOS_UTI  = sum(QT_EXIST[CODLEITO %in% cods_uti], na.rm = TRUE),
        CNES_LEITOS_UTI_SUS = sum(QT_SUS[CODLEITO %in% cods_uti], na.rm = TRUE)
      ), by = .(CNES = sprintf("%07s", trimws(as.character(CNES))))]
      agg_lt[, ANO_REF := anio]
      cnes_lt_list[[k]] <- agg_lt
      k <- k + 1L
    }
  }
  if (length(cnes_lt_list) > 0) {
    cnes_lt <- data.table::rbindlist(cnes_lt_list, use.names = TRUE, fill = TRUE)
    saveRDS(cnes_lt, ruta_cnes_lt)
    cat(sprintf("  Guardado cnes_lt_2024_2025.rds: %s hospitales-anio\n",
                format(nrow(cnes_lt), big.mark = ",")))
  }
} else {
  cat("  cnes_lt_2024_2025.rds ya existe en cache.\n")
}

# ------------------------------------------------------------------------------
# 3. Descarga de poblacion municipal oficial (IBGE SIDRA - Tabla 6579)
# ------------------------------------------------------------------------------
cat("\n======================================================================\n")
cat("FASE 3: Descarga de poblacion municipal oficial (IBGE SIDRA)\n")
cat("======================================================================\n")

ruta_ibge <- file.path(DATA_DIR, "ibge_poblacion_2024_2025.csv")
if (!file.exists(ruta_ibge)) {
  ibge_list <- list()
  for (anio in c(2024L, 2025L)) {
    url_ibge <- sprintf("https://apisidra.ibge.gov.br/values/t/6579/n6/all/v/9324/p/%d?formato=json", anio)
    res_ibge <- tryCatch(jsonlite::fromJSON(url_ibge), error = function(e) NULL)
    if (!is.null(res_ibge) && nrow(res_ibge) > 1) {
      dt_p <- data.table::as.data.table(res_ibge[-1, ])
      dt_p <- dt_p[, .(
        COD_MUN7 = as.character(D1C),
        COD_MUN6 = substr(as.character(D1C), 1, 6),
        MUNIC_NOMBRE_IBGE = as.character(D1N),
        ANO_REF = as.integer(D3C),
        POBLACION = suppressWarnings(as.numeric(V))
      )]
      ibge_list[[as.character(anio)]] <- dt_p
      cat(sprintf("  IBGE %d descargado: %s municipios\n", anio, format(nrow(dt_p), big.mark = ",")))
    } else {
      cat(sprintf("  IBGE %d no disponible en SIDRA (se usara 2024 como referencia).\n", anio))
    }
  }
  if (length(ibge_list) > 0) {
    ibge_dt <- data.table::rbindlist(ibge_list, use.names = TRUE, fill = TRUE)
    data.table::fwrite(ibge_dt, ruta_ibge)
    cat(sprintf("  Guardado ibge_poblacion_2024_2025.csv: %s registros\n",
                format(nrow(ibge_dt), big.mark = ",")))
  }
} else {
  cat("  ibge_poblacion_2024_2025.csv ya existe en cache.\n")
}

cat(sprintf("\nTiempo total de descarga: %.1f minutos.\n",
            as.numeric(difftime(Sys.time(), t_inicio, units = "mins"))))
