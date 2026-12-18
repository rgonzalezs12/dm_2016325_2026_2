# texto.R — Minería de texto sobre los anuncios (Taller 4).
# Minería de Datos (2016325) · UNAL · Categoría: cuidado bucal.
#
# Un solo módulo que usan la aplicación (app.R), el script de reconstrucción
# (construir_objetos.R), el documento (taller_4.qmd) y las pruebas. Nada se duplica.
#
#   1. Corpus      Texto de cada anuncio a partir de los campos originales (sin modificarlos).
#   2. Normalizar  HTML, Unicode, tildes, minúsculas, números con unidad, stopwords, raíz ligera.
#   3. Atributos   Marca (gazetteer + Levenshtein), contenido, unidades, variante (reglas).
#   4. Corrección  Corrección ortográfica de la consulta con distancia de edición.
#   5. Vectores    BM25 sobre palabras y TF-IDF de n-gramas de caracteres (matrices dispersas).
#   6. Buscador    Ranking de anuncios, precio por unidad y opción más barata.
#   7. Pares       Emparejamiento automático entre comercios (similitud + reglas de atributos).
#   8. Temas       NMF sobre TF-IDF de palabras, coherencia y términos por tema.
#   9. Evaluación  Precision@5, MRR@5, precisión, exhaustividad y F1.
#
# Restricción del Taller 4: el EAN, el SKU, el registro INVIMA, `producto_id`,
# `metodo_correspondencia`, `comparable` y la correspondencia manual NO entran a ningún
# método. Solo se leen en las funciones de evaluación. La ficha técnica se filtra con una
# lista blanca de claves descriptivas (CLAVES_FICHA): así no se cuelan `ean` (Olímpica) ni
# `Referencia` (Éxito).

if (!exists("normalizar_texto", mode = "function")) source("limpieza.R", encoding = "UTF-8")
# Matrix se adjunta para que la indexación y los productos de matrices dispersas (S4) funcionen
# también con los objetos leídos de objetos_texto.rds.
suppressPackageStartupMessages(library(Matrix))

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0 || (length(a) == 1 && is.na(a))) b else a

# ===========================================================================
# 1. Corpus
# ===========================================================================

# Claves de la ficha técnica que describen el producto. Todo lo demás (EAN, referencia,
# IVA, vendedor, peso o dimensiones del empaque, garantías) se descarta.
CLAVES_FICHA <- c("Tipo de Cepillo", "Ideal Para", "Tipo de producto", "Tipo de Seda", "Fragancia",
                  "Presentación", "Marca", "Principio activo", "Tipo de Cuidado Oral", "Fabricante",
                  "Género", "Detalles del producto")
# Claves con el contenido neto declarado por el comercio (precio por unidad de medida, PUM).
# Son contenido, no identificadores: se usan solo como respaldo cuando el nombre no lo dice.
CLAVES_PUM <- list(exito = c("Factor Neto PUM", "Unidad de Medida PUM Calculado"),
                   locatel = c("PUM - Medida", "PUM - Unidad de Medida"),
                   olimpica = c("unit_multiplier", "measurement_unit"))

# Texto plano a partir de HTML: quita script/style, etiquetas, entidades y emojis.
ENTIDADES <- c("&nbsp;" = " ", "&amp;" = "&", "&quot;" = "\"", "&#39;" = "'", "&apos;" = "'",
               "&lt;" = "<", "&gt;" = ">", "&aacute;" = "á", "&eacute;" = "é", "&iacute;" = "í",
               "&oacute;" = "ó", "&uacute;" = "ú", "&ntilde;" = "ñ", "&Aacute;" = "Á", "&Eacute;" = "É",
               "&Iacute;" = "Í", "&Oacute;" = "Ó", "&Uacute;" = "Ú", "&Ntilde;" = "Ñ", "&uuml;" = "ü",
               "&reg;" = " ", "&trade;" = " ", "&copy;" = " ", "&deg;" = "°", "&ordm;" = "º")
limpiar_html <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- gsub("(?is)<(script|style|head)\\b.*?</\\1>", " ", x, perl = TRUE)
  x <- gsub("(?s)<!--.*?-->", " ", x, perl = TRUE)
  x <- gsub("<[^>]*>", " ", x, perl = TRUE)
  for (e in names(ENTIDADES)) x <- gsub(e, ENTIDADES[[e]], x, fixed = TRUE)
  x <- gsub("&#(\\d+);", " ", x, perl = TRUE)                       # entidades numéricas restantes
  x <- stringi::stri_replace_all_regex(x, "[\\p{So}\\p{Cs}\\p{Co}\\x{FE0F}\\x{200D}]", " ")  # emojis
  trimws(gsub("\\s+", " ", x, perl = TRUE))
}
tiene_html <- function(x) !is.na(x) & grepl("<[a-zA-Z!/][^>]*>|&[a-z]+;", x, perl = TRUE)
tiene_emoji <- function(x) !is.na(x) & stringi::stri_detect_regex(x, "[\\p{So}\\x{1F300}-\\x{1FAFF}]")

# Lee el JSON de la ficha y devuelve una lista nombrada (vacía si no hay ficha o no es JSON).
leer_ficha <- function(f) {
  if (is.na(f) || !nzchar(f)) return(list())
  tryCatch(jsonlite::fromJSON(f, simplifyVector = TRUE), error = function(e) list())
}
ficha_descriptiva <- function(f) {
  l <- leer_ficha(f)
  l <- l[intersect(names(l), CLAVES_FICHA)]
  if (!length(l)) return("")
  limpiar_html(paste(vapply(l, function(v) paste(v, collapse = " "), ""), collapse = ". "))
}
ficha_pum <- function(f, comercio) {
  l <- leer_ficha(f); k <- CLAVES_PUM[[comercio]]
  if (is.null(k) || !all(k %in% names(l))) return(list(valor = NA_real_, unidad = NA_character_))
  v <- suppressWarnings(as.numeric(gsub(",", ".", l[[k[1]]][1], fixed = TRUE)))
  list(valor = v, unidad = normalizar_texto(l[[k[2]]][1]))
}

# Frases de relleno que se repiten en muchas descripciones y no describen el producto.
RELLENO <- c("contenido suministrado a almacenes exito directamente por",
             "el contenido de esta descripcion es responsabilidad",
             "las imagenes son de referencia", "imagen de referencia",
             "consulte a su medico", "lea las indicaciones")

# Construye el corpus: una fila por anuncio incluido, con el texto de cada campo ya en texto plano.
# `max_desc` limita la descripción para que el texto comercial largo no domine al nombre.
construir_corpus <- function(con, max_desc = 300L) {
  a <- DBI::dbGetQuery(con, paste(
    "SELECT anuncio_id, comercio_id, nombre_original, nombre_item_original, marca_original,",
    "categoria_original, seccion_origen, descripcion_original, ficha_tecnica_original, url_producto",
    "FROM anuncios WHERE incluido = 1 ORDER BY anuncio_id"))
  a$nombre <- limpiar_html(mapply(nombre_para_analisis, a$nombre_original, a$nombre_item_original, USE.NAMES = FALSE))
  a$marca_sitio <- limpiar_html(a$marca_original)
  a$ficha <- vapply(a$ficha_tecnica_original, ficha_descriptiva, "", USE.NAMES = FALSE)
  d <- limpiar_html(a$descripcion_original)
  dn <- vapply(d, normalizar_texto, "", USE.NAMES = FALSE)
  for (r in RELLENO) dn <- gsub(paste0(r, "[^.]*"), " ", dn, perl = TRUE)
  dn <- trimws(gsub("\\s+", " ", dn))
  a$descripcion <- ifelse(nchar(dn) > max_desc, sub("\\s+\\S*$", "", substr(dn, 1, max_desc)), dn)
  a$html_desc <- tiene_html(a$descripcion_original)
  a$emoji <- tiene_emoji(a$descripcion_original) | tiene_emoji(a$nombre_original)
  a$sin_descripcion <- nchar(a$descripcion) < 20
  # Documento del buscador: el nombre va dos veces (pesa más que la descripción).
  a$documento <- trimws(paste(a$nombre, a$nombre, a$marca_sitio, a$ficha, a$descripcion))
  a
}

# ===========================================================================
# 2. Normalización y tokenización
# ===========================================================================

# Unidades de contenido y de conteo, llevadas a la unidad base del taller (mL, g, m, und).
UNID_BASE <- c(ml = "ml", mililitros = "ml", mililitro = "ml", cc = "ml", l = "ml", lt = "ml", lts = "ml",
               litro = "ml", litros = "ml", g = "g", gr = "g", grs = "g", gramos = "g", gramo = "g", kg = "g",
               mg = "g", m = "m", mt = "m", mts = "m", metro = "m", metros = "m", yd = "m", yds = "m",
               yardas = "m", und = "und", unds = "und", unid = "und", unids = "und", unidad = "und",
               unidades = "und", ud = "und", uds = "und", u = "und", un = "und", piezas = "und", pzs = "und")
UNID_FACTOR <- c(l = 1000, lt = 1000, lts = 1000, litro = 1000, litros = 1000, kg = 1000, mg = 0.001,
                 yd = 0.9144, yds = 0.9144, yardas = 0.9144)
.RX_UNID <- paste(names(UNID_BASE)[order(-nchar(names(UNID_BASE)))], collapse = "|")

