# fase5_evaluacion.R -- Taller 4, Fase 5 (evaluación del buscador). Ejecutar LÍNEA POR LÍNEA desde taller_4/.
# CRITERIO DE RELEVANCIA (escrito ANTES de ver resultados; pégalo en el informe):
#   Un anuncio es relevante (1) si es del tipo de producto pedido y cumple TODAS las condiciones explícitas de la consulta
#   (marca, variante o tono, y presentación -contenido y unidad- cuando se piden). En consultas generales basta el tipo de producto.
#   Un kit o un producto de otro tipo con una palabra en común NO es relevante. Para una consulta fuera de la categoría
#   ningún anuncio es relevante (0 en todos); lo correcto es que el buscador diga que no hay resultados.
source("texto.R", encoding = "UTF-8"); source("db.R", encoding = "UTF-8")
idx <- readRDS("objetos_t4/indice.rds"); corpus <- db_corpus_anuncios(); atr <- db_atributos_texto()
CONSULTAS <- data.frame(tipo = c("literal", "sinonimo", "sinonimo", "error_digitacion", "con_presentacion", "general",
                                 "especifica", "fuera_de_categoria", "ambigua_falla", "con_numero"),
  consulta = c("esmalte masglo gel evolution", "quitaesmalte", "pintauñas vogue", "esmlate vouge efecto gel", "removedor 55 ml",
               "cortaúñas", "esmalte masglo gel evolution linda 13.5 ml", "shampoo anticaspa", "base", "uñas postizas 24 unidades"),
  stringsAsFactors = FALSE)

# A) Top 5 por consulta y estrategia -> evaluacion_consultas.csv (llenas la columna `relevante` con 0 o 1)
filas <- list(); tiempos <- c()
for (q in seq_len(nrow(CONSULTAS))) for (e in names(ESTRATEGIAS)) {
  tt <- system.time(r <- buscar_anuncios(CONSULTAS$consulta[q], idx, e, k = 5))[["elapsed"]]; tiempos <- c(tiempos, tt)
  res <- r$resultados
  if (!nrow(res)) { filas[[length(filas) + 1]] <- data.frame(consulta = CONSULTAS$consulta[q], estrategia = e, posicion = NA, anuncio_id = NA,
        relevante = "", tipo_consulta = CONSULTAS$tipo[q], consulta_usada = r$consulta_usada, puntaje = NA, comercio = "", nombre_original = "(sin resultados)"); next }
  i <- match(res$anuncio_id, atr$anuncio_id)
  filas[[length(filas) + 1]] <- data.frame(consulta = CONSULTAS$consulta[q], estrategia = e, posicion = res$posicion, anuncio_id = res$anuncio_id,
        relevante = "", tipo_consulta = CONSULTAS$tipo[q], consulta_usada = r$consulta_usada, puntaje = res$puntaje, comercio = atr$comercio[i], nombre_original = atr$nom[i])
}
ev <- do.call(rbind, filas)
con <- file("evaluacion_consultas.csv", "wb"); writeBin(as.raw(c(0xEF, 0xBB, 0xBF)), con); close(con)
suppressWarnings(write.table(ev, "evaluacion_consultas.csv", sep = ",", row.names = FALSE, na = "", fileEncoding = "UTF-8", append = TRUE, qmethod = "double"))
cat(sprintf("Tiempo de respuesta por consulta: mediana %.1f ms, máximo %.1f ms (%d consultas)\n", 1000 * median(tiempos), 1000 * max(tiempos), length(tiempos)))

# B) DESPUÉS de marcar `relevante` (0/1) en evaluacion_consultas.csv: Precision@5 y MRR@5
metricas <- function(archivo = "evaluacion_consultas.csv") {
  d <- read.csv(archivo, fileEncoding = "UTF-8", stringsAsFactors = FALSE); d <- d[!is.na(d$posicion), ]
  stopifnot(all(d$relevante %in% c(0, 1)))
  pq <- do.call(rbind, lapply(split(d, list(d$consulta, d$estrategia), drop = TRUE), function(g) {
    g <- g[order(g$posicion), ]; r1 <- which(g$relevante == 1)[1]
    data.frame(consulta = g$consulta[1], tipo = g$tipo_consulta[1], estrategia = g$estrategia[1],
               precision_at_5 = sum(g$relevante) / 5, rr_at_5 = if (is.na(r1)) 0 else 1 / r1) }))
  res <- aggregate(cbind(precision_at_5, rr_at_5) ~ estrategia, pq, mean); names(res)[3] <- "MRR_at_5"
  list(por_consulta = pq, resumen = res)
}
# m <- metricas(); print(m$resumen); print(m$por_consulta)







metricas <- function(archivo = "evaluacion_consultas.csv") {
  d <- read.csv(archivo, fileEncoding = "UTF-8", stringsAsFactors = FALSE)
  d <- d[!is.na(d$posicion), ]
  d$relevante <- suppressWarnings(as.integer(d$relevante))
  stopifnot(all(d$relevante %in% c(0L, 1L)))
  pq <- do.call(rbind, lapply(split(d, list(d$consulta, d$estrategia), drop = TRUE), function(g) {
    g <- g[order(g$posicion), ]
    r1 <- which(g$relevante == 1L)[1]
    data.frame(
      consulta = g$consulta[1],
      tipo = g$tipo_consulta[1],
      estrategia = g$estrategia[1],
      precision_at_5 = sum(g$relevante) / 5,
      rr_at_5 = if (is.na(r1)) 0 else 1 / r1,
      stringsAsFactors = FALSE
    )
  }))
  res <- aggregate(cbind(precision_at_5, rr_at_5) ~ estrategia, pq, mean)
  names(res)[3] <- "MRR_at_5"
  list(por_consulta = pq, resumen = res)
}

m <- metricas()
print(m$resumen)
print(m$por_consulta)
