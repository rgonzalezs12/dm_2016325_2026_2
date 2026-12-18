# =============================================================================
# Taller 3 - Minería de Datos (2016325)
# 01_descarga.R: descarga reproducible de SIH-RD (DATASUS), 2024-2025, 27 UF
#
# Enfermedad: desprendimiento y desgarro de la retina, CID-10 H33
#             (diagnóstico principal DIAG_PRINC que empieza por "H33")
#
# Estrategia (los datos completos no caben en memoria):
#   - Se descarga UN archivo a la vez (1 estado x 1 mes = 648 archivos).
#   - De cada archivo se conservan solo las internaciones con DIAG_PRINC H33,
#     y se guardan en un .parquet pequeño en datos/crudos/.
#   - Se registra en datos/control_descarga.csv cuántas filas tenía el
#     archivo completo y cuántas quedaron tras el filtro. Ese registro sirve
#     para verificar que estén los 27 estados y los 24 meses.
#   - Si el script se interrumpe, al volver a correrlo salta los archivos
#     ya descargados (reanudable).
#   - Al final, une todo en datos/sih_h33_2024_2025.parquet.
#
# Uso: abrir el proyecto taller_3 en RStudio y correr
#      source("R/01_descarga.R")
# La carpeta datos/ NO se sube al repositorio (ver .gitignore).
# =============================================================================

# --- Paquetes ----------------------------------------------------------------
# install.packages(c("microdatasus", "arrow", "dplyr", "readr"))
library(microdatasus)
library(arrow)
library(dplyr)
library(readr)

# --- Parámetros --------------------------------------------------------------
CID_PREFIJO <- "H33"
ANIOS       <- 2024:2025
MESES       <- 1:12
UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
         "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
         "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO")
# Para acelerar se pueden correr dos procesos a la vez (R/01b_descarga_inversa.R):
# uno recorre los estados de la A a la Z y el otro de la Z a la A. Como cada
# proceso salta los archivos ya descargados, se encuentran en la mitad.
if (identical(Sys.getenv("ORDEN_INVERSO"), "1")) UFS <- rev(UFS)
MAX_INTENTOS <- 3     # reintentos por archivo (el FTP del DATASUS se cae)
TIMEOUT_SEG  <- 900   # tiempo máximo por descarga

dir_crudos  <- file.path("datos", "crudos")
archivo_log <- file.path("datos", "control_descarga.csv")
archivo_fin <- file.path("datos", "sih_h33_2024_2025.parquet")
dir.create(dir_crudos, recursive = TRUE, showWarnings = FALSE)

# --- Función: descarga, filtra y guarda un archivo (UF, año, mes) -------------
descargar_uno <- function(uf, anio, mes) {
  destino <- file.path(dir_crudos, sprintf("RD%s_%d_%02d.parquet", uf, anio, mes))
  if (file.exists(destino)) return(NULL)  # ya descargado: se salta

  for (intento in seq_len(MAX_INTENTOS)) {
    resultado <- tryCatch({
      crudo <- fetch_datasus(
        year_start = anio, month_start = mes,
        year_end   = anio, month_end   = mes,
        uf = uf,
        information_system = "SIH-RD",
        timeout = TIMEOUT_SEG,
        stop_on_error = TRUE,
        quiet = TRUE
      )
      n_total <- nrow(crudo)

      filtrado <- crudo |>
        mutate(across(everything(), as.character)) |>   # tipos homogéneos entre archivos
        filter(startsWith(trimws(DIAG_PRINC), CID_PREFIJO)) |>
        mutate(UF_ARCHIVO = uf, ANIO_ARCHIVO = anio, MES_ARCHIVO = mes)

      write_parquet(filtrado, destino)
      rm(crudo); gc(verbose = FALSE)

      tibble(uf = uf, anio = anio, mes = mes,
             filas_total = n_total, filas_h33 = nrow(filtrado),
             columnas = ncol(filtrado) - 3, estado = "ok",
             fecha = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
    }, error = function(e) {
      message(sprintf("  Error %s %d-%02d (intento %d): %s",
                      uf, anio, mes, intento, conditionMessage(e)))
      NULL
    })

    if (!is.null(resultado)) {
      write_csv(resultado, archivo_log, append = file.exists(archivo_log))
      return(resultado)
    }
    Sys.sleep(10 * intento)  # espera creciente antes de reintentar
  }

  falla <- tibble(uf = uf, anio = anio, mes = mes,
                  filas_total = NA_integer_, filas_h33 = NA_integer_,
                  columnas = NA_integer_, estado = "fallo",
                  fecha = format(Sys.time(), "%Y-%m-%d %H:%M:%S"))
  write_csv(falla, archivo_log, append = file.exists(archivo_log))
  falla
}

# --- Bucle principal ---------------------------------------------------------
combinaciones <- expand.grid(mes = MESES, anio = ANIOS, uf = UFS,
                             stringsAsFactors = FALSE)
inicio <- Sys.time()

for (i in seq_len(nrow(combinaciones))) {
  c_i <- combinaciones[i, ]
  message(sprintf("[%d/%d] %s %d-%02d  (%.0f min transcurridos)",
                  i, nrow(combinaciones), c_i$uf, c_i$anio, c_i$mes,
                  as.numeric(difftime(Sys.time(), inicio, units = "mins"))))
  descargar_uno(c_i$uf, c_i$anio, c_i$mes)
}

# --- Verificación de completitud ---------------------------------------------
descargados <- list.files(dir_crudos, pattern = "\\.parquet$")
faltantes <- combinaciones |>
  mutate(archivo = sprintf("RD%s_%d_%02d.parquet", uf, anio, mes)) |>
  filter(!archivo %in% descargados)

if (nrow(faltantes) > 0) {
  message("Faltan ", nrow(faltantes), " archivos. Vuelve a correr el script ",
          "(solo intentará los que faltan):")
  print(faltantes)
} else {
  message("Están los ", nrow(combinaciones), " archivos (",
          length(UFS), " UF x ", length(ANIOS) * length(MESES), " meses).")

  # --- Unión final -----------------------------------------------------------
  # Se leen uno por uno y se apilan; columnas que no existen en algunos meses
  # (p. ej., FONTE_ORC desde marzo de 2025) quedan como NA.
  sih_h33 <- lapply(file.path(dir_crudos, descargados), read_parquet) |>
    bind_rows()
  write_parquet(sih_h33, archivo_fin)
  message("Base final: ", nrow(sih_h33), " internaciones H33, ",
          ncol(sih_h33), " columnas -> ", archivo_fin)
}

message("Tiempo total: ",
        round(as.numeric(difftime(Sys.time(), inicio, units = "hours")), 2),
        " horas")
