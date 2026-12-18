# texto.R · Corpus, normalización y atributos (clase 22). Requiere config.R, scraper.R y comparables.R.
suppressPackageStartupMessages({ library(stringi); library(Matrix) })
STOP <- c("de","del","la","el","los","las","y","en","a","al","por","x","un","una")  # se conservan sin, con, para, no
ABREVIATURAS <- c(azu = "azucar", origi = "original", ori = "original", energizan = "energizante",
                  fuzetea = "fuze tea", cer = "cero", arandanos = "arandano", uvas = "uva", fresas = "fresa",
                  moras = "mora", naranjas = "naranja", manzanas = "manzana", limones = "limon", frutas = "fruta")   # vistas en Comunal
UMBRAL_MARCA <- 0.85   # similitud de Levenshtein para unificar variantes de marca

a_texto_plano <- function(x) {
  x[is.na(x)] <- ""
  i <- grepl("<[a-zA-Z/]|&[#a-zA-Z0-9]+;", x)
  x[i] <- vapply(x[i], function(s) xml2::xml_text(xml2::read_html(paste0("<body>", gsub("<", " <", s), "</body>"))), "")
  x
}
# Quita códigos (fuga de la respuesta) y frases fijas de cada sitio
limpiar_descripcion <- function(x) {
  x <- a_texto_plano(x)
  for (p in c("lleva a casa f.cil.*?compra seguro en (carulla|.xito)(\\.com)?\\.?", "opciones de entrega.*$",
              "\\b(referencia|ean|sku|plu|invima|registro sanitario)\\b\\s*:?\\s*[a-z0-9-]*\\d[a-z0-9-]*", "\\b\\d{8,14}\\b",
              "\\$\\s*[\\d.,]+", "impuestos incluidos|a.adir al carrito|pal' carrito|descripci.n:|(?<= )0(?= )"))
    x <- stri_replace_all_regex(x, p, " ", case_insensitive = TRUE)
  stri_trim_both(stri_replace_all_regex(x, "\\s+", " "))
}
convertir <- function(t, patron, factor, unidad) {
  m <- gregexpr(patron, t, perl = TRUE)
  regmatches(t, m) <- lapply(regmatches(t, m), function(h)
    paste0(round(as.numeric(sub("[^0-9.].*$", "", h)) * factor), unidad, recycle0 = TRUE))
  t
}
normalizar_texto <- function(x) {
  t <- tolower(stri_trans_general(a_texto_plano(x), "NFKC; Latin-ASCII"))
  t <- gsub("(?<=\\d)[.,](?=\\d{3}\\s*(ml|cc|gr?)\\b)", "", t, perl = TRUE)
  t <- gsub("(?<=\\d),(?=\\d)", ".", t, perl = TRUE)
  t <- gsub("*", " x ", t, fixed = TRUE)
  t <- gsub("/?\\s*\\d+(\\.\\d+)?\\s*(fl\\.?\\s*)?oz\\b", " ", t, perl = TRUE)
  t <- convertir(t, "\\d*\\.?\\d+\\s*(?:litros?|lts?|l)\\b", 1000, "ml")
  t <- convertir(t, "\\d*\\.?\\d+\\s*(?:ml|cc|cm3)\\b", 1, "ml")
  t <- convertir(t, "\\d*\\.?\\d+\\s*(?:kg|kilos?)\\b", 1000, "g")
  t <- convertir(t, "\\d*\\.?\\d+\\s*(?:gr|g)\\b", 1, "g")
  t <- gsub("(?:x\\s*)?(?<![\\d.])(\\d{1,3})\\s*(?:unidades|unds|und|uds|ud|un)\\b", " \\1un ", t, perl = TRUE)
  t <- gsub("\\bx\\s*(\\d{1,2})\\b", " \\1un ", t, perl = TRUE)
  t <- gsub("six\\s*pack", " 6un ", t)
  t <- gsub("[^a-z0-9.%+ ]", " ", t)
  t <- gsub("(?<!\\d)\\.|\\.(?!\\d)", " ", t, perl = TRUE)
  for (a in names(ABREVIATURAS)) t <- gsub(paste0("\\b", a, "\\b"), ABREVIATURAS[[a]], t)
  trimws(gsub("\\s+", " ", t))
}
tokenizar <- function(t, quitar_stop = TRUE, stem = TRUE) lapply(strsplit(t, " +"), function(w) {
  if (quitar_stop) w <- w[!w %in% STOP]
  if (stem) { i <- !grepl("\\d", w); w[i] <- SnowballC::wordStem(w[i], "spanish") }
  w
})
# Diccionario de marcas construido del corpus; las variantes se unifican a la forma más frecuente
construir_gazetteer <- function(marcas) {
  m <- normalizar_texto(marcas)
  m <- m[nchar(m) >= 3 & !m %in% c("agua","jugo","bebida","gaseosa","soda","generico","sin marca")]
  v <- names(sort(table(m), decreasing = TRUE)); comp <- gsub(" ", "", v); canon <- v
  for (i in seq_along(v)[-1]) {
    j <- seq_len(i - 1)
    s <- 1 - as.vector(adist(comp[i], comp[j])) / pmax(nchar(comp[i]), nchar(comp[j]))
    if (max(s) >= UMBRAL_MARCA) canon[i] <- canon[which.max(s)]
  }
  data.frame(variante = v, marca = canon)
}
extraer_marca <- function(nombre, gaz, marca_sitio = NA) {
  gaz <- gaz[order(-nchar(gaz$variante)), ]
  mapply(function(t, s) {
    hit <- which(vapply(gaz$variante, function(v) grepl(paste0(" ", v, " "), paste0(" ", t, " "), fixed = TRUE), logical(1)))
    if (!length(hit)) hit <- which(gaz$variante == normalizar_texto(s))
    if (length(hit)) gaz$marca[hit[1]] else NA_character_
  }, normalizar_texto(nombre), rep_len(marca_sitio, length(nombre)), USE.NAMES = FALSE)
}
# Contenido TOTAL y unidades. "(N ml)" al final es el total, salvo que implique envases de menos de 100 ml
extraer_atributos <- function(nombre) {
  t <- normalizar_texto(nombre)
  par <- grepl("\\([^)]*(ml|l|lt|gr?)\\.?\\s*\\)\\s*$", nombre, ignore.case = TRUE)
  do.call(rbind, unname(Map(function(s, p) {
    med <- regmatches(s, gregexpr("\\b[0-9]+(ml|g)\\b", s))[[1]]
    n <- as.integer(stri_match_first_regex(s, "\\b(\\d{1,3})un\\b")[, 2]); if (is.na(n)) n <- 1L
    if (!length(med)) return(data.frame(contenido = if (n > 1) n else NA_real_,
                                        unidad = if (n > 1) "unidad" else NA_character_, unidades = n))
    v <- as.numeric(gsub("\\D", "", med))
    total <- if (p) tail(v, 1) else v[1] * n
    if (p && n > 1 && total / n < 100) total <- total * n
    data.frame(contenido = total, unidad = if (grepl("ml$", med[1])) "mL" else "g", unidades = n)
  }, t, par)))
}
# Categoría del sitio y código de barras desde la copia cruda
datos_raw <- function(archivo, comercio, url) {
  out <- c(categoria = NA_character_, ean = NA_character_)
  if (is.na(archivo) || !file.exists(archivo)) return(out)
  h <- leer_raw(archivo)
  if (comercio == "Supermercado Comunal") {
    id <- stri_match_first_regex(h, "product-id-category-(\\d+)")[, 2]
    if (!is.na(id) && id != "2")   # 2 = "inicio": sin categoría
      out[1] <- stri_match_first_regex(h, paste0("\\.com/", id, "-([a-z0-9-]+)\""))[, 2]
    out[2] <- stri_match_first_regex(url, "-(\\d{12,14})\\.html")[, 2]
  } else {
    bc <- as.character(breadcrumb_ficha(read_html(h)))
    if (length(bc) > 1) out[1] <- bc[length(bc) - 1]
    p <- json_ld_productos(h)
    ref <- if (length(p)) chr_json(p[[1]][["gtin"]] %||% p[[1]][["gtin13"]]) else NA
    if (!is.na(ref)) out[2] <- stri_match_first_regex(h, paste0("\"Ean\":\"(\\d{8,14})\",\"RefId\":\"", ref, "\""))[, 2]
  }
  out
}