# Stopwords en español revisadas para el problema. Se quitaron de la lista estándar las
# palabras que cambian el producto: sin, con, para, mas, extra, doble, triple, plus.
STOPWORDS <- c("a", "al", "ante", "bajo", "cada", "como", "de", "del", "desde", "e", "el", "en", "entre",
               "es", "esta", "este", "hasta", "la", "las", "le", "lo", "los", "o", "por", "que", "se", "su",
               "sus", "tu", "un", "una", "unas", "uno", "unos", "y", "ya", "muy", "mi", "nos", "son", "ser",
               "the", "and", "of", "for", "with", "ref", "referencia", "oferta", "precio", "especial", "promo",
               "promocion", "nuevo", "nueva", "producto", "productos", "marca")
PALABRAS_QUE_CUENTAN <- c("sin", "con", "para", "mas", "extra", "doble", "triple", "plus", "max", "pro")

# Sinónimos y abreviaturas del dominio, llevados a una forma canónica (solo estrategia BM25).
SINONIMOS <- c(pasta = "crema", dentifrico = "crema", toothpaste = "crema", gel = "crema",
               colutorio = "enjuague", mouthwash = "enjuague", antiseptico = "enjuague",
               seda = "hilo", floss = "hilo", flosser = "hilo", flossers = "hilo", cinta = "hilo",
               toothbrush = "cepillo", cep = "cepillo", cepill = "cepillo",
               kids = "nino", infantil = "nino", junior = "nino", ninos = "nino", ninas = "nino", nina = "nino",
               bebe = "nino", baby = "nino", whitening = "blanqueador", blanqueadora = "blanqueador",
               blanqueamiento = "blanqueador", blancura = "blanqueador", white = "blanqueador",
               sensitive = "sensible", sensibilidad = "sensible", sensibles = "sensible",
               electric = "electrico", sonic = "sonico", recargable = "electrico", bateria = "electrico",
               repuestos = "repuesto", cabezal = "repuesto", cabezales = "repuesto", refill = "repuesto",
               mint = "menta", soft = "suave", dent = "dental", dentales = "dental", bucales = "bucal",
               oral = "bucal", combo = "kit", set = "kit", estuche = "kit", oralb = "oral-b",
               "oral-b" = "oral-b", protesis = "protesis", dentadura = "protesis")

# Abreviaturas que usan los comercios (sobre todo Olímpica: «CREM DENT», «CEP DENT»). Se
# expanden en la normalización base, así que valen para el buscador, las reglas y los pares.
ABREVIATURAS <- c("\\bcrem\\b" = "crema", "\\bcep\\b" = "cepillo", "\\bdent\\b" = "dental",
                  "\\benjuag\\b" = "enjuague", "\\bbuc\\b" = "bucal", "\\bblanquead\\b" = "blanqueadora",
                  "\\bprot\\b" = "proteccion", "\\bcompl\\b" = "completa", "\\btabs?\\b" = "tabletas",
                  "\\bliq\\b" = "liquido", "\\bdentri?fic[oa]s?\\b" = "crema dental", "\\bcepill\\b" = "cepillo",
                  "\\bpasta dental\\b" = "pasta dental", "\\bext\\b" = "extra", "\\bsuav\\b" = "suave")

# Normalización básica común a todo: HTML fuera, NFKD sin tildes, minúsculas, coma decimal,
# números pegados a su unidad («1,5 L» -> «1500ml», «x 3» -> «x3»). Devuelve texto.
normalizar_base <- function(x) {
  x <- limpiar_html(x)
  x <- stringi::stri_trans_nfkd(x)
  x <- stringi::stri_replace_all_regex(x, "\\p{Mn}", "")
  x <- stringi::stri_trans_tolower(x, locale = "es")
  x <- gsub("(\\d),(\\d)", "\\1.\\2", x, perl = TRUE)
  x <- gsub("\\boral\\s*-?\\s*b\\b", "oralb", x, perl = TRUE)
  x <- gsub("[^a-z0-9.%+ ]+", " ", x, perl = TRUE)
  x <- gsub("(?<!\\d)\\.|\\.(?!\\d)", " ", x, perl = TRUE)
  for (a in names(ABREVIATURAS)) x <- gsub(a, ABREVIATURAS[[a]], x, perl = TRUE)
  x <- gsub(paste0("(?<![a-z0-9.])(\\d+(?:\\.\\d+)?)\\s*(", .RX_UNID, ")(?![a-z0-9])"), " \\1\\2 ", x, perl = TRUE)
  x <- gsub("\\bx\\s+(\\d{1,2})(?![0-9.]|ml|g|m\\b|und)", "x\\1", x, perl = TRUE)   # «x 3» -> «x3» (no «x 75ml»)
  x <- vapply(x, .unidades_canonicas, "", USE.NAMES = FALSE)
  trimws(gsub("\\s+", " ", x, perl = TRUE))
}
.unidades_canonicas <- function(s) {
  rx <- paste0("(?<![a-z0-9.])(\\d+(?:\\.\\d+)?)(", .RX_UNID, ")(?![a-z0-9])")
  m <- gregexpr(rx, s, perl = TRUE)[[1]]
  if (m[1] == -1) return(s)
  tok <- regmatches(s, list(m))[[1]]
  nuevo <- vapply(tok, function(t) {
    g <- regmatches(t, regexec(rx, t, perl = TRUE))[[1]]
    v <- as.numeric(g[2]) * (UNID_FACTOR[g[3]] %||% 1)
    paste0(sprintf("%g", round(v, 3)), UNID_BASE[[g[3]]])
  }, "")
  regmatches(s, list(m)) <- list(nuevo)
  s
}

# Raíz ligera para español: plurales («cepillos» -> «cepillo», «dentales» -> «dental»).
# Se prefirió a un stemmer completo porque los nombres son cortos y un recorte agresivo
# junta palabras distintas («menta» y «mentol»). No toca números ni marcas cortas.
raiz_ligera <- function(tok) {
  es_palabra <- grepl("^[a-z]{5,}$", tok)
  r <- tok
  i <- es_palabra & grepl("(les|res|nes|des|ces)$", tok); r[i] <- sub("es$", "", tok[i])
  r[i & grepl("ces$", tok)] <- sub("ces$", "z", tok[i & grepl("ces$", tok)])
  j <- es_palabra & !i & grepl("[aeiou]s$", tok) & !grepl("(is|us)$", tok); r[j] <- sub("s$", "", tok[j])
  r
}

# Tokens para la estrategia de palabras (BM25). Pasos activables para medir su efecto
# en el vocabulario: stopwords, sinónimos y raíz ligera. Los números con unidad se conservan
# y además se emite el número solo («400ml» -> «400ml», «400»).
tokenizar <- function(x, stopwords = TRUE, sinonimos = TRUE, raiz = TRUE, base = TRUE) {
  if (base) x <- normalizar_base(x)
  lapply(strsplit(x, " ", fixed = TRUE), function(t) {
    t <- t[nzchar(t)]
    num <- regmatches(t, regexpr("^\\d+(\\.\\d+)?(?=(ml|g|m|und)$)", t, perl = TRUE))
    t <- c(t, num)
    if (stopwords) t <- t[!(t %in% setdiff(STOPWORDS, PALABRAS_QUE_CUENTAN))]
    if (raiz) t <- raiz_ligera(t)
    if (sinonimos) { k <- t %in% names(SINONIMOS); t[k] <- SINONIMOS[t[k]] }
    t[nchar(t) > 1 | grepl("^\\d$", t)]
  })
}

# N-gramas de caracteres (3 a 5) dentro de cada palabra con marcas de borde: « crema »
# -> « cr», «cre», «rem», ... Tolera errores de digitación, abreviaturas y palabras pegadas.
ngramas_caracteres <- function(x, n = 3:5, base = TRUE) {
  if (base) x <- normalizar_base(x)
  lapply(strsplit(x, " ", fixed = TRUE), function(pal) {
    pal <- pal[nzchar(pal)]
    unlist(lapply(paste0(" ", pal, " "), function(w) {
      L <- nchar(w)
      unlist(lapply(n, function(k) if (L >= k) substring(w, 1:(L - k + 1), k:L)))
    }), use.names = FALSE)
  })
}

# Tamaño del vocabulario tras cada paso del procesamiento (para el informe).
efecto_vocabulario <- function(textos) {
  crudo <- unlist(strsplit(tolower(textos), "\\s+"))
  pasos <- list(
    "1. Texto crudo (separado por espacios)" = crudo,
    "2. HTML, tildes, minúsculas, puntuación y unidades" = unlist(tokenizar(textos, FALSE, FALSE, FALSE)),
    "3. + stopwords revisadas" = unlist(tokenizar(textos, TRUE, FALSE, FALSE)),
    "4. + raíz ligera (plurales)" = unlist(tokenizar(textos, TRUE, FALSE, TRUE)),
    "5. + sinónimos del dominio" = unlist(tokenizar(textos, TRUE, TRUE, TRUE)))
  data.frame(paso = names(pasos), tokens = vapply(pasos, length, 0L),
             vocabulario = vapply(pasos, function(p) length(unique(p[nzchar(p)])), 0L), row.names = NULL)
}

# ===========================================================================
# 3. Extracción de atributos con reglas
# ===========================================================================

# Nombres de vendedores, genéricos o importadores que aparecen en el campo marca del sitio.
NO_MARCA <- "\\b(generico|generica|importado|importada|varios|otros|sin marca|ltda|s a s|sas|store|outlet|com|distribuciones|distribuidora|tienda|ecotrade|hgw|farpag|dovizia|na)\\b"

