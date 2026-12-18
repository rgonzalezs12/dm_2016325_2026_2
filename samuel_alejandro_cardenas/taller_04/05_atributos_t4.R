source("texto.R")

ruta <- "datos_procesados/corpus_normalizado_t4.csv"
if (!file.exists(ruta)) stop("Ejecuta primero source('02_normalizacion_t4.R')")
corpus <- read.csv(ruta, stringsAsFactors = FALSE, fileEncoding = "UTF-8")

diccionario <- crear_diccionario_marcas(corpus$marca_original)
atributos <- extraer_atributos_t4(corpus$nombre_original, diccionario)
resultado <- cbind(corpus[, c("comercio", "sku", "nombre_original")], atributos)
resultado$precio_unitario_extraido <- ifelse(
  is.finite(resultado$contenido_total_extraido) & resultado$contenido_total_extraido > 0,
  round(corpus$ultimo_precio / resultado$contenido_total_extraido, 2), NA_real_
)

dir.create("datos_procesados", showWarnings = FALSE)
write.csv(resultado, "datos_procesados/atributos_texto_t4.csv", row.names = FALSE, na = "")
write.csv(data.frame(marca = diccionario), "datos_procesados/diccionario_marcas_t4.csv", row.names = FALSE)

cat("\nEXTRACCION DE ATRIBUTOS\n")
cat("Anuncios:", nrow(resultado), "\n")
cat("Marca identificada:", sum(!is.na(resultado$marca_extraida)), "\n")
cat("Presentacion identificada:", sum(!is.na(resultado$contenido_total_extraido)), "\n")
cat("Variante identificada:", sum(!is.na(resultado$variante_extraida)), "\n\n")
print(head(resultado[, c("comercio", "nombre_original", "marca_extraida",
                          "variante_extraida", "unidades_paquete",
                          "contenido_total_extraido", "unidad_extraida")], 12), row.names = FALSE)
cat("\nArchivo creado: datos_procesados/atributos_texto_t4.csv\n")
cat("Revisaremos los atributos antes de guardarlos en SQLite.\n")
