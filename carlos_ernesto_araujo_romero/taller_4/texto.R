# =============================================================================
# texto.R
# Módulo de minería de texto del Taller 4.
#
# Contiene, sin duplicar código, las funciones que usan la aplicación y el
# documento reproducible:
#   * limpieza de HTML y normalización Unicode/tildes,
#   * tokenización, stopwords revisadas y n-gramas,
#   * extracción de atributos con expresiones regulares y gazetteer de marcas,
#   * corrección ortográfica de consultas por distancia de edición,
#   * representaciones dispersas (TF-IDF de palabras, TF-IDF de caracteres y
#     BM25), ranking y búsqueda,
#   * emparejamiento automático entre comercios,
#   * agrupación temática con k-means esférico.
#
# Convenciones:
#   * los textos originales nunca se modifican; las versiones procesadas se
#     guardan en las tablas documentos_texto y atributos_texto,
#   * los números y las unidades se conservan porque definen la presentación,
#   * las palabras vacías se revisan a mano: "sin", "con", "bajo" y "para"
#     cambian el producto y por eso no se eliminan.
# =============================================================================

suppressPackageStartupMessages({
  library(Matrix)
})

# Lista de palabras vacías revisada para confitería. No incluye "sin", "con",
# "bajo" ni "para": "sin azúcar", "con leche", "bajo en azúcar" y "para bebé"
# cambian el producto. Tampoco incluye unidades ni números.
PALABRAS_VACIAS <- c(
  "de", "del", "la", "el", "los", "las", "un", "una", "unos", "unas",
  "y", "o", "u", "e", "en", "por", "al", "a", "su", "sus", "que", "es",
  "son", "the", "and", "with", "of", "for", "x"
)

UNIDADES_TEXTO <- c(
  "g", "gr", "grs", "gramo", "gramos", "kg", "kilo", "kilos", "kilogramo",
  "kilogramos", "ml", "cc", "mililitro", "mililitros", "l", "lt", "litro",
  "litros", "und", "unds", "un", "unidad", "unidades", "uds", "u"
)

# -----------------------------------------------------------------------------
# Limpieza y normalización
# -----------------------------------------------------------------------------

decodificar_entidades <- function(x) {
  x <- gsub("&nbsp;|&#160;", " ", x, fixed = FALSE, ignore.case = TRUE)
  x <- gsub("&amp;", "&", x, fixed = TRUE)
  x <- gsub("&quot;", "\"", x, fixed = TRUE)
  x <- gsub("&apos;|&#39;", "'", x, fixed = TRUE)
  x <- gsub("&lt;", "<", x, fixed = TRUE)
  x <- gsub("&gt;", ">", x, fixed = TRUE)
  x <- gsub("&ndash;", "-", x, fixed = TRUE)
  x <- gsub("&mdash;", "-", x, fixed = TRUE)
  x <- gsub("&hellip;", "...", x, fixed = TRUE)

  convertir <- function(texto) {
    posiciones <- gregexpr("&#([0-9]+);", texto, perl = TRUE)[[1]]
    if (posiciones[1] == -1) return(texto)
    largos <- attr(posiciones, "match.length")
    valores <- regmatches(texto, list(posiciones))
    codigos <- as.integer(sub("^&#|;$", "", valores[[1]]))
    reemplazos <- vapply(codigos, function(codigo) {
      if (is.na(codigo) || codigo < 1 || codigo > 1114111) "" else intToUtf8(codigo)
    }, character(1))
    regmatches(texto, list(posiciones)) <- reemplazos
    texto
  }
  vapply(x, convertir, character(1), USE.NAMES = FALSE)
}

# Elimina etiquetas y entidades HTML. No inventa contenido: solo descarta
# marcado. Los textos originales permanecen intactos en la base.
limpiar_html <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- gsub("<script[^>]*>.*?</script>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<style[^>]*>.*?</style>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<!--.*?-->", " ", x, perl = TRUE)
  x <- gsub("<br\\s*/?>|</p>|</div>|</li>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<[^>]+>", " ", x, perl = TRUE)
  x <- decodificar_entidades(x)
  x <- gsub("[[:cntrl:]]", " ", x)
  x <- gsub("[[:space:]]+", " ", x)
  trimws(x)
}