# ---- Buscador (clase 23) ----------------------------------------------------
SINONIMOS <- c(energetica = "energizante", energetico = "energizante", tea = "te", zero = "zero sin azucar")
UMBRAL_COSENO <- 0.15
ngramas_car <- function(t, n = 3:4) lapply(paste0(" ", t, " "), function(s)
  unlist(lapply(n, function(k) if (nchar(s) >= k) substring(s, 1:(nchar(s) - k + 1), k:nchar(s)))))
matriz_dt <- function(tk, vocab) {
  j <- match(unlist(tk), vocab); i <- rep(seq_along(tk), lengths(tk)); ok <- !is.na(j)
  Matrix::sparseMatrix(i = i[ok], j = j[ok], x = rep(1, sum(ok)), dims = c(length(tk), length(vocab)))
}
construir_indice <- function(ids, texto_norm, min_df = 2, k1 = 1.2, b = 0.75) {
  tk <- tokenizar(texto_norm); cg <- ngramas_car(texto_norm); N <- length(ids)
  vp <- sort(unique(unlist(tk)))                      # sin filtro: las marcas raras importan
  fc <- table(unlist(lapply(cg, unique))); vc <- names(fc)[fc >= min_df]
  P <- summary(matriz_dt(tk, vp)); dl <- lengths(tk)
  df <- tabulate(P$j, length(vp)); idf <- log(1 + (N - df + 0.5) / (df + 0.5))
  bm25 <- Matrix::sparseMatrix(i = P$i, j = P$j, dims = c(N, length(vp)),
    x = idf[P$j] * P$x * (k1 + 1) / (P$x + k1 * (1 - b + b * dl[P$i] / mean(dl))))
  C <- summary(matriz_dt(cg, vc))
  idf_c <- log((1 + N) / (1 + tabulate(C$j, length(vc)))) + 1
  W <- Matrix::sparseMatrix(i = C$i, j = C$j, x = (1 + log(C$x)) * idf_c[C$j], dims = c(N, length(vc)))
  W <- Matrix::Diagonal(x = 1 / pmax(sqrt(Matrix::rowSums(W^2)), 1e-12)) %*% W
  list(ids = ids, vp = vp, vc = vc, bm25 = bm25, idf_c = idf_c, tfidf_c = W,
       freq = table(unlist(strsplit(texto_norm, " "))))
}
# No corrige números, palabras cortas, palabras del corpus ni marcas
corregir_consulta <- function(q, freq, protegidas = character()) {
  v <- names(freq)[!grepl("\\d", names(freq))]
  paste(vapply(strsplit(q, " ")[[1]], function(p) {
    if (nchar(p) < 4 || grepl("\\d", p) || p %in% c(v, protegidas)) return(p)
    d <- as.vector(adist(p, v))
    if (min(d) > (if (nchar(p) <= 7) 1 else 2)) return(p)
    cand <- v[d == min(d)]; cand[which.max(freq[cand])]
  }, ""), collapse = " ")
}
# estrategia "bm25" (palabras) o "hibrida" (n-gramas de caracteres + sinónimos + atributos)
buscar <- function(q, idx, at, estrategia = "bm25", k = 10, corregir = TRUE, permitidos = NULL) {
  vacio <- data.frame(id_anuncio = character(), puntaje = numeric())
  marcas <- unique(na.omit(at$marca))
  qn <- normalizar_texto(q)
  if (!nzchar(qn)) return(list(consulta = "", resultados = vacio))
  if (corregir) qn <- corregir_consulta(qn, idx$freq, unlist(strsplit(marcas, " ")))
  if (estrategia == "bm25") {
    j <- match(unique(tokenizar(qn)[[1]]), idx$vp); j <- j[!is.na(j)]
    s <- Matrix::rowSums(idx$bm25[, j, drop = FALSE]); valido <- s > 0
  } else {
    w <- strsplit(qn, " ")[[1]]; i <- w %in% names(SINONIMOS); w[i] <- SINONIMOS[w[i]]
    tf <- as.vector(matriz_dt(ngramas_car(paste(w, collapse = " ")), idx$vc)[1, ])
    v <- ifelse(tf > 0, (1 + log(pmax(tf, 1))) * idx$idf_c, 0)
    s <- as.vector(idx$tfidf_c %*% (v / max(sqrt(sum(v^2)), 1e-12))); valido <- s >= UMBRAL_COSENO
    a <- at[match(idx$ids, at$id_anuncio), ]
    qa <- extraer_atributos(qn)
    qm <- extraer_marca(qn, data.frame(variante = marcas, marca = marcas))
    extra <- list()
    if (!is.na(qm)) extra$marca <- a$marca %in% qm
    if (qa$unidad %in% c("mL", "g")) extra$contenido <- a$contenido %in% qa$contenido & a$unidad %in% qa$unidad
    if (length(extra)) s <- 0.6 * s + 0.4 * Reduce(`+`, extra) / length(extra)
  }
  if (!is.null(permitidos)) valido <- valido & idx$ids %in% permitidos
  o <- head(which(valido)[order(-s[valido])], k)
  list(consulta = qn, resultados = data.frame(id_anuncio = idx$ids[o], puntaje = round(s[o], 4)))
}

