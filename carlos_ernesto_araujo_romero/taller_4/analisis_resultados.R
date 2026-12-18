# =============================================================================
# analisis_resultados.R
# Calcula las tablas y figuras que usa taller_4.Rmd a partir de la base, el
# índice precalculado y los archivos de evaluación revisados a mano.
#   Rscript analisis_resultados.R
# =============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
})

source("texto.R")
source("db.R")

dir.create("output/tablas", recursive = TRUE, showWarnings = FALSE)
dir.create("output/figuras", recursive = TRUE, showWarnings = FALSE)

con <- conectar()
on.exit(desconectar(con), add = TRUE)
indice <- readRDS("data/indice_texto.rds")
resumen <- readRDS("data/resumen_construccion.rds")
docs <- indice$docs

# -----------------------------------------------------------------------------
# Corpus
# -----------------------------------------------------------------------------
corpus <- dbGetQuery(con, "
  SELECT d.id_comercio, c.nombre AS comercio, COUNT(*) AS anuncios,
         SUM(d.n_observaciones) AS observaciones,
         SUM(CASE WHEN d.descripcion_original IS NOT NULL AND TRIM(d.descripcion_original) <> ''
                  THEN 1 ELSE 0 END) AS con_descripcion,
         SUM(d.aporta_descripcion) AS descripcion_aporta,
         SUM(d.es_comparable) AS comparables
    FROM documentos_texto d
    JOIN comercios c ON c.id_comercio = d.id_comercio
   GROUP BY d.id_comercio, c.nombre
   ORDER BY anuncios DESC")
corpus$mediana_nombre <- vapply(corpus$id_comercio, function(x) {
  median(docs$n_chars_nombre[docs$id_comercio == x])
}, numeric(1))
corpus$mediana_texto <- vapply(corpus$id_comercio, function(x) {
  median(docs$n_chars_texto[docs$id_comercio == x])
}, numeric(1))
write.csv(corpus, "output/tablas/corpus.csv", row.names = FALSE)

# Efecto de cada paso de normalización sobre el vocabulario.
textos <- paste(docs$nombre_original, docs$descripcion_original)
textos[is.na(textos)] <- ""
bruto <- unlist(regmatches(tolower(textos),
                           gregexpr("[a-z0-9áéíóúñü]+", textos, perl = TRUE)))
sin_tildes <- unlist(regmatches(
  tolower(iconv(textos, from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")),
  gregexpr("[a-z0-9]+", iconv(textos, from = "UTF-8", to = "ASCII//TRANSLIT", sub = ""), perl = TRUE)))
normal <- tokenizar(textos, ngramas = 1, stopwords = character())
sin_vacias <- tokenizar(textos, ngramas = 1)
con_ngramas <- tokenizar(textos, ngramas = c(1, 2))
vocabulario <- data.frame(
  paso = c("Tokens brutos (minúsculas)", "Sin tildes ni signos", "Sin palabras vacías",
           "Con bigramas (1-2)"),
  terminos = c(length(unique(bruto)), length(unique(sin_tildes)),
               length(unique(unlist(normal))), length(unique(unlist(con_ngramas)))),
  tokens = c(length(bruto), length(sin_tildes), sum(lengths(normal)),
             sum(lengths(con_ngramas))))
write.csv(vocabulario, "output/tablas/vocabulario.csv", row.names = FALSE)

# Calidad del texto original.
original <- dbGetQuery(con, "SELECT texto_original, descripcion_original FROM observaciones
                              WHERE id_comercio IN (SELECT id_comercio FROM comercios WHERE activo = 1)")
texto_original <- paste(original$texto_original, original$descripcion_original)
calidad <- data.frame(
  indicador = c("Anuncios con HTML", "Anuncios con emojis", "Anuncios con caracteres no ASCII",
                "Anuncios con palabras en inglés", "Nombres duplicados en el mismo comercio",
                "Nombres duplicados entre comercios"),
  n = c(sum(grepl("<[^>]+>", texto_original)),
        sum(grepl("[\U0001F300-\U0001FAFF]", texto_original, perl = TRUE)),
        sum(grepl("[^\\x01-\\x7F]", docs$nombre_original, perl = TRUE)),
        sum(grepl("\\b(milk|peanut|gold|bears|cookies|cream|classic|sour|mix|lunch|bag|fruit|adventure)\\b",
                  tolower(docs$nombre_original))),
        resumen$duplicados_mismo_comercio, resumen$duplicados_global))
write.csv(calidad, "output/tablas/calidad_texto.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# Atributos contra la referencia revisada a mano
# -----------------------------------------------------------------------------
referencia <- read.csv("evaluacion/referencia_atributos.csv", stringsAsFactors = FALSE,
                       fileEncoding = "UTF-8")
atributos <- dbGetQuery(con, "
  SELECT d.id_documento, d.nombre_limpio, d.id_comercio,
         a.marca, a.contenido_total, a.contenido_unidad, a.contenido_unidades, a.variante
    FROM documentos_texto d
    LEFT JOIN atributos_texto a ON a.id_documento = d.id_documento")
eval_atr <- merge(referencia, atributos, by = "id_documento", all.x = TRUE)
eval_atr$marca_ok <- !is.na(eval_atr$marca) &
  toupper(trimws(eval_atr$marca)) == toupper(trimws(eval_atr$marca_ref))
eval_atr$contenido_ok <- !is.na(eval_atr$contenido_total) & !is.na(eval_atr$contenido_ref) &
  abs(eval_atr$contenido_total - eval_atr$contenido_ref) <= pmax(0.5, eval_atr$contenido_ref * 0.01)
eval_atr$unidad_ok <- !is.na(eval_atr$contenido_unidad) & !is.na(eval_atr$unidad_ref) &
  eval_atr$contenido_unidad == eval_atr$unidad_ref
eval_atr$unidades_ok <- ifelse(is.na(eval_atr$unidades_ref), NA,
                               !is.na(eval_atr$contenido_unidades) &
                                 eval_atr$contenido_unidades == eval_atr$unidades_ref)
eval_atr$variante_ref_canon <- vapply(eval_atr$variante_ref, function(x) {
  if (is.na(x)) NA_character_ else extraer_variantes(x)
}, character(1))
eval_atr$variante_evaluable <- FALSE
for (i in seq_len(nrow(eval_atr))) {
  if (is.na(eval_atr$variante_ref_canon[i])) next
  toks <- strsplit(eval_atr$variante_ref_canon[i], "|", fixed = TRUE)[[1]]
  n <- normalizar_texto(eval_atr$nombre_limpio[i])
  eval_atr$variante_evaluable[i] <- any(vapply(toks, function(t) {
    grepl(gsub("_", " ", t), n, fixed = TRUE)
  }, logical(1)))
}
eval_atr$variante_ok <- NA
for (i in which(eval_atr$variante_evaluable)) {
  if (is.na(eval_atr$variante[i])) { eval_atr$variante_ok[i] <- FALSE; next }
  a <- strsplit(eval_atr$variante[i], "|", fixed = TRUE)[[1]]
  b <- strsplit(eval_atr$variante_ref_canon[i], "|", fixed = TRUE)[[1]]
  eval_atr$variante_ok[i] <- length(intersect(a, b)) / length(union(a, b)) >= 0.5
}
atributos_tabla <- data.frame(
  atributo = c("Marca o laboratorio", "Contenido total", "Unidad", "Número de unidades",
               "Variante"),
  exactitud = c(mean(eval_atr$marca_ok), mean(eval_atr$contenido_ok),
                mean(eval_atr$unidad_ok), mean(eval_atr$unidades_ok, na.rm = TRUE),
                mean(eval_atr$variante_ok, na.rm = TRUE)),
  n = c(sum(!is.na(eval_atr$marca_ok)), sum(!is.na(eval_atr$contenido_ok)),
        sum(!is.na(eval_atr$unidad_ok)), sum(!is.na(eval_atr$unidades_ok)),
        sum(!is.na(eval_atr$variante_ok))))
write.csv(atributos_tabla, "output/tablas/atributos.csv", row.names = FALSE)
write.csv(eval_atr, "output/tablas/atributos_detalle.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# Emparejamiento
# -----------------------------------------------------------------------------
umbral <- read.csv("data/evaluacion_umbral.csv", stringsAsFactors = FALSE)
revision <- read.csv("evaluacion/pares_revisados.csv", stringsAsFactors = FALSE,
                     fileEncoding = "UTF-8")
revision_tabla <- data.frame(
  estado = c("validadas", "rechazadas", "total"),
  n = c(sum(revision$estado == "validada"), sum(revision$estado == "rechazada"),
        nrow(revision)))
precision_manual <- sum(revision$estado == "validada") / nrow(revision)

grupos <- dbGetQuery(con, "
  SELECT g.id_grupo, MIN(g.n_comercios) AS n_comercios, MIN(g.estado) AS estado
    FROM grupos_auto g GROUP BY g.id_grupo")
grupos_tabla <- data.frame(
  cobertura = c("3 comercios", "2 comercios", "total"),
  grupos = c(sum(grupos$n_comercios == 3), sum(grupos$n_comercios == 2),
             nrow(grupos)),
  validados = c(sum(grupos$n_comercios == 3 & grupos$estado == "validada"),
                sum(grupos$n_comercios == 2 & grupos$estado == "validada"),
                sum(grupos$estado == "validada")))
write.csv(grupos_tabla, "output/tablas/grupos.csv", row.names = FALSE)
write.csv(revision_tabla, "output/tablas/revision_pares.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# Temas
# -----------------------------------------------------------------------------
temas <- dbGetQuery(con, "
  SELECT t.tema, t.nombre_tema, COUNT(*) AS n,
         COUNT(DISTINCT d.id_comercio) AS n_comercios,
         ROUND(AVG(d.precio_cop), 0) AS precio_promedio
    FROM documentos_temas t
    JOIN documentos_texto d ON d.id_documento = t.id_documento
   GROUP BY t.tema, t.nombre_tema ORDER BY t.tema")
temas$terminos <- vapply(temas$tema, function(k) {
  paste(head(names(indice$temas$terminos[[k]]), 8), collapse = ", ")
}, character(1))
temas$porcentaje <- round(100 * temas$n / sum(temas$n), 1)
write.csv(temas, "output/tablas/temas.csv", row.names = FALSE)

cruce <- dbGetQuery(con, "
  SELECT t.nombre_tema, d.subcategoria, COUNT(*) AS n
    FROM documentos_temas t
    JOIN documentos_texto d ON d.id_documento = t.id_documento
   GROUP BY t.nombre_tema, d.subcategoria
   ORDER BY t.nombre_tema, d.subcategoria")
cruce_ancho <- reshape(cruce, idvar = "nombre_tema", timevar = "subcategoria",
                       direction = "wide")
names(cruce_ancho) <- gsub("n\\.", "", names(cruce_ancho))
write.csv(cruce_ancho, "output/tablas/temas_cruce.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# Evaluación del buscador
# -----------------------------------------------------------------------------
consultas <- read.csv("evaluacion/evaluacion_consultas.csv", stringsAsFactors = FALSE,
                      fileEncoding = "UTF-8")
metricas <- do.call(rbind, lapply(split(consultas, list(consultas$consulta, consultas$estrategia)),
                                  function(s) {
  if (nrow(s) == 0) return(NULL)
  p5 <- sum(s$relevante) / 5
  rr <- if (all(s$relevante == 0)) 0 else 1 / min(s$posicion[s$relevante == 1])
  data.frame(consulta = s$consulta[1], estrategia = s$estrategia[1], p5 = p5, mrr = rr)
}))
combinaciones <- expand.grid(consulta = unique(consultas$consulta),
                             estrategia = c("tfidf", "bm25", "caracteres"),
                             stringsAsFactors = FALSE)
metricas <- merge(combinaciones, metricas, by = c("consulta", "estrategia"), all.x = TRUE)
metricas$p5[is.na(metricas$p5)] <- 0
metricas$mrr[is.na(metricas$mrr)] <- 0
metricas <- metricas[order(metricas$consulta, metricas$estrategia), ]
write.csv(metricas, "output/tablas/consultas_metricas.csv", row.names = FALSE)

resumen_consultas <- aggregate(cbind(p5, mrr) ~ estrategia, data = metricas, FUN = mean)
write.csv(resumen_consultas, "output/tablas/consultas_resumen.csv", row.names = FALSE)

# Tiempo de respuesta: 5 repeticiones de las 8 consultas en cada estrategia.
tiempos <- list()
for (e in c("tfidf", "bm25", "caracteres")) {
  for (q in unique(consultas$consulta)) {
    for (rep in seq_len(5)) {
      inicio <- Sys.time()
      buscar(q, indice, e, n = 5, corregir = TRUE)
      tiempos[[length(tiempos) + 1L]] <- data.frame(
        estrategia = e, consulta = q, rep = rep,
        ms = as.numeric(difftime(Sys.time(), inicio, units = "secs")) * 1000)
    }
  }
}
tiempos <- do.call(rbind, tiempos)
tiempos_tabla <- do.call(rbind, lapply(split(tiempos, tiempos$estrategia), function(s) {
  data.frame(estrategia = s$estrategia[1], mediana_ms = median(s$ms),
             p95_ms = quantile(s$ms, 0.95), max_ms = max(s$ms))
}))
write.csv(tiempos_tabla, "output/tablas/tiempos.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# Figuras (base R, sin dependencias adicionales)
# -----------------------------------------------------------------------------
png("output/figuras/longitud.png", width = 1200, height = 700, res = 130)
hist(docs$n_chars_texto, breaks = 40, col = "#1F4E79", border = "white",
     main = "Longitud de los documentos", xlab = "Caracteres del texto procesado",
     ylab = "Anuncios")
abline(v = median(docs$n_chars_texto), col = "#B3122E", lwd = 2, lty = 2)
dev.off()

png("output/figuras/vocabulario.png", width = 1200, height = 700, res = 130)
barplot(vocabulario$terminos, names.arg = c("Brutos", "Sin tildes", "Sin vacías", "Con bigramas"),
        col = "#1F4E79", border = "white", ylab = "Términos únicos",
        main = "Efecto de la normalización sobre el vocabulario")
dev.off()

png("output/figuras/umbral.png", width = 1200, height = 700, res = 130)
matplot(umbral$umbral, cbind(umbral$precision, umbral$recall, umbral$f1),
        type = "b", pch = 19, lty = 1, col = c("#B3122E", "#0F8A4B", "#1F4E79"),
        xlab = "Umbral de emparejamiento", ylab = "Métrica",
        main = "Precisión, exhaustividad y F1 frente al umbral")
legend("topright", legend = c("Precisión", "Exhaustividad", "F1"),
       col = c("#B3122E", "#0F8A4B", "#1F4E79"), pch = 19, lty = 1, bty = "n")
dev.off()

comp <- dbGetQuery(con, "
  SELECT t.nombre_tema, c.nombre AS comercio, COUNT(*) AS n
    FROM documentos_temas t
    JOIN documentos_texto d ON d.id_documento = t.id_documento
    JOIN comercios c ON c.id_comercio = d.id_comercio
   GROUP BY t.nombre_tema, c.nombre")
comp <- reshape(comp, idvar = "nombre_tema", timevar = "comercio", direction = "wide")
names(comp) <- gsub("n\\.", "", names(comp))
mat <- as.matrix(comp[, setdiff(names(comp), "nombre_tema"), drop = FALSE])
mat[is.na(mat)] <- 0
png("output/figuras/temas.png", width = 1300, height = 750, res = 130)
barplot(t(mat), beside = FALSE, col = c("#B3122E", "#E8A200", "#1F5FA8"),
        names.arg = comp$nombre_tema, las = 2, cex.names = 0.75,
        ylab = "Anuncios", main = "Composición de los temas por comercio")
legend("topright", legend = colnames(mat), fill = c("#B3122E", "#E8A200", "#1F5FA8"),
       bty = "n")
dev.off()

png("output/figuras/consultas.png", width = 1300, height = 750, res = 130)
m <- reshape(metricas[, c("consulta", "estrategia", "p5")], idvar = "consulta",
             timevar = "estrategia", direction = "wide")
names(m) <- gsub("p5\\.", "", names(m))
mat <- as.matrix(m[, setdiff(names(m), "consulta"), drop = FALSE])
barplot(t(mat), beside = TRUE, col = c("#1F4E79", "#0F8A4B", "#B3122E"),
        names.arg = substr(m$consulta, 1, 22), las = 2, cex.names = 0.7,
        ylab = "Precision@5", main = "Precision@5 por consulta y estrategia")
legend("topright", legend = colnames(mat), fill = c("#1F4E79", "#0F8A4B", "#B3122E"),
       bty = "n")
dev.off()

# -----------------------------------------------------------------------------
# Tamaños de archivos y objetos
# -----------------------------------------------------------------------------
archivos <- data.frame(
  archivo = c("comparador_precios.sqlite", "data/indice_texto.rds",
              "data/resumen_construccion.rds"),
  mb = round(file.info(c("comparador_precios.sqlite", "data/indice_texto.rds",
                         "data/resumen_construccion.rds"))$size / 1024^2, 2))
write.csv(archivos, "output/tablas/archivos.csv", row.names = FALSE)

resultados <- list(
  corpus = corpus, vocabulario = vocabulario, calidad = calidad,
  atributos = atributos_tabla, atributos_detalle = eval_atr,
  umbral = umbral, revision = revision_tabla, precision_manual = precision_manual,
  grupos = grupos_tabla, temas = temas, cruce = cruce_ancho,
  consultas = consultas, metricas = metricas, resumen_consultas = resumen_consultas,
  tiempos = tiempos_tabla, archivos = archivos,
  resumen = resumen
)
saveRDS(resultados, "data/resultados_taller4.rds", compress = "xz")
write.csv(resumen_consultas, "output/tablas/consultas_resumen.csv", row.names = FALSE)

message("Listo: tablas en output/tablas y figuras en output/figuras.")
