# =============================================================================
# texto.R  -  Modulo de texto del Taller 4 (clases 22 y 23)
# -----------------------------------------------------------------------------
# Funciones PURAS (sin SQL, sin Shiny) que usan tanto la aplicacion como el
# documento reproducible y las pruebas:
#   1. normalizacion y tokenizacion del texto            (clase 22)
#   2. extraccion de atributos con reglas + gazetteer     (clase 22)
#   3. correccion ortografica de la consulta              (clase 22)
#   4. vectorizacion (TF-IDF, BM25, n-gramas, LSA)        (clase 23)
#   5. ranking / buscador                                 (clase 23)
#   6. emparejamiento de anuncios entre comercios         (clase 23)
#   7. temas: LSA + K-means                               (clase 23)
# Solo depende de Matrix y stringi (ya incluidos en renv.lock).
# El codigo evita acentos en patrones: todo se compara sobre texto normalizado.
# =============================================================================

suppressPackageStartupMessages({
  library(Matrix)
})

# ----------------------------------------------------------------------------
# 0. Constantes linguisticas (decisiones justificadas en taller_4.qmd)
# ----------------------------------------------------------------------------

# Stopwords REVISADAS: solo articulos, preposiciones y conectores que no cambian
# el producto. Se conservan "sin", "no", "mas", "menos": "sin lagrimas",
# "sin fragancia" o "no irrita" cambian el producto. Tampoco se elimina "kids".
STOPWORDS_REVISADAS <- c("de", "del", "la", "las", "el", "los", "lo", "y", "e",
                         "o", "u", "a", "al", "en", "un", "una", "unos", "unas",
                         "por", "con", "para", "x", "c", "es", "se", "su", "sus")

# Lista "ciega": una lista generica de stopwords del espanol aplicada sin revisar.
# Solo se usa para MOSTRAR el dano que causa (ver el documento).
STOPWORDS_CIEGAS <- unique(c(STOPWORDS_REVISADAS, "sin", "no", "mas", "menos",
                             "muy", "si", "ya", "ni", "que", "como", "pero",
                             "entre", "hasta", "desde", "sobre", "tan"))

# Palabras de envase / empaque: no distinguen un producto de otro
PALABRAS_ENVASE <- c("frasco", "botella", "bolsa", "caja", "envase", "envases",
                     "tripack", "sixpack", "cada", "uno", "unidad")

# Sinonimos de UNA palabra (variantes ortograficas, anglicismos, abreviaturas).
# La clave es la forma escrita (sin tildes); el valor, la forma canonica.
SINONIMOS_TOKEN <- c(
  shampoo = "champu", shampu = "champu", sampoo = "champu", champoo = "champu",
  champus = "champu", sham = "champu",
  aco = "acondicionador", acond = "acondicionador",
  baby = "bebe", beby = "bebe", bebes = "bebe", bb = "bebe",
  ninos = "kids", ninas = "kids", nino = "kids", nina = "kids",
  infantil = "kids", infantiles = "kids", kid = "kids",
  pelo = "cabello", cabellos = "cabello",
  lotion = "locion", lociones = "locion",
  perfume = "colonia", fragancia = "colonia",
  refil = "repuesto", refill = "repuesto", recambio = "repuesto",
  hidratacion = "humectacion", hidratante = "humectante",
  tabletas = "tab", tableta = "tab", tabs = "tab", comprimidos = "tab",
  capsulas = "cap", capsula = "cap", caps = "cap",
  bloqueador = "protector"
)

# Sinonimos de varias palabras (se aplican sobre el texto normalizado)
SINONIMOS_FRASE <- c(
  "\\bno lagrimas\\b" = "sin lagrimas",
  "\\bbloqueador solar\\b" = "protector solar",
  "\\bfiltro solar\\b" = "protector solar",
  "\\bagua de colonia\\b" = "colonia"
)

# Tipos de producto (primer termino que aparezca en el nombre).
TIPOS_PRODUCTO <- c(
  champu         = "\\b(champu|shampoo|shampu|sampoo)\\b",
  acondicionador = "\\b(acondicionador|aco)\\b",
  jabon          = "\\b(jabon|bano|wash|gel de ducha|gel de bano|ducha)\\b",
  locion         = "\\b(locion|lotion|repelente)\\b",
  crema          = "\\b(crema|cremas)\\b",
  aceite         = "\\b(aceite)\\b",
  colonia        = "\\b(colonia|perfume|eau de|fragancia)\\b",
  detergente     = "\\b(detergente)\\b"
)

# Tokens que son tipo/forma del producto: no forman parte de la "variante"
TOKENS_GENERICOS <- c("bebe", "corporal", "liquido", "liquida", "cuerpo", "uso",
                      "diario", "piel", "cabello", "marca", "exclusiv", "edicion",
                      "exclusiva", "edp", "spray", "body", "natural", "care",
                      "frasco", "botella", "bolsa", "caja", "envase", "envases",
                      "tripack", "sixpack", "cada", "uno", "unidad", "und", "pack",
                      "champu", "jabon", "bano", "gel", "ducha", "locion", "crema",
                      "aceite", "colonia", "acondicionador", "wash", "agua",
                      "detergente", "repelente", "kit", "combo", "duo", "trio",
                      "set", "limpieza", "peinar", "barra", "mas")

UNIDADES_VALIDAS <- c("ml", "l", "g", "kg", "oz", "tab", "cap", "und")
OZ_A_ML <- 29.5735

# ----------------------------------------------------------------------------
# 1. NORMALIZACION Y TOKENIZACION
# ----------------------------------------------------------------------------

# Quita etiquetas HTML y decodifica entidades comunes. Los textos guardados
# como HTML/JSON se convierten a texto plano sin modificar el original.
quitar_html <- function(x) {
  x <- as.character(x)
  x[is.na(x)] <- ""
  x <- stringi::stri_replace_all_regex(x, "<[^>]*>", " ")
  x <- stringi::stri_replace_all_fixed(
    x, c("&amp;", "&nbsp;", "&lt;", "&gt;", "&quot;", "&#39;", "&apos;"),
    c("&", " ", " ", " ", " ", "'", "'"), vectorize_all = FALSE)
  stringi::stri_replace_all_regex(x, "&#?[a-zA-Z0-9]+;", " ")
}

