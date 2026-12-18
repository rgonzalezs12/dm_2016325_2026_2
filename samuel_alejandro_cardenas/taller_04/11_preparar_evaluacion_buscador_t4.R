source("texto.R")

ruta <- "datos_procesados/indice_buscador_t4.rds"
if (!file.exists(ruta)) stop("Primero ejecuta 03_buscador_t4.R")
modelo <- readRDS(ruta)

consultas <- data.frame(
  tipo = c("literal", "sinonimo", "error_digitacion", "presentacion", "general", "especifica", "fuera_categoria", "dificil"),
  consulta = c(
    "durex real feel",
    "preservativos today",
    "condnoes durex",
    "condones today x 6",
    "lubricante intimo",
    "condones durex extra seguro caja 3",
    "alimento para perros",
    "lubricante sin fragancia"
  ),
  stringsAsFactors = FALSE
)

# Relevancia: producto que satisface la necesidad expresada, incluyendo marca,
# variante y cantidad si fueron especificadas. Las consultas fuera de la categoria
# no tienen anuncios relevantes. Criterios definidos antes de revisar el ranking.
criterios <- c(
  "Durex, variante Real Feel; no otras variantes.",
  "Preservativos de marca Today; no lubricantes ni pruebas.",
  "Condones de marca Durex, pese a la palabra mal escrita.",
  "Condones Today en paquete de seis unidades; no paquetes de tres.",
  "Lubricante para uso intimo de cualquier marca.",
  "Durex Extra Seguro en caja de tres; no otras variantes o cantidades.",
  "Ningun anuncio de la categoria satisface la consulta.",
  "Lubricante identificado como sin fragancia, neutro o equivalente; no inferir por silencio."
)
consultas$criterio <- criterios

resultados <- list()
i <- 0L
for (q in seq_len(nrow(consultas))) {
  for (metodo in c("palabras", "caracteres")) {
    res <- buscar_tfidf(modelo, consultas$consulta[q], metodo = metodo, n = 5L)
    for (pos in seq_len(5L)) {
      tiene_resultado <- pos <= nrow(res)
      i <- i + 1L
      resultados[[i]] <- data.frame(
        consulta = consultas$consulta[q],
        estrategia = metodo,
        posicion = pos,
        identificador_anuncio = if (tiene_resultado) paste(res$comercio[pos], res$sku[pos], sep = "|") else NA_character_,
        relevante = if (tiene_resultado) NA_integer_ else 0L,
        comercio = if (tiene_resultado) as.character(res$comercio[pos]) else NA_character_,
        nombre_anuncio = if (tiene_resultado) as.character(res$nombre_original[pos]) else NA_character_,
        puntaje = if (tiene_resultado) as.numeric(res$puntaje[pos]) else NA_real_,
        tipo_consulta = consultas$tipo[q],
        criterio = consultas$criterio[q],
        stringsAsFactors = FALSE
      )
    }
  }
}

revision <- do.call(rbind, resultados)
dir.create("datos_procesados", recursive = TRUE, showWarnings = FALSE)
write.csv(consultas, "datos_procesados/consultas_evaluacion_t4.csv", row.names = FALSE, na = "", fileEncoding = "UTF-8")
write.csv(revision, "datos_procesados/evaluacion_consultas_para_revisar_t4.csv", row.names = FALSE, na = "", fileEncoding = "UTF-8")
cat("\nEVALUACION DEL BUSCADOR\n")
cat("Consultas:", nrow(consultas), "\n")
cat("Metodos: palabras y caracteres\n")
cat("Filas preparadas:", nrow(revision), "\n")
cat("Resultados sin anuncio:", sum(is.na(revision$identificador_anuncio)), "\n")
cat("Archivo: datos_procesados/evaluacion_consultas_para_revisar_t4.csv\n")
cat("Las marcas de relevancia estan pendientes de revision; no se han calculado metricas.\n")
