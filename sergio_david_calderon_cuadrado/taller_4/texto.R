# texto.R ------------------------------------------------------------------
# Taller 4. Procesamiento del texto de los anuncios: limpieza, normalizacion,
# extraccion de atributos con reglas y perfil del corpus.
#
# Este archivo solo define funciones y constantes: source() no abre la base ni
# escribe nada. La app, el documento (taller_4.qmd) y los scripts lo llaman,
# asi que ninguna regla de texto se duplica en otro sitio.
#
# Dependencias: stringi, Matrix, DBI/RSQLite (funciones que reciben `con`).
# La distancia de Levenshtein sale de utils::adist(), que viene con R.
# SnowballC es opcional: solo se usa para medir el efecto del stemming.
#
# Secciones:
#   1. Limpieza y normalizacion (pasos t_* que se pueden aplicar por separado)
#   2. Lectura del contenido: cantidad, unidad y paquetes multiples
#   3. Marca: gazetteer construido desde el corpus y unificacion con Levenshtein
#   4. Variante y extraccion de todos los atributos
#   5. Perfil del corpus y evaluacion contra una referencia revisada a mano
#   6. Representacion vectorial (TF-IDF, BM25, n-gramas de caracteres)
#   7. Correccion ortografica de la consulta
#   8. Busqueda
#   9. Objetos precalculados (indice y tablas nuevas en la base)
#  10. Emparejamiento automatico entre comercios
#  11. Agrupacion por temas (LSA + K-means)

# ---- 0. Constantes -------------------------------------------------------

# Palabras vacias. Se EXCLUYEN a proposito sin, con, para y no: cambian el
# producto ("sin fragancia", "con fragancia", "para bebe").
STOPWORDS_ES <- c("de", "del", "la", "las", "el", "los", "lo", "y", "e", "o", "u",
                  "a", "al", "en", "un", "una", "unos", "unas", "por", "que", "se",
                  "su", "sus", "es", "ya", "le", "les", "mas", "muy", "como")

# Palabras que describen la categoria entera y no distinguen un producto de
# otro. Se quitan SOLO al calcular la variante (no del texto que se busca).
PALABRAS_GENERICAS <- c("crema", "cremas", "corporal", "corporales", "locion",
                        "hidratante", "humectante", "cuerpo", "body", "lotion",
                        # envases: describen el recipiente, no el producto
                        "frasco", "tubo", "caja", "pote", "botella", "dispensador", "tarro")

# Sinonimos y abreviaturas. Es opcional (normalizar_texto(sinonimos = TRUE)) y
# es solo un PUNTO DE PARTIDA: se ajusta con el vocabulario real de las cremas
# del corpus (ver el perfil), no con los ejemplos del enunciado.
SINONIMOS_ES <- c(
  "\\bbloqueador(es)? solar(es)?\\b" = "protector solar",
  "\\bbloqueador(es)?\\b"  = "protector solar",
  "\\b(tabs?|tabletas)\\b" = "tableta",
  "\\b(caps|capsulas)\\b"  = "capsula",
  "\\b(unds?|uds?|unidades)\\b" = "unidad"
)

# Entidades HTML frecuentes
.ENTIDADES <- c("&amp;" = "&", "&nbsp;" = " ", "&lt;" = "<", "&gt;" = ">",
                "&quot;" = "\"", "&apos;" = "'", "&#39;" = "'",
                "&aacute;" = "á", "&eacute;" = "é", "&iacute;" = "í",
                "&oacute;" = "ó", "&uacute;" = "ú", "&ntilde;" = "ñ",
                "&Aacute;" = "Á", "&Eacute;" = "É", "&Iacute;" = "Í",
                "&Oacute;" = "Ó", "&Uacute;" = "Ú", "&Ntilde;" = "Ñ",
                "&uuml;" = "ü", "&reg;" = "", "&trade;" = "", "&copy;" = "")

# Piezas de expresiones regulares para numeros y unidades.
# Numero: "1.000", "1,5", "946", "0,5". Unidad: ml, cc, l, lt, g, gr, kg y variantes.
.RX_NUM  <- "(?:\\d{1,3}(?:[.,]\\d{3})+|\\d+(?:[.,]\\d+)?)"
.RX_UNI  <- "(?:mililitros?|ml|cc|litros?|lts?|l|gramos?|grs?|g|kilos?|kgs?|(?:fl\\.?\\s*)?(?:oz|onzas?))(?![a-z0-9])"
# Numeros que NO son cantidades de paquete: factor solar (FPS 15, UV15), pH (Ph5), etc.
.RX_NO_PACK <- "(?<!fps\\s)(?<!spf\\s)(?<!uv\\s)(?<!ph\\s)(?<!pf\\s)"
.RX_CONTENEDORES_PL <- "(?:unidades|unds?|uds?|pzas?|piezas?|packs?|cajas|frascos|tubos|paquetes)"
.RX_CONT <- "(?:tabletas?|tabs?|capsulas?|caps|comprimidos?|grageas?|sobres?|ampollas?|parches?|toallitas?|unidades|unidad|unds?|uds?)(?![a-z])"

# ---- 1. Utilidades y limpieza -------------------------------------------

# Reemplaza cada coincidencia de `patron` con lo que devuelva f(matriz_de_grupos).
# Sirve cuando el reemplazo se calcula (por ejemplo convertir 1,5 L en 1500ml).
.reemplazar_fun <- function(x, patron, f) {
  out <- x
  for (i in seq_along(x)) {
    if (is.na(x[i])) next
    loc <- stringi::stri_locate_all_regex(x[i], patron)[[1]]
    if (is.na(loc[1, 1])) next
    m <- stringi::stri_match_all_regex(x[i], patron)[[1]]
    out[i] <- stringi::stri_sub_replace_all(x[i], from = loc[, 1], to = loc[, 2],
                                            replacement = f(m))
  }
  out
}

.squish <- function(x) stringi::stri_trim_both(stringi::stri_replace_all_regex(x, "\\s+", " "))

# Texto plano: quita etiquetas HTML, decodifica entidades, quita emojis y
# simbolos, unifica Unicode (NFKC) y colapsa espacios.
quitar_html <- function(x) {
  x <- as.character(x)
  x <- stringi::stri_replace_all_regex(x, "(?is)<(script|style)[^>]*>.*?</\\1>", " ")
  x <- stringi::stri_replace_all_regex(x, "(?i)<br\\s*/?>|</(p|div|li|tr)>", " ")
  x <- stringi::stri_replace_all_regex(x, "</?[A-Za-z][^>]*>", " ")
  x <- stringi::stri_replace_all_fixed(x, names(.ENTIDADES), unname(.ENTIDADES),
                                       vectorize_all = FALSE)
  x <- .reemplazar_fun(x, "&#(\\d+);", function(m) stringi::stri_enc_fromutf32(
    lapply(as.integer(m[, 2]), function(k) if (is.na(k) || k < 32) 32L else k)))
  x
}

limpiar_texto_plano <- function(x) {
  x <- quitar_html(x)
  x <- stringi::stri_replace_all_regex(x, "[\\p{So}\\p{Cs}\\x{FE0F}\\x{200D}\\x{20E3}]", " ")
  x <- stringi::stri_replace_all_regex(x, "[\u00b4\u2018\u2019\u02bc`]", "'")   # Palmer\u00b4s -> Palmer's
  x <- stringi::stri_trans_nfkc(x)
  x <- stringi::stri_replace_all_regex(x, "[\\p{Cc}\\p{Cf}]", " ")
  .squish(x)
}

t_minusculas <- function(x) stringi::stri_trans_tolower(x)

# Quita tildes y pasa "n con tilde" a "n": igual en documentos y consultas.
t_tildes <- function(x) stringi::stri_trans_general(x, "Latin-ASCII")

# Unifica cantidades y paquetes en tokens sin espacios:
#   "400 ml", "400ML", "x 400 ml"  -> "400ml"
#   "1,5 L", "1.5 lt", "1500 cc"    -> "1500ml"
#   "1.000 ml"                      -> "1000ml"   (punto de miles)
#   "200 g", "0,2 kg"               -> "200g"
#   "3 x 200 ml", "pack x 3 de 200 g", "2 unidades de 400 g" -> "x3 200ml", "x3 200g"
#   "pack x 3", "caja x 30"         -> "pack x3", "caja x30"
# Debe aplicarse despues de pasar a minusculas y quitar tildes.
.valor_base <- function(num, uni) {
  miles <- stringi::stri_detect_regex(num, "^[1-9]\\d{0,2}([.,]\\d{3})+$")
  n <- ifelse(miles, stringi::stri_replace_all_regex(num, "[.,]", ""),
              stringi::stri_replace_all_fixed(num, ",", "."))
  n <- suppressWarnings(as.numeric(n))
  uni <- gsub("[ .]", "", uni)
  onza  <- uni %in% c("oz", "floz", "onza", "onzas")
  litro <- uni %in% c("l", "lt", "lts", "litro", "litros")
  kilo  <- uni %in% c("kg", "kgs", "kilo", "kilos")
  mililitro <- uni %in% c("ml", "cc", "mililitro", "mililitros") | litro | onza
  # Supuesto: una onza (oz) es onza LIQUIDA (29,5735 mL); se redondea a mL enteros.
  data.frame(valor = ifelse(onza, round(n * 29.5735), n * ifelse(litro | kilo, 1000, 1)),
             medida = ifelse(mililitro, "ml", "g"), stringsAsFactors = FALSE)
}

