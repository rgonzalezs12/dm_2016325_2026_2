# =============================================================================
# texto.R — Taller 4, Minería de Datos
# Módulo de texto: normalización, extracción de atributos con reglas,
# corrección de consultas, vectorización (TF-IDF, BM25, n-gramas de
# caracteres), ranking, emparejamiento entre comercios y temas.
#
# La aplicación (app.R), el script de precálculo (precalcular_texto.R), el
# documento (taller_4.qmd) y las pruebas (tests/) llaman a estas funciones;
# ninguno las copia.
#
# Regla del enunciado: EAN, ean_alt, SKU, id_producto, comparable y la
# correspondencia manual NUNCA entran a estas funciones como insumo. Solo se
# usan en evaluar_emparejamiento() como referencia. Las descripciones de
# Locatel traen el EAN y el registro INVIMA escritos en el texto: se borran en
# quitar_identificadores() antes de cualquier otra cosa.
# =============================================================================
library(stringr)
library(stringi)
library(Matrix)

# -----------------------------------------------------------------------------
# 1. Normalización
# -----------------------------------------------------------------------------
# Entidades HTML frecuentes en las descripciones de VTEX (&oacute;, &nbsp;...)
decodificar_entidades <- function(x) {
  x <- str_replace_all(x, "&([AEIOUNaeioun])(acute|grave|tilde|uml|circ);", "\\1")
  x <- str_replace_all(x, "&nbsp;|&#160;", " ")
  x <- str_replace_all(x, "&amp;", "&")
  x <- str_replace_all(x, "&(lt|gt|quot|apos|#\\d+|[a-z]+);", " ")
  x
}

limpiar_html <- function(x) {
  x <- ifelse(is.na(x), "", x)
  x <- str_replace_all(x, "(?s)<(script|style)[^>]*>.*?</\\1>", " ")
  x <- str_replace_all(x, "<[^>]+>", " ")
  decodificar_entidades(x)
}

# Borra los identificadores que contienen la respuesta del emparejamiento:
# EAN escritos en la descripción, códigos de 8 a 14 dígitos y registros
# sanitarios INVIMA ("2014DM-0011209", "Registro Sanitario: ...").
quitar_identificadores <- function(x) {
  x <- str_replace_all(x, regex("\\b(ean|c[oó]digo de barras|registro sanitario|reg\\.? ?san\\.?|invima)\\s*:?\\s*[A-Z0-9-]*",
                                ignore_case = TRUE), " ")
  x <- str_replace_all(x, "\\b\\d{4}\\s?[A-Z]{1,4}\\s?-\\s?\\d{4,}\\b", " ")
  x <- str_replace_all(x, "\\b\\d{8,14}\\b", " ")
  x
}

# Sinónimos y variantes de escritura que se llevan a una sola forma. Se
# aplican igual a los anuncios y a las consultas.
SINONIMOS <- c(
  "\\banteojos?\\b"                          = "gafas",
  "\\blentes? de lectura\\b"                 = "gafas lectura",
  "\\bgafas? para lectura\\b"                = "gafas lectura",
  "\\breaders?\\b"                           = "lectura",
  "\\bpresbicia\\b"                          = "lectura",
  "\\b(pupilentes|lentillas)\\b"             = "lentes contacto",
  "\\blentes? de contacto\\b"                = "lentes contacto",
  "\\brenu ?fresh\\b"                        = "renu fresh",
  "\\bpure ?moist\\b"                        = "puremoist",
  "\\bmulti ?(solution|solucion)\\b"         = "multisolution",
  "\\bopti ?-? ?free\\b"                     = "optifree",
  "\\bao ?-? ?sept\\b"                       = "aosept",
  "\\bliquido\\b"                            = "solucion",
  "\\bmulti ?proposito\\w*"                  = "multiproposito",
  "\\b(porta ?gafas|porta ?lentes|estuches?)\\b" = "estuche",
  "\\b(blk|negr[oa]s?)\\b"                   = "negro",
  "\\b(gry|grey|gris(es)?)\\b"               = "gris",
  "\\b(brn|brown|cafes?|marron)\\b"          = "cafe",
  "\\b(tor|tortoise|carey)\\b"               = "carey",
  "\\b(red|roj[oa]s?)\\b"                    = "rojo",
  "\\b(blu|blue|azul(es)?)\\b"               = "azul",
  "\\b(pnk|pink|ros[ae]|rosad[oa]s?)\\b"     = "rosado",
  "\\b(prp|purple|morad[oa]s?|lila)\\b"      = "morado",
  "\\b(gld|gold|dorad[oa]s?)\\b"             = "dorado",
  "\\b(slv|silver|platead[oa]s?)\\b"         = "plateado",
  "\\b(clr|crystal|cristal|transparentes?)\\b" = "transparente",
  "\\b(grn|green|verdes?)\\b"                = "verde",
  "\\btop f\\b"                              = "top mujer",
  "\\btop m\\b"                              = "top hombre",
  "\\b(femenin[oa]|dama|mujeres)\\b"         = "mujer",
  "\\b(masculin[oa]|caballero|hombres)\\b"   = "hombre"
)
COLORES_GAFAS <- c("negro", "gris", "cafe", "carey", "rojo", "azul", "rosado", "morado",
             "dorado", "plateado", "transparente", "verde")
