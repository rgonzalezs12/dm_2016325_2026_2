# scripts/f1_texto.R ---------------------------------------------------------
# Fase 1 del Taller 4: perfil del corpus, gazetteer de marcas, atributos con
# reglas y hoja de referencia para revisar a mano.
#
# Donde se ejecuta: consola de R, con el proyecto taller_4 abierto:
#   source("scripts/f1_texto.R", encoding = "UTF-8")
#
# SOLO LEE la base (se abre en modo lectura). Lo unico que escribe es
# revision/referencia_atributos.csv, y solo si no existe (no sobrescribe una hoja existente).

source("db.R", encoding = "UTF-8")
source("texto.R", encoding = "UTF-8")
options(width = 150)

con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
# (la conexion es de solo lectura; se cierra al final del script)

docs <- documentos_corpus(con)

# ---- 1. Perfil del corpus (enunciado, seccion 3) --------------------------
perfil <- perfil_corpus(con, docs)
imprimir_perfil(perfil)

# ---- 2. Como se ven los textos crudos (para decidir que campos usar) ------
cat("\n== Muestra de textos crudos (5 por comercio, semilla fija) ==\n")
set.seed(1)
for (cm in unique(docs$comercio)) {
  d <- docs[docs$comercio == cm, ]
  d <- d[sample(nrow(d), min(5, nrow(d))), ]
  cat("\n--", cm, "--\n")
  for (i in seq_len(nrow(d))) {
    cat(sprintf("[%d] nombre: %s\n     presentacion: %s | marca: %s\n     tarjeta: %s\n",
                d$id_anuncio[i], d$nombre_original[i], d$presentacion_original[i],
                d$marca_original[i], substr(gsub("\\s+", " ", d$texto_original[i]), 1, 140)))
  }
}

# ---- 3. Marcas: gazetteer y unificacion (umbral de Levenshtein 0.2) -------
adic <- leer_marcas_adicionales()   # revision/marcas_adicionales.txt (opcional)
gaz <- construir_gazetteer_marcas(docs$marca_original, umbral = 0.2, adicionales = adic)
cat("Marcas adicionales leidas de revision/marcas_adicionales.txt:", length(adic), "\n")
cat("\n== Marcas distintas tras unificar:", length(unique(gaz$canonica)),
    "(escrituras distintas:", nrow(gaz), ") ==\n")
cat("\nEscrituras unificadas por similitud:\n")
print(gaz[gaz$regla != "canonica", ], row.names = FALSE)
cat("\nMarcas canonicas mas frecuentes:\n")
if (nrow(gaz) > 0) {
  top <- aggregate(n ~ canonica, gaz, sum)
  print(head(top[order(-top$n), ], 15), row.names = FALSE)
} else cat("(la base no trae marca_original: se extrae solo desde el texto)\n")

# ---- 4. Atributos con reglas -----------------------------------------------
atr <- extraer_atributos(docs, gaz)
cat("\n== Cobertura de la extraccion (", nrow(atr), "anuncios ) ==\n", sep = " ")
cat("Con marca:", sum(!is.na(atr$marca)), "| fuente:",
    paste(names(table(atr$marca_fuente)), table(atr$marca_fuente), collapse = ", "), "\n")
cat("Con contenido:", sum(!is.na(atr$cantidad_total)), "| por medida:",
    paste(names(table(atr$medida)), table(atr$medida), collapse = ", "), "\n")
cat("Regla que disparo:\n"); print(table(atr$patron, useNA = "ifany"))
cat("Con mas de una medida distinta en el texto (ambiguos):", sum(atr$n_medidas > 1), "\n")
cat("Paquetes multiples (unidades > 1):", sum(atr$unidades > 1, na.rm = TRUE), "\n")

ver <- function(ix, titulo, n = 12) {
  cat("\n--", titulo, "--\n")
  if (length(ix) == 0) { cat("(ninguno)\n"); return(invisible()) }
  ix <- head(ix, n)
  print(data.frame(id = atr$id_anuncio[ix], comercio = docs$comercio[ix],
                   nombre = substr(docs$nombre_original[ix], 1, 70)), row.names = FALSE)
}
ver(which(is.na(atr$cantidad_total)), "Sin contenido (ml, g o unidad) leido")
ver(which(atr$n_medidas > 1), "Mas de una medida distinta")
ver(which(atr$unidades > 1), "Paquetes multiples")
ver(which(is.na(atr$marca)), "Anuncios sin marca identificada", n = 60)

cat("\n== 15 ejemplos al azar: texto -> atributos ==\n")
set.seed(2)
ix <- sort(sample(nrow(docs), min(15, nrow(docs))))
print(data.frame(id = atr$id_anuncio[ix], texto_norm = substr(atr$texto_norm[ix], 1, 55),
                 marca = atr$marca[ix], cant = atr$cantidad_unidad[ix], med = atr$medida[ix],
                 uni = atr$unidades[ix], total = atr$cantidad_total[ix],
                 variante = substr(atr$variante[ix], 1, 30)), row.names = FALSE)

# ---- 5. Hoja de referencia para revisar a mano ------------------------------
dir.create("revision", showWarnings = FALSE)
ruta_hoja <- "revision/referencia_atributos.csv"
if (file.exists(ruta_hoja)) {
  cat("\nHoja de referencia existente, no se sobrescribe:", ruta_hoja, "\n")
} else {
  hoja <- crear_hoja_referencia(con, docs)
  utils::write.csv(hoja, ruta_hoja, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  cat("\nHoja creada:", ruta_hoja, "(", nrow(hoja), "anuncios:",
      sum(hoja$grupo == "comparable"), "comparables +", sum(hoja$grupo == "aleatorio"), "aleatorios )\n")
}
DBI::dbDisconnect(con)