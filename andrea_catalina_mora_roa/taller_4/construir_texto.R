# Reconstruye TODOS los objetos precalculados del Taller 4 a partir de la base, con un solo comando:
#
#     Rscript construir_texto.R
#
# Escribe en la base (tablas propias, sin tocar las de los talleres anteriores): textos_procesados,
# atributos_texto, emparejamientos_auto, productos_auto, productos_auto_anuncios, temas y temas_anuncio.
# Escribe en modelos/indice_texto.rds: vocabularios, matrices dispersas, idf, diccionario de marcas y
# vocabulario del corrector.
#
# Lee además, si existen, las revisiones a mano de revision/ para fijar el estado de cada emparejamiento.
# Es idempotente. La actualización de precios (actualizacion.R) llama a construir_texto() al terminar, así
# que los anuncios nuevos quedan disponibles en el buscador sin otro paso.

if (!exists("construir_indice")) source("texto.R", encoding = "UTF-8")
if (!exists("crear_tablas_taller4")) source("esquema.R", encoding = "UTF-8")

ruta_indice <- function(ruta_db = "comparador_precios.sqlite") file.path(dirname(ruta_db), "modelos", "indice_texto.rds")

# Nombres de los temas, puestos al leer sus términos y sus anuncios. Cada grupo recibe el nombre cuyos
# términos más se le parecen (Jaccard); si ninguno llega a 0,25 se usan sus tres primeros términos.
DIM_TEMAS <- 8L; K_TEMAS <- 13L
NOMBRES_TEMAS <- c(
  "Acetaminofén en tabletas (solo o con opioide)" = "acetaminofen oral_solido hidrocodona codeina hioscina",
  "Acetaminofén o dipirona con cafeína" = "cafeina acetaminofen dipirona isometepteno oral_solido",
  "Ibuprofeno en tabletas y cápsulas" = "ibuprofeno oral_solido metocarbamol fem hioscina",
  "Ibuprofeno con cafeína y migraña" = "cafeina ibuprofeno migrana cuello espalda",
  "Naproxeno" = "naproxeno oral_solido hidrocodona",
  "Naproxeno con cafeína" = "naproxeno cafeina muscular analgesico acetaminofen",
  "Aspirina y ácido acetilsalicílico" = "acetilsalicilico",
  "Jarabes y gotas (niños)" = "oral_liquido nino acetaminofen",
  "Diclofenaco en gel o aerosol" = "diclofenaco uso_en_piel",
  "Diclofenaco oral e inyectable" = "diclofenaco inyectable tramadol",
  "Cremas y geles musculares" = "uso_en_piel salicilato ketoprofeno mentol piroxicam",
  "Coxibs y flurbiprofeno" = "etoricoxib oral_solido celecoxib flurbiprofeno",
  "Meloxicam, tramadol e inyectables" = "meloxicam inyectable dipirona tramadol dexketoprofeno")

nombrar_temas <- function(terminos) {
  ref <- strsplit(NOMBRES_TEMAS, " "); libres <- names(ref); out <- rep(NA_character_, length(terminos))
  t6 <- lapply(strsplit(terminos, ", "), head, 5)
  J <- sapply(ref, function(r) vapply(t6, function(t) { w <- rev(seq_along(t)); sum(w[t %in% r]) / sum(w) * length(intersect(t, r)) / length(r) }, numeric(1)))
  J <- matrix(J, nrow = length(terminos), dimnames = list(NULL, names(ref)))
  while (any(is.na(out)) && max(J) >= 0.25) {
    m <- which(J == max(J), arr.ind = TRUE)[1, ]
    out[m[1]] <- colnames(J)[m[2]]; J[m[1], ] <- -1; J[, m[2]] <- -1
  }
  ifelse(is.na(out), vapply(t6, function(t) paste(head(t, 3), collapse = ", "), character(1)), out)
}

# Estado de cada par: validada o rechazada si hay una revisión; si no, propuesta
estado_pares <- function(p, dir_revision = "revision") {
  p$estado <- "propuesta"; p$validado_por <- NA_character_
  leer <- function(f) if (file.exists(file.path(dir_revision, f))) read.csv(file.path(dir_revision, f), encoding = "UTF-8", stringsAsFactors = FALSE)
  k <- paste(p$anuncio_a, p$anuncio_b)
  for (x in list(list(leer("referencia_pares.csv"), "mismo_producto", "referencia (EAN revisado)"),
                 list(leer("pares_revisados.csv"), "correcto", "revisión del par"))) {
    r <- x[[1]]; if (is.null(r)) next
    r <- r[!is.na(r[[x[[2]]]]), ]; m <- match(k, paste(r$anuncio_a, r$anuncio_b)); h <- !is.na(m)
    p$estado[h] <- ifelse(r[[x[[2]]]][m[h]] == 1, "validada", "rechazada"); p$validado_por[h] <- x[[3]]
  }
  p
}

