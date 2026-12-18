# texto.R -- Taller 4, Minería de Datos
# Procesamiento de texto de los anuncios: normalización, extracción de atributos con reglas,
# gazetteer de marcas. (Fases siguientes agregan: corrección de consultas, vectorización,
# ranking, emparejamiento y tópicos EN ESTE MISMO ARCHIVO.)
# Sin SQL: las consultas viven en db.R. Dependencias: stringi, stringdist (xml2 y SnowballC opcionales).

suppressPackageStartupMessages({ library(stringi); library(stringdist); library(Matrix) })

VERSION_REGLAS <- "t4-f2-0.2"

# ======================================================================
# 1. Normalización (cada paso se puede aplicar por separado y medir su efecto)
# ======================================================================
# Stopwords: SOLO artículos y preposiciones sin carga semántica. Se conservan a propósito
# "sin", "con", "para", "no", "libre", "free": "sin acetona" != "con acetona".
# "una"/"unas" NO se quitan: "uñas" queda como "unas" tras quitar tildes.
STOPWORDS_BASE <- c("de", "del", "la", "las", "el", "los", "un", "unos", "y", "e", "o", "u",
                    "en", "por", "al", "que", "su", "sus", "lo", "le", "a")
STOPWORDS_DOMINIO <- character()   # se decide con las frecuencias reales (fase1_corpus.R)

# 1) HTML -> texto plano (xml2 si está; si no, expresiones regulares)
.html1 <- function(s) {
  s2 <- stri_replace_all_regex(s, "(?i)<br\\s*/?>|</p>|</li>|</div>|</tr>|</h[1-6]>", " ")
  out <- tryCatch(xml2::xml_text(xml2::read_html(paste0("<html><body>", s2, "</body></html>"))),
                  error = function(e) NA_character_)
  if (is.na(out)) {
    out <- stri_replace_all_regex(s2, "<[^>]*>", " ")
    out <- stri_replace_all_fixed(out, c("&nbsp;", "&amp;", "&quot;", "&lt;", "&gt;"),
                                  c(" ", "&", "\"", "<", ">"), vectorize_all = FALSE)
  }
  out
}
html_a_texto <- function(x) {
  x <- as.character(x); x[is.na(x)] <- ""
  hay <- stri_detect_regex(x, "<[a-zA-Z/!][^>]*>|&[#a-zA-Z0-9]+;")
  if (any(hay)) x[hay] <- vapply(x[hay], .html1, "", USE.NAMES = FALSE)
  x
}

# 2) Unicode (NFKC), minúsculas, sin emojis/símbolos, sin tildes (la ñ pasa a n)
min_tildes <- function(x) {
  x <- stri_trans_nfkc(x)
  x <- stri_trans_tolower(x)
  x <- stri_replace_all_regex(x, "[\\p{So}\\p{Sk}\\p{Cs}\\p{Co}\\p{Cf}\\x{FE0F}]", " ")
  x <- stri_trans_general(x, "Latin-ASCII")
  x <- stri_replace_all_regex(x, "[\\p{Cc}\\s]+", " ")
  stri_trim_both(x)
}

# 3) Abreviaturas y palabras compuestas del dominio -> forma única
SINONIMOS <- c(
  "\\bcorta\\s?unas?\\b"          = "cortaunas",
  "\\bcortaunas?\\b"              = "cortaunas",
  "\\bcorta\\s?cuticulas?\\b"     = "cortacuticula",
  "\\bcortacuticulas?\\b"         = "cortacuticula",
  "\\bseca\\s?esmaltes?\\b"       = "secante",
  "\\bquita\\s?esmaltes?\\b"      = "removedor",
  "\\bremover\\b"                 = "removedor",
  "\\besmalt\\b"                  = "esmalte",
  "\\befec\\b"                    = "efecto",
  "\\bevol(?:ut|ution)?\\b"       = "evolution",
  "\\bmanicura\\b"                = "manicure",
  "\\bpintaunas?\\b"             = "esmalte",
  "\\bmls\\b"                     = "ml")
aplicar_sinonimos <- function(x)
  stri_replace_all_regex(x, names(SINONIMOS), unname(SINONIMOS), vectorize_all = FALSE)