GRADUACIONES_COD <- as.character(seq(100, 400, by = 25))   # Farmatodo: 250 = +2.50

fmt_num <- function(v) sub("\\.$", "", sub("0+$", "", formatC(v, format = "f", digits = 2)))

# Convierte medidas y graduaciones a fichas únicas:
#   "1,5 L" -> "1500ml" ; "200 g" -> "200g" ; "+2.50" -> "gradp2.5" ;
#   "-3.75" -> "gradm3.75" ; "Fcox360ml" -> "fco x 360ml" ; "x 3" -> "x3"
normalizar_medidas <- function(x) {
  x <- str_replace_all(x, "([a-z])x(\\d)", "\\1 x\\2")
  # "aumento 2.00" / "aumento de 2.50" (sin signo) es graduación positiva
  x <- str_replace_all(x, "\\baumento (?:de )?(\\d{1,2}[.,]\\d{1,2})\\b", " +\\1 ")
  # graduación con signo explícito (no seguida de unidad ni %)
  x <- str_replace_all(
    x, "([+-])\\s*(\\d{1,2}(?:[.,]\\d{1,2})?)(?![\\d.,]*\\s*(?:ml|mg|g\\b|%|und|un\\b|cm|mm))",
    function(m) {
      g <- str_match(m, "([+-])\\s*(\\d{1,2}(?:[.,]\\d{1,2})?)")
      paste0(" grad", ifelse(g[, 2] == "+", "p", "m"),
             fmt_num(as.numeric(str_replace(g[, 3], ",", "."))), " ")
    })
  # Farmatodo codifica la graduación de gafas de lectura como 100..400
  es_lect <- str_detect(x, "\\blectura\\b") & !str_detect(x, "\\bgrad[pm]")
  if (any(es_lect)) {
    x[es_lect] <- str_replace(
      x[es_lect], paste0("\\b(", paste(GRADUACIONES_COD, collapse = "|"), ")\\b(?!\\s*(ml|g\\b))"),
      function(m) paste0(" gradp", fmt_num(as.numeric(m) / 100), " "))
  }
  num <- "(\\d+(?:[.,]\\d+)?)"
  conv <- function(m, patron, factor, unidad) {
    v <- as.numeric(str_replace(str_match(m, patron)[, 2], ",", "."))
    paste0(" ", fmt_num(v * factor), unidad, " ")
  }
  p <- paste0(num, "\\s*(ml|mlt|mililitros?|cc)\\b")
  x <- str_replace_all(x, p, function(m) conv(m, p, 1, "ml"))
  p <- paste0(num, "\\s*(l|lt|lts|litros?)\\b")
  x <- str_replace_all(x, p, function(m) conv(m, p, 1000, "ml"))
  p <- paste0(num, "\\s*(kg|kilos?)\\b")
  x <- str_replace_all(x, p, function(m) conv(m, p, 1000, "g"))
  p <- paste0(num, "\\s*(g|gr|grs|gramos?)\\b")
  x <- str_replace_all(x, p, function(m) conv(m, p, 1, "g"))
  x <- str_replace_all(x, "\\bx\\s*(\\d+)\\b(?![.,]\\d)", " x\\1 ")
  x
}

# Pasos de la normalización. `hasta` permite medir el efecto de cada paso
# sobre el vocabulario (sección 4.1).
PASOS_NORMALIZACION <- c("html", "identificadores", "unicode_tildes", "minusculas",
                         "medidas", "puntuacion", "sinonimos")

normalizar_texto <- function(x, hasta = "sinonimos") {
  k <- match(hasta, PASOS_NORMALIZACION)
  x <- ifelse(is.na(x), "", as.character(x))
  if (k >= 1) x <- limpiar_html(x)
  if (k >= 2) x <- quitar_identificadores(x)
  if (k >= 3) x <- stri_trans_general(stri_trans_nfkc(x), "Latin-ASCII")
  if (k >= 4) x <- str_to_lower(x)
  if (k >= 5) x <- normalizar_medidas(x)
  if (k >= 6) {
    x <- str_replace_all(x, "[^a-z0-9.+ ]", " ")
    x <- str_replace_all(x, "(?<!\\d)\\.|\\.(?!\\d)", " ")   # punto solo como decimal
    x <- str_replace_all(x, "\\+", " ")
  }
  if (k >= 7) {
    for (p in names(SINONIMOS)) x <- str_replace_all(x, p, SINONIMOS[[p]])
  }
  str_squish(x)
}

