# Utilidades de las pruebas del Taller 4: corpus de juguete con la misma estructura que
# construir_corpus(). Nada de esto toca la base de la entrega.
source("../limpieza.R", encoding = "UTF-8"); source("../texto.R", encoding = "UTF-8")

corpus_juguete <- function(nombres, comercios, marcas = NA_character_, categorias = "/Cuidado oral/") {
  n <- length(nombres)
  cp <- data.frame(anuncio_id = seq_len(n), comercio_id = comercios, nombre_original = nombres,
                   nombre_item_original = NA_character_, marca_original = rep_len(marcas, n),
                   categoria_original = rep_len(categorias, n), seccion_origen = NA_character_,
                   descripcion_original = NA_character_, ficha_tecnica_original = NA_character_,
                   url_producto = paste0("https://ejemplo.test/", seq_len(n)), stringsAsFactors = FALSE)
  cp$nombre <- cp$nombre_original; cp$marca_sitio <- ifelse(is.na(cp$marca_original), "", cp$marca_original)
  cp$ficha <- ""; cp$descripcion <- ""; cp$documento <- paste(cp$nombre, cp$nombre, cp$marca_sitio)
  cp
}