.token_medida <- function(num, uni) {
  v <- .valor_base(num, uni)
  # el punto decimal se escribe "p" para que la puntuacion no parta el token (2.5 ml -> 2p5ml)
  paste0(gsub(".", "p", format(round(v$valor, 2), scientific = FALSE, trim = TRUE, drop0trailing = TRUE), fixed = TRUE), v$medida)
}

t_unidades <- function(x) {
  nm <- paste0("(", .RX_NUM, ")\\s*(", .RX_UNI, ")")
  sin_fps <- .RX_NO_PACK
  # 3 x 200 ml  (no confundir con "FPS 15 x 400 ml", "UV15 x 200 ml" ni "Ph5 x 450 ml")
  x <- .reemplazar_fun(x, paste0(sin_fps, "(?<![a-z\\d.,])(\\d{1,2})\\s*x\\s*", nm),
                       function(m) paste0("x", m[, 2], " ", .token_medida(m[, 3], m[, 4])))
  # x 3 de 200 g ; x 3 und de 200 g
  x <- .reemplazar_fun(x, paste0("\\bx\\s*(\\d{1,2})\\s*(?:unidades|unds?|uds?)?\\s*de\\s*", nm),
                       function(m) paste0("x", m[, 2], " ", .token_medida(m[, 3], m[, 4])))
  # 2 unidades de 400 g ; 2 cajas de 30 g (los contenedores solo en plural: "FPS 15 FRASCO X 200 ML" no es un paquete)
  x <- .reemplazar_fun(x, paste0(.RX_NO_PACK, "(?<![a-z\\d.,])(\\d{1,2})\\s*", .RX_CONTENEDORES_PL, "\\s*(?:de|x)\\s*", nm),
                       function(m) paste0("x", m[, 2], " ", .token_medida(m[, 3], m[, 4])))
  # x 400 ml -> 400ml ; 400 ml -> 400ml
  x <- .reemplazar_fun(x, paste0("(?:\\bx\\s*)?(?<![\\d.,])", nm),
                       function(m) .token_medida(m[, 2], m[, 3]))
  # pack x 3, caja x 30 -> x3, x30 (si no va seguido de una unidad)
  x <- .reemplazar_fun(x, paste0("\\bx\\s*(\\d{1,3})(?![\\d.,a-z])(?!\\s*", .RX_UNI, ")"),
                       function(m) paste0("x", m[, 2]))
  x <- .reemplazar_fun(x, "(?<![\\d.,])(\\d{1,2})\\s*(?:unidades|unds?|uds?|packs?)\\b",
                       function(m) paste0("x", m[, 2]))
  # 10% -> 10pct
  x <- .reemplazar_fun(x, "(\\d+(?:[.,]\\d+)?)\\s*%", function(m) paste0(gsub(",", ".", m[, 2]), "pct"))
  x
}

# Puntuacion: los apostrofes dentro de una palabra se eliminan (Johnson's -> johnsons)
# y el resto de simbolos pasa a espacio. Se conservan letras y digitos.
t_puntuacion <- function(x) {
  x <- stringi::stri_replace_all_regex(x, "(?<=[a-z])['`´’](?=[a-z])", "")
  x <- stringi::stri_replace_all_regex(x, "[^a-z0-9]+", " ")
  .squish(x)
}

t_sinonimos <- function(x) {
  for (i in seq_along(SINONIMOS_ES)) x <- stringi::stri_replace_all_regex(x, names(SINONIMOS_ES)[i], SINONIMOS_ES[[i]])
  x
}

t_stopwords <- function(x, stopwords = STOPWORDS_ES) {
  vapply(strsplit(x, " ", fixed = TRUE), function(tk) paste(tk[!tk %in% stopwords], collapse = " "),
         character(1))
}

# Stemming en espanol (Snowball). Opcional: solo se usa si esta SnowballC.
t_stemming <- function(x) {
  if (!requireNamespace("SnowballC", quietly = TRUE)) return(x)
  vapply(strsplit(x, " ", fixed = TRUE),
         function(tk) paste(SnowballC::wordStem(tk, language = "spanish"), collapse = " "), character(1))
}

# Normalizacion completa. Por defecto: HTML -> minusculas -> sin tildes ->
# unidades -> puntuacion. Stopwords, sinonimos y stemming son opcionales porque
# en nombres de producto tan cortos pueden quitar informacion (ver el informe).
normalizar_texto <- function(x, sinonimos = FALSE, stopwords = FALSE, stemming = FALSE) {
  x <- limpiar_texto_plano(x)
  x <- t_unidades(t_tildes(t_minusculas(x)))
  x <- t_puntuacion(x)
  if (sinonimos) x <- t_sinonimos(x)
  if (stopwords) x <- t_stopwords(x)
  if (stemming)  x <- t_stemming(x)
  x[is.na(x)] <- ""
  .squish(x)
}

tokenizar <- function(x) {
  tk <- strsplit(x, " ", fixed = TRUE)
  lapply(tk, function(z) z[nzchar(z)])
}

# ---- 2. Contenido: cantidad, unidad y paquetes multiples -----------------

# Devuelve, por cada texto: cantidad_unidad (de UNA unidad de venta), medida
# (ml, g o unidad), unidades (por paquete), cantidad_total, la regla que
# disparo (patron) y cuantas medidas distintas aparecian (n_medidas > 1 indica
# un texto ambiguo). Si no se puede leer, queda NA: no se completa nada.
# Supuesto documentado: en "pack x 3 de 200 g" y "3 x 200 ml" la medida es
# la de cada unidad (total = 600).
.parsear_uno <- function(t) {
  res <- function(cant, med, uni, pat, nmed) data.frame(
    cantidad_unidad = cant, medida = med, unidades = uni,
    cantidad_total = cant * uni, patron = pat, n_medidas = nmed,
    stringsAsFactors = FALSE)
  if (is.na(t) || !nzchar(t)) return(res(NA_real_, NA_character_, NA_real_, NA_character_, 0L))
  nm <- paste0("(", .RX_NUM, ")\\s*(", .RX_UNI, ")")
  sin_fps <- .RX_NO_PACK
  todas <- stringi::stri_match_all_regex(t, paste0("(?<![\\d.,])", nm))[[1]]
  nmed <- 0L
  if (!is.na(todas[1, 1])) {
    v <- .valor_base(todas[, 2], todas[, 3])
    nmed <- nrow(unique(v))
  }
  # (1) 3 x 200 ml
  m <- stringi::stri_match_first_regex(t, paste0(sin_fps, "(?<![a-z\\d.,])(\\d{1,2})\\s*x\\s*", nm))
  if (!is.na(m[1, 1])) { v <- .valor_base(m[3], m[4]); return(res(v$valor, v$medida, as.numeric(m[2]), "n_x_medida", nmed)) }
  # (2) pack x 3 de 200 g
  m <- stringi::stri_match_first_regex(t, paste0("\\bx\\s*(\\d{1,2})\\s*(?:unidades|unds?|uds?)?\\s*de\\s*", nm))
  if (!is.na(m[1, 1])) { v <- .valor_base(m[3], m[4]); return(res(v$valor, v$medida, as.numeric(m[2]), "pack_x_n_de_medida", nmed)) }
  # (3) 2 unidades de 400 g
  m <- stringi::stri_match_first_regex(t, paste0(.RX_NO_PACK, "(?<![a-z\\d.,])(\\d{1,2})\\s*", .RX_CONTENEDORES_PL, "\\s*(?:de|x)\\s*", nm))
  if (!is.na(m[1, 1])) { v <- .valor_base(m[3], m[4]); return(res(v$valor, v$medida, as.numeric(m[2]), "n_unidades_de_medida", nmed)) }
  # (4) una medida simple; el numero de unidades puede venir aparte ("x3", "3 unidades")
  if (!is.na(todas[1, 1])) {
    v <- .valor_base(todas[1, 2], todas[1, 3])
    pk <- stringi::stri_match_first_regex(t, paste0("\\bx\\s*(\\d{1,2})(?![\\d.,]|\\s*", .RX_UNI, ")"))
    if (is.na(pk[1, 1])) pk <- stringi::stri_match_first_regex(t, "(?<![\\d.,])(\\d{1,2})\\s*(?:unidades|unds?|uds?|packs?)\\b")
    if (!is.na(pk[1, 1])) return(res(v$valor, v$medida, as.numeric(pk[2]), "medida_y_pack", nmed))
    return(res(v$valor, v$medida, 1, "medida_simple", nmed))
  }
  # (5) contenido contado en unidades: caja x 30 tabletas, 2 cajas de 30 tabletas
  m <- stringi::stri_match_first_regex(t, paste0("(?<![\\d.,])(\\d{1,2})\\s*(?:cajas?|frascos?|packs?)\\s*(?:de|x)\\s*(\\d{1,4})\\s*", .RX_CONT))
  if (!is.na(m[1, 1])) return(res(as.numeric(m[3]), "unidad", as.numeric(m[2]), "n_cajas_de_unidades", 0L))
  m <- stringi::stri_match_first_regex(t, paste0("(?<![\\d.,])(?:x\\s*)?(\\d{1,4})\\s*", .RX_CONT))
  if (!is.na(m[1, 1])) return(res(as.numeric(m[2]), "unidad", 1, "unidades_contadas", 0L))
  res(NA_real_, NA_character_, NA_real_, NA_character_, 0L)
}

parsear_contenido <- function(x) {
  t <- t_tildes(t_minusculas(limpiar_texto_plano(x)))
  do.call(rbind, lapply(t, .parsear_uno))
}