# Normaliza un vector de textos:
#  HTML -> texto plano; apostrofos fuera (johnson's -> johnsons); Unicode NFKC;
#  minusculas; sin emojis/simbolos; sin tildes; "&" -> " y "; numeros colombianos
#  ("1.000" -> 1000, "1,5" -> 1.5); numero y unidad separados ("400ml" -> "400 ml");
#  unidades canonicas (ml, l, g, kg, oz, und, tab, cap); puntuacion fuera.
normalizar_texto <- function(x, quitar_tildes = TRUE) {
  x <- quitar_html(x)
  # apostrofos y acentos sueltos ANTES de NFKC (U+00B4 se expandiria a espacio)
  x <- stringi::stri_replace_all_regex(x, "[’‘´`']", "")
  x <- stringi::stri_trans_nfkc(x)
  x <- stringi::stri_trans_tolower(x)
  x <- stringi::stri_replace_all_regex(x, "[\\p{So}\\p{Sk}\\p{Cs}\\p{Cf}]", " ")
  if (quitar_tildes) x <- stringi::stri_trans_general(x, "Latin-ASCII")
  x <- stringi::stri_replace_all_fixed(x, "&", " y ")
  x <- stringi::stri_replace_all_regex(x, "\\s*\\+\\s*", " mas ")
  # "johnson s" (Exito) -> "johnsons"
  x <- stringi::stri_replace_all_regex(x, "\\b([a-z]{4,}) s\\b", "$1s")
  # formato numerico
  x <- stringi::stri_replace_all_regex(x, "(?<![\\d.,])([1-9]\\d{0,2})[.](\\d{3})(?!\\d)", "$1$2")
  x <- stringi::stri_replace_all_regex(x, "(\\d),(\\d)", "$1.$2")
  # numero pegado a letras y viceversa: 400ml -> 400 ml ; x400 -> x 400
  x <- stringi::stri_replace_all_regex(x, "(\\d)(?=[a-z])", "$1 ")
  x <- stringi::stri_replace_all_regex(x, "(?<=[a-z])(?=\\d)", " ")
  x <- stringi::stri_replace_all_regex(x, "\\bph (\\d)", "ph$1")   # "Ph5" (pH de la piel) no es un numero suelto
  # "manzanillax 800" -> "manzanilla x 800" (la x pegada a una palabra larga)
  x <- stringi::stri_replace_all_regex(x, "(?<=[a-z]{4})x(?= \\d)", " x")
  # puntuacion
  x <- stringi::stri_replace_all_regex(x, "[^\\p{L}\\p{N}. ]", " ")
  x <- stringi::stri_replace_all_regex(x, "(?<!\\d)[.]|[.](?!\\d)", " ")
  # unidades canonicas
  x <- stringi::stri_replace_all_regex(x, "\\b(mililitros?|mls?|mililitro)\\b", "ml")
  x <- stringi::stri_replace_all_regex(x, "\\b(litros?|lts?|lit)\\b", "l")
  x <- stringi::stri_replace_all_regex(x, "\\b(gramos?|grs?|gms?|gr)\\b", "g")
  x <- stringi::stri_replace_all_regex(x, "\\b(kilogramos?|kilos?|kgs?)\\b", "kg")
  x <- stringi::stri_replace_all_regex(x, "\\b(onzas?)\\b", "oz")
  x <- stringi::stri_replace_all_regex(x, "\\b(tabletas?|tabs?|comprimidos?)\\b", "tab")
  x <- stringi::stri_replace_all_regex(x, "\\b(capsulas?|caps)\\b", "cap")
  x <- stringi::stri_replace_all_regex(x, "(?<=\\d )(unidades|unidad|unds?|uds?|un|u)\\b", "und")
  x <- stringi::stri_replace_all_regex(x, "\\b(tripack)\\b", "tripack")
  x <- stringi::stri_replace_all_regex(x, "\\bsix pack\\b", "sixpack")
  x <- stringi::stri_replace_all_regex(x, "\\bc u\\b", "cada uno")
  stringi::stri_trim_both(stringi::stri_replace_all_regex(x, "\\s+", " "))
}

# Sinonimos de frase sobre texto ya normalizado
aplicar_sinonimos_frase <- function(txt) {
  for (i in seq_along(SINONIMOS_FRASE))
    txt <- stringi::stri_replace_all_regex(txt, names(SINONIMOS_FRASE)[i],
                                           SINONIMOS_FRASE[[i]])
  txt
}

# Stemmer espanol LIGERO (solo plurales): jabones -> jabon, cremas -> crema.
# No toca numeros, unidades ni palabras protegidas (marcas, "kids", ...).
PROTEGIDAS_STEM <- c("kids", "ml", "g", "kg", "oz", "l", "und", "tab", "cap",
                     "mas", "menos", "sin", "dos", "tres", "gas", "ph", "antes", "ojos")
stem_es <- function(w, protegidas = character()) {
  out <- w
  ok <- !(w %in% c(PROTEGIDAS_STEM, protegidas)) & nchar(w) > 3 &
    !grepl("[0-9]", w)
  idx <- which(ok)
  for (i in idx) {
    p <- w[i]
    if (grepl("ces$", p)) p <- sub("ces$", "z", p)
    else if (grepl("[lnrdzj]es$", p) && nchar(p) > 4) p <- sub("es$", "", p)
    else if (grepl("[^s]s$", p) && !grepl("(us|is|ss)$", p)) p <- sub("s$", "", p)
    out[i] <- p
  }
  out
}

# Tokeniza un texto ya normalizado. Devuelve un vector de tokens.
#  - sinonimos: aplica SINONIMOS_FRASE y SINONIMOS_TOKEN
#  - stopwords: vector de stopwords a quitar (character(0) = ninguna)
#  - stem: aplica stemming ligero
#  - envase: quita palabras de envase/empaque
tokenizar_texto <- function(txt, sinonimos = TRUE, stopwords = STOPWORDS_REVISADAS,
                            stem = TRUE, envase = TRUE, protegidas = character()) {
  if (is.na(txt) || !nzchar(txt)) return(character())
  if (sinonimos) txt <- aplicar_sinonimos_frase(txt)
  tk <- strsplit(txt, " ", fixed = TRUE)[[1]]
  tk <- tk[nzchar(tk)]
  if (sinonimos) {
    m <- match(tk, names(SINONIMOS_TOKEN))
    tk[!is.na(m) & !(tk %in% protegidas)] <- SINONIMOS_TOKEN[m[!is.na(m) & !(tk %in% protegidas)]]
    tk <- unlist(strsplit(tk, " ", fixed = TRUE))
  }
  if (length(stopwords)) tk <- tk[!(tk %in% stopwords)]
  if (envase) tk <- tk[!(tk %in% PALABRAS_ENVASE)]
  if (stem) tk <- stem_es(tk, protegidas)
  tk
}

# n-gramas de palabras (bigramas, trigramas...) a partir de tokens
ngramas_palabras <- function(tokens, n = 2) {
  if (length(tokens) < n) return(character())
  vapply(seq_len(length(tokens) - n + 1),
         function(i) paste(tokens[i:(i + n - 1)], collapse = "_"), character(1))
}

# n-gramas de caracteres con marcadores de borde de palabra ("#champu#")
ngramas_caracteres <- function(tokens, n = 3) {
  if (!length(tokens)) return(character())
  out <- unlist(lapply(paste0("#", tokens, "#"), function(w) {
    if (nchar(w) < n) return(w)
    substring(w, seq_len(nchar(w) - n + 1), seq_len(nchar(w) - n + 1) + n - 1)
  }))
  out
}

# ----------------------------------------------------------------------------
# 2. DISTANCIA DE EDICION Y MARCAS (gazetteer)
# ----------------------------------------------------------------------------

# Levenshtein normalizada en [0,1] (0 = iguales) entre cada par de vectores
lev_normalizada <- function(a, b) {
  d <- diag(utils::adist(a, b))
  d / pmax(nchar(a), nchar(b), 1)
}

# Dos tokens son "la misma palabra" si son iguales o, siendo largos (>= 6),
# difieren en una sola edicion (johnson / johnsons)
token_igual <- function(a, b) {
  if (a == b) return(TRUE)
  nchar(a) >= 6 && nchar(b) >= 6 && utils::adist(a, b)[1, 1] <= 1
}

GENERICOS_MARCA <- c("baby", "bebe", "kids", "natural", "care", "atural", "marca",
                     "exclusiv", "exclusiva", "paris")
RUIDO_MAYUSCULAS <- c("ml", "edp", "spf", "uv", "und", "kids", "bebe", "off",
                      "gr", "oz", "pro", "cms", "sin", "con", "para", "ph",
                      "aco", "kit")

# Limpia un candidato a marca: normaliza, quita stopwords y sufijos genericos
limpiar_candidato_marca <- function(x) {
  x <- normalizar_texto(x)
  tk <- strsplit(x, " ", fixed = TRUE)[[1]]
  tk <- tk[nzchar(tk) & !(tk %in% STOPWORDS_REVISADAS)]
  while (length(tk) > 1 && tail(tk, 1) %in% GENERICOS_MARCA) tk <- head(tk, -1)
  if (length(tk) == 1 && tk %in% GENERICOS_MARCA) return(NA_character_)
  if (!length(tk)) return(NA_character_)
  paste(tk, collapse = " ")
}