# -----------------------------------------------------------------------------
# 2. Tokenización, stopwords y raíz ligera
# -----------------------------------------------------------------------------
# Lista revisada a mano: se conservan "sin", "con" y los números, que cambian
# el producto. "para" se quita porque acompaña a casi todo ("para lectura",
# "para lentes", "para mujer") y el género queda en su propia ficha.
STOPWORDS <- c("de", "del", "la", "las", "el", "los", "y", "o", "e", "en", "a", "al",
               "un", "una", "uno", "por", "para", "su", "sus", "que", "se", "es", "lo",
               "le", "mas", "the", "of", "and", "caja", "frasco", "fco", "und", "un",
               "unds", "unidad", "unidades", "x", "oferta", "pague", "lleve", "gratis",
               "pack", "kit", "presentacion")

# Quita plurales sin tocar marcas ni fichas de medida:
#   "soluciones" -> "solucion", "lentes" -> "lente", "gafas" -> "gafa"
raiz_ligera <- function(tok, protegidas = character()) {
  ok <- nchar(tok) >= 5 & str_detect(tok, "^[a-z]+$") & !(tok %in% protegidas)
  t <- tok[ok]
  t <- ifelse(str_detect(t, "ones$"), str_replace(t, "ones$", "on"),
              ifelse(str_detect(t, "[^s]s$"), str_replace(t, "s$", ""), t))
  tok[ok] <- t
  tok
}

tokenizar <- function(x, stopwords = TRUE, raiz = TRUE, protegidas = character(),
                      ya_normalizado = FALSE) {
  if (!ya_normalizado) x <- normalizar_texto(x)
  lapply(str_split(x, "\\s+"), function(t) {
    t <- t[nzchar(t)]
    if (stopwords) t <- t[!(t %in% STOPWORDS)]
    if (raiz) t <- raiz_ligera(t, protegidas)
    # "300ml" también aporta "300", para quien escribe el tamaño sin unidad
    med <- t[str_detect(t, "^\\d+(\\.\\d+)?(ml|g)$")]
    c(t, str_remove(med, "(ml|g)$"))
  })
}

# Bigramas de palabras ("pure moist" -> "puremoist" ya es sinónimo; sirven
# para "1 day", "air optix", "zoom to go")
con_bigramas <- function(tokens) {
  lapply(tokens, function(t) {
    if (length(t) < 2) return(t)
    c(t, paste(head(t, -1), tail(t, -1), sep = "_"))
  })
}

# -----------------------------------------------------------------------------
# 3. Gazetteer de marcas (construido con el corpus) y Levenshtein
# -----------------------------------------------------------------------------
# Distancia de Levenshtein normalizada por la longitud mayor (0 = iguales)
lev_norm <- function(a, b) {
  d <- adist(a, b)
  d / pmax(outer(nchar(a), nchar(b), pmax), 1)
}

UMBRAL_MARCA <- 0.20   # ej.: "fostergran" ~ "fostergrant" (0,09); "renu" vs "reno" (0,25) no

# marcas: marca publicada por los sitios (marca_original) de los anuncios.
# Devuelve una tabla variante -> marca canónica. Dos variantes se unen si
# su distancia normalizada (sin espacios) es <= UMBRAL_MARCA.
construir_gazetteer <- function(marcas, umbral = UMBRAL_MARCA) {
  v <- normalizar_texto(marcas)
  v <- v[nzchar(v) & !(v %in% c("na", "n a", "generico", "sin marca"))]
  frec <- sort(table(v), decreasing = TRUE)
  var <- names(frec)
  compacta <- str_replace_all(var, " ", "")
  d <- lev_norm(compacta, compacta)
  grupo <- seq_along(var)
  for (i in seq_along(var)) {                    # unión simple: la más frecuente manda
    j <- which(d[i, ] <= umbral & seq_along(var) < i)
    if (length(j) > 0) grupo[i] <- grupo[min(j)]
  }
  # Una variante que empieza con otra marca más corta es una línea de esa
  # marca: "renu fresh" -> "renu", "acuvue oasys" -> "acuvue",
  # "multisolution plus" -> "multisolution"
  for (i in seq_along(var)) {
    pref <- which(startsWith(var[i], paste0(var, " ")) & nchar(var) >= 4)
    if (length(pref) > 0) grupo[i] <- grupo[pref[which.min(nchar(var[pref]))]]
  }
  grupo <- grupo[grupo]
  data.frame(variante = var, marca = var[grupo], frecuencia = as.integer(frec),
             distancia = d[cbind(seq_along(var), grupo)], stringsAsFactors = FALSE)
}

