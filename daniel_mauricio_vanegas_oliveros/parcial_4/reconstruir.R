# reconstruir.R - UN SOLO COMANDO (desde taller_4/):
#
#   Rscript reconstruir.R
#
# A partir de productos.sqlite:
#   1. aplica las correcciones de la base del Taller 2 (si faltan),
#   2. reconstruye corpus, atributos, emparejamientos y grupos (tablas),
#   3. guarda el modelo que usa la aplicación en objetos/modelo_texto.rds,
#   4. incorpora las decisiones de revision/ y genera los archivos por revisar.

options(taller2.ejecutar = FALSE)
for (f in c("validacion.R", "scraper.R", "db.R", "sql_consult.R", "texto.R", "indice.R", "revision.R")) {
  suppressPackageStartupMessages(source(f, encoding = "UTF-8"))
}

cat("1. Base del Taller 2 corregida\n")
print(corregir_base_taller2()$ejecuciones)

cat("\n2-3. Objetos de texto\n")
str(reconstruir_texto(), give.attr = FALSE)

cat("\n4. Archivos de revisión manual\n")
print(sincronizar_revision())