# Candidatos a marca escritos EN MAYUSCULAS dentro del nombre (patron de Exito)
candidatos_mayusculas <- function(producto) {
  if (is.na(producto) || !grepl("[a-záéíóú]", producto)) return(character())
  tk <- strsplit(producto, "[ ,]+")[[1]]
  es_may <- grepl("^[A-ZÁÉÍÓÚÑ&]{1,}$", tk)
  runs <- character()
  i <- 1
  while (i <= length(tk)) {
    if (es_may[i]) {
      j <- i
      while (j < length(tk) && es_may[j + 1]) j <- j + 1
      run <- tk[i:j]
      run <- run[nchar(run) >= 3 | tolower(run) == "s"]
      run <- run[!(tolower(run) %in% RUIDO_MAYUSCULAS)]
      run <- run[!(tolower(run) %in% c("marca", "exclusiv", "exclusiva"))]
      if (length(run) >= 1 && length(run) <= 3) runs <- c(runs, paste(run, collapse = " "))
      i <- j + 1
    } else i <- i + 1
  }
  runs
}

# Construye el gazetteer de marcas a partir del corpus:
#   candidatos = valores del campo "marca" del anuncio + tokens en mayusculas del
#   nombre; se agrupan por distancia de Levenshtein normalizada <= umbral
#   (variantes de escritura de la misma marca) y se elige la forma mas frecuente.
#   Devuelve data.frame (clave, display, patron, n) con una fila por variante.
construir_gazetteer <- function(productos, marcas_campo = NULL, umbral = 0.2,
                                min_nchar = 3) {
  cand <- character()
  if (!is.null(marcas_campo)) {
    mc <- marcas_campo[!is.na(marcas_campo) & nzchar(marcas_campo)]
    mc <- mc[!grepl("\\$|\\d", mc)]  # precios unitarios mal colocados
    cand <- c(cand, vapply(mc, limpiar_candidato_marca, character(1)))
  }
  may <- unlist(lapply(productos, candidatos_mayusculas))
  cand <- c(cand, vapply(may, limpiar_candidato_marca, character(1)))
  cand <- cand[!is.na(cand) & nchar(cand) >= min_nchar]
  tab <- sort(table(cand), decreasing = TRUE)
  forms <- names(tab)
  if (!length(forms)) return(data.frame(clave = character(), display = character(),
                                         patron = character(), n = integer()))
  # agrupacion simple (single linkage) por Levenshtein normalizada sobre texto sin espacios
  comp <- gsub(" ", "", forms)
  D <- utils::adist(comp) / pmax(outer(nchar(comp), nchar(comp), pmax), 1)
  grupo <- seq_along(forms)
  for (i in seq_along(forms)) for (j in seq_len(i - 1))
    if (D[i, j] <= umbral && min(nchar(comp[i]), nchar(comp[j])) >= 5 &&
        utils::adist(comp[i], comp[j])[1, 1] <= 2) {
      gi <- grupo[i]; gj <- grupo[j]; grupo[grupo == gi] <- gj
    }
  res <- do.call(rbind, lapply(unique(grupo), function(g) {
    ix <- which(grupo == g)
    canon <- forms[ix[which.max(as.integer(tab[ix]))]]
    data.frame(clave = gsub(" ", "", canon), display = canon,
               patron = forms[ix], n = as.integer(tab[ix]),
               stringsAsFactors = FALSE)
  }))
  rownames(res) <- NULL
  res
}

# Alias manuales (revision humana del gazetteer automatico: se documenta en el .qmd)
ALIAS_MARCA <- c("baby dove" = "dove", "tio nachito" = "tio nacho",
                 "johnson baby" = "johnsons", "johnson" = "johnsons")
DISPLAY_MARCA <- c(johnsons = "Johnson's", dove = "Dove", babysoft = "Baby Soft",
                   personalchoice = "Personal Choice", ampmplus = "AMPM Plus",
                   blendit = "Blend'it", mustela = "Mustela", biolane = "Biolane")

# Busca la marca en una secuencia de tokens normalizados.
# Devuelve list(clave, inicio, fin) o NULL. Prefiere el patron mas largo y, a
# igualdad, el que aparece primero.
buscar_marca_en_tokens <- function(tk, gaz) {
  if (is.null(gaz) || !nrow(gaz) || !length(tk)) return(NULL)
  pats <- gaz[order(-lengths(strsplit(gaz$patron, " ")), -nchar(gaz$patron)), ]
  for (r in seq_len(nrow(pats))) {
    p <- strsplit(pats$patron[r], " ", fixed = TRUE)[[1]]
    np <- length(p)
    if (np > length(tk)) next
    for (s in seq_len(length(tk) - np + 1)) {
      if (all(vapply(seq_len(np), function(k) token_igual(tk[s + k - 1], p[k]), logical(1))))
        return(list(clave = pats$clave[r], inicio = s, fin = s + np - 1))
    }
  }
  NULL
}

# Convierte una marca "declarada" (campo del anuncio) a clave del gazetteer
clave_desde_campo <- function(marca_campo, gaz) {
  if (is.na(marca_campo) || !nzchar(marca_campo) || grepl("\\$", marca_campo)) return(NA_character_)
  cl <- limpiar_candidato_marca(marca_campo)
  if (is.na(cl)) return(NA_character_)
  cl <- ifelse(cl %in% names(ALIAS_MARCA), ALIAS_MARCA[[cl]], cl)
  tk <- strsplit(cl, " ")[[1]]
  h <- buscar_marca_en_tokens(tk, gaz)
  if (!is.null(h)) h$clave else NA_character_
}

nombre_marca <- function(clave) {
  vapply(clave, function(k) {
    if (is.na(k)) return(NA_character_)
    if (k %in% names(DISPLAY_MARCA)) DISPLAY_MARCA[[k]] else stringi::stri_trans_totitle(k)
  }, character(1), USE.NAMES = FALSE)
}

# ----------------------------------------------------------------------------
# 3. EXTRACCION DE ATRIBUTOS CON REGLAS (regex + gazetteer)
# ----------------------------------------------------------------------------

NUM <- "(\\d+(?:\\.\\d+)?)"
UNI <- "(ml|l|g|kg|oz|tab|cap)"

.a_base <- function(valor, unidad, liquido = FALSE) {
  switch(unidad,
         ml = list(valor, "ml"), l = list(valor * 1000, "ml"),
         g = list(valor, "g"), kg = list(valor * 1000, "g"),
         oz = if (liquido) list(round(valor * OZ_A_ML, 1), "ml") else list(round(valor * 28.35, 1), "g"),
         tab = list(valor, "unidad"), cap = list(valor, "unidad"),
         list(valor, "unidad"))
}

# Tipo de producto: primer termino de TIPOS_PRODUCTO que aparece en el nombre.
extraer_tipo <- function(txt) {
  if (is.na(txt) || !nzchar(txt)) return(NA_character_)
  pos <- vapply(TIPOS_PRODUCTO, function(rx) {
    m <- stringi::stri_locate_first_regex(txt, rx)[1, 1]
    if (is.na(m)) Inf else m
  }, numeric(1))
  if (all(is.infinite(pos))) return(NA_character_)
  names(pos)[which.min(pos)]
}

