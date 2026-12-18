x <- read.csv("datos_procesados/evaluacion_consultas.csv", stringsAsFactors = FALSE, fileEncoding = "UTF-8-BOM")
stopifnot(nrow(x) == 80, !anyNA(x$relevante), all(x$relevante %in% c(0, 1)))

calcular <- function(z) {
  z <- z[order(z$posicion), ]
  stopifnot(nrow(z) == 5, identical(as.integer(z$posicion), 1:5))
  relevantes <- z$posicion[z$relevante == 1]
  data.frame(
    consulta = z$consulta[1],
    estrategia = z$estrategia[1],
    relevantes_top5 = sum(z$relevante),
    precision_5 = mean(z$relevante),
    rr_5 = if (length(relevantes)) 1 / min(relevantes) else 0,
    sin_resultados = sum(is.na(z$identificador_anuncio) | z$identificador_anuncio == "")
  )
}

metodos <- c("palabras", "caracteres")
partes <- split(x, interaction(x$consulta, x$estrategia, drop = TRUE))
stopifnot(length(partes) == 16)
res <- do.call(rbind, lapply(partes, calcular))
res <- res[order(match(res$consulta, unique(x$consulta)), match(res$estrategia, metodos)), ]
row.names(res) <- NULL
resumen <- do.call(rbind, lapply(metodos, function(m) {
  z <- res[res$estrategia == m, ]
  data.frame(
    estrategia = m,
    consultas = nrow(z),
    relevantes_top5 = sum(z$relevantes_top5),
    precision_5_promedio = mean(z$precision_5),
    mrr_5 = mean(z$rr_5),
    resultados_vacios = sum(z$sin_resultados)
  )
}))

write.csv(res, "datos_procesados/metricas_por_consulta_t4.csv", row.names = FALSE, na = "")
write.csv(resumen, "datos_procesados/resumen_metricas_buscador_t4.csv", row.names = FALSE, na = "")
print(res)
print(resumen)
