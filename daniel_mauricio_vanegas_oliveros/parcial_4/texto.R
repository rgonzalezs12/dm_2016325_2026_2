# texto.R - Minería de texto sobre los nombres de los anuncios (Taller 4).
#
# Aquí están TODAS las funciones de texto. La aplicación, reconstruir.R, el
# informe y las pruebas las llaman; ninguno repite este código.
#
#   1. Normalización y tokenización          (clase 22)
#   2. Extracción de atributos con reglas     (clase 22)
#   3. Corrección ortográfica de la consulta  (clase 22: distancia de edición)
#   4. Vectorización: TF-IDF y BM25           (clase 23)
#   5. Buscador: dos estrategias              (clase 23)
#   6. Emparejamiento entre comercios         (clase 23: near-duplicates)
#   7. Grupos: LSA + K-means                  (clases 18b y 23)
#
# Las matrices se guardan dispersas (paquete Matrix). Ninguna función usa
# códigos del sitio, EAN ni la correspondencia manual del Taller 1.

suppressPackageStartupMessages({
  library(Matrix)
  library(stringr)
  library(stringi)
})

# ---- 1. Normalización y tokenización --------------------------------------

# Stopwords revisadas a mano para nombres de productos. Frente a una lista
# general del español se CONSERVAN: "sin" (sin azúcar), "no", "para" y "mini".
# "con" se elimina porque en este corpus solo une ingredientes ("con crema").
STOPWORDS_PRODUCTO <- c("de", "del", "la", "las", "el", "los", "y", "e", "o", "en",
                        "a", "al", "por", "con", "un", "una", "x", "cu", "pn", "lb")

# Tesauro (clase 22): variantes y abreviaturas -> una sola forma. Se aplica igual
# a los anuncios y a la consulta. Las claves van sin tildes y en singular.
TESAURO <- c(
  chocorramo = "chocoramo", choco = "chocolate", achocolatado = "chocolate",
  chocolatoso = "chocolate", cocoa = "cacao", yogurt = "yogur", yoghurt = "yogur",
  cacahuate = "mani", cacahuete = "mani", anacardo = "maranon", merey = "maranon",
  bizcocho = "ponque", pastel = "ponque", pastelito = "ponque", torta = "ponque",
  barrita = "barra", chip = "chispa", trozo = "chispa", mix = "mezcla",
  azucarado = "azucarada", soda = "saltin", cracker = "crackers",
  sardina = "pescado", melocoton = "durazno", avena = "avena",
  desengrasado = "light", lyne = "light", aceituno = "aceituna"
)

# Frases que deben quedar como UN solo token, porque cada palabra por separado
# significa otra cosa ("sin azúcar" no es "azúcar").
FRASES <- c(
  "\\bsin azucar(es)?( (adicionada|anadida|agregada)s?)?\\b" = "sinazucar",
  "\\bsin gluten\\b"                = "singluten",
  "\\buvas? pasas?\\b"              = "pasa",
  "\\bfrut(o|a)s? (del|de) bosque\\b" = "frutosdelbosque",
  "\\bfrut(o|a)s? rojos?\\b"        = "frutosrojos",
  "\\bfrutos? secos?\\b"            = "frutosecos",
  "\\bdulce (de )?leche\\b"         = "dulcedeleche",
  "\\bvan ?camp\\W?s\\b"            = "vancamps",
  "\\bst\\b"                        = "salsa tomate"
)

# Pasa HTML a texto plano. Solo toca los textos que traen etiquetas o entidades.
quitar_html <- function(x) {
  con_html <- !is.na(x) & str_detect(x, "<[^>]+>|&#?\\w+;")
  x[con_html] <- vapply(x[con_html], function(t) {
    t <- str_replace_all(t, "<[^>]+>", " ")
    xml2::xml_text(xml2::read_html(paste0("<p>", t, "</p>"), encoding = "UTF-8"))
  }, character(1), USE.NAMES = FALSE)
  x
}

# Paso 1: caracteres. HTML, Unicode, minúsculas, tildes.
normalizar_caracteres <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- quitar_html(x)
  x <- stri_trans_nfkc(x)
  x <- stri_trans_general(stri_trans_tolower(x, locale = "es"), "Latin-ASCII")
  str_squish(x)
}

# Paso 2: números y unidades. Los números definen la presentación: NO se borran.
#   "1.000 ml" -> "1000 ml"   "1,5 L" -> "1.5 l"   "x450grs" -> "x 450 g"
normalizar_unidades <- function(x) {
  x <- str_replace_all(x, "(?<=\\d)[.,](?=\\d{3}(?!\\d))", "")      # miles
  x <- str_replace_all(x, "(?<=\\d),(?=\\d)", ".")                  # decimales
  x <- str_replace_all(x, "\\bc\\s*[/-]\\s*u\\b|\\bcada (uno|una|unidad)\\b", " cu ")
  x <- str_replace_all(x, "(?<=\\d)(?=[a-z])|(?<=\\b[a-z])(?=\\d)", " ")  # 450g, x450
  x <- str_replace_all(x, "(?<=\\d) ?(kilogramos?|kilos?|kgs?)\\b", " kg")
  x <- str_replace_all(x, "(?<=\\d) ?(gramos?|grs?|gms?|g)\\b", " g")
  x <- str_replace_all(x, "(?<=\\d) ?(mililitros?|mls?|cc|cm3)\\b", " ml")
  x <- str_replace_all(x, "(?<=\\d) ?(litros?|lts?|l)\\b", " l")
  x <- str_replace_all(x, "(?<=\\d) ?(unidades|unidad|unids?|unds?|uds?|uni?)\\b", " und")
  x <- str_replace_all(x, "(?<=\\d) ?(paquetes?|paq|paqs|packs?|sobres?|tabletas?|tabs?|capsulas?)\\b", " paq")
  x <- str_replace_all(x, "(?<=\\d) ?tacos?\\b", " taco")
  str_squish(x)
}

# Texto limpio completo (todavía legible, con todas las palabras).
# frases = FALSE deja "sin azucar" como dos palabras (para mostrar al usuario).
limpiar_texto <- function(x, frases = TRUE) {
  x <- normalizar_unidades(normalizar_caracteres(x))
  x <- str_replace_all(x, "['`´’]", "")                # kellogg's -> kelloggs
  x <- str_replace_all(x, "[^a-z0-9. ]", " ")          # puntuación y emojis
  x <- str_replace_all(x, "(?<!\\d)\\.|\\.(?!\\d)", " ")  # el punto solo en decimales
  x <- str_squish(x)
  if (frases) str_replace_all(x, FRASES) else x
}