# 4) Presentaciones canónicas: "1.000 ml", "1,5 L", "x13 5ml", "0.5Oz", "200 g", "x 3"
#    -> "1000ml", "1500ml", "13.5ml", "14.8ml", "200g", "x3". Unidades: ml, g, und.
#    Los números y las unidades definen la presentación: NO se pierden.
.U <- "(?:ml|mls|cc|lts?|l|litros?|oz|onzas?|kg|gr?s?|gramos?|unds?|unids?|unidad(?:es)?|uds?|pzas?|piezas?|pcs?|pares?)"
PAT_MED   <- paste0("(?<![a-z0-9.,])(?:x\\s*)?(\\d+(?:[.,]\\d+)?)\\.?\\s*", .U, "(?![a-z0-9])")
PAT_NUND  <- "(?<![a-z0-9.,])(\\d{1,2})\\s*(?:unidades|unds?|uds?|pzas?|piezas?|pcs?)\\s*(?:de|x)\\s+(?=\\d)"
PAT_NXMED <- paste0("(?<![a-z0-9.,])(\\d{1,2})(?:x|\\s+x\\s+)(?=\\d+(?:[.,]\\d+)?\\s*", .U, "(?![a-z0-9]))")
.fmt_num <- function(v) sub("\\.0$", "", format(round(v, 1), nsmall = 1, trim = TRUE))
.canon_med <- function(m) {
  r <- regmatches(m, regexec("(\\d+(?:[.,]\\d+)?)\\.?\\s*([a-z]+)$", m, perl = TRUE))[[1]]
  if (length(r) < 3) return(m)
  num <- r[2]; u <- r[3]
  if (grepl("^\\d{1,3}(\\.\\d{3})+$", num) && !grepl("^0", num)) num <- gsub(".", "", num, fixed = TRUE)  # 1.000 = mil
  v <- as.numeric(sub(",", ".", num, fixed = TRUE))
  if (is.na(v)) return(m)
  if      (grepl("^(ml|mls|cc)$", u))        paste0(.fmt_num(v), "ml")
  else if (grepl("^(l|lts?|litros?)$", u))   paste0(.fmt_num(v * 1000), "ml")
  else if (grepl("^(oz|onzas?)$", u))        paste0(.fmt_num(v * 29.5735), "ml")   # onza fluida (se marca de confianza baja)
  else if (u == "kg")                        paste0(.fmt_num(v * 1000), "g")
  else if (grepl("^(g|gr|grs|gs|gramos?)$", u)) paste0(.fmt_num(v), "g")
  else                                       paste0(.fmt_num(v), "und")
}
canonizar_presentaciones <- function(x) {
  # "x13 5ml" (decimal mal escrito con espacio) -> "x13.5ml"
  x <- gsub("(?<![0-9.,])(\\d{1,2})\\s(\\d)(?=\\s*(?:ml|cc)(?![a-z0-9]))", "\\1.\\2", x, perl = TRUE)
  x <- gsub(PAT_NUND,  "x\\1 ", x, perl = TRUE)     # "2 unidades de 400 g" -> "x2 400 g"
  x <- gsub(PAT_NXMED, "x\\1 ", x, perl = TRUE)     # "3 x 200 ml"          -> "x3 200 ml"
  m <- gregexpr(PAT_MED, x, perl = TRUE)
  regmatches(x, m) <- lapply(regmatches(x, m), function(v) vapply(v, .canon_med, "", USE.NAMES = FALSE))
  x <- gsub("(?<![a-z0-9])x\\s*(\\d{1,3})(?![a-z0-9.,])", "x\\1", x, perl = TRUE)          # "x 3" -> "x3"
  x <- gsub("(?<![a-z0-9])(\\d)(?:x|\\s+x\\s+)(\\d)(?![a-z0-9.])", "promo\\1x\\2", x, perl = TRUE) # 2x1 = promoción
  x
}

# 5) Puntuación -> espacio, conservando el punto decimal y el guion bajo
puntuacion <- function(x) {
  x <- gsub("'", "", x, fixed = TRUE)                                           # l'oreal -> loreal
  x <- gsub("(?<=[a-z])-(?=\\d)|(?<=\\d)-(?=[a-z])", "", x, perl = TRUE)        # e-09 -> e09
  x <- gsub("[^a-z0-9._ ]", " ", x)
  x <- gsub("(?<!\\d)\\.|\\.(?!\\d)", " ", x, perl = TRUE)
  trimws(gsub("\\s+", " ", x))
}

# 6) Negaciones y fórmulas: "sin acetona" -> "sin_acetona"; "8 en uno" -> "8en1"; "10 free" -> "10free".
#    "con" NO se une ("con aloe" ~ "aloe"): así "removedor con aloe vera" empareja con "removedor aloe vera".
negaciones <- function(x) {
  x <- gsub("(?<![a-z0-9])(\\d+)\\s+en\\s+(?:uno|una|1)(?![a-z0-9])", "\\1en1", x, perl = TRUE)
  x <- gsub("(?<![a-z0-9])(\\d+)\\s+en\\s+(\\d+)(?![a-z0-9])", "\\1en\\2", x, perl = TRUE)
  x <- gsub("(?<![a-z0-9])(\\d+)\\s+free(?![a-z0-9])", "\\1free", x, perl = TRUE)
  x <- gsub("(?<![a-z0-9_])libre\\s+de\\s+(\\w+)", "libre_\\1", x, perl = TRUE)
  x <- gsub("(?<![a-z0-9_])(?:sin|libre)\\s+(\\w+)", "sin_\\1", x, perl = TRUE)
  x
}

# 7) Stopwords (lista revisada) y letras sueltas
quitar_stopwords <- function(x, sw = c(STOPWORDS_BASE, STOPWORDS_DOMINIO)) {
  vapply(strsplit(x, " ", fixed = TRUE), function(t) {
    t <- t[nzchar(t)]
    paste(t[!(t %in% sw) & !grepl("^[a-z]$", t)], collapse = " ")
  }, "", USE.NAMES = FALSE)
}

# 8) Singularización ligera (variante a comparar; NO se aplica por defecto)
.sing1 <- function(t) {
  if (!grepl("^[a-z]{5,}$", t)) return(t)
  if (grepl("(ores|ones|ales|eres)$", t)) return(sub("es$", "", t))
  if (grepl("[aeiou]s$", t)) return(sub("s$", "", t))
  t
}
singularizar <- function(x)
  vapply(strsplit(x, " ", fixed = TRUE), function(t) paste(vapply(t, .sing1, "", USE.NAMES = FALSE), collapse = " "), "", USE.NAMES = FALSE)

# 9) Stemming Snowball en español (variante opcional; requiere SnowballC)
stemmizar <- function(x) {
  if (!requireNamespace("SnowballC", quietly = TRUE)) stop("Instale SnowballC para usar stemming")
  vapply(strsplit(x, " ", fixed = TRUE), function(t) {
    ok <- grepl("^[a-z]{4,}$", t)
    t[ok] <- SnowballC::wordStem(t[ok], "spanish")
    paste(t, collapse = " ")
  }, "", USE.NAMES = FALSE)
}

PASOS_NORM <- list(html = html_a_texto, minusculas = min_tildes, sinonimos = aplicar_sinonimos,
                   presentaciones = canonizar_presentaciones, puntuacion = puntuacion,
                   negaciones = negaciones, stopwords = quitar_stopwords,
                   singular = singularizar, stem = stemmizar)