# ---- 3. Marca: gazetteer y unificacion -----------------------------------

.norm_marca <- function(x) {
  x <- t_puntuacion(t_tildes(t_minusculas(limpiar_texto_plano(x))))
  x[is.na(x)] <- ""
  x
}

# Distancia de Levenshtein (insertar, borrar, sustituir; costo 1) de una cadena
# contra un vector de cadenas.
.lev <- function(a, b) as.numeric(utils::adist(a, b))

# ¿Los tokens de `corto` son el comienzo de los tokens de `largo`?
# ("johnsons" y "johnsons baby")
.es_prefijo_tokens <- function(a, b) {
  ta <- strsplit(a, " ", fixed = TRUE)[[1]]; tb <- strsplit(b, " ", fixed = TRUE)[[1]]
  n <- min(length(ta), length(tb))
  n >= 1 && length(ta) != length(tb) && all(ta[seq_len(n)] == tb[seq_len(n)])
}

# Construye el gazetteer desde las marcas que aparecen en el corpus.
# Dos escrituras se unifican si su distancia de Levenshtein normalizada
# (distancia / largo de la mas larga) es <= `umbral`, o si una es el comienzo
# de la otra ("johnsons" / "johnsons baby"). La canonica es la mas frecuente.
# `adicionales` suma marcas verificadas manualmente porque el anuncio no
# trae el campo de marca (se escriben tal como aparecen en los nombres).
# Devuelve una fila por escritura: alias, canonica, n, distancia, regla.
construir_gazetteer_marcas <- function(marcas, umbral = 0.2, min_largo = 4, adicionales = character(0)) {
  norm <- .norm_marca(c(marcas, adicionales))
  tab <- sort(table(norm[nzchar(norm)]), decreasing = TRUE)
  alias <- names(tab); n <- as.integer(tab)
  canon <- character(0)
  asign <- character(length(alias)); dist <- rep(0, length(alias)); regla <- rep("canonica", length(alias))
  for (i in seq_along(alias)) {
    b <- alias[i]
    if (length(canon) > 0) {
      d <- .lev(b, canon) / pmax(nchar(b), nchar(canon))
      pref <- vapply(canon, function(cn) .es_prefijo_tokens(b, cn), logical(1))
      cand <- which((d <= umbral & pmin(nchar(b), nchar(canon)) >= min_largo) | pref)
      if (length(cand) > 0) {
        j <- cand[which.min(d[cand])]
        asign[i] <- canon[j]; dist[i] <- d[j]
        regla[i] <- if (pref[j]) "prefijo" else "levenshtein"
        next
      }
    }
    canon <- c(canon, b); asign[i] <- b
  }
  data.frame(alias = alias, canonica = asign, n = n, distancia = round(dist, 3),
             regla = regla, stringsAsFactors = FALSE)
}

# Lee las marcas verificadas manualmente (una por linea) para completar el gazetteer.
leer_marcas_adicionales <- function(ruta = "revision/marcas_adicionales.txt") {
  if (!file.exists(ruta)) return(character(0))
  x <- trimws(readLines(ruta, encoding = "UTF-8", warn = FALSE))
  x[nzchar(x) & !startsWith(x, "#")]
}

# Lleva cualquier escritura de una marca a su forma canonica (NA si no esta).
unificar_marcas <- function(x, gazetteer) {
  k <- .norm_marca(x)
  out <- gazetteer$canonica[match(k, gazetteer$alias)]
  out[!nzchar(k)] <- NA_character_
  out
}

# Busca en el texto normalizado cualquier alias del gazetteer (como palabras
# completas; gana el alias mas largo). Si no hay coincidencia exacta, prueba
# con las dos primeras palabras (distancia de edicion <= umbral). Devuelve la
# marca canonica y la fuente de la decision ("texto", "difusa").
extraer_marca <- function(texto_norm, gazetteer, umbral = 0.2, min_largo = 5) {
  alias <- unique(gazetteer$alias); alias <- alias[nzchar(alias)]
  canon_de <- setNames(gazetteer$canonica, gazetteer$alias)
  ord <- order(-nchar(alias)); alias <- alias[ord]
  patrones <- paste0(" ", alias, " ")
  salida <- data.frame(marca = rep(NA_character_, length(texto_norm)),
                       marca_fuente = rep(NA_character_, length(texto_norm)),
                       stringsAsFactors = FALSE)
  for (i in seq_along(texto_norm)) {
    t <- texto_norm[i]
    if (is.na(t) || !nzchar(t)) next
    hay <- paste0(" ", t, " ")
    hit <- which(stringi::stri_detect_fixed(hay, patrones))
    if (length(hit) > 0) {
      salida$marca[i] <- canon_de[[alias[hit[1]]]]; salida$marca_fuente[i] <- "texto"; next
    }
    tk <- strsplit(t, " ", fixed = TRUE)[[1]]
    cands <- unique(c(tk[seq_len(min(2, length(tk)))],
                      if (length(tk) >= 2) paste(tk[1], tk[2])))
    cands <- cands[nchar(cands) >= min_largo]
    for (cd in cands) {
      d <- .lev(cd, alias) / pmax(nchar(cd), nchar(alias))
      ok <- which(d <= umbral & nchar(alias) >= min_largo)
      if (length(ok) > 0) {
        salida$marca[i] <- canon_de[[alias[ok[which.min(d[ok])]]]]; salida$marca_fuente[i] <- "difusa"; break
      }
    }
  }
  salida
}

# ---- 4. Variante y extraccion de todos los atributos ---------------------

# Variante: lo que queda del texto cuando se quitan la marca, la cantidad, el
# numero de unidades, las palabras vacias y las palabras genericas de la
# categoria (sabor, fragancia, FPS, concentracion, "piel seca", etc.).
extraer_variante <- function(texto_norm, marca = NA_character_, genericas = PALABRAS_GENERICAS) {
  marca <- rep_len(marca, length(texto_norm))
  mapply(function(t, mk) {
    if (is.na(t) || !nzchar(t)) return(NA_character_)
    tk <- strsplit(t, " ", fixed = TRUE)[[1]]
    quitar <- c(STOPWORDS_ES, genericas)
    tk_marca <- if (!is.na(mk) && nzchar(mk)) strsplit(mk, " ", fixed = TRUE)[[1]] else character(0)
    quitar <- c(quitar, tk_marca)
    # tambien se quita la marca escrita con un error de digitacion (Levenshtein <= 20 %)
    parecido <- vapply(tk, function(z) nchar(z) >= 5 && length(tk_marca) > 0 &&
                         any(.lev(z, tk_marca) / pmax(nchar(z), nchar(tk_marca)) <= 0.2), logical(1))
    tk <- tk[!tk %in% quitar & !parecido & !grepl("^[0-9.]+(ml|g)$", tk) & !grepl("^x[0-9]+$", tk) &
               !tk %in% c("pack", "paquete", "caja", "combo", "kit", "set")]
    if (length(tk) == 0) NA_character_ else paste(unique(tk), collapse = " ")
  }, texto_norm, marca, USE.NAMES = FALSE)
}

# Une nombre, presentacion y marca en el texto del documento sin repetir
# lo que el nombre ya dice. No modifica los campos originales.
armar_texto_documento <- function(nombre, presentacion = NA, marca = NA) {
  n <- length(nombre)
  presentacion <- rep_len(presentacion, n); marca <- rep_len(marca, n)
  nn <- normalizar_texto(nombre)
  agregar <- function(extra) {
    ne <- normalizar_texto(extra)
    mapply(function(a, b) {
      if (is.na(b) || !nzchar(b)) return(FALSE)
      ta <- strsplit(a, " ", fixed = TRUE)[[1]]; tb <- strsplit(b, " ", fixed = TRUE)[[1]]
      !all(tb %in% ta)
    }, nn, ne, USE.NAMES = FALSE)
  }
  ap <- agregar(presentacion); am <- agregar(marca)
  trimws(paste(ifelse(is.na(nombre), "", nombre),
               ifelse(ap, presentacion, ""), ifelse(am, marca, "")))
}