# Lematización ligera: solo plural -> singular. No se usa stemming porque recorta
# las marcas (Zucaritas -> zucarit) y junta productos distintos.
EXCEPCIONES_PLURAL <- c("zucaritas", "ducales", "krispis", "flakes", "froot", "loops",
                        "flips", "chokis", "granolitas", "kelloggs", "vancamps",
                        "limoncitas", "crackers", "cookies", "crakenas", "pops",
                        "chocapic", "lays", "frutosrojos", "frutosecos", "gatitos")
singular <- function(tok) {
  toca <- nchar(tok) > 3 & !str_detect(tok, "\\d") & !tok %in% EXCEPCIONES_PLURAL
  y <- tok
  y <- ifelse(toca & str_detect(tok, "[aeiou]ces$"), str_replace(tok, "ces$", "z"), y)
  y <- ifelse(toca & y == tok & str_detect(tok, "[lnrdj]es$"), str_replace(tok, "es$", ""), y)
  y <- ifelse(toca & y == tok & str_detect(tok, "[aeiou]s$"), str_replace(tok, "s$", ""), y)
  y
}

aplicar_tesauro <- function(tok) {
  i <- match(tok, names(TESAURO))
  ifelse(is.na(i), tok, unname(TESAURO[i]))
}

# Tokens de un vector de textos (lista de vectores). Cada paso se puede apagar
# para medir su efecto sobre el vocabulario (sección 4.1 del enunciado).
# Los números con unidad dan dos tokens: "450" y "450g"; así "cereal 450" y
# "cereal 450 gramos" encuentran el mismo anuncio.
tokenizar <- function(x, stopwords = TRUE, lemas = TRUE, tesauro = TRUE,
                      unidades = TRUE, limpiar = TRUE) {
  if (limpiar) x <- limpiar_texto(x)
  if (unidades) {
    x <- str_replace_all(x, "\\b(\\d+(?:\\.\\d+)?) (g|kg|ml|l|und|paq|taco)\\b", "\\1 \\1\\2")
  }
  toks <- str_split(x, "\\s+")
  lapply(toks, function(t) {
    t <- t[nzchar(t)]
    if (stopwords) t <- t[!t %in% STOPWORDS_PRODUCTO]
    if (lemas)     t <- singular(t)
    if (tesauro)   t <- aplicar_tesauro(t)
    t
  })
}

# Cuántas palabras distintas quedan después de cada paso.
efecto_vocabulario <- function(x) {
  crudo <- str_split(str_squish(x), "\\s+")
  n <- function(l) length(unique(unlist(l)))
  m <- function(l) round(mean(lengths(l)), 2)
  pasos <- list(
    "0. Texto original (por espacios)" = crudo,
    "1. HTML, Unicode, minúsculas y tildes" = str_split(normalizar_caracteres(x), "\\s+"),
    "2. Números y unidades" = str_split(normalizar_unidades(normalizar_caracteres(x)), "\\s+"),
    "3. Puntuación y frases" = str_split(limpiar_texto(x), "\\s+"),
    "4. Stopwords revisadas" = tokenizar(x, TRUE, FALSE, FALSE, FALSE),
    "5. Plural a singular" = tokenizar(x, TRUE, TRUE, FALSE, FALSE),
    "6. Tesauro" = tokenizar(x, TRUE, TRUE, TRUE, FALSE),
    "7. Token número+unidad (versión final)" = tokenizar(x)
  )
  data.frame(paso = names(pasos), vocabulario = vapply(pasos, n, 1L),
             tokens_por_anuncio = vapply(pasos, m, 1), row.names = NULL)
}

# ---- 2. Extracción de atributos con reglas --------------------------------

# Lo que NO es de la categoría: los buscadores de los sitios devuelven pañitos,
# juguetes o vasos ante "gansito". Se excluyen del corpus y se reporta cuántos.
REGLA_FUERA_CATEGORIA <- paste0(
  "\\b(pan?itos? (aqua|huggies|pequenin|humedo)|panitos|toallitas|papel higienico|",
  "badminton|juega con|vaso \\d|servilleta|detergente)")
fuera_de_categoria <- function(titulo) {
  str_detect(limpiar_texto(titulo), REGLA_FUERA_CATEGORIA)
}

# -- 2.1 Marca --

# Correcciones a mano del gazetteer: marcas que la regla de mayúsculas del
# Taller 1 dejó incompletas, o que los sitios no escriben en mayúsculas.
ALIAS_MARCAS <- c(
  "special" = "special k", "barra power" = "power k", "cuisine co nbe mp" = "cuisine co",
  "chocorramo" = "chocoramo", "kellogg" = "kelloggs", "camps" = "vancamps"
)
MARCAS_EXTRA <- c("soothgrain", "pomona", "nutra pops", "special k", "power k",
                  "oreo", "noel", "ramo", "cuisine co")
NO_MARCAS <- c("comunican sin ref", "personal choice marca exclusiv", "pequenin", "huggies")
UMBRAL_MARCA <- 0.85   # similitud de Levenshtein (1 - distancia / largo mayor)

# Nombres bien escritos para mostrar en la aplicación.
NOMBRE_MARCA <- c(kelloggs = "Kellogg's", vancamps = "Van Camp's", soothgrain = "SööthGrain",
                  "dona betty" = "Doña Betty", zenu = "Zenú", "cuisine co" = "Cuisine & Co",
                  "saltin noel" = "Saltín Noel", gullon = "Gullón", crakenas = "Crakeñas",
                  nestle = "Nestlé", kuhne = "Kühne")

similitud_lev <- function(a, b) {
  1 - stringdist::stringdist(a, b, method = "lv") / pmax(nchar(a), nchar(b))
}

# Construye el gazetteer con las marcas que aparecen en el corpus y une las
# variantes de escritura con Levenshtein. Devuelve alias -> marca canónica.
construir_gazetteer <- function(marcas, umbral = UMBRAL_MARCA) {
  m <- limpiar_texto(marcas)
  m <- m[nzchar(m)]
  m <- ifelse(m %in% names(ALIAS_MARCAS), ALIAS_MARCAS[m], m)
  frec <- sort(table(m), decreasing = TRUE)
  todas <- unique(c(names(frec), MARCAS_EXTRA))
  todas <- setdiff(todas, NO_MARCAS)

  # Recorre de la más a la menos frecuente: si se parece a una canónica, es alias.
  canon <- character(); alias <- character(); destino <- character()
  for (x in todas) {
    s <- if (length(canon) > 0) similitud_lev(gsub(" ", "", x), gsub(" ", "", canon)) else numeric()
    k <- if (length(s) > 0 && max(s) >= umbral) canon[which.max(s)] else x
    if (k == x) canon <- c(canon, x)
    alias <- c(alias, x); destino <- c(destino, k)
  }
  g <- data.frame(alias = c(alias, names(ALIAS_MARCAS)),
                  marca = c(destino, unname(ALIAS_MARCAS)), stringsAsFactors = FALSE)
  g <- g[!duplicated(g$alias) & g$alias != "camps", ]
  g[order(-nchar(g$alias)), ]
}