# Aplica los pasos en orden hasta `hasta`. Por defecto termina en "stopwords".
# Para extraer atributos se usa hasta = "negaciones" (aún con las palabras vacías).
normalizar_texto <- function(x, hasta = "stopwords") {
  x <- as.character(x); x[is.na(x)] <- ""
  hasta <- match.arg(hasta, names(PASOS_NORM))
  for (f in PASOS_NORM[seq_len(match(hasta, names(PASOS_NORM)))]) x <- f(x)
  x
}

tokenizar <- function(x) lapply(strsplit(x, " ", fixed = TRUE), function(t) t[nzchar(t)])

# Tamaño del vocabulario tras cada paso (para el informe)
efecto_vocabulario <- function(x, pasos = names(PASOS_NORM)) {
  x <- as.character(x); x[is.na(x)] <- ""
  voc <- function(z) { t <- unlist(strsplit(z, " ", fixed = TRUE)); t <- t[nzchar(t)]; c(length(unique(t)), length(t)) }
  v <- voc(x); res <- data.frame(paso = "crudo", vocabulario = v[1], tokens = v[2])
  for (p in pasos) { x <- PASOS_NORM[[p]](x); v <- voc(x); res <- rbind(res, data.frame(paso = p, vocabulario = v[1], tokens = v[2])) }
  res$cambio_pct <- c(NA, round(100 * diff(res$vocabulario) / head(res$vocabulario, -1), 1))
  res
}

# ======================================================================
# 2. Texto del anuncio
# ======================================================================
# Nombre + nombre del SKU cuando aporta algo distinto (p. ej. el tono). El texto original no se modifica.
texto_nombre <- function(nom, sku_nom) {
  nom <- as.character(nom); sku_nom <- as.character(sku_nom)
  nom[is.na(nom)] <- ""
  igual <- is.na(sku_nom) | sku_nom == "" | sku_nom == nom
  contiene <- !igual & stri_detect_fixed(tolower(sku_nom), tolower(nom)) & nzchar(nom)
  ifelse(igual, nom, ifelse(contiene, sku_nom, paste(nom, sku_nom)))
}

# ======================================================================
# 3. Gazetteer de marcas (construido del corpus) y unificación con Levenshtein
# ======================================================================
MARCAS_VACIAS <- c("", "generico", "generica", "sin marca", "na", "n a", "marca exclusiva")

.limpiar_marca <- function(x) {
  k <- normalizar_texto(x, "puntuacion")
  k <- gsub("\\b(marca exclusiva|cosmetics?|professional|colombia|ltda|sas|paris)\\b", " ", k)
  trimws(gsub("\\s+", " ", k))
}

# Une claves con distancia de Levenshtein pequeña. Salvaguardas contra unir marcas distintas:
# (distancia de Damerau-Levenshtein: una transposición cuenta 1)
#  - ambas con al menos `min_len` letras (1 edición; 2 ediciones si ambas tienen >= 9),
#  - misma letra inicial y mismos dígitos,
#  - NO se une si ambas son frecuentes (min(n) >= guarda_freq): serían marcas reales distintas.
# Devuelve la tabla clave -> marca canónica y una lista de pares cercanos NO unidos, para revisión manual.
construir_gazetteer <- function(marca, umbral = 1L, min_len = 5L, guarda_freq = 10L) {
  raw <- as.character(marca); key <- .limpiar_marca(raw)
  ok <- !is.na(raw) & !(key %in% MARCAS_VACIAS)
  tb <- table(key[ok]); keys <- names(tb); n <- as.integer(tb)
  disp <- vapply(keys, function(k) {
    r <- names(sort(table(raw[ok & key == k]), decreasing = TRUE))[1]
    if (identical(.limpiar_marca(r), normalizar_texto(r, "puntuacion"))) r else stri_trans_totitle(k)   # sin sufijos como "marca exclusiva"
  }, "")
  d <- stringdistmatrix(keys, keys, method = "dl")   # Levenshtein con transposición (vogue/vouge = 1)
  nc <- nchar(keys)
  grupo <- seq_along(keys)
  raiz <- function(i) { while (grupo[i] != i) i <- grupo[i]; i }
  pares <- which(d > 0 & d <= 2 & upper.tri(d), arr.ind = TRUE)
  rev <- data.frame(a = character(), b = character(), distancia = integer(), motivo = character(), stringsAsFactors = FALSE)
  for (r in seq_len(nrow(pares))) {
    i <- pares[r, 1]; j <- pares[r, 2]
    tol <- if (min(nc[i], nc[j]) >= 9) 2L else umbral
    cumple <- min(nc[i], nc[j]) >= min_len && d[i, j] <= tol &&
      substr(keys[i], 1, 1) == substr(keys[j], 1, 1) &&
      identical(gsub("\\D", "", keys[i]), gsub("\\D", "", keys[j]))
    if (cumple && min(n[i], n[j]) < guarda_freq) {
      ri <- raiz(i); rj <- raiz(j); if (ri != rj) grupo[rj] <- ri
    } else rev <- rbind(rev, data.frame(a = keys[i], b = keys[j], distancia = d[i, j],
                                        motivo = "cercanas, no unidas", stringsAsFactors = FALSE))
  }
  # prefijos ("toy" / "toy style"): se listan para revisión, no se unen solos
  for (i in seq_along(keys)) for (j in seq_along(keys))
    if (i != j && nc[i] >= 3 && startsWith(keys[j], paste0(keys[i], " ")))
      rev <- rbind(rev, data.frame(a = keys[i], b = keys[j], distancia = NA_integer_,
                                   motivo = "una es prefijo de la otra", stringsAsFactors = FALSE))
  raices <- vapply(seq_along(keys), raiz, 1L)
  canon <- vapply(seq_along(keys), function(i) { g <- which(raices == raices[i]); g[which.max(n[g])] }, 1L)
  tabla <- data.frame(clave = keys, n = n, marca_clave = keys[canon], marca = disp[canon],
                      unida = canon != seq_along(keys), stringsAsFactors = FALSE)
  list(tabla = tabla, revisar = rev, umbral = umbral, min_len = min_len, guarda_freq = guarda_freq)
}

