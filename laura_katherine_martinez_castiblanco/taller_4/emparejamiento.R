# Emparejamientos, evaluación y muestra para revisión (lo llama construir_objetos.R)
for (f in c("config.R", "scraper.R", "comparables.R", "texto.R")) source(f, encoding = "UTF-8")
con <- dbConnect(SQLite(), CFG$db_path)
co <- dbReadTable(con, "corpus_anuncios"); at <- dbReadTable(con, "atributos_texto")
ref <- dbReadTable(con, "referencia_emparejamiento")
nombre <- function(id) co$producto_raw[match(id, co$id_anuncio)]
P <- puntuar_pares(at, nombre(at$id_anuncio))

# Referencia: mismo EAN o mismo producto comparable (solo para evaluar)
ref <- ref[ref$id_anuncio %in% at$id_anuncio, ]; ref$ean <- sub("^0+", "", ref$ean)
llave <- function(a, b) paste(pmin(a, b), pmax(a, b), sep = "~")
pos_de <- function(col) {
  x <- data.frame(id = ref$id_anuncio, k = ref[[col]]); x <- x[!is.na(x$k), ]; m <- merge(x, x, by = "k")
  m <- m[sub("\\|.*", "", m$id.x) < sub("\\|.*", "", m$id.y), ]; llave(m$id.x, m$id.y)
}
pos <- unique(c(pos_de("ean"), pos_de("clave_comparable")))
tiene <- function(id, col) !is.na(ref[[col]][match(id, ref$id_anuncio)])
evaluable <- function(x) (tiene(x$a, "ean") & tiene(x$b, "ean")) |
  (tiene(x$a, "clave_comparable") & tiene(x$b, "clave_comparable"))
metricas <- function(x, positivos = pos) {
  x <- x[evaluable(x), ]; tp <- sum(llave(x$a, x$b) %in% positivos)
  pr <- tp / max(nrow(x), 1); re <- tp / max(length(positivos), 1)
  data.frame(precision = pr, recall = re, f1 = if (tp) 2 * pr * re / (pr + re) else 0, propuestos = nrow(x))
}
g <- expand.grid(umbral = seq(0.2, 0.9, 0.05), medida = c("coseno", "jaccard"), reglas = c(TRUE, FALSE),
                 stringsAsFactors = FALSE)
curva <- cbind(g, do.call(rbind, Map(function(u, m, r) metricas(emparejar(P, u, m, r)), g$umbral, g$medida, g$reglas)))
dir.create("objetos", showWarnings = FALSE)
write.csv(curva, "objetos/curva_emparejamiento.csv", row.names = FALSE)

E <- emparejar(P)
cat("Positivos de referencia:", length(pos), "\n")
print(curva[ave(curva$f1, curva$medida, curva$reglas, FUN = max) == curva$f1, ])
s <- vapply(strsplit(pos, "~"), function(z) paste(sort(sub("\\|.*", "", z)), collapse = " - "), "")
E2 <- emparejar(P, 0.80, "jaccard", FALSE)   # alternativa sin reglas, para comparar
for (p in unique(s)) {
  cat("\n", p, "(referencia:", sum(s == p), "pares)\n")
  print(rbind(coseno_con_reglas = metricas(E[E$par == p, ], pos[s == p]),
              jaccard_sin_reglas = metricas(E2[E2$par == p, ], pos[s == p])))
}
cat("\nPares sin código de barras ni comparable (PriceSmart): no evaluables; propuestos:",
    sum(!evaluable(E)), "\n")
# Falsos negativos: ¿qué regla los bloqueó?
fn <- setdiff(pos, llave(E$a, E$b)); z <- do.call(rbind, strsplit(fn, "~"))
if (length(fn)) {
  A <- at[match(z[, 1], at$id_anuncio), ]; B <- at[match(z[, 2], at$id_anuncio), ]
  ne <- function(x, y) is.na(x) | is.na(y) | x != y
  Fl <- data.frame(marca = ne(A$marca, B$marca), variante = ne(A$variante, B$variante),
    unidades = ne(A$unidades, B$unidades),
    contenido = is.na(A$contenido) | is.na(B$contenido) | abs(A$contenido - B$contenido) > 0.01 * pmax(A$contenido, B$contenido))
  cat("\nFalsos negativos:", length(fn), "\n"); print(colSums(Fl))
  write.csv(cbind(nombre_a = nombre(z[, 1]), nombre_b = nombre(z[, 2]), Fl, marca_a = A$marca, marca_b = B$marca,
                  var_a = A$variante, var_b = B$variante, cont_a = A$contenido, cont_b = B$contenido),
            "objetos/falsos_negativos.csv", row.names = FALSE, fileEncoding = "UTF-8")
}
# Productos (grupos conectados) por número de comercios
ids <- unique(c(E$a, E$b)); gr <- setNames(ids, ids)
for (i in seq_len(nrow(E))) gr[gr == gr[[E$b[i]]]] <- gr[[E$a[i]]]
nc <- tapply(sub("\\|.*", "", names(gr)), gr, function(x) length(unique(x)))
nuevo <- !tapply(tiene(names(gr), "clave_comparable"), gr, any)
cat("\nProductos NUEVOS por número de comercios:\n"); print(table(nc[nuevo]))