nombre_marca <- function(m) {
  ifelse(is.na(m), NA_character_,
         ifelse(m %in% names(NOMBRE_MARCA), NOMBRE_MARCA[m], str_to_title(m)))
}

# Busca marcas del gazetteer en el texto. Si hay varias ("Cono COLOMBINA
# Chocoramo") decide la que el sitio destaca; si no, la más larga.
# Si el nombre no trae ninguna, usa la marca que muestra el sitio; si tampoco,
# prueba una coincidencia aproximada con Levenshtein.
extraer_marca_texto <- function(texto_limpio, marca_sitio, gaz) {
  sitio <- limpiar_texto(marca_sitio)
  sitio <- gaz$marca[match(sitio, gaz$alias)]
  patrones <- paste0("\\b", gaz$alias, "\\b")
  vapply(seq_along(texto_limpio), function(i) {
    hay <- unique(gaz$marca[str_detect(texto_limpio[i], patrones)])
    if (length(hay) > 0) {
      if (!is.na(sitio[i]) && sitio[i] %in% hay) return(sitio[i])
      return(hay[1])
    }
    if (!is.na(sitio[i])) return(sitio[i])
    tok <- str_split(texto_limpio[i], " ")[[1]]
    tok <- tok[nchar(tok) >= 5]
    una <- gaz[!str_detect(gaz$alias, " ") & nchar(gaz$alias) >= 5, ]
    if (length(tok) == 0 || nrow(una) == 0) return(NA_character_)
    s <- outer(tok, una$alias, similitud_lev)
    if (max(s) >= UMBRAL_MARCA) una$marca[which(s == max(s), arr.ind = TRUE)[1, 2]] else NA_character_
  }, character(1))
}

# -- 2.2 Contenido y número de unidades --

NUM <- "(\\d+(?:\\.\\d+)?)"
MIN_POR_UNIDAD <- 10   # g o mL: por debajo no es creíble que sea el total

# Un solo producto (sin combos). Entra el texto con unidades ya normalizadas.
contenido_simple <- function(t) {
  vacio <- list(contenido = NA_real_, unidad = NA_character_, unidades = 1, declaradas = 0L)

  # "11 g de proteína" es un dato nutricional, no el contenido.
  t <- str_replace_all(t, paste0(NUM, " g (de )?(proteina|azucar|fibra)"), " ")

  med <- str_match_all(t, paste0(NUM, " (kg|g|ml|l)\\b"))[[1]]
  val <- as.numeric(med[, 2]) * ifelse(med[, 3] %in% c("kg", "l"), 1000, 1)
  uni <- ifelse(med[, 3] %in% c("kg", "g"), "g", "mL")

  # Unidades: "6 und", "8 paq", "5 taco", "pack x 3", "2 x 190 g".
  cnt <- as.numeric(str_match_all(t, "\\b(\\d+) (?:und|paq|taco)\\b")[[1]][, 2])
  solo <- as.numeric(str_match(t, "\\b(?:pack|caja|kit) (?:de )?x? ?(\\d+)\\b(?! ?(?:g|kg|ml|l)\\b)")[, 2])
  mult <- as.numeric(str_match(t, "\\b(\\d+) x \\d+(?:\\.\\d+)? (?:g|kg|ml|l)\\b")[, 2])
  n <- 1
  if (length(cnt) > 0) n <- cnt[1] else if (!is.na(solo)) n <- solo else if (!is.na(mult)) n <- mult
  # "2 packs x 12 und": se multiplican. "x18und (2 und)" no es un paquete de paquetes.
  if (str_detect(t, "\\b\\d+ paq x \\d+ und")) n <- prod(cnt[1:2])
  declaradas <- as.integer(length(cnt) > 0 || !is.na(solo) || !is.na(mult))

  if (length(val) == 0) {
    if (n > 1) return(list(contenido = n, unidad = "unidad", unidades = n, declaradas = 1L))
    return(vacio)
  }

  # Con varios pesos: si uno es "unidades x peso de cada una", ese es el total.
  v <- val[length(val)]
  if (length(val) > 1 && n > 1) {
    tot <- val[vapply(val, function(a) any(abs(val[val != a] * n - a) < 0.5), logical(1))]
    if (length(tot) > 0) return(list(contenido = tot[1], unidad = uni[1], unidades = n, declaradas = 1L))
  }

  # ¿El peso es de cada unidad o del paquete? Es de cada unidad cuando:
  por_unidad <- n > 1 && (
    str_detect(t, "\\bcu\\b") ||                                        # "65 g c/u"
    str_detect(t, "\\b(und|paq|\\d) de \\d+(\\.\\d+)? (g|kg|ml|l)\\b") ||   # "2 und de 400 g"
    str_detect(t, "\\b\\d+(\\.\\d+)? (g|kg|ml|l) x \\d+ und\\b") ||          # "160 g x 4 und"
    (length(cnt) == 0 && is.na(solo) && !is.na(mult)) ||                # "2 x 190 g"
    v / n < MIN_POR_UNIDAD)                                             # "6 und x 23 g"
  # En "2 packs x 12 und x 432 g c/u" el peso es de cada pack.
  k <- if (str_detect(t, "\\b\\d+ paq x \\d+ und")) cnt[1] else n
  list(contenido = if (por_unidad) v * k else v, unidad = uni[length(uni)],
       unidades = n, declaradas = declaradas)
}

# Vectorizada. Los combos ("A + B") se leen por partes y se suman.
extraer_contenido <- function(titulo) {
  partes <- str_split(normalizar_caracteres(titulo), "\\s\\+\\s")
  filas <- lapply(partes, function(p) {
    p <- normalizar_unidades(p)
    p <- str_squish(str_replace_all(p, "[^a-z0-9. ]", " "))
    r <- lapply(p, contenido_simple)
    if (length(r) == 1) return(c(r[[1]], combo = 0L))
    cont <- vapply(r, `[[`, 1, "contenido"); un <- vapply(r, `[[`, "", "unidad")
    ok <- length(unique(un)) == 1 && !anyNA(un)
    list(contenido = if (ok) sum(cont) else NA_real_, unidad = if (ok) un[1] else NA_character_,
         unidades = sum(vapply(r, function(z) as.numeric(z$unidades), 1)), declaradas = 1L, combo = 1L)
  })
  data.frame(
    contenido_total = vapply(filas, function(z) as.numeric(z$contenido), 1),
    unidad_medida = vapply(filas, `[[`, "", "unidad"),
    unidades_paquete = vapply(filas, function(z) as.numeric(z$unidades), 1),
    unidades_declaradas = vapply(filas, function(z) as.integer(z$declaradas), 1L),
    es_combo = vapply(filas, function(z) as.integer(z$combo), 1L))
}