# Contenido, unidad y numero de unidades de un texto YA normalizado.
#  - "pack x 3 de 200 g"      -> 600 g, 3 unidades
#  - "2 und de 400 g"         -> 800 g, 2 unidades
#  - "tripack 330 g"          -> 330 g (el contenido ya es el total), 3 unidades
#  - "caja x 30 tab"          -> 30 unidad
#  - "2 x 500 ml, 1 x 250 ml" -> 1250 ml (kit)
# Devuelve list(valor, unidad, n_unidades, es_kit).
extraer_contenido <- function(txt, tipo = NA_character_) {
  res <- list(valor = NA_real_, unidad = NA_character_, n_unidades = NA_integer_,
              es_kit = FALSE)
  if (is.na(txt) || !nzchar(txt)) return(res)
  liquido <- !is.na(tipo) && tipo %in% c("champu", "acondicionador", "colonia", "locion", "aceite") ||
    grepl("\\bliquid[oa]\\b", txt)
  # marcadores de paquete que no multiplican (el contenido ya es total)
  n_marca <- NA_integer_
  if (grepl("\\btripack\\b", txt)) n_marca <- 3L
  if (grepl("\\bsixpack\\b", txt)) n_marca <- 6L
  if (grepl("\\bduo\\b", txt)) n_marca <- 2L
  if (grepl("\\btrio\\b", txt)) n_marca <- 3L
  res$es_kit <- grepl("\\b(kit|combo|duo|trio|set|estuche|regalo)\\b", txt) ||
    grepl("\\bmas (jabon|colonia|champu|shampoo|crema|locion|aceite|acondicionador)\\b", txt)
  work <- txt
  totales <- numeric(); unidad_base <- character(); n_pack <- integer()
  vals_pack <- character()

  quitar <- function(m, w) {  # elimina el fragmento reconocido para no contarlo dos veces
    stringi::stri_replace_first_fixed(w, m, " ")
  }
  # (a) "N x V unidad" (2 x 500 ml) y (b) "N und de V unidad" / "N de V unidad"
  # y (c) "N und x V unidad"
  pats_pack <- c(
    paste0("(?<![\\d.a-z])(\\d{1,3})\\s*x\\s*", NUM, "\\s*", UNI, "\\b"),
    paste0("(?<![\\d.a-z])(\\d{1,3})\\s*(?:und)?\\s*de\\s+", NUM, "\\s*", UNI, "\\b"),
    paste0("(?<![\\d.a-z])(\\d{1,3})\\s*und\\s*x?\\s*", NUM, "\\s*", UNI, "\\b"))
  for (rx in pats_pack) {
    repeat {
      m <- stringi::stri_match_first_regex(work, rx)
      if (is.na(m[1, 1])) break
      n <- as.integer(m[1, 2]); v <- as.numeric(m[1, 3]); u <- m[1, 4]
      b <- .a_base(v, u, liquido)
      totales <- c(totales, n * b[[1]]); unidad_base <- c(unidad_base, b[[2]])
      n_pack <- c(n_pack, n); vals_pack <- c(vals_pack, paste(m[1, 3], m[1, 4]))
      work <- quitar(m[1, 1], work)
    }
  }
  # (d) "V unidad ... x N und" (75 g caja x 3 und)
  rx_d <- paste0(NUM, "\\s*", UNI, "\\b[^0-9]{0,30}?\\bx\\s*(\\d{1,3})\\s*und\\b")
  m <- stringi::stri_match_first_regex(work, rx_d)
  if (!is.na(m[1, 1])) {
    n <- as.integer(m[1, 4]); b <- .a_base(as.numeric(m[1, 2]), m[1, 3], liquido)
    totales <- c(totales, n * b[[1]]); unidad_base <- c(unidad_base, b[[2]])
    n_pack <- c(n_pack, n)
    work <- quitar(m[1, 1], work)
  }
  # (e) menciones simples "V unidad" (se deduplican: "280 ml x 280 ml")
  mm <- stringi::stri_match_all_regex(work, paste0("(?<![\\d.a-z])", NUM, "\\s*", UNI, "\\b"))[[1]]
  simples <- list()
  if (nrow(mm) && !is.na(mm[1, 1])) {
    key <- paste(mm[, 2], mm[, 3])
    mm <- mm[!duplicated(key) & !(key %in% vals_pack), , drop = FALSE]
    for (i in seq_len(nrow(mm))) {
      b <- .a_base(as.numeric(mm[i, 2]), mm[i, 3], liquido)
      totales <- c(totales, b[[1]]); unidad_base <- c(unidad_base, b[[2]])
    }
    if (nrow(mm) > 1 && length(unique(unidad_base)) == 1) res$es_kit <- TRUE
  }
  # (f) solo conteo de unidades: "x 3 und", "2 und"
  if (!length(totales)) {
    mc <- stringi::stri_match_first_regex(work, "(?<![\\d.a-z])(\\d{1,3})\\s*und\\b")
    if (!is.na(mc[1, 1])) {
      n <- as.integer(mc[1, 2])
      totales <- n; unidad_base <- "unidad"; n_pack <- c(n_pack, n)
    }
  }
  if (!length(totales)) { res$n_unidades <- n_marca; return(res) }
  # unidad principal: la primera; no mezclar unidades
  u0 <- unidad_base[1]
  res$valor <- sum(totales[unidad_base == u0])
  res$unidad <- u0
  # "cada uno": x N multiplica el contenido
  mt <- stringi::stri_match_first_regex(work, "x\\s*(\\d{1,2})\\s*$")
  if (!is.na(mt[1, 1]) && as.integer(mt[1, 2]) > 1 && !length(n_pack)) {
    n <- as.integer(mt[1, 2])
    if (grepl("cada uno", txt)) res$valor <- res$valor * n
    n_pack <- c(n_pack, n)
  }
  n_total <- if (length(n_pack)) sum(n_pack) else n_marca
  if (length(n_pack) && !is.na(n_marca) && n_total < n_marca) n_total <- n_marca
  res$n_unidades <- if (is.na(n_total)) NA_integer_ else as.integer(n_total)
  if (!is.na(res$n_unidades) && res$n_unidades == 1L && is.na(n_marca)) res$n_unidades <- NA_integer_
  res
}

# Variante: tokens del nombre que no son marca, tipo, numero, unidad ni envase
extraer_variante <- function(tokens, clave_marca = NA_character_, tipo = NA_character_) {
  if (!length(tokens)) return("")
  quitar <- c(clave_marca, TOKENS_GENERICOS)
  if (!is.na(tipo) && tipo %in% c("crema", "locion")) quitar <- c(quitar, "humectante", "humectacion")
  v <- tokens[!(tokens %in% quitar) & !grepl("[0-9]", tokens) &
                !(tokens %in% c(UNIDADES_VALIDAS, "cabeza")) | tokens == "cabeza"]
  v <- v[!(v %in% quitar) | v == "cabeza"]
  v <- v[!grepl("[0-9]", v) & !(v %in% UNIDADES_VALIDAS)]
  paste(sort(unique(v)), collapse = " ")
}