# Muestra para revisar a mano (nunca se sobrescribe)
if (!file.exists("revision_pares.csv")) {
  set.seed(2026)
  N <- E[!(tiene(E$a, "clave_comparable") & tiene(E$b, "clave_comparable")), ]
  desac <- N[evaluable(N) & !llave(N$a, N$b) %in% pos, ]
  tres <- E[gr[E$a] %in% names(nc)[nc >= 3 & nuevo], ]   # todos los pares de productos en 3 comercios (van a la canasta)
  m <- rbind(tres, head(N, 12), head(N[order(N$puntaje), ], 12), head(desac, 10),
             N[sample(nrow(N), min(15, nrow(N))), ])
  m <- m[!duplicated(llave(m$a, m$b)), ]
  write.csv(data.frame(a = m$a, nombre_a = nombre(m$a), b = m$b, nombre_b = nombre(m$b),
                       puntaje = round(m$puntaje, 3), correcto = NA),
            "revision_pares.csv", row.names = FALSE, na = "", fileEncoding = "UTF-8")
}
rv <- read.csv("revision_pares.csv", fileEncoding = "UTF-8")
# Pares nuevos de productos en 3 comercios que aún no están en la revisión (se agregan sin tocar las marcas)
pend <- E[gr[E$a] %in% names(nc)[nc >= 3 & nuevo] & !llave(E$a, E$b) %in% llave(rv$a, rv$b), ]
if (nrow(pend)) {
  rv <- rbind(rv, data.frame(a = pend$a, nombre_a = nombre(pend$a), b = pend$b, nombre_b = nombre(pend$b),
                             puntaje = round(pend$puntaje, 3), correcto = NA))
  write.csv(rv, "revision_pares.csv", row.names = FALSE, na = "", fileEncoding = "UTF-8")
  cat("Pares NUEVOS para revisar en revision_pares.csv:", nrow(pend), "\n")
}
v <- rv$correcto[match(llave(E$a, E$b), llave(rv$a, rv$b))]
estado <- ifelse(is.na(v), "propuesta", ifelse(v == 1, "validada", "rechazada"))
dbWriteTable(con, "emparejamientos_auto", data.frame(anuncio_a = E$a, anuncio_b = E$b,
  puntaje = round(E$puntaje, 4), metodo = "coseno_char_tfidf+reglas", estado = estado), overwrite = TRUE)
# Productos NUEVOS con pares validados en 3 o más comercios: alimentan la canasta (los comparables ya están en v_comparables)
val <- E[estado == "validada", ]
grupos <- data.frame(id_grupo = character(), id_anuncio = character(), n_comercios = integer(), etiqueta = character())
if (nrow(val)) {
  ids <- unique(c(val$a, val$b)); g <- setNames(ids, ids)
  for (i in seq_len(nrow(val))) g[g == g[[val$b[i]]]] <- g[[val$a[i]]]
  nc <- tapply(sub("\\|.*", "", names(g)), g, function(x) length(unique(x)))
  conref <- tapply(tiene(names(g), "clave_comparable"), g, any)
  buenos <- names(nc)[nc >= 3 & !conref]; m <- names(g)[g %in% buenos]
  if (length(m)) {
    et <- tapply(m, g[m], function(x) { y <- x[grepl("^Éxito", x)]; nombre(if (length(y)) y[1] else x[1]) })
    grupos <- data.frame(id_grupo = sprintf("G%03d", match(g[m], buenos)), id_anuncio = m,
                         n_comercios = as.integer(nc[g[m]]), etiqueta = as.character(et[g[m]]))
  }
}
dbWriteTable(con, "grupos_emparejados", grupos, overwrite = TRUE)
cat("Grupos validados en 3 o más comercios (a la canasta):", length(unique(grupos$id_grupo)), "\n")
dbDisconnect(con)
if (any(!is.na(rv$correcto))) cat("Precisión en la revisión manual:", mean(rv$correcto, na.rm = TRUE), "\n")
