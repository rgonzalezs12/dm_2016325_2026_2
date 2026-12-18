# =============================================================================
# precalcular_texto.R — Taller 4
# Reconstruye con un solo comando todos los objetos de texto a partir de la base:
#
#   Rscript precalcular_texto.R            (desde la carpeta taller_4/)
#   source("precalcular_texto.R")          (desde R)
#
# Escribe:
#   - tablas nuevas en comparador_precios.sqlite: corpus_texto, atributos_texto,
#     emparejamientos_auto, temas_texto (no toca las tablas de los talleres 1 y 2,
#     salvo conservar el estado 'validada'/'rechazada' de emparejamientos_auto)
#   - modelo_texto.rds: vocabulario, matrices dispersas, gazetteer, LSA y temas
# La aplicación solo lee estos objetos; no reconstruye nada en cada búsqueda.
# =============================================================================
suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
  library(Matrix)
  library(irlba)
  library(cluster)
})
DIR_T4 <- getOption("comparador.dir", ".")
# Las pruebas del Taller 2 dejan options(comparador.dir = "..") en la sesión;
# si ahí no está el módulo de texto, se usa la carpeta de trabajo.
if (!file.exists(file.path(DIR_T4, "texto.R"))) DIR_T4 <- "."
source(file.path(DIR_T4, "texto.R"), encoding = "UTF-8")

RUTA_DB     <- file.path(DIR_T4, "comparador_precios.sqlite")
RUTA_MODELO <- file.path(DIR_T4, "modelo_texto.rds")
UMBRAL_EMPAREJAMIENTO <- 0.30    # máx. F1 con precisión >= 0,90 (documento, sección 6.1)
PESO_MODELO <- 0.6
# k fijo: la silueta crece hasta k = 12-14 con diferencias de centésimas
# (0,332 frente a 0,340), y el máximo cambia entre computadores por diferencias
# numéricas de irlba. Se fija k = 14, el máximo observado en la máquina de la
# entrega, con grupos interpretables (documento, sección 7).
K_TEMAS <- 14
# Nombres asignados por el estudiante tras revisar términos y ejemplos de cada
# grupo (en el orden estable de la numeración; ver documento, sección 7)
NOMBRES_TEMAS <- c(
  "Gafas Foster Grant (3 comercios)",        #  1
  "Soluciones para lentes de contacto",      #  2
  "Gafas Euro Vision",                       #  3
  "Lentes de contacto Acuvue",               #  4
  "Gafas Zoom To Go",                        #  5
  "Gafas Saju y accesorios",                 #  6
  "Gafas Foster Grant con color (Farmatodo)",#  7
  "Lentes de contacto Soflens",              #  8
  "Lentes de contacto Air Optix y Oasys",    #  9
  "Gafas E Z Reader",                        # 10
  "Gafas Essentials",                        # 11
  "Gafas Magnivision",                       # 12
  "Gafas Redpo (Redireaders)",               # 13
  "Gafas Sofía Vergara"                      # 14
)
DIM_LSA <- 60
SEMILLA <- 2016325