# Busca la marca primero en el nombre (variante más larga que aparezca, con
# tolerancia de 1 edición si tiene 8 letras o más) y, si no aparece, usa la
# marca publicada por el sitio llevada a su forma canónica.
extraer_marca <- function(nombre_norm, marca_original, gaz, con_fuente = FALSE) {
  var <- gaz$variante[order(-nchar(gaz$variante))]
  can <- setNames(gaz$marca, gaz$variante)
  out <- rep(NA_character_, length(nombre_norm))
  # la variante que aparece primero en el nombre (a igual posición, la más
  # larga): "multi solution 1 ... tecnoquimicas" -> multisolution
  pos <- rep(Inf, length(nombre_norm))
  for (v in var) {
    p <- str_locate(nombre_norm, paste0("\\b", str_replace_all(v, " ", " ?"), "\\b"))[, 1]
    mejor <- !is.na(p) & p < pos
    out[mejor] <- can[[v]]; pos[mejor] <- p[mejor]
  }
  for (v in var[nchar(var) >= 8]) {
    sel <- is.na(out)
    if (!any(sel)) break
    hit <- agrepl(v, nombre_norm[sel], max.distance = list(all = 1), fixed = TRUE)
    out[which(sel)[hit]] <- can[[v]]
  }
  mo <- normalizar_texto(marca_original)
  fallback <- unname(can[mo])
  # marca publicada que no está en el gazetteer: la más cercana bajo el umbral
  faltan <- is.na(out) & is.na(fallback) & nzchar(mo)
  if (any(faltan)) {
    d <- lev_norm(str_replace_all(mo[faltan], " ", ""), str_replace_all(gaz$variante, " ", ""))
    j <- apply(d, 1, which.min)
    fallback[faltan] <- ifelse(d[cbind(seq_along(j), j)] <= UMBRAL_MARCA, gaz$marca[j], NA)
  }
  marca <- ifelse(is.na(out), fallback, out)
  if (!con_fuente) return(marca)
  data.frame(marca = marca, marca_en_nombre = !is.na(out), stringsAsFactors = FALSE)
}

# -----------------------------------------------------------------------------
# 4. Contenido, unidades y variante
# -----------------------------------------------------------------------------
# Trabaja sobre texto normalizado (fichas "360ml", "200g", "x3").
#   contenido: total del empaque (mL, g o und)
#   contenido_unitario: de cada unidad del paquete
#   n_unidades: unidades en paquetes múltiples
extraer_medidas <- function(x_norm) {
  med <- str_match(x_norm, "\\b(\\d+(?:\\.\\d+)?)(ml|g)\\b")
  valor <- as.numeric(med[, 2]); unidad <- ifelse(is.na(med[, 3]), NA, ifelse(med[, 3] == "ml", "mL", "g"))
  # Promociones: cuenta lo que el cliente se lleva.
  #   "pague 300ml lleve 360ml" -> 360 ; "120ml gratis 30ml" -> 150
  lleve <- as.numeric(str_match(x_norm, "\\blleve:? ?(\\d+(?:\\.\\d+)?)(?:ml|g)\\b")[, 2])
  valor <- ifelse(!is.na(lleve), lleve, valor)
  gratis <- as.numeric(str_match(x_norm, "\\bgratis (\\d+(?:\\.\\d+)?)(?:ml|g)\\b")[, 2])
  valor <- ifelse(!is.na(gratis) & !is.na(valor), valor + gratis, valor)
  n <- rep(NA_integer_, length(x_norm))
  pats <- c(
    "\\bpack (?:de )?x?(\\d+)\\b",                                  # pack x 3
    "\\b(\\d+) (?:unidades|und|uds|un) de \\d",                      # 2 unidades de 400 g
    "\\bx(\\d+) (?:und|unds|un|uds|unidades|lentes|tabletas|sobres|frascos)\\b",  # caja x 30 und
    "\\blleve (\\d+)\\b",                                           # pague 1 lleve 2
    "\\bcaja x(\\d+)\\b(?! ?(ml|g)\\b)"
  )
  for (p in pats) {
    m <- as.integer(str_match(x_norm, p)[, 2])
    n <- ifelse(is.na(n), m, n)
  }
  n_out <- ifelse(is.na(n) | n < 1 | n > 200, 1L, n)
  data.frame(
    contenido_unitario = ifelse(is.na(valor), NA_real_, valor),
    n_unidades = as.integer(n_out),
    contenido = ifelse(is.na(valor), as.numeric(n_out), valor * n_out),
    unidad = ifelse(is.na(unidad), "und", unidad),
    stringsAsFactors = FALSE
  )
}