# Gazetteer de marcas construido del corpus: marcas del Taller 2 (MARCAS) + campo marca del
# sitio y «Marca» de la ficha cuando no son vendedores ni genéricos y aparecen en >= 2 anuncios.
# Las variantes de escritura se unifican con Levenshtein (ver unificar_marcas()).
construir_gazetteer <- function(corpus, umbral = 0.2) {
  ficha_marca <- vapply(corpus$ficha_tecnica_original, function(f) {
    m <- leer_ficha(f)[["Marca"]]; if (is.null(m)) NA_character_ else as.character(m[1])
  }, "", USE.NAMES = FALSE)
  cand <- c(corpus$marca_sitio, ficha_marca)
  cand <- vapply(cand, function(s) normalizar_base(s %||% ""), "", USE.NAMES = FALSE)
  cand <- gsub("\\boral b\\b|\\boral-b\\b", "oralb", cand)
  cand <- cand[nzchar(cand) & !grepl(NO_MARCA, cand, perl = TRUE) & nchar(cand) >= 3 & !grepl("^\\d+$", cand)]
  frec <- table(cand)
  desde_corpus <- names(frec)[frec >= 2]
  t2 <- vapply(names(MARCAS), normalizar_base, "", USE.NAMES = FALSE)
  formas <- unique(c(t2, desde_corpus))
  canon_t2 <- setNames(unname(MARCAS), t2)
  uni <- unificar_marcas(formas, frec[formas] %||% 0, umbral)
  uni$marca <- ifelse(uni$canonica %in% names(canon_t2), canon_t2[uni$canonica],
                      titulo(uni$canonica))
  # Las líneas del Taller 2 (plax, periogard, sonicare) se mantienen con su marca.
  k <- uni$forma %in% names(canon_t2); uni$marca[k] <- canon_t2[uni$forma[k]]
  uni[order(-nchar(uni$forma)), ]
}

# Unifica variantes de escritura de una marca. Dos formas se unen si, sin espacios,
# (a) su distancia de Levenshtein relativa es <= `umbral` y ambas tienen al menos 5 letras,
# o (b) una es prefijo de la otra y tiene al menos 5 letras («colgate» / «colgate palmolive»).
# La forma canónica es la más frecuente del grupo.
unificar_marcas <- function(formas, frec, umbral = 0.2) {
  frec <- as.numeric(frec); frec[is.na(frec)] <- 0
  s <- gsub(" ", "", formas)
  n <- length(s)
  d <- adist(s)
  rel <- d / outer(nchar(s), nchar(s), pmax)
  largo <- outer(nchar(s) >= 5, nchar(s) >= 5, "&")
  pref <- outer(seq_len(n), seq_len(n), Vectorize(function(i, j) {
    a <- s[i]; b <- s[j]; m <- min(nchar(a), nchar(b))
    m >= 5 && (startsWith(a, b) || startsWith(b, a))
  }))
  une <- (rel <= umbral & largo) | pref
  # Dos marcas distintas del Taller 2 (p. ej. Hexident y Bexident) nunca se unen.
  t2 <- vapply(names(MARCAS), normalizar_base, "", USE.NAMES = FALSE)
  canon_t2 <- setNames(unname(MARCAS), t2)
  ct <- ifelse(formas %in% t2, canon_t2[formas], NA)
  une[outer(!is.na(ct), !is.na(ct), "&") & outer(ct, ct, "!=")] <- FALSE
  grupo <- seq_len(n)
  for (i in seq_len(n)) for (j in which(une[i, ])) {          # componentes conexas
    gi <- grupo[i]; gj <- grupo[j]; if (gi != gj) grupo[grupo == gj] <- gi
  }
  canon <- tapply(seq_len(n), grupo, function(ix) formas[ix][which.max(frec[ix] + nchar(formas[ix]) / 1000)])
  data.frame(forma = formas, canonica = unname(canon[as.character(grupo)]),
             distancia_rel = vapply(seq_len(n), function(i) {
               j <- which(formas == canon[as.character(grupo[i])]); round(rel[i, j], 3) }, 0),
             stringsAsFactors = FALSE)
}

# Marca de un anuncio: primera forma del gazetteer que aparece en el nombre; si ninguna,
# el campo marca del sitio unificado; si es genérico o vendedor, NA.
extraer_marca <- function(nombre_norm, marca_sitio_norm, gaz) {
  txt <- paste0(" ", nombre_norm, " ")
  pos <- vapply(gaz$forma, function(f) {
    m <- regexpr(paste0("(?<![a-z0-9])", f, "(?![a-z0-9])"), txt, perl = TRUE); as.integer(m)
  }, 0L)
  if (any(pos > 0)) {
    ok <- which(pos > 0); ok <- ok[order(pos[ok], -nchar(gaz$forma[ok]))]
    return(gaz$marca[ok[1]])
  }
  b <- gsub("\\boral b\\b", "oralb", marca_sitio_norm)
  if (nzchar(b) && !grepl(NO_MARCA, b, perl = TRUE)) {
    k <- match(b, gaz$forma); if (!is.na(k)) return(gaz$marca[k])
    return(titulo(b))
  }
  NA_character_
}

# Variantes: dimensiones que distinguen presentaciones de una misma marca y tamaño.
VARIANTES <- list(
  cerdas = c("extra suave" = "extra suave|ultra suave|ultrasuave|extrasuave|super suave|ultra soft|extra soft|ultrafino",
             "suave" = "suave|soft", "medio" = "medio|media|medium", "duro" = "duro|dura|firme|hard"),
  sabor = c(menta = "menta|mint|mentol", hierbabuena = "hierbabuena|yerbabuena|spearmint", canela = "canela",
            fresa = "fresa|strawberry", frutas = "frutas|frutal|tutti", uva = "uva", carbon = "carbon|charcoal",
            herbal = "herbal|hierbas|manzanilla", sandia = "sandia", cafe = "cafe", limon = "limon"),
  etapa = c(nino = "nino|ninos|nina|ninas|kids|kid|infantil|junior|bebe|bebes|baby|smiles|stages|0 2|2 5|6 anos|etapa"),
  alcohol = c("sin alcohol" = "sin alcohol|zero|0 alcohol|alcohol free"),
  beneficio = c(blanqueador = "blanqueador|blanqueadora|blanqueamiento|whitening|white|blancura|luminous",
                sensible = "sensible|sensibles|sensitive|sensibilidad",
                encias = "encias|gum care|gingival|periodontal", calculo = "calculo|sarro|tartar|antisarro",
                total = "total12|total 12|total", caries = "anticaries|caries", aliento = "aliento|fresh breath")
)
extraer_variante <- function(nombre_norm) {
  txt <- paste0(" ", nombre_norm, " ")
  res <- lapply(VARIANTES, function(dic) {
    hit <- names(dic)[vapply(dic, function(rx) grepl(paste0("(?<![a-z0-9])(", rx, ")(?![a-z0-9])"), txt, perl = TRUE), TRUE)]
    if (length(hit)) hit[1] else NA_character_
  })
  res
}

# Número de unidades del empaque. Reglas en orden: «x3 und», «3 und», «pack x3», promoción
# «2x1» (lleve 2), «duo/trio». Los números de modelo (Pro 900, Io Series 4) no cuentan.
extraer_n_unidades <- function(nombre_norm) {
  s <- gsub("\\b(series|serie|io|pro|modelo|ref|d)\\s?\\d{1,4}\\b(?!(und|ml|g|m)\\b)", " ", nombre_norm, perl = TRUE)
  s <- gsub("(?<![a-z0-9.])\\d{3,}(?![a-z0-9.])", " ", s, perl = TRUE)
  reglas <- list(
    c("\\bx\\s?(\\d{1,2})\\s?und\\b", "x N und"),
    c("(?<![a-z0-9.])(\\d{1,2})\\s?und\\b", "N und"),
    c("(?<![a-z0-9.])(\\d{1,2})\\s?(?:cabezales|cabezal|repuestos|cepillos|piezas|tubos|rollos)\\b", "N piezas"),
    c("(?<![a-z0-9.])(\\d{1,2})\\s?x\\s?\\d+(?:\\.\\d+)?(?:ml|g|m)\\b", "N x contenido"),
    c("\\b\\d+(?:\\.\\d+)?(?:ml|g|m)\\s?x\\s?(\\d{1,2})\\b", "contenido x N"),
    c("\\b(?:pack|paquete|paq)\\s?x?\\s?(\\d{1,2})\\b", "pack x N"),
    c("(?<![a-z0-9.])([2-4])\\s?x\\s?1\\b", "promoción N x 1"),
    c("\\blleve\\s?(\\d)\\b", "lleve N"),
    c("\\bx(\\d{1,2})\\b", "x N"))
  for (r in reglas) {
    m <- regmatches(s, regexec(r[1], s, perl = TRUE))[[1]]
    if (length(m)) {
      v <- suppressWarnings(as.integer(m[2]))
      if (!is.na(v) && v >= 1 && v <= 50) return(list(n = v, regla = r[2]))
    }
  }
  for (p in list(c("\\b(duo|dupla|bipack|twin)\\b", 2), c("\\b(tripack|trio)\\b", 3)))
    if (grepl(p[1], s, perl = TRUE)) return(list(n = as.integer(p[2]), regla = "palabra de paquete"))
  list(n = 1L, regla = NA_character_)
}

