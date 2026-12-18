# 01_descarga.R
# Descarga del SIH-RD (AIH reducida) de DATASUS para los 27 estados y los
# 24 meses de 2024 y 2025, y filtro de las internaciones por fractura de
# fémur (CIE-10 S72 en DIAG_PRINC).
#
# Cada archivo (estado x mes) se descarga, se filtra y se guarda por
# separado en datos/crudos/. Así nunca se carga en memoria la base completa
# y, si el proceso se interrumpe, al volver a correrlo continúa donde quedó.
#
# Uso: Rscript 01_descarga.R   (desde la carpeta taller_3)

if (!requireNamespace("remotes", quietly = TRUE)) install.packages("remotes")
if (!requireNamespace("microdatasus", quietly = TRUE)) {
  remotes::install_github("rfsaldanha/microdatasus")
}
if (!requireNamespace("data.table", quietly = TRUE)) install.packages("data.table")

library(microdatasus)
library(data.table)

options(timeout = 1200)   # los archivos de SP superan los 50 MB

ufs <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
         "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
         "SE", "SP", "TO")
periodos <- expand.grid(mes = 1:12, anio = 2024:2025)
cid      <- "S72"          # fractura de fémur

dir.create("datos/crudos", recursive = TRUE, showWarnings = FALSE)
dir.create("salidas/tablas", recursive = TRUE, showWarnings = FALSE)
archivo_registro <- "salidas/tablas/registro_descarga.csv"

registro <- if (file.exists(archivo_registro)) fread(archivo_registro) else data.table()

descargar_uno <- function(uf, anio, mes, intentos = 3) {
  for (i in seq_len(intentos)) {
    datos <- tryCatch(
      fetch_datasus(year_start = anio, month_start = mes,
                    year_end = anio, month_end = mes,
                    uf = uf, information_system = "SIH-RD"),
      error = function(e) e
    )
    if (!inherits(datos, "error")) return(datos)
    message("  intento ", i, " fallido: ", conditionMessage(datos))
    Sys.sleep(10 * i)
  }
  NULL
}

for (k in seq_len(nrow(periodos))) {
  anio <- periodos$anio[k]
  mes  <- periodos$mes[k]
  for (uf in ufs) {
    destino <- sprintf("datos/crudos/%s_%s_%d%02d.csv.gz", cid, uf, anio, mes)
    if (file.exists(destino)) next

    message(uf, " ", anio, "-", sprintf("%02d", mes))
    datos <- descargar_uno(uf, anio, mes)

    if (is.null(datos)) {
      registro <- rbind(registro, data.table(uf = uf, anio = anio, mes = mes,
                                             registros_total = NA_integer_,
                                             registros_s72 = NA_integer_,
                                             estado = "error"), fill = TRUE)
      fwrite(registro, archivo_registro)
      next
    }

    datos <- as.data.table(datos)
    datos[, names(datos) := lapply(.SD, as.character)]   # todo como texto
    s72 <- datos[substr(DIAG_PRINC, 1, 3) == cid]

    fwrite(s72, destino)
    registro <- rbind(registro,
                      data.table(uf = uf, anio = anio, mes = mes,
                                 registros_total = nrow(datos),
                                 registros_s72 = nrow(s72),
                                 estado = "ok"), fill = TRUE)
    # si un archivo falló antes y ahora funcionó, queda solo el último intento
    registro <- unique(registro, by = c("uf", "anio", "mes"), fromLast = TRUE)
    fwrite(registro, archivo_registro)
    rm(datos, s72); gc()
  }
}

registro <- fread(archivo_registro)
message("Archivos descargados: ", sum(registro$estado == "ok"), " de ",
        length(ufs) * nrow(periodos))
message("Internaciones S72: ", sum(registro$registros_s72, na.rm = TRUE))