extraer_graduacion_texto <- function(x_norm) {
  g <- str_match(x_norm, "\\bgrad([pm])(\\d+(?:\\.\\d+)?)\\b")
  v <- as.numeric(g[, 3])
  ifelse(is.na(v), NA_real_, ifelse(g[, 2] == "m", -v, v))
}

extraer_color <- function(x_norm) {
  vapply(str_split(x_norm, " "), function(t) {
    c <- unique(t[t %in% COLORES_GAFAS])
    if (length(c) == 0) NA_character_ else paste(sort(c), collapse = "/")
  }, character(1))
}

extraer_genero <- function(x_norm) {
  ifelse(str_detect(x_norm, "\\bmujer\\b"), "mujer",
         ifelse(str_detect(x_norm, "\\bhombre\\b"), "hombre",
                ifelse(str_detect(x_norm, "\\bunisex\\b"), "unisex", NA_character_)))
}

# Palabras de categoría que no distinguen productos (además de las que
# aparecen en más del 8 % de los anuncios, que se agregan en el precálculo)
GENERICAS <- c("gafas", "gafa", "lectura", "lentes", "lente", "contacto", "solucion",
               "multiproposito", "desinfectante", "limpiadora", "limpiador", "unidad",
               "caja", "frasco", "sistema", "cuidado", "blandos", "vision")

# "Modelo" del producto: el nombre sin marca, graduación, medidas, colores,
# género, stopwords ni palabras genéricas. "Gafas Foster Grant Ken Gun 250"
# -> "ken gun"; "GAFAS LECTURA +3.00 BASIC UNIDAD" -> "basic".
modelo_residual <- function(x_norm, gaz, genericas = GENERICAS) {
  marca_tok <- unique(unlist(str_split(gaz$variante, " ")))
  quitar <- c(marca_tok, genericas, STOPWORDS, COLORES_GAFAS, "mujer", "hombre", "unisex")
  vapply(str_split(x_norm, " "), function(t) {
    t <- t[nzchar(t) & !(t %in% quitar) &
             !str_detect(t, "^grad[pm]|^\\d+(\\.\\d+)?(ml|g)?$|^x\\d+$")]
    paste(t, collapse = " ")
  }, character(1))
}

# corpus: data.frame con nombre, marca_original (y opcionalmente presentacion)
extraer_atributos <- function(corpus, gaz, genericas = GENERICAS) {
  base <- paste(corpus$nombre, ifelse(is.na(corpus$presentacion), "", corpus$presentacion))
  xn <- normalizar_texto(base)
  mar <- extraer_marca(xn, corpus$marca_original, gaz, con_fuente = TRUE)
  med <- extraer_medidas(xn)
  grad <- extraer_graduacion_texto(xn)
  color <- extraer_color(xn)
  genero <- extraer_genero(xn)
  variante <- mapply(function(g, c, s) {
    p <- c(if (!is.na(g)) sprintf("%+.2f", g), if (!is.na(c)) c, if (!is.na(s)) s)
    if (length(p) == 0) NA_character_ else paste(p, collapse = " · ")
  }, grad, color, genero, USE.NAMES = FALSE)
  data.frame(
    doc_id = corpus$doc_id,
    marca = mar$marca, marca_en_nombre = mar$marca_en_nombre,
    modelo = modelo_residual(xn, gaz, genericas),
    contenido = med$contenido, unidad = med$unidad, n_unidades = med$n_unidades,
    contenido_unitario = med$contenido_unitario,
    graduacion = grad, color = color, genero = genero, variante = variante,
    stringsAsFactors = FALSE
  )
}

# -----------------------------------------------------------------------------
# 5. Vocabulario y corrección de la consulta
# -----------------------------------------------------------------------------
vocabulario <- function(tokens) {
  f <- table(unlist(tokens))
  data.frame(termino = names(f), frecuencia = as.integer(f), stringsAsFactors = FALSE)
}