# Contenido unitario y total en la unidad base. En Éxito el número entre paréntesis al final
# del nombre («... x3und (225 ml)») es el contenido total del empaque. En subcategorías contables (cepillos,
# repuestos, palillos) el contenido es el número de unidades: el «peso» de la ficha de
# Locatel corresponde al empaque y no se usa.
CONTABLES <- c("Cepillo dental", "Cepillo dental eléctrico", "Cepillo interdental",
               "Repuesto de cepillo eléctrico", "Limpiador lingual")
extraer_contenido_t4 <- function(nombre_norm, subcategoria, pum = list(valor = NA, unidad = NA), total_al_final = FALSE) {
  und <- extraer_n_unidades(nombre_norm)
  if (!is.na(subcategoria) && subcategoria %in% CONTABLES) {
    return(list(contenido_unitario = 1, n_unidades = und$n, contenido_total = und$n, unidad = "und",
                fuente_contenido = "conteo", regla_unidades = und$regla))
  }
  rx <- "(?<![a-z0-9.])(\\d+(?:\\.\\d+)?)(ml|g|m)(?![a-z0-9])"
  m <- regmatches(nombre_norm, gregexpr(rx, nombre_norm, perl = TRUE))[[1]]
  if (length(m)) {
    g <- regmatches(m, regexec(rx, m, perl = TRUE))
    vals <- vapply(g, function(z) as.numeric(z[2]), 0); unis <- vapply(g, `[`, "", 3)
    cu <- vals[1]; un <- unis[1]
    if (length(unique(paste(vals, unis))) > 1 && grepl("+", nombre_norm, fixed = TRUE) && length(unique(unis)) == 1) {
      cu <- sum(vals)                                            # «crema 100 g + 50 g»
    }
    if (total_al_final) {                       # Éxito: «(225 ml)» al final es el contenido total
      total <- vals[length(vals)]; cu <- total / und$n
    } else total <- cu * und$n
    return(list(contenido_unitario = round(cu, 3), n_unidades = und$n, contenido_total = round(total, 3),
                unidad = un, fuente_contenido = "nombre", regla_unidades = und$regla))
  }
  u <- c(ml = "ml", mililitro = "ml", mililitros = "ml", g = "g", gr = "g", gramo = "g", gramos = "g",
         gramaje = "g", metro = "m", metros = "m", m = "m", un = "und", und = "und", unidad = "und")
  if (!is.na(pum$valor) && pum$valor > 0 && !is.na(pum$unidad) && pum$unidad %in% names(u) && u[[pum$unidad]] != "und") {
    return(list(contenido_unitario = pum$valor / und$n, n_unidades = und$n, contenido_total = pum$valor,
                unidad = u[[pum$unidad]], fuente_contenido = "ficha (PUM)", regla_unidades = und$regla))
  }
  if (!is.na(und$regla)) {                    # «Corega tabs x30 und», «kit (1 und)»: se cuenta
    return(list(contenido_unitario = 1, n_unidades = und$n, contenido_total = und$n, unidad = "und",
                fuente_contenido = "conteo", regla_unidades = und$regla))
  }
  list(contenido_unitario = NA_real_, n_unidades = und$n, contenido_total = NA_real_, unidad = NA_character_,
       fuente_contenido = NA_character_, regla_unidades = und$regla)
}

# Atributos de todo el corpus. La subcategoría se toma de las reglas R3 del Taller 2
# (clasificar()) aplicadas al nombre ya normalizado y con las abreviaturas expandidas.
extraer_atributos <- function(corpus, gaz) {
  nn <- normalizar_base(corpus$nombre)
  ms <- normalizar_base(corpus$marca_sitio)
  sub <- vapply(seq_len(nrow(corpus)), function(i) clasificar(nn[i], corpus$categoria_original[i])$subcategoria, "")
  tot <- grepl("\\(\\s*[0-9.,]+\\s*(ml|g|mts|m)\\s*\\)\\s*$", corpus$nombre_original, ignore.case = TRUE)
  out <- lapply(seq_len(nrow(corpus)), function(i) {
    pum <- ficha_pum(corpus$ficha_tecnica_original[i], corpus$comercio_id[i])
    c(list(marca = extraer_marca(nn[i], ms[i], gaz)),
      extraer_contenido_t4(nn[i], sub[i], pum, tot[i]), extraer_variante(nn[i]))
  })
  # Tabla columna por columna (no con rbind.data.frame sobre listas, cuyo resultado cambia
  # entre versiones de R).
  campos <- names(out[[1]])
  col <- function(k) {
    v <- lapply(out, function(o) { x <- o[[k]]; if (is.null(x) || length(x) == 0) NA else x[1] })
    unlist(v, use.names = FALSE)
  }
  at <- as.data.frame(stats::setNames(lapply(campos, col), campos), stringsAsFactors = FALSE)
  at <- cbind(data.frame(anuncio_id = corpus$anuncio_id, comercio_id = corpus$comercio_id,
                         subcategoria = sub, stringsAsFactors = FALSE), at)
  k <- names(at) %in% names(VARIANTES)
  names(at)[k] <- paste0("var_", names(at)[k])
  for (d in paste0("var_", names(VARIANTES))) {                 # por si alguna dimensión no salió
    if (!d %in% names(at)) at[[d]] <- NA_character_
    at[[d]] <- as.character(at[[d]])
  }
  at$variante <- apply(at[, paste0("var_", names(VARIANTES)), drop = FALSE], 1, function(v) {
    v <- v[!is.na(v)]; if (length(v)) paste(v, collapse = ", ") else NA_character_ })
  at$presentacion <- formato_presentacion(at$contenido_total, at$contenido_unitario, at$n_unidades, at$unidad)
  at
}
formato_presentacion <- function(total, unitario, n, unidad) {
  u <- ifelse(unidad == "ml", "mL", ifelse(unidad == "und", "unidad", unidad))
  ifelse(is.na(total), NA_character_,
    ifelse(unidad == "und", paste(sprintf("%g", total), ifelse(total == 1, "unidad", "unidades")),
      ifelse(n > 1, paste(n, "x", sprintf("%g", unitario), u), paste(sprintf("%g", total), u))))
}

# ===========================================================================
# 4. Corrección de la consulta
# ===========================================================================

# Vocabulario de corrección: palabras normalizadas del corpus (sin raíz ni sinónimos) con su
# frecuencia de documento. Las marcas del gazetteer se agregan como palabras protegidas.
vocabulario_correccion <- function(textos, gaz, min_df = 2) {
  t <- tokenizar(textos, stopwords = FALSE, sinonimos = FALSE, raiz = FALSE)
  df <- table(unlist(lapply(t, unique)))
  v <- names(df)[df >= min_df & grepl("^[a-z]{3,}$", names(df))]
  list(palabras = v, df = as.integer(df[v]),
       protegidas = unique(c(unlist(strsplit(gaz$forma, " ")), names(SINONIMOS), STOPWORDS, PALABRAS_QUE_CUENTAN)))
}

# Corrige cada palabra de la consulta por la palabra del vocabulario a menor distancia de
# edición (Levenshtein). No se corrigen: números o tokens con dígitos, palabras de <= 3 letras,
# palabras que ya están en el vocabulario y marcas o palabras protegidas. Distancia máxima:
# 1 para palabras de 4 a 5 letras y 2 desde 6 letras. Solo se proponen palabras que aparecen
# en al menos `min_df_cand` anuncios, y entre ellas gana la de mayor log(frecuencia) - 2 x
# distancia: «cepiyo» va a «cepillo» (distancia 2, muy frecuente) y no a «cepilo» (distancia 1,
# un error de digitación de un comercio).
corregir_consulta <- function(consulta, voc, min_df_cand = 5L) {
  original <- normalizar_base(consulta)
  pal <- strsplit(original, " ", fixed = TRUE)[[1]]; pal <- pal[nzchar(pal)]
  if (!length(pal)) return(list(original = original, corregida = original, cambios = character(0)))
  nuevas <- vapply(pal, function(w) {
    if (grepl("\\d", w) || nchar(w) <= 3 || w %in% voc$palabras || w %in% voc$protegidas) return(w)
    dmax <- if (nchar(w) <= 5) 1 else 2
    cand <- which(abs(nchar(voc$palabras) - nchar(w)) <= dmax)
    if (!length(cand)) return(w)
    d <- adist(w, voc$palabras[cand])[1, ]
    ok <- which(d <= dmax & voc$df[cand] >= min_df_cand)
    if (!length(ok)) return(w)
    puntaje <- log(voc$df[cand[ok]]) - 2 * d[ok]      # canal ruidoso simple: frecuencia vs. ediciones
    voc$palabras[cand[ok][which.max(puntaje)]]
  }, "", USE.NAMES = FALSE)
  cambios <- if (any(nuevas != pal)) paste(pal[nuevas != pal], "→", nuevas[nuevas != pal]) else character(0)
  list(original = original, corregida = paste(nuevas, collapse = " "), cambios = cambios)
}

# ===========================================================================
# 5. Representaciones vectoriales (dispersas)
# ===========================================================================

# Matriz documento-término dispersa (dgCMatrix) a partir de listas de tokens.
matriz_dtm <- function(tokens, vocab = NULL, min_df = 1L, max_df_prop = 1) {
  if (is.null(vocab)) {
    df <- table(unlist(lapply(tokens, unique)))
    vocab <- sort(names(df)[df >= min_df & df <= max_df_prop * length(tokens)])
  }
  i <- rep(seq_along(tokens), lengths(tokens)); j <- match(unlist(tokens), vocab)
  ok <- !is.na(j)
  m <- Matrix::sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(tokens), length(vocab)),
                            dimnames = list(NULL, vocab))
  methods::as(m, "CsparseMatrix")
}