# -- 2.3 Tipo de producto y variante --

# La primera regla que se cumple gana (de la más a la menos específica).
TIPOS <- c(
  "cono"          = "\\bcono\\b",
  "bombon"        = "\\bbombon\\b",
  "brownie"       = "\\bbrownie",
  "esquina"       = "\\besquinas?\\b",
  "granola"       = "\\bgranola\\b",
  "barra"         = "\\bbarr(a|as|ita|itas)\\b(?!.*zombie)",
  "ponque"        = "\\b(ponque|bizcocho|tajada|gansito|chocoramo|chocorramo|zombie)\\b",
  "cereal"        = "\\bcereal\\b(?!es)",
  "wafer"         = "\\bwafer\\b",
  "galleta"       = "\\b(galletas?|crackers|saltin)\\b",
  "pan"           = "\\bpancitos?\\b",
  "atun"          = "\\batun\\b",
  "pescado"       = "\\b(pescado|sardinas?|mejillon(es)?|salmon)\\b",
  "verdura"       = "\\b(maiz tierno|maiz (san jorge|zenu)|arvejas?|frijol(es)?|aceitunas?|pepinillos?|tomate de cecco|antipasto)\\b",
  "frutos_secos"  = "\\b(frutosecos|mani|nueces|mezcla|almendras?|maranones|pasas?|arandanos?|silveste|drupis)\\b"
)
extraer_tipo <- function(texto_limpio) {
  r <- rep(NA_character_, length(texto_limpio))
  for (k in names(TIPOS)) {
    r[is.na(r) & str_detect(texto_limpio, TIPOS[[k]])] <- k
  }
  r
}

# Gazetteer de variantes: sabores, ingredientes, versiones y medios de cobertura
# (en conservas). Son lemas, como los que entrega tokenizar().
VARIANTES <- c(
  "chocolate", "vainilla", "fresa", "arequipe", "limon", "frambuesa", "coco", "miel",
  "mani", "nuez", "almendra", "maranon", "arandano", "pasa", "avellana", "pecan",
  "pistachio", "manzana", "banana", "maracuya", "uchuva", "moccachino", "caramelo",
  "dulcedeleche", "frutosrojos", "frutosdelbosque", "cacao", "yogur", "queso",
  "mantequilla", "semilla", "chia", "cereal_fusion", "maiz", "pretzel", "mermelada",
  "masmelo", "surtido", "sinazucar", "singluten", "integral", "fibra", "mini", "miti",
  "zombie", "avena", "tropical", "estevia", "agua", "aceite", "oliva", "tomate",
  "escabeche", "tocino", "pimiento", "blanco", "golden", "mejillon", "salmon",
  "azucarada", "nogal", "jara", "rumbera", "campo", "cocuy", "ciruela", "selecto",
  "zanahoria", "manzana", "agridulce", "verde"
)
# Palabras del gazetteer que en ese tipo de producto no distinguen nada.
BASE_TIPO <- list(
  frutos_secos = c("mani", "nuez"),
  cereal       = c("maiz", "azucarada"),
  barra        = character(),
  ponque       = c("chocolate", "mermelada"),
  esquina      = "chocolate",
  galleta      = character()
)
# La línea de producto ya dice el sabor aunque el anuncio no lo repita.
VARIANTE_IMPLICITA <- c(chocapic = "chocolate", krispis = "chocolate")

extraer_variante <- function(tokens, titulo_limpio) {
  vapply(seq_along(tokens), function(i) {
    t <- tokens[[i]]
    v <- intersect(t, VARIANTES)
    v <- union(v, unname(VARIANTE_IMPLICITA[intersect(t, names(VARIANTE_IMPLICITA))]))
    # "fusión de cereales" es un sabor; "maíz tierno" es el producto, no un sabor.
    if (str_detect(titulo_limpio[i], "fusion (de )?cereales")) v <- c(v, "fusioncereal")
    if (length(v) == 0) NA_character_ else paste(sort(unique(v)), collapse = "+")
  }, character(1))
}

# Nombre legible de la variante para la aplicación.
variante_legible <- function(v) {
  cambios <- c(sinazucar = "sin azúcar", singluten = "sin gluten", dulcedeleche = "dulce de leche",
               frutosrojos = "frutos rojos", frutosdelbosque = "frutos del bosque",
               fusioncereal = "fusión de cereales", maranon = "marañón", mani = "maní",
               arandano = "arándano", limon = "limón", salmon = "salmón", "\\+" = ", ")
  ifelse(is.na(v), NA_character_, str_replace_all(v, cambios))
}

# Todos los atributos de una tabla de anuncios (titulo, marca_sitio).
extraer_atributos <- function(titulo, marca_sitio, gaz) {
  limpio <- limpiar_texto(titulo)
  toks   <- tokenizar(titulo)
  cont   <- extraer_contenido(titulo)
  data.frame(marca = extraer_marca_texto(limpio, marca_sitio, gaz),
             tipo = extraer_tipo(limpio), cont,
             variante = extraer_variante(toks, limpio), stringsAsFactors = FALSE)
}

# ---- 3. Corrección ortográfica de la consulta -----------------------------

# Palabras correctas que no están en el corpus: no se deben "corregir" hacia un
# producto de la categoría (cerveza no es cereza).
PALABRAS_VALIDAS <- c(
  "champu", "shampoo", "anticaspa", "jabon", "cerveza", "arroz", "pasta", "carne",
  "pollo", "huevo", "huevos", "cafe", "vino", "gaseosa", "jugo", "panal", "panales",
  "humedo", "humedos", "panitos", "toallas", "crema", "protector", "solar", "papas",
  "barato", "barata", "grande", "pequeno", "pequena", "familiar", "economico",
  "desayuno", "lonchera", "saludable", "proteina", "perro", "gato", "queso", "leche",
  "sopa", "salsa", "sal", "aceite", "harina", "frijol", "lenteja", "lentejas", "azucar",
  "panela", "mantequilla", "margarina", "jamon", "salchicha", "detergente", "cepillo",
  "vaso", "vasos", "plato", "platos", "servilleta", "servilletas", "juguete", "cuaderno",
  "helado", "fruta", "verdura", "tomate", "cebolla", "papa", "limon", "naranja", "cereza")