# Corrige cada palabra de la consulta que no esté en el vocabulario del corpus.
# No se corrigen: números ni fichas con dígitos (360ml, gradp2.5), palabras de
# menos de 4 letras, palabras del vocabulario ni marcas del gazetteer.
# Candidatos: distancia de edición <= 1 (palabras de 4-5 letras) o <= 2 (6+);
# se escoge la menor distancia y, a igual distancia, la más frecuente.
corregir_consulta <- function(consulta, vocab, marcas = character()) {
  xn <- normalizar_texto(consulta)
  pal <- str_split(xn, " ")[[1]]
  pal <- pal[nzchar(pal)]
  validas <- c(vocab$termino, unlist(str_split(marcas, " ")), STOPWORDS)
  terminos <- vocab$termino[str_detect(vocab$termino, "^[a-z]+$")]
  frec <- vocab$frecuencia[match(terminos, vocab$termino)]
  cambios <- list()
  nueva <- vapply(pal, function(p) {
    if (str_detect(p, "\\d") || nchar(p) < 4 || p %in% validas) return(p)
    if (raiz_ligera(p) %in% validas) return(p)
    maxd <- if (nchar(p) <= 5) 1 else 2
    d <- as.vector(adist(p, terminos))
    ok <- which(d <= maxd)
    if (length(ok) == 0) return(p)
    mejor <- ok[order(d[ok], -frec[ok])][1]
    cambios[[length(cambios) + 1]] <<- c(original = p, corregida = terminos[mejor])
    terminos[mejor]
  }, character(1), USE.NAMES = FALSE)
  corregida <- paste(nueva, collapse = " ")
  list(original = consulta, normalizada = xn,
       corregida = corregida, visible = texto_visible(corregida),
       cambio = length(cambios) > 0,
       cambios = if (length(cambios)) do.call(rbind, cambios) else NULL)
}

# Fichas internas en forma legible: "gradp2.5" -> "+2.50", "355ml" -> "355 ml"
texto_visible <- function(x) {
  x <- str_replace_all(x, "\\bgrad([pm])(\\d+(?:\\.\\d+)?)\\b", function(m) {
    g <- str_match(m, "grad([pm])(.+)")
    sprintf("%s%.2f", ifelse(g[, 2] == "p", "+", "-"), as.numeric(g[, 3]))
  })
  str_replace_all(x, "\\b(\\d+(?:\\.\\d+)?)(ml|g)\\b", "\\1 \\2")
}

# -----------------------------------------------------------------------------
# 6. Matrices dispersas: conteos, TF-IDF, BM25 y n-gramas de caracteres
# -----------------------------------------------------------------------------
matriz_conteos <- function(tokens, terminos) {
  i <- rep(seq_along(tokens), lengths(tokens))
  j <- match(unlist(tokens), terminos)
  ok <- !is.na(j)
  sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(tokens), length(terminos)),
               dimnames = list(NULL, terminos))
}

normalizar_filas <- function(M) {
  n <- sqrt(rowSums(M^2)); n[n == 0] <- 1
  Diagonal(x = 1 / n) %*% M
}

# Ajusta un modelo TF-IDF: vocabulario filtrado por frecuencia de documento.
# tf = 1 + log(conteo) (sublineal), idf = log((1 + N) / (1 + df)) + 1.
ajustar_tfidf <- function(tokens, min_df = 2, max_df_prop = 0.5) {
  voc <- unique(unlist(tokens))
  C <- matriz_conteos(tokens, voc)
  df <- colSums(C > 0)
  N <- nrow(C)
  keep <- df >= min_df & df / N <= max_df_prop
  terminos <- voc[keep]
  C <- C[, keep, drop = FALSE]
  idf <- log((1 + N) / (1 + df[keep])) + 1
  list(terminos = terminos, idf = idf, N = N, min_df = min_df, max_df_prop = max_df_prop,
       conteos = C, X = transformar_tfidf_conteos(C, idf))
}

transformar_tfidf_conteos <- function(C, idf) {
  C@x <- 1 + log(C@x)
  normalizar_filas(C %*% Diagonal(x = idf))
}

transformar_tfidf <- function(modelo, tokens) {
  transformar_tfidf_conteos(matriz_conteos(tokens, modelo$terminos), modelo$idf)
}

# BM25 (Okapi) sobre los mismos conteos del modelo TF-IDF
ajustar_bm25 <- function(conteos, k1 = 1.2, b = 0.75) {
  N <- nrow(conteos)
  df <- colSums(conteos > 0)
  idf <- log(1 + (N - df + 0.5) / (df + 0.5))
  dl <- rowSums(conteos); avgdl <- mean(dl)
  W <- as(conteos, "TsparseMatrix")
  tf <- W@x
  norm <- k1 * (1 - b + b * dl[W@i + 1] / avgdl)
  W@x <- tf * (k1 + 1) / (tf + norm) * idf[W@j + 1]
  list(W = as(W, "CsparseMatrix"), idf = idf, k1 = k1, b = b, avgdl = avgdl)
}

