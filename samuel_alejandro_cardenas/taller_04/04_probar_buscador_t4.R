source("texto.R")

ruta <- "datos_procesados/indice_buscador_t4.rds"
if (!file.exists(ruta)) stop("Ejecuta primero source('03_buscador_t4.R')")
modelo <- readRDS(ruta)

consultas <- c("durex real feel 3", "lubricante intimo 100 ml", "condones today 6")

for (consulta in consultas) {
  cat("\nCONSULTA:", consulta, "\n")
  for (metodo in c("palabras", "caracteres")) {
    cat("\nMétodo:", metodo, "\n")
    resultado <- buscar_tfidf(modelo, consulta, metodo = metodo, n = 5L)
    print(resultado[, c("posicion", "puntaje", "comercio", "nombre_original", "ultimo_precio")], row.names = FALSE)
  }
}

cat("\nTiempo de búsqueda (segundos):\n")
print(system.time(buscar_tfidf(modelo, "durex real feel 3", "palabras", 10L))[["elapsed"]])