# Procesa un conjunto de anuncios: devuelve data.frame con texto normalizado,
# tokens y atributos. productos = nombre del anuncio; marcas_campo = campo de marca
# del anuncio (puede ser NA).
procesar_anuncios <- function(productos, marcas_campo = rep(NA_character_, length(productos)),
                              gaz = NULL) {
  n <- length(productos)
  norm <- normalizar_texto(productos)
  protegidas <- if (!is.null(gaz) && nrow(gaz)) unique(gaz$clave) else character()
  tokens <- vector("list", n); marca_clave <- rep(NA_character_, n)
  tipo <- rep(NA_character_, n); valor <- rep(NA_real_, n)
  unidad <- rep(NA_character_, n); n_un <- rep(NA_integer_, n)
  kit <- rep(FALSE, n); variante <- rep("", n)
  for (i in seq_len(n)) {
    txt <- aplicar_sinonimos_frase(norm[i])
    tk <- strsplit(txt, " ", fixed = TRUE)[[1]]; tk <- tk[nzchar(tk)]
    h <- buscar_marca_en_tokens(tk[!(tk %in% STOPWORDS_REVISADAS)], gaz)
    if (!is.null(h)) {
      tk2 <- tk[!(tk %in% STOPWORDS_REVISADAS)]
      marca_clave[i] <- h$clave
      tk <- c(tk2[seq_len(h$inicio - 1)], h$clave,
              if (h$fin < length(tk2)) tk2[(h$fin + 1):length(tk2)])
    } else marca_clave[i] <- clave_desde_campo(marcas_campo[i], gaz)
    tipo[i] <- extraer_tipo(norm[i])
    ct <- extraer_contenido(norm[i], tipo[i])
    valor[i] <- ct$valor; unidad[i] <- ct$unidad; n_un[i] <- ct$n_unidades
    kit[i] <- ct$es_kit
    tokens[[i]] <- tokenizar_texto(paste(tk, collapse = " "), sinonimos = TRUE,
                                   stopwords = STOPWORDS_REVISADAS, stem = TRUE,
                                   envase = TRUE, protegidas = protegidas)
    variante[i] <- extraer_variante(tokens[[i]], marca_clave[i], tipo[i])
  }
  # liquidos anunciados en gramos (champu "750 gr"): se tratan como mL (densidad ~ 1)
  liquidos <- tipo %in% c("champu", "acondicionador", "colonia", "locion", "aceite") & !is.na(tipo)
  unidad[liquidos & !is.na(unidad) & unidad == "g"] <- "ml"
  data.frame(texto_norm = norm,
             tokens = vapply(tokens, paste, character(1), collapse = " "),
             marca_clave = marca_clave, marca = nombre_marca(marca_clave),
             tipo = tipo, contenido_valor = valor, contenido_unidad = unidad,
             n_unidades = n_un, es_kit = kit, variante = variante,
             stringsAsFactors = FALSE)
}

# ----------------------------------------------------------------------------
# 4. VECTORIZACION: BoW, TF-IDF, BM25, n-gramas de caracteres, LSA
# ----------------------------------------------------------------------------

# Matriz de conteos dispersa (documentos x terminos) a partir de listas de tokens
matriz_conteos <- function(lista_tokens, vocab = NULL, min_df = 1) {
  if (is.null(vocab)) {
    df <- table(unlist(lapply(lista_tokens, unique)))
    vocab <- sort(names(df)[df >= min_df])
  }
  i <- rep(seq_along(lista_tokens), lengths(lista_tokens))
  j <- match(unlist(lista_tokens), vocab)
  ok <- !is.na(j)
  M <- Matrix::sparseMatrix(i = i[ok], j = j[ok], x = 1,
                            dims = c(length(lista_tokens), length(vocab)),
                            dimnames = list(NULL, vocab))
  methods::as(M, "CsparseMatrix")
}

normalizar_filas_l2 <- function(M) {
  nr <- sqrt(Matrix::rowSums(M^2)); nr[nr == 0] <- 1
  Matrix::Diagonal(x = 1 / nr) %*% M
}

# Ajusta TF-IDF (tf sublineal 1+log(tf), idf suavizado, filas L2)
tfidf_ajustar <- function(conteos) {
  N <- nrow(conteos)
  df <- Matrix::colSums(conteos > 0)
  idf <- log((N + 1) / (df + 1)) + 1
  list(idf = idf, X = tfidf_transformar(conteos, idf))
}
tfidf_transformar <- function(conteos, idf) {
  X <- conteos
  X@x <- 1 + log(X@x)
  X <- X %*% Matrix::Diagonal(x = idf)
  X <- normalizar_filas_l2(X)
  dimnames(X) <- dimnames(conteos)
  methods::as(X, "CsparseMatrix")
}

# BM25 (k1, b): devuelve la matriz de pesos de documento y el idf de BM25
bm25_ajustar <- function(conteos, k1 = 1.2, b = 0.75) {
  N <- nrow(conteos)
  df <- Matrix::colSums(conteos > 0)
  idf <- log(1 + (N - df + 0.5) / (df + 0.5))
  dl <- Matrix::rowSums(conteos); avgdl <- mean(dl)
  W <- conteos
  tf <- W@x
  filas <- W@i + 1L
  W@x <- tf * (k1 + 1) / (tf + k1 * (1 - b + b * dl[filas] / avgdl))
  W <- W %*% Matrix::Diagonal(x = idf)
  dimnames(W) <- dimnames(conteos)
  list(W = methods::as(W, "CsparseMatrix"), idf = idf, avgdl = avgdl, k1 = k1, b = b)
}

# SVD truncada aleatoria (Halko et al.) usando SOLO productos con la matriz dispersa
svd_truncada <- function(X, k = 20, sobremuestreo = 10, iter = 4, semilla = 42) {
  set.seed(semilla)
  k <- min(k, min(dim(X)) - 1)
  p <- min(k + sobremuestreo, min(dim(X)))
  Omega <- matrix(stats::rnorm(ncol(X) * p), ncol(X), p)
  Y <- as.matrix(X %*% Omega)
  for (q in seq_len(iter)) {
    Q <- qr.Q(qr(Y))
    Z <- as.matrix(Matrix::crossprod(X, Q))
    Q2 <- qr.Q(qr(Z))
    Y <- as.matrix(X %*% Q2)
  }
  Q <- qr.Q(qr(Y))
  B <- as.matrix(Matrix::crossprod(X, Q))   # (V x p) = (Q' X)'
  s <- svd(t(B))
  list(d = s$d[seq_len(k)], u = (Q %*% s$u)[, seq_len(k), drop = FALSE],
       v = s$v[, seq_len(k), drop = FALSE])
}

# ----------------------------------------------------------------------------
# 5. CORRECCION DE LA CONSULTA
# ----------------------------------------------------------------------------

# Vocabulario de la superficie (tokens normalizados sin stemming) con su
# frecuencia de documento: base de la correccion ortografica.
vocabulario_superficie <- function(textos_norm) {
  tk <- lapply(textos_norm, function(t) unique(strsplit(aplicar_sinonimos_frase(t), " ")[[1]]))
  tab <- table(unlist(tk))
  tab <- tab[nzchar(names(tab))]
  tab
}

# Corrige una palabra por distancia de edicion frente al vocabulario.
#  NO se corrige: palabras que ya estan en el vocabulario, sinonimos conocidos,
#  marcas del gazetteer, tokens con digitos y palabras de menos de 4 letras.
#  Distancia maxima: 1 para palabras de 4-6 letras y 2 desde 7. Si hay empate
#  gana la palabra con mayor frecuencia de documento.
corregir_palabra <- function(w, vocab_sup, protegidas = character()) {
  if (nchar(w) < 4 || grepl("[0-9]", w)) return(w)
  if (w %in% names(vocab_sup) || w %in% protegidas || w %in% names(SINONIMOS_TOKEN) ||
      w %in% SINONIMOS_TOKEN) return(w)
  # transposicion de dos letras adyacentes
  if (nchar(w) > 1) for (i in seq_len(nchar(w) - 1)) {
    ch <- strsplit(w, "")[[1]]; ch[c(i, i + 1)] <- ch[c(i + 1, i)]
    sw <- paste(ch, collapse = "")
    if (sw %in% names(vocab_sup)) return(sw)
  }
  maxd <- if (nchar(w) <= 6) 1 else 2
  cand <- c(names(vocab_sup), protegidas, names(SINONIMOS_TOKEN), unname(SINONIMOS_TOKEN))
  cand <- unique(cand[abs(nchar(cand) - nchar(w)) <= maxd & nchar(cand) >= 4])
  if (!length(cand)) return(w)
  d <- as.numeric(utils::adist(w, cand))
  ok <- d <= maxd
  if (!any(ok)) return(w)
  cand <- cand[ok]; d <- d[ok]
  # misma letra inicial evita correcciones absurdas
  mismo_ini <- substr(cand, 1, 1) == substr(w, 1, 1)
  if (any(mismo_ini)) { cand <- cand[mismo_ini]; d <- d[mismo_ini] }
  frec <- as.numeric(vocab_sup[cand]); frec[is.na(frec)] <- 0
  cand[order(d, -frec)][1]
}

