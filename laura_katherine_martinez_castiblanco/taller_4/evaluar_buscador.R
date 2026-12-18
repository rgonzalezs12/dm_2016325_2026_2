# 1.ª vez genera evaluacion_consultas.csv; tras marcar relevante (0/1), calcula las métricas.
# Criterio: relevante = cumple TODO lo pedido (tipo, marca, variante, contenido).
for (f in c("config.R", "scraper.R", "comparables.R", "texto.R")) source(f, encoding = "UTF-8")
q <- read.csv("consultas.csv", fileEncoding = "UTF-8")$consulta
est <- c("bm25", "hibrida")
if (!file.exists("evaluacion_consultas.csv")) {
  con <- dbConnect(SQLite(), CFG$db_path)
  at <- dbReadTable(con, "atributos_texto"); co <- dbReadTable(con, "corpus_anuncios"); dbDisconnect(con)
  idx <- readRDS("objetos/indice.rds"); out <- NULL
  for (x in q) for (e in est) {
    t0 <- Sys.time(); r <- buscar(x, idx, at, e, 5)$resultados
    cat(e, "|", x, "|", round(as.numeric(Sys.time() - t0, units = "secs"), 3), "s |", nrow(r), "resultados\n")
    if (nrow(r)) out <- rbind(out, data.frame(consulta = x, estrategia = e, posicion = seq_len(nrow(r)),
      id_anuncio = r$id_anuncio, nombre = co$producto_raw[match(r$id_anuncio, co$id_anuncio)], relevante = NA))
  }
  write.csv(out, "evaluacion_consultas.csv", row.names = FALSE, na = "", fileEncoding = "UTF-8")
} else {
  m <- read.csv("evaluacion_consultas.csv", fileEncoding = "UTF-8")
  stopifnot(all(m$relevante %in% 0:1))
  res <- expand.grid(consulta = q, estrategia = est, stringsAsFactors = FALSE)
  res[c("p5", "rr")] <- t(mapply(function(x, e) {
    g <- m[m$consulta == x & m$estrategia == e, ]; pos <- g$posicion[g$relevante == 1]
    c(length(pos) / 5, if (length(pos)) 1 / min(pos) else 0)
  }, res$consulta, res$estrategia))
  print(res); print(aggregate(cbind(Precision5 = p5, MRR5 = rr) ~ estrategia, res, mean))
}
