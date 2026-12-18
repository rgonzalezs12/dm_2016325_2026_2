## =============================================================================
## Taller 3 - Minería de Datos
## Script 01b (alternativa a 01): descarga ya filtrada por CID con lazy = TRUE
##
## Usa la réplica en Parquet de healthbR (fuente "r2"). Con lazy = TRUE,
## sih_data() no descarga nada: devuelve una consulta sobre los archivos
## remotos. El filtro por DIAG_PRINC se aplica mientras arrow lee los datos, de
## modo que a la RAM solo llegan las internaciones G40-G41.
##
## Se pide un mes a la vez (los 27 estados juntos): healthbR advierte que los
## filtros escritos sobre la unión de varios años no se aplican al leer.
##
## Requisitos: install.packages(c("healthbR", "arrow", "dplyr", "data.table"))
## Uso (desde taller_3/):  Rscript scripts/01b_descarga_filtrada_lazy.R
## Salida: la misma base que el script 01, para que taller_3.R no cambie.
## =============================================================================

library(healthbR)
library(dplyr)
library(data.table)

ANIOS <- 2024:2025
MESES <- 1:12
CID   <- c("G40", "G41")
DIR_PARTES  <- "data/partes_lazy"
RUTA_SALIDA <- "data/sih_epilepsia_G40_G41_2024_2025.csv"
dir.create(DIR_PARTES, recursive = TRUE, showWarnings = FALSE)

registro <- list()
for (anio in ANIOS) {
  for (mes in MESES) {
    archivo <- file.path(DIR_PARTES, sprintf("RD_BR_%d_%02d.csv", anio, mes))
    if (file.exists(archivo)) {
      message(sprintf("%d-%02d ya existía", anio, mes))
      next
    }
    t0 <- Sys.time()
    res <- tryCatch({
      ds <- sih_data(year = anio, month = mes, lazy = TRUE)  # aún no descarga
      ds |>
        filter(substr(DIAG_PRINC, 1, 3) %in% CID) |>
        collect()                                         # aquí lee y filtra
    }, error = function(e) e)
    
    if (inherits(res, "error")) {
      message(sprintf("ERROR %d-%02d: %s", anio, mes, conditionMessage(res)))
      registro[[length(registro) + 1]] <- data.table(
        anio = anio, mes = mes, estado = "error", n = NA_integer_, n_uf = NA_integer_)
      next
    }
    fwrite(res, archivo)
    registro[[length(registro) + 1]] <- data.table(
      anio = anio, mes = mes, estado = "descargado", n = nrow(res),
      n_uf = uniqueN(res$uf_source))
    message(sprintf("%d-%02d: %s internaciones, %d estados, %.0f s",
                    anio, mes, format(nrow(res), big.mark = "."),
                    uniqueN(res$uf_source),
                    as.numeric(difftime(Sys.time(), t0, units = "secs"))))
  }
}
if (length(registro) > 0) fwrite(rbindlist(registro), "data/registro_descarga_lazy.csv")

## Consolidación, leyendo todo como texto (igual que en taller_3.R)
partes <- list.files(DIR_PARTES, pattern = "^RD_BR_.*\\.csv$", full.names = TRUE)
base <- rbindlist(lapply(partes, fread, colClasses = "character",
                         showProgress = FALSE), fill = TRUE)
fwrite(base, RUTA_SALIDA)

message(sprintf("Meses descargados: %d de %d", length(partes),
                length(ANIOS) * length(MESES)))
message(sprintf("Internaciones G40-G41: %s | estados: %d -> %s",
                format(nrow(base), big.mark = "."), uniqueN(base$uf_source),
                RUTA_SALIDA))
print(base[, .N, by = uf_source][order(-N)])   # revisión rápida: deben ser 27