# Corrige una consulta completa. Devuelve list(original, corregida, cambios).
corregir_consulta <- function(consulta, vocab_sup, protegidas = character()) {
  norm <- aplicar_sinonimos_frase(normalizar_texto(consulta))
  tk <- strsplit(norm, " ", fixed = TRUE)[[1]]; tk <- tk[nzchar(tk)]
  nuevo <- vapply(tk, corregir_palabra, character(1), vocab_sup = vocab_sup,
                  protegidas = protegidas)
  list(original = norm, corregida = paste(nuevo, collapse = " "),
       cambios = data.frame(de = tk[tk != nuevo], a = unname(nuevo[tk != nuevo]),
                            stringsAsFactors = FALSE))
}

# ----------------------------------------------------------------------------
# 6. INDICE DE BUSQUEDA Y RANKING
# ----------------------------------------------------------------------------

# Construye todos los objetos precalculados del buscador.
#  anuncios: data.frame con id_anuncio, comercio, url, producto, marca_campo
construir_indice <- function(anuncios, atributos, gaz, min_df_pal = 1, n_car = 3) {
  tok <- strsplit(atributos$tokens, " ", fixed = TRUE)
  tok <- lapply(tok, function(t) t[nzchar(t)])
  C <- matriz_conteos(tok, min_df = min_df_pal)
  tf <- tfidf_ajustar(C)
  bm <- bm25_ajustar(C)
  car <- lapply(tok, ngramas_caracteres, n = n_car)
  Cc <- matriz_conteos(car, min_df = 1)
  tfc <- tfidf_ajustar(Cc)
  rownames(C) <- rownames(tf$X) <- rownames(bm$W) <- rownames(tfc$X) <- anuncios$id_anuncio
  list(
    ids = anuncios$id_anuncio,
    vocab = colnames(C), idf = tf$idf, X = tf$X, conteos = C,
    bm25 = bm,
    vocab_car = colnames(Cc), idf_car = tfc$idf, Xc = tfc$X, n_car = n_car,
    vocab_sup = vocabulario_superficie(atributos$texto_norm),
    marcas = unique(gaz$clave),
    gaz = gaz,
    atributos = cbind(id_anuncio = anuncios$id_anuncio, atributos),
    params = list(min_df = min_df_pal, k1 = bm$k1, b = bm$b, n_car = n_car,
                  version = "1.0", construido = format(Sys.time(), "%Y-%m-%d %H:%M"))
  )
}

# Vector de consulta -> tokens procesados (misma tuberia que los anuncios)
tokens_consulta <- function(consulta_norm, idx) {
  tk <- strsplit(aplicar_sinonimos_frase(consulta_norm), " ", fixed = TRUE)[[1]]
  tk <- tk[nzchar(tk)]
  h <- buscar_marca_en_tokens(tk[!(tk %in% STOPWORDS_REVISADAS)], idx$gaz)
  marca <- NA_character_
  if (!is.null(h)) {
    tk2 <- tk[!(tk %in% STOPWORDS_REVISADAS)]
    marca <- h$clave
    tk <- c(tk2[seq_len(h$inicio - 1)], h$clave,
            if (h$fin < length(tk2)) tk2[(h$fin + 1):length(tk2)])
  }
  list(tokens = tokenizar_texto(paste(tk, collapse = " "), protegidas = idx$marcas),
       marca = marca)
}

.vector_consulta <- function(tokens, vocab, pesos_idf = NULL, sublineal = TRUE) {
  j <- match(tokens, vocab); j <- j[!is.na(j)]
  v <- numeric(length(vocab))
  if (length(j)) { tb <- table(j); v[as.integer(names(tb))] <- as.numeric(tb) }
  if (sublineal) v[v > 0] <- 1 + log(v[v > 0])
  if (!is.null(pesos_idf)) v <- v * pesos_idf
  v
}

# Estrategias disponibles
ESTRATEGIAS <- c(tfidf = "TF-IDF de palabras + coseno",
                 bm25 = "BM25 sobre palabras",
                 hibrida = "Hibrida: n-gramas de caracteres + atributos")

# Puntaje de TODOS los documentos para una consulta ya corregida y normalizada.
puntajes_consulta <- function(consulta_norm, idx, estrategia = "tfidf") {
  cq <- tokens_consulta(consulta_norm, idx)
  n <- length(idx$ids)
  if (estrategia == "tfidf") {
    q <- .vector_consulta(cq$tokens, idx$vocab, idx$idf)
    nq <- sqrt(sum(q^2)); if (nq == 0) return(setNames(numeric(n), idx$ids))
    s <- as.numeric(idx$X %*% (q / nq))
  } else if (estrategia == "bm25") {
    q <- .vector_consulta(cq$tokens, idx$vocab, NULL, sublineal = FALSE)
    q[q > 0] <- 1
    s <- as.numeric(idx$bm25$W %*% q)
    maxs <- sum(idx$bm25$idf[q > 0] * (idx$bm25$k1 + 1))
    s <- if (maxs > 0) s / maxs else s   # normalizado a [0,1]
  } else if (estrategia == "hibrida") {
    car <- ngramas_caracteres(cq$tokens, idx$n_car)
    q <- .vector_consulta(car, idx$vocab_car, idx$idf_car)
    nq <- sqrt(sum(q^2))
    s_car <- if (nq == 0) numeric(n) else as.numeric(idx$Xc %*% (q / nq))
    qp <- .vector_consulta(cq$tokens, idx$vocab, idx$idf)
    nqp <- sqrt(sum(qp^2))
    s_pal <- if (nqp == 0) numeric(n) else as.numeric(idx$X %*% (qp / nqp))
    s <- 0.5 * s_car + 0.5 * s_pal
    # atributos de la consulta (marca, tipo, numero) como refuerzo
    A <- idx$atributos
    cont <- extraer_contenido(consulta_norm, extraer_tipo(consulta_norm))
    nums <- suppressWarnings(as.numeric(grep("^[0-9]+(\\.[0-9]+)?$",
                              strsplit(consulta_norm, " ")[[1]], value = TRUE)))
    nums <- nums[!is.na(nums)]
    if (!is.na(cq$marca)) s <- s + 0.15 * (!is.na(A$marca_clave) & A$marca_clave == cq$marca)
    tq <- extraer_tipo(consulta_norm)
    if (!is.na(tq)) s <- s + 0.10 * (!is.na(A$tipo) & A$tipo == tq)
    if (!is.na(cont$valor)) s <- s + 0.15 * (!is.na(A$contenido_valor) &
                                              abs(A$contenido_valor - cont$valor) < 1e-6 &
                                              A$contenido_unidad == cont$unidad)
    else if (length(nums)) s <- s + 0.15 * (!is.na(A$contenido_valor) & A$contenido_valor %in% nums)
    # solo se refuerzan documentos con alguna coincidencia textual
    s[s_car == 0 & s_pal == 0] <- 0
  } else stop("Estrategia desconocida: ", estrategia)
  setNames(s, idx$ids)
}