# Marca de cada anuncio: primero el campo del comercio (unificado); si es vacío o "genérico",
# se busca en el nombre la marca más larga del gazetteer. Devuelve marca, clave y la fuente.
asignar_marca <- function(marca_campo, texto_puntuado, gaz) {
  k <- .limpiar_marca(marca_campo)
  tb <- gaz$tabla
  i <- match(k, tb$clave)
  marca <- tb$marca[i]; clave <- tb$marca_clave[i]
  fuente <- ifelse(is.na(i), NA_character_, "campo")
  pend <- which(is.na(i))
  if (length(pend)) {
    cand <- unique(tb[nchar(tb$marca_clave) >= 3, c("marca_clave", "marca")])
    cand <- cand[order(-nchar(cand$marca_clave)), ]
    pad <- paste0(" ", texto_puntuado, " ")
    for (r in seq_len(nrow(cand))) {
      if (!length(pend)) break
      hit <- pend[stri_detect_fixed(pad[pend], paste0(" ", cand$marca_clave[r], " "))]
      if (length(hit)) { marca[hit] <- cand$marca[r]; clave[hit] <- cand$marca_clave[r]; fuente[hit] <- "texto"
                         pend <- setdiff(pend, hit) }
    }
  }
  data.frame(marca = marca, marca_clave = clave, marca_fuente = fuente, stringsAsFactors = FALSE)
}

# ======================================================================
# 4. Tipo de producto, tono, color y variante
# ======================================================================
TIPOS <- c(                       # el primero que coincide gana
  kit           = "\\b(set|kit|combo|estuche|maletin)\\b",
  removedor     = "\\bremovedor",
  secante       = "\\bsecante|\\bseca\\b",
  top_coat      = "\\btop\\s?coat\\b",
  base          = "\\bbase\\b",
  endurecedor   = "endurecedor|fortalecedor|tratamiento|recuperador|regenerador|antimordidas?|crecimiento",
  brillo        = "\\bbrillo\\b",
  cortacuticula = "cortacuticula|alicate",
  cortaunas     = "cortaunas",
  lima          = "\\blimas?\\b",
  pincel        = "\\bpincel",
  pinza         = "\\bpinzas?\\b",
  cuidado_cuticula = "\\bcuticulas?\\b",
  postizas      = "postiz|press on",
  esmalte       = "\\besmaltes?\\b")
ACCESORIOS <- c("lima", "cortaunas", "cortacuticula", "pincel", "pinza")

detectar_tipo <- function(texto) {
  out <- rep(NA_character_, length(texto))
  for (nm in names(TIPOS)) { h <- is.na(out) & stri_detect_regex(texto, TIPOS[[nm]]); out[h] <- nm }
  out
}

COLORES <- c("blanco", "negro", "rojo", "rosa", "rosado", "azul", "verde", "violeta", "morado", "lila", "nude",
             "nacar", "dorado", "oro", "plata", "plateado", "amarillo", "naranja", "gris", "cafe", "chocolate",
             "coral", "fucsia", "granate", "lavanda", "turquesa", "transparente", "traslucido", "vino", "beige")

.PAT_TONO <- "(?<![a-z0-9])(?:tono|tn|tonalidad|color|nt|no|n|ref|numero|num)\\s*([a-z]?\\d{1,4}[a-z]?)(?![a-z0-9.])"
extraer_tono <- function(texto) {
  m <- stri_match_first_regex(texto, .PAT_TONO)[, 2]
  sub("^([a-z]?)0+(\\d)", "\\1\\2", m)       # "09" == "9"
}
extraer_color <- function(texto) {
  vapply(strsplit(texto, " ", fixed = TRUE), function(t) { h <- t[t %in% COLORES]; if (length(h)) h[1] else NA_character_ }, "")
}

# Variante: lo que queda del texto tras quitar marca, tipo, medidas, packs, tono y palabras vacías
.GENERICAS <- c("esmalte", "removedor", "base", "secante", "brillo", "lima", "cortaunas", "cortacuticula",
                "pincel", "pinza", "set", "kit", "tono", "tn", "nt", "no", "unas", "para", "con")
extraer_variante <- function(texto_neg, marca_clave, tono) {
  mapply(function(t, mk, tn) {
    tok <- strsplit(t, " ", fixed = TRUE)[[1]]; tok <- tok[nzchar(tok)]
    mt <- if (is.na(mk)) character() else strsplit(mk, " ", fixed = TRUE)[[1]]
    tok <- tok[!(tok %in% c(mt, STOPWORDS_BASE, .GENERICAS)) & !grepl("^[a-z]$", tok) &
               !grepl("^\\d+(\\.\\d+)?(ml|g|und)$", tok) & !grepl("^x\\d+$|^promo\\dx\\d$", tok) &
               !(!is.na(tn) & sub("^([a-z]?)0+(\\d)", "\\1\\2", tok) == tn)]
    paste(tok, collapse = " ")
  }, texto_neg, marca_clave, tono, USE.NAMES = FALSE)
}