# Documentos del corpus: UNO por anuncio (no por observacion).
# `ref_id_producto` es la correspondencia manual del Taller 1: SOLO sirve como
# referencia para evaluar; ningun metodo debe usarla como entrada.
documentos_corpus <- function(con) {
  d <- DBI::dbGetQuery(con, "
    SELECT a.id_anuncio, a.id_comercio, c.codigo AS comercio_codigo, c.nombre AS comercio,
           a.sku, a.id_producto AS ref_id_producto, a.nombre_original,
           a.presentacion_original, a.marca_original, a.subcategoria_std,
           a.texto_original, a.url_producto
    FROM anuncios a JOIN comercios c USING (id_comercio)
    ORDER BY a.id_anuncio")
  d$texto_doc <- armar_texto_documento(d$nombre_original, d$presentacion_original, d$marca_original)
  d
}

# Atributos de todos los anuncios (marca, contenido, unidades, variante).
# `docs` es la salida de documentos_corpus(); `gazetteer` la de construir_gazetteer_marcas().
extraer_atributos <- function(docs, gazetteer) {
  texto_norm <- normalizar_texto(docs$texto_doc)
  marca <- extraer_marca(texto_norm, gazetteer)
  # si el texto no trae la marca, se usa el campo de marca del anuncio (ya unificado)
  falta <- is.na(marca$marca)
  campo <- unificar_marcas(docs$marca_original, gazetteer)
  marca$marca[falta] <- campo[falta]
  marca$marca_fuente[falta & !is.na(campo)] <- "campo"
  cont <- parsear_contenido(docs$texto_doc)
  data.frame(id_anuncio = docs$id_anuncio, texto_norm = texto_norm, marca,
             cont, variante = extraer_variante(texto_norm, marca$marca),
             stringsAsFactors = FALSE)
}

# ---- 5. Perfil del corpus y evaluacion -----------------------------------

.vocab <- function(txt) {
  tk <- unlist(strsplit(txt[!is.na(txt)], "[[:space:]]+"))
  tk <- tk[nzchar(tk)]
  data.frame(tokens = length(tk), vocabulario = length(unique(tk)))
}

# Efecto de cada paso de la normalizacion sobre el tamano del vocabulario.
vocabulario_por_paso <- function(texto_doc) {
  p0 <- texto_doc
  p1 <- limpiar_texto_plano(p0)
  p2 <- t_minusculas(p1)
  p3 <- t_tildes(p2)
  p4 <- t_unidades(p3)
  p5 <- t_puntuacion(p4)
  p6 <- t_stopwords(p5)
  pasos <- list("0 texto crudo" = p0, "1 sin HTML/emojis (NFKC)" = p1, "2 minusculas" = p2,
                "3 sin tildes" = p3, "4 unidades unificadas" = p4, "5 sin puntuacion" = p5,
                "6 sin stopwords (lista revisada)" = p6)
  if (requireNamespace("SnowballC", quietly = TRUE)) pasos[["7 con stemming"]] <- t_stemming(p6)
  out <- do.call(rbind, lapply(pasos, .vocab))
  out$paso <- names(pasos)
  out$cambio_vocabulario <- c(NA, diff(out$vocabulario))
  out[, c("paso", "tokens", "vocabulario", "cambio_vocabulario")]
}

# Perfil del corpus para el informe: ver el enunciado, seccion 3.
perfil_corpus <- function(con, docs = documentos_corpus(con)) {
  vacio <- function(x) is.na(x) | !nzchar(trimws(x))
  norm <- normalizar_texto(docs$texto_doc)
  ntok <- lengths(tokenizar(norm))
  nchars <- nchar(docs$texto_doc)
  ingles <- c("the", "and", "for", "with", "moisturizing", "moisturizer", "skin", "daily",
              "intensive", "repair", "cream", "oil", "body", "lotion", "sensitive", "dry")
  n_ing <- vapply(tokenizar(norm), function(tk) sum(tk %in% ingles), numeric(1))
  html <- stringi::stri_detect_regex(paste(docs$nombre_original, docs$presentacion_original, docs$texto_original),
                                     "</?[A-Za-z][^>]*>|&[a-zA-Z]+;|&#\\d+;")
  emoji <- stringi::stri_detect_regex(paste(docs$nombre_original, docs$presentacion_original, docs$texto_original),
                                      "[\\p{So}\\p{Cs}]")
  clave <- paste(docs$id_comercio, norm)
  dup_mismo <- duplicated(clave) | duplicated(clave, fromLast = TRUE)
  por <- split(seq_len(nrow(docs)), docs$comercio)
  fila <- function(ix) data.frame(
    anuncios = length(ix),
    con_presentacion = sum(!vacio(docs$presentacion_original[ix])),
    con_marca = sum(!vacio(docs$marca_original[ix])),
    con_texto_original = sum(!vacio(docs$texto_original[ix])),
    sin_descripcion = length(ix),            # el esquema no guarda descripcion ni ficha tecnica
    texto_corto_3_o_menos_tokens = sum(ntok[ix] <= 3),
    con_html = sum(html[ix]), con_emoji = sum(emoji[ix]),
    posible_ingles_2_o_mas_palabras = sum(n_ing[ix] >= 2),
    repetidos_mismo_comercio = sum(dup_mismo[ix]),
    mediana_caracteres = median(nchars[ix]), mediana_tokens = median(ntok[ix]))
  por_comercio <- do.call(rbind, lapply(por, fila))
  por_comercio <- cbind(comercio = rownames(por_comercio), por_comercio, row.names = NULL)
  excl <- tryCatch(list(
    rechazos = DBI::dbGetQuery(con, "SELECT regla, COUNT(*) AS n FROM rechazos GROUP BY regla ORDER BY n DESC"),
    agotados = DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM agotados")), error = function(e) NULL)
  list(
    n_anuncios = nrow(docs),
    por_comercio = por_comercio,
    longitud = list(caracteres = summary(nchars), tokens = summary(ntok)),
    vocabulario = vocabulario_por_paso(docs$texto_doc),
    excluidos = excl,
    tiene_oz = sum(stringi::stri_detect_regex(t_minusculas(docs$texto_doc), "\\d\\s*(oz|onzas?)\\b")),
    n_documentos_distintos = length(unique(norm)))
}

imprimir_perfil <- function(p) {
  cat("\n== Corpus ==\nAnuncios (unidad de analisis):", p$n_anuncios,
      "| textos distintos tras normalizar:", p$n_documentos_distintos, "\n")
  cat("\n== Por comercio ==\n"); print(p$por_comercio, row.names = FALSE)
  cat("\n== Longitud (caracteres) ==\n"); print(p$longitud$caracteres)
  cat("\n== Longitud (tokens normalizados) ==\n"); print(p$longitud$tokens)
  cat("\n== Efecto de cada paso sobre el vocabulario ==\n"); print(p$vocabulario, row.names = FALSE)
  if (!is.null(p$excluidos)) {
    cat("\n== Excluidos del corpus (no son anuncios) ==\nAgotados sin precio ni SKU:", p$excluidos$agotados$n,
        "\nObservaciones rechazadas por regla:\n"); print(p$excluidos$rechazos, row.names = FALSE)
  }
  cat("\nTextos con onzas (convertidas a mL, 1 oz = 29,5735 mL):", p$tiene_oz, "\n")
  invisible(p)
}

# Hoja para revisar a mano (CSV). Incluye los anuncios de los productos
# comparables (8 productos x 3 comercios) y una muestra aleatoria reproducible
# de anuncios que NO son comparables. Las columnas ref_* van VACIAS: las llena
# manualmente leyendo el anuncio; `sugerencia_catalogo` es solo una ayuda
# (la presentacion que el catalogo del Taller 1 asigna a los comparables).
# Marcar revisado = 1 en cada fila terminada.
crear_hoja_referencia <- function(con, docs, n_aleatorios = 30, semilla = 4242) {
  conjunto <- DBI::dbGetQuery(con, "SELECT id_producto, presentacion FROM productos WHERE en_conjunto = 1")
  es_comp <- !is.na(docs$ref_id_producto) & docs$ref_id_producto %in% conjunto$id_producto
  comp <- docs[es_comp, ]
  comp <- comp[order(comp$ref_id_producto, comp$comercio), ]
  resto <- docs[!es_comp, ]
  set.seed(semilla)
  alea <- resto[sort(sample(nrow(resto), min(n_aleatorios, nrow(resto)))), ]
  armar <- function(d, grupo) {
    if (nrow(d) == 0) return(NULL)
    data.frame(
      id_anuncio = d$id_anuncio, grupo = grupo, comercio = d$comercio,
      nombre_original = d$nombre_original, presentacion_original = d$presentacion_original,
      marca_original = d$marca_original, texto_tarjeta = substr(d$texto_original, 1, 160),
      sugerencia_catalogo = if (grupo == "comparable") conjunto$presentacion[match(d$ref_id_producto, conjunto$id_producto)] else NA_character_,
      ref_marca = NA_character_, ref_cantidad_unidad = NA_real_, ref_medida = NA_character_,
      ref_unidades = NA_real_, ref_variante = NA_character_, revisado = NA_integer_,
      observaciones = NA_character_, stringsAsFactors = FALSE)
  }
  rbind(armar(comp, "comparable"), armar(alea, "aleatorio"))
}

# Compara los atributos extraidos con la referencia revisada a mano.
# `ref` necesita: id_anuncio, ref_marca, ref_cantidad_unidad, ref_medida,
# ref_unidades, ref_variante (vacios = no aplica / no se lee).
evaluar_atributos <- function(pred, ref, docs = NULL, umbral_variante = 0.7) {
  m <- merge(pred, ref, by = "id_anuncio", suffixes = c("", ".ref"))
  vacio <- function(x) is.na(x) | !nzchar(trimws(as.character(x)))
  # marca
  rm_ <- ifelse(vacio(m$ref_marca), NA_character_, .norm_marca(m$ref_marca))
  pm_ <- ifelse(vacio(m$marca), NA_character_, .norm_marca(m$marca))
  ok_marca <- (is.na(rm_) & is.na(pm_)) | (!is.na(rm_) & !is.na(pm_) & rm_ == pm_)
  # contenido total y medida
  ru <- ifelse(vacio(m$ref_unidades), ifelse(vacio(m$ref_cantidad_unidad), NA, 1), suppressWarnings(as.numeric(m$ref_unidades)))
  rc <- suppressWarnings(as.numeric(m$ref_cantidad_unidad))
  rt <- rc * ru
  # la hoja se escribe a mano: "gr", "cc", "und" se llevan a g, ml, unidad (formato, no cambia el contenido)
  rmed <- ifelse(vacio(m$ref_medida), NA_character_, tolower(trimws(m$ref_medida)))
  rmed <- ifelse(rmed %in% c("gr", "grs", "gramos", "gramo"), "g",
                 ifelse(rmed %in% c("cc", "mililitros", "mililitro", "mls"), "ml",
                        ifelse(rmed %in% c("und", "unds", "unidades", "uds"), "unidad", rmed)))
  ok_cont <- (is.na(rt) & is.na(m$cantidad_total)) |
    (!is.na(rt) & !is.na(m$cantidad_total) & !is.na(rmed) & rmed == m$medida &
       abs(rt - m$cantidad_total) <= 0.005 * rt)
  ok_unid <- (is.na(ru) & is.na(m$unidades)) | (!is.na(ru) & !is.na(m$unidades) & ru == m$unidades)
  # variante: coincidencia de conjuntos de palabras (Jaccard)
  jac <- mapply(function(a, b) {
    pegar <- function(z) gsub("\\b(fps|spf|uv|ph)\\s+(\\d)", "\\1\\2", normalizar_texto(z))   # "FPS 15" = "FPS15"
    ta <- tokenizar(pegar(a))[[1]]; tb <- tokenizar(pegar(b))[[1]]
    ta <- setdiff(ta, STOPWORDS_ES); tb <- setdiff(tb, STOPWORDS_ES)
    if (length(ta) == 0 && length(tb) == 0) return(1)
    length(intersect(ta, tb)) / length(union(ta, tb))
  }, ifelse(vacio(m$ref_variante), "", m$ref_variante), ifelse(vacio(m$variante), "", m$variante), USE.NAMES = FALSE)
  ok_var <- jac >= umbral_variante
  # La variante solo se evalua donde se reviso: en los comparables (vacio = "sin variante")
  # o en cualquier fila con ref_variante escrita. En las demas, vacio = "no se reviso".
  evalua_var <- if ("grupo" %in% names(m)) (m$grupo == "comparable" | !vacio(m$ref_variante)) else rep(TRUE, nrow(m))
  evalua_var[is.na(evalua_var)] <- FALSE
  ok_var <- ok_var | !evalua_var
  resumen <- data.frame(
    atributo = c("marca", "contenido_total_y_medida", "unidades_por_paquete", "variante"),
    n = c(nrow(m), nrow(m), nrow(m), sum(evalua_var)),
    correctos = c(sum(ok_marca), sum(ok_cont), sum(ok_unid), sum(ok_var & evalua_var)))
  resumen$exactitud <- round(resumen$correctos / resumen$n, 3)
  nombre <- if ("nombre_original" %in% names(m)) m$nombre_original else NA_character_
  fila_err <- function(ok, atributo, extraido, referencia) {
    ix <- which(!ok)
    if (length(ix) == 0) return(NULL)
    data.frame(id_anuncio = m$id_anuncio[ix], atributo = atributo, extraido = extraido[ix],
               referencia = referencia[ix], nombre = nombre[ix], stringsAsFactors = FALSE)
  }
  err <- rbind(
    fila_err(ok_marca, "marca", pm_, rm_),
    fila_err(ok_cont, "contenido", paste(m$cantidad_total, m$medida), paste(rt, rmed)),
    fila_err(ok_unid, "unidades", as.character(m$unidades), as.character(ru)),
    fila_err(ok_var, "variante", m$variante, m$ref_variante))
  if (is.null(err)) err <- data.frame(id_anuncio = integer(0), atributo = character(0), extraido = character(0),
                                      referencia = character(0), nombre = character(0))
  list(resumen = resumen, errores = err, jaccard_variante_medio = round(mean(jac[evalua_var]), 3))
}

# ---- 6. Representacion vectorial -----------------------------------------
# Matrices dispersas documento x termino (paquete Matrix). Tres representaciones:
#   palabras: texto normalizado + sinonimos + stopwords + stemming
#   bm25:     las mismas palabras con la ponderacion BM25 (k1, b)
#   char:     n-gramas de caracteres (3 y 4) dentro de cada palabra, sin stemming
# Los n-gramas de caracteres toleran errores de digitacion y escrituras pegadas
# ("lubrderm", "humectacion/humectante") a costa de un vocabulario mas grande.

texto_busqueda_palabras <- function(x) normalizar_texto(x, sinonimos = TRUE, stopwords = TRUE, stemming = TRUE)
texto_busqueda_char     <- function(x) normalizar_texto(x, sinonimos = TRUE, stopwords = TRUE)

.char_ngramas <- function(texto, n = 3:4) {
  lapply(tokenizar(texto), function(tk) {
    if (length(tk) == 0) return(character(0))
    unlist(lapply(paste0(" ", tk, " "), function(w) {
      L <- nchar(w)
      unlist(lapply(n[n <= L], function(k) substring(w, 1:(L - k + 1), k:L)))
    }), use.names = FALSE)
  })
}

# Matriz de conteos. Los terminos fuera de `vocab` se descartan.
.dtm <- function(tokens, vocab) {
  i <- rep(seq_along(tokens), lengths(tokens))
  j <- match(unlist(tokens, use.names = FALSE), vocab)
  ok <- !is.na(j)
  Matrix::sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(tokens), length(vocab)),
                       dimnames = list(NULL, vocab))
}

.normalizar_filas_l2 <- function(X) {
  nr <- sqrt(Matrix::rowSums(X^2)); nr[nr == 0] <- 1
  Matrix::Diagonal(x = 1 / nr) %*% X
}

.idf_suave <- function(df, N) log((1 + N) / (1 + df)) + 1

# Vocabulario con filtro de frecuencia documental (min_df).
.vocabulario <- function(tokens, min_df = 1) {
  df <- table(unlist(lapply(tokens, unique), use.names = FALSE))
  sort(names(df)[df >= min_df])
}

.diagnostico_matriz <- function(X, nombre, min_df) {
  data.frame(representacion = nombre, documentos = nrow(X), terminos = ncol(X), min_df = min_df,
             no_cero = Matrix::nnzero(X),
             pct_no_cero = round(100 * Matrix::nnzero(X) / (nrow(X) * ncol(X)), 2),
             terminos_por_doc = round(Matrix::nnzero(X) / nrow(X), 1))
}

# Construye el indice de busqueda a partir de textos ya armados (un documento
# por anuncio). No lee la base: se puede probar con un corpus pequeno.
construir_indice <- function(ids, textos, marcas_tokens = character(0),
                             min_df = 1, k1 = 1.2, b = 0.75, n_char = 3:4) {
  N <- length(ids)
  # palabras (TF-IDF y BM25 comparten vocabulario)
  tk_p <- tokenizar(texto_busqueda_palabras(textos))
  voc_p <- .vocabulario(tk_p, min_df)
  C <- .dtm(tk_p, voc_p)
  df_p <- Matrix::colSums(C > 0)
  idf_p <- .idf_suave(df_p, N)
  X_tfidf <- .normalizar_filas_l2(C %*% Matrix::Diagonal(x = idf_p))
  colnames(X_tfidf) <- voc_p
  # BM25: W[d, t] = idf_t * tf (k1 + 1) / (tf + k1 (1 - b + b dl / avgdl))
  dl <- Matrix::rowSums(C); avgdl <- mean(dl)
  idf_bm25 <- log(1 + (N - df_p + 0.5) / (df_p + 0.5))
  Tm <- methods::as(C, "TsparseMatrix")
  tf <- Tm@x; di <- Tm@i + 1; tj <- Tm@j + 1
  w <- idf_bm25[tj] * tf * (k1 + 1) / (tf + k1 * (1 - b + b * dl[di] / avgdl))
  W_bm25 <- Matrix::sparseMatrix(i = di, j = tj, x = w, dims = dim(C), dimnames = list(NULL, voc_p))
  # n-gramas de caracteres
  tk_c <- .char_ngramas(texto_busqueda_char(textos), n_char)
  voc_c <- .vocabulario(tk_c, min_df)
  Cc <- .dtm(tk_c, voc_c)
  idf_c <- .idf_suave(Matrix::colSums(Cc > 0), N)
  X_char <- .normalizar_filas_l2(Cc %*% Matrix::Diagonal(x = idf_c))
  colnames(X_char) <- voc_c
  # vocabulario para corregir consultas: palabras sin stemming, con su frecuencia
  tk_v <- tokenizar(normalizar_texto(textos))
  fv <- table(unlist(lapply(tk_v, unique), use.names = FALSE))
  list(
    ids = ids, creado = Sys.time(),
    parametros = list(min_df = min_df, k1 = k1, b = b, n_char = n_char),
    palabras = list(vocab = voc_p, idf = idf_p, X = X_tfidf),
    bm25 = list(vocab = voc_p, W = W_bm25),
    char = list(vocab = voc_c, idf = idf_c, X = X_char, n = n_char),
    corrector = list(vocab = names(fv), frecuencia = as.integer(fv),
                     marcas = unique(c(marcas_tokens))),
    diagnostico = rbind(.diagnostico_matriz(X_tfidf, "palabras (TF-IDF / BM25)", min_df),
                        .diagnostico_matriz(X_char, "n-gramas de caracteres 3-4 (TF-IDF)", min_df))
  )
}

# ---- 7. Correccion ortografica de la consulta ----------------------------
# Cada palabra de la consulta se compara con el vocabulario del corpus
# (Levenshtein). No se corrigen: numeros y medidas, palabras que ya estan en el
# vocabulario, marcas conocidas, palabras de menos de 4 letras, palabras vacias
# ni palabras comunes de una consulta de compra. Se corrige solo si la distancia
# es <= 1 (palabras de hasta 7 letras) o <= 2 (8 letras o mas), si la sugerencia
# empieza por la misma letra (los errores de digitacion rara vez cambian la
# primera) y, en empate, gana la palabra mas frecuente del corpus.
# Ejemplo que motiva el limite: con distancia 2 en palabras de 6 letras,
# "dental" se convertia en "menta".
PALABRAS_CONSULTA <- c("barato", "barata", "baratos", "baratas", "economico", "economica",
                       "precio", "precios", "oferta", "ofertas", "mejor", "grande", "pequeno")

corregir_consulta <- function(consulta, indice) {
  norm <- normalizar_texto(consulta)
  tk <- tokenizar(norm)[[1]]
  vacia <- list(original = consulta, corregida = norm, hubo_cambios = FALSE,
                cambios = data.frame(original = character(0), sugerida = character(0), distancia = integer(0)))
  if (length(tk) == 0) return(vacia)
  cv <- indice$corrector
  protegida <- grepl("[0-9]", tk) | tk %in% cv$vocab | tk %in% cv$marcas | nchar(tk) < 4 |
    tk %in% STOPWORDS_ES | tk %in% c("sin", "con", "para", "no") | tk %in% PALABRAS_CONSULTA
  cambios <- list()
  for (k in which(!protegida)) {
    d <- .lev(tk[k], cv$vocab)
    tope <- if (nchar(tk[k]) <= 7) 1 else 2
    cand <- which(d <= tope & substr(cv$vocab, 1, 1) == substr(tk[k], 1, 1))
    if (length(cand) == 0) next
    mejor <- cand[order(d[cand], -cv$frecuencia[cand])][1]
    cambios[[length(cambios) + 1]] <- data.frame(original = tk[k], sugerida = cv$vocab[mejor],
                                                 distancia = as.integer(d[mejor]))
    tk[k] <- cv$vocab[mejor]
  }
  if (length(cambios) == 0) return(vacia)
  list(original = consulta, corregida = paste(tk, collapse = " "), hubo_cambios = TRUE,
       cambios = do.call(rbind, cambios))
}

# ---- 8. Busqueda ---------------------------------------------------------
ESTRATEGIAS <- c("TF-IDF palabras (coseno)" = "palabras",
                 "BM25 palabras" = "bm25",
                 "TF-IDF n-gramas de caracteres (coseno)" = "char")

.puntajes <- function(consulta_norm, indice, estrategia) {
  N <- length(indice$ids)
  if (estrategia %in% c("palabras", "bm25")) {
    tk <- tokenizar(texto_busqueda_palabras(consulta_norm))[[1]]
    if (estrategia == "palabras") {
      q <- .dtm(list(tk), indice$palabras$vocab)
      if (Matrix::nnzero(q) == 0) return(rep(0, N))
      q <- .normalizar_filas_l2(q %*% Matrix::Diagonal(x = indice$palabras$idf))
      return(as.numeric(indice$palabras$X %*% Matrix::t(q)))
    }
    j <- unique(stats::na.omit(match(tk, indice$bm25$vocab)))
    if (length(j) == 0) return(rep(0, N))
    return(as.numeric(Matrix::rowSums(indice$bm25$W[, j, drop = FALSE])))
  }
  q <- .dtm(.char_ngramas(texto_busqueda_char(consulta_norm), indice$char$n), indice$char$vocab)
  if (Matrix::nnzero(q) == 0) return(rep(0, N))
  q <- .normalizar_filas_l2(q %*% Matrix::Diagonal(x = indice$char$idf))
  as.numeric(indice$char$X %*% Matrix::t(q))
}

# Umbral minimo de puntaje para considerar un resultado (por estrategia). Con
# n-gramas casi cualquier consulta comparte algun trigrama con algun anuncio,
# por eso necesita un umbral; en palabras y BM25 basta con puntaje > 0.
UMBRAL_MINIMO <- c(palabras = 0, bm25 = 0, char = 0.15)

# Devuelve un data.frame (posicion, id_anuncio, puntaje) con atributos:
# consulta_usada, correccion (o NULL) y mensaje (NULL si hay resultados).
# `ids` restringe la busqueda a los anuncios que dejan pasar los filtros de la app.
buscar <- function(consulta, indice, estrategia = "bm25", n = 10, corregir = TRUE, ids = NULL,
                   umbral = UMBRAL_MINIMO[[estrategia]]) {
  vacio <- data.frame(posicion = integer(0), id_anuncio = integer(0), puntaje = numeric(0))
  if (is.null(consulta) || !nzchar(trimws(consulta))) {
    attr(vacio, "mensaje") <- "Escriba una consulta."
    return(vacio)
  }
  corr <- if (corregir) corregir_consulta(consulta, indice) else NULL
  usada <- if (!is.null(corr) && corr$hubo_cambios) corr$corregida else normalizar_texto(consulta)
  s <- .puntajes(usada, indice, estrategia)
  ok <- s > umbral
  if (!is.null(ids)) ok <- ok & indice$ids %in% ids
  ix <- which(ok)
  ix <- ix[order(-s[ix], indice$ids[ix])][seq_len(min(n, length(ix)))]
  res <- if (length(ix) == 0) vacio else
    data.frame(posicion = seq_along(ix), id_anuncio = indice$ids[ix], puntaje = round(s[ix], 4))
  attr(res, "consulta_usada") <- usada
  attr(res, "correccion") <- if (!is.null(corr) && corr$hubo_cambios) corr else NULL
  if (nrow(res) == 0) attr(res, "mensaje") <- "No hay anuncios relevantes para esta consulta."
  res
}

# Precio por unidad de medida y marca del mas barato SIN mezclar medidas:
# el minimo se busca por separado entre ml, entre g y entre unidades.
marcar_mas_barato <- function(precio, cantidad_total, medida) {
  pu <- ifelse(!is.na(cantidad_total) & cantidad_total > 0, precio / cantidad_total, NA_real_)
  mas_barato <- rep(FALSE, length(pu))
  for (m in unique(stats::na.omit(medida))) {
    ix <- which(medida == m & !is.na(pu))
    if (length(ix)) mas_barato[ix[pu[ix] == min(pu[ix])]] <- TRUE
  }
  data.frame(precio_unitario = round(pu, 2), mas_barato_por_medida = mas_barato)
}

# ---- 9. Objetos precalculados --------------------------------------------
# Lee la base, extrae atributos, construye el indice y guarda:
#   objetos/indice_busqueda.rds   (lo carga la app al iniciar)
#   tablas textos_proc y atributos_texto en la base (los campos originales
#   de `anuncios` no se modifican)
# La app llama esta funcion despues de una actualizacion que agrega anuncios.
construir_objetos <- function(ruta_bd, dir_objetos = "objetos", escribir_bd = TRUE,
                              ruta_marcas = "revision/marcas_adicionales.txt") {
  con <- DBI::dbConnect(RSQLite::SQLite(), ruta_bd)
  on.exit(DBI::dbDisconnect(con), add = TRUE)
  t0 <- Sys.time()
  docs <- documentos_corpus(con)
  gaz <- construir_gazetteer_marcas(docs$marca_original, umbral = 0.2,
                                    adicionales = leer_marcas_adicionales(ruta_marcas))
  atr <- extraer_atributos(docs, gaz)
  marcas_tk <- unique(unlist(tokenizar(.norm_marca(gaz$alias))))
  indice <- construir_indice(docs$id_anuncio, docs$texto_doc, marcas_tokens = marcas_tk)
  indice$atributos <- atr[, c("id_anuncio", "marca", "cantidad_unidad", "medida",
                              "unidades", "cantidad_total", "variante")]
  indice$comercio <- docs$comercio
  # emparejamiento (solo texto y atributos; id_producto se usa despues para el estado)
  pares <- proponer_pares(pares_candidatos(indice, docs$comercio), UMBRAL_EMPAREJAMIENTO)
  pares <- estado_pares(pares, docs)
  grupos <- grupos_equivalentes(pares)
  emp <- pares[pares$propuesto | pares$fuente_estado %in% "revision manual Taller 4", ]
  emp$id_grupo <- grupos$id_grupo[match(emp$id_anuncio_a, grupos$id_anuncio)]
  emp <- data.frame(emp[, c("id_anuncio_a", "id_anuncio_b", "comercio_a", "comercio_b", "puntaje",
                            "sim_texto", "sim_variante", "propuesto", "estado", "fuente_estado", "id_grupo")],
                    metodo = METODO_EMPAREJAMIENTO, umbral = UMBRAL_EMPAREJAMIENTO)
  indice$emparejamientos <- emp
  indice$grupos_canasta <- grupos_para_canasta(emp, docs)
  # temas
  tt <- texto_temas(docs$texto_doc, atr$marca)
  lsa <- matriz_lsa(tt)
  tema <- agrupar_temas(lsa$Z, K_TEMAS)
  term <- terminos_tema(tt, tema)
  nom <- leer_nombres_temas()
  nombre <- if (!is.null(nom)) nom$nombre[match(term$tema, nom$tema)] else rep(NA_character_, nrow(term))
  nombre[is.na(nombre)] <- paste0("Tema ", term$tema[is.na(nombre)], ": ",
                                  sub("^(([^,]+,){0,2}[^,]+).*$", "\\1", term$terminos[is.na(nombre)]))
  term$nombre <- nombre
  indice$temas <- data.frame(id_anuncio = docs$id_anuncio, tema = tema,
                             nombre_tema = nombre[match(tema, term$tema)])
  indice$temas_terminos <- term
  dir.create(dir_objetos, showWarnings = FALSE, recursive = TRUE)
  saveRDS(indice, file.path(dir_objetos, "indice_busqueda.rds"))
  if (escribir_bd) {
    fecha <- format(Sys.time(), "%Y-%m-%d %H:%M:%S")
    DBI::dbWriteTable(con, "textos_proc", overwrite = TRUE, data.frame(
      id_anuncio = docs$id_anuncio, texto_documento = docs$texto_doc,
      texto_normalizado = atr$texto_norm,
      texto_busqueda = texto_busqueda_palabras(docs$texto_doc),
      n_tokens = lengths(tokenizar(atr$texto_norm)), fecha_proceso = fecha))
    DBI::dbWriteTable(con, "atributos_texto", overwrite = TRUE, data.frame(
      atr[, c("id_anuncio", "marca", "marca_fuente", "cantidad_unidad", "medida", "unidades",
              "cantidad_total", "patron", "n_medidas", "variante")],
      metodo = "reglas_v1", fecha_proceso = fecha))
    DBI::dbWriteTable(con, "emparejamientos_auto", overwrite = TRUE,
                      data.frame(emp, fecha_proceso = fecha))
    DBI::dbWriteTable(con, "grupos_tema", overwrite = TRUE,
                      data.frame(indice$temas, metodo = METODO_TEMAS, k = K_TEMAS, fecha_proceso = fecha))
  }
  list(indice = indice, atributos = atr, gazetteer = gaz, pares = pares, docs = docs,
       segundos = round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2))
}