# Estrategia A · BM25 sobre palabras. Se precalculan los pesos BM25 de cada término en cada
# documento; el puntaje de una consulta es la suma de los pesos de sus términos.
modelo_bm25 <- function(textos, k1 = 1.2, b = 0.75, min_df = 1L) {
  tk <- tokenizar(textos)
  X <- matriz_dtm(tk, min_df = min_df)
  N <- nrow(X); dl <- Matrix::rowSums(X); avgdl <- mean(dl)
  df <- Matrix::colSums(X > 0)
  idf <- log(1 + (N - df + 0.5) / (df + 0.5))
  W <- X; W@x <- 0
  Xt <- methods::as(X, "TsparseMatrix")
  w <- (Xt@x * (k1 + 1)) / (Xt@x + k1 * (1 - b + b * dl[Xt@i + 1] / avgdl)) * idf[Xt@j + 1]
  W <- Matrix::sparseMatrix(i = Xt@i + 1, j = Xt@j + 1, x = w, dims = dim(X), dimnames = dimnames(X))
  list(tipo = "bm25", W = methods::as(W, "CsparseMatrix"), vocab = colnames(X), idf = idf, k1 = k1, b = b,
       avgdl = avgdl, n_docs = N, nnz = length(W@x))
}
puntajes_bm25 <- function(m, consulta) {
  q <- tokenizar(consulta)[[1]]
  q <- q[q %in% m$vocab]
  if (!length(q)) return(numeric(m$n_docs))
  qv <- table(q)
  as.numeric(m$W[, names(qv), drop = FALSE] %*% as.numeric(qv))
}

# Estrategia B · TF-IDF de n-gramas de caracteres (3-5) con tf sublineal y norma L2;
# la similitud es el coseno. min_df = 2 y max_df = 50 % de los documentos.
modelo_tfidf_car <- function(textos, n = 3:5, min_df = 2L, max_df_prop = 0.5) {
  tk <- ngramas_caracteres(textos, n)
  X <- matriz_dtm(tk, min_df = min_df, max_df_prop = max_df_prop)
  idf <- log((1 + nrow(X)) / (1 + Matrix::colSums(X > 0))) + 1
  W <- ponderar_tfidf(X, idf)
  list(tipo = "tfidf_car", W = W, vocab = colnames(X), idf = idf, n = n, n_docs = nrow(X), nnz = length(W@x))
}
ponderar_tfidf <- function(X, idf) {
  X@x <- 1 + log(X@x)                                   # tf sublineal
  W <- X %*% Matrix::Diagonal(x = idf)
  nr <- sqrt(Matrix::rowSums(W^2)); nr[nr == 0] <- 1
  W <- Matrix::Diagonal(x = 1 / nr) %*% W
  W <- methods::as(W, "CsparseMatrix"); colnames(W) <- colnames(X); W
}
vector_consulta_car <- function(m, consulta) {
  q <- matriz_dtm(ngramas_caracteres(consulta, m$n), vocab = m$vocab)
  if (sum(q) == 0) return(NULL)
  ponderar_tfidf(q, m$idf)
}
puntajes_tfidf_car <- function(m, consulta) {
  q <- vector_consulta_car(m, consulta)
  if (is.null(q)) return(numeric(m$n_docs))
  as.numeric(m$W %*% Matrix::t(q))
}

# Resumen de una representación para el informe.
resumen_representacion <- function(m) {
  data.frame(estrategia = m$tipo, documentos = nrow(m$W), dimension = ncol(m$W), no_cero = length(m$W@x),
             densidad_pct = round(100 * length(m$W@x) / prod(dim(m$W)), 3),
             tamano_mb = round(as.numeric(object.size(m$W)) / 2^20, 2))
}

# ===========================================================================
# 6. Buscador
# ===========================================================================

ESTRATEGIAS <- c("BM25 (palabras)" = "bm25", "TF-IDF n-gramas de caracteres" = "tfidf_car")

# Devuelve los anuncios ordenados por relevancia. `objetos` es la lista precalculada
# (leer_objetos()). `ids` restringe la búsqueda a anuncios que pasan los filtros del panel.
# Umbral de relevancia mínima: BM25 > 0 (algún término en común); coseno >= 0.10.
UMBRAL_RELEVANCIA <- c(bm25 = 0, tfidf_car = 0.10)
buscar <- function(objetos, consulta, estrategia = "bm25", n = 10L, ids = NULL, corregir = TRUE) {
  consulta <- trimws(consulta %||% "")
  if (!nzchar(consulta)) return(list(estado = "vacia", mensaje = "Escriba qué producto busca.", resultados = NULL))
  corr <- if (corregir) corregir_consulta(consulta, objetos$vocabulario) else
            list(original = normalizar_base(consulta), corregida = normalizar_base(consulta), cambios = character(0))
  t0 <- proc.time()[["elapsed"]]
  s <- switch(estrategia, bm25 = puntajes_bm25(objetos$bm25, corr$corregida),
              tfidf_car = puntajes_tfidf_car(objetos$tfidf_car, corr$corregida),
              stop("Estrategia desconocida: ", estrategia))
  ok <- s > UMBRAL_RELEVANCIA[[estrategia]]
  if (!is.null(ids)) ok <- ok & objetos$anuncios$anuncio_id %in% ids
  idx <- which(ok); idx <- idx[order(-s[idx], objetos$anuncios$anuncio_id[idx])]
  idx <- head(idx, n)
  seg <- proc.time()[["elapsed"]] - t0
  if (!length(idx)) return(list(estado = "sin_resultados", correccion = corr, segundos = seg,
                                mensaje = "Ningún anuncio es relevante para la consulta.", resultados = NULL))
  r <- objetos$anuncios[idx, , drop = FALSE]
  r$posicion <- seq_along(idx); r$puntaje <- round(s[idx], 4); r$estrategia <- estrategia
  r$mas_barato <- marcar_mas_barato(r$precio_unitario, r$unidad)
  list(estado = "ok", correccion = corr, resultados = r, segundos = seg)
}

# Entre los resultados, marca la opción con menor precio por unidad de contenido. Solo se
# compara dentro de la unidad más frecuente de los resultados (no se mezclan mL con g o und).
marcar_mas_barato <- function(precio_unitario, unidad) {
  out <- rep(FALSE, length(precio_unitario))
  ok <- !is.na(precio_unitario) & !is.na(unidad)
  if (!any(ok)) return(out)
  u <- names(sort(table(unidad[ok]), decreasing = TRUE))[1]
  k <- which(ok & unidad == u)
  out[k[which.min(precio_unitario[k])]] <- TRUE
  out
}

# ===========================================================================
# 7. Emparejamiento automático entre comercios
# ===========================================================================

# Similitud textual de nombres: coseno sobre TF-IDF de n-gramas de caracteres del NOMBRE
# (sin descripción, que cambia mucho entre comercios). Las marcas y los números con unidad ya
# vienen normalizados, así que «oral-b», «oral b» y «oralb» comparten n-gramas.
modelo_nombres <- function(nombres, max_df_prop = 0.5) modelo_tfidf_car(nombres, n = 3:5, min_df = 1L, max_df_prop = max_df_prop)

# ¿Son compatibles dos contenidos? Igual unidad: diferencia relativa <= 5 %. Cremas y geles
# declarados en mL en un comercio y en g en otro: se acepta g/mL entre 1,2 y 1,5 (densidad
# usual de la crema dental). Si falta el contenido en alguno, no se puede confirmar: FALSE.
contenido_compatible <- function(c1, u1, c2, u2, tol = 0.05) {
  r <- rep(FALSE, length(c1))
  ok <- !is.na(c1) & !is.na(c2) & !is.na(u1) & !is.na(u2) & c1 > 0 & c2 > 0
  igual <- ok & u1 == u2
  r[igual] <- abs(c1[igual] - c2[igual]) / pmax(c1[igual], c2[igual]) <= tol
  mg <- ok & ((u1 == "g" & u2 == "ml") | (u1 == "ml" & u2 == "g"))
  dens <- ifelse(u1 == "g", c1 / c2, c2 / c1)
  r[mg] <- dens[mg] >= 1.2 & dens[mg] <= 1.5
  r
}
# Dos variantes chocan si ambas tienen valor en la misma dimensión y es distinto.
variantes_chocan <- function(A, B) {
  dims <- paste0("var_", names(VARIANTES))
  Reduce(`|`, lapply(dims, function(d) !is.na(A[[d]]) & !is.na(B[[d]]) & A[[d]] != B[[d]]))
}

# Reglas de atributos para un conjunto de pares (filas alineadas de A y B). Devuelve el
# motivo del rechazo o NA si el par pasa. La misma presentación exige misma marca, mismo
# contenido total, mismo número de unidades (si ambos lo declaran) y variantes sin choque.
# La subcategoría debe coincidir, salvo «Otros cuidado bucal», que funciona como comodín
# porque reúne anuncios cuyo nombre no permitió clasificarlos.
reglas_par <- function(A, B) {
  motivo <- rep(NA_character_, nrow(A))
  pon <- function(cond, txt) motivo[is.na(motivo) & cond] <<- txt
  pon(is.na(A$marca) | is.na(B$marca), "marca desconocida")
  pon(!is.na(A$marca) & !is.na(B$marca) & A$marca != B$marca, "marca distinta")
  comodin <- is.na(A$subcategoria) | is.na(B$subcategoria) |
    A$subcategoria %in% SUBCATEGORIA_RESTO | B$subcategoria %in% SUBCATEGORIA_RESTO
  pon(!(comodin | A$subcategoria %in% B$subcategoria | (A$subcategoria %in% CONTABLES & B$subcategoria %in% CONTABLES)),
      "subcategoría distinta")
  pon(!contenido_compatible(A$contenido_total, A$unidad, B$contenido_total, B$unidad), "contenido distinto o desconocido")
  pon(!is.na(A$regla_unidades) & !is.na(B$regla_unidades) & A$n_unidades != B$n_unidades, "número de unidades distinto")
  pon(variantes_chocan(A, B), "variante distinta")
  motivo
}