# ======================================================================
# 5. Presentación: contenido, unidad y número de unidades (a partir del texto canónico)
# ======================================================================
.parse_pres <- function(t) {
  tok <- strsplit(t, " ", fixed = TRUE)[[1]]; tok <- tok[nzchar(tok)]
  es_med <- grepl("^\\d+(\\.\\d+)?(ml|g|und)$", tok)
  med <- tok[es_med]
  uni <- sub("^[0-9.]+", "", med); val <- as.numeric(sub("(ml|g|und)$", "", med))
  mg <- which(uni %in% c("ml", "g"))
  sel <- if (length(mg)) mg[1] else if (length(med)) 1L else NA_integer_
  n <- NA_integer_
  px <- tok[grepl("^x\\d{1,3}$", tok)]
  if (length(px)) n <- as.integer(sub("x", "", px[1]))
  if (is.na(n) && "duo" %in% tok) n <- 2L
  if (is.na(n) && "trio" %in% tok) n <- 3L
  if (is.na(n) && "pack" %in% tok) {
    j <- which(tok == "pack")[1] + 1L
    if (!is.na(tok[j]) && tok[j] == "de") j <- j + 1L
    if (!is.na(tok[j]) && grepl("^\\d{1,2}$", tok[j])) n <- as.integer(tok[j])
  }
  list(unitario = if (is.na(sel)) NA_real_ else val[sel], unidad = if (is.na(sel)) NA_character_ else uni[sel],
       n = n, es_kit = any(tok %in% c("set", "kit", "combo", "estuche", "maletin")),
       promo = any(grepl("^promo\\dx\\d$", tok)),
       multiples = length(unique(med[uni %in% c("ml", "g")])) > 1,
       onza = FALSE)
}

# Contenido de cada anuncio: nombre -> ficha técnica -> descripción; lo que no se encuentra queda NA.
# Solo para accesorios sin medida se asume 1 unidad, marcado como "inferido".
atributos_presentacion <- function(can_nombre, ficha, des, tipo, nombre_crudo = NULL) {
  nn <- length(can_nombre)
  pn <- lapply(can_nombre, .parse_pres)
  g <- function(campo, tipo_v) vapply(pn, function(p) { v <- p[[campo]]; if (is.null(v) || length(v) == 0) tipo_v else v }, tipo_v)
  unit <- g("unitario", 0); uni <- g("unidad", ""); n <- g("n", 0L)
  kit <- g("es_kit", TRUE); promo <- g("promo", TRUE); mult <- g("multiples", TRUE)
  fuente <- ifelse(is.na(uni), NA_character_, "nombre")
  inferido <- rep(FALSE, nn)
  for (campo in c("ficha", "descripcion")) {
    src <- if (campo == "ficha") ficha else des
    falta <- which(is.na(uni) & !is.na(src) & nzchar(src))
    if (!length(falta)) next
    cn <- normalizar_texto(src[falta], "negaciones")
    pf <- lapply(cn, .parse_pres)
    for (k in seq_along(falta)) {
      p <- pf[[k]]; i <- falta[k]
      if (!is.na(p$unidad)) {
        unit[i] <- p$unitario; uni[i] <- p$unidad; fuente[i] <- campo; mult[i] <- p$multiples
        if (is.na(n[i]) && !is.na(p$n) && campo == "ficha") n[i] <- p$n
      }
    }
  }
  # accesorios sin medida: 1 unidad (inferido); packs sin medida: unidades del pack
  acc <- is.na(uni) & tipo %in% ACCESORIOS
  unit[acc] <- 1; uni[acc] <- "und"; fuente[acc] <- "inferido"; inferido[acc] <- TRUE
  solo_pack <- is.na(uni) & !is.na(n)
  unit[solo_pack] <- 1; uni[solo_pack] <- "und"; fuente[solo_pack] <- "pack"; inferido[solo_pack] <- TRUE
  n_final <- ifelse(is.na(n), ifelse(is.na(uni), NA_integer_, 1L), n)
  data.frame(contenido_unitario = unit, unidad = uni, n_unidades = as.integer(n_final),
             contenido_total = unit * n_final, es_kit = kit, promo_nxm = promo,
             fuente_contenido = fuente, contenido_inferido = inferido, medidas_multiples = mult,
             stringsAsFactors = FALSE)
}

# ======================================================================
# 6. Atributos de todo el corpus
# ======================================================================
# d: data.frame con anuncio_id, nom, sku_nom, marca, des, ficha (db_corpus_anuncios()).
atributos_anuncios <- function(d, gaz = construir_gazetteer(d$marca)) {
  txt  <- texto_nombre(d$nom, d$sku_nom)
  neg  <- normalizar_texto(txt, "negaciones")                  # canónico, aún con palabras vacías
  punt <- normalizar_texto(txt, "puntuacion")
  mk   <- asignar_marca(d$marca, punt, gaz)
  tipo <- detectar_tipo(neg)
  ficha <- if ("ficha" %in% names(d)) d$ficha else rep(NA_character_, nrow(d))
  des   <- if ("des" %in% names(d)) html_a_texto(d$des) else rep(NA_character_, nrow(d))
  pres <- atributos_presentacion(neg, ficha, des, tipo)
  tono <- extraer_tono(neg)
  data.frame(anuncio_id = d$anuncio_id, texto_nombre = txt, texto_norm = quitar_stopwords(neg),
             mk, tipo = tipo, pres, tono = tono, color = extraer_color(neg),
             variante = extraer_variante(neg, mk$marca_clave, tono),
             version_reglas = VERSION_REGLAS, stringsAsFactors = FALSE)
}


# ======================================================================
# 7. Índice de recuperación (matrices dispersas, se precalcula y se guarda en .rds)
# ======================================================================
.matriz_cuentas <- function(tokens, vocab) {
  i <- rep(seq_along(tokens), lengths(tokens)); j <- match(unlist(tokens), vocab); ok <- !is.na(j)
  sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(tokens), length(vocab)))   # duplicados se suman
}
.norm_filas <- function(X) { n <- sqrt(rowSums(X^2)); n[n == 0] <- 1; as(Diagonal(x = 1 / n) %*% X, "CsparseMatrix") }
.tfidf <- function(C, idf) { C@x <- log1p(C@x); .norm_filas(C %*% Diagonal(x = idf)) }
.ngramas <- function(x, n = 3:4) lapply(paste0(" ", x, " "), function(s) {
  L <- nchar(s); unlist(lapply(n, function(k) if (L >= k) substring(s, 1:(L - k + 1), k:L) else character())) })