# Productos presentes en los tres comercios por emparejamientos validados y que no estaban entre los
# comparables del Taller 2: son los que se agregan a la canasta.
productos_nuevos <- function(p, d, atr, ya_comparables, n_comercios = 3L) {
  v <- p[p$estado == "validada", ]
  if (!nrow(v)) return(NULL)
  g <- grupos_de_pares(v, setNames(d$comercio, d$anuncio_id))
  g <- g[g$n_comercios == n_comercios & g$consistente == 1, ]
  g <- g[!(g$grupo %in% g$grupo[g$anuncio_id %in% ya_comparables]), ]
  if (!nrow(g)) return(NULL)
  g$nombre <- d$nombre_original[match(g$anuncio_id, d$anuncio_id)]
  a <- atr[match(g$anuncio_id, atr$anuncio_id), ]
  g$contenido_total <- a$contenido_total; g$unidad <- a$unidad
  do.call(rbind, lapply(split(g, g$grupo), function(x) data.frame(
    producto_id = sprintf("AUTO%05d", min(x$anuncio_id)), descripcion = x$nombre[which.max(nchar(x$nombre))],
    contenido_total = x$contenido_total[1], unidad_norm = x$unidad[1], anuncio_id = x$anuncio_id, stringsAsFactors = FALSE)))
}

construir_texto <- function(ruta_db = "comparador_precios.sqlite", dir_revision = "revision", avisar = message) {
  t0 <- Sys.time()
  con <- dbConnect(RSQLite::SQLite(), ruta_db); on.exit(dbDisconnect(con))
  dbExecute(con, "PRAGMA busy_timeout = 30000")
  dbWithTransaction(con, { crear_tablas_taller4(con); crear_vistas(con) })

  d <- leer_corpus(con); ahora <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S")
  avisar(sprintf("corpus: %d anuncios", nrow(d)))
  gaz <- construir_gazetteer(d); atr <- extraer_atributos(d, gaz)
  indice <- construir_indice(d, atr, gaz)
  avisar(sprintf("índice: %d palabras, %d n-gramas de caracteres", length(indice$vocab_w), length(indice$vocab_c)))

  pares <- estado_pares(emparejar(puntuar_pares(d, atr), UMBRAL_EMPAREJAR), dir_revision)
  comparables <- dbGetQuery(con, "SELECT DISTINCT o.anuncio_id FROM obs_comparable oc JOIN observaciones o ON o.obs_id = oc.obs_id
                                  WHERE oc.comparable = 1")$anuncio_id
  nuevos <- productos_nuevos(pares, d, atr, comparables)
  avisar(sprintf("emparejamientos: %d pares; %d productos nuevos en los tres comercios", nrow(pares),
                 if (is.null(nuevos)) 0L else length(unique(nuevos$producto_id))))

  R <- representacion_temas(d, atr, gaz, DIM_TEMAS); km <- kmeans_temas(R$X, K_TEMAS)
  tt <- terminos_tema(R$W, km$cluster); tt$nombre <- nombrar_temas(tt$terminos); s <- silueta(R$X, km$cluster)

  tk <- tokenizar(d$nombre_original)
  textos <- data.frame(anuncio_id = d$anuncio_id, texto_normalizado = normalizar_medidas(d$nombre_norm_txt),
                       tokens = vapply(tk, paste, character(1), collapse = " "), n_tokens = lengths(tk),
                       principio_texto = d$principio_txt, presentacion_texto = trimws(paste(d$presentacion_txt, d$formula)),
                       descripcion_limpia = d$descripcion_limpia, actualizado = ahora)
  guardar <- function(tabla, x) { dbExecute(con, paste("DELETE FROM", tabla)); if (!is.null(x) && nrow(x)) dbAppendTable(con, tabla, x) }
  dbWithTransaction(con, {
    guardar("textos_procesados", textos)
    guardar("atributos_texto", atr)
    guardar("emparejamientos_auto", data.frame(
      anuncio_a = pares$anuncio_a, anuncio_b = pares$anuncio_b, comercio_a = pares$comercio_a, comercio_b = pares$comercio_b,
      puntaje = round(pares$puntaje, 4), sim_texto = round(pares$sim_texto, 4), sim_atributos = round(pares$sim_atributos, 4),
      metodo = "coseno TF-IDF de n-gramas + reglas de atributos", motivo = pares$motivo, estado = pares$estado,
      validado_por = pares$validado_por, actualizado = ahora))
    guardar("productos_auto_anuncios", NULL)
    guardar("productos_auto", if (!is.null(nuevos)) unique(nuevos[, c("producto_id", "descripcion", "contenido_total", "unidad_norm")]))
    guardar("productos_auto_anuncios", if (!is.null(nuevos)) nuevos[, c("producto_id", "anuncio_id")])
    guardar("temas_anuncio", NULL)
    guardar("temas", data.frame(tema_id = tt$tema, nombre = tt$nombre, terminos = tt$terminos, n_anuncios = as.integer(table(km$cluster))))
    guardar("temas_anuncio", data.frame(anuncio_id = d$anuncio_id, tema_id = unname(km$cluster), silueta = round(s, 4)))
  })
  f <- ruta_indice(ruta_db); dir.create(dirname(f), showWarnings = FALSE)
  saveRDS(indice, f)
  avisar(sprintf("listo en %.1f s: %s (%.0f KB)", as.numeric(difftime(Sys.time(), t0, units = "secs")), f, file.size(f) / 1024))
  invisible(list(corpus = d, atributos = atr, pares = pares, nuevos = nuevos, temas = tt))
}

if (sys.nframe() == 0L) construir_texto()