# n-gramas de caracteres (3 a 5) dentro de cada palabra, con bordes "_"
ngramas_caracteres <- function(x_norm, n = 3:5) {
  lapply(str_split(x_norm, " "), function(pal) {
    pal <- pal[nzchar(pal) & !(pal %in% STOPWORDS)]
    unlist(lapply(paste0("_", pal, "_"), function(w) {
      unlist(lapply(n, function(k) if (nchar(w) >= k) substring(w, 1:(nchar(w) - k + 1), k:nchar(w))))
    }))
  })
}

# -----------------------------------------------------------------------------
# 7. Ranking
# -----------------------------------------------------------------------------
ESTRATEGIAS <- c("TF-IDF (coseno)" = "tfidf", "BM25" = "bm25",
                 "Híbrida (BM25 + atributos)" = "hibrida")

tokens_consulta <- function(texto_norm, protegidas) {
  con_bigramas(tokenizar(texto_norm, protegidas = protegidas, ya_normalizado = TRUE))
}

# modelo: lista guardada por precalcular_texto.R (tfidf, bm25, atributos, gaz)
# Devuelve data.frame(doc, puntaje) ordenado; solo documentos con puntaje > 0.
buscar <- function(modelo, consulta_norm, estrategia = "bm25", n = 10, docs = NULL) {
  tok <- tokens_consulta(consulta_norm, modelo$protegidas)
  q <- matriz_conteos(tok, modelo$tfidf$terminos)
  if (sum(q) == 0) return(data.frame(doc = integer(), puntaje = numeric()))
  s <- switch(
    estrategia,
    tfidf = {
      qv <- transformar_tfidf(modelo$tfidf, tok)
      as.vector(modelo$tfidf$X %*% t(qv))
    },
    bm25 = as.vector(modelo$bm25$W %*% (t(q) > 0)),
    hibrida = puntaje_hibrido(modelo, consulta_norm, as.vector(modelo$bm25$W %*% (t(q) > 0)))
  )
  if (!is.null(docs)) s[!(seq_along(s) %in% docs)] <- 0
  ord <- order(-s)
  ord <- ord[s[ord] > 0]
  head(data.frame(doc = ord, puntaje = round(s[ord], 4)), n)
}

# BM25 normalizado a [0, 1] + bonificaciones cuando la consulta pide un
# atributo y el anuncio lo tiene (marca, graduación, contenido) y penalización
# cuando lo contradice. Los pesos se fijaron antes de evaluar (ver documento).
PESOS_HIBRIDA <- c(texto = 1, marca = 0.4, graduacion = 0.5, contenido = 0.4)

puntaje_hibrido <- function(modelo, consulta_norm, s_bm25) {
  if (max(s_bm25) <= 0) return(s_bm25)
  s <- s_bm25 / max(s_bm25)
  a <- modelo$atributos
  w <- PESOS_HIBRIDA
  mq <- extraer_marca(consulta_norm, NA, modelo$gaz)
  gq <- extraer_graduacion_texto(consulta_norm)
  cq <- str_match(consulta_norm, "\\b(\\d+(?:\\.\\d+)?)(ml|g)\\b")
  if (is.na(cq[1, 2])) {                       # tamaño sin unidad: "renu 355"
    num <- str_match(consulta_norm, "(?<![a-z.])\\b(\\d{2,4})\\b(?!\\.)")[1, 2]
    if (!is.na(num) && as.numeric(num) >= 15) cq <- matrix(c(NA, num, "cualquiera"), 1)
  }
  bonus <- rep(0, length(s))
  if (!is.na(mq)) bonus <- bonus + w["marca"] * ifelse(!is.na(a$marca) & a$marca == mq, 1, -0.5)
  if (!is.na(gq)) bonus <- bonus + w["graduacion"] * ifelse(!is.na(a$graduacion) & abs(a$graduacion - gq) < 1e-6, 1, -0.5)
  if (!is.na(cq[1, 2])) {
    v <- as.numeric(cq[1, 2])
    u <- switch(cq[1, 3], ml = "mL", g = "g", c("mL", "g"))
    hit <- a$unidad %in% u & !is.na(a$contenido_unitario) & abs(a$contenido_unitario - v) / v < 0.02
    bonus <- bonus + w["contenido"] * ifelse(hit, 1, -0.5)
  }
  ifelse(s > 0, w["texto"] * s + bonus, 0)
}