# atr: data.frame con anuncio_id y texto_norm (nombre normalizado, sin palabras vacías).
construir_indice <- function(atr, min_df = 1L, min_df_chars = 2L, n_chars = 3:4, k1 = 1.2, b = 0.75) {
  txt <- atr$texto_norm; txt[is.na(txt)] <- ""
  tok <- tokenizar(txt)
  df <- table(unlist(lapply(tok, unique))); vocab <- names(df)[df >= min_df]
  C <- .matriz_cuentas(tok, vocab); N <- nrow(C); dfv <- colSums(C > 0); names(dfv) <- vocab
  idf <- log((N + 1) / (dfv + 1)) + 1
  # BM25: peso precalculado por (documento, término)
  idf_bm <- log(1 + (N - dfv + 0.5) / (dfv + 0.5)); dl <- rowSums(C); avgdl <- mean(dl)
  tr <- summary(C)
  W <- sparseMatrix(i = tr$i, j = tr$j, x = idf_bm[tr$j] * tr$x * (k1 + 1) / (tr$x + k1 * (1 - b + b * dl[tr$i] / avgdl)),
                    dims = dim(C))
  # n-gramas de caracteres (tolera errores de digitación y abreviaturas)
  tc <- .ngramas(txt, n_chars); dfc <- table(unlist(lapply(tc, unique))); vocab_c <- names(dfc)[dfc >= min_df_chars]
  Cc <- .matriz_cuentas(tc, vocab_c); idf_c <- log((N + 1) / (colSums(Cc > 0) + 1)) + 1
  list(anuncio_id = atr$anuncio_id, texto_norm = txt, N = N, vocab = vocab, df = dfv, idf = idf,
       X_tfidf = .tfidf(C, idf), W_bm25 = W, k1 = k1, b = b, avgdl = avgdl,
       vocab_c = vocab_c, idf_c = idf_c, X_chars = .tfidf(Cc, idf_c), n_chars = n_chars,
       min_df = min_df, min_df_chars = min_df_chars)
}

resumen_indice <- function(idx) {
  f <- function(nm, M, v) data.frame(representacion = nm, documentos = nrow(M), dimension = ncol(M), vocabulario = v,
                                     no_ceros = length(M@x), pct_no_cero = round(100 * length(M@x) / prod(dim(M)), 3),
                                     mb = round(as.numeric(object.size(M)) / 1e6, 2))
  rbind(f("TF-IDF palabras (coseno)", idx$X_tfidf, length(idx$vocab)),
        f("BM25 palabras", idx$W_bm25, length(idx$vocab)),
        f(paste0("TF-IDF n-gramas de caracteres (", paste(range(idx$n_chars), collapse = "-"), ")"), idx$X_chars, length(idx$vocab_c)))
}

# ---- corrección de la consulta -------------------------------------------------------------------
# Solo se corrige un token alfabético de >= 4 letras que NO está en el vocabulario del corpus
# (así no se tocan palabras válidas, marcas del corpus, números, medidas ni tokens con guion bajo).
# Se elige el término del vocabulario a menor distancia de Damerau-Levenshtein (<= 1; <= 2 si el token tiene >= 7 letras);
# a igual distancia gana el más frecuente, y el candidato debe aparecer en >= 2 anuncios.
corregir_consulta <- function(q, idx) {
  qn <- normalizar_texto(q)
  tok <- strsplit(qn, " ", fixed = TRUE)[[1]]; tok <- tok[nzchar(tok)]
  vc <- idx$vocab[grepl("^[a-z]{4,}$", idx$vocab) & idx$df >= 2]
  corr <- tok
  for (i in seq_along(tok)) {
    t <- tok[i]
    if (!grepl("^[a-z]{4,}$", t) || t %in% idx$vocab || !length(vc)) next
    d <- stringdist(t, vc, method = "dl"); m <- min(d)
    if (m > (if (nchar(t) >= 7) 2 else 1)) next
    cand <- vc[d == m]; corr[i] <- cand[which.max(idx$df[cand])]
  }
  list(original = q, normalizada = paste(tok, collapse = " "), corregida = paste(corr, collapse = " "),
       cambios = data.frame(original = tok[tok != corr], corregida = corr[tok != corr], stringsAsFactors = FALSE))
}

# ---- recuperación ----------------------------------------------------------------------------------
.vec_consulta <- function(tokens, vocab, idf) {
  v <- numeric(length(vocab)); j <- match(tokens, vocab); j <- j[!is.na(j)]
  if (length(j)) { tb <- table(j); k <- as.integer(names(tb)); v[k] <- log1p(as.numeric(tb)) * idf[k]; v <- v / sqrt(sum(v^2)) }
  v
}
.puntajes <- function(q, idx, estrategia) {
  tok <- strsplit(q, " ", fixed = TRUE)[[1]]; tok <- tok[nzchar(tok)]
  switch(estrategia,
    tfidf = as.numeric(idx$X_tfidf %*% .vec_consulta(tok, idx$vocab, idx$idf)),
    bm25  = { j <- unique(match(tok, idx$vocab)); j <- j[!is.na(j)]
              if (length(j)) as.numeric(rowSums(idx$W_bm25[, j, drop = FALSE])) else numeric(idx$N) },
    chars = as.numeric(idx$X_chars %*% .vec_consulta(unlist(.ngramas(q, idx$n_chars)), idx$vocab_c, idx$idf_c)))
}
ESTRATEGIAS <- c(tfidf = "TF-IDF + coseno", bm25 = "BM25", chars = "TF-IDF n-gramas de caracteres")
MIN_COSENO <- 0.15     # por debajo de este coseno un anuncio no se considera relevante (tfidf y chars)