# -----------------------------------------------------------------------------
# Corpus: un documento por anuncio de la categoría (no por observación).
# Texto: nombre + marca publicada + presentación + descripción del último
# texto_original. Los campos de identificación (EAN, SKU, INVIMA) no entran.
# -----------------------------------------------------------------------------
leer_corpus <- function(con) {
  d <- dbGetQuery(con, "
    WITH ult AS (
      SELECT comercio, sku, texto_original, url,
             ROW_NUMBER() OVER (PARTITION BY comercio, sku ORDER BY fecha_hora_consulta DESC) AS rn
      FROM observaciones WHERE descartada = 0
    )
    SELECT a.comercio, a.sku, a.nombre_original AS nombre, a.marca_original,
           a.subcategoria_sitio, a.subcategoria_std, u.texto_original, u.url
    FROM anuncios a JOIN ult u ON u.comercio = a.comercio AND u.sku = a.sku AND u.rn = 1
    WHERE a.en_categoria = 1
    ORDER BY a.comercio, a.sku")
  partes <- strsplit(d$texto_original, " | ", fixed = TRUE)
  # VTEX (Locatel, Colsubsidio): nombre | presentación | descripción
  # Farmatodo: nombre | descripción
  d$presentacion <- vapply(seq_along(partes), function(k) {
    p <- partes[[k]]
    if (d$comercio[k] != "farmatodo" && length(p) >= 3) trimws(p[2]) else NA_character_
  }, character(1))
  d$descripcion <- vapply(seq_along(partes), function(k) {
    p <- partes[[k]]
    if (length(p) < 2) return("")
    trimws(p[length(p)])
  }, character(1))
  d$presentacion[!is.na(d$presentacion) & !nzchar(d$presentacion)] <- NA
  d$doc_id <- paste(d$comercio, d$sku, sep = ":")
  d$texto_doc <- paste(d$nombre, ifelse(is.na(d$marca_original), "", d$marca_original),
                       ifelse(is.na(d$presentacion), "", d$presentacion))
  d
}

# Descripción limpia: sin HTML ni identificadores, sin repetir el nombre y
# sin las frases genéricas que comparten muchos anuncios (advertencias,
# "Características y propiedades", etc.). Una frase que aparece en 10 o más
# anuncios no distingue productos y se elimina.
descripcion_util <- function(desc, nombre_norm, max_palabras = 40) {
  x <- normalizar_texto(desc, hasta = "unicode_tildes")
  frases <- lapply(strsplit(x, "(?<=[.!?:])\\s+|\\s{2,}", perl = TRUE), trimws)
  todas <- normalizar_texto(unlist(frases))
  f <- table(todas[nzchar(todas)])
  comunes <- names(f)[f >= 10]
  vapply(seq_along(frases), function(k) {
    fr <- normalizar_texto(frases[[k]])
    fr <- fr[nzchar(fr) & !(fr %in% comunes) & fr != nombre_norm[k]]
    pal <- unlist(strsplit(paste(fr, collapse = " "), " "))
    paste(head(pal, max_palabras), collapse = " ")
  }, character(1))
}

construir_modelo <- function(con) {
  t0 <- Sys.time()
  corpus <- leer_corpus(con)
  gaz <- construir_gazetteer(corpus$marca_original)
  # palabras genéricas del corpus: las de la lista + las que están en más del
  # 8 % de los nombres
  tn <- tokenizar(corpus$nombre, raiz = FALSE)
  df_nom <- table(unlist(lapply(tn, unique))) / nrow(corpus)
  genericas <- union(GENERICAS, names(df_nom)[df_nom > 0.08 & !grepl("\\d", names(df_nom))])
  atr <- extraer_atributos(corpus, gaz, genericas)
  atr$comercio <- corpus$comercio

  nombre_norm <- normalizar_texto(corpus$texto_doc)
  desc_norm <- descripcion_util(corpus$descripcion, normalizar_texto(corpus$nombre))
  corpus$texto_norm <- str_squish(paste(nombre_norm, desc_norm))
  corpus$nombre_norm <- nombre_norm
  corpus$descripcion_norm <- desc_norm

  protegidas <- unique(unlist(strsplit(gaz$variante, " ")))
  tok <- con_bigramas(tokenizar(corpus$texto_norm, protegidas = protegidas, ya_normalizado = TRUE))
  # Sin tope superior de frecuencia: "gafas" y "lectura" están en más de la
  # mitad de los anuncios, y quitarlas dejaría sin resultados la consulta más
  # común ("gafas de lectura"). El IDF ya les da poco peso.
  tfidf <- ajustar_tfidf(tok, min_df = 2, max_df_prop = 1)
  bm25 <- ajustar_bm25(tfidf$conteos)

  # Vocabulario completo (sin filtrar) para la corrección ortográfica
  tok_uni <- tokenizar(corpus$texto_norm, stopwords = FALSE, raiz = FALSE, ya_normalizado = TRUE)
  vocab <- vocabulario(tok_uni)

  # Emparejamiento: n-gramas de caracteres (3-5) sobre el nombre completo y
  # sobre el "modelo" (nombre sin marca, medidas, graduación ni palabras
  # genéricas). Puntaje = PESO_MODELO * coseno(modelo) + (1 - PESO_MODELO) * coseno(nombre)
  ng <- ngramas_caracteres(nombre_norm)
  modelo_ng <- ajustar_tfidf(ng, min_df = 2, max_df_prop = 0.6)
  S_nombre <- tcrossprod(modelo_ng$X)
  ng_mod <- ngramas_caracteres(atr$modelo)
  modelo_ng_mod <- ajustar_tfidf(ng_mod, min_df = 1, max_df_prop = 0.6)
  S_modelo <- tcrossprod(modelo_ng_mod$X)
  S <- PESO_MODELO * S_modelo + (1 - PESO_MODELO) * S_nombre
  S <- drop0(S * (S >= 0.15))

  emp <- emparejar(S, atr, UMBRAL_EMPAREJAMIENTO)

  # Temas: LSA sobre TF-IDF de palabras + k-means en el espacio reducido
  set.seed(SEMILLA)
  lsa <- irlba(tfidf$X, nv = DIM_LSA)
  Z <- lsa$u %*% diag(lsa$d)
  Z <- Z / pmax(sqrt(rowSums(Z^2)), 1e-12)
  ks <- 4:14
  sil <- sapply(ks, function(k) {
    km <- kmeans(Z, centers = k, nstart = 20, iter.max = 100)
    mean(silhouette(km$cluster, dist(Z))[, 3])
  })
  k <- if (is.null(K_TEMAS)) ks[which.max(sil)] else K_TEMAS
  set.seed(SEMILLA)
  km <- kmeans(Z, centers = k, nstart = 50, iter.max = 100)
  # Numeración estable: los grupos se numeran según el primer anuncio (en el
  # orden comercio, sku) que contienen, para que los nombres no dependan de la
  # numeración arbitraria de k-means.
  orden <- unique(km$cluster)
  km$cluster <- match(km$cluster, orden)
  temas <- describir_temas(tfidf, km$cluster, corpus)

  list(
    creado = format(Sys.time(), "%Y-%m-%dT%H:%M:%S"),
    segundos = as.numeric(difftime(Sys.time(), t0, units = "secs")),
    firma_base = firma_corpus(con),
    corpus = corpus[, c("doc_id", "comercio", "sku", "nombre", "marca_original", "presentacion",
                        "subcategoria_sitio", "subcategoria_std", "url", "nombre_norm",
                        "descripcion_norm", "texto_norm")],
    gaz = gaz, atributos = atr, protegidas = protegidas,
    tfidf = tfidf[c("terminos", "idf", "N", "min_df", "max_df_prop", "X", "conteos")],
    bm25 = bm25, vocab = vocab,
    ngramas = list(terminos = modelo_ng$terminos, idf = modelo_ng$idf, X = modelo_ng$X),
    similitud = S, emparejamiento = emp, umbral = UMBRAL_EMPAREJAMIENTO,
    lsa = list(v = lsa$v, d = lsa$d), silueta = data.frame(k = ks, silueta = sil),
    temas = temas, cluster = km$cluster
  )
}

# Términos con mayor TF-IDF medio en cada grupo + nombre automático provisional
# (el nombre definitivo se revisa a mano en el documento: NOMBRES_TEMAS)
describir_temas <- function(tfidf, cl, corpus, n = 8) {
  X <- tfidf$X
  uni <- !grepl("_", tfidf$terminos)
  do.call(rbind, lapply(sort(unique(cl)), function(g) {
    m <- as.vector(colMeans(X[cl == g, , drop = FALSE]))
    m[!uni] <- 0
    top <- tfidf$terminos[order(-m)][1:n]
    data.frame(tema = g, n_anuncios = sum(cl == g),
               terminos = paste(top, collapse = ", "),
               ejemplo = corpus$nombre[cl == g][1], stringsAsFactors = FALSE)
  }))
}

firma_corpus <- function(con) {
  dbGetQuery(con, "SELECT COUNT(*) || '-' || COALESCE(MAX(rowid), 0) AS f
                   FROM anuncios WHERE en_categoria = 1")$f
}

# -----------------------------------------------------------------------------
# Escritura en la base (tablas propias del Taller 4)
# -----------------------------------------------------------------------------
guardar_en_base <- function(con, m, nombres_temas = NULL) {
  a <- m$atributos
  dbWithTransaction(con, {
    dbWriteTable(con, "corpus_texto", data.frame(
      comercio = m$corpus$comercio, sku = m$corpus$sku,
      nombre_norm = m$corpus$nombre_norm, descripcion_norm = m$corpus$descripcion_norm,
      texto_norm = m$corpus$texto_norm), overwrite = TRUE)
    dbWriteTable(con, "atributos_texto", data.frame(
      comercio = m$corpus$comercio, sku = m$corpus$sku, marca = a$marca,
      contenido = a$contenido, unidad = a$unidad, n_unidades = a$n_unidades,
      contenido_unitario = a$contenido_unitario, graduacion = a$graduacion,
      color = a$color, genero = a$genero, variante = a$variante), overwrite = TRUE)
    tema_nombre <- if (is.null(nombres_temas)) paste("Grupo", m$cluster) else nombres_temas[m$cluster]
    dbWriteTable(con, "temas_texto", data.frame(
      comercio = m$corpus$comercio, sku = m$corpus$sku, tema = m$cluster,
      tema_nombre = tema_nombre), overwrite = TRUE)

    # emparejamientos: se conserva el estado de revisiones anteriores
    p <- m$emparejamiento$propuestos
    nuevos <- data.frame(
      comercio_a = m$corpus$comercio[p$i], sku_a = m$corpus$sku[p$i],
      comercio_b = m$corpus$comercio[p$j], sku_b = m$corpus$sku[p$j],
      puntaje = round(p$puntaje, 4), metodo = sprintf("ngramas3-5+reglas (umbral %.2f)", m$umbral),
      estado = "propuesta", fecha = m$creado, stringsAsFactors = FALSE)
    if (dbExistsTable(con, "emparejamientos_auto")) {
      prev <- dbGetQuery(con, "SELECT comercio_a, sku_a, comercio_b, sku_b, estado
                               FROM emparejamientos_auto WHERE estado <> 'propuesta'")
      k_n <- paste(nuevos$comercio_a, nuevos$sku_a, nuevos$comercio_b, nuevos$sku_b)
      k_p <- paste(prev$comercio_a, prev$sku_a, prev$comercio_b, prev$sku_b)
      nuevos$estado[k_n %in% k_p] <- prev$estado[match(k_n[k_n %in% k_p], k_p)]
      # las revisiones de pares que el método ya no propone se conservan
      faltan <- prev[!(k_p %in% k_n), ]
      if (nrow(faltan) > 0) {
        nuevos <- rbind(nuevos, data.frame(faltan[, 1:4], puntaje = NA_real_,
                                           metodo = "revisión manual previa", estado = faltan$estado,
                                           fecha = m$creado))
      }
    }
    dbWriteTable(con, "emparejamientos_auto", nuevos, overwrite = TRUE)
  })
}

precalcular <- function(ruta_db = RUTA_DB, ruta_modelo = RUTA_MODELO, nombres_temas = NULL) {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con))
  dbExecute(con, "PRAGMA busy_timeout = 10000")
  m <- construir_modelo(con)
  if (is.null(nombres_temas) && exists("NOMBRES_TEMAS")) nombres_temas <- NOMBRES_TEMAS
  if (!is.null(nombres_temas) && length(nombres_temas) == nrow(m$temas)) {
    m$temas$nombre <- nombres_temas
  } else {
    m$temas$nombre <- paste("Grupo", m$temas$tema)
  }
  guardar_en_base(con, m, m$temas$nombre)
  saveRDS(m, ruta_modelo, compress = "xz")
  message(sprintf("Modelo de texto: %d anuncios, %d términos, %d pares propuestos, %d temas (%.1f s). %s (%.1f MB)",
                  nrow(m$corpus), length(m$tfidf$terminos), nrow(m$emparejamiento$propuestos),
                  nrow(m$temas), m$segundos, ruta_modelo, file.size(ruta_modelo) / 1e6))
  invisible(m)
}

if (sys.nframe() == 0L) precalcular()