# Normalización canónica: Unicode a ASCII, minúsculas, puntuación a espacios.
# Conserva dígitos, separadores decimales y el signo %, que hacen parte de la
# presentación ("1,5 L", "60 % cacao").
normalizar_texto <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- limpiar_html(x)
  x <- iconv(x, from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")
  x <- tolower(x)
  x <- gsub("(?<=\\d)\\.(?=\\d{3}\\b)", "", x, perl = TRUE)  # 1.000 -> 1000
  x <- gsub("(?<=\\d),(?=\\d)", ".", x, perl = TRUE)        # 1,5 -> 1.5
  x <- gsub("[^a-z0-9%.,]+", " ", x)
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

# Normalización de una consulta: misma cadena canónica que los documentos.
normalizar_consulta <- function(x) normalizar_texto(x)

# -----------------------------------------------------------------------------
# Tokenización
# -----------------------------------------------------------------------------

normalizar_unidad_token <- function(token) {
  token <- ifelse(token %in% c("gr", "grs", "gramo", "gramos"), "g", token)
  token <- ifelse(token %in% c("kg", "kilo", "kilos", "kilogramo", "kilogramos"), "kg", token)
  token <- ifelse(token %in% c("cc", "mililitro", "mililitros"), "ml", token)
  token <- ifelse(token %in% c("lt", "litro", "litros"), "l", token)
  token <- ifelse(token %in% c("und", "unds", "un", "unidades", "uds", "u"), "unidad", token)
  token
}

# Tokeniza palabras y números. Los n-gramas se construyen después de quitar
# palabras vacías, de modo que "chocolate de mesa" produce "chocolate mesa".
tokenizar <- function(textos, ngramas = c(1, 2), stopwords = PALABRAS_VACIAS) {
  if (length(textos) == 0) return(list())
  lapply(textos, function(texto) {
    texto <- normalizar_texto(texto)
    if (!nzchar(texto)) return(character())
    tokens <- regmatches(texto, gregexpr("[a-z]+|[0-9]+(?:\\.[0-9]+)?", texto, perl = TRUE))[[1]]
    if (length(tokens) == 0) return(character())
    tokens <- normalizar_unidad_token(tokens)
    tokens <- tokens[!tokens %in% stopwords]
    if (length(tokens) == 0) return(character())
    salida <- tokens
    if (2 %in% ngramas && length(tokens) >= 2) {
      bigramas <- paste(tokens[-length(tokens)], tokens[-1], sep = "_")
      salida <- c(salida, bigramas)
    }
    salida
  })
}

# -----------------------------------------------------------------------------
# Extracción de atributos con reglas
# -----------------------------------------------------------------------------

# Convierte una cantidad con unidad a gramos o mililitros.
convertir_unidad <- function(valor, unidad) {
  valor <- suppressWarnings(as.numeric(gsub(",", ".", valor)))
  if (is.na(valor)) return(list(valor = NA_real_, unidad = NA_character_))
  unidad <- tolower(unidad)
  if (unidad %in% c("kg", "kilo", "kilos", "kilogramo", "kilogramos")) {
    return(list(valor = valor * 1000, unidad = "g"))
  }
  if (unidad %in% c("gr", "grs", "gramo", "gramos", "g")) {
    return(list(valor = valor, unidad = "g"))
  }
  if (unidad %in% c("lt", "l", "litro", "litros")) {
    return(list(valor = valor * 1000, unidad = "ml"))
  }
  if (unidad %in% c("ml", "cc", "mililitro", "mililitros")) {
    return(list(valor = valor, unidad = "ml"))
  }
  list(valor = NA_real_, unidad = NA_character_)
}

# Extrae contenido total, unidad y número de unidades de un texto.
# Reglas, en orden:
#   1. "12x80g" y "3 uds x 200 g"        -> 960 g / 600 g, 12 / 3 unidades
#   2. "500 g x 4 uds"                   -> 2000 g, 4 unidades
#   3. "pack x 3 de 200 g"               -> 600 g, 3 unidades
#   4. "2 unidades de 400 g"             -> 800 g, 2 unidades
#   5. "x 30 tabletas" o "caja x 30"     -> 30 unidades
#   6. última cantidad con unidad         -> contenido total
extraer_contenido <- function(texto) {
  vacio <- list(total = NA_real_, valor = NA_real_, unidad = NA_character_,
                unidades = NA_integer_, origen = NA_character_)
  t <- normalizar_texto(texto)
  if (!nzchar(t)) return(vacio)
  # "x100g" y "x70g" son presentaciones frecuentes; se separa la x para que
  # la cantidad tenga límites de palabra.
  t <- gsub("(?<![0-9])x(?=[0-9])", " x ", t, perl = TRUE)
  t <- gsub("(?<=[a-z])x(?=[0-9])", " x ", t, perl = TRUE)
  t <- gsub("(?<=[a-z])(?=[0-9])", " ", t, perl = TRUE)
  t <- gsub("(?<=[0-9])(?=[a-z])", " ", t, perl = TRUE)
  t <- gsub("\\s+", " ", t)

  numero <- "(\\d+(?:[.,]\\d+)?)"
  unidad <- "(kg|kilos?|kilogramos?|grs?|gramos?|g|ml|cc|lt|litros?|l)"
  conteo <- "(?:unidad(?:es)?|unids?|unds?|uds?|un|u|chicles?|pastillas?|tabletas?|sobres?|tarros?|cajitas?|display|trios?|bombones?|packs?)"

  # 1. n x valor unidad  (12x80g, 3 uds x 200 g)
  patron <- paste0("\\b", numero, "\\s*(?:", conteo, "\\s*)?x\\s*",
                   numero, "\\s*", unidad, "\\b")
  m <- regmatches(t, regexec(patron, t, perl = TRUE))[[1]]
  if (length(m) == 4) {
    n <- as.integer(m[2])
    conversion <- convertir_unidad(m[3], m[4])
    if (!is.na(conversion$valor)) {
      # "Bon Bon Bum x 24 und x 456 g": 24 unidades que suman 456 g. El corte
      # evita convertir 456 g en 10.944 g cuando el segundo número es el total.
      total <- conversion$valor * n
      origen <- "multipack_nx"
      if (n >= 10 && total > 5000) {
        total <- conversion$valor
        origen <- "conteo_con_total"
      }
      return(list(total = total, valor = conversion$valor,
                  unidad = conversion$unidad,
                  unidades = n, origen = origen))
    }
  }

  # 2. valor unidad x n uds (500 g x 4)
  patron <- paste0("\\b", numero, "\\s*", unidad, "\\s*x\\s*", numero,
                   "\\s*", conteo, "?\\b")
  m <- regmatches(t, regexec(patron, t, perl = TRUE))[[1]]
  if (length(m) == 4) {
    conversion <- convertir_unidad(m[2], m[3])
    n <- as.integer(m[4])
    if (!is.na(conversion$valor)) {
      # "264 g x 50 unds" describe un paquete de 264 g con 50 unidades, no
      # 50 paquetes de 264 g. "500 g x 4 uds" sí es un multipack. El corte de
      # 12 unidades separa los dos casos observados en el corpus.
      total <- if (n > 12) conversion$valor else conversion$valor * n
      origen <- if (n > 12) "contenido_con_conteo" else "multipack_xn"
      return(list(total = total, valor = conversion$valor,
                  unidad = conversion$unidad,
                  unidades = n, origen = origen))
    }
  }

  # 3. pack x n de valor unidad
  patron <- paste0("\\b(?:pack|paquete|caja|combo)\\s*x\\s*", numero,
                   "\\s*(?:de\\s*)?", numero, "\\s*", unidad, "\\b")
  m <- regmatches(t, regexec(patron, t, perl = TRUE))[[1]]
  if (length(m) == 4) {
    n <- as.integer(m[2])
    conversion <- convertir_unidad(m[3], m[4])
    if (!is.na(conversion$valor)) {
      return(list(total = conversion$valor * n,
                  valor = conversion$valor,
                  unidad = conversion$unidad,
                  unidades = n, origen = "multipack_pack"))
    }
  }

  # 4. n unidades de valor unidad
  patron <- paste0("\\b", numero, "\\s*", conteo, "\\s*de\\s*", numero,
                   "\\s*", unidad, "\\b")
  m <- regmatches(t, regexec(patron, t, perl = TRUE))[[1]]
  if (length(m) == 4) {
    n <- as.integer(m[2])
    conversion <- convertir_unidad(m[3], m[4])
    if (!is.na(conversion$valor)) {
      return(list(total = conversion$valor * n,
                  valor = conversion$valor,
                  unidad = conversion$unidad,
                  unidades = n, origen = "multipack_nd"))
    }
  }

  # 5. Conteo de unidades, con o sin "x".
  m <- regmatches(t, regexec(paste0("\\b(?:x\\s*)?", numero, "\\s*", conteo, "\\b"),
                            t, perl = TRUE))[[1]]
  unidades <- if (length(m) == 2) as.integer(m[2]) else NA_integer_

  # 6. Última cantidad con unidad de peso o volumen.
  todas <- regmatches(t, gregexpr(paste0("\\b", numero, "\\s*", unidad, "\\b"),
                                  t, perl = TRUE))[[1]]
  if (length(todas) == 0) {
    if (!is.na(unidades)) {
      return(list(total = as.numeric(unidades), valor = as.numeric(unidades),
                  unidad = "unidad", unidades = unidades, origen = "conteo"))
    }
    # "X 12" sin sustantivo: se interpreta como 12 unidades.
    m <- regmatches(t, regexec("\\bx\\s*(\\d+)\\b", t, perl = TRUE))[[1]]
    if (length(m) == 2) {
      n <- as.integer(m[2])
      return(list(total = as.numeric(n), valor = as.numeric(n),
                  unidad = "unidad", unidades = n, origen = "x_sin_sustantivo"))
    }
    return(vacio)
  }
  ultima <- todas[length(todas)]
  partes <- regmatches(ultima, regexec(paste0("^", numero, "\\s*", unidad, "$"),
                                       ultima, perl = TRUE))[[1]]
  conversion <- convertir_unidad(partes[2], partes[3])
  list(total = conversion$valor, valor = conversion$valor,
       unidad = conversion$unidad,
       unidades = unidades, origen = "ultima_cantidad")
}


# Compatibilidad con el módulo de scraping del Taller 2: entrega los mismos
# nombres de campo que parsear_contenido().
parsear_contenido <- function(texto) {
  r <- extraer_contenido(texto)
  list(valor = r$total, unidad = r$unidad, origen = r$origen,
       empaque = r$unidades)
}

# -----------------------------------------------------------------------------
# Gazetteer de marcas y distancia de edición
# -----------------------------------------------------------------------------

# Distancia de Levenshtein con corte temprano. Se usa en las pruebas y en la
# documentación; la corrección masiva usa adist() por velocidad.
distancia_levenshtein <- function(a, b, max_dist = Inf) {
  a <- as.character(a)[1]; b <- as.character(b)[1]
  if (is.na(a) || is.na(b)) return(NA_integer_)
  if (identical(a, b)) return(0L)
  la <- nchar(a); lb <- nchar(b)
  if (abs(la - lb) > max_dist) return(as.integer(max_dist + 1))
  ca <- utf8ToInt(a); cb <- utf8ToInt(b)
  prev <- 0:lb
  for (i in seq_len(la)) {
    cur <- integer(lb + 1)
    cur[1] <- i
    for (j in seq_len(lb)) {
      costo <- if (ca[i] == cb[j]) 0L else 1L
      cur[j + 1] <- min(prev[j + 1] + 1L, cur[j] + 1L, prev[j] + costo)
    }
    prev <- cur
    if (min(prev) > max_dist) return(as.integer(max_dist + 1))
  }
  as.integer(prev[lb + 1])
}

# Alias manuales que la distancia de edición no debe unir por sí sola.
ALIAS_MARCAS <- c(
  "lok premium products" = "LOK", "lok" = "LOK", "l?k" = "LOK",
  "hershey" = "HERSHEYS", "hersheys" = "HERSHEYS",
  "ferrero" = "FERRERO ROCHER", "ferrero rocher" = "FERRERO ROCHER",
  "m&m" = "M&M", "m m" = "M&M", "mm" = "M&M",
  "marca exclusiva" = NA_character_, "generico" = NA_character_,
  "sin marca" = NA_character_, "otros" = NA_character_
)

# Construye el gazetteer a partir de la columna marca del corpus. Unifica
# variantes con Levenshtein <= 1 solo para cadenas de 6 o más caracteres y con
# la misma inicial; las variantes más cortas se dejan intactas para no unir
# marcas distintas como SOL y GOL.
construir_gazetteer <- function(marcas) {
  marcas <- trimws(as.character(marcas))
  marcas <- marcas[!is.na(marcas) & nzchar(marcas)]
  frec <- table(marcas)
  norm <- normalizar_texto(unique(marcas))
  norm <- gsub("[^a-z0-9 ]", " ", norm)
  norm <- trimws(gsub("\\s+", " ", norm))
  original <- unique(marcas)
  tabla <- data.frame(alias = norm, original = original, stringsAsFactors = FALSE)
  tabla$n <- as.integer(frec[tabla$original])
  tabla <- tabla[nzchar(tabla$alias), , drop = FALSE]
  tabla <- tabla[!duplicated(tabla$alias), , drop = FALSE]

  canonico <- tabla$alias
  for (i in seq_len(nrow(tabla))) {
    if (tabla$alias[i] %in% names(ALIAS_MARCAS)) {
      valor <- ALIAS_MARCAS[[tabla$alias[i]]]
      canonico[i] <- if (is.na(valor)) NA_character_ else valor
      next
    }
    if (nchar(tabla$alias[i]) < 6) next
    previos <- which(seq_len(nrow(tabla)) < i)
    if (length(previos) == 0) next
    dist <- adist(tabla$alias[i], tabla$alias[previos])[1, ]
    candidatos <- previos[dist <= 1 &
                            substr(tabla$alias[previos], 1, 2) == substr(tabla$alias[i], 1, 2) &
                            !is.na(canonico[previos])]
    if (length(candidatos) > 0) canonico[i] <- canonico[candidatos[1]]
  }
  tabla$canonico <- toupper(canonico)
  tabla <- tabla[!is.na(tabla$canonico) & nzchar(tabla$canonico), , drop = FALSE]
  # Para el mismo alias se conserva la forma canónica más frecuente.
  tabla <- tabla[!duplicated(tabla$alias), , drop = FALSE]
  tabla[order(tabla$canonico, tabla$alias), , drop = FALSE]
}

# Extrae la marca del nombre con un gazetteer. Devuelve también la evidencia
# (la cadena encontrada) para poder auditar la extracción.
extraer_marca <- function(texto, gazetteer, marca_sitio = NULL) {
  texto_norm <- normalizar_texto(texto)
  vacio <- list(marca = NA_character_, evidencia = NA_character_, origen = NA_character_)
  if (is.null(gazetteer) || nrow(gazetteer) == 0 || !nzchar(texto_norm)) {
    if (!is.null(marca_sitio) && nzchar(marca_sitio)) {
      return(list(marca = toupper(marca_sitio), evidencia = NA_character_,
                  origen = "campo_sitio"))
    }
    return(vacio)
  }

  tokens <- regmatches(texto_norm, gregexpr("[a-z0-9]+", texto_norm, perl = TRUE))[[1]]
  if (length(tokens) == 0) return(vacio)

  mejor <- NULL
  mejor_largo <- 0L
  for (i in seq_along(tokens)) {
    for (j in seq(i, min(length(tokens), i + 3L))) {
      fragmento <- paste(tokens[i:j], collapse = " ")
      filas <- which(gazetteer$alias == fragmento)
      if (length(filas) > 0 && (j - i + 1L) > mejor_largo) {
        mejor <- filas[1]
        mejor_largo <- j - i + 1L
      }
    }
  }
  if (!is.null(mejor)) {
    return(list(marca = gazetteer$canonico[mejor],
                evidencia = gazetteer$alias[mejor], origen = "gazetteer"))
  }
  if (!is.null(marca_sitio) && nzchar(marca_sitio) &&
      !normalizar_texto(marca_sitio) %in% c("generico", "marca exclusiva", "sin marca")) {
    return(list(marca = toupper(marca_sitio), evidencia = NA_character_,
                origen = "campo_sitio"))
  }
  vacio
}

# -----------------------------------------------------------------------------
# Variantes
# -----------------------------------------------------------------------------

# Diccionario de variantes con sinónimos. Se excluyen los tipos de producto
# ("chocolate", "caramelo", "gomita"), que no distinguen una presentación de
# otra. "surtido", "frutal" y "surtidos" se unifican; "original", "natural" y
# "clásico" también.
VARIANTES <- c(
  "sin azucar" = "sin_azucar", "sin azucares" = "sin_azucar",
  "con azucar" = "con_azucar", "azucar" = "con_azucar", "azucarado" = "con_azucar",
  "bajo en azucar" = "bajo_azucar", "menos azucar" = "bajo_azucar",
  "sin gluten" = "sin_gluten", "con stevia" = "stevia", "stevia" = "stevia",
  "oscuro" = "oscuro", "negro" = "oscuro", "amargo" = "amargo",
  "semiamargo" = "amargo", "blanco" = "blanco", "con leche" = "leche",
  "leche" = "leche", "con cafe" = "cafe", "cafe" = "cafe",
  "mani" = "mani", "cacahuate" = "mani", "avellana" = "avellana",
  "almendra" = "almendra", "nueces" = "nueces", "nuez" = "nueces",
  "coco" = "coco", "vainilla" = "vainilla", "caramelo" = "caramelo",
  "fresa" = "fresa", "limon" = "limon", "limonada" = "limon",
  "menta" = "menta", "mentol" = "menta", "eucalipto" = "eucalipto",
  "naranja" = "naranja", "durazno" = "durazno", "mora" = "mora",
  "maracuya" = "maracuya", "sandia" = "sandia", "cereza" = "cereza",
  "lulo" = "lulo", "pistacho" = "pistacho", "cookies" = "galleta",
  "cookie" = "galleta", "galleta" = "galleta", "cream" = "crema",
  "crema" = "crema", "surtido" = "surtido", "surtidos" = "surtido",
  "surtidas" = "surtido", "surtida" = "surtido", "frutal" = "frutal",
  "frutales" = "frutal", "frutas" = "frutal", "fruit" = "frutal",
  "adventure" = "frutal", "original" = "clasico", "natural" = "clasico",
  "clasico" = "clasico", "clasicos" = "clasico", "tradicional" = "tradicional",
  "relleno" = "relleno", "rellenos" = "relleno", "acido" = "acido",
  "acidas" = "acido", "acidos" = "acido", "acidico" = "acido", "picante" = "picante",
  "sour" = "acido", "splash" = "splash", "arequipe" = "arequipe",
  "rellena" = "relleno", "rellenas" = "relleno", "yogurt" = "yogur",
  "peanut" = "mani", "gold bears" = "osos", "bears" = "osos",
  "colmillos" = "colmillos", "tortuga" = "tortuga", "splenda" = "stevia",
  "halloween" = "halloween", "navidad" = "navidad", "corazon" = "corazon",
  "besos" = "besos", "gusanos" = "gusanos", "gusanitos" = "gusanos",
  "aros" = "aros", "ojos" = "ojos", "huellitas" = "huellitas",
  "pizza" = "pizza", "volcan" = "volcan", "aranas" = "aranas",
  "heroes" = "heroes", "granulado" = "granulado", "en pasta" = "pasta",
  "pasta" = "pasta", "polvo" = "polvo", "burbuja" = "burbuja",
  "delicatto" = "delicatto", "criju" = "galleta", "crocante" = "crocante",
  "crocanti" = "crocante", "lulo" = "lulo", "choc" = "chocolate",
  "milo" = "milo", "malta" = "malta", "quinoa" = "quinoa",
  "avena" = "avena", "cereal" = "cereal", "yogur" = "yogur",
  "mostaza" = "mostaza", "miel" = "miel", "clavos" = "clavos",
  "canela" = "canela", "jengibre" = "jengibre", "cajeta" = "cajeta"
)

extraer_variantes <- function(texto, marca = NULL) {
  t <- normalizar_texto(texto)
  if (!is.null(marca) && length(marca) > 0 && !is.na(marca) && nzchar(marca)) {
    marca_norm <- normalizar_texto(marca)
    if (nzchar(marca_norm)) t <- gsub(marca_norm, " ", t, fixed = TRUE)
  }
  # "almendrax3undx39g" debe separar letras y números para que las palabras se
  # puedan reconocer con límites de palabra.
  t <- gsub("(?<=[a-z])x(?=[0-9])", " x ", t, perl = TRUE)
  t <- gsub("(?<=[a-z])(?=[0-9])", " ", t, perl = TRUE)
  t <- gsub("(?<=[0-9])(?=[a-z])", " ", t, perl = TRUE)
  t <- gsub("\\s+", " ", t)
  encontradas <- character()
  for (patron in names(VARIANTES)) {
    if (grepl(paste0("\\b", patron, "\\b"), t, perl = TRUE)) {
      encontradas <- c(encontradas, VARIANTES[[patron]])
    }
  }
  porcentajes <- regmatches(t, gregexpr("(\\d{1,3})\\s*%", t, perl = TRUE))[[1]]
  if (length(porcentajes) > 0) {
    numeros <- as.integer(gsub("[^0-9]", "", porcentajes))
    numeros <- numeros[numeros >= 30 & numeros <= 100]
    if (length(numeros) > 0) encontradas <- c(encontradas, paste0("pct", max(numeros)))
  }
  encontradas <- setdiff(unique(encontradas), "chocolate")
  if (length(encontradas) == 0) return(NA_character_)
  paste(sort(unique(encontradas)), collapse = "|")
}

# -----------------------------------------------------------------------------
# Documento procesado
# -----------------------------------------------------------------------------

# Construye el texto que se vectoriza. El nombre se repite para que la
# descripción, cuando existe, no lo diluya; la descripción se recorta y se
# descarta si no aporta al menos tres términos nuevos.
construir_texto_documento <- function(nombre, descripcion = NULL, max_desc = 240) {
  nombre_limpio <- limpiar_html(nombre)
  desc_limpia <- limpiar_html(if (is.null(descripcion)) "" else descripcion)
  # La plantilla de Carulla y los encabezados de ficha técnica no describen el
  # producto. Se retiran antes de medir si la descripción aporta información.
  desc_ascii <- iconv(desc_limpia, from = "UTF-8", to = "ASCII//TRANSLIT", sub = "")
  desc_ascii <- gsub("(?i)lleva a casa facil y rapido.*?(\\.|$)", " ", desc_ascii, perl = TRUE)
  desc_ascii <- gsub("(?i)encuentra la mejor garantia\\.?", " ", desc_ascii, perl = TRUE)
  desc_ascii <- gsub("(?i)compra seguro en [a-z0-9.]+", " ", desc_ascii, perl = TRUE)
  desc_ascii <- sub("Contenido suministrado a Almacenes Exito directamente por(?:\\s+[A-Z0-9][A-Z0-9.]{1,}){0,6}", " ", desc_ascii, perl = TRUE)
  desc_ascii <- gsub("(?i)\\b(caracteristicas|beneficios|nombre del producto|denominacion legal|marca|manufacturado por|pais de origen|presentaciones)\\b:?", " ", desc_ascii, perl = TRUE)
  # El contenido posterior a estas secciones es ingredientes o publicidad, no
  # identidad del producto.
  desc_ascii <- sub("(?i)\\b(ingredientes|almacenamiento|modo de uso|advertencias?|leyenda de alergenos)\\b.*$", " ", desc_ascii, perl = TRUE)
  desc_ascii <- gsub("\\s+", " ", desc_ascii)
  desc_limpia <- trimws(desc_ascii)
  tokens_nombre <- unique(tokenizar(nombre_limpio, ngramas = 1)[[1]])
  tokens_desc <- unique(tokenizar(desc_limpia, ngramas = 1)[[1]])
  nuevos <- setdiff(tokens_desc, c(tokens_nombre, PALABRAS_VACIAS))
  aporta <- length(nuevos) >= 3 && nchar(desc_limpia) > nchar(nombre_limpio) * 0.6

  if (aporta) {
    desc_limpia <- substr(desc_limpia, 1, max_desc)
    desc_limpia <- trimws(sub("\\s+\\S*$", "", desc_limpia))
  } else {
    desc_limpia <- ""
  }

  texto <- if (nzchar(desc_limpia)) {
    paste(nombre_limpio, nombre_limpio, desc_limpia)
  } else {
    paste(nombre_limpio, nombre_limpio)
  }

  list(
    nombre_limpio = nombre_limpio,
    descripcion_limpia = desc_limpia,
    texto = texto,
    aporta_descripcion = aporta,
    n_chars_nombre = nchar(nombre_limpio),
    n_chars_texto = nchar(texto)
  )
}

# Procesa un anuncio de punta a punta. Devuelve una fila con los atributos.
procesar_anuncio <- function(nombre, descripcion = NULL, marca_sitio = NULL,
                             gazetteer = NULL) {
  base <- construir_texto_documento(nombre, descripcion)
  contenido <- extraer_contenido(base$nombre_limpio)
  marca <- extraer_marca(base$nombre_limpio, gazetteer, marca_sitio)
  variantes <- extraer_variantes(base$nombre_limpio, marca$marca)
  data.frame(
    nombre_limpio = base$nombre_limpio,
    descripcion_limpia = base$descripcion_limpia,
    texto = base$texto,
    aporta_descripcion = base$aporta_descripcion,
    n_chars_nombre = base$n_chars_nombre,
    n_chars_texto = base$n_chars_texto,
    marca = marca$marca,
    marca_evidencia = marca$evidencia,
    marca_origen = marca$origen,
    contenido_total = contenido$total,
    contenido_unidad = contenido$unidad,
    contenido_unidades = contenido$unidades,
    contenido_origen = contenido$origen,
    variante = variantes,
    stringsAsFactors = FALSE
  )
}

# -----------------------------------------------------------------------------
# Corrección de consultas
# -----------------------------------------------------------------------------

UNIDADES_CONSULTA <- c("g", "gr", "grs", "gramos", "kg", "ml", "l", "lt",
                        "litros", "unidad", "unidades", "und", "uds", "x")

# Corrige palabras desconocidas del vocabulario con distancia de edición.
# No corrige números, unidades, palabras vacías ni marcas del gazetteer.
corregir_consulta <- function(consulta, vocabulario, df = NULL,
                              marcas = character(), max_dist = NULL) {
  original <- ifelse(is.na(consulta), "", as.character(consulta))
  texto <- normalizar_consulta(original)
  tokens <- regmatches(texto, gregexpr("[a-z]+|[0-9]+(?:\\.[0-9]+)?", texto, perl = TRUE))[[1]]
  if (length(tokens) == 0) {
    return(list(original = original, corregida = original, tokens = character(),
                cambios = data.frame(original = character(), corregida = character(),
                                     distancia = integer()), aplicada = FALSE))
  }

  vocab <- if (!is.null(names(vocabulario))) names(vocabulario) else as.character(vocabulario)
  if (is.null(df)) df <- rep(1L, length(vocab))
  if (is.null(names(df))) names(df) <- vocab
  marcas_norm <- unique(unlist(strsplit(normalizar_texto(marcas), " ")))
  marcas_norm <- marcas_norm[nzchar(marcas_norm)]

  corregidos <- tokens
  for (i in seq_along(tokens)) {
    token <- tokens[i]
    if (token %in% vocab) next
    if (grepl("^[0-9]", token)) next
    if (token %in% UNIDADES_CONSULTA) next
    if (token %in% marcas_norm) next
    if (nchar(token) < 4) next
    umbral <- if (is.null(max_dist)) if (nchar(token) <= 6) 1L else 2L else as.integer(max_dist)
    candidatos <- vocab[abs(nchar(vocab) - nchar(token)) <= umbral]
    if (length(candidatos) == 0) next
    dist <- as.integer(adist(token, candidatos, ignore.case = TRUE))
    ok <- dist <= umbral & substr(candidatos, 1, 1) == substr(token, 1, 1)
    if (!any(ok)) next
    candidatos <- candidatos[ok]
    dist <- dist[ok]
    frecuencia <- as.integer(df[candidatos])
    frecuencia[is.na(frecuencia)] <- 0L
    orden <- order(dist, -frecuencia, nchar(candidatos))
    corregidos[i] <- candidatos[orden[1]]
  }

  cambios <- data.frame(
    original = tokens[corregidos != tokens],
    corregida = corregidos[corregidos != tokens],
    distancia = vapply(which(corregidos != tokens), function(i) {
      as.integer(adist(tokens[i], corregidos[i]))
    }, integer(1)),
    stringsAsFactors = FALSE
  )
  list(
    original = original,
    corregida = paste(corregidos, collapse = " "),
    tokens = corregidos,
    cambios = cambios,
    aplicada = nrow(cambios) > 0
  )
}

# -----------------------------------------------------------------------------
# Representaciones dispersas
# -----------------------------------------------------------------------------

# Construye una matriz TF-IDF dispersa (documentos x términos) con TF
# sublineal e IDF suavizado. Filtra términos por frecuencia de documento.
construir_tfidf <- function(tokens, min_df = 2, max_df = 0.95, idf_suave = TRUE) {
  n_docs <- length(tokens)
  plana <- unlist(tokens, use.names = FALSE)
  docs <- rep(seq_len(n_docs), lengths(tokens))
  if (length(plana) == 0) stop("El corpus no produjo términos.")
  tabla <- table(plana)
  df <- as.integer(tabla)
  names(df) <- names(tabla)
  df <- df[df >= min_df & df <= floor(max_df * n_docs)]
  if (length(df) == 0) stop("El filtrado dejó el vocabulario vacío.")
  vocab <- names(df)
  idx <- match(plana, vocab)
  keep <- !is.na(idx)
  if (!any(keep)) stop("Ningún término del corpus quedó en el vocabulario.")
  tf <- sparseMatrix(i = docs[keep], j = idx[keep], x = 1,
                     dims = c(n_docs, length(vocab)), dimnames = list(NULL, vocab))
  tf <- as(tf, "dgCMatrix")
  # TF sublineal: 1 + log(tf) para tf > 0.
  tf@x <- 1 + log(tf@x)
  idf <- if (idf_suave) log(n_docs / (1 + df)) + 1 else log(n_docs / df)
  mat <- tf
  mat@x <- mat@x * idf[rep(seq_along(idf), diff(mat@p))]
  mat <- as(mat, "dgCMatrix")
  attr(mat, "idf") <- idf
  list(mat = mat, vocab = vocab, df = df, idf = idf,
       n_docs = n_docs, n_terminos = length(vocab),
       nnz = length(mat@x), min_df = min_df, max_df = max_df)
}

# TF-IDF de n-gramas de caracteres. Tolera errores de digitación y variantes
# morfológicas; se guarda en formato disperso.
construir_tfidf_caracteres <- function(textos, n = c(3, 4, 5), min_df = 3,
                                       max_df = 0.95, max_terminos = 60000) {
  n_docs <- length(textos)
  generar <- function(texto) {
    t <- paste0(" ", normalizar_texto(texto), " ")
    if (nchar(t) < max(n)) return(character())
    unlist(lapply(n, function(k) {
      if (nchar(t) < k) return(character())
      substring(t, seq_len(nchar(t) - k + 1L), seq_len(nchar(t) - k + 1L) + k - 1L)
    }), use.names = FALSE)
  }
  tokens <- lapply(textos, generar)
  plana <- unlist(tokens, use.names = FALSE)
  docs <- rep(seq_len(n_docs), lengths(tokens))
  tabla <- table(plana)
  df <- as.integer(tabla); names(df) <- names(tabla)
  df <- df[df >= min_df & df <= floor(max_df * n_docs)]
  if (length(df) == 0) stop("El vocabulario de caracteres quedó vacío.")
  if (length(df) > max_terminos) df <- sort(df, decreasing = TRUE)[seq_len(max_terminos)]
  vocab <- names(df)
  idx <- match(plana, vocab)
  keep <- !is.na(idx)
  tf <- sparseMatrix(i = docs[keep], j = idx[keep], x = 1,
                     dims = c(n_docs, length(vocab)), dimnames = list(NULL, vocab))
  tf <- as(tf, "dgCMatrix")
  tf@x <- 1 + log(tf@x)
  idf <- log(n_docs / (1 + df)) + 1
  mat <- tf
  mat@x <- mat@x * idf[rep(seq_along(idf), diff(mat@p))]
  mat <- as(mat, "dgCMatrix")
  list(mat = mat, vocab = vocab, df = df, idf = idf,
       n_docs = n_docs, n_terminos = length(vocab),
       nnz = length(mat@x), min_df = min_df, max_df = max_df, n = n)
}

# Normaliza las filas de una matriz dispersa para similitud coseno.
normalizar_filas <- function(mat) {
  normas <- sqrt(Matrix::rowSums(mat^2))
  normas[normas == 0] <- 1
  mat <- Diagonal(x = 1 / normas) %*% mat
  as(mat, "dgCMatrix")
}

# BM25 sobre la misma tokenización. Devuelve la matriz de frecuencias, las
# longitudes y los parámetros para puntuar consultas sin recalcular el corpus.
construir_bm25 <- function(tokens, vocab, k1 = 1.2, b = 0.75) {
  n_docs <- length(tokens)
  plana <- unlist(tokens, use.names = FALSE)
  docs <- rep(seq_len(n_docs), lengths(tokens))
  idx <- match(plana, vocab)
  keep <- !is.na(idx)
  tf <- sparseMatrix(i = docs[keep], j = idx[keep], x = 1,
                     dims = c(n_docs, length(vocab)), dimnames = list(NULL, vocab))
  tf <- as(tf, "dgCMatrix")
  df <- Matrix::colSums(tf > 0)
  idf <- log(1 + (n_docs - df + 0.5) / (df + 0.5))
  dl <- Matrix::rowSums(tf)
  list(tf = tf, idf = idf, dl = dl, avgdl = mean(dl), k1 = k1, b = b,
       vocab = vocab, n_docs = n_docs)
}

# -----------------------------------------------------------------------------
# Ranking y búsqueda
# -----------------------------------------------------------------------------

# Puntúa una consulta con TF-IDF (palabras o caracteres) usando coseno.
puntuar_tfidf <- function(tokens_consulta, representacion) {
  vocab <- representacion$vocab
  idx <- match(tokens_consulta, vocab)
  idx <- idx[!is.na(idx)]
  if (length(idx) == 0) return(rep(0, representacion$n_docs))
  q <- numeric(length(vocab))
  q[idx] <- 1
  q <- q * representacion$idf
  norma <- sqrt(sum(q^2))
  if (norma == 0) return(rep(0, representacion$n_docs))
  q <- q / norma
  as.vector(representacion$mat %*% q)
}

# Puntúa una consulta con BM25.
puntuar_bm25 <- function(tokens_consulta, bm25) {
  idx <- match(unique(tokens_consulta), bm25$vocab)
  idx <- idx[!is.na(idx)]
  if (length(idx) == 0) return(rep(0, bm25$n_docs))
  score <- numeric(bm25$n_docs)
  k1 <- bm25$k1; b <- bm25$b; avgdl <- bm25$avgdl
  for (j in idx) {
    tf <- bm25$tf[, j]
    denominador <- tf + k1 * (1 - b + b * bm25$dl / avgdl)
    score <- score + bm25$idf[j] * (tf * (k1 + 1)) / denominador
  }
  score
}

# Puntúa una consulta con TF-IDF de caracteres.
puntuar_caracteres <- function(consulta, representacion, n = c(3, 4, 5)) {
  texto <- paste0(" ", normalizar_texto(consulta), " ")
  grams <- unlist(lapply(n, function(k) {
    if (nchar(texto) < k) return(character())
    substring(texto, seq_len(nchar(texto) - k + 1L),
              seq_len(nchar(texto) - k + 1L) + k - 1L)
  }), use.names = FALSE)
  puntuar_tfidf(grams, representacion)
}

# Busca y devuelve el ranking. ids_permitidos permite combinar la búsqueda con
# los filtros del panel lateral sin recalcular la matriz.
buscar <- function(consulta, objetos, estrategia = c("tfidf", "bm25", "caracteres"),
                   n = 10, ids_permitidos = NULL, corregir = TRUE,
                   max_dist = NULL) {
  estrategia <- match.arg(estrategia)
  consulta <- ifelse(is.na(consulta), "", as.character(consulta)[1])
  if (!nzchar(trimws(consulta))) {
    return(list(consulta_original = consulta, consulta_usada = consulta,
                correccion = NULL, resultados = data.frame(), mensaje = "Escriba una consulta."))
  }

  correccion <- NULL
  usada <- consulta
  if (isTRUE(corregir)) {
    vocab <- switch(estrategia,
                    tfidf = objetos$tfidf$vocab,
                    bm25 = objetos$bm25$vocab,
                    caracteres = objetos$tfidf_caracteres$vocab)
    df <- switch(estrategia,
                 tfidf = objetos$tfidf$df,
                 bm25 = objetos$tfidf$df,
                 caracteres = objetos$tfidf_caracteres$df)
    marcas <- objetos$gazetteer$canonico
    correccion <- corregir_consulta(consulta, vocab, df, marcas, max_dist = max_dist)
    usada <- correccion$corregida
  }

  if (estrategia == "bm25") {
    tokens <- tokenizar(usada, ngramas = 1)[[1]]
    score <- puntuar_bm25(tokens, objetos$bm25)
  } else if (estrategia == "tfidf") {
    tokens <- tokenizar(usada, ngramas = c(1, 2))[[1]]
    score <- puntuar_tfidf(tokens, objetos$tfidf)
  } else {
    score <- puntuar_caracteres(usada, objetos$tfidf_caracteres)
  }

  if (!is.null(ids_permitidos)) {
    permitidos <- rep(FALSE, length(score))
    permitidos[match(ids_permitidos, objetos$docs$id_documento)] <- TRUE
    score[!permitidos] <- 0
  }

  orden <- order(score, decreasing = TRUE)
  orden <- orden[score[orden] > 1e-12]
  if (length(orden) == 0) {
    return(list(consulta_original = consulta, consulta_usada = usada,
                correccion = correccion, resultados = data.frame(),
                mensaje = "Ningún anuncio es relevante para la consulta."))
  }
  orden <- head(orden, n)
  resultados <- objetos$docs[orden, , drop = FALSE]
  resultados$posicion <- seq_len(nrow(resultados))
  resultados$puntaje <- round(score[orden], 4)
  resultados$consulta <- consulta
  resultados$consulta_usada <- usada
  resultados$estrategia <- estrategia
  list(consulta_original = consulta, consulta_usada = usada,
       correccion = correccion, resultados = resultados, mensaje = NULL)
}

# -----------------------------------------------------------------------------
# Emparejamiento automático
# -----------------------------------------------------------------------------

# Puntaje de atributos para un par. Devuelve también las razones de rechazo.
puntaje_atributos <- function(a, b) {
  marca <- if (is.na(a$marca) || is.na(b$marca)) 0.5 else if (a$marca == b$marca) 1 else 0
  contenido <- if (is.na(a$contenido_total) || is.na(b$contenido_total)) {
    0.5
  } else {
    diferencia <- abs(a$contenido_total - b$contenido_total) /
      max(a$contenido_total, b$contenido_total)
    if (diferencia <= 0.01) 1 else 0
  }
  unidades <- if (is.na(a$contenido_unidades) || is.na(b$contenido_unidades)) {
    0.5
  } else if (a$contenido_unidades == b$contenido_unidades) 1 else 0
  va <- if (is.na(a$variante)) character() else strsplit(a$variante, "|", fixed = TRUE)[[1]]
  vb <- if (is.na(b$variante)) character() else strsplit(b$variante, "|", fixed = TRUE)[[1]]
  variante <- if (length(va) == 0 || length(vb) == 0) {
    0.4
  } else {
    interseccion <- length(intersect(va, vb))
    union <- length(union(va, vb))
    if (union == 0) 0 else 0.5 + 0.5 * interseccion / union
  }
  puntaje <- 0.35 * marca + 0.35 * contenido + 0.15 * unidades + 0.15 * variante
  rechazo <- NA_character_
  if (marca == 0) rechazo <- "marca distinta"
  if (!is.na(a$contenido_unidad) && !is.na(b$contenido_unidad) &&
      a$contenido_unidad != b$contenido_unidad) rechazo <- "unidad distinta"
  if (contenido == 0) rechazo <- "contenido distinto"
  if (unidades == 0) rechazo <- "número de unidades distinto"
  pct_a <- grep("^pct[0-9]+$", va, value = TRUE)
  pct_b <- grep("^pct[0-9]+$", vb, value = TRUE)
  if (length(pct_a) > 0 && length(pct_b) > 0 && length(intersect(pct_a, pct_b)) == 0) {
    rechazo <- "porcentaje de cacao distinto"
  }
  if (("sin_azucar" %in% va && "con_azucar" %in% vb) ||
      ("con_azucar" %in% va && "sin_azucar" %in% vb)) {
    rechazo <- "azúcar declarada distinta"
  }
  if (("blanco" %in% va && "oscuro" %in% vb) ||
      ("oscuro" %in% va && "blanco" %in% vb)) {
    rechazo <- "chocolate blanco frente a oscuro"
  }
  if (length(va) > 0 && length(vb) > 0 && length(intersect(va, vb)) == 0) {
    rechazo <- "variante distinta"
  }
  list(puntaje = puntaje, rechazo = rechazo, marca = marca, contenido = contenido,
       unidades = unidades, variante = variante)
}

# Genera pares candidatos entre comercios distintos con bloqueo por marca,
# unidad y contenido (tolerancia del 3 % en el contenido).
generar_candidatos <- function(docs) {
  docs$.fila_original <- seq_len(nrow(docs))
  docs <- docs[order(docs$marca, docs$contenido_unidad, docs$contenido_total), , drop = FALSE]
  grupos <- split(docs, paste(docs$marca, docs$contenido_unidad, sep = "|"))
  pares <- list()
  for (g in grupos) {
    if (nrow(g) < 2) next
    for (i in seq_len(nrow(g) - 1L)) {
      for (j in seq(i + 1L, nrow(g))) {
        if (g$id_comercio[i] == g$id_comercio[j]) next
        if (!is.na(g$contenido_total[i]) && !is.na(g$contenido_total[j])) {
          diferencia <- abs(g$contenido_total[i] - g$contenido_total[j]) /
            max(g$contenido_total[i], g$contenido_total[j])
          if (diferencia > 0.03) next
        }
        pares[[length(pares) + 1L]] <- c(i = g$id_documento[i], j = g$id_documento[j],
                                          fila_i = g$.fila_original[i],
                                          fila_j = g$.fila_original[j])
      }
    }
  }
  if (length(pares) == 0) {
    return(data.frame(id_a = character(), id_b = character(), fila_a = integer(),
                      fila_b = integer(), stringsAsFactors = FALSE))
  }
  m <- do.call(rbind, pares)
  data.frame(id_a = m[, "i"], id_b = m[, "j"],
             fila_a = as.integer(m[, "fila_i"]), fila_b = as.integer(m[, "fila_j"]),
             stringsAsFactors = FALSE)
}

# Calcula la similitud coseno de los pares candidatos sobre la matriz de
# nombres (no de descripciones), porque la identidad del producto está en el
# nombre.
similitud_pares <- function(candidatos, docs, mat_nombre) {
  if (nrow(candidatos) == 0) return(numeric())
  a <- candidatos$fila_a; b <- candidatos$fila_b
  tokens_a <- tokenizar(docs$nombre_limpio[a], ngramas = 1)
  tokens_b <- tokenizar(docs$nombre_limpio[b], ngramas = 1)
  vapply(seq_along(a), function(k) {
    coseno <- sum(mat_nombre[a[k], ] * mat_nombre[b[k], ])
    ta <- unique(tokens_a[[k]]); tb <- unique(tokens_b[[k]])
    interseccion <- length(intersect(ta, tb))
    union <- length(union(ta, tb))
    jaccard <- if (union == 0) 0 else interseccion / union
    contencion <- if (min(length(ta), length(tb)) == 0) 0 else
      interseccion / min(length(ta), length(tb))
    0.5 * coseno + 0.25 * jaccard + 0.25 * contencion
  }, numeric(1))
}

# Empareja anuncios de comercios distintos combinando similitud textual y
# reglas de atributos. No usa EAN, SKU, INVIMA ni la correspondencia manual.
emparejar_documentos <- function(docs, mat_nombre, umbral = 0.65,
                                 peso_texto = 0.50) {
  candidatos <- generar_candidatos(docs)
  if (nrow(candidatos) == 0) {
    return(data.frame(id_a = character(), id_b = character(), puntaje = numeric(),
                      similitud = numeric(), estado = character(),
                      metodo = character(), evidencia = character(),
                      stringsAsFactors = FALSE))
  }
  candidatos$similitud <- similitud_pares(candidatos, docs, mat_nombre)
  a <- docs[candidatos$fila_a, , drop = FALSE]
  b <- docs[candidatos$fila_b, , drop = FALSE]
  atributos <- lapply(seq_len(nrow(a)), function(i) puntaje_atributos(a[i, ], b[i, ]))
  candidatos$puntaje_atributos <- vapply(atributos, `[[`, numeric(1), "puntaje")
  candidatos$rechazo <- vapply(atributos, `[[`, character(1), "rechazo")
  # Un anuncio sin marca o sin contenido no permite afirmar que sea la misma
  # presentación; se deja fuera de las propuestas automáticas.
  candidatos$rechazo[is.na(a$marca) | is.na(b$marca)] <- "marca ausente"
  candidatos$rechazo[is.na(a$contenido_total) | is.na(b$contenido_total)] <- "contenido ausente"
  # Si ninguna de las dos variantes se pudo extraer, el texto debe parecerse
  # bastante; si una falta, se exige una similitud intermedia. Así se evitan
  # pares del mismo tamaño y marca que son productos distintos.
  va <- a$variante; vb <- b$variante
  texto_ok <- ifelse(is.na(va) & is.na(vb), candidatos$similitud >= 0.60,
                     ifelse(is.na(va) | is.na(vb), candidatos$similitud >= 0.50, TRUE))
  candidatos$rechazo[!texto_ok & is.na(candidatos$rechazo)] <- "texto insuficiente"
  candidatos$puntaje <- peso_texto * candidatos$similitud +
    (1 - peso_texto) * candidatos$puntaje_atributos
  candidatos$metodo <- "tfidf_nombre+atributos"
  candidatos$evidencia <- paste0(
    "sim=", round(candidatos$similitud, 3),
    "; marca=", vapply(atributos, `[[`, numeric(1), "marca"),
    "; contenido=", vapply(atributos, `[[`, numeric(1), "contenido"),
    "; unidades=", vapply(atributos, `[[`, numeric(1), "unidades"),
    "; variante=", round(vapply(atributos, `[[`, numeric(1), "variante"), 3)
  )
  candidatos$estado <- ifelse(!is.na(candidatos$rechazo), "rechazada",
                              ifelse(candidatos$puntaje >= umbral, "propuesta", "baja"))
  candidatos <- candidatos[is.na(candidatos$rechazo), , drop = FALSE]
  candidatos <- candidatos[order(-candidatos$puntaje), , drop = FALSE]
  candidatos
}

# Etiqueta los pares con la referencia de comparables (solo para evaluar).
etiquetar_referencia <- function(pares, referencia) {
  if (nrow(pares) == 0) return(pares)
  clave <- function(x, y) paste(pmin(x, y), pmax(x, y), sep = "|")
  pares$clave <- clave(pares$id_a, pares$id_b)
  ref <- unique(clave(referencia$id_a, referencia$id_b))
  pares$en_referencia <- pares$clave %in% ref
  pares
}

# Métricas de recuperación de pares para varios umbrales. La referencia son
# los pares positivos; los pares no listados se consideran negativos, por lo
# que la precisión es una cota inferior y se complementa con la revisión manual.
evaluar_emparejamiento <- function(pares, referencia, umbrales = seq(0.5, 0.95, 0.05)) {
  pares <- etiquetar_referencia(pares, referencia)
  n_ref <- nrow(unique(data.frame(
    a = pmin(referencia$id_a, referencia$id_b),
    b = pmax(referencia$id_a, referencia$id_b))))
  filas <- lapply(umbrales, function(u) {
    seleccion <- pares[pares$puntaje >= u, , drop = FALSE]
    tp <- sum(seleccion$en_referencia)
    fp <- nrow(seleccion) - tp
    fn <- max(0, n_ref - tp)
    precision <- if (nrow(seleccion) == 0) NA_real_ else tp / nrow(seleccion)
    recall <- if (n_ref == 0) NA_real_ else tp / n_ref
    f1 <- if (is.na(precision) || is.na(recall) || precision + recall == 0) {
      NA_real_
    } else 2 * precision * recall / (precision + recall)
    data.frame(umbral = u, tp = tp, fp = fp, fn = fn, n_propuestos = nrow(seleccion),
               precision = precision, recall = recall, f1 = f1)
  })
  do.call(rbind, filas)
}

# Construye grupos conectados con los pares que superan el umbral. Cada grupo
# puede tener como máximo un anuncio por comercio; si hay dos, se conserva el
# par de mayor puntaje.
construir_grupos <- function(pares, docs, umbral = 0.75) {
  pares <- pares[pares$puntaje >= umbral & pares$estado != "rechazada", , drop = FALSE]
  if (nrow(pares) == 0) {
    return(list(grupos = data.frame(), asignacion = data.frame()))
  }
  ids <- unique(c(pares$id_a, pares$id_b))
  padre <- setNames(ids, ids)
  encontrar <- function(x) {
    while (padre[[x]] != x) x <- padre[[x]]
    x
  }
  for (k in seq_len(nrow(pares))) {
    a <- encontrar(pares$id_a[k]); b <- encontrar(pares$id_b[k])
    if (a != b) padre[[a]] <- b
  }
  raiz <- vapply(ids, encontrar, character(1))
  grupos <- split(ids, raiz)
  asignacion <- list()
  n <- 0L
  for (g in grupos) {
    if (length(g) < 2) next
    sub <- docs[docs$id_documento %in% g, , drop = FALSE]
    # Si un comercio aparece dos veces, se queda con el documento de mayor
    # grado (más pares de alto puntaje).
    grado <- table(c(pares$id_a[pares$id_a %in% g], pares$id_b[pares$id_b %in% g]))
    sub$grado <- as.integer(grado[sub$id_documento]); sub$grado[is.na(sub$grado)] <- 0L
    sub <- sub[order(sub$id_comercio, -sub$grado), , drop = FALSE]
    sub <- sub[!duplicated(sub$id_comercio), , drop = FALSE]
    if (nrow(sub) < 2) next
    n <- n + 1L
    id_grupo <- sprintf("AUTO_%03d", n)
    sub$id_grupo <- id_grupo
    asignacion[[length(asignacion) + 1L]] <- sub
  }
  if (length(asignacion) == 0) {
    return(list(grupos = data.frame(), asignacion = data.frame()))
  }
  asignacion <- do.call(rbind, asignacion)
  resumen <- do.call(rbind, lapply(split(asignacion, asignacion$id_grupo), function(s) {
    data.frame(
      id_grupo = s$id_grupo[1],
      nombre_grupo = s$nombre_limpio[which.max(nchar(s$nombre_limpio))],
      n_comercios = length(unique(s$id_comercio)),
      comercios = paste(sort(unique(s$comercio)), collapse = ", "),
      puntaje_min = min(pares$puntaje[pares$id_a %in% s$id_documento &
                                        pares$id_b %in% s$id_documento], na.rm = TRUE),
      stringsAsFactors = FALSE
    )
  }))
  resumen <- resumen[order(-resumen$n_comercios, resumen$id_grupo), , drop = FALSE]
  list(grupos = resumen, asignacion = asignacion)
}

# -----------------------------------------------------------------------------
# Agrupación temática
# -----------------------------------------------------------------------------

# k-means esférico sobre filas normalizadas de TF-IDF (distancia coseno).
kmeans_esferico <- function(mat, k, max_iter = 50, semilla = 1, n_inicios = 3) {
  set.seed(semilla)
  n <- nrow(mat)
  mejor <- NULL
  for (inicio in seq_len(n_inicios)) {
    centros <- mat[sample.int(n, k), , drop = FALSE]
    centros <- normalizar_filas(centros)
    asignacion <- rep(0L, n)
    for (iter in seq_len(max_iter)) {
      sim <- as.matrix(mat %*% t(centros))
      nueva <- max.col(sim, ties.method = "first")
      if (identical(nueva, asignacion)) break
      asignacion <- nueva
      for (c in seq_len(k)) {
        filas <- which(asignacion == c)
        if (length(filas) == 0) {
          # Reinicia el centro vacío con el documento más lejano.
          dist <- 1 - apply(sim, 1, max)
          centros[c, ] <- mat[which.max(dist), , drop = FALSE]
        } else {
          centros[c, ] <- Matrix::colMeans(mat[filas, , drop = FALSE])
        }
      }
      centros <- normalizar_filas(centros)
    }
    sim <- as.matrix(mat %*% t(centros))
    objetivo <- sum(apply(sim, 1, max))
    if (is.null(mejor) || objetivo > mejor$objetivo) {
      mejor <- list(asignacion = asignacion, centros = centros, objetivo = objetivo,
                    iteraciones = iter)
    }
  }
  mejor
}

# Silueta sobre una muestra usando distancia coseno. Se usa para justificar k.
silueta_coseno <- function(mat, asignacion, muestra = 800, semilla = 1) {
  set.seed(semilla)
  n <- nrow(mat)
  idx <- sample.int(n, min(muestra, n))
  sim <- as.matrix(mat[idx, , drop = FALSE] %*% t(mat))
  dist <- 1 - sim
  s <- numeric(length(idx))
  for (i in seq_along(idx)) {
    propio <- asignacion[idx[i]]
    mismo <- which(asignacion == propio)
    mismo <- setdiff(mismo, idx[i])
    if (length(mismo) == 0) { s[i] <- 0; next }
    a <- mean(dist[i, mismo])
    otros <- setdiff(unique(asignacion), propio)
    b <- min(vapply(otros, function(c) mean(dist[i, which(asignacion == c)]), numeric(1)))
    s[i] <- if (max(a, b) == 0) 0 else (b - a) / max(a, b)
  }
  mean(s)
}

# Términos más representativos de cada centroide.
terminos_tema <- function(centros, vocab, n = 12) {
  lapply(seq_len(nrow(centros)), function(c) {
    valores <- as.vector(centros[c, ])
    names(valores) <- vocab
    head(sort(valores, decreasing = TRUE), n)
  })
}

# Nombres legibles asignados después de revisar los términos y los ejemplos.
NOMBRES_TEMAS <- c(
  "chocolate barra" = "Chocolates en barra y tabletas",
  "chocolate mesa" = "Chocolate de mesa y bebidas",
  "gomitas" = "Gomitas y masmelos",
  "caramelos" = "Caramelos y confites",
  "chicles" = "Chicles y mentas",
  "huevos" = "Huevos, combos y temporada"
)

nombrar_temas <- function(terminos) {
  temas <- list(
    "Chicles y mentas" = c("chicle", "chicles", "menta", "mentol", "mascar"),
    "Chocolate de mesa y bebidas" = c("mesa", "taza", "bebida", "clavos", "canela"),
    "Caramelos y confites" = c("caramelo", "caramelos", "chupeta", "duro", "blando"),
    "Gomitas frutales y ácidas" = c("acidas", "acidos", "gusanos", "frutal", "gelatinas"),
    "Gomitas y masmelos" = c("goma", "gomas", "gomita", "gomitas", "masmelo", "masmelos", "gelatina"),
    "Bombones y estuches" = c("bombon", "bombones", "estuche", "trufa", "trufas"),
    "Chocolates en barra y cacao" = c("barra", "barras", "cacao", "cocoa", "premium"),
    "Chocolates surtidos y regalo" = c("surtido", "surtidos", "regalo", "corazon", "relleno", "rellenos"),
    "Chocolatinas y confites" = c("chocolatina", "chocolatinas", "chocolate", "chocolates", "confite")
  )
  vapply(terminos, function(t) {
    palabras <- names(t)
    puntajes <- vapply(temas, function(claves) {
      sum(vapply(claves, function(clave) any(grepl(paste0("^", clave), palabras)), logical(1)))
    }, integer(1))
    names(temas)[which.max(puntajes)]
  }, character(1))
}