# Propone, para cada anuncio, el equivalente más parecido en cada otro comercio.
#   1. Similitud de nombres (coseno) entre todos los anuncios de dos comercios.
#   2. Se descartan los pares con similitud < `umbral` o que no cumplen las reglas.
#   3. Entre los que pasan, se queda el mejor de cada anuncio en el otro comercio y se exige
#      que la elección sea mutua (el mejor de A en B y el mejor de B en A).
# Devuelve TODOS los candidatos con similitud >= piso (para curvas de umbral) y la marca
# `propuesto` según el umbral.
candidatos_pares <- function(atributos, W, piso = 0.3) {
  com <- sort(unique(atributos$comercio_id))
  res <- list()
  for (i in seq_along(com)) for (j in seq_along(com)) if (i < j) {
    ia <- which(atributos$comercio_id == com[i]); ib <- which(atributos$comercio_id == com[j])
    S <- as.matrix(W[ia, , drop = FALSE] %*% Matrix::t(W[ib, , drop = FALSE]))   # |A| x |B| (pequeña)
    k <- which(S >= piso, arr.ind = TRUE)
    if (!nrow(k)) next
    A <- atributos[ia[k[, 1]], ]; B <- atributos[ib[k[, 2]], ]
    res[[length(res) + 1]] <- data.frame(anuncio_a = A$anuncio_id, anuncio_b = B$anuncio_id,
      comercio_a = com[i], comercio_b = com[j], similitud = round(S[k], 4),
      motivo_rechazo = reglas_par(A, B), stringsAsFactors = FALSE)
  }
  do.call(rbind, res)
}
seleccionar_pares <- function(cand, umbral, mutuo = TRUE) {
  c2 <- cand[cand$similitud >= umbral & is.na(cand$motivo_rechazo), , drop = FALSE]
  if (!nrow(c2)) return(c2)
  c2 <- c2[order(-c2$similitud), ]
  key_a <- paste(c2$anuncio_a, c2$comercio_b); key_b <- paste(c2$anuncio_b, c2$comercio_a)
  best_a <- !duplicated(key_a); best_b <- !duplicated(key_b)
  c2[if (mutuo) best_a & best_b else best_a, , drop = FALSE]
}

# Grupos de presentaciones: componentes conexas de los pares propuestos. Un grupo con dos
# anuncios del mismo comercio se descarta (el emparejamiento es uno a uno por comercio).
grupos_pares <- function(pares) {
  if (is.null(pares) || !nrow(pares)) return(data.frame(anuncio_id = integer(0), grupo = integer(0)))
  nodos <- unique(c(pares$anuncio_a, pares$anuncio_b)); g <- seq_along(nodos); names(g) <- nodos
  repeat {
    cambio <- FALSE
    for (r in seq_len(nrow(pares))) {
      a <- as.character(pares$anuncio_a[r]); b <- as.character(pares$anuncio_b[r])
      m <- min(g[a], g[b]); if (g[a] != m || g[b] != m) { g[g == g[a] | g == g[b]] <- m; cambio <- TRUE }
    }
    if (!cambio) break
  }
  data.frame(anuncio_id = as.integer(names(g)), grupo = as.integer(factor(g)))
}

# ===========================================================================
# 8. Temas: NMF sobre TF-IDF de palabras
# ===========================================================================

# NMF con actualizaciones multiplicativas (Lee y Seung) sobre la matriz dispersa X (docs x
# términos). W (docs x k) y H (k x términos) son densas pero pequeñas; X nunca se densifica.
nmf_disperso <- function(X, k, iter = 200L, semilla = 2016325L, eps = 1e-9) {
  set.seed(semilla)
  n <- nrow(X); m <- ncol(X)
  W <- matrix(stats::runif(n * k), n, k); H <- matrix(stats::runif(k * m), k, m)
  for (it in seq_len(iter)) {
    H <- H * as.matrix(Matrix::crossprod(W, X)) / (crossprod(W) %*% H + eps)
    W <- W * as.matrix(X %*% t(H)) / (W %*% tcrossprod(H) + eps)
  }
  colnames(H) <- colnames(X)
  list(W = W, H = H, k = k)
}
# Coherencia UMass de los `top` términos de cada tema (más alta = términos que co-ocurren).
coherencia_umass <- function(Xbin, H, top = 8L) {
  vapply(seq_len(nrow(H)), function(t) {
    terms <- order(-H[t, ])[seq_len(top)]
    B <- Xbin[, terms, drop = FALSE]
    D <- as.matrix(Matrix::crossprod(B)); d1 <- diag(D)
    s <- 0
    for (a in 2:top) for (b in 1:(a - 1)) s <- s + log((D[a, b] + 1) / d1[b])
    s / (top * (top - 1) / 2)
  }, 0)
}
terminos_tema <- function(H, top = 8L) apply(H, 1, function(h) paste(colnames(H)[order(-h)][seq_len(top)], collapse = ", "))
# Silueta (coseno) aproximada sobre una muestra, para comparar k.
silueta_coseno <- function(Wn, grupo, n_muestra = 800L, semilla = 1L) {
  set.seed(semilla); s <- sample(nrow(Wn), min(n_muestra, nrow(Wn)))
  M <- Wn[s, , drop = FALSE]; g <- grupo[s]
  D <- 1 - as.matrix(M %*% Matrix::t(M))
  sil <- vapply(seq_along(s), function(i) {
    a <- mean(D[i, g == g[i] & seq_along(s) != i]); if (is.nan(a)) return(0)
    b <- min(vapply(setdiff(unique(g), g[i]), function(h) mean(D[i, g == h]), 0)); (b - a) / max(a, b)
  }, 0)
  mean(sil)
}

# ===========================================================================
# 9. Evaluación
# ===========================================================================

# Precision@k y MRR@k a partir de las marcas manuales (columnas consulta, estrategia,
# posicion, anuncio_id, relevante).
metricas_buscador <- function(marcas, k = 5L) {
  marcas <- marcas[marcas$posicion <= k, ]
  por <- split(marcas, list(marcas$estrategia, marcas$consulta), drop = TRUE)
  fila <- lapply(por, function(d) {
    d <- d[order(d$posicion), ]
    rel <- d$relevante == 1
    data.frame(estrategia = d$estrategia[1], consulta = d$consulta[1],
               precision_k = sum(rel) / k, rr = if (any(rel)) 1 / d$posicion[which(rel)[1]] else 0)
  })
  det <- do.call(rbind, fila); rownames(det) <- NULL
  res <- stats::aggregate(cbind(precision_k, rr) ~ estrategia, det, mean)
  names(res) <- c("estrategia", paste0("precision_", k), paste0("mrr_", k))
  list(detalle = det, resumen = res)
}

# Precisión, exhaustividad y F1 de los pares propuestos contra los pares de referencia.
# Solo cuentan los anuncios presentes en la referencia evaluable (con EAN válido), porque de
# los demás no se sabe la respuesta.
prf_pares <- function(pred, ref, evaluables) {
  clave <- function(a, b) paste(pmin(a, b), pmax(a, b))
  p <- pred[pred$anuncio_a %in% evaluables & pred$anuncio_b %in% evaluables, ]
  kp <- unique(clave(p$anuncio_a, p$anuncio_b)); kr <- unique(clave(ref$anuncio_a, ref$anuncio_b))
  tp <- length(intersect(kp, kr))
  pr <- if (length(kp)) tp / length(kp) else NA_real_; re <- if (length(kr)) tp / length(kr) else NA_real_
  data.frame(propuestos = length(kp), referencia = length(kr), verdaderos = tp, precision = pr,
             exhaustividad = re, f1 = if (is.na(pr) || is.na(re) || pr + re == 0) NA_real_ else 2 * pr * re / (pr + re))
}

# ===========================================================================
# 10. Parámetros elegidos en el informe (taller_4.qmd, secciones 6 y 7)
# ===========================================================================
UMBRAL_PARES <- 0.40      # similitud mínima de nombres para proponer un par (curva P/R/F1)
PISO_CANDIDATOS <- 0.20   # candidatos que se guardan para dibujar la curva de umbral
SIN_TEMA <- "Sin tema (texto insuficiente)"
K_TEMAS <- 10L            # número de temas de NMF (coherencia, silueta e interpretación)

# Tokens que no se usan para los temas: marcas (queremos tipos de producto, no marcas),
# colores, empaques y palabras de relleno.
FUERA_TEMAS <- c("oral-b", "con", "para", "sin", "azul", "rosado", "rosa", "blanco", "negro", "verde", "rojo",
                 "morado", "amarillo", "gris", "color", "unds", "und", "caja", "frasco", "bolsa", "tubo", "adulto",
                 "by", "one", "the", "mas", "pro", "plus", "max", "serie", "series", "io", "unidad")