# Vocabulario de referencia con su frecuencia: palabras del corpus tal como se
# escriben (sin tildes), marcas y claves del tesauro.
vocabulario_correccion <- function(textos, gaz) {
  pal <- unlist(str_split(limpiar_texto(textos, frases = FALSE), "\\s+"))
  pal <- pal[str_detect(pal, "^[a-z]{3,}$")]
  f <- table(pal)
  v <- data.frame(palabra = names(f), frec = as.integer(f), stringsAsFactors = FALSE)
  extra <- setdiff(c(unlist(str_split(gaz$alias, " ")), names(TESAURO)), v$palabra)
  extra <- extra[nchar(extra) >= 3]
  rbind(v, data.frame(palabra = extra, frec = rep(1L, length(extra)), stringsAsFactors = FALSE))
}

# Distancia máxima: 1 error en palabras de 4 a 6 letras, 2 desde 7.
distancia_maxima <- function(n) ifelse(n < 4, 0L, ifelse(n <= 6, 1L, 2L))

# No se toca: números, palabras con dígitos, de menos de 4 letras, del
# vocabulario (incluye todas las marcas) o de PALABRAS_VALIDAS.
corregir_consulta <- function(consulta, vocab) {
  limpio <- limpiar_texto(consulta, frases = FALSE)
  toks <- str_split(limpio, "\\s+")[[1]]
  toks <- toks[nzchar(toks)]
  conocidas <- c(vocab$palabra, PALABRAS_VALIDAS)
  conocidas <- union(conocidas, singular(conocidas))

  nuevo <- vapply(toks, function(t) {
    if (!str_detect(t, "^[a-z]+$") || nchar(t) < 4) return(t)
    if (t %in% conocidas || singular(t) %in% conocidas) return(t)
    # "osa": Levenshtein que cuenta como un solo error el intercambio de letras.
    d <- stringdist::stringdist(t, vocab$palabra, method = "osa")
    ok <- d <= distancia_maxima(nchar(t)) & nchar(vocab$palabra) >= 4
    if (!any(ok)) return(t)
    cand <- vocab[ok, ]; cand$d <- d[ok]
    cand$ini <- substr(cand$palabra, 1, 1) != substr(t, 1, 1)
    cand[order(cand$d, cand$ini, -cand$frec), "palabra"][1]
  }, character(1), USE.NAMES = FALSE)

  list(original = consulta, normalizada = paste(toks, collapse = " "),
       corregida = paste(nuevo, collapse = " "), cambio = !identical(nuevo, toks))
}

# ---- 4. Vectorización -----------------------------------------------------

# Matriz documento-término dispersa a partir de una lista de tokens.
matriz_conteos <- function(tokens, vocab = NULL, min_df = 1, max_df = 1) {
  if (is.null(vocab)) {
    df <- table(unlist(lapply(tokens, unique)))
    vocab <- sort(names(df)[df >= min_df & df <= max_df * length(tokens)])
  }
  i <- rep(seq_along(tokens), lengths(tokens))
  j <- match(unlist(tokens), vocab)
  ok <- !is.na(j)
  sparseMatrix(i = i[ok], j = j[ok], x = 1,
               dims = c(length(tokens), length(vocab)), dimnames = list(NULL, vocab))
}

# N-gramas de caracteres dentro de cada palabra ("_oreo_" -> _or, ore, reo, eo_).
ngramas_caracteres <- function(tokens, n = 3:4) {
  lapply(tokens, function(t) {
    t <- t[nzchar(t)]
    if (length(t) == 0) return(character())
    w <- paste0("_", t, "_")
    unlist(lapply(n, function(k) unlist(lapply(w, function(p) {
      if (nchar(p) < k) return(p)
      substring(p, 1:(nchar(p) - k + 1), k:nchar(p))
    }))))
  })
}

norma_filas <- function(M) {
  l <- sqrt(Matrix::rowSums(M^2)); l[l == 0] <- 1
  Diagonal(x = 1 / l) %*% M
}

# TF-IDF con filas de norma 1: el producto punto es la similitud coseno.
ajustar_tfidf <- function(tokens, min_df = 1, max_df = 1) {
  X <- matriz_conteos(tokens, min_df = min_df, max_df = max_df)
  idf <- log((1 + nrow(X)) / (1 + Matrix::colSums(X > 0))) + 1
  W <- as(norma_filas(X %*% Diagonal(x = idf)), "CsparseMatrix")
  colnames(W) <- colnames(X)
  list(vocab = colnames(X), idf = idf, X = W)
}
transformar_tfidf <- function(m, tokens) {
  norma_filas(matriz_conteos(tokens, vocab = m$vocab) %*% Diagonal(x = m$idf))
}

# BM25: el peso de cada término en cada documento no depende de la consulta, así
# que se calcula una vez y buscar es sumar columnas.
ajustar_bm25 <- function(tokens, k1 = 1.2, b = 0.75) {
  X <- matriz_conteos(tokens)
  N <- nrow(X); df <- Matrix::colSums(X > 0)
  idf <- log(1 + (N - df + 0.5) / (df + 0.5))
  largo <- lengths(tokens); K <- k1 * (1 - b + b * largo / mean(largo))
  W <- as(X, "TsparseMatrix")
  W@x <- W@x * (k1 + 1) / (W@x + K[W@i + 1]) * idf[W@j + 1]
  list(vocab = colnames(X), idf = idf, idf_max = log(1 + (N + 0.5) / 0.5),
       W = as(W, "CsparseMatrix"), k1 = k1, b = b)
}

resumen_matriz <- function(X, nombre) {
  data.frame(representacion = nombre, documentos = nrow(X), vocabulario = ncol(X),
             distintas_de_cero = length(X@x),
             densidad_pct = round(100 * length(X@x) / prod(dim(X)), 2),
             MB = round(as.numeric(object.size(X)) / 1024^2, 2))
}

# ---- 5. Buscador ----------------------------------------------------------

ESTRATEGIAS <- c("BM25 (palabras)" = "bm25",
                 "Híbrida (n-gramas de caracteres + atributos)" = "hibrida")

PESO_TEXTO <- 0.7          # híbrida: 0,7 texto + 0,3 atributos
MIN_COBERTURA <- 0.35      # BM25: parte mínima de la consulta que debe coincidir
MIN_COSENO <- 0.20         # híbrida: coseno mínimo si alguna palabra es del corpus
MIN_COSENO_AJENO <- 0.40   # híbrida: coseno mínimo si ninguna palabra lo es (ej.: palabras pegadas)

