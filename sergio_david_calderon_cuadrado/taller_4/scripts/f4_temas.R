# f4_temas.R ------------------------------------------------------------------
# Fase 4: agrupacion por temas (LSA + K-means).
#   - eleccion de K (silueta media con coseno, K = 3 a 10)
#   - terminos y ejemplos de cada tema con el K vigente (K_TEMAS en texto.R)
#   - tabla cruzada tema x subcategoria del comercio y tema x comercio
#   - precio mediano por tema y comercio
#   - plantilla revision/nombres_temas.csv para nombrar los temas
# Requiere objetos/indice_busqueda.rds (scripts/construir_objetos.R).

source("texto.R", encoding = "UTF-8")
RUTA_BD <- "comparador_precios.sqlite"
RUTA_NOMBRES <- "revision/nombres_temas.csv"
indice <- readRDS(file.path("objetos", "indice_busqueda.rds"))
con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
docs <- documentos_corpus(con)
precios <- tryCatch(DBI::dbGetQuery(con, "SELECT id_anuncio, precio FROM v_ultimo_precio"),
                    error = function(e) NULL)
DBI::dbDisconnect(con)

tt <- texto_temas(docs$texto_doc, indice$atributos$marca)
lsa <- matriz_lsa(tt)
cat("== Representacion para temas ==\n")
cat("Texto sin marca, medidas ni envases; stemming; min_df = 2 ->", lsa$terminos, "terminos\n")
cat("LSA con", ncol(lsa$Z), "dimensiones: varianza explicada",
    round(100 * sum(lsa$varianza), 1), "%\n")

cat("\n== Eleccion de K (silueta media, coseno) ==\n")
sil <- data.frame(k = 3:10, silueta = vapply(3:10, function(k) round(silueta_media(lsa$Z, agrupar_temas(lsa$Z, k)), 3), numeric(1)))
sil$tamano_menor <- vapply(sil$k, function(k) min(table(agrupar_temas(lsa$Z, k))), integer(1))
print(sil, row.names = FALSE)
cat("K vigente (K_TEMAS en texto.R):", K_TEMAS, "\n")

tema <- agrupar_temas(lsa$Z, K_TEMAS)
term <- terminos_tema(tt, tema)
cat("\n== Temas con K =", K_TEMAS, "==\n")
print(term, row.names = FALSE)

cat("\n== Ejemplos por tema (4 al azar, semilla fija) ==\n")
set.seed(4242)
for (g in sort(unique(tema))) {
  ix <- which(tema == g); ix <- ix[sample.int(length(ix), min(4, length(ix)))]
  cat("\nTema", g, "\n"); cat(paste0("  - ", substr(docs$texto_doc[ix], 1, 80)), sep = "\n")
}

cat("\n== Tema x subcategoria del comercio (subcategoria_std) ==\n")
print(table(tema = tema, subcategoria = docs$subcategoria_std, useNA = "ifany"))
cat("\n== Tema x comercio ==\n")
print(table(tema = tema, comercio = docs$comercio))

if (!is.null(precios)) {
  d <- merge(data.frame(id_anuncio = docs$id_anuncio, tema = tema, comercio = docs$comercio), precios)
  cat("\n== Precio mediano (COP) por tema y comercio ==\n")
  print(tapply(d$precio, list(tema = d$tema, comercio = d$comercio), stats::median))
}

if (!file.exists(RUTA_NOMBRES)) {
  dir.create("revision", showWarnings = FALSE)
  utils::write.csv(data.frame(tema = term$tema, anuncios = term$anuncios, terminos = term$terminos, nombre = NA),
                   RUTA_NOMBRES, row.names = FALSE, fileEncoding = "UTF-8", na = "")
  cat("\nPlantilla creada:", RUTA_NOMBRES, "(columna nombre vacia)\n")
}
