source("texto.R")

ruta <- "datos_procesados/corpus_t4.csv"
if (!file.exists(ruta)) stop("Ejecuta primero source('01_corpus_t4.R')")

corpus <- read.csv(ruta, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
if (!"nombre_original" %in% names(corpus)) stop("El corpus no tiene la columna nombre_original")

corpus$texto_basico <- texto_basico(corpus$nombre_original)
corpus$texto_normalizado <- normalizar_texto(corpus$nombre_original)
corpus$numero_tokens <- lengths(tokenizar_texto(corpus$texto_normalizado))

etapas <- list(
  Original = corpus$nombre_original,
  Basico = corpus$texto_basico,
  Normalizado = corpus$texto_normalizado
)

reporte <- do.call(rbind, lapply(names(etapas), function(etapa) {
  textos <- etapas[[etapa]]
  data.frame(
    etapa = etapa,
    documentos = length(textos),
    vocabulario = contar_vocabulario(textos),
    textos_distintos = length(unique(textos)),
    mediana_tokens = median(lengths(tokenizar_texto(textos)))
  )
}))

terminos <- unlist(tokenizar_texto(corpus$texto_normalizado), use.names = FALSE)
frecuencias <- sort(table(terminos), decreasing = TRUE)
frecuencias <- data.frame(
  termino = names(frecuencias),
  frecuencia = as.integer(frecuencias),
  row.names = NULL
)

write.csv(corpus, "datos_procesados/corpus_normalizado_t4.csv", row.names = FALSE, fileEncoding = "UTF-8")
write.csv(reporte, "datos_procesados/etapas_normalizacion_t4.csv", row.names = FALSE, fileEncoding = "UTF-8")
write.csv(frecuencias, "datos_procesados/frecuencia_terminos_t4.csv", row.names = FALSE, fileEncoding = "UTF-8")

cat("\nETAPAS DE NORMALIZACION\n")
print(reporte, row.names = FALSE)
cat("\nTERMINOS MAS FRECUENTES\n")
print(head(frecuencias, 15), row.names = FALSE)
cat("\nAnuncios procesados:", nrow(corpus), "\n")
cat("Archivos guardados en datos_procesados/\n")
