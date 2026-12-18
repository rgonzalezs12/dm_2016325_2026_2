source("texto.R")

ruta <- "datos_procesados/corpus_normalizado_t4.csv"
if (!file.exists(ruta)) stop("Ejecuta primero source('02_normalizacion_t4.R')")
if (!requireNamespace("Matrix", quietly = TRUE)) stop("Falta instalar Matrix")

corpus <- read.csv(ruta, stringsAsFactors = FALSE, fileEncoding = "UTF-8", check.names = FALSE)
stopifnot(nrow(corpus) > 0, all(c("comercio", "sku", "nombre_original", "texto_normalizado", "ultimo_precio") %in% names(corpus)))

base <- if (file.exists("comparador_precios_taller2.sqlite")) {
  "comparador_precios_taller2.sqlite"
} else {
  "comparador_precios.sqlite"
}
if (!file.exists(base)) stop("No se encontró la base SQLite")

con <- DBI::dbConnect(RSQLite::SQLite(), base, flags = RSQLite::SQLITE_RO)
productos <- tryCatch(
  DBI::dbGetQuery(con, "SELECT comercio, sku, contenido_total, unidad_normalizada FROM productos"),
  finally = DBI::dbDisconnect(con)
)
clave <- paste(corpus$comercio, corpus$sku, sep = "|")
pos <- match(clave, paste(productos$comercio, productos$sku, sep = "|"))
corpus$contenido_total <- as.numeric(productos$contenido_total[pos])
corpus$unidad_normalizada <- productos$unidad_normalizada[pos]
corpus$precio_unitario <- ifelse(
  is.finite(corpus$contenido_total) & corpus$contenido_total > 0,
  round(corpus$ultimo_precio / corpus$contenido_total, 2), NA_real_
)

cat("Construyendo índices TF-IDF...\n")
modelo <- list(
  corpus = corpus,
  palabras = crear_indice_tfidf(corpus$texto_normalizado, metodo = "palabras"),
  caracteres = crear_indice_tfidf(corpus$texto_normalizado, metodo = "caracteres", ngram = 3L)
)

dir.create("datos_procesados", showWarnings = FALSE)
saveRDS(modelo, "datos_procesados/indice_buscador_t4.rds", compress = "xz")

reporte <- data.frame(
  metodo = c("TF-IDF palabras", "TF-IDF caracteres (3-gramas)"),
  documentos = c(nrow(modelo$palabras$matriz), nrow(modelo$caracteres$matriz)),
  vocabulario = c(ncol(modelo$palabras$matriz), ncol(modelo$caracteres$matriz)),
  entradas_no_cero = c(length(modelo$palabras$matriz@x), length(modelo$caracteres$matriz@x)),
  densidad = c(
    length(modelo$palabras$matriz@x) / prod(dim(modelo$palabras$matriz)),
    length(modelo$caracteres$matriz@x) / prod(dim(modelo$caracteres$matriz))
  )
)
write.csv(reporte, "datos_procesados/reporte_vectores_t4.csv", row.names = FALSE)
print(reporte, row.names = FALSE)
cat("Índice creado: datos_procesados/indice_buscador_t4.rds\n")