es_texto <- function(tok) !str_detect(tok, "^\\d")

# Atributos que el usuario escribió en la consulta.
atributos_consulta <- function(texto, gaz) {
  a <- extraer_atributos(texto, NA_character_, gaz)
  sueltos <- as.numeric(str_match_all(limpiar_texto(texto), "(?<![\\d.])(\\d{2,4})(?![\\d.])")[[1]][, 2])
  a$numero <- if (is.na(a$contenido_total) && length(sueltos) > 0) sueltos[1] else NA_real_
  a
}

# Proporción de los atributos pedidos que el anuncio cumple (0 a 1).
puntaje_atributos <- function(q, atr) {
  partes <- list()
  if (!is.na(q$marca)) partes$marca <- atr$marca %in% q$marca
  if (!is.na(q$contenido_total)) {
    partes$contenido <- !is.na(atr$contenido_total) & atr$unidad_medida %in% q$unidad_medida &
      abs(atr$contenido_total - q$contenido_total) <= 0.01 * q$contenido_total
  } else if (!is.na(q$numero)) {
    partes$contenido <- !is.na(atr$contenido_total) & atr$contenido_total == q$numero
  }
  if (q$unidades_declaradas == 1 && !is.na(q$unidades_paquete)) {
    partes$unidades <- atr$unidades_paquete == q$unidades_paquete
  }
  if (length(partes) == 0) return(NULL)
  rowMeans(do.call(cbind, partes) * 1)
}

# Ordena los anuncios del más al menos parecido a la consulta.
#   modelo: lista creada por construir_modelo()
#   filtro: ids permitidos (filtros del panel lateral); NULL = todos
# Devuelve 0 filas si la consulta está vacía o nada supera el mínimo.
buscar <- function(consulta, modelo, estrategia = c("bm25", "hibrida"), n = 10, filtro = NULL) {
  estrategia <- match.arg(estrategia)
  vacio <- data.frame(posicion = integer(), id_anuncio = integer(), puntaje = numeric())
  toks <- unique(tokenizar(consulta)[[1]])
  # Una consulta de solo números no describe un producto.
  if (length(toks) == 0 || !any(es_texto(toks))) return(vacio)

  # Palabras correctas de otra categoría ("champú", "protector solar"): no hay
  # nada que mostrar, aunque compartan letras con algún producto.
  conocida <- toks[es_texto(toks)] %in% modelo$bm25$vocab
  if (!any(conocida) && any(toks %in% singular(PALABRAS_VALIDAS))) return(vacio)

  if (estrategia == "bm25") {
    m <- modelo$bm25
    j <- match(toks, m$vocab); en <- !is.na(j)
    if (!any(en & es_texto(toks))) return(vacio)
    S <- m$W[, j[en], drop = FALSE]
    puntaje <- as.numeric(Matrix::rowSums(S))
    # Cobertura: peso (IDF) de los términos que coinciden sobre el de toda la
    # consulta. Una palabra desconocida pesa lo máximo: si falta, se nota.
    idf_q <- ifelse(en, m$idf[j], m$idf_max)
    cob <- as.numeric((S > 0) %*% idf_q[en]) / sum(idf_q)
    con_texto <- Matrix::rowSums(S[, es_texto(toks[en]), drop = FALSE] > 0) > 0
    valido <- con_texto & cob >= MIN_COBERTURA
  } else {
    texto <- toks[es_texto(toks)]
    v <- transformar_tfidf(modelo$car, ngramas_caracteres(list(texto)))
    cos <- as.numeric(modelo$car$X %*% Matrix::t(v))
    atr <- puntaje_atributos(atributos_consulta(consulta, modelo$gazetteer), modelo$atributos)
    puntaje <- if (is.null(atr)) cos else PESO_TEXTO * cos + (1 - PESO_TEXTO) * atr
    # "pañitos" y "Manitoba" comparten trigramas sin tener relación: si ninguna
    # palabra de la consulta está en el corpus se exige más parecido.
    valido <- cos >= if (any(conocida)) MIN_COSENO else MIN_COSENO_AJENO
  }

  ids <- modelo$anuncios$id_anuncio
  if (!is.null(filtro)) valido <- valido & ids %in% filtro
  if (!any(valido)) return(vacio)
  o <- which(valido)
  o <- head(o[order(-puntaje[o], ids[o])], n)
  data.frame(posicion = seq_along(o), id_anuncio = ids[o], puntaje = round(puntaje[o], 4))
}

# ¿Qué anuncios cumplen TODO lo que pidió la consulta (marca, contenido, unidades,
# tipo y variante)? Se usa para elegir el más barato: entre los resultados de
# "granola tosh almendras 300 g" no debe ganar una granola de semillas.
cumple_consulta <- function(consulta, modelo, ids) {
  if (length(ids) == 0) return(logical())
  q <- atributos_consulta(consulta, modelo$gazetteer)
  a <- modelo$atributos[match(ids, modelo$atributos$id_anuncio), ]
  ok <- rep(TRUE, length(ids))
  p <- puntaje_atributos(q, a)
  if (!is.null(p)) ok <- ok & p == 1
  if (!is.na(q$tipo)) ok <- ok & a$tipo %in% q$tipo
  if (!is.na(q$variante)) {
    pide <- str_split(q$variante, "\\+")[[1]]
    ok <- ok & vapply(seq_along(ids), function(i) {
      tiene <- if (is.na(a$variante[i])) character() else str_split(a$variante[i], "\\+")[[1]]
      all(setdiff(pide, BASE_TIPO[[if (is.na(a$tipo[i])) "otro" else a$tipo[i]]]) %in% tiene)
    }, logical(1))
  }
  ok
}

# Marca la opción con menor precio por unidad de contenido, por separado para
# cada unidad (no se comparan COP/g con COP/unidad).
marcar_mas_barato <- function(precio_unitario, unidad) {
  r <- rep(FALSE, length(precio_unitario))
  for (u in unique(unidad[!is.na(unidad)])) {
    i <- which(unidad == u & !is.na(precio_unitario))
    if (length(i) > 0) r[i[precio_unitario[i] == min(precio_unitario[i])]] <- TRUE
  }
  r
}

# ---- 6. Emparejamiento entre comercios ------------------------------------

METODO_PARES <- "coseno de n-gramas + reglas de atributos"
PESO_COSENO <- 0.5
UMBRAL_PARES <- 0.70       # se justifica en el informe con la curva P/R/F1
MIN_JACCARD_VARIANTE <- 0.6