# ---- 10. Emparejamiento automatico entre comercios -----------------------
# Entradas: solo el texto y los atributos extraidos (marca, contenido, unidades,
# variante). SKU e id_producto NO se usan; id_producto sirve solo para evaluar.
#
# Puntaje de un par = 0,5 * similitud textual (coseno sobre TF-IDF de n-gramas
# de caracteres) + 0,5 * similitud de variante (Jaccard de palabras).
# Reglas duras (todas deben cumplirse):
#   misma marca (ambas conocidas), mismo contenido total (+-2 %) y misma
#   medida, mismo numero de unidades.
# Un par se propone si cumple las reglas, supera el umbral y cada anuncio es
# el mejor candidato del otro dentro de ese comercio (mejor mutuo).

UMBRAL_EMPAREJAMIENTO <- 0.6   # se fija con la curva de F1 (scripts/f3_emparejamiento.R)
PESO_TEXTO <- 0.5
METODO_EMPAREJAMIENTO <- "char_tfidf+variante+reglas_v1"

# La variante se compara con sinonimos y stemming; "UV15", "FPS 15" y
# "proteccion solar FPS 15" describen lo mismo (factor de proteccion 15).
.tokens_variante <- function(v) {
  v <- normalizar_texto(ifelse(is.na(v), "", v), sinonimos = TRUE, stopwords = TRUE)
  v <- gsub("\\b(?:uv|fps|spf)\\s*(\\d+)\\b", "fps\\1", v, perl = TRUE)
  tk <- tokenizar(v)
  lapply(tk, function(z) {
    if (any(grepl("^fps\\d+$", z))) z <- setdiff(z, c("proteccion", "protector", "solar"))
    unique(SnowballC::wordStem(z, language = "spanish"))
  })
}

