# ==============================================================================
# FASE 1: Descarga reproducible de SIH-RD (DATASUS) 2024-2025 y filtro EPOC (J44)
# Autor: María Camila Herrera Cortés
# Objetivo: Descargar los 27 estados x 24 meses (648 archivos), filtrar en vuelo
#           por DIAG_PRINC que inicie con "J44" y almacenar en formato Parquet.
#
# Cambios respecto a la versión anterior:
#   1. Una descarga vacía/NULL o sin DIAG_PRINC se trata como ERROR (activa
#      reintento) y NUNCA se guarda como si fuera un mes revisado.
#   2. Se filtra por J44 ANTES de convertir a character (menos RAM y tiempo).
#   3. Al iniciar, se borran parquets inválidos (sin columnas o sin DIAG_PRINC)
#      de corridas anteriores, para que se vuelvan a descargar.
#   4. Los conteos para el informe se calculan desde los parquet en disco
#      (no desde el log, que se sobrescribe en cada corrida).
#   5. Auditoría ampliada: archivos faltantes, archivos sin columnas y total J44.
#
# Uso en paralelo (opcional): en una sesión de R corre con anios_a_correr <- 2024
# y en otra sesión de R (proceso aparte) con anios_a_correr <- 2025.
# ==============================================================================

library(microdatasus)
library(arrow)
library(dplyr)
library(stringr)
library(tibble)

# Evita cortes por timeout en archivos grandes (p. ej. SP)
options(timeout = max(6000, getOption("timeout")))

# ------------------------------------------------------------------------------
# 1. Parámetros (27 UF x 2 años x 12 meses = 648 archivos)
# ------------------------------------------------------------------------------
ufs <- c(
  "AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO",
  "MA", "MT", "MS", "MG", "PA", "PB", "PR", "PE", "PI",
  "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO"
)

# Cambia aquí si quieres correr solo un año en esta sesión
anios_a_correr <- c(2024, 2025)

grilla_completa <- expand.grid(
  uf = ufs,
  anio = c(2024, 2025),
  mes = 1:12,
  stringsAsFactors = FALSE
) %>%
  arrange(anio, uf, mes)

grilla <- grilla_completa %>% filter(anio %in% anios_a_correr)

dir_salida <- "data/raw_parquet"
dir.create(dir_salida, recursive = TRUE, showWarnings = FALSE)
dir.create("data", showWarnings = FALSE)

# ------------------------------------------------------------------------------
# 2. Limpieza de parquets inválidos de corridas anteriores
#    (archivos sin columnas o sin DIAG_PRINC: descargas "falsas")
# ------------------------------------------------------------------------------
limpiar_parquets_invalidos <- function(dir) {
  archivos <- list.files(dir, pattern = "\\.parquet$", full.names = TRUE)
  if (length(archivos) == 0) return(invisible(character(0)))
  
  es_invalido <- vapply(archivos, function(f) {
    columnas <- tryCatch(open_dataset(f)$schema$names, error = function(e) character(0))
    !("DIAG_PRINC" %in% columnas)
  }, logical(1))
  
  invalidos <- archivos[es_invalido]
  if (length(invalidos) > 0) {
    message(sprintf("Eliminando %d parquet(s) inválido(s) para re-descargar:", length(invalidos)))
    message(paste0("  - ", basename(invalidos), collapse = "\n"))
    file.remove(invalidos)
  }
  invisible(invalidos)
}

limpiar_parquets_invalidos(dir_salida)

# ------------------------------------------------------------------------------
# 3. Función de descarga con reintentos y filtrado inmediato
# ------------------------------------------------------------------------------
descargar_y_filtrar_chunk <- function(uf, anio, mes, max_intentos = 4) {
  mes_str <- sprintf("%02d", mes)
  archivo_destino <- file.path(dir_salida, sprintf("sih_%s_%d_%s.parquet", uf, anio, mes_str))
  
  # Reanudación: si el archivo ya existe (y pasó la limpieza), omitir descarga
  if (file.exists(archivo_destino) && file.size(archivo_destino) > 0) {
    return(tibble(uf = uf, anio = anio, mes = mes, estado = "existente"))
  }
  
  intento <- 1
  exito <- FALSE
  datos_filtrados <- NULL
  
  while (intento <= max_intentos && !exito) {
    resultado <- tryCatch({
      df_raw <- fetch_datasus(
        year_start = anio,
        month_start = mes,
        year_end = anio,
        month_end = mes,
        uf = uf,
        information_system = "SIH-RD"
      )
      
      # Un archivo SIH-RD de un UF-mes nunca está realmente vacío:
      # si llega NULL, 0 filas o sin DIAG_PRINC, es un fallo -> reintentar.
      if (is.null(df_raw) || nrow(df_raw) == 0 || !"DIAG_PRINC" %in% names(df_raw)) {
        stop("Descarga vacía, NULL o sin columna DIAG_PRINC")
      }
      
      # Filtrar primero (barato) y convertir a character después (solo J44)
      df_sub <- df_raw %>%
        filter(str_starts(str_trim(as.character(DIAG_PRINC)), "J44")) %>%
        mutate(across(everything(), as.character)) %>%
        mutate(
          UF_ARCHIVO = uf,
          ANIO_ARCHIVO = as.integer(anio),
          MES_ARCHIVO = as.integer(mes)
        )
      
      rm(df_raw)
      df_sub
    }, error = function(e) {
      message(sprintf("  [Aviso] Fallo en %s %d-%s (intento %d/%d): %s",
                      uf, anio, mes_str, intento, max_intentos, conditionMessage(e)))
      NULL
    })
    
    if (!is.null(resultado)) {
      datos_filtrados <- resultado
      exito <- TRUE
    } else {
      gc(verbose = FALSE)
      Sys.sleep(3 * intento) # Espera progresiva antes de reintentar en FTP DATASUS
      intento <- intento + 1
    }
  }
  
  if (!exito) {
    return(tibble(uf = uf, anio = anio, mes = mes, estado = "error_descarga"))
  }
  
  # Se guarda aunque tenga 0 filas J44: conserva las columnas (esquema) y deja
  # constancia de que el mes sí se descargó y se revisó.
  write_parquet(datos_filtrados, archivo_destino)
  
  rm(datos_filtrados)
  gc(verbose = FALSE)
  
  tibble(uf = uf, anio = anio, mes = mes, estado = "descargado")
}