# Jaccard entre dos variantes, quitando las palabras que ese tipo da por hechas.
jaccard_variante <- function(v1, v2, tipo) {
  s <- function(v) setdiff(if (is.na(v)) character() else str_split(v, "\\+")[[1]], BASE_TIPO[[tipo]])
  if (is.na(tipo)) tipo <- "otro"
  a <- s(v1); b <- s(v2)
  if (length(a) == 0 && length(b) == 0) return(1)
  length(intersect(a, b)) / length(union(a, b))
}

# Reglas: la misma presentación exige misma marca, tipo, contenido, número de
# unidades y variante. Un número de unidades que un anuncio no declara no puede
# contradecir al otro. x, y: filas de atributos. Devuelve el motivo del rechazo.
motivo_rechazo <- function(x, y) {
  if (is.na(x$marca) || is.na(y$marca)) return("marca desconocida")
  if (x$marca != y$marca) return("marca distinta")
  if (x$es_combo != y$es_combo) return("uno es combo")
  if (!is.na(x$tipo) && !is.na(y$tipo) && x$tipo != y$tipo) return("tipo distinto")
  if (is.na(x$contenido_total) || is.na(y$contenido_total)) return("contenido desconocido")
  if (x$unidad_medida != y$unidad_medida ||
      abs(x$contenido_total - y$contenido_total) > 0.01 * max(x$contenido_total, y$contenido_total))
    return("contenido distinto")
  if (x$unidades_declaradas == 1 && y$unidades_declaradas == 1 &&
      x$unidades_paquete != y$unidades_paquete) return("unidades distintas")
  if (jaccard_variante(x$variante, y$variante, x$tipo) < MIN_JACCARD_VARIANTE) return("variante distinta")
  NA_character_
}

# Puntúa todos los pares de comercios distintos que cumplen las reglas.
# usar_reglas = FALSE deja solo la similitud de texto (línea base del informe).
puntuar_pares <- function(atr, X, usar_reglas = TRUE, min_coseno = 0.1) {
  S <- as(Matrix::tcrossprod(X), "TsparseMatrix")
  p <- data.frame(i = S@i + 1L, j = S@j + 1L, coseno = S@x)
  p <- p[p$i < p$j & p$coseno >= min_coseno, ]
  p <- p[atr$comercio[p$i] != atr$comercio[p$j], ]
  if (usar_reglas) {
    # Filtro vectorizado por marca antes de las reglas (mucho más rápido).
    p <- p[!is.na(atr$marca[p$i]) & atr$marca[p$i] == atr$marca[p$j] & !is.na(atr$marca[p$j]), ]
  }
  if (nrow(p) == 0) return(cbind(p, jaccard = numeric(), puntaje = numeric()))
  if (usar_reglas) {
    mot <- vapply(seq_len(nrow(p)), function(k) motivo_rechazo(atr[p$i[k], ], atr[p$j[k], ]), "")
    p <- p[is.na(mot), ]
    if (nrow(p) == 0) return(cbind(p, jaccard = numeric(), puntaje = numeric()))
    p$jaccard <- mapply(function(a, b) jaccard_variante(atr$variante[a], atr$variante[b], atr$tipo[a]), p$i, p$j)
    p$puntaje <- PESO_COSENO * p$coseno + (1 - PESO_COSENO) * p$jaccard
  } else {
    p$jaccard <- NA_real_; p$puntaje <- p$coseno
  }
  p
}

# De los pares puntuados deja, para cada anuncio y comercio, la mejor opción
# cuando es mutua: a es la mejor de b y b es la mejor de a.
mejores_mutuos <- function(p, atr, umbral = UMBRAL_PARES) {
  p <- p[p$puntaje >= umbral, ]
  if (nrow(p) == 0) return(p)
  ca <- paste(p$i, atr$comercio[p$j]); cb <- paste(p$j, atr$comercio[p$i])
  mejor <- function(clave) ave(p$puntaje, clave, FUN = max)
  p <- p[p$puntaje == mejor(ca) & p$puntaje == mejor(cb), ]
  p <- p[order(-p$puntaje, p$i, p$j), ]
  ca <- paste(p$i, atr$comercio[p$j]); cb <- paste(p$j, atr$comercio[p$i])
  p[!duplicated(ca) & !duplicated(cb), ]   # empates: queda el primero
}

# atr: id_anuncio, comercio y atributos, en el mismo orden que las filas de X.
emparejar <- function(atr, X, umbral = UMBRAL_PARES, usar_reglas = TRUE) {
  p <- mejores_mutuos(puntuar_pares(atr, X, usar_reglas), atr, umbral)
  a <- pmin(atr$id_anuncio[p$i], atr$id_anuncio[p$j]); b <- pmax(atr$id_anuncio[p$i], atr$id_anuncio[p$j])
  data.frame(id_a = a, id_b = b, coseno = round(p$coseno, 4), jaccard = round(p$jaccard, 4),
             puntaje = round(p$puntaje, 4))
}

# Precisión, exhaustividad y F1 contra pares de referencia (id_a < id_b).
# Solo se juzgan los pares cuyos DOS anuncios están en la referencia o en los
# que la referencia dice cuál era la pareja correcta en ese otro comercio.
evaluar_pares <- function(prop, ref, comercio) {
  clave <- function(d) paste(d$id_a, d$id_b)
  con <- function(id, otro) paste(id, comercio[as.character(otro)])
  conocidos <- c(con(ref$id_a, ref$id_b), con(ref$id_b, ref$id_a))
  juzgable <- con(prop$id_a, prop$id_b) %in% conocidos | con(prop$id_b, prop$id_a) %in% conocidos
  q <- prop[juzgable, ]
  vp <- sum(clave(q) %in% clave(ref)); fp <- nrow(q) - vp; fn <- nrow(ref) - vp
  pr <- if (vp + fp > 0) vp / (vp + fp) else NA_real_; re <- vp / nrow(ref)
  data.frame(referencia = nrow(ref), propuestos = nrow(q), VP = vp, FP = fp, FN = fn,
             precision = round(pr, 3), recall = round(re, 3),
             F1 = round(if (!is.na(pr) && pr + re > 0) 2 * pr * re / (pr + re) else 0, 3))
}

# ---- 7. Grupos por temas: LSA + K-means -----------------------------------

SEMILLA <- 2026
K_GRUPOS <- 11
DIM_LSA <- 20

