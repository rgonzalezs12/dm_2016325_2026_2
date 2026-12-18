library(DBI)
library(RSQLite)

archivo <- if (file.exists("comparador_precios_taller2.sqlite")) {
  "comparador_precios_taller2.sqlite"
} else {
  "comparador_precios.sqlite"
}
if (!file.exists(archivo)) stop("No se encontro la base SQLite en la carpeta del proyecto")

con <- dbConnect(SQLite(), archivo, flags = SQLITE_RO)
corpus <- dbGetQuery(con, "
SELECT p.comercio, p.sku, p.nombre AS nombre_original,
       p.marca AS marca_original, p.subcategoria AS subcategoria_sitio,
       o.descripcion_original, o.precio AS ultimo_precio,
       o.fecha_consulta AS ultima_fecha, o.url
FROM productos p
LEFT JOIN observaciones o ON o.id = (
  SELECT o2.id FROM observaciones o2
  WHERE o2.comercio = p.comercio AND o2.sku = p.sku
  ORDER BY o2.fecha_consulta DESC, o2.id DESC LIMIT 1
)
ORDER BY p.comercio, p.nombre
")
dbDisconnect(con)

limpiar_html <- function(x) {
  if (is.na(x) || !nzchar(x)) return("")
  if (grepl("<[[:alpha:]/][^>]*>", x)) {
    x <- tryCatch(xml2::xml_text(xml2::read_html(paste0("<html><body>", x, "</body></html>"))),
                  error = function(e) gsub("<[^>]+>", " ", x))
  }
  trimws(gsub("[[:space:]]+", " ", x))
}

corpus$descripcion_original[is.na(corpus$descripcion_original)] <- ""
corpus$descripcion_plana <- vapply(corpus$descripcion_original, limpiar_html, character(1))
corpus$descripcion_con_html <- grepl("<[[:alpha:]/][^>]*>", corpus$descripcion_original)
corpus$descripcion_repite_nombre <- tolower(trimws(corpus$descripcion_plana)) ==
  tolower(trimws(corpus$nombre_original))
corpus$marca_faltante <- is.na(corpus$marca_original) | !nzchar(trimws(corpus$marca_original))
corpus$texto_nombre <- trimws(gsub("[[:space:]]+", " ", corpus$nombre_original))
corpus$longitud_nombre <- nchar(corpus$texto_nombre)
corpus$numero_palabras <- lengths(strsplit(corpus$texto_nombre, "[[:space:]]+"))

dir.create("datos_procesados", showWarnings = FALSE)
write.csv(corpus, "datos_procesados/corpus_t4.csv", row.names = FALSE, fileEncoding = "UTF-8")

comercios <- unique(corpus$comercio)
resumen <- do.call(rbind, lapply(comercios, function(tienda) {
  x <- corpus[corpus$comercio == tienda, ]
  data.frame(
    comercio = tienda,
    anuncios = nrow(x),
    marca_faltante = sum(x$marca_faltante),
    descripcion_con_html = sum(x$descripcion_con_html),
    descripcion_repite_nombre = sum(x$descripcion_repite_nombre),
    mediana_caracteres_nombre = median(x$longitud_nombre)
  )
}))
write.csv(resumen, "datos_procesados/resumen_corpus_t4.csv", row.names = FALSE, fileEncoding = "UTF-8")
print(resumen, row.names = FALSE)
cat("\nTotal de anuncios:", nrow(corpus), "\n")
cat("Archivo creado: datos_procesados/corpus_t4.csv\n")
