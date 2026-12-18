# construir_objetos.R ---------------------------------------------------------
# Reconstruye los objetos precalculados del Taller 4 desde la base:
#   objetos/indice_busqueda.rds y las tablas textos_proc y atributos_texto.
# Uso, desde la carpeta taller_4:
#   Rscript scripts/construir_objetos.R
# o en la consola de R: source("scripts/construir_objetos.R", encoding = "UTF-8")

source("texto.R", encoding = "UTF-8")
RUTA_BD <- "comparador_precios.sqlite"
stopifnot(file.exists(RUTA_BD))

r <- construir_objetos(RUTA_BD, dir_objetos = "objetos", escribir_bd = TRUE)

cat("Anuncios indexados:", length(r$indice$ids), "\n")
cat("Tiempo de construccion:", r$segundos, "s\n")
cat("Archivo:", file.path("objetos", "indice_busqueda.rds"),
    "(", round(file.size(file.path("objetos", "indice_busqueda.rds")) / 1024, 1), "KB )\n")
cat("Tablas escritas en la base: textos_proc, atributos_texto\n\n")
print(r$indice$diagnostico, row.names = FALSE)
