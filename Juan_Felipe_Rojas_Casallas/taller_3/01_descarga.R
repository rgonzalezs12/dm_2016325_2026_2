# 01_descarga.R - descarga de los archivos SIH-RD de 2024 y 2025 con microdatasus
# Juan Felipe Rojas - 2016325
#
# Son 648 archivos (27 estados x 24 meses) y 28.819.891 internaciones.
# Cada archivo se baja, se guarda completo en data/sih_rd/ como .rds (comprimido
# ocupa poco, todo queda en ~1.2 GB) y en data/log/ queda cuantas filas tenia y
# cuanto se demoro. Con ese log despues se revisa que no falte ningun archivo.
# La enfermedad se filtra despues, en 03_limpieza.R.
#
# Para que no se demore tanto se pueden abrir varias consolas al tiempo, cada
# una con un grupo de estados (yo use 8 grupos, ver README.md):
#   Rscript 01_descarga.R SP
#   Rscript 01_descarga.R MG AP
#   Rscript 01_descarga.R --al-reves SP   (otra consola sobre SP, de dic-2025 hacia atras)
# Sin argumentos baja los 27 estados uno por uno. Si se corta, al correrlo otra
# vez se salta los archivos que ya estan bajados.
#
# data/ esta en .gitignore, los datos no se suben al repositorio.

library(microdatasus)

options(timeout = 900)

estados <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
             "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
             "RS", "SC", "SE", "SP", "TO")
argumentos <- commandArgs(trailingOnly = TRUE)
# con --al-reves recorre estados, años y meses al reves. Sirve para poner una
# consola extra sobre un estado que otra consola va bajando de enero en adelante:
# cada una arranca por un extremo y se encuentran en la mitad.
al_reves <- "--al-reves" %in% argumentos
argumentos <- setdiff(argumentos, "--al-reves")
if (length(argumentos) > 0) estados <- argumentos
anios <- 2024:2025
meses <- 1:12
if (al_reves) {
  estados <- rev(estados)
  anios <- rev(anios)
  meses <- rev(meses)
}

dir.create("data/sih_rd", recursive = TRUE, showWarnings = FALSE)
dir.create("data/log", recursive = TRUE, showWarnings = FALSE)

for (uf in estados) {
  for (anio in anios) {
    for (mes in meses) {
      nombre <- sprintf("RD%s%02d%02d", uf, anio %% 100, mes)
      destino <- file.path("data/sih_rd", paste0(nombre, ".rds"))
      if (file.exists(destino)) next

      inicio <- Sys.time()
      datos <- NULL
      intento <- 1
      # a veces el FTP del DATASUS no responde, se intenta hasta 3 veces
      while (is.null(datos) && intento <= 3) {
        datos <- tryCatch(
          fetch_datasus(year_start = anio, month_start = mes,
                        year_end = anio, month_end = mes, uf = uf,
                        information_system = "SIH-RD", timeout = 900, quiet = TRUE),
          error = function(e) NULL)
        if (is.null(datos) || nrow(datos) == 0) {
          datos <- NULL
          Sys.sleep(20 * intento)
        }
        intento <- intento + 1
      }

      if (is.null(datos)) {
        cat("FALLO", nombre, "\n")
        next
      }
      if (file.exists(destino)) next  # otra consola lo termino primero

      saveRDS(datos, destino)
      segundos <- round(as.numeric(difftime(Sys.time(), inicio, units = "secs")))
      write.csv(data.frame(archivo = nombre, uf = uf, anio = anio, mes = mes,
                           filas = nrow(datos), segundos = segundos,
                           fecha_descarga = format(Sys.time(), "%Y-%m-%d %H:%M")),
                file.path("data/log", paste0(nombre, ".csv")), row.names = FALSE)
      cat(nombre, "-", nrow(datos), "filas -", segundos, "s\n")
      rm(datos)
      invisible(gc())
    }
  }
}

cat("Listo:", length(list.files("data/sih_rd")), "archivos de 648\n")