# candidatos: vector de anuncio_id permitidos (p. ej. los que pasan los filtros del panel lateral)
buscar_anuncios <- function(consulta, idx, estrategia = c("tfidf", "bm25", "chars"), k = 10,
                            corregir = TRUE, candidatos = NULL) {
  estrategia <- match.arg(estrategia)
  cc <- corregir_consulta(consulta, idx)
  q <- if (corregir) cc$corregida else cc$normalizada
  salida <- function(res, msg = NA_character_) list(consulta_original = consulta, consulta_usada = q,
    corregida = corregir && !identical(cc$corregida, cc$normalizada), estrategia = estrategia, resultados = res, mensaje = msg)
  if (!nzchar(trimws(q))) return(salida(data.frame(), "Escriba lo que busca (por ejemplo: esmalte masglo 13.5 ml)."))
  s <- .puntajes(q, idx, estrategia)
  if (!is.null(candidatos)) s[!(idx$anuncio_id %in% candidatos)] <- 0
  s[s < (if (estrategia == "bm25") 1e-9 else MIN_COSENO)] <- 0
  n <- min(k, sum(s > 0))
  if (n == 0) return(salida(data.frame(), "Ningún anuncio es relevante para esta consulta. Pruebe con otras palabras."))
  o <- order(-s, idx$anuncio_id)[seq_len(n)]
  salida(data.frame(posicion = seq_len(n), anuncio_id = idx$anuncio_id[o], puntaje = round(s[o], 4)))
}

# Precio por unidad de contenido (nunca mezcla unidades: la unidad viaja con el valor)
precio_unitario <- function(precio, contenido_total, unidad) {
  pu <- ifelse(!is.na(precio) & !is.na(contenido_total) & contenido_total > 0, precio / contenido_total, NA_real_)
  data.frame(precio_unitario = pu, unidad_unitario = ifelse(is.na(pu), NA_character_,
             c(ml = "mL", g = "g", und = "unidad")[unidad]), stringsAsFactors = FALSE)
}

# ======================================================================
# 8. Emparejamiento automático entre comercios (SIN ean, INVIMA, SKU ni producto_id)
# ======================================================================
.jaccard_txt <- function(a, b) {
  mapply(function(x, y) {
    tx <- unique(strsplit(x, " ", fixed = TRUE)[[1]]); ty <- unique(strsplit(y, " ", fixed = TRUE)[[1]])
    tx <- tx[nzchar(tx)]; ty <- ty[nzchar(ty)]
    if (!length(tx) && !length(ty)) return(1)          # ambas sin variante: mismo producto genérico
    if (!length(tx) || !length(ty)) return(0.6)        # una sin variante: no se sabe
    length(intersect(tx, ty)) / length(union(tx, ty))
  }, a, b, USE.NAMES = FALSE)
}

# atr: atributos_anuncios() + columna comercio. Devuelve los pares "mejor mutuo" entre cada par de comercios.
# Reglas duras: misma marca; mismo tipo (si ambos lo tienen); mismo tono (si ambos lo tienen); mismo es_kit;
# si ambos tienen contenido: misma unidad, mismo contenido unitario (tol. relativa) y mismo número de unidades.
# Puntaje = (w_txt * coseno TF-IDF + (1 - w_txt) * Jaccard de variante) * penalización si falta el contenido en algún lado.
emparejar_anuncios <- function(atr, idx, w_txt = 0.5, tol_rel = 0.02, penal_contenido = 0.85) {
  a <- atr[!is.na(atr$marca_clave), ]
  cms <- sort(unique(a$comercio)); out <- list()
  for (i in seq_along(cms)) for (j in seq_along(cms)) if (i < j) {
    A <- a[a$comercio == cms[i], ]; B <- a[a$comercio == cms[j], ]
    p <- merge(A, B, by = "marca_clave", suffixes = c("_a", "_b"))
    if (!nrow(p)) next
    ok <- (is.na(p$tipo_a) | is.na(p$tipo_b) | p$tipo_a == p$tipo_b) &
          (is.na(p$tono_a) | is.na(p$tono_b) | p$tono_a == p$tono_b) & (p$es_kit_a == p$es_kit_b)
    ka <- !is.na(p$unidad_a); kb <- !is.na(p$unidad_b); amb <- ka & kb
    na_ <- ifelse(is.na(p$n_unidades_a), 1L, p$n_unidades_a); nb_ <- ifelse(is.na(p$n_unidades_b), 1L, p$n_unidades_b)
    mismo <- p$unidad_a %in% p$unidad_b & p$unidad_a == p$unidad_b &
      abs(p$contenido_unitario_a - p$contenido_unitario_b) <= tol_rel * pmax(p$contenido_unitario_a, p$contenido_unitario_b) & na_ == nb_
    ok <- ok & (!amb | (!is.na(mismo) & mismo))
    p <- p[ok, ]; amb <- amb[ok]; if (!nrow(p)) next
    ia <- match(p$anuncio_id_a, idx$anuncio_id); ib <- match(p$anuncio_id_b, idx$anuncio_id)
    s_txt <- unlist(lapply(split(seq_along(ia), ceiling(seq_along(ia) / 20000)), function(ch)
      as.numeric(rowSums(idx$X_tfidf[ia[ch], , drop = FALSE] * idx$X_tfidf[ib[ch], , drop = FALSE]))), use.names = FALSE)
    s_var <- .jaccard_txt(p$variante_a, p$variante_b)
    s_var <- ifelse(!is.na(p$tono_a) & !is.na(p$tono_b), pmax(s_var, 0.9), s_var)   # mismo tono (ya filtrado)
    pun <- (w_txt * s_txt + (1 - w_txt) * s_var) * ifelse(amb, 1, penal_contenido)
    out[[length(out) + 1]] <- data.frame(anuncio_a = p$anuncio_id_a, anuncio_b = p$anuncio_id_b,
      comercio_a = cms[i], comercio_b = cms[j], puntaje = round(pun, 4), s_texto = round(s_txt, 4),
      s_variante = round(s_var, 4), contenido_conocido = amb, stringsAsFactors = FALSE)
  }
  if (!length(out)) return(data.frame())
  P <- do.call(rbind, out); P <- P[order(-P$puntaje, P$anuncio_a, P$anuncio_b), ]
  # mejor par mutuo: b es el mejor de a en el comercio de b, y a es el mejor de b en el comercio de a
  P <- P[!duplicated(P[c("anuncio_a", "comercio_b")]) & !duplicated(P[c("anuncio_b", "comercio_a")]), ]
  rownames(P) <- NULL; P
}