# ---- Emparejamiento entre comercios (near-duplicates, clase 23) --------------
UMBRAL_PAR <- 0.45   # justificar con objetos/curva_emparejamiento.csv
# Dos variantes son compatibles si difieren solo en datos que los sitios suelen omitir (gas, surtido)
variantes_compatibles <- function(x, y) {
  f <- function(u, v) {
    if (is.na(u) || is.na(v)) return(FALSE)
    p <- strsplit(u, "+", fixed = TRUE)[[1]]; q <- strsplit(v, "+", fixed = TRUE)[[1]]
    d <- c(setdiff(p, q), setdiff(q, p))   # se tolera que un lado omita el dato, no que se contradigan
    all(d %in% c("BASE", "SIN_GAS", "CON_GAS", "SURTIDO")) && !all(c("SIN_GAS", "CON_GAS") %in% d)
  }
  ux <- unique(x); uy <- unique(y)
  outer(ux, uy, Vectorize(f))[match(x, ux), match(y, uy), drop = FALSE]
}
mismo_producto <- function(a, b) {
  igual <- function(k) { m <- outer(a[[k]], b[[k]], "=="); m[is.na(m)] <- FALSE; m }
  cont <- abs(outer(a$contenido, b$contenido, "-")) <= 0.01 * outer(a$contenido, b$contenido, pmax)
  cont[is.na(cont)] <- FALSE
  igual("marca") & variantes_compatibles(a$variante, b$variante) & igual("unidad") & igual("unidades") & cont
}
# Solo usa el nombre y sus atributos; el comercio es el prefijo de id_anuncio
puntuar_pares <- function(at, nombres) {
  nn <- normalizar_texto(nombres); tk <- tokenizar(nn); com <- sub("\\|.*", "", at$id_anuncio)
  W <- construir_indice(at$id_anuncio, nn, min_df = 1)$tfidf_c
  M <- matriz_dt(tk, unique(unlist(tk))); M@x <- rep(1, length(M@x)); n <- Matrix::rowSums(M)
  do.call(rbind, lapply(combn(sort(unique(com)), 2, simplify = FALSE), function(cm) {
    i <- which(com == cm[1]); j <- which(com == cm[2])
    cs <- as.matrix(tcrossprod(W[i, , drop = FALSE], W[j, , drop = FALSE]))
    it <- as.matrix(tcrossprod(M[i, , drop = FALSE], M[j, , drop = FALSE]))
    jac <- it / (outer(n[i], n[j], "+") - it)
    regla <- mismo_producto(at[i, ], at[j, ])
    h <- which(cs >= 0.2 | regla, arr.ind = TRUE)
    data.frame(a = at$id_anuncio[i][h[, 1]], b = at$id_anuncio[j][h[, 2]], coseno = cs[h], jaccard = jac[h],
               regla = regla[h], par = rep(paste(cm, collapse = " - "), nrow(h)))
  }))
}
# Mejor candidato de cada anuncio en cada otro comercio
emparejar <- function(p, umbral = UMBRAL_PAR, medida = "coseno", usar_reglas = TRUE) {
  p$puntaje <- p[[medida]]
  p <- p[p$puntaje >= umbral & (p$regla | !usar_reglas), ]
  p <- p[order(-p$puntaje), ]
  p[!duplicated(paste(p$a, p$par)) | !duplicated(paste(p$b, p$par)), ]
}