# ------------------------------------------------------------------------------
# 4. Ejecución secuencial
# ------------------------------------------------------------------------------
message(sprintf("Iniciando descarga de %d archivos...", nrow(grilla)))
log_list <- vector("list", nrow(grilla))

for (i in seq_len(nrow(grilla))) {
  fila <- grilla[i, ]
  message(sprintf("[%03d/%03d] %s - %d-%02d  (%s)",
                  i, nrow(grilla), fila$uf, fila$anio, fila$mes,
                  format(Sys.time(), "%H:%M:%S")))
  log_list[[i]] <- descargar_y_filtrar_chunk(fila$uf, fila$anio, fila$mes)
}

log_ejecucion <- bind_rows(log_list)
write.csv(log_ejecucion, "data/log_ejecucion_sih.csv", row.names = FALSE)

# Si hubo errores, vuelve a correr el script: retoma solo lo que falta.
if (any(log_ejecucion$estado == "error_descarga")) {
  message("\nArchivos con error en esta corrida (vuelve a ejecutar el script):")
  print(log_ejecucion %>% filter(estado == "error_descarga"))
}

# ------------------------------------------------------------------------------
# 5. Auditoría de completitud (sobre lo que hay en disco)
# ------------------------------------------------------------------------------
archivos_parquet <- list.files(dir_salida, pattern = "\\.parquet$", full.names = TRUE)

esperados <- sprintf("sih_%s_%d_%02d.parquet",
                     grilla_completa$uf, grilla_completa$anio, grilla_completa$mes)
faltantes <- setdiff(esperados, basename(archivos_parquet))

# Conteo de internaciones J44 por archivo (UF, año, mes) para el informe
conteo_j44 <- tibble(archivo = basename(archivos_parquet)) %>%
  mutate(
    uf   = str_match(archivo, "^sih_([A-Z]{2})_(\\d{4})_(\\d{2})\\.parquet$")[, 2],
    anio = as.integer(str_match(archivo, "^sih_([A-Z]{2})_(\\d{4})_(\\d{2})\\.parquet$")[, 3]),
    mes  = as.integer(str_match(archivo, "^sih_([A-Z]{2})_(\\d{4})_(\\d{2})\\.parquet$")[, 4]),
    n_j44 = vapply(archivos_parquet, function(f) as.numeric(nrow(open_dataset(f))), numeric(1)),
    n_columnas = vapply(archivos_parquet, function(f) length(open_dataset(f)$schema$names), numeric(1))
  )
write.csv(conteo_j44, "data/conteo_j44_uf_mes.csv", row.names = FALSE)

sin_columnas <- sum(conteo_j44$n_columnas == 0)
total_internaciones <- sum(conteo_j44$n_j44)

cat("\n================ RESUMEN DE AUDITORÍA FASE 1 ================\n")
cat("Archivos esperados        : 648\n")
cat("Archivos en disco         :", length(archivos_parquet), "\n")
cat("Archivos faltantes        :", length(faltantes), "\n")
cat("Archivos sin columnas     :", sin_columnas, "\n")
cat("Total internaciones EPOC (J44) en lo descargado:", total_internaciones, "\n")
if (length(faltantes) > 0 && length(faltantes) <= 30) print(faltantes)

if (length(archivos_parquet) == 648 && length(faltantes) == 0 &&
    sin_columnas == 0 && total_internaciones >= 10000) {
  cat("ESTADO: CUMPLE TODOS LOS REQUISITOS DE DESCARGA Y POBLACIÓN.\n")
} else {
  cat("ESTADO: INCOMPLETO. Vuelve a ejecutar el script para retomar lo faltante.\n")
}
cat("=============================================================\n")



library(dplyr)
conteo <- read.csv("data/conteo_j44_uf_mes.csv")

conteo %>% group_by(anio) %>% summarise(n = sum(n_j44))          # 2024 vs 2025 parecidos
conteo %>% group_by(uf) %>% summarise(n = sum(n_j44)) %>% arrange(n)
conteo %>% filter(n_j44 == 0)                                     # meses sin casos


names(arrow::open_dataset("data/raw_parquet"))
