# scripts/f1_evaluar_atributos.R --------------------------------------------
# Evalua la extraccion de atributos contra la referencia revisada manualmente.
#
# Donde se ejecuta: consola de R, DESPUES de llenar revision/referencia_atributos.csv
# (pon revisado = 1 en cada fila terminada; solo esas filas se evaluan):
#   source("scripts/f1_evaluar_atributos.R", encoding = "UTF-8")
#
# Solo lee la base y el CSV. Escribe informe/f1_errores_atributos.csv.

source("db.R", encoding = "UTF-8")
source("texto.R", encoding = "UTF-8")
options(width = 150)

con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
# (la conexion es de solo lectura; se cierra al final del script)

docs <- documentos_corpus(con)
gaz  <- construir_gazetteer_marcas(docs$marca_original, umbral = 0.2, adicionales = leer_marcas_adicionales())
atr  <- extraer_atributos(docs, gaz)
atr$nombre_original <- docs$nombre_original

ref <- utils::read.csv("revision/referencia_atributos.csv", encoding = "UTF-8",
                       stringsAsFactors = FALSE, na.strings = c("", "NA"))
cat("Filas en la hoja:", nrow(ref), "| revisadas (revisado = 1):", sum(ref$revisado %in% 1), "\n")
ref <- ref[ref$revisado %in% 1, ]
stopifnot("No hay filas con revisado = 1" = nrow(ref) > 0)

ev <- evaluar_atributos(atr, ref)
cat("\n== Exactitud por atributo (todas las filas revisadas) ==\n"); print(ev$resumen, row.names = FALSE)
cat("Jaccard medio de la variante:", ev$jaccard_variante_medio, "\n")
for (g in c("comparable", "aleatorio")) {
  sub <- ev$resumen[0, ]
  ids <- ref$id_anuncio[ref$grupo == g]
  if (length(ids) == 0) next
  e <- evaluar_atributos(atr, ref[ref$id_anuncio %in% ids, ])
  cat("\n-- Solo", g, "(", length(ids), "anuncios ) --\n"); print(e$resumen, row.names = FALSE)
}
cat("\n== Errores (para el analisis) ==\n")
print(ev$errores, row.names = FALSE)
dir.create("informe", showWarnings = FALSE)
utils::write.csv(ev$errores, "informe/f1_errores_atributos.csv", row.names = FALSE, fileEncoding = "UTF-8")
DBI::dbDisconnect(con)
cat("\nGuardado: informe/f1_errores_atributos.csv\n")