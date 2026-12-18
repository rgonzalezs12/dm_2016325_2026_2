# Taller 3 - Descarga SIH-RD 2024-2025, diagnóstico principal CID-10 F30-F39
# Deux mille ans plus tard, le code aura fini

# Instalación (una sola vez):
# install.packages(c("remotes", "dplyr"))
# remotes::install_github("rfsaldanha/microdatasus")

library(microdatasus)
library(dplyr)


ufs <- c("AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", "MA", "MT",
         "MS", "MG", "PA", "PB", "PR", "PE", "PI", "RJ", "RN", "RS", "RO",
         "RR", "SC", "SP", "SE", "TO")

malla <- expand.grid(uf = ufs, mes = 1:12, anio = 2024:2025,
                     stringsAsFactors = FALSE)

dir_partes <- file.path("datos", "partes")
dir.create(dir_partes, recursive = TRUE, showWarnings = FALSE)

ruta_parte <- function(uf, anio, mes) {
  file.path(dir_partes, sprintf("%s_%d_%02d.rds", uf, anio, mes))
}

for (i in seq_len(nrow(malla))) {
  uf   <- malla$uf[i]
  anio <- malla$anio[i]
  mes  <- malla$mes[i]
  destino <- ruta_parte(uf, anio, mes)
  if (file.exists(destino)) next

  message(sprintf("[%d/%d] %s %d-%02d", i, nrow(malla), uf, anio, mes))

  datos <- tryCatch(
    fetch_datasus(
      year_start = anio, month_start = mes,
      year_end = anio, month_end = mes,
      uf = uf, information_system = "SIH-RD",
      stop_on_error = TRUE, timeout = 600, quiet = TRUE
    ),
    error = function(e) {
      message("  Error: ", conditionMessage(e))
      NULL
    }
  )

  # NULL = no se pudo leer; no se guarda, para reintentar después
  if (is.null(datos)) next

  # Se filtra de inmediato para no acumular millones de filas en memoria
  datos %>%
    filter(grepl("^F3[0-9]", DIAG_PRINC)) %>%
    mutate(uf_archivo = uf, anio_archivo = anio, mes_archivo = mes) %>%
    saveRDS(destino)

  rm(datos)
  invisible(gc())
}

# Le code a pris tellement de temps que j'ai appris le francais
# C'est une blague, je savais deja un peu

# Verificación de cobertura: 27 estados x 24 meses = 648 archivos
faltan <- malla[!file.exists(ruta_parte(malla$uf, malla$anio, malla$mes)), ]

if (nrow(faltan) > 0) {
  print(faltan)
  stop(sprintf("Faltan %d de %d archivos. Vuelve a correr el script.",
               nrow(faltan), nrow(malla)))
}

base <- bind_rows(lapply(
  ruta_parte(malla$uf, malla$anio, malla$mes), readRDS
))
saveRDS(base, file.path("datos", "sih_f30_f39.rds"))

cat("Filas:", nrow(base), "\n")
cat("N_AIH distintos:", n_distinct(base$N_AIH), "\n")
print(count(base, substr(DIAG_PRINC, 1, 3), name = "filas"))