.jaccard <- function(a, b) {
  if (length(a) == 0 && length(b) == 0) return(1)
  length(intersect(a, b)) / length(union(a, b))
}

# Todos los pares de anuncios de comercios distintos con sus similitudes y reglas.
pares_candidatos <- function(indice, comercio) {
  ids <- indice$ids
  atr <- indice$atributos[match(ids, indice$atributos$id_anuncio), ]
  S <- as.matrix(Matrix::tcrossprod(indice$char$X))
  g <- which(upper.tri(S), arr.ind = TRUE)
  g <- g[comercio[g[, 1]] != comercio[g[, 2]], , drop = FALSE]
  tv <- .tokens_variante(atr$variante)
  i <- g[, 1]; j <- g[, 2]
  sim_var <- mapply(function(a, b) .jaccard(tv[[a]], tv[[b]]), i, j)
  ua <- ifelse(is.na(atr$unidades), 1, atr$unidades)
  p <- data.frame(
    id_anuncio_a = ids[i], id_anuncio_b = ids[j],
    comercio_a = comercio[i], comercio_b = comercio[j],
    sim_texto = round(S[g], 4), sim_variante = round(sim_var, 4),
    regla_marca = !is.na(atr$marca[i]) & !is.na(atr$marca[j]) & atr$marca[i] == atr$marca[j],
    regla_contenido = !is.na(atr$cantidad_total[i]) & !is.na(atr$cantidad_total[j]) &
      (atr$medida[i] == atr$medida[j]) %in% TRUE &
      abs(atr$cantidad_total[i] - atr$cantidad_total[j]) <= 0.02 * pmax(atr$cantidad_total[i], atr$cantidad_total[j]),
    regla_unidades = ua[i] == ua[j],
    stringsAsFactors = FALSE)
  p$regla_contenido[is.na(p$regla_contenido)] <- FALSE
  p$cumple_reglas <- p$regla_marca & p$regla_contenido & p$regla_unidades
  p$puntaje <- round(PESO_TEXTO * p$sim_texto + (1 - PESO_TEXTO) * p$sim_variante, 4)
  p
}