matriz_temas <- function(corpus, gaz) {
  fuera <- unique(c(unlist(strsplit(gaz$forma, " ")), tolower(gaz$marca), FUERA_TEMAS))
  tk <- tokenizar(paste(corpus$nombre, corpus$ficha))
  tk <- lapply(tk, function(t) t[!grepl("\\d", t) & !(t %in% fuera)])
  X <- matriz_dtm(tk, min_df = 5L, max_df_prop = 0.4)
  idf <- log((1 + nrow(X)) / (1 + Matrix::colSums(X > 0))) + 1
  list(X = X, W = ponderar_tfidf(X, idf))
}
modelo_temas <- function(corpus, gaz, k = K_TEMAS, iter = 300L) {
  mt <- matriz_temas(corpus, gaz)
  f <- nmf_disperso(mt$W, k, iter = iter)
  tema <- max.col(f$W, ties.method = "first")
  peso <- f$W[cbind(seq_along(tema), tema)] / pmax(rowSums(f$W), 1e-12)
  # Anuncios sin ningún término del vocabulario de temas (p. ej. «Cepillo ORALB (2 und)»,
  # que solo tiene marca y una palabra muy frecuente): no se les asigna tema.
  vacio <- Matrix::rowSums(mt$X) == 0
  tema[vacio] <- NA_integer_; peso[vacio] <- NA_real_
  terms <- terminos_tema(f$H, 10L)
  nombres <- nombrar_temas(f$H)
  list(nmf = f, tema = tema, peso = round(peso, 3), terminos = terms, nombre = nombres,
       coherencia = coherencia_umass((mt$X > 0) * 1, f$H), vocab = colnames(mt$X))
}
# Nombre de cada tema a partir de sus 5 términos principales. Cada regla del diccionario
# tiene una expresión sobre los términos; para cada tema se mira la posición del primer término
# que activa cada regla y se asignan los nombres de forma voraz: primero el par (tema, regla)
# con el término mejor ubicado, sin repetir nombres. Si ninguna regla aplica, el nombre son los
# tres términos principales.
REGLAS_TEMA <- list(
  c("cabello|blomer|peinado|barba", "Cepillos para cabello y barba (fuera de la categoría)"),
  c("electrico|repuesto|sonico|irrigador|usb", "Cepillos eléctricos, repuestos e irrigadores"),
  c("nino|silicona|pediatrico|dedo|bebe", "Línea infantil (cepillos de silicona, dedales y cremas)"),
  c("enjuague", "Enjuagues bucales"),
  c("hilo|cera|palillo", "Hilo y seda dental"),
  c("blanqueador|luminous|tira", "Blanqueamiento (cremas, plumas y tiras)"),
  c("crema", "Cremas dentales (sensibilidad, encías, flúor, triple acción)"),
  c("suave|ultra", "Cepillos de cerdas suaves y extra suaves"),
  c("diente|medio|bambu|cerda", "Cepillos manuales (cerda media, bambú)"),
  c("kit|ortodoncia|interdental", "Kits, ortodoncia e interdentales"),
  c("accion|triple|doble", "Líneas «triple / doble acción»"),
  c("protesis|adhesiva|corega", "Cuidado de prótesis"))
nombrar_temas <- function(H, top = 5L) {
  tops <- lapply(seq_len(nrow(H)), function(t) colnames(H)[order(-H[t, ])][seq_len(top)])
  R <- sapply(REGLAS_TEMA, function(r) vapply(tops, function(tt) {
    k <- which(grepl(paste0("^(", r[1], ")$"), tt)); if (length(k)) k[1] else Inf }, 0))
  R <- matrix(R, nrow = nrow(H))
  nombre <- rep(NA_character_, nrow(H))
  while (any(is.finite(R))) {
    ij <- which(R == min(R), arr.ind = TRUE)[1, ]
    nombre[ij[1]] <- REGLAS_TEMA[[ij[2]]][2]
    R[ij[1], ] <- Inf; R[, ij[2]] <- Inf
  }
  i <- is.na(nombre); nombre[i] <- vapply(tops[i], function(tt) paste(tt[1:3], collapse = " / "), "")
  nombre
}

# ===========================================================================
# 11. Construcción y lectura de los objetos precalculados
# ===========================================================================
RUTA_OBJETOS <- "objetos_texto.rds"
RUTA_REVISION_PARES <- "pares_revisados.csv"

# Reconstruye TODO a partir de la base: tablas nuevas en SQLite y objetos del buscador en
# `RUTA_OBJETOS`. Conserva el estado (validada/rechazada) de los emparejamientos ya revisados
# y aplica las revisiones manuales de `RUTA_REVISION_PARES` si el archivo existe.
construir_objetos <- function(db_path = "comparador_precios.sqlite", ruta_objetos = RUTA_OBJETOS,
                              ruta_revision = RUTA_REVISION_PARES, verbose = TRUE) {
  msg <- function(...) if (verbose) message(sprintf("[%s] ", format(Sys.time(), "%H:%M:%S")), ...)
  con <- DBI::dbConnect(RSQLite::SQLite(), db_path); on.exit(DBI::dbDisconnect(con))
  t0 <- proc.time()[["elapsed"]]
  msg("Corpus"); cp <- construir_corpus(con)
  if (nrow(cp) == 0) stop("La base ", db_path, " no tiene anuncios incluidos. Copie la base del Taller 2 ",
                          "(..\\Parcial_2\\comparador_precios.sqlite) a esta carpeta y vuelva a ejecutar.", call. = FALSE)
  msg("Gazetteer de marcas y atributos"); gaz <- construir_gazetteer(cp); at <- extraer_atributos(cp, gaz)
  msg("Representaciones del buscador")
  bm <- modelo_bm25(cp$documento); tf <- modelo_tfidf_car(cp$documento)
  voc <- vocabulario_correccion(cp$documento, gaz)
  msg("Emparejamiento entre comercios")
  nm <- modelo_nombres(normalizar_base(cp$nombre))
  cand <- candidatos_pares(at, nm$W, piso = PISO_CANDIDATOS)
  sel <- seleccionar_pares(cand, UMBRAL_PARES)
  msg("Temas (NMF)"); tm <- modelo_temas(cp, gaz)

  # --- Tablas nuevas (los campos de los talleres anteriores no se tocan) ---
  texto <- data.frame(anuncio_id = cp$anuncio_id, nombre_texto = cp$nombre, ficha_texto = cp$ficha,
                      descripcion_texto = cp$descripcion, documento = cp$documento,
                      documento_normalizado = normalizar_base(cp$documento),
                      tokens_bm25 = vapply(tokenizar(cp$documento), paste, "", collapse = " "),
                      sin_descripcion = as.integer(cp$sin_descripcion), html_en_descripcion = as.integer(cp$html_desc),
                      emoji = as.integer(cp$emoji), stringsAsFactors = FALSE)
  DBI::dbWriteTable(con, "texto_anuncios", texto, overwrite = TRUE)
  DBI::dbWriteTable(con, "marcas_gazetteer", gaz, overwrite = TRUE)
  at$fecha_extraccion <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S-05:00")
  DBI::dbWriteTable(con, "atributos_texto", at, overwrite = TRUE)

  previos <- if (DBI::dbExistsTable(con, "emparejamientos_auto"))
    DBI::dbGetQuery(con, "SELECT anuncio_a, anuncio_b, estado, nota FROM emparejamientos_auto WHERE estado <> 'propuesta'") else NULL
  emp <- data.frame(anuncio_a = sel$anuncio_a, anuncio_b = sel$anuncio_b, comercio_a = sel$comercio_a,
                    comercio_b = sel$comercio_b, puntaje = sel$similitud,
                    metodo = sprintf("coseno n-gramas 3-5 del nombre >= %.2f + reglas de marca, contenido, unidades y variante; mejor mutuo", UMBRAL_PARES),
                    estado = "propuesta", nota = NA_character_, stringsAsFactors = FALSE)
  revisiones <- rbind(previos, leer_revision_pares(ruta_revision))
  clave <- function(a, b) paste(pmin(a, b), pmax(a, b))          # el orden del par no importa
  if (!is.null(revisiones) && nrow(revisiones)) {
    revisiones <- revisiones[!duplicated(clave(revisiones$anuncio_a, revisiones$anuncio_b), fromLast = TRUE), ]
    k <- match(clave(emp$anuncio_a, emp$anuncio_b), clave(revisiones$anuncio_a, revisiones$anuncio_b))
    emp$estado[!is.na(k)] <- revisiones$estado[k[!is.na(k)]]; emp$nota[!is.na(k)] <- revisiones$nota[k[!is.na(k)]]
    # Revisiones de pares que el método ya no propone: se guardan igual (sirven de referencia).
    extra <- revisiones[is.na(match(clave(revisiones$anuncio_a, revisiones$anuncio_b), clave(emp$anuncio_a, emp$anuncio_b))), ]
    extra <- extra[extra$anuncio_a %in% at$anuncio_id & extra$anuncio_b %in% at$anuncio_id, ]
    if (nrow(extra)) {
      ca <- at$comercio_id[match(extra$anuncio_a, at$anuncio_id)]; cb <- at$comercio_id[match(extra$anuncio_b, at$anuncio_id)]
      cc <- cand$similitud[match(clave(extra$anuncio_a, extra$anuncio_b), clave(cand$anuncio_a, cand$anuncio_b))]
      emp <- rbind(emp, data.frame(anuncio_a = extra$anuncio_a, anuncio_b = extra$anuncio_b, comercio_a = ca, comercio_b = cb,
                                   puntaje = cc, metodo = "revisión manual (no propuesto por el método)",
                                   estado = extra$estado, nota = extra$nota, stringsAsFactors = FALSE))
    }
  }
  emp$fecha <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S-05:00")
  DBI::dbExecute(con, "DROP TABLE IF EXISTS emparejamientos_auto")
  DBI::dbExecute(con, paste(
    "CREATE TABLE emparejamientos_auto (anuncio_a INTEGER NOT NULL REFERENCES anuncios, anuncio_b INTEGER NOT NULL REFERENCES anuncios,",
    "comercio_a TEXT NOT NULL, comercio_b TEXT NOT NULL, puntaje REAL, metodo TEXT NOT NULL,",
    "estado TEXT NOT NULL CHECK (estado IN ('propuesta', 'validada', 'rechazada')), nota TEXT, fecha TEXT NOT NULL,",
    "PRIMARY KEY (anuncio_a, anuncio_b))"))
  DBI::dbAppendTable(con, "emparejamientos_auto", emp)
  DBI::dbWriteTable(con, "candidatos_pares", cand, overwrite = TRUE)

  temas <- data.frame(anuncio_id = cp$anuncio_id, tema = tm$tema,
                      tema_nombre = ifelse(is.na(tm$tema), SIN_TEMA, tm$nombre[tm$tema]), peso = tm$peso)
  DBI::dbWriteTable(con, "temas_anuncios", temas, overwrite = TRUE)
  DBI::dbWriteTable(con, "temas_resumen", data.frame(tema = seq_along(tm$nombre), nombre = tm$nombre, terminos = tm$terminos,
                    coherencia_umass = round(tm$coherencia, 3), anuncios = tabulate(tm$tema[!is.na(tm$tema)], length(tm$nombre))), overwrite = TRUE)
  DBI::dbWriteTable(con, "parametros_texto", data.frame(clave = c("umbral_pares", "k_temas", "fecha_construccion", "n_anuncios"),
                    valor = c(UMBRAL_PARES, K_TEMAS, format(Sys.time(), "%Y-%m-%dT%H:%M:%S-05:00"), nrow(cp))), overwrite = TRUE)
  crear_vistas_texto(con)

  obj <- list(anuncio_id = cp$anuncio_id, bm25 = bm, tfidf_car = tf, vocabulario = voc,
              fecha = Sys.time(), n_anuncios = nrow(cp))
  saveRDS(obj, ruta_objetos, compress = "xz")
  msg(sprintf("Listo en %.1f s: %d anuncios, %d pares propuestos, %d temas. Objetos en %s (%.1f MB).",
              proc.time()[["elapsed"]] - t0, nrow(cp), nrow(sel), K_TEMAS, ruta_objetos, file.size(ruta_objetos) / 2^20))
  invisible(list(corpus = cp, gazetteer = gaz, atributos = at, bm25 = bm, tfidf_car = tf, vocabulario = voc,
                 nombres = nm, candidatos = cand, pares = sel, temas = tm))
}