# -----------------------------------------------------------------------------
# 8. Emparejamiento entre comercios
# -----------------------------------------------------------------------------
# Reglas de "misma presentación" sobre los atributos extraídos. Devuelve un
# vector lógico para los pares (i, j) y el motivo del primer rechazo.
reglas_presentacion <- function(a, i, j) {
  ai <- a[i, ]; aj <- a[j, ]
  igual <- function(x, y) !is.na(x) & !is.na(y) & x == y
  # Marca: se exige igualdad cuando ambas marcas están escritas en el nombre o
  # ambas vienen del campo del sitio. Si una viene solo del campo del sitio
  # (Colsubsidio publica el distribuidor: EURO VISION, TECNOQUIMICAS, N/A), no
  # se rechaza por marca y decide el resto de reglas y la similitud del modelo.
  fuente_distinta <- ai$marca_en_nombre != aj$marca_en_nombre
  marca_mal <- ifelse(fuente_distinta, FALSE,
                      !igual(ai$marca, aj$marca))
  motivo <- ifelse(marca_mal, "marca",
            ifelse(ai$unidad != aj$unidad |
                     abs(ai$contenido - aj$contenido) / pmax(ai$contenido, aj$contenido) > 0.02, "contenido",
            ifelse(ai$n_unidades != aj$n_unidades, "n_unidades",
            ifelse((!is.na(ai$graduacion) | !is.na(aj$graduacion)) &
                     !(igual(ai$graduacion, aj$graduacion)), "graduacion",
            ifelse(!is.na(ai$color) & !is.na(aj$color) & ai$color != aj$color, "color",
            ifelse(!is.na(ai$genero) & !is.na(aj$genero) & ai$genero != aj$genero, "genero",
                   NA_character_))))))
  list(ok = is.na(motivo), motivo = motivo)
}

# S: similitud textual (dispersa, docs x docs); a: atributos con columna
# comercio. Para cada par de comercios se asigna uno a uno, de mayor a menor
# puntaje, entre los pares que cumplen las reglas y superan el umbral.
emparejar <- function(S, a, umbral = 0.5) {
  T <- as(S, "TsparseMatrix")
  p <- data.frame(i = T@i + 1, j = T@j + 1, puntaje = T@x)
  p <- p[p$i < p$j & a$comercio[p$i] != a$comercio[p$j], ]
  r <- reglas_presentacion(a, p$i, p$j)
  p$cumple_reglas <- r$ok
  p$motivo_rechazo <- r$motivo
  cand <- p[p$cumple_reglas & p$puntaje >= umbral, ]
  cand <- cand[order(-cand$puntaje), ]
  usados <- new.env()
  elegido <- logical(nrow(cand))
  for (k in seq_len(nrow(cand))) {
    ki <- paste(cand$i[k], a$comercio[cand$j[k]]); kj <- paste(cand$j[k], a$comercio[cand$i[k]])
    if (is.null(usados[[ki]]) && is.null(usados[[kj]])) {
      elegido[k] <- TRUE; usados[[ki]] <- TRUE; usados[[kj]] <- TRUE
    }
  }
  list(propuestos = cand[elegido, ], candidatos = p)
}

# Referencia: pares (i, j) de comercios distintos que comparten un código.
# Solo para evaluar; nunca entra al método.
evaluar_emparejamiento <- function(propuestos, referencia) {
  clave <- function(i, j) paste(pmin(i, j), pmax(i, j))
  pr <- unique(clave(propuestos$i, propuestos$j))
  rf <- unique(clave(referencia$i, referencia$j))
  vp <- length(intersect(pr, rf))
  precision <- if (length(pr)) vp / length(pr) else NA
  recall <- if (length(rf)) vp / length(rf) else NA
  data.frame(propuestos = length(pr), referencia = length(rf), vp = vp,
             precision = precision, recall = recall,
             f1 = if (isTRUE(precision + recall > 0)) 2 * precision * recall / (precision + recall) else 0)
}

# -----------------------------------------------------------------------------
# 9. Métricas del buscador
# -----------------------------------------------------------------------------
# marcas: data.frame(consulta, estrategia, posicion, relevante)
metricas_buscador <- function(marcas, k = 5) {
  # filas sin posición = la consulta no devolvió resultados (se reportan aparte)
  m <- marcas[!is.na(marcas$posicion) & marcas$posicion <= k, ]
  por <- split(m, list(m$consulta, m$estrategia), drop = TRUE)
  res <- do.call(rbind, lapply(por, function(d) {
    d <- d[order(d$posicion), ]
    primero <- which(d$relevante == 1)[1]
    data.frame(consulta = d$consulta[1], estrategia = d$estrategia[1],
               precision_k = sum(d$relevante) / k,
               rr = if (is.na(primero)) 0 else 1 / d$posicion[primero])
  }))
  rownames(res) <- NULL
  res
}