# Marca los pares propuestos: reglas + umbral + mejor mutuo por comercio.
proponer_pares <- function(p, umbral = UMBRAL_EMPAREJAMIENTO, reglas = TRUE) {
  ok <- p$puntaje >= umbral
  if (reglas) ok <- ok & p$cumple_reglas
  c_ <- p[ok, ]
  if (nrow(c_) == 0) { p$propuesto <- FALSE; return(p) }
  # mejor candidato de A en el comercio de B y de B en el comercio de A
  c_ <- c_[order(-c_$puntaje), ]
  mejor_a <- !duplicated(paste(c_$id_anuncio_a, c_$comercio_b))
  mejor_b <- !duplicated(paste(c_$id_anuncio_b, c_$comercio_a))
  elegidos <- paste(c_$id_anuncio_a, c_$id_anuncio_b)[mejor_a & mejor_b]
  p$propuesto <- paste(p$id_anuncio_a, p$id_anuncio_b) %in% elegidos
  p
}

# Pares de referencia: anuncios con la correspondencia manual del Taller 1.
# Universo de evaluacion: todos los pares entre comercios de esos anuncios.
evaluar_emparejamiento <- function(p, ref_id_producto, ids, umbrales = seq(0.3, 0.95, 0.05)) {
  ref <- setNames(ref_id_producto, ids)
  ra <- ref[as.character(p$id_anuncio_a)]; rb <- ref[as.character(p$id_anuncio_b)]
  en_ref <- !is.na(ra) & !is.na(rb)
  verdad <- (ra == rb)[en_ref]
  filas <- list()
  for (metodo in c("solo texto (coseno n-gramas)", "texto + variante + reglas")) {
    for (u in umbrales) {
      pred <- if (metodo == "solo texto (coseno n-gramas)") p$sim_texto >= u else
        proponer_pares(p, u)$propuesto
      pr <- pred[en_ref]
      tp <- sum(pr & verdad); fp <- sum(pr & !verdad); fn <- sum(!pr & verdad)
      prec <- if (tp + fp == 0) NA else tp / (tp + fp)
      rec <- tp / (tp + fn)
      f1 <- if (is.na(prec) || prec + rec == 0) NA else 2 * prec * rec / (prec + rec)
      filas[[length(filas) + 1]] <- data.frame(metodo = metodo, umbral = u, vp = tp, fp = fp, fn = fn,
                                               precision = round(100 * prec, 1), recall = round(100 * rec, 1), f1 = round(100 * f1, 1))
    }
  }
  list(curva = do.call(rbind, filas), positivos = sum(verdad), pares_universo = sum(en_ref))
}

# Grupos de anuncios equivalentes (componentes conexas de los pares propuestos).
grupos_equivalentes <- function(p) {
  e <- p[p$propuesto, c("id_anuncio_a", "id_anuncio_b")]
  ids <- unique(c(e$id_anuncio_a, e$id_anuncio_b))
  padre <- setNames(ids, ids)
  raiz <- function(x) { while (padre[[as.character(x)]] != x) x <- padre[[as.character(x)]]; x }
  for (k in seq_len(nrow(e))) {
    a <- raiz(e$id_anuncio_a[k]); b <- raiz(e$id_anuncio_b[k])
    if (a != b) padre[[as.character(max(a, b))]] <- min(a, b)
  }
  if (length(ids) == 0) return(data.frame(id_anuncio = integer(0), id_grupo = integer(0)))
  r <- vapply(ids, raiz, numeric(1))
  data.frame(id_anuncio = ids, id_grupo = as.integer(factor(r)))
}

