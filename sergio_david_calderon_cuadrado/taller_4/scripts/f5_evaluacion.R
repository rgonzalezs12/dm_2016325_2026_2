# f5_evaluacion.R -------------------------------------------------------------
# Evaluacion del buscador (punto 8).
# Entradas escritas ANTES de ver resultados:
#   revision/criterio_relevancia.md   criterio de relevancia
#   revision/consultas.csv            columnas: consulta, tipo
# Paso 1 (sin marcas): crea revision/marcas_relevancia.csv con los pares
#   (consulta, anuncio) distintos que aparecen en el top 5 de alguna
#   estrategia, sin estrategia, posicion ni puntaje (marcado a ciegas).
# Paso 2 (con marcas): arma evaluacion_consultas.csv
#   (consulta, estrategia, posicion, id_anuncio, relevante) y calcula
#   Precision@5 y MRR@5 por consulta y estrategia.
# Requiere objetos/indice_busqueda.rds.

source("texto.R", encoding = "UTF-8")
RUTA_BD <- "comparador_precios.sqlite"
RUTA_CONSULTAS <- "revision/consultas.csv"
RUTA_MARCAS <- "revision/marcas_relevancia.csv"
K <- 5

stopifnot(file.exists(RUTA_CONSULTAS), file.exists("revision/criterio_relevancia.md"))
indice <- readRDS(file.path("objetos", "indice_busqueda.rds"))
con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
docs <- documentos_corpus(con)
DBI::dbDisconnect(con)
q <- utils::read.csv(RUTA_CONSULTAS, encoding = "UTF-8", stringsAsFactors = FALSE)
cat("Consultas:", nrow(q), "\n"); print(q, row.names = FALSE)

# top 5 de cada consulta y estrategia (con la correccion activada, como en la app)
res <- do.call(rbind, lapply(seq_len(nrow(q)), function(i) do.call(rbind, lapply(ESTRATEGIAS, function(e) {
  r <- buscar(q$consulta[i], indice, e, n = K)
  if (nrow(r) == 0) return(data.frame(consulta = q$consulta[i], estrategia = e, posicion = NA_integer_,
                                      id_anuncio = NA_integer_, puntaje = NA_real_,
                                      consulta_usada = ""))
  data.frame(consulta = q$consulta[i], estrategia = e, posicion = r$posicion, id_anuncio = r$id_anuncio,
             puntaje = r$puntaje, consulta_usada = attr(r, "consulta_usada"))
}))))

texto <- setNames(docs$texto_doc, docs$id_anuncio)
comercio <- setNames(docs$comercio, docs$id_anuncio)

if (!file.exists(RUTA_MARCAS)) {
  u <- unique(res[!is.na(res$id_anuncio), c("consulta", "id_anuncio")])
  set.seed(4242); u <- u[order(match(u$consulta, q$consulta), sample(nrow(u))), ]
  hoja <- data.frame(consulta = u$consulta, id_anuncio = u$id_anuncio,
                     comercio = comercio[as.character(u$id_anuncio)],
                     anuncio = texto[as.character(u$id_anuncio)], relevante = NA_integer_)
  utils::write.csv(hoja, RUTA_MARCAS, row.names = FALSE, fileEncoding = "UTF-8", na = "")
  cat("\nHoja creada:", RUTA_MARCAS, "(", nrow(hoja), "pares consulta-anuncio a marcar con 1 o 0 )\n")
  cat("Consultas sin resultados por estrategia:\n")
  print(res[is.na(res$id_anuncio), c("consulta", "estrategia")], row.names = FALSE)
  quit(save = "no")
}

m <- utils::read.csv(RUTA_MARCAS, encoding = "UTF-8", stringsAsFactors = FALSE)
falta <- sum(is.na(m$relevante))
if (falta > 0) stop("Faltan ", falta, " marcas en ", RUTA_MARCAS)
res$relevante <- m$relevante[match(paste(res$consulta, res$id_anuncio), paste(m$consulta, m$id_anuncio))]
ev <- res[!is.na(res$id_anuncio), c("consulta", "estrategia", "posicion", "id_anuncio", "relevante")]
utils::write.csv(ev, "evaluacion_consultas.csv", row.names = FALSE, fileEncoding = "UTF-8")
cat("\nGuardado: evaluacion_consultas.csv (", nrow(ev), "filas )\n")

# metricas por consulta y estrategia; una consulta sin resultados aporta P@5 = 0
met <- do.call(rbind, lapply(split(res, list(res$consulta, res$estrategia), drop = TRUE), function(d) {
  rel <- d$relevante[!is.na(d$id_anuncio)]
  rel <- c(rel, rep(0, K - length(rel)))[1:K]
  primero <- which(rel == 1)[1]
  data.frame(consulta = d$consulta[1], estrategia = d$estrategia[1],
             resultados = sum(!is.na(d$id_anuncio)),
             relevantes_top5 = sum(rel), p_at_5 = sum(rel) / K,
             rr_at_5 = if (is.na(primero)) 0 else 1 / primero)
}))
met$tipo <- q$tipo[match(met$consulta, q$consulta)]
fuera <- met$tipo == "fuera de categoria"

cat("\n== Por consulta (P@5 en %, RR@5) ==\n")
tab <- reshape(met[, c("consulta", "tipo", "estrategia", "p_at_5", "rr_at_5", "resultados")],
               idvar = c("consulta", "tipo"), timevar = "estrategia", direction = "wide")
num <- grepl("^p_at_5", names(tab)); tab[num] <- round(100 * tab[num], 1)
num <- grepl("^rr_at_5", names(tab)); tab[num] <- round(tab[num], 3)
print(tab[order(match(tab$consulta, q$consulta)), ], row.names = FALSE)

cat("\n== Promedio sobre las consultas de la categoria (sin la de fuera de categoria) ==\n")
agg <- aggregate(cbind(p_at_5, rr_at_5) ~ estrategia, data = met[!fuera, ], FUN = mean)
agg$p_at_5 <- round(100 * agg$p_at_5, 1); agg$rr_at_5 <- round(agg$rr_at_5, 3)
names(agg) <- c("estrategia", "Precision@5 (%)", "MRR@5")
print(agg, row.names = FALSE)
if (any(fuera)) {
  cat("\nConsulta fuera de categoria: resultados devueltos por estrategia (lo correcto es 0)\n")
  print(met[fuera, c("consulta", "estrategia", "resultados")], row.names = FALSE)
}
utils::write.csv(met, "informe/f5_metricas_consulta.csv", row.names = FALSE, fileEncoding = "UTF-8")

cat("\n== Irrelevantes en las primeras posiciones (para el analisis) ==\n")
ir <- ev[ev$relevante == 0 & ev$posicion <= 2, ]
ir$anuncio <- substr(texto[as.character(ir$id_anuncio)], 1, 60)
print(ir[order(ir$consulta, ir$estrategia, ir$posicion), ], row.names = FALSE)