# Puntaje minimo para considerar un resultado relevante (por estrategia)
UMBRAL_RELEVANCIA <- c(tfidf = 0.12, bm25 = 0.10, hibrida = 0.22)

# Busqueda: devuelve data.frame (id_anuncio, posicion, puntaje) ordenado.
# ids_permitidos: restringe a los anuncios que pasan los filtros del panel.
buscar_anuncios <- function(consulta, idx, estrategia = "tfidf", k = 10,
                            corregir = TRUE, ids_permitidos = NULL) {
  vacio <- list(resultados = data.frame(id_anuncio = character(), posicion = integer(),
                                        puntaje = numeric(), stringsAsFactors = FALSE),
                consulta_original = consulta, consulta_usada = "", cambios = NULL,
                mensaje = NULL)
  if (is.null(consulta) || !nzchar(trimws(consulta))) {
    vacio$mensaje <- "Escriba lo que busca (por ejemplo: champú de manzanilla 400 ml)."
    return(vacio)
  }
  norm <- normalizar_texto(consulta)
  if (!nzchar(norm)) { vacio$mensaje <- "La consulta no contiene palabras válidas."; return(vacio) }
  usada <- norm; cambios <- NULL
  if (corregir) {
    co <- corregir_consulta(consulta, idx$vocab_sup, idx$marcas)
    usada <- co$corregida; cambios <- co$cambios
  }
  # al menos una palabra "de contenido" (no numero, no unidad) debe existir en el
  # vocabulario: evita que "panales etapa 3" devuelva todo lo que contiene un 3
  cq <- tokens_consulta(usada, idx)
  contenido <- cq$tokens[!grepl("[0-9]", cq$tokens) & !(cq$tokens %in% UNIDADES_VALIDAS)]
  if (!any(contenido %in% idx$vocab)) {
    out <- vacio; out$consulta_original <- norm; out$consulta_usada <- usada
    out$cambios <- cambios
    out$mensaje <- paste0("Ning\u00fan anuncio de la categor\u00eda contiene ",
                          paste0("\u00ab", unique(contenido), "\u00bb", collapse = ", "),
                          ". Pruebe con otras palabras.")
    return(out)
  }
  s <- puntajes_consulta(usada, idx, estrategia)
  if (!is.null(idx$es_dup)) s[idx$es_dup] <- 0     # anuncios repetidos no se muestran dos veces
  if (!is.null(ids_permitidos)) s[!(names(s) %in% ids_permitidos)] <- 0
  top <- max(s)
  umbral <- UMBRAL_RELEVANCIA[[estrategia]]
  ok <- which(s >= umbral & s >= 0.3 * top)
  ok <- ok[order(-s[ok])]
  ok <- head(ok, k)
  res <- data.frame(id_anuncio = names(s)[ok], posicion = seq_along(ok),
                    puntaje = round(unname(s[ok]), 4), stringsAsFactors = FALSE)
  out <- list(resultados = res, consulta_original = norm, consulta_usada = usada,
              cambios = cambios, mensaje = NULL)
  if (!nrow(res)) out$mensaje <- "Ningún anuncio es relevante para esta consulta. Pruebe con otras palabras o revise los filtros."
  out
}

# Precision@k, MRR y nDCG a partir de marcas 0/1 por consulta (ordenadas por posicion)
precision_at_k <- function(rel, k = 5) mean(head(c(rel, rep(0, k)), k))
rr_at_k <- function(rel, k = 5) {
  r <- which(head(rel, k) == 1)
  if (length(r)) 1 / r[1] else 0
}
ndcg_at_k <- function(rel, k = 5) {
  rel <- head(c(rel, rep(0, k)), k)
  dcg <- sum(rel / log2(seq_along(rel) + 1))
  ideal <- sum(sort(rel, decreasing = TRUE) / log2(seq_along(rel) + 1))
  if (ideal == 0) 0 else dcg / ideal
}

# ----------------------------------------------------------------------------
# 7. PRECIO POR UNIDAD DE CONTENIDO
# ----------------------------------------------------------------------------

# COP por mL / por g / por unidad (sin mezclar unidades). contenido_valor y
# contenido_unidad son los extraidos del TEXTO del anuncio.
precio_unitario <- function(precio, valor, unidad) {
  ifelse(!is.na(valor) & valor > 0 & !is.na(unidad), precio / valor, NA_real_)
}
etiqueta_unitaria <- function(unidad) {
  ifelse(is.na(unidad), NA_character_,
         paste0("COP/", ifelse(unidad == "unidad", "unidad", unidad)))
}

# ----------------------------------------------------------------------------
# 8. EMPAREJAMIENTO AUTOMATICO ENTRE COMERCIOS
# ----------------------------------------------------------------------------

jaccard_tokens <- function(a, b) {
  A <- unique(strsplit(a, " ")[[1]]); B <- unique(strsplit(b, " ")[[1]])
  A <- A[nzchar(A)]; B <- B[nzchar(B)]
  u <- length(union(A, B)); if (u == 0) 0 else length(intersect(A, B)) / u
}

# Variantes compatibles: ambas vacias; o ambas no vacias y una contenida en otra
# o con Jaccard >= 0.5. "original" se ignora (suele omitirse).
variantes_compatibles <- function(a, b) {
  sa <- setdiff(strsplit(a, " ")[[1]], c("", "original"))
  sb <- setdiff(strsplit(b, " ")[[1]], c("", "original"))
  if (!length(sa) && !length(sb)) return(TRUE)
  if (!length(sa) || !length(sb)) return(FALSE)
  all(sa %in% sb) || all(sb %in% sa) ||
    length(intersect(sa, sb)) / length(union(sa, sb)) >= 0.5
}

# Reglas de atributos: la misma presentacion exige misma marca, mismo tipo,
# misma variante, mismo contenido (+-1 %), misma unidad y mismo numero de
# unidades (si ambos lo declaran), y que ambos o ninguno sean kits.
reglas_pares <- function(A, i, j) {
  a <- A[i, ]; b <- A[j, ]
  marca <- (is.na(a$marca_clave) && is.na(b$marca_clave)) ||
    (!is.na(a$marca_clave) && !is.na(b$marca_clave) && a$marca_clave == b$marca_clave)
  tipo <- !is.na(a$tipo) && !is.na(b$tipo) && a$tipo == b$tipo
  cont <- !is.na(a$contenido_valor) && !is.na(b$contenido_valor) &&
    a$contenido_unidad == b$contenido_unidad &&
    abs(a$contenido_valor - b$contenido_valor) <= 0.01 * max(a$contenido_valor, b$contenido_valor)
  unid <- is.na(a$n_unidades) || is.na(b$n_unidades) || a$n_unidades == b$n_unidades
  kit <- identical(a$es_kit, b$es_kit)
  vari <- variantes_compatibles(a$variante, b$variante) &&
    grepl("\\bkids\\b", a$variante) == grepl("\\bkids\\b", b$variante)  # kids != baby
  c(marca = marca, tipo = tipo, contenido = cont, unidades = unid, kit = kit, variante = vari)
}