# Hoja para revisar a mano pares FUERA de la referencia: los propuestos con
# mayor puntaje y los mas cercanos al umbral (propuestos y no propuestos que
# cumplen las reglas). No se sobrescribe si ya existe.
crear_hoja_pares <- function(p, docs, umbral = UMBRAL_EMPAREJAMIENTO, n_altos = 15, n_cerca = 25, semilla = 4242) {
  ref <- setNames(docs$ref_id_producto, docs$id_anuncio)
  fuera <- is.na(ref[as.character(p$id_anuncio_a)]) | is.na(ref[as.character(p$id_anuncio_b)])
  q <- p[fuera & p$cumple_reglas, ]
  altos <- head(q[q$propuesto, ][order(-q$puntaje[q$propuesto]), ], n_altos)
  resto <- q[!paste(q$id_anuncio_a, q$id_anuncio_b) %in% paste(altos$id_anuncio_a, altos$id_anuncio_b), ]
  cerca <- head(resto[order(abs(resto$puntaje - umbral)), ], n_cerca)
  h <- rbind(cbind(tipo = "puntaje_alto", altos), cbind(tipo = "cerca_umbral", cerca))
  # si quedan menos de 35, se completa con los pares de texto mas parecido que
  # las reglas rechazaron (miden lo que las reglas podrian estar perdiendo)
  if (nrow(h) < 35) {
    rr <- p[fuera & !p$cumple_reglas, ]
    rr <- head(rr[order(-rr$sim_texto), ], 35 - nrow(h))
    h <- rbind(h, cbind(tipo = "rechazado_por_regla", rr))
  }
  nom <- setNames(docs$texto_doc, docs$id_anuncio)
  data.frame(id_anuncio_a = h$id_anuncio_a, comercio_a = h$comercio_a, texto_a = nom[as.character(h$id_anuncio_a)],
             id_anuncio_b = h$id_anuncio_b, comercio_b = h$comercio_b, texto_b = nom[as.character(h$id_anuncio_b)],
             tipo = h$tipo, puntaje = h$puntaje, propuesto = as.integer(h$propuesto),
             mismo_producto = NA_integer_, observaciones = NA_character_)
}

# Estado de cada par: validada / rechazada segun la revision manual
# (revision/pares_revisados.csv) o la correspondencia manual del Taller 1
# (que solo se usa aqui, despues de proponer); propuesta en otro caso.
estado_pares <- function(p, docs, ruta_revision = "revision/pares_revisados.csv") {
  ref <- setNames(docs$ref_id_producto, docs$id_anuncio)
  ra <- ref[as.character(p$id_anuncio_a)]; rb <- ref[as.character(p$id_anuncio_b)]
  p$estado <- "propuesta"; p$fuente_estado <- NA_character_
  en_ref <- !is.na(ra) & !is.na(rb)
  p$estado[en_ref] <- ifelse(ra[en_ref] == rb[en_ref], "validada", "rechazada")
  p$fuente_estado[en_ref] <- "correspondencia manual Taller 1"
  if (file.exists(ruta_revision)) {
    r <- utils::read.csv(ruta_revision, encoding = "UTF-8", stringsAsFactors = FALSE)
    r <- r[!is.na(r$mismo_producto), ]
    k <- match(paste(p$id_anuncio_a, p$id_anuncio_b), paste(r$id_anuncio_a, r$id_anuncio_b))
    hay <- !is.na(k)
    p$estado[hay] <- ifelse(r$mismo_producto[k[hay]] == 1, "validada", "rechazada")
    p$fuente_estado[hay] <- "revision manual Taller 4"
  }
  p
}

# Productos nuevos para la canasta: grupos del emparejamiento con anuncios de
# los 3 comercios, con TODOS sus pares en estado "validada" y sin anuncios que
# ya esten en los productos comparables del Taller 2 (para no duplicarlos).
grupos_para_canasta <- function(emp, docs, n_comercios = 3) {
  e <- emp[emp$propuesto & !is.na(emp$id_grupo), ]
  if (nrow(e) == 0) return(data.frame(id_grupo = integer(0), nombre = character(0), id_anuncio = integer(0)))
  ref <- setNames(docs$ref_id_producto, docs$id_anuncio)
  com <- setNames(docs$comercio, docs$id_anuncio)
  filas <- lapply(split(e, e$id_grupo), function(g) {
    ids <- unique(c(g$id_anuncio_a, g$id_anuncio_b))
    if (!all(g$estado == "validada") || length(unique(com[as.character(ids)])) < n_comercios ||
        any(!is.na(ref[as.character(ids)]))) return(NULL)
    data.frame(id_grupo = g$id_grupo[1], nombre = docs$nombre_original[match(ids[1], docs$id_anuncio)],
               id_anuncio = ids)
  })
  r <- do.call(rbind, filas)
  if (is.null(r)) data.frame(id_grupo = integer(0), nombre = character(0), id_anuncio = integer(0)) else r
}

# Equivalentes de un anuncio en los otros comercios (para la app).
# Los pares rechazados en la revision manual no se muestran como equivalentes.
equivalentes <- function(id, emparejamientos) {
  e <- emparejamientos[emparejamientos$estado != "rechazada", ]
  a <- e[e$id_anuncio_a == id, ]; b <- e[e$id_anuncio_b == id, ]
  data.frame(id_anuncio = c(a$id_anuncio_b, b$id_anuncio_a),
             comercio = c(a$comercio_b, b$comercio_a),
             puntaje = c(a$puntaje, b$puntaje), estado = c(a$estado, b$estado))
}

# ---- 11. Agrupacion por temas --------------------------------------------
# LSA (SVD truncada sobre TF-IDF) + K-means sobre los vectores LSA
# normalizados (equivale a agrupar por coseno). Para que los temas describan
# el tipo de producto y no la marca, del texto se quitan la marca, las
# medidas y las palabras de envase. K se elige con la silueta media y la
# lectura de los terminos de cada grupo; el nombre de cada tema lo pone el
# analista en revision/nombres_temas.csv (columnas tema, nombre).

K_TEMAS <- 6            # se fija con scripts/f4_temas.R
DIM_LSA <- 20
METODO_TEMAS <- "lsa_tfidf+kmeans_v1"

texto_temas <- function(texto_doc, marcas) {
  t <- normalizar_texto(texto_doc, sinonimos = TRUE, stopwords = TRUE)
  tk <- tokenizar(t)
  mk <- tokenizar(.norm_marca(ifelse(is.na(marcas), "", marcas)))
  envase <- c("frasco", "tubo", "caja", "pote", "botella", "dispensador", "tarro", "envase", "und", "unidad")
  vapply(seq_along(tk), function(i) {
    z <- tk[[i]]
    z <- z[!z %in% mk[[i]] & !z %in% envase & !grepl("[0-9]", z) & nchar(z) > 1]
    paste(z, collapse = " ")
  }, character(1))
}

# Matriz LSA (anuncios x dimensiones), filas con norma 1.
matriz_lsa <- function(texto, dim = DIM_LSA, min_df = 2, semilla = 4242) {
  tk <- tokenizar(t_stemming(texto))
  voc <- .vocabulario(tk, min_df)
  C <- .dtm(tk, voc)
  X <- .normalizar_filas_l2(C %*% Matrix::Diagonal(x = .idf_suave(Matrix::colSums(C > 0), nrow(C))))
  set.seed(semilla)
  nv <- min(dim, ncol(X) - 1, nrow(X) - 1)
  X <- methods::as(X, "CsparseMatrix")
  # SVD truncada con irlba. Si irlba no esta disponible o falla (hay versiones
  # de irlba incompatibles con versiones recientes de Matrix), se usa svd() de
  # R base: la matriz es pequena (anuncios x terminos) y el resultado es el mismo.
  svd_base <- function() {
    sv <- svd(as.matrix(X), nu = nv, nv = nv); list(u = sv$u, d = sv$d[seq_len(nv)])
  }
  s <- if (nv < 0.5 * min(dim(X)) && requireNamespace("irlba", quietly = TRUE)) {
    tryCatch(irlba::irlba(X, nv = nv), error = function(e) svd_base())
  } else svd_base()
  Z <- s$u %*% diag(s$d)
  nz <- sqrt(rowSums(Z^2)); nz[nz == 0] <- 1
  list(Z = Z / nz, varianza = s$d^2 / sum(X^2), vocab = voc, terminos = ncol(X))
}

# Silueta media con distancia coseno (sin paquetes adicionales).
silueta_media <- function(Z, grupo) {
  D <- 1 - tcrossprod(Z); D[D < 0] <- 0
  s <- vapply(seq_len(nrow(Z)), function(i) {
    propio <- grupo == grupo[i]
    if (sum(propio) <= 1) return(0)
    a <- mean(D[i, propio & seq_len(nrow(Z)) != i])
    b <- min(vapply(setdiff(unique(grupo), grupo[i]), function(g) mean(D[i, grupo == g]), numeric(1)))
    (b - a) / max(a, b)
  }, numeric(1))
  mean(s)
}

agrupar_temas <- function(Z, k, semilla = 4242) {
  set.seed(semilla)
  stats::kmeans(Z, centers = k, nstart = 25, iter.max = 100)$cluster
}

# Terminos mas caracteristicos de cada tema: proporcion de anuncios del tema
# que usan la palabra menos la proporcion en todo el corpus.
terminos_tema <- function(texto, grupo, n = 8) {
  tk <- lapply(tokenizar(texto), unique)
  todos <- table(unlist(tk)) / length(tk)
  do.call(rbind, lapply(sort(unique(grupo)), function(g) {
    f <- table(unlist(tk[grupo == g])) / sum(grupo == g)
    lift <- f - todos[names(f)]
    top <- names(sort(lift, decreasing = TRUE))[seq_len(min(n, length(lift)))]
    data.frame(tema = g, anuncios = sum(grupo == g), terminos = paste(top, collapse = ", "))
  }))
}

leer_nombres_temas <- function(ruta = "revision/nombres_temas.csv") {
  if (!file.exists(ruta)) return(NULL)
  utils::read.csv(ruta, encoding = "UTF-8", stringsAsFactors = FALSE)
}