# Precisión, exhaustividad y F1 por umbral. ref: anuncio_id, comercio, ean, producto_id (SOLO evaluación).
# Dos referencias: "comparables" (mismo producto_id) y "ean" (mismo EAN normalizado, solo anuncios con EAN).
pares_referencia <- function(ref, por = c("producto_id", "ean")) {
  por <- match.arg(por); r <- ref[!is.na(ref[[por]]) & nzchar(as.character(ref[[por]])), ]
  if (por == "ean") r <- r[nchar(r$ean) >= 8, ]
  do.call(rbind, lapply(split(r, r[[por]]), function(g) {
    if (nrow(g) < 2) return(NULL)
    cmb <- t(combn(nrow(g), 2)); cmb <- cmb[g$comercio[cmb[, 1]] != g$comercio[cmb[, 2]], , drop = FALSE]
    if (!nrow(cmb)) return(NULL)
    data.frame(clave = paste(pmin(g$anuncio_id[cmb[, 1]], g$anuncio_id[cmb[, 2]]), pmax(g$anuncio_id[cmb[, 1]], g$anuncio_id[cmb[, 2]])))
  }))
}
evaluar_umbrales <- function(pares, ref, umbrales = seq(0.3, 0.95, by = 0.05)) {
  ref$ean <- sub("^0+", "", gsub("\\D", "", ref$ean)); ref$ean[nchar(ref$ean) < 8] <- NA
  pares$clave <- paste(pmin(pares$anuncio_a, pares$anuncio_b), pmax(pares$anuncio_a, pares$anuncio_b))
  res <- list()
  for (por in c("producto_id", "ean")) {
    pos <- pares_referencia(ref, por)$clave; en_ref <- ref$anuncio_id[!is.na(ref[[por]])]
    u <- pares[pares$anuncio_a %in% en_ref & pares$anuncio_b %in% en_ref, ]
    for (t in umbrales) {
      pr <- u[u$puntaje >= t, ]; tp <- sum(pr$clave %in% pos)
      P <- if (nrow(pr)) tp / nrow(pr) else NA; R <- if (length(pos)) tp / length(pos) else NA
      res[[length(res) + 1]] <- data.frame(referencia = if (por == "ean") "ean" else "comparables", umbral = t,
        positivos_ref = length(pos), propuestos = nrow(pr), vp = tp, precision = round(P, 3), recall = round(R, 3),
        f1 = round(ifelse(is.na(P) | is.na(R) | P + R == 0, NA, 2 * P * R / (P + R)), 3))
    }
  }
  do.call(rbind, res)
}

# ======================================================================
# 9. Temas: LSA (SVD truncada de TF-IDF) + k-means
# ======================================================================
temas_lsa_kmeans <- function(idx, k_lsa = 40, ks = 4:12, seed = 1, nstart = 10) {
  if (!requireNamespace("irlba", quietly = TRUE) || !requireNamespace("cluster", quietly = TRUE))
    stop("Instale los paquetes irlba y cluster")
  set.seed(seed)
  sv <- irlba::irlba(idx$X_tfidf, nv = min(k_lsa, ncol(idx$X_tfidf) - 1))
  Z <- as.matrix(idx$X_tfidf %*% sv$v); Z <- Z / pmax(sqrt(rowSums(Z^2)), 1e-12)
  D <- dist(Z)
  mod <- lapply(ks, function(k) kmeans(Z, centers = k, nstart = nstart, iter.max = 50))
  names(mod) <- ks
  sil <- vapply(mod, function(m) mean(cluster::silhouette(m$cluster, D)[, 3]), 0)
  list(Z = Z, ks = data.frame(k = ks, silueta = round(sil, 4), wss = vapply(mod, function(m) m$tot.withinss, 0)), modelos = mod)
}
describir_temas <- function(idx, grupo, n_terminos = 8, n_ejemplos = 5, textos = NULL) {
  X <- idx$X_tfidf
  lapply(sort(unique(grupo)), function(g) {
    i <- which(grupo == g); cen <- colMeans(X[i, , drop = FALSE]); top <- order(-cen)[seq_len(n_terminos)]
    sim <- as.numeric(X[i, , drop = FALSE] %*% (cen / sqrt(sum(cen^2))))
    list(tema = g, n = length(i), terminos = idx$vocab[top], ejemplos = idx$anuncio_id[i][order(-sim)][seq_len(min(n_ejemplos, length(i)))])
  })
}

# Umbral de emparejamiento y nombre del método (se justifica con la curva de fase3_emparejamiento_temas.R)
UMBRAL_EMPAREJAMIENTO <- 0.35
METODO_EMPAREJAMIENTO <- "tfidf_reglas_v1"