# Reglas vectorizadas para muchos pares (i, j): misma logica que reglas_pares()
reglas_vectorizadas <- function(A, i, j) {
  ma <- A$marca_clave[i]; mb <- A$marca_clave[j]
  marca <- (is.na(ma) & is.na(mb)) | (!is.na(ma) & !is.na(mb) & ma == mb)
  ta <- A$tipo[i]; tb <- A$tipo[j]
  tipo <- !is.na(ta) & !is.na(tb) & ta == tb
  va <- A$contenido_valor[i]; vb <- A$contenido_valor[j]
  ua <- A$contenido_unidad[i]; ub <- A$contenido_unidad[j]
  cont <- !is.na(va) & !is.na(vb) & !is.na(ua) & !is.na(ub) & ua == ub &
    abs(va - vb) <= 0.01 * pmax(va, vb)
  na <- A$n_unidades[i]; nb <- A$n_unidades[j]
  unid <- is.na(na) | is.na(nb) | na == nb
  kit <- A$es_kit[i] == A$es_kit[j]
  par_var <- paste(A$variante[i], A$variante[j], sep = "\t")
  u <- unique(par_var)
  ok_u <- vapply(strsplit(u, "\t", fixed = TRUE), function(p) {
    a <- if (length(p) >= 1) p[1] else ""; b <- if (length(p) >= 2) p[2] else ""
    variantes_compatibles(a, b) && grepl("\\bkids\\b", a) == grepl("\\bkids\\b", b)
  }, logical(1))
  vari <- ok_u[match(par_var, u)]
  cbind(marca = marca, tipo = tipo, contenido = cont, unidades = unid, kit = kit,
        variante = vari)
}

# Pares candidatos entre comercios distintos con su coseno TF-IDF y las reglas.
# Devuelve un data.frame con una fila por par (i < j).
pares_candidatos <- function(idx, comercios) {
  S <- as.matrix(idx$X %*% Matrix::t(idx$X))
  ids <- idx$ids
  A <- idx$atributos
  par <- which(upper.tri(S) & outer(comercios, comercios, "!="), arr.ind = TRUE)
  out <- data.frame(i = par[, 1], j = par[, 2], coseno = S[par], stringsAsFactors = FALSE)
  out$id_a <- ids[out$i]; out$id_b <- ids[out$j]
  toks <- lapply(strsplit(A$tokens, " ", fixed = TRUE), function(t) unique(t[nzchar(t)]))
  out$jaccard <- mapply(function(i, j) {
    u <- length(union(toks[[i]], toks[[j]]))
    if (u == 0) 0 else length(intersect(toks[[i]], toks[[j]])) / u
  }, out$i, out$j)
  R <- reglas_vectorizadas(A, out$i, out$j)
  out <- cbind(out, as.data.frame(R))
  out$reglas_ok <- rowSums(R) == ncol(R)
  out
}

# Selecciona, para cada anuncio y cada OTRO comercio, el mejor candidato que
# supera el umbral y cumple las reglas. Un par se acepta si es la mejor opcion
# de al menos uno de los dos anuncios; "reciproco" indica que lo es de ambos.
seleccionar_pares <- function(pc, umbral, comercios, usar_reglas = TRUE) {
  ok <- pc[pc$coseno >= umbral & (!usar_reglas | pc$reglas_ok), ]
  if (!nrow(ok)) return(cbind(ok, reciproco = logical(0)))
  com <- function(k) comercios[k]
  # mejor candidato de a por comercio de b, y viceversa
  ok$clave_a <- paste(ok$i, com(ok$j)); ok$clave_b <- paste(ok$j, com(ok$i))
  ok <- ok[order(-ok$coseno), ]
  mejor_a <- !duplicated(ok$clave_a); mejor_b <- !duplicated(ok$clave_b)
  ok$reciproco <- mejor_a & mejor_b
  ok <- ok[mejor_a | mejor_b, ]
  ok[order(-ok$coseno), ]
}

# Metricas de un conjunto de pares propuestos frente a una referencia
metricas_pares <- function(propuestos, referencia, universo = NULL) {
  clave <- function(a, b) ifelse(a < b, paste(a, b), paste(b, a))
  p <- unique(clave(propuestos$id_a, propuestos$id_b))
  r <- unique(clave(referencia$id_a, referencia$id_b))
  if (!is.null(universo)) p <- p[vapply(strsplit(p, " "), function(x) all(x %in% universo), logical(1))]
  tp <- length(intersect(p, r)); fp <- length(setdiff(p, r)); fn <- length(setdiff(r, p))
  prec <- if (tp + fp == 0) NA else tp / (tp + fp)
  rec <- if (tp + fn == 0) NA else tp / (tp + fn)
  f1 <- if (is.na(prec) || is.na(rec) || prec + rec == 0) NA else 2 * prec * rec / (prec + rec)
  data.frame(tp = tp, fp = fp, fn = fn, precision = prec, recall = rec, f1 = f1)
}

# Componentes conexas de los pares aceptados -> grupos de anuncios equivalentes
grupos_desde_pares <- function(ids, pares_a, pares_b) {
  g <- setNames(seq_along(ids), ids)
  for (k in seq_along(pares_a)) {
    ga <- g[[pares_a[k]]]; gb <- g[[pares_b[k]]]
    if (ga != gb) g[g == gb] <- ga
  }
  g
}

# ----------------------------------------------------------------------------
# 9. TEMAS: LSA + K-MEANS
# ----------------------------------------------------------------------------

silueta_coseno <- function(Z, cl) {
  D <- 1 - Z %*% t(Z)
  D[D < 0] <- 0
  n <- nrow(Z); s <- numeric(n)
  ks <- unique(cl)
  for (i in seq_len(n)) {
    mis <- cl == cl[i]
    a <- if (sum(mis) > 1) sum(D[i, mis]) / (sum(mis) - 1) else 0
    b <- min(vapply(setdiff(ks, cl[i]), function(k) mean(D[i, cl == k]), numeric(1)))
    s[i] <- if (sum(mis) <= 1) 0 else (b - a) / max(a, b)
  }
  mean(s)
}

# Representacion TEMATICA: para descubrir temas se quitan numeros, unidades y
# marcas (la presentacion y la marca separan productos, no temas) y se exige
# min_df >= 2. Devuelve list(X = TF-IDF disperso, vocab).
matriz_tematica <- function(tokens_str, marcas, min_df = 2) {
  excluir <- c(UNIDADES_VALIDAS, marcas, "mas", "bebe", "original")
  tk <- lapply(strsplit(tokens_str, " ", fixed = TRUE),
               function(t) t[nzchar(t) & !grepl("[0-9]", t) & !(t %in% excluir)])
  C <- matriz_conteos(tk, min_df = min_df)
  tf <- tfidf_ajustar(C)
  list(X = tf$X, vocab = colnames(C), idf = tf$idf)
}

# Elige k: el menor k cuya silueta alcanza `fraccion` de la silueta maxima
elegir_k <- function(sil, fraccion = 0.9) {
  min(sil$k[sil$silueta >= fraccion * max(sil$silueta)])
}

# LSA (TF-IDF reducido con SVD truncada) con filas normalizadas
lsa_ajustar <- function(X, k = 15) {
  sv <- svd_truncada(X, k = k)
  Z <- sv$u %*% diag(sv$d, nrow = length(sv$d))
  nz <- sqrt(rowSums(Z^2)); nz[nz == 0] <- 1
  list(Z = Z / nz, d = sv$d, v = sv$v, varianza = sv$d^2 / sum(Matrix::colSums(X^2)))
}

# K-means esferico sobre LSA para varios k, con silueta por k
evaluar_k_temas <- function(Z, ks = 4:12, semilla = 7, nstart = 25) {
  do.call(rbind, lapply(ks, function(k) {
    set.seed(semilla)
    km <- stats::kmeans(Z, centers = k, nstart = nstart, iter.max = 100)
    data.frame(k = k, silueta = silueta_coseno(Z, km$cluster),
               inercia = km$tot.withinss)
  }))
}

# Terminos mas representativos de cada tema (centroide TF-IDF)
terminos_tema <- function(X, cl, n = 8) {
  lapply(sort(unique(cl)), function(k) {
    cen <- Matrix::colMeans(X[cl == k, , drop = FALSE])
    names(sort(cen, decreasing = TRUE))[seq_len(n)]
  })
}