# Para los temas se quitan marcas y números: si no, K-means agrupa por marca
# (todo lo de Tosh junto) y no por clase de producto.
# En cambio se agrega el tipo de producto que leyeron las reglas: sin él,
# "Gansito GANSITO x6und" se quedaría sin palabras al quitar la marca.
tokens_tema <- function(titulos, tipos, gaz) {
  toks <- tokenizar(titulos, unidades = FALSE)
  de_marca <- unique(singular(unlist(str_split(gaz$alias, " "))))
  de_marca <- setdiff(aplicar_tesauro(de_marca), c(VARIANTES, "barra", "cereal"))
  tipos <- str_replace(tipos, "frutos_secos", "frutosecos")
  Map(function(t, tipo) {
    t <- t[es_texto(t) & !t %in% c(de_marca, "g", "und", "taco", "paq", "kg", "ml", "l")]
    if (is.na(tipo)) t else union(t, tipo)
  }, toks, tipos)
}

# LSA: SVD truncada de la matriz TF-IDF. Las coordenadas se normalizan para que
# la distancia euclidiana de K-means ordene igual que el coseno (clase 23).
ajustar_lsa <- function(X, k = DIM_LSA) {
  set.seed(SEMILLA)
  nv <- min(k, min(dim(X)) - 1)
  # irlba calcula solo las primeras dimensiones sin volver densa la matriz. Con
  # corpus diminutos (las pruebas) se usa la SVD completa.
  s <- if (nv < min(dim(X)) / 2) irlba::irlba(X, nv = nv) else svd(as.matrix(X), nu = nv, nv = nv)
  s$d <- s$d[seq_len(nv)]
  D <- s$u %*% diag(s$d)
  l <- sqrt(rowSums(D^2)); l[l < 1e-9] <- 1
  list(docs = D / l, d = s$d, v = s$v)
}

ajustar_kmeans <- function(docs, k = K_GRUPOS) {
  set.seed(SEMILLA)
  # Con 50 inicios a veces quedaba en una solución peor (brownies junto al maní).
  # Con 300 se llega a la misma inercia con distintas semillas.
  stats::kmeans(docs, centers = k, nstart = 300, iter.max = 100)
}

# Silueta media e inercia para varios K (justifica el número de grupos).
comparar_k <- function(docs, ks = 4:15) {
  d <- stats::dist(docs)
  do.call(rbind, lapply(ks, function(k) {
    km <- ajustar_kmeans(docs, k)
    data.frame(k = k, inercia = round(km$tot.withinss, 1),
               silueta = round(mean(cluster::silhouette(km$cluster, d)[, 3]), 3),
               grupo_menor = min(km$size), grupo_mayor = max(km$size))
  }))
}

# Términos con mayor TF-IDF promedio en cada grupo.
terminos_grupo <- function(X, grupo, n = 8) {
  lapply(sort(unique(grupo)), function(g) {
    m <- Matrix::colMeans(X[grupo == g, , drop = FALSE])
    names(sort(m, decreasing = TRUE))[seq_len(min(n, sum(m > 0)))]
  })
}

# El nombre del grupo lo pone el analista en nombres_grupos.csv, según su
# término principal. Si el término no está en el archivo se usan dos términos.
nombrar_grupos <- function(terminos, archivo = "nombres_grupos.csv") {
  auto <- vapply(terminos, function(t) str_to_sentence(paste(head(t, 2), collapse = " y ")), "")
  if (!file.exists(archivo)) return(make.unique(auto, " "))
  tab <- utils::read.csv(archivo, fileEncoding = "UTF-8", stringsAsFactors = FALSE)
  nom <- vapply(seq_along(terminos), function(i) {
    k <- match(paste(head(terminos[[i]], 2), collapse = " "), tab$terminos)
    if (is.na(k)) k <- match(terminos[[i]][1], tab$terminos)
    if (is.na(k)) auto[i] else tab$nombre[k]
  }, "")
  make.unique(nom, " ")
}

# ---- 8. Todo junto --------------------------------------------------------

# anuncios: id_anuncio, comercio, titulo, marca_sitio (solo los de la categoría).
# Devuelve el objeto que la aplicación carga desde objetos/modelo_texto.rds.
construir_modelo <- function(anuncios, archivo_nombres = "nombres_grupos.csv", k = K_GRUPOS) {
  gaz  <- construir_gazetteer(anuncios$marca_sitio)
  atr  <- cbind(anuncios[, c("id_anuncio", "comercio")],
                extraer_atributos(anuncios$titulo, anuncios$marca_sitio, gaz))
  # La marca puede faltar en el nombre (Jumbo la muestra aparte): se agrega.
  toks <- tokenizar(anuncios$titulo)
  toks <- Map(function(t, m) if (is.na(m)) t else c(t, setdiff(tokenizar(m)[[1]], t)), toks, atr$marca)
  texto <- lapply(toks, function(t) t[es_texto(t)])

  bm25 <- ajustar_bm25(toks)
  pal  <- ajustar_tfidf(toks)
  # min_df = 1: en nombres de 7 palabras, una palabra que aparece una sola vez
  # ("escabeche") es justo la que identifica el producto. El IDF ya la pondera.
  car  <- ajustar_tfidf(ngramas_caracteres(texto))

  tema <- ajustar_tfidf(tokens_tema(anuncios$titulo, atr$tipo, gaz), min_df = 3, max_df = 0.5)
  # Un anuncio sin ninguna palabra del vocabulario de temas no se parece a nadie:
  # K-means lo pondría en cualquier grupo, así que va a uno aparte.
  hay  <- Matrix::rowSums(tema$X) > 0
  lsa  <- ajustar_lsa(tema$X[hay, , drop = FALSE])
  km   <- ajustar_kmeans(lsa$docs, k)
  grupo <- rep(k + 1L, nrow(anuncios)); grupo[hay] <- km$cluster
  term <- terminos_grupo(tema$X[hay, , drop = FALSE], km$cluster)
  nombres <- nombrar_grupos(term, archivo_nombres)
  term <- vapply(term, paste, "", collapse = ", ")
  if (any(!hay)) { term <- c(term, "(sin palabras en común)"); nombres <- c(nombres, "Sin grupo claro") }

  list(version = 1L, creado = format(Sys.time(), "%Y-%m-%d %H:%M:%S", tz = "America/Bogota"),
       anuncios = anuncios[, c("id_anuncio", "comercio", "titulo")],
       atributos = atr, gazetteer = gaz, tokens = toks,
       vocab_correccion = vocabulario_correccion(c(anuncios$titulo, anuncios$marca_sitio), gaz),
       bm25 = bm25, pal = pal, car = car, tema = tema, lsa = lsa,
       con_tema = hay, grupo = grupo, grupos = data.frame(
         grupo = seq_along(term), nombre = nombres, terminos = term,
         n = as.integer(table(factor(grupo, levels = seq_along(term))))))
}