# Archivo de revisión manual: columnas anuncio_a, anuncio_b, revision (1 = mismo producto,
# 0 = no) y nota. Se ignoran las filas sin revisar.
leer_revision_pares <- function(ruta = RUTA_REVISION_PARES) {
  if (is.null(ruta) || !file.exists(ruta)) return(NULL)
  r <- utils::read.csv(ruta, stringsAsFactors = FALSE, encoding = "UTF-8")
  r <- r[!is.na(r$revision) & r$revision %in% c(0, 1), , drop = FALSE]
  if (!nrow(r)) return(NULL)
  data.frame(anuncio_a = r$anuncio_a, anuncio_b = r$anuncio_b, estado = ifelse(r$revision == 1, "validada", "rechazada"),
             nota = if ("nota" %in% names(r)) as.character(r$nota) else NA_character_, stringsAsFactors = FALSE)
}

# Vistas que usa la aplicación (precio por unidad con los atributos del Taller 4 y canasta
# ampliada con los grupos de emparejamientos validados en todos los comercios).
crear_vistas_texto <- function(con) {
  for (v in c("v_buscador", "v_grupos_validados", "v_canasta_productos", "v_canasta_precios"))
    DBI::dbExecute(con, paste("DROP VIEW IF EXISTS", v))
  DBI::dbExecute(con, paste(
    "CREATE VIEW v_buscador AS",
    "SELECT a.anuncio_id, a.comercio_id, c.nombre AS comercio, a.nombre_original, a.url_producto,",
    "  t.marca, t.subcategoria, t.presentacion, t.contenido_total,",
    "  CASE t.unidad WHEN 'ml' THEN 'mL' WHEN 'und' THEN 'unidad' ELSE t.unidad END AS unidad,",
    "  p.precio, p.fecha, p.fecha_hora_consulta, p.ejecucion_id, u.estado_actual, p.es_promocion,",
    "  CASE WHEN p.precio IS NOT NULL AND t.contenido_total > 0 THEN p.precio / t.contenido_total END AS precio_unitario,",
    "  tm.tema_nombre AS tema",
    "FROM anuncios a JOIN comercios c ON c.comercio_id = a.comercio_id",
    "JOIN atributos_texto t ON t.anuncio_id = a.anuncio_id",
    "LEFT JOIN v_ultimo_precio u ON u.anuncio_id = a.anuncio_id",
    # último precio OBSERVADO: la ejecución más reciente en la que el anuncio tuvo precio
    "LEFT JOIN (SELECT v.anuncio_id, v.precio, v.fecha, v.fecha_hora_consulta, v.ejecucion_id, v.es_promocion FROM v_catalogo v",
    "  JOIN (SELECT anuncio_id, MAX(ejecucion_id) AS e FROM v_catalogo WHERE precio IS NOT NULL GROUP BY anuncio_id) m",
    "    ON m.anuncio_id = v.anuncio_id AND m.e = v.ejecucion_id) p ON p.anuncio_id = a.anuncio_id",
    "LEFT JOIN temas_anuncios tm ON tm.anuncio_id = a.anuncio_id",
    "WHERE a.incluido = 1"))
  # Grupo = componente conexa de los pares validados (se recorre toda la cadena: A-B y B-C ponen a
  # A, B y C en el mismo grupo aunque A-C no esté validado). El identificador es el menor anuncio_id.
  # Solo grupos con exactamente un anuncio validado en cada comercio de la base.
  DBI::dbExecute(con, paste(
    "CREATE VIEW v_grupos_validados AS",
    "WITH RECURSIVE e(x, y) AS (SELECT anuncio_a, anuncio_b FROM emparejamientos_auto WHERE estado = 'validada'",
    "                           UNION SELECT anuncio_b, anuncio_a FROM emparejamientos_auto WHERE estado = 'validada'),",
    "r(origen, anuncio_id) AS (SELECT x, x FROM e UNION SELECT r.origen, e.y FROM r JOIN e ON e.x = r.anuncio_id),",
    "g AS (SELECT anuncio_id, MIN(origen) AS grupo FROM r GROUP BY anuncio_id),",
    "tam AS (SELECT g.grupo, COUNT(DISTINCT a.comercio_id) AS n_comercios, COUNT(*) AS n_anuncios FROM g JOIN anuncios a ON a.anuncio_id = g.anuncio_id GROUP BY g.grupo)",
    "SELECT 'AUTO-' || g.grupo AS producto_id, g.anuncio_id, a.comercio_id FROM g JOIN tam ON tam.grupo = g.grupo",
    "JOIN anuncios a ON a.anuncio_id = g.anuncio_id",
    "WHERE tam.n_comercios = (SELECT COUNT(*) FROM comercios) AND tam.n_anuncios = tam.n_comercios"))
  DBI::dbExecute(con, paste(
    "CREATE VIEW v_canasta_productos AS",
    "SELECT producto_id, nombre_estandar, subcategoria FROM productos",
    "UNION ALL",
    # nombre visible: el que publica Locatel (el más limpio); si no, el de Olímpica o Éxito
    "SELECT g.producto_id, COALESCE(MAX(CASE WHEN a.comercio_id = 'locatel' THEN a.nombre_original END),",
    "  MAX(CASE WHEN a.comercio_id = 'olimpica' THEN a.nombre_original END), MIN(a.nombre_original)) || ' (emparejamiento automático)',",
    "  MIN(t.subcategoria) FROM v_grupos_validados g JOIN anuncios a ON a.anuncio_id = g.anuncio_id",
    "  JOIN atributos_texto t ON t.anuncio_id = g.anuncio_id GROUP BY g.producto_id"))
  DBI::dbExecute(con, paste(
    "CREATE VIEW v_canasta_precios AS",
    "SELECT producto_id, comercio_id, ejecucion_id, precio, comprable FROM v_comparables",
    "UNION ALL",
    "SELECT g.producto_id, v.comercio_id, v.ejecucion_id, v.precio,",
    "  CASE WHEN v.precio IS NOT NULL AND v.disponibilidad = 'disponible' THEN 1 ELSE 0 END",
    "FROM v_grupos_validados g JOIN v_catalogo v ON v.anuncio_id = g.anuncio_id"))
  invisible(TRUE)
}

leer_objetos <- function(ruta = RUTA_OBJETOS) {
  if (!file.exists(ruta)) stop("No existe ", ruta, ". Ejecute primero: Rscript construir_objetos.R", call. = FALSE)
  readRDS(ruta)
}
