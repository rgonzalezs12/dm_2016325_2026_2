# =============================================================================
# 01_descarga_sih.R
# Descarga los archivos SIH-RD de los 27 estados para los 24 meses de
# competencia de 2024 y 2025 (648 archivos) con microdatasus.
#
# Estrategia para no llenar la memoria:
#   1. Se descarga un archivo (UF-mes) a la vez.
#   2. Se cuenta el total de registros (para verificar completitud).
#   3. Se filtran de inmediato las internaciones con DIAG_PRINC N40 y se guardan
#      en un parquet pequeño: data/crudos_n40/RD_<UF>_<AAAAMM>.parquet
#   4. Se registra el resultado en data/log_descarga.csv.
# El script es reanudable: si se interrumpe, al volver a correrlo salta los
# archivos que ya quedaron bien. Tarda varias horas (depende del FTP del
# DATASUS); se puede dejar corriendo.
# =============================================================================

source("R/00_configuracion.R")
library(microdatasus)

RUTA_LOG <- file.path(DIR_DATOS, "log_descarga.csv")
INTENTOS <- 3       # reintentos por archivo
TIMEOUT  <- 900     # segundos por intento de descarga

plan <- tidyr::expand_grid(uf = UFS, anio = ANIOS, mes = MESES) |>
  mutate(archivo = file.path(DIR_CRUDOS,
                             sprintf("RD_%s_%d%02d.parquet", uf, anio, mes)))

leer_log <- function() {
  if (!file.exists(RUTA_LOG)) {
    return(tibble(uf = character(), anio = integer(), mes = integer(),
                  n_total = integer(), n_enfermedad = integer(),
                  estado = character(), fecha_hora = character()))
  }
  readr::read_csv(RUTA_LOG, col_types = "ciiiicc")
}

escribir_log <- function(fila) {
  readr::write_csv(fila, RUTA_LOG, append = file.exists(RUTA_LOG))
}

# Descarga un UF-mes. Solo se pasan los argumentos que existen en la versión
# instalada de microdatasus (evita errores entre versiones).
descargar_archivo <- function(uf, anio, mes) {
  args <- list(year_start = anio, month_start = mes,
               year_end = anio, month_end = mes,
               uf = uf, information_system = "SIH-RD",
               timeout = TIMEOUT, stop_on_error = TRUE)
  args <- args[names(args) %in% names(formals(microdatasus::fetch_datasus))]
  datos <- do.call(microdatasus::fetch_datasus, args)
  if (is.null(datos) || nrow(datos) == 0) stop("fetch_datasus no devolvió registros")
  datos
}

ok_previos <- leer_log() |>
  filter(estado == "ok") |>
  distinct(uf, anio, mes) |>
  mutate(ok = TRUE)

pendientes <- plan |>
  left_join(ok_previos, by = c("uf", "anio", "mes")) |>
  filter(is.na(ok) | !file.exists(archivo))

message(sprintf("Archivos en el plan: %d | pendientes: %d", nrow(plan), nrow(pendientes)))
t_inicio <- Sys.time()

for (i in seq_len(nrow(pendientes))) {
  p <- pendientes[i, ]
  message(sprintf("[%d/%d] %s %d-%02d ...", i, nrow(pendientes), p$uf, p$anio, p$mes))

  datos <- NULL
  ultimo_error <- NA_character_
  for (intento in seq_len(INTENTOS)) {
    datos <- tryCatch(descargar_archivo(p$uf, p$anio, p$mes),
                      error = function(e) {
                        ultimo_error <<- conditionMessage(e)
                        NULL
                      })
    if (!is.null(datos)) break
    message("   intento ", intento, " falló: ", ultimo_error)
    Sys.sleep(30 * intento)
  }

  if (is.null(datos)) {
    escribir_log(tibble(uf = p$uf, anio = p$anio, mes = p$mes,
                        n_total = NA_integer_, n_enfermedad = NA_integer_,
                        estado = paste("error:", ultimo_error),
                        fecha_hora = format(Sys.time())))
    next
  }

  n_total <- nrow(datos)
  diag <- toupper(trimws(as.character(datos$DIAG_PRINC)))
  sub <- datos[str_detect(coalesce(diag, ""), CID_REGEX), , drop = FALSE]
  # Todo como texto: los tipos se definen en la limpieza (03).
  sub <- sub |>
    mutate(across(everything(), a_texto),
           ARQ_UF = p$uf,
           ARQ_ANIO = as.character(p$anio),
           ARQ_MES = sprintf("%02d", p$mes))

  arrow::write_parquet(sub, p$archivo)
  escribir_log(tibble(uf = p$uf, anio = p$anio, mes = p$mes,
                      n_total = as.integer(n_total),
                      n_enfermedad = nrow(sub),
                      estado = "ok", fecha_hora = format(Sys.time())))
  message(sprintf("   %s registros en el archivo, %d con %s",
                  format(n_total, big.mark = "."), nrow(sub), CID_CODIGOS))

  rm(datos, sub, diag)
  invisible(gc(verbose = FALSE))
}

# ---- Resumen ------------------------------------------------------------------
estado_final <- leer_log() |>
  group_by(uf, anio, mes) |>
  slice_tail(n = 1) |>
  ungroup()

n_ok <- sum(estado_final$estado == "ok")
message(sprintf("Archivos correctos: %d de %d. Tiempo: %s", n_ok, nrow(plan),
                format(round(difftime(Sys.time(), t_inicio, units = "mins"), 1))))
if (n_ok < nrow(plan)) {
  message("Faltan archivos. Vuelva a correr este script para reintentar los que fallaron:")
  print(estado_final |> filter(estado != "ok"))
}
