# =======================================================================
# texto.R - Módulo central de Procesamiento de Lenguaje Natural (Taller 4)
# Propósito: Concentra toda la lógica de caracterización del corpus,
#            detección de exclusiones, normalización y tokenización,
#            extracción de atributos basada en reglas + gazetteer con
#            unificación por distancia de Levenshtein, y corrección
#            ortográfica de consultas.
# Restricción anti-fuga: Ninguna función de este módulo utiliza `id_anuncio`,
#            `id_homologado`, `Producto`, SKU, EAN ni INVIMA como entrada
#            para procesar texto, extraer atributos, buscar o emparejar.
# =======================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
  library(Matrix)
  library(dplyr)
  library(stringr)
  library(stringi)
})

# =======================================================================
# 1. CONSTANTES, LISTAS DE STOPWORDS DEPURADAS Y REGLAS DE DOMINIO
# =======================================================================

# Modificadores semánticos que cambian el producto y NUNCA deben eliminarse
MODIFICADORES_CONSERVADOS <- c(
  "sin", "con", "para", "no", "contra", "anti", "libre", "free",
  "sobre", "lata", "pack", "kit", "combo", "adulto", "cachorro",
  "senior", "gatito", "perro", "gato", "ave", "mini", "max", "pro",
  "one", "plus", "light", "lite", "wild", "small", "medium", "large"
)

# Lista curada de palabras vacías (español + conectores en inglés presentes en el corpus)
obtener_stopwords_depuradas <- function() {
  sw_base <- c(
    "el", "la", "los", "las", "un", "una", "unos", "unas", "al", "del",
    "de", "en", "y", "e", "o", "u", "a", "por", "segun", "como", "mas",
    "su", "sus", "tu", "tus", "mi", "mis", "este", "esta", "estos", "estas",
    "ese", "esa", "esos", "esas", "aquel", "aquella", "que", "cual", "quien",
    "donde", "cuando", "muy", "tan", "tanto", "toda", "todo", "todos", "todas",
    "otro", "otra", "otros", "otras", "mismo", "misma", "cada", "entre",
    "desde", "hasta", "hacia", "ante", "bajo", "tras", "durante", "mediante",
    "es", "son", "fue", "ser", "esta", "estan", "sea", "han", "ha", "hay",
    "le", "les", "lo", "me", "te", "se", "nos",
    # Conectores frecuentes en títulos en inglés del corpus (conservando 'with'/'without' equivalentes si cambian, pero 'of','the','and','for','in' son conectores)
    "the", "of", "and", "in", "by", "to", "at", "on", "a"
  )
  setdiff(unique(sw_base), MODIFICADORES_CONSERVADOS)
}

# Vendedores de marketplace y etiquetas genéricas en `anuncios.marca` que NO son marcas reales
BLACKLIST_MARCAS_BD <- c(
  "OTRA/SIN MARCA", "OTRA/SINMARCA", "OTRA SIN MARCA", "SIN MARCA",
  "GENERICO", "GENÉRICO", "NO GENERICO", "NO GENERICA",
  "PROVIPETS MARKET", "PERDUOUTLET", "A1-INTEGRACION", "A1 INTEGRACION",
  "UNIMARC", "MARCA PROPIA", "EXITO MARCA PROPIA",
  "OLIMPICA", "EXITO", "JUMBO", "NA", ""
)

# Marcas de productos ajenos a mascotas infiltrados en el scraping
MARCAS_NO_MASCOTAS <- c(
  "COLANTA", "SALTIN", "SUPPRA CARE", "MEDALLA DE ORO", "WHIRLPOOL"
)

# =======================================================================
# 2. DETECCIÓN DE ANUNCIOS EXCLUIDOS (AJENOS A LA CATEGORÍA MASCOTAS)
# =======================================================================

#' Detecta anuncios infiltrados que no pertenecen a la categoría Mascotas
#' Opera exclusivamente sobre `texto_original` (cero fuga de datos).
detectar_exclusiones_corpus <- function(textos) {
  txt_norm <- stri_trans_tolower(stri_trans_general(as.character(textos), "Latin-ASCII"))
  txt_norm <- str_squish(txt_norm)

  tiene_mascota <- grepl(
    "\\b(mascota|mascotas|perro|perros|perrito|canino|can|dog|dogs|puppy|gato|gatos|gatito|gaticos|felino|cat|cats|kitten|ave|aves|alpiste|loro|canario|conejo|hamster|roedor|pez|peces|acuario)\\b",
    txt_norm, perl = TRUE
  )

  motivo <- rep(NA_character_, length(txt_norm))

  # Regla 1: Alimentos humanos infiltrados (lácteos, carnicería cruda, galletas de soda, avena humana)
  r_alim_hum <- !tiene_mascota & grepl(
    "(\\bnevar\\s+de\\s+maracuya\\b|\\bcolanta\\b|\\bala\\s+completa\\s+de\\s+pollo\\s+x\\s+kilo\\b|\\bgalleta\\s+saltin\\b|\\bavena\\s+medalla\\s+de\\s+oro\\b)",
    txt_norm, perl = TRUE
  )
  motivo[r_alim_hum] <- "Alimento de consumo humano infiltrado en seccion mascotas"

  # Regla 2: Aseo personal humano, electrodomésticos y limpieza/hogar general sin uso en mascotas
  r_hogar <- !tiene_mascota & grepl(
    "(\\bmaquina\\s+de\\s+afeitar\\b|\\bfiltro\\s+whirlpool\\b|\\blimpia\\s+vidrio\\b|\\bambientador\\s+(balance|electrico)\\b|\\bvaritas\\s+ratan\\b|\\bprotector\\s+sofa\\b|\\bla\\s+mia\\s+stanza\\b)",
    txt_norm, perl = TRUE
  )
  motivo[is.na(motivo) & r_hogar] <- "Articulo de hogar o cuidado personal humano ajeno a mascotas"

  # Regla 3: Quitamotas explícitamente para ropa humana sin mención de mascotas
  r_ropa <- !tiene_mascota & grepl("\\bquita\\s*motas\\b.*\\bpara\\s+ropa\\b", txt_norm, perl = TRUE)
  motivo[is.na(motivo) & r_ropa] <- "Accesorio de cuidado de ropa sin mencion de mascotas"

  # Regla 4: Disfraces infantiles humanos (tallas numéricas infantiles o personajes sin mención de mascota)
  r_disfraz_hum <- !tiene_mascota & grepl("\\bdisfraz\\b", txt_norm, perl = TRUE)
  motivo[is.na(motivo) & r_disfraz_hum] <- "Disfraz infantil/humano sin mencion de mascota"

  data.frame(
    excluido_corpus = as.integer(!is.na(motivo)),
    motivo_exclusion = motivo,
    stringsAsFactors = FALSE
  )
}

# =======================================================================
# 3. NORMALIZACIÓN Y TOKENIZACIÓN PASO A PASO
# =======================================================================

#' Paso 1: Eliminación de etiquetas/entidades HTML y símbolos comerciales/control
limpiar_html_y_simbolos <- function(textos) {
  x <- as.character(textos)
  x[is.na(x)] <- ""
  # Eliminar etiquetas HTML o bloques script/style si existieran
  x <- gsub("<script[^>]*>[\\s\\S]*?</script>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<style[^>]*>[\\s\\S]*?</style>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<[^>]+>", " ", x, perl = TRUE)
  # Decodificar entidades HTML frecuentes
  x <- gsub("&nbsp;|&#160;", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("&amp;|&#38;", " y ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("&quot;|&#34;", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("&apos;|&#39;", "'", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("&lt;", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("&gt;", " ", x, ignore.case = TRUE, perl = TRUE)
  # Reparar glifo corrupto específico observado en el corpus ("PA#OS" -> "PANOS")
  x <- gsub("(?i)\\bPA#OS\\b", "PANOS", x, perl = TRUE)
  # Reemplazar signo de multiplicación Unicode '×' por 'x' y limpiar ® ™ © y espacios duros (\u00A0)
  x <- gsub("\u00d7", " x ", x, fixed = TRUE)
  x <- gsub("\u00a0", " ", x, fixed = TRUE)
  x <- gsub("[\u00ae\u2122\u00a9]", " ", x, perl = TRUE)
  x <- gsub("[[:cntrl:]]", " ", x)
  str_squish(x)
}

#' Paso 2: Conversión a minúsculas
pasar_a_minusculas <- function(textos) {
  stri_trans_tolower(textos)
}

#' Paso 3: Normalización Unicode (NFC) y remoción de tildes/diacríticos
normalizar_tildes_unicode <- function(textos) {
  x <- stri_trans_nfc(textos)
  stri_trans_general(x, "Latin-ASCII")
}

#' Paso 4: Preservación y estandarización de números, unidades y multipacks + puntuación
estandarizar_unidades_y_puntuacion <- function(textos) {
  x <- textos
  # Proteger N&D antes de quitar signos
  x <- gsub("\\bn\\s*&\\s*d\\b", "nyd", x, ignore.case = TRUE, perl = TRUE)

  # Separador de miles tipo "1.000 ml" o "1.300 g" (punto seguido de 3 dígitos exactos antes de unidad o espacio)
  x <- gsub("(\\b\\d{1,2})\\.(\\d{3})(?=\\s*(ml|g|gr|grs|kg|l|lt|und|unid|unidades)\\b|\\b)", "\\1\\2", x, ignore.case = TRUE, perl = TRUE)

  # Coma decimal entre dígitos ("1,5" -> "1.5", "1,14" -> "1.14")
  x <- gsub("(\\d),(\\d)", "\\1.\\2", x, perl = TRUE)

  # Estandarizar multipacks cortos tipo "x 3" -> "x3" cuando NO va seguido inmediatamente de unidad de masa/volumen
  # Ojo: "x 400 ml" o "x 1.5 kg" es presentación ("400ml", "1.5kg"), mientras "pack x 3" o "x 4 und" es conteo ("x3", "x4und")
  x <- gsub("\\bx\\s*(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|kls)\\b", " \\1kg ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+(?:\\.\\d+)?)\\s*(grs?|gramos?|g)\\b", " \\1g ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+(?:\\.\\d+)?)\\s*(ml|cc)\\b", " \\1ml ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+(?:\\.\\d+)?)\\s*(litros?|lts?|l)\\b", " \\1l ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+(?:\\.\\d+)?)\\s*(libras?|lbs?)\\b", " \\1lb ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bltx\\s*(\\d+(?:\\.\\d+)?)\\s*(grs?|g)\\b", " lata \\1g ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+)\\s*(unds?|unid|unidades|uds?)\\b", " x\\1und ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\bx\\s*(\\d+)\\b", " x\\1 ", x, ignore.case = TRUE, perl = TRUE)

  # Unir número y unidad estándar sin espacio para que formen un único token informativo ("400 ml" -> "400ml", "1.5 kg" -> "1.5kg")
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|kls)\\b", "\\1kg", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(grs?|gramos?|g)\\b", "\\1g", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(mg|miligramos?)\\b", "\\1mg", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(ml|cc)\\b", "\\1ml", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(litros?|lts?|l)\\b", "\\1l", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(libras?|lbs?)\\b", "\\1lb", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+(?:\\.\\d+)?)\\s*(onzas?|oz)\\b", "\\1oz", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+)\\s*(unds?|unid|unidades|uds?|un)\\b", "\\1und", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("\\b(\\d+)\\s*(tabletas?|tabs?|comprimidos?|comp)\\b", "\\1tab", x, ignore.case = TRUE, perl = TRUE)

  # Eliminar puntuación restante conservando letras, dígitos y el punto decimal interno entre dígitos
  x <- gsub("(?<!\\d)\\.|\\.(?!\\d)", " ", x, perl = TRUE)
  x <- gsub("[^a-zA-Z0-9.\\s]", " ", x, perl = TRUE)
  str_squish(x)
}

#' Stemming / normalización morfológica controlada en español para dominio mascotas
#' Protege tokens con dígitos (números/unidades) y marcas del gazetteer.
aplicar_stemming_dominio <- function(tokens_vec, marcas_protegidas = character()) {
  if (length(tokens_vec) == 0) return(tokens_vec)
  es_num <- grepl("[0-9]", tokens_vec)
  es_prot <- tokens_vec %in% marcas_protegidas | tokens_vec %in% MODIFICADORES_CONSERVADOS | nchar(tokens_vec) <= 3

  out <- tokens_vec
  idx <- which(!es_num & !es_prot)
  if (length(idx) == 0) return(out)

  w <- out[idx]
  # Abreviaturas frecuentes de supermercado (especialmente Olímpica/Jumbo) -> forma canónica
  mapa_abrev <- c(
    "alim" = "alimento", "aliment" = "alimento",
    "adul" = "adulto", "adult" = "adulto", "adultos" = "adulto", "adultas" = "adulto", "adt" = "adulto",
    "cachorr" = "cachorro", "cachorros" = "cachorro", "cachorras" = "cachorro", "puppy" = "cachorro", "puppies" = "cachorro",
    "perros" = "perro", "perritos" = "perro", "perrito" = "perro", "perr" = "perro", "dogs" = "perro",
    "gatos" = "gato", "gaticos" = "gatito", "gatico" = "gatito", "gatitos" = "gatito", "gati" = "gatito", "cats" = "gato", "kitten" = "gatito",
    "humedos" = "humedo", "humeda" = "humedo", "humedas" = "humedo", "hum" = "humedo",
    "secos" = "seco", "seca" = "seco",
    "pequenos" = "pequeno", "pequenas" = "pequeno", "pequena" = "pequeno", "peq" = "pequeno",
    "medianos" = "mediano", "medianas" = "mediano", "mediana" = "mediano",
    "grandes" = "grande", "razas" = "raza", "tamanos" = "tamano",
    "esterilizados" = "esterilizado", "esterilizada" = "esterilizado", "esterilizadas" = "esterilizado", "esterilado" = "esterilizado", "castrados" = "esterilizado",
    "salm" = "salmon", "poll" = "pollo", "cord" = "cordero",
    "trozos" = "trozo", "filetes" = "filete", "sobres" = "sobre", "latas" = "lata",
    "tabletas" = "tableta", "tab" = "tableta", "comprimidos" = "comprimido", "comp" = "comprimido",
    "unidades" = "unidad", "unds" = "unidad", "und" = "unidad",
    "shampoo" = "champu", "champus" = "champu", "shampoos" = "champu",
    "bloqueador" = "protector",
    "panitos" = "panito", "panos" = "panito", "toallas" = "toalla",
    "tapetes" = "tapete", "bolsas" = "bolsa", "rollos" = "rollo",
    "juguetes" = "juguete", "pelotas" = "pelota", "huesos" = "hueso", "huesitos" = "hueso",
    "galletas" = "galleta", "snacks" = "snack", "palitos" = "palito", "cabanitos" = "cabano", "cabanos" = "cabano",
    "deshidratados" = "deshidratado", "deshidratadas" = "deshidratado", "deshidratada" = "deshidratado", "deshiratada" = "deshidratado", "deshiratadas" = "deshidratado",
    "mascotas" = "mascota", "masct" = "mascota"
  )

  hit <- match(w, names(mapa_abrev))
  tiene_hit <- !is.na(hit)
  w[tiene_hit] <- unname(mapa_abrev[hit[tiene_hit]])

  # Regla ligera de plural regular en español para el resto (>4 letras)
  no_hit <- which(!tiene_hit & nchar(w) >= 5)
  if (length(no_hit) > 0) {
    wn <- w[no_hit]
    wn <- sub("ciones$", "cion", wn)
    wn <- sub("([aeiou])s$", "\\1", wn)
    w[no_hit] <- wn
  }

  out[idx] <- w
  out
}

#' Función principal de normalización de texto (devuelve string limpio)
normalizar_texto <- function(
  textos,
  quitar_stopwords = TRUE,
  aplicar_stemming = TRUE,
  marcas_protegidas = character()
) {
  x <- limpiar_html_y_simbolos(textos)
  x <- pasar_a_minusculas(x)
  x <- normalizar_tildes_unicode(x)
  x <- estandarizar_unidades_y_puntuacion(x)

  sw <- if (quitar_stopwords) obtener_stopwords_depuradas() else character()

  vapply(x, function(doc) {
    if (nchar(doc) == 0) return("")
    toks <- strsplit(doc, "\\s+")[[1]]
    toks <- toks[nchar(toks) > 0]
    if (quitar_stopwords && length(toks) > 0) {
      toks <- toks[!(toks %in% sw)]
    }
    if (aplicar_stemming && length(toks) > 0) {
      toks <- aplicar_stemming_dominio(toks, marcas_protegidas = marcas_protegidas)
    }
    paste(toks, collapse = " ")
  }, FUN.VALUE = character(1), USE.NAMES = FALSE)
}

#' Tokeniza un vector de textos normalizados e incluye opcionalmente bigramas
tokenizar_corpus <- function(
  textos,
  quitar_stopwords = TRUE,
  aplicar_stemming = TRUE,
  incluir_bigramas = FALSE,
  min_df_bigrama = 3L,
  marcas_protegidas = character()
) {
  norm_str <- normalizar_texto(
    textos,
    quitar_stopwords = quitar_stopwords,
    aplicar_stemming = aplicar_stemming,
    marcas_protegidas = marcas_protegidas
  )
  lista_uni <- lapply(norm_str, function(s) {
    if (nchar(s) == 0) character(0) else strsplit(s, "\\s+")[[1]]
  })

  if (!incluir_bigramas) return(lista_uni)

  generar_bg <- function(toks) {
    if (length(toks) < 2) return(character(0))
    paste(toks[-length(toks)], toks[-1], sep = "_")
  }
  lista_bg <- lapply(lista_uni, generar_bg)

  # Filtrar bigramas por document frequency (min_df_bigrama) para mantener representación dispersa y limpia
  bg_unicos_por_doc <- unlist(lapply(lista_bg, unique), use.names = FALSE)
  if (length(bg_unicos_por_doc) == 0) return(lista_uni)
  tab_bg <- table(bg_unicos_por_doc)
  bg_validos <- names(tab_bg)[tab_bg >= min_df_bigrama]

  mapply(function(u, b) {
    c(u, b[b %in% bg_validos])
  }, lista_uni, lista_bg, SIMPLIFY = FALSE)
}

#' Calcula la tabla de impacto paso a paso de la normalización sobre el vocabulario
calcular_impacto_normalizacion <- function(textos, marcas_protegidas = character(), min_df_bigrama = 3L) {
  contar_vocab <- function(lista_toks) {
    all_t <- unlist(lista_toks, use.names = FALSE)
    all_t <- all_t[nchar(all_t) > 0]
    list(
      n_vocab = length(unique(all_t)),
      n_tokens_totales = length(all_t),
      media_tokens_doc = round(mean(lengths(lista_toks)), 2)
    )
  }

  # Paso 0: Texto original crudo separado por espacios
  t0 <- strsplit(str_squish(as.character(textos)), "\\s+")
  s0 <- contar_vocab(t0)

  # Paso 1: Limpieza HTML, entidades y símbolos comerciales (®, ×, NBSP)
  x1 <- limpiar_html_y_simbolos(textos)
  s1 <- contar_vocab(strsplit(x1, "\\s+"))

  # Paso 2: Conversión a minúsculas
  x2 <- pasar_a_minusculas(x1)
  s2 <- contar_vocab(strsplit(x2, "\\s+"))

  # Paso 3: Normalización Unicode y eliminación de tildes
  x3 <- normalizar_tildes_unicode(x2)
  s3 <- contar_vocab(strsplit(x3, "\\s+"))

  # Paso 4: Preservación de números/unidades ("400 ml"->"400ml", "1,5 kg"->"1.5kg", "x 3"->"x3") y limpieza de puntuación
  x4 <- estandarizar_unidades_y_puntuacion(x3)
  t4 <- lapply(x4, function(s) if (nchar(s) == 0) character(0) else strsplit(s, "\\s+")[[1]])
  s4 <- contar_vocab(t4)

  # Paso 5: Remoción de lista depurada de stopwords (conservando "sin", "con", "para", etc.)
  sw <- obtener_stopwords_depuradas()
  t5 <- lapply(t4, function(v) v[!(v %in% sw)])
  s5 <- contar_vocab(t5)

  # Paso 6: Normalización morfológica / stemming de dominio (protegiendo marcas y unidades)
  t6 <- lapply(t5, aplicar_stemming_dominio, marcas_protegidas = marcas_protegidas)
  s6 <- contar_vocab(t6)

  # Paso 7: Adición de bigramas frecuentes (DF >= min_df_bigrama)
  lista_bg <- lapply(t6, function(v) if (length(v) < 2) character(0) else paste(v[-length(v)], v[-1], sep = "_"))
  tab_bg <- table(unlist(lapply(lista_bg, unique), use.names = FALSE))
  bg_val <- names(tab_bg)[tab_bg >= min_df_bigrama]
  t7 <- mapply(function(u, b) c(u, b[b %in% bg_val]), t6, lista_bg, SIMPLIFY = FALSE)
  s7 <- contar_vocab(t7)

  pasos <- list(s0, s1, s2, s3, s4, s5, s6, s7)
  nombres_pasos <- c(
    "0. Texto crudo (tokenización por espacios)",
    "1. Limpieza HTML, entidades y símbolos (®, ×, NBSP)",
    "2. Conversión a minúsculas",
    "3. Normalización Unicode y eliminación de tildes",
    "4. Estandarización de números/unidades y puntuación",
    "5. Eliminación de stopwords depuradas (conserva sin/con/para)",
    "6. Stemming / unificación morfológica de dominio",
    sprintf("7. Construcción de bigramas frecuentes (DF >= %d)", min_df_bigrama)
  )

  vocab_vec <- vapply(pasos, `[[`, integer(1), "n_vocab")
  tok_vec   <- vapply(pasos, `[[`, integer(1), "n_tokens_totales")
  med_vec   <- vapply(pasos, `[[`, numeric(1), "media_tokens_doc")
  cambio_pct <- c(0, round((vocab_vec[-1] - vocab_vec[-length(vocab_vec)]) / vocab_vec[-length(vocab_vec)] * 100, 2))

  data.frame(
    paso = nombres_pasos,
    tamano_vocabulario = vocab_vec,
    cambio_paso_pct = cambio_pct,
    reduccion_acum_pct = round((vocab_vec - vocab_vec[1]) / vocab_vec[1] * 100, 2),
    tokens_totales = tok_vec,
    promedio_tokens_doc = med_vec,
    stringsAsFactors = FALSE
  )
}

# =======================================================================
# 4. GAZETTEER DE MARCAS Y UNIFICACIÓN POR DISTANCIA DE LEVENSHTEIN
# =======================================================================

#' Diccionario canónico de marcas y laboratorios construido a partir del corpus
obtener_catalogo_marcas_canonicas <- function() {
  # Mapa explícito de alias / sub-líneas hacia su marca canónica del corpus
  alias_explicitos <- c(
    "PURINA DOG CHOW" = "DOG CHOW",
    "PURINA CAT CHOW" = "CAT CHOW",
    "PURINA PRO PLAN" = "PRO PLAN",
    "PROPLAN"         = "PRO PLAN",
    "PURINA ONE"      = "ONE",
    "PURINA FELIX"    = "FELIX",
    "PURINA GATSY"    = "GATSY",
    "PURINA EXCELLENT"= "EXCELLENT",
    "PURINA DENTALIFE"= "DENTALIFE",
    "DELICAT"         = "CHUNKY",
    "DELIDOG"         = "CHUNKY",
    "HILL S"          = "HILLS",
    "HILLS SCIENCE DIET" = "HILLS",
    "ROYAL"           = "ROYAL CANIN",
    "AGILITY"         = "AGILITY GOLD",
    "CAN AMOR"        = "CANAMOR",
    "CAN-AMOR"        = "CANAMOR",
    "PET FUN"         = "PETS FUN",
    "PET S FUN"       = "PETS FUN",
    "OHMAIGAT"        = "OH MAI GAT",
    "MAI GAT"         = "OH MAI GAT",
    "DON KAT"         = "DONKAT",
    "DON CAN"         = "DONCAN",
    "WON CAN"         = "WOW CAN",
    "NUTRANUGGETS"    = "NUTRA NUGGETS",
    "KITE KAT"        = "KITEKAT",
    "GATTISIMO"       = "GATISIMO",
    "FANTASTICNIGHT"  = "FANTASTIC NIGHT",
    "POP N BITES"     = "POP N BITES",
    "CAT IT"          = "CATIT",
    "INABA CHURU"     = "CHURU",
    "INABA"           = "CHURU",
    "ND"              = "FARMINA N&D",
    "NYD"             = "FARMINA N&D",
    "N D"             = "FARMINA N&D",
    "TOW"             = "TASTE OF THE WILD",
    "ASTE OF THE WILD"= "TASTE OF THE WILD",
    "BR FOR CAT"      = "BR FOR PETS",
    "BR FOR DOG"      = "BR FOR PETS",
    "BR FOR"          = "BR FOR PETS",
    "HOMECHOICE MARCA EXCLUSIVA" = "HOMECHOICE",
    "MON AMI PET"     = "MON AMI",
    "VTA"             = "VTA+",
    "GEEMY"           = "GEMEI"
  )

  marcas_canonicas <- unique(c(
    unname(alias_explicitos),
    "CHUNKY", "DOG CHOW", "CAT CHOW", "PRO PLAN", "ROYAL CANIN", "HILLS",
    "DOGOURMET", "PEDIGREE", "WHISKAS", "FELIX", "MIRRINGO", "RINGO",
    "TASTE OF THE WILD", "AGILITY GOLD", "NUTRION", "NUTRISS", "NUTRECAN",
    "NUTRECAT", "MONELLO", "ONE", "DONKAT", "DONCAN", "DONKAN", "OH MAI GAT",
    "PUKI", "KELDOG", "MAX", "MAX PERFORMANCE", "MAXIMA", "BIOCAT",
    "VIRBAC", "NUPEC", "FARMINA N&D", "VET LIFE", "BR FOR PETS", "EVOLVE",
    "NULO", "DIAMOND", "NUTRA NUGGETS", "EXCELLENT", "GATSY", "FANCY FEAST",
    "SHEBA", "TEMPTATIONS", "CHURU", "DINGO", "DREAMBONE", "SMARTBONES",
    "DENTALIFE", "BEGGIN STRIPS", "CANINE CARRY OUTS", "TREATYS", "NATURAL BITES",
    "NATURAL SELECT", "NATURALMENTE AMIGOS", "NATURAL TOYS", "BR BONES",
    "POP N BITES", "TOMMY", "MICHIKO", "WOW CAN", "WOW CAT", "ALPO",
    "TRIUMPH", "GOOFY", "ITALCOL", "MEOW MIX", "BONNAT", "VIVANCE",
    "CANAMOR", "PETYS", "DINKY", "BINNER", "MON AMI", "PET SPA", "LOPETS",
    "GATISIMO", "CATS PRIDE", "CANADA LITTER", "TIDY CATS", "SEPI CATS",
    "EASY CAT", "BABY CAT", "FELLINI", "VITAGRANO", "PESCARINA", "NIDALIA",
    "LHA", "NEXGARD", "BRAVECTO", "SIMPARICA", "ADVANTAGE", "ADVANTIX",
    "FRONTLINE", "REVOLUTION", "DRONTAL", "ENGYSTOL", "HEMOPET", "DISCOLVER",
    "PULFEN", "SHED X", "NATURE MIRACLE",
    "PETS FUN", "PET ATTIRE", "FANTASTIC NIGHT", "HAPPY TAILS", "SOFISTIPETS",
    "HUSH PETS", "IKIPETS", "JARAPETS", "PETS IN THE CITY", "PETRA",
    "CATIT", "FURMINATOR", "POTTY PATCH", "POTTY PACH", "HOMECHOICE",
    "AMBIENTE GOURMET", "ONE PIXEL", "GEMEI", "VTA+", "BASURIN",
    "BIOBASURELA", "PLASTICOS MQ", "REJIPLAS", "RIMAX", "SCOTCH BRITE",
    "SONYA", "YOYOSO", "YUMBOLON", "ANKUR", "COLTOYS", "CUPERZ",
    "CACHIVACHES", "DISNEY", "FERCON", "KERKOM", "PODEROSA", "AJAX",
    "CALABAZA", "BENTYSANDY", "KANU", "VIDAS", "MOUSTACHE", "PURINA", "AM"
  ))

  todas_formas <- unique(c(names(alias_explicitos), marcas_canonicas))
  mapa_canonico <- setNames(todas_formas, todas_formas)
  idx_al <- match(names(alias_explicitos), names(mapa_canonico))
  mapa_canonico[idx_al] <- unname(alias_explicitos)
  marcas_unipalabra_largas <- todas_formas[!grepl("\\s", todas_formas) & nchar(todas_formas) >= 6]

  list(
    marcas_canonicas = sort(unique(marcas_canonicas)),
    alias_explicitos = alias_explicitos,
    mapa_canonico = mapa_canonico,
    marcas_unipalabra_largas = marcas_unipalabra_largas
  )
}

#' Unifica una cadena candidata de marca contra el gazetteer usando distancia de Levenshtein
#' Umbral documentado: distancia de edición normalizada <= 0.20 para nombres de longitud >= 5
#' (equivale a <= 1 edición en marcas de 5 a 9 letras y <= 2 ediciones en marcas >= 10 letras).
unificar_marca_levenshtein <- function(candidata, catalogo = obtener_catalogo_marcas_canonicas(), umbral_norm = 0.20) {
  if (is.null(candidata) || is.na(candidata)) return(NA_character_)
  cand_limpia <- str_squish(toupper(normalizar_tildes_unicode(as.character(candidata))))
  cand_limpia <- gsub("[^A-Z0-9+& ]", " ", cand_limpia)
  cand_limpia <- str_squish(cand_limpia)

  if (cand_limpia == "" || cand_limpia %in% BLACKLIST_MARCAS_BD || cand_limpia %in% MARCAS_NO_MASCOTAS) {
    return(NA_character_)
  }

  # 1. Coincidencia exacta en alias explícitos
  if (cand_limpia %in% names(catalogo$alias_explicitos)) {
    return(unname(catalogo$alias_explicitos[[cand_limpia]]))
  }

  # 2. Coincidencia exacta en marcas canónicas
  if (cand_limpia %in% catalogo$marcas_canonicas) {
    return(cand_limpia)
  }

  # 3. Distancia de Levenshtein para variantes ortográficas / errores de digitación (longitud >= 5)
  if (nchar(cand_limpia) >= 5) {
    universo <- c(catalogo$marcas_canonicas, names(catalogo$alias_explicitos))
    universo_largo <- universo[nchar(universo) >= 5]
    dists <- as.numeric(utils::adist(cand_limpia, universo_largo))
    denom <- pmax(nchar(cand_limpia), nchar(universo_largo))
    dist_norm <- dists / denom
    min_idx <- which.min(dist_norm)
    if (length(min_idx) == 1 && dist_norm[min_idx] <= umbral_norm) {
      mejor <- universo_largo[min_idx]
      if (mejor %in% names(catalogo$alias_explicitos)) {
        return(unname(catalogo$alias_explicitos[[mejor]]))
      }
      return(mejor)
    }
  }

  cand_limpia
}

#' Construye el gazetteer de marcas y tabla de auditoría de variantes unificadas sobre el corpus
construir_gazetteer_corpus <- function(df_anuncios, umbral_norm = 0.20) {
  catalogo <- obtener_catalogo_marcas_canonicas()
  marcas_bd_unicas <- sort(unique(as.character(df_anuncios$marca)))
  auditoria <- lapply(marcas_bd_unicas, function(m) {
    unif <- unificar_marca_levenshtein(m, catalogo = catalogo, umbral_norm = umbral_norm)
    data.frame(
      marca_original_bd = m,
      marca_canonica = ifelse(is.na(unif), "[DESCARTADA_BLACKLIST]", unif),
      stringsAsFactors = FALSE
    )
  })
  list(
    catalogo = catalogo,
    umbral_levenshtein_norm = umbral_norm,
    auditoria_unificacion = do.call(rbind, auditoria)
  )
}

# =======================================================================
# 5. EXTRACCIÓN DE ATRIBUTOS CON REGLAS (MARCA, CONTENIDO, UNIDAD, MULTIPACK, VARIANTE)
# =======================================================================

#' Extrae la marca desde `texto_original` (con gazetteer + Levenshtein) y usa `marca_bd` solo como respaldo limpio
extraer_marca_texto <- function(texto_original, marca_bd = NA_character_, catalogo = obtener_catalogo_marcas_canonicas(), umbral_norm = 0.20, txt_ascii_up = NULL) {
  txt_up <- if (!is.null(txt_ascii_up)) {
    txt_ascii_up
  } else {
    str_squish(toupper(normalizar_tildes_unicode(limpiar_html_y_simbolos(texto_original))))
  }
  txt_up <- gsub("\\bN\\s*&\\s*D\\b", "FARMINA N&D", txt_up, perl = TRUE)
  txt_clean <- str_squish(gsub("[^A-Z0-9+& ]", " ", txt_up))

  if (nchar(txt_clean) == 0) return(NA_character_)

  toks <- strsplit(txt_clean, "\\s+")[[1]]
  n_t <- length(toks)
  mapa <- catalogo$mapa_canonico

  # 1. Búsqueda exacta O(1) por n-gramas de mayor a menor longitud (4 -> 3 -> 2 -> 1 palabras)
  max_k <- min(4L, n_t)
  for (k in seq(from = max_k, to = 1L, by = -1L)) {
    if (k == 1L) {
      cands <- toks
    } else {
      cands <- vapply(seq_len(n_t - k + 1L), function(j) paste(toks[j:(j + k - 1L)], collapse = " "), character(1))
    }
    hits <- cands[cands %in% names(mapa)]
    if (length(hits) > 0) {
      for (h in hits) {
        if (h == "AM") {
          if (grepl("\\b(PELOTA MACIZA AM|COMEDOR AM|FORRO AUTO AM|DISPENSADOR DE BOLSAS AM|GATO AM|GUACAL [12] AM)\\b", txt_clean, perl = TRUE)) {
            return("AM")
          }
          next
        }
        if (h == "ONE") {
          if (grepl("\\b(PURINA ONE|ALIMENTO ONE|ONE GATO|ONE PERRO|ONE ADULTO|ONE MINI|ONE CACHORRO|ONE ESTERILIZADO|ONE URINARY|ONE SENSITIVE)\\b", txt_clean, perl = TRUE)) {
            return("ONE")
          }
          next
        }
        if (h == "PURINA" && any(hits != "PURINA")) next
        return(unname(mapa[[h]]))
      }
    }
  }

  # 2. Búsqueda difusa por distancia de Levenshtein (<= umbral_norm) sobre tokens de longitud >= 6
  palabras_largas <- unique(toks[nchar(toks) >= 6 & !grepl("[0-9]", toks)])
  palabras_comunes_no_marca <- c(
    "ALIMENTO", "ALIMENTOS", "COMIDA", "CONCENTRADO", "MASCOTA", "MASCOTAS",
    "PERROS", "PERRO", "GATOS", "GATO", "GATITOS", "GATITO", "CACHORROS", "CACHORRO",
    "ADULTOS", "ADULTO", "HUMEDO", "HUMEDA", "SALMON", "CORDERO", "POLLO", "CARNE",
    "FILETES", "TROZOS", "ESTERILIZADO", "ESTERILIZADOS", "PEQUENAS", "PEQUENOS",
    "MEDIANOS", "GRANDES", "ARENA", "SANITARIA", "BANDEJA", "JUGUETE", "CEPILLO",
    "COLLAR", "CORREA", "GUACAL", "MALETA", "DISPENSADOR", "BEBEDERO", "COMEDERO",
    "SHAMPOO", "CHAMPU", "GALLETAS", "SNACKS", "TABLETAS", "COMPRIMIDOS", "FRASCO",
    "PAQUETE", "UNIDADES", "NATURAL", "NATURALES", "PREMIUM", "ORIGINAL", "COMPLETO"
  )
  palabras_cand <- setdiff(palabras_largas, palabras_comunes_no_marca)

  if (length(palabras_cand) > 0) {
    marcas_uni <- catalogo$marcas_unipalabra_largas
    dmat <- utils::adist(palabras_cand, marcas_uni)
    for (r in seq_along(palabras_cand)) {
      dists <- as.numeric(dmat[r, ])
      dist_norm <- dists / pmax(nchar(palabras_cand[r]), nchar(marcas_uni))
      idx_min <- which.min(dist_norm)
      if (length(idx_min) == 1 && dist_norm[idx_min] <= umbral_norm) {
        return(unname(mapa[[marcas_uni[idx_min]]]))
      }
    }
  }

  # 3. Respaldo secundario: usar `marca_bd` SOLO si no está en la lista negra de vendedores/genéricos
  if (!is.null(marca_bd) && !is.na(marca_bd)) {
    respaldo <- unificar_marca_levenshtein(marca_bd, catalogo = catalogo, umbral_norm = umbral_norm)
    if (!is.na(respaldo)) return(respaldo)
  }

  NA_character_
}

#' Extrae contenido total, unidad normalizada ("g", "mL", "unidad") y número de unidades en paquetes múltiples
extraer_presentacion_texto <- function(texto_original, txt_ascii_low = NULL) {
  txt_low <- if (!is.null(txt_ascii_low)) {
    txt_ascii_low
  } else {
    str_squish(normalizar_tildes_unicode(pasar_a_minusculas(limpiar_html_y_simbolos(texto_original))))
  }
  # Coma decimal a punto y separador de miles 1.000 -> 1000 antes de unidad
  txt_low <- gsub("(\\b\\d{1,2})\\.(\\d{3})(?=\\s*(ml|g|gr|grs|kg|l|lt|und|unid|unidades)\\b|\\b)", "\\1\\2", txt_low, perl = TRUE)
  txt_low <- gsub("(\\d),(\\d)", "\\1.\\2", txt_low, perl = TRUE)

  # 1. Eliminar/enmascarar rangos de peso corporal de mascota en antipulgas/medicamentos ("de 4 a 10 kg", "20 a 40 kg", "perro 5kg 10kg", "perros 10-20 kg")
  es_antiparasitario <- grepl("\\b(antipulgas|antiparasitario|pipeta|nexgard|bravecto|simparica|advantix|advantage|frontline|revolution|drontal|desparasitante)\\b", txt_low, perl = TRUE)
  txt_sin_rango <- gsub("\\b(de\\s+)?\\d+(?:\\.\\d+)?\\s*(?:kg|kilos?)?\\s*(?:a|-|hasta)\\s*\\d+(?:\\.\\d+)?\\s*(?:kg|kilos?)\\b", " [RANGO_PESO] ", txt_low, perl = TRUE)
  if (es_antiparasitario) {
    txt_sin_rango <- gsub("\\b\\d+(?:\\.\\d+)?\\s*(?:kg)?\\s+\\d+(?:\\.\\d+)?\\s*kg\\b", " [RANGO_PESO] ", txt_sin_rango, perl = TRUE)
    txt_sin_rango <- gsub("\\bpara\\s+perros?\\s+(?:de\\s+)?\\d+(?:\\.\\d+)?\\s*kg\\b", " [RANGO_PESO] ", txt_sin_rango, perl = TRUE)
  }

  # 2. Enmascarar dimensiones físicas ("80 x 54 x 5 cm", "21x5cm", "100 x 72 cm") para no confundir números con unidades
  txt_sin_rango <- gsub("\\b\\d+(?:\\.\\d+)?\\s*x\\s*\\d+(?:\\.\\d+)?(?:\\s*x\\s*\\d+(?:\\.\\d+)?)?\\s*(?:cms?|mm|mts?|m)\\b", " [DIM] ", txt_sin_rango, perl = TRUE)
  txt_sin_rango <- gsub("\\b\\d+(?:\\.\\d+)?\\s*(?:cms?|mm|mts?)\\b", " [DIM] ", txt_sin_rango, perl = TRUE)

  # 3. Detectar paquetes múltiples explícitos
  num_unidades <- 1L
  multiplicar_masa <- FALSE

  # Caso A: Rollo compuesto ("12 rollos 20 unidades", "12 rollos x 20 bolsas")
  m_rollos <- str_match(txt_sin_rango, "\\b(\\d+)\\s*rollos?\\s*(?:x|de|por)?\\s*(\\d+)\\s*(?:unidades|unds?|unid|bolsas|hojas)\\b")
  if (!is.na(m_rollos[1, 1])) {
    total_u <- as.integer(m_rollos[1, 2]) * as.integer(m_rollos[1, 3])
    return(list(contenido = as.numeric(total_u), unidad = "unidad", num_unidades = total_u, contenido_unitario = 1))
  }

  # Caso B: Promoción lleve/pague ("pague 3 lleve 4", "lleve 4 pague 3", "pague 19 lleve 22 kg")
  # Ojo: si "lleve 22 kg" tiene unidad de masa pegada, 22 kg es masa total, NO 22 unidades!
  m_lleve <- str_match(txt_sin_rango, "\\blleve\\s*(\\d+)(?!\\s*(?:kg|g|gr|ml|l|lb)\\b)")
  if (!is.na(m_lleve[1, 1])) {
    n_cand <- as.integer(m_lleve[1, 2])
    if (!is.na(n_cand) && n_cand >= 2 && n_cand <= 100) {
      num_unidades <- n_cand
      multiplicar_masa <- TRUE
    }
  }

  # Caso C: Patrón explícito "<N> (unidades|sobres|latas|envases) de <M> (g|kg|ml|l)" o "pack x <N> (sobres)? de <M> (g|kg|ml|l)"
  m_mp_de <- str_match(
    txt_sin_rango,
    "\\b(?:(?:pack|multipack|sixpack|caja|paquete|bolsa|display)\\s*(?:x|por|de)?\\s*)?(\\d+)\\s*(?:unidades|unds?|unid|uds|sobres|latas|pouches|envases)?\\s+de\\s+(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|grs?|gramos?|g|ml|cc|litros?|lts?|l)\\b"
  )
  # Caso C2: "pack x 3 200 g" o "pack x 3 de 200 g"
  m_pack_x <- str_match(
    txt_sin_rango,
    "\\b(?:pack|multipack|caja|sixpack)\\s*(?:x|por)\\s*(\\d+)\\s*(?:de\\s+|sobres?\\s+(?:de\\s+)?|unidades?\\s+(?:de\\s+)?|latas?\\s+(?:de\\s+)?)?(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|grs?|gramos?|g|ml|cc|litros?|lts?|l)\\b"
  )
  # Caso C3: "<N> und 400g c/u" o "14 g x 4 unds" (masa unitaria antes de x N unds)
  m_cu <- str_match(
    txt_sin_rango,
    "\\b(\\d+)\\s*(?:unidades|unds?|unid|uds|sobres|latas)\\s*(?:de\\s+|x\\s*)?(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|grs?|gramos?|g|ml|cc|litros?|lts?|l)\\s*(?:c/u|cada\\s+uno)\\b"
  )
  m_masa_x_und <- str_match(
    txt_sin_rango,
    "\\b(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|grs?|gramos?|g|ml|cc|litros?|lts?|l)\\s*x\\s*(\\d+)\\s*(?:unidades|unds?|unid|uds|sobres|latas)\\b"
  )

  convertir_magnitud <- function(val, uni_raw) {
    u <- tolower(uni_raw)
    if (u %in% c("kg", "kilo", "kilos", "kls")) return(list(v = val * 1000, u = "g"))
    if (u %in% c("g", "gr", "grs", "gramo", "gramos")) return(list(v = val, u = "g"))
    if (u %in% c("lb", "lbs", "libra", "libras")) return(list(v = round(val * 453.592, 1), u = "g"))
    if (u %in% c("l", "lt", "lts", "litro", "litros")) return(list(v = val * 1000, u = "mL"))
    if (u %in% c("ml", "cc")) return(list(v = val, u = "mL"))
    list(v = val, u = "unidad")
  }

  if (!is.na(m_pack_x[1, 1])) {
    n_u <- as.integer(m_pack_x[1, 2])
    conv <- convertir_magnitud(as.numeric(m_pack_x[1, 3]), m_pack_x[1, 4])
    return(list(contenido = round(n_u * conv$v, 2), unidad = conv$u, num_unidades = n_u, contenido_unitario = conv$v))
  }
  if (!is.na(m_mp_de[1, 1])) {
    n_u <- as.integer(m_mp_de[1, 2])
    conv <- convertir_magnitud(as.numeric(m_mp_de[1, 3]), m_mp_de[1, 4])
    return(list(contenido = round(n_u * conv$v, 2), unidad = conv$u, num_unidades = n_u, contenido_unitario = conv$v))
  }
  if (!is.na(m_cu[1, 1])) {
    n_u <- as.integer(m_cu[1, 2])
    conv <- convertir_magnitud(as.numeric(m_cu[1, 3]), m_cu[1, 4])
    return(list(contenido = round(n_u * conv$v, 2), unidad = conv$u, num_unidades = n_u, contenido_unitario = conv$v))
  }
  if (!is.na(m_masa_x_und[1, 1])) {
    n_u <- as.integer(m_masa_x_und[1, 4])
    conv <- convertir_magnitud(as.numeric(m_masa_x_und[1, 2]), m_masa_x_und[1, 3])
    return(list(contenido = round(n_u * conv$v, 2), unidad = conv$u, num_unidades = n_u, contenido_unitario = conv$v))
  }

  # Detectar conteo de unidades general (ej. "x4und (48 gr)" o "x8 128g" o cajas de tabletas/pañitos)
  # Lookahead negativo para no confundir "bolsa de 5lb" o "x 4.5 kg" con número de unidades
  m_cnt <- str_match(
    txt_sin_rango,
    "(?:\\b(?:pack|caja|frasco|fco|paquete|set)\\s*(?:x|por|de)\\s*(\\d+)(?![.,]?\\d|\\s*(?:kg|kilos?|kls|grs?|gramos?|g|mg|ml|cc|litros?|lts?|l|libras?|lbs?|onzas?|oz)\\b)|\\bx\\s*(\\d+)\\s*(?:unidades|unds?|unid|uds|un|tabletas?|tabs?|comprimidos?|comp|capsulas?|pipetas?|rollos?|sobres?|latas?)\\b|\\bx\\s*(\\d+)(?![.,]?\\d|\\s*(?:kg|kilos?|kls|grs?|gramos?|g|mg|ml|cc|litros?|lts?|l|libras?|lbs?|onzas?|oz|cm|cms|mm|mts?|m)\\b)|\\b(\\d+)\\s*(?:unidades|unds?|unid|uds|un|tabletas?|tabs?|comprimidos?|comp|capsulas?|pipetas?|rollos?|pk|hojas)\\b)"
  )
  if (!is.na(m_cnt[1, 1])) {
    vals_cnt <- na.omit(as.integer(m_cnt[1, 2:5]))
    if (length(vals_cnt) > 0 && vals_cnt[1] >= 1 && vals_cnt[1] <= 1000) {
      num_unidades <- vals_cnt[1]
    }
  }
  if (grepl("\\bsixpack\\b", txt_sin_rango) && num_unidades == 1L) num_unidades <- 6L
  if (grepl("\\btripack\\b", txt_sin_rango) && num_unidades == 1L) num_unidades <- 3L
  if (grepl("\\bbipack\\b", txt_sin_rango) && num_unidades == 1L) num_unidades <- 2L

  # 4. Extraer masa o volumen (priorizando sistema métrico kg/g/ml/l sobre lb/oz cuando aparecen ambos, p. ej. "1.14 kg (2.5 lb)")
  # Proteger "ltx156g" (lt = lata) y separar prefijo "x" pegado a número en formatos tipo Jumbo ("x1.5kg" -> "x 1.5kg", "x100g" -> "x 100g")
  txt_med <- gsub("\\bltx\\s*(\\d)", "lata \\1", txt_sin_rango, perl = TRUE)
  txt_med <- gsub("\\bx(\\d)", "x \\1", txt_med, perl = TRUE)

  m_metric <- str_match_all(
    txt_med,
    "(?<![a-z0-9.])(\\d+(?:\\.\\d+)?)\\s*(kg|kilos?|kls|grs?|gramos?|g|ml|cc|litros?|lts?|l)\\b"
  )[[1]]

  if (nrow(m_metric) > 0) {
    # Tomar la última medida métrica principal (o la de masa/volumen del empaque; en "pague 19 lleve 22 kg" toma 22 kg!)
    idx_use <- nrow(m_metric)
    val_m <- as.numeric(m_metric[idx_use, 2])
    uni_m <- m_metric[idx_use, 3]
    conv <- convertir_magnitud(val_m, uni_m)
    total_v <- if (multiplicar_masa && num_unidades > 1L) round(conv$v * num_unidades, 2) else round(conv$v, 2)
    unit_v  <- if (num_unidades > 1L) round(total_v / num_unidades, 2) else total_v
    return(list(contenido = total_v, unidad = conv$u, num_unidades = as.integer(num_unidades), contenido_unitario = unit_v))
  }

  # Si no hay medida métrica, buscar libras (lb) u onzas (oz)
  m_imp <- str_match(txt_med, "(?<![a-z0-9.])(\\d+(?:\\.\\d+)?)\\s*(libras?|lbs?|onzas?|oz)\\b")
  if (!is.na(m_imp[1, 1])) {
    val_i <- as.numeric(m_imp[1, 2])
    uni_i <- tolower(m_imp[1, 3])
    es_liquido <- grepl("\\b(spray|repelente|shampoo|champu|locion|gotas|espuma|liquido|eliminador|aerosol)\\b", txt_med, perl = TRUE)
    if (grepl("^oz|^onza", uni_i)) {
      if (es_liquido) {
        v_conv <- round(val_i * 29.5735, 1)
        u_conv <- "mL"
      } else {
        v_conv <- round(val_i * 28.3495, 1)
        u_conv <- "g"
      }
    } else {
      v_conv <- round(val_i * 453.592, 0)
      u_conv <- "g"
    }
    total_v <- if (multiplicar_masa && num_unidades > 1L) round(v_conv * num_unidades, 2) else v_conv
    unit_v  <- if (num_unidades > 1L) round(total_v / num_unidades, 2) else total_v
    return(list(contenido = total_v, unidad = u_conv, num_unidades = as.integer(num_unidades), contenido_unitario = unit_v))
  }

  # Sin masa ni volumen: verificar si hay unidades contables explícitas (tabletas, comprimidos, pañitos, rollos, unidades, pack)
  tiene_conteo_explicito <- grepl(
    "(\\bx?\\s*\\d+\\s*(?:unidades|unds?|unid|uds|un|tabletas?|tabs?|comprimidos?|comp|capsulas?|pipetas?|rollos?|sobres?|hojas|pk)\\b|\\bcomprimido\\s+masticable\\b|\\b(?:pack|caja|frasco|fco|paquete|set)\\s*(?:x|por)\\s*\\d+\\b)",
    txt_sin_rango, perl = TRUE
  )
  if (tiene_conteo_explicito) {
    return(list(
      contenido = as.numeric(num_unidades),
      unidad = "unidad",
      num_unidades = as.integer(num_unidades),
      contenido_unitario = 1
    ))
  }

  # Sin presentación explícita en el texto: respetar NULL/NA sin inventar valores
  list(
    contenido = NA_real_,
    unidad = NA_character_,
    num_unidades = as.integer(num_unidades),
    contenido_unitario = NA_real_
  )
}

#' Extrae la variante del producto (especie, etapa/tamaño de raza, sublínea/fórmula, sabor/fragancia y talla/dimensión/color)
extraer_variante_texto <- function(texto_original, txt_ascii_low = NULL, marca_extraida = NA_character_) {
  tl <- if (!is.null(txt_ascii_low)) {
    txt_ascii_low
  } else {
    str_squish(normalizar_tildes_unicode(pasar_a_minusculas(limpiar_html_y_simbolos(texto_original))))
  }

  # Marcas inequívocas por especie cuando el título omite 'perro'/'gato' (ej. "Cachorros 3cereales 1kg dogurmet")
  marcas_perro_inequivocas <- c(
    "DOGOURMET", "DOG CHOW", "RINGO", "DONCAN", "DONKAN", "PEDIGREE",
    "NUTRECAN", "KELDOG", "WOW CAN", "SMARTBONES", "DREAMBONE",
    "NEXGARD", "SIMPARICA", "BRAVECTO", "ADVANTIX"
  )
  marcas_gato_inequivocas <- c(
    "CAT CHOW", "FELIX", "MIRRINGO", "OH MAI GAT", "DONKAT", "WHISKAS",
    "GATSY", "FANCY FEAST", "SHEBA", "GATISIMO", "BIOCAT", "NUTRECAT",
    "WOW CAT", "KITEKAT", "TIDY CATS", "SEPI CATS", "EASY CAT",
    "BABY CAT", "CATS PRIDE"
  )

  # 1. Especie objetivo (por texto explícito o inferencia de raza/marca inequívoca)
  es_perro <- grepl("\\b(perros?|perritos?|caninos?|canine|dog|dogs|puppy|puppies|delidog|dogourmet|dogurmet|doncan|nutrecan|keldog|shih\\s+tzu|yorkshire|bulldog|west\\s+highland|schnauzer|poodle|chihuahua|labrador)\\b", tl, perl = TRUE)
  es_gato  <- grepl("\\b(gatos?|gatitos?|gaticos?|felinos?|cat|cats|kitten|feline|delicat|donkat|mirringo|oh\\s*mai\\s*gat|ohmaigat|whiskas|gatsy|biocat|nutrecat)\\b", tl, perl = TRUE)
  es_ave   <- grepl("\\b(aves?|pajaros?|loros?|canarios?|alpiste)\\b", tl, perl = TRUE)

  if (!es_perro && !es_gato && !is.na(marca_extraida)) {
    if (marca_extraida %in% marcas_perro_inequivocas) es_perro <- TRUE
    if (marca_extraida %in% marcas_gato_inequivocas)  es_gato  <- TRUE
  }

  especie <- if (es_perro && es_gato) {
    "Perro/Gato"
  } else if (es_gato) {
    "Gato"
  } else if (es_perro) {
    "Perro"
  } else if (es_ave) {
    "Ave"
  } else {
    NA_character_
  }

  # 2. Etapa de vida y tamaño de raza (unificando 'Senior Adulto' -> 'Senior' y capturando tallas sin 'y')
  etapas <- character()
  es_cachorro <- grepl("\\b(cachorros?|cachorras?|cachorr|puppy|puppies|gatitos?|gaticos?|kitten)\\b", tl, perl = TRUE)
  es_senior   <- grepl("(\\bsenior\\b|edad\\s+avanzada|edad\\s+madura|mayores?(?:\\s+a)?\\s+7\\s*anos|\\b7\\+)", tl, perl = TRUE)
  es_adulto   <- grepl("\\b(adultos?|adultas?|adult|adul|adu|adt)\\b", tl, perl = TRUE)

  if (es_cachorro) etapas <- c(etapas, "Cachorro")
  if (es_senior) {
    etapas <- c(etapas, "Senior")
  } else if (es_adulto) {
    etapas <- c(etapas, "Adulto")
  }

  if (grepl("\\b(esterilizados?|esterilizadas?|esterilado|estere|esteril|sterilized|castrados?|neutered)\\b", tl, perl = TRUE)) {
    etapas <- c(etapas, "Esterilizado")
  }

  # Tallas de raza en alimentos (con o sin conjunción 'y')
  tiene_raza_peq <- grepl("\\b(razas?\\s+pequenas?|raz\\s+peq|minis?\\s+(?:y\\s+)?pequenos?|minis?\\s+(?:y\\s+)?peq|mini\\s+pequeno|small\\s+breed|small\\s+toy)\\b", tl, perl = TRUE)
  tiene_raza_mg  <- grepl("\\b(razas?\\s+medianas?(?:\\s+(?:y\\s+)?grandes?)?|medianos?\\s+(?:y\\s+)?grandes?|mediano\\s+(?:y\\s+)?grande|med\\s+y\\s+gran|large\\s+breed|razas?\\s+grandes?)\\b", tl, perl = TRUE)
  tiene_todos_tam <- grepl("\\btodos\\s+(?:los\\s+)?tamanos\\b", tl, perl = TRUE)

  if (tiene_raza_peq)  etapas <- c(etapas, "Raza pequeña")
  if (tiene_raza_mg)   etapas <- c(etapas, "Raza mediana/grande")
  if (tiene_todos_tam) etapas <- c(etapas, "Todos los tamaños")

  etapa_str <- if (length(etapas) > 0) paste(unique(etapas), collapse = " ") else NA_character_

  # 3. Sublíneas comerciales, fórmulas veterinarias y razas específicas
  catalogo_sublineas <- c(
    "Hogareños"             = "\\b(hogarenos?|hog\\s+fort|indoor)\\b",
    "Sedentarios"           = "\\bsedentarios?\\b",
    "Control de Peso"       = "(control\\s+de\\s+peso|peso\\s+sano|\\blight\\b|\\blite\\b)",
    "Triple Proteína"       = "(triple\\s*proteina|\\btri\\s+prot\\b)",
    "Alta Proteína"         = "\\balta\\s+proteina\\b",
    "Leche"                 = "\\bleche(?:\\s+deslactosada|\\s+deslac)?\\b",
    "3 Cereales"            = "\\b3\\s*cereales\\b",
    "Vitaminas y Minerales" = "vitaminas\\s+y\\s+minerales",
    "Megamix"               = "\\bmegamix\\b",
    "Triple Delicious Mar"  = "(?:triple|tri)\\s+delicious\\s+mar",
    "Original"              = "\\boriginal\\b",
    "+Pro"                  = "(?:\\+\\s*pro\\b|\\b(?:mirringo|ringo)\\s+pro\\b|\\bpro\\s+(?:adultos?|adult|cachorros?)\\b)",
    "Digestión Avanzada"    = "digestion\\s+avanzada",
    "Optimal Care"          = "optimal\\s+care",
    "Urinary"               = "\\b(urinary|urology)\\b",
    "Obesidad"              = "\\b(om\\s+obesidad|obesidad)\\b",
    "Renal"                 = "\\brenal\\b",
    "Skin Care"             = "(skin\\s+care|hipoalergenico|hypoallergenic)",
    "Prey"                  = "\\bprey\\b",
    "Shih Tzu"              = "\\bshih\\s+tzu\\b",
    "West Highland White Terrier" = "\\bwest\\s+highland(?:\\s+white\\s+terrier)?\\b",
    "Yorkshire Terrier"     = "\\byorkshire(?:\\s+terrier)?\\b",
    "Bulldog Francés"       = "\\bbulldog(?:\\s+frances)?\\b"
  )

  sub_det <- character()
  for (nom_sub in names(catalogo_sublineas)) {
    if (grepl(catalogo_sublineas[[nom_sub]], tl, perl = TRUE)) {
      sub_det <- c(sub_det, nom_sub)
    }
  }
  sublinea_str <- if (length(sub_det) > 0) paste(unique(sub_det), collapse = " + ") else NA_character_

  # 4. Sabores / proteínas / fragancias (evitando duplicar 'carne + res' en 'Angus Beef' o 'carne de res')
  catalogo_sabores <- c(
    "carne a la parrilla" = "\\bcarne\\s*(?:a\\s*la\\s*)?parrilla\\b|\\bcarneparrilla\\b",
    "parrillada mixta"    = "\\bparrillada\\s+mixta\\b",
    "pollo"               = "\\b(pollo|poll|chicken|pll)\\b",
    "salmon"              = "\\b(salmon|salm)\\b",
    "cordero"             = "\\b(cordero|cord|cor|lamb)\\b",
    "carne"               = "\\bcarne\\b(?!\\s*(?:a\\s*la\\s*)?parrilla|\\s+de\\s+res)",
    "res"                 = "\\b(res|angus|beef)\\b",
    "pavo"                = "\\b(pavo|pav|turkey)\\b",
    "cerdo"               = "\\b(cerdo|tocineta|tocino|tcno|bacon|pig)\\b",
    "pescado"             = "\\b(pescado|atun|tuna|trucha|truch|bacalao|sardina)\\b",
    "pato"                = "\\b(pato|codorniz)\\b",
    "venado"              = "\\b(venado|bisonte|ciervo|siervo)\\b",
    "arroz"               = "\\b(arroz|arr|rice)\\b",
    "vegetales"           = "\\b(vegetales|vegetal|veg|legumbres|zanahoria)\\b",
    "higado"              = "\\b(higados?|pancita|bofe)\\b",
    "queso"               = "\\b(queso|qso|cheese|mantequilla\\s+mani)\\b",
    "lavanda"             = "\\b(lavanda|manzanilla|aloe|clorhexidina|limon|cafe|bambu|floral)\\b"
  )

  sab_det <- character()
  for (nom_s in names(catalogo_sabores)) {
    if (grepl(catalogo_sabores[[nom_s]], tl, perl = TRUE)) {
      sab_det <- c(sab_det, nom_s)
    }
  }
  if ("carne a la parrilla" %in% sab_det) sab_det <- setdiff(sab_det, "carne")
  if ("res" %in% sab_det && !grepl("\\bcarne\\s+y\\s+res\\b", tl, perl = TRUE)) {
    # Si aparece "carne" junto a "res" sin conjunción explícita, conservar "res" salvo que sea mezcla real
    if (!grepl("\\bpollo\\s+y\\s+carne\\b|\\bcarne\\s+cerdo\\b|\\bcarne\\s+vegetales\\b", tl, perl = TRUE)) {
      sab_det <- setdiff(sab_det, "carne")
    }
  }
  sabor_str <- if (length(sab_det) > 0) paste(unique(sab_det), collapse = " + ") else NA_character_

  # 5. Talla, dimensión física, color o rango de peso (en medicamentos/accesorios/snacks)
  extras <- character()

  # Rango de dosificación por peso con o sin guion ("de 4 a 10 kg", "7.6 15 kg", "5kg 10kg")
  es_antip <- grepl("\\b(antipulgas|antiparasitario|pipeta|nexgard|bravecto|simparica|advantix|advantage|frontline|revolution|drontal|desparasitante)\\b", tl, perl = TRUE)
  m_rango <- str_match(tl, "\\b(?:de\\s+)?(\\d+(?:[.,]\\d+)?)\\s*(?:kg)?\\s*(?:a|-|hasta)\\s*(\\d+(?:[.,]\\d+)?)\\s*kg\\b")
  if (!is.na(m_rango[1, 1])) {
    extras <- c(extras, paste0(gsub(",", ".", m_rango[1, 2]), "-", gsub(",", ".", m_rango[1, 3]), " kg"))
  } else if (es_antip) {
    m_rango2 <- str_match(tl, "\\b(\\d+(?:[.,]\\d+)?)\\s*(?:kg)?\\s+(\\d+(?:[.,]\\d+)?)\\s*kg\\b")
    if (!is.na(m_rango2[1, 1])) {
      extras <- c(extras, paste0(gsub(",", ".", m_rango2[1, 2]), "-", gsub(",", ".", m_rango2[1, 3]), " kg"))
    }
  }

  # Dimensiones físicas ("100 x 72 cm", "80 x 54 x 5 cm", "21x5cm", "5mt")
  m_dim <- str_extract(tl, "\\b\\d+(?:[.,]\\d+)?\\s*x\\s*\\d+(?:[.,]\\d+)?(?:\\s*x\\s*\\d+(?:[.,]\\d+)?)?\\s*(?:cms?|mm|m)\\b|\\b\\d+(?:[.,]\\d+)?\\s*(?:mts?|metros?)\\b")
  if (!is.na(m_dim)) extras <- c(extras, str_squish(m_dim))

  # Tallas explícitas ("Talla M", "XL", "XS", o letra S/M/L aislada en accesorios/ropa)
  es_alimento_principal <- grepl("\\b(alimento|comida|concentrado)\\b", tl, perl = TRUE)
  m_talla <- str_match(tl, "\\btalla\\s+(xxxl|xxl|xl|xs|s|m|l|[0-9]+)\\b|\\b(xxxl|xxl|xl|xs)\\b")
  if (!is.na(m_talla[1, 1])) {
    t_val <- toupper(na.omit(c(m_talla[1, 2], m_talla[1, 3]))[1])
    extras <- c(extras, paste("Talla", t_val))
  } else if (!es_alimento_principal) {
    # En accesorios (arnés, bozal, cama, collar, jaula, ropa) capturar S / M / L aislado (ej. "Malla M Negro", "Resistente L")
    m_sml <- str_match(tl, "(?:\\b(?:malla|resistente|collar|arnes|bozal|cama|jaula|leia|cozy|gris|rosa|negro|azul)\\s+(s|m|l)\\b|\\b(s|m|l)$)")
    if (!is.na(m_sml[1, 1])) {
      t_val2 <- toupper(na.omit(c(m_sml[1, 2], m_sml[1, 3]))[1])
      extras <- c(extras, paste("Talla", t_val2))
    }
  }

  # Tamaños descriptivos ("Grande", "Mediano", "Pequeño") cuando no fueron ya capturados como talla de raza
  if (!tiene_raza_peq && !tiene_raza_mg && !tiene_todos_tam) {
    if (grepl("\\b(grandes?|maxi)\\b", tl, perl = TRUE)) {
      extras <- c(extras, "Grande")
    } else if (grepl("\\b(medianos?|mediana)\\b", tl, perl = TRUE)) {
      extras <- c(extras, "Mediano")
    } else if (grepl("\\b(pequenos?|pequena|mini)\\b", tl, perl = TRUE)) {
      extras <- c(extras, "Pequeño")
    }
  }

  m_color <- str_extract(tl, "\\b(azul|rojo|rosado|rosa|verde|negro|blanco|gris|amarillo|morado|lila|cafe|beige|vinotinto|turquesa)\\b")
  if (!is.na(m_color) && is.na(sabor_str)) {
    extras <- c(extras, tools::toTitleCase(m_color))
  }
  talla_str <- if (length(extras) > 0) paste(unique(extras), collapse = " ") else NA_character_

  partes <- na.omit(c(especie, etapa_str, sublinea_str, sabor_str, talla_str))
  variante_final <- if (length(partes) > 0) paste(partes, collapse = " | ") else NA_character_

  list(
    variante = variante_final,
    especie = especie,
    etapa = etapa_str,
    sublinea = sublinea_str,
    sabor_fragancia = sabor_str,
    talla_color = talla_str
  )
}

#' Extrae todos los atributos estructurados para un anuncio individual o data.frame de anuncios
extraer_atributos_corpus <- function(df_anuncios, catalogo = obtener_catalogo_marcas_canonicas(), umbral_norm = 0.20) {
  if (is.character(df_anuncios)) {
    df_anuncios <- data.frame(
      id_anuncio = paste0("doc_", seq_along(df_anuncios)),
      texto_original = df_anuncios,
      marca = NA_character_,
      stringsAsFactors = FALSE
    )
  }

  col_marca_bd <- if ("marca" %in% names(df_anuncios)) {
    df_anuncios$marca
  } else if ("marca_bd" %in% names(df_anuncios)) {
    df_anuncios$marca_bd
  } else {
    rep(NA_character_, nrow(df_anuncios))
  }

  excl <- detectar_exclusiones_corpus(df_anuncios$texto_original)
  n <- nrow(df_anuncios)

  vec_pre <- limpiar_html_y_simbolos(df_anuncios$texto_original)
  vec_ascii_low <- str_squish(normalizar_tildes_unicode(pasar_a_minusculas(vec_pre)))
  vec_ascii_up  <- toupper(vec_ascii_low)

  marca_ext     <- character(n)
  contenido_ext <- numeric(n)
  unidad_ext    <- character(n)
  num_und_ext   <- integer(n)
  cont_unit_ext <- numeric(n)
  variante_ext  <- character(n)
  especie_ext   <- character(n)
  etapa_ext     <- character(n)
  sublinea_ext  <- character(n)
  sabor_ext     <- character(n)
  talla_ext     <- character(n)

  for (i in seq_len(n)) {
    txt_i <- df_anuncios$texto_original[i]
    mbd_i <- col_marca_bd[i]

    marca_ext[i] <- extraer_marca_texto(txt_i, marca_bd = mbd_i, catalogo = catalogo, umbral_norm = umbral_norm, txt_ascii_up = vec_ascii_up[i])
    pres_i <- extraer_presentacion_texto(txt_i, txt_ascii_low = vec_ascii_low[i])
    contenido_ext[i] <- pres_i$contenido
    unidad_ext[i]    <- pres_i$unidad
    num_und_ext[i]   <- pres_i$num_unidades
    cont_unit_ext[i] <- pres_i$contenido_unitario

    var_i <- extraer_variante_texto(txt_i, txt_ascii_low = vec_ascii_low[i], marca_extraida = marca_ext[i])
    variante_ext[i] <- var_i$variante
    especie_ext[i]  <- var_i$especie
    etapa_ext[i]    <- var_i$etapa
    sublinea_ext[i] <- var_i$sublinea
    sabor_ext[i]    <- var_i$sabor_fragancia
    talla_ext[i]    <- var_i$talla_color
  }

  texto_norm <- normalizar_texto(df_anuncios$texto_original)

  data.frame(
    id_anuncio = as.character(df_anuncios$id_anuncio),
    excluido_corpus = excl$excluido_corpus,
    motivo_exclusion = excl$motivo_exclusion,
    marca_extraida = marca_ext,
    contenido = contenido_ext,
    unidad = unidad_ext,
    num_unidades = num_und_ext,
    contenido_unitario = cont_unit_ext,
    variante = variante_ext,
    especie = especie_ext,
    etapa = etapa_ext,
    sublinea = sublinea_ext,
    sabor_fragancia = sabor_ext,
    talla_color = talla_ext,
    texto_normalizado = texto_norm,
    stringsAsFactors = FALSE
  )
}

#' Guarda la tabla `atributos_texto` en SQLite sin modificar tablas originales
guardar_atributos_sqlite <- function(df_atributos, ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con), add = TRUE)

  dbExecute(con, "DROP TABLE IF EXISTS atributos_texto")
  dbExecute(con, "
    CREATE TABLE atributos_texto (
      id_anuncio TEXT PRIMARY KEY,
      excluido_corpus INTEGER NOT NULL DEFAULT 0,
      motivo_exclusion TEXT,
      marca_extraida TEXT,
      contenido REAL,
      unidad TEXT,
      num_unidades INTEGER NOT NULL DEFAULT 1,
      contenido_unitario REAL,
      variante TEXT,
      especie TEXT,
      etapa TEXT,
      sublinea TEXT,
      sabor_fragancia TEXT,
      talla_color TEXT,
      texto_normalizado TEXT
    )
  ")
  dbWriteTable(con, "atributos_texto", df_atributos, append = TRUE)
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atrib_marca ON atributos_texto(marca_extraida)")
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atrib_unidad ON atributos_texto(unidad)")
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atrib_excluido ON atributos_texto(excluido_corpus)")
  invisible(nrow(df_atributos))
}

# =======================================================================
# 6. CARACTERIZACIÓN COMPLETA DEL CORPUS (SECCIÓN 3 DEL ENUNCIADO)
# =======================================================================

caracterizar_corpus <- function(ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(RSQLite::SQLite(), ruta_db, flags = RSQLite::SQLITE_RO)
  on.exit(dbDisconnect(con), add = TRUE)

  df <- dbGetQuery(con, "
    SELECT a.id_anuncio, c.Comercio AS comercio, a.marca AS marca_bd, a.texto_original
    FROM anuncios a
    JOIN comercios c ON a.id_comercio = c.id_comercio
  ")

  excl <- detectar_exclusiones_corpus(df$texto_original)
  df$excluido_corpus <- excl$excluido_corpus
  df$motivo_exclusion <- excl$motivo_exclusion

  df_excl <- df[df$excluido_corpus == 1, , drop = FALSE]
  df_val  <- df[df$excluido_corpus == 0, , drop = FALSE]

  # Longitudes y conteos sobre el corpus válido
  df_val$n_chars <- nchar(df_val$texto_original)
  df_val$n_palabras_crudas <- str_count(str_squish(df_val$texto_original), "\\S+")

  toks_norm <- tokenizar_corpus(df_val$texto_original, incluir_bigramas = FALSE)
  df_val$n_tokens_norm <- lengths(toks_norm)

  resumen_comercio <- df_val %>%
    group_by(comercio) %>%
    summarise(
      anuncios_validos = n(),
      excluidos = sum(df$comercio == unique(comercio) & df$excluido_corpus == 1),
      sin_descripcion_larga = n(),
      texto_corto_lt20c = sum(n_chars < 20),
      texto_corto_le3w  = sum(n_palabras_crudas <= 3),
      min_chars = min(n_chars),
      mediana_chars = median(n_chars),
      media_chars = round(mean(n_chars), 1),
      max_chars = max(n_chars),
      mediana_tokens = median(n_tokens_norm),
      media_tokens = round(mean(n_tokens_norm), 1),
      .groups = "drop"
    )

  # Detección de ruido: HTML, entidades, emojis/símbolos especiales, inglés, duplicados
  n_html_tags <- sum(grepl("<[^>]+>", df_val$texto_original))
  n_html_ent  <- sum(grepl("&[a-zA-Z0-9#]+;", df_val$texto_original))
  # Emojis Unicode reales (bloques suplementarios Pictographs/Emoticons) vs símbolos comerciales (®, ×, NBSP)
  n_emojis    <- sum(grepl("[\\x{1F300}-\\x{1FAFF}\\x{2600}-\\x{27BF}]", df_val$texto_original, perl = TRUE))
  n_simbolos  <- sum(grepl("[\u00ae\u2122\u00a9\u00d7\u00a0#|]", df_val$texto_original, perl = TRUE))
  n_ingles    <- sum(grepl("(?i)\\b(chicken|flavor|recipe|with|puppy|dogs|cats|litter|treat|treats|tuna|beef|turkey|grain\\s+free|wild|chew|bowl|grooming|size)\\b", df_val$texto_original, perl = TRUE))

  dup_df <- df_val %>%
    group_by(texto_original) %>%
    summarise(n = n(), n_com = n_distinct(comercio), .groups = "drop") %>%
    filter(n > 1)

  marcas_prot <- tolower(normalizar_tildes_unicode(obtener_catalogo_marcas_canonicas()$marcas_canonicas))
  marcas_prot <- unique(unlist(strsplit(marcas_prot, "\\s+")))
  tabla_vocab <- calcular_impacto_normalizacion(df_val$texto_original, marcas_protegidas = marcas_prot)

  list(
    total_anuncios_bd = nrow(df),
    total_excluidos = nrow(df_excl),
    detalle_excluidos = df_excl[, c("id_anuncio", "comercio", "marca_bd", "texto_original", "motivo_exclusion")],
    total_corpus_valido = nrow(df_val),
    resumen_por_comercio = resumen_comercio,
    ruido = list(
      html_tags = n_html_tags,
      html_entidades = n_html_ent,
      emojis = n_emojis,
      simbolos_especiales = n_simbolos,
      textos_con_ingles = n_ingles,
      grupos_texto_repetido = nrow(dup_df),
      anuncios_en_repetidos = sum(dup_df$n),
      grupos_repetidos_mismo_comercio = sum(dup_df$n > dup_df$n_com),
      grupos_repetidos_entre_comercios = sum(dup_df$n_com > 1)
    ),
    distribucion_longitud = list(
      caracteres = summary(df_val$n_chars),
      palabras_crudas = summary(df_val$n_palabras_crudas),
      tokens_normalizados = summary(df_val$n_tokens_norm)
    ),
    impacto_vocabulario = tabla_vocab
  )
}

# =======================================================================
# 7. CORRECTOR ORTOGRÁFICO DE CONSULTAS BASADO EN DISTANCIA DE EDICIÓN
# =======================================================================

#' Construye el diccionario de referencia del corrector a partir del corpus válido y el gazetteer
construir_vocabulario_corrector <- function(
  textos_corpus,
  catalogo = obtener_catalogo_marcas_canonicas(),
  min_df_vocab = 2L
) {
  # Tokenizamos el corpus ANTES de stemming agresivo (hasta paso 4: minúsculas, sin tildes, unidades unificadas)
  # para que las sugerencias mostradas en "se buscó: ..." sean palabras legibles y naturales en español,
  # complementando también con las formas normalizadas.
  x_legible <- estandarizar_unidades_y_puntuacion(
    normalizar_tildes_unicode(pasar_a_minusculas(limpiar_html_y_simbolos(textos_corpus)))
  )
  toks_por_doc <- lapply(x_legible, function(s) {
    if (nchar(s) == 0) character(0) else unique(strsplit(s, "\\s+")[[1]])
  })
  todos <- unlist(toks_por_doc, use.names = FALSE)
  todos <- todos[!grepl("[0-9]", todos) & nchar(todos) >= 3]
  tab_df <- sort(table(todos), decreasing = TRUE)

  # Filtrar hapax raros (posibles typos del propio catálogo como "deshiratada" o "pedigr") usando min_df_vocab
  vocab_df <- data.frame(
    termino = names(tab_df),
    df = as.integer(tab_df),
    stringsAsFactors = FALSE
  )
  # Excluir typos conocidos del catálogo para que no impidan corregir hacia la forma bien escrita
  typos_catalogo <- c("deshiratada", "deshiratadas", "desidratada", "pedigre", "pedigr", "dogourm", "aste", "esterilado", "pach")
  vocab_limpio <- vocab_df[vocab_df$df >= min_df_vocab & !(vocab_df$termino %in% typos_catalogo), , drop = FALSE]

  # Agregar tokens de marcas canónicas del gazetteer con peso alto para garantizar protección y corrección hacia marcas válidas
  marcas_toks <- unique(unlist(strsplit(
    gsub("[^a-z0-9 ]", " ", tolower(normalizar_tildes_unicode(catalogo$marcas_canonicas))),
    "\\s+"
  )))
  marcas_toks <- marcas_toks[nchar(marcas_toks) >= 2 & !grepl("^[0-9]+$", marcas_toks)]

  faltantes_marca <- setdiff(marcas_toks, vocab_limpio$termino)
  if (length(faltantes_marca) > 0) {
    vocab_limpio <- rbind(
      vocab_limpio,
      data.frame(termino = faltantes_marca, df = rep(50L, length(faltantes_marca)), stringsAsFactors = FALSE)
    )
  }

  # Incluir términos frecuentes de consulta del usuario (sinónimos/categoría general) si tienen presencia mínima o equivalente
  terminos_dominio_extra <- c("champu", "shampoo", "anticaspa", "protector", "solar", "jabon", "tabletas", "pastillas", "concentrado")
  faltantes_dom <- setdiff(terminos_dominio_extra, vocab_limpio$termino)
  if (length(faltantes_dom) > 0) {
    vocab_limpio <- rbind(
      vocab_limpio,
      data.frame(termino = faltantes_dom, df = rep(5L, length(faltantes_dom)), stringsAsFactors = FALSE)
    )
  }

  list(
    vocabulario = vocab_limpio,
    marcas_tokens = marcas_toks,
    stopwords_validas = unique(c(obtener_stopwords_depuradas(), MODIFICADORES_CONSERVADOS))
  )
}

#' Corrige errores de digitación en una consulta usando distancia de edición de Levenshtein
#' Reglas explícitas de protección:
#'   1. No corrige números, medidas ni unidades ("400", "400ml", "1.5kg", "x3", "200g").
#'   2. No corrige marcas válidas del gazetteer.
#'   3. No corrige palabras válidas ya presentes en el vocabulario del corpus o modificadores/stopwords.
#'   4. No corrige tokens muy cortos (<= 2 caracteres) ni palabras lejanas (umbral adaptativo: dist <= 1 si largo 4-5, dist <= 2 si largo >= 6 y ratio <= 0.34).
corregir_consulta <- function(consulta, modelo_corrector) {
  if (is.null(consulta) || length(consulta) == 0 || is.na(consulta[1])) {
    return(list(
      consulta_original = "",
      consulta_corregida = "",
      hubo_correccion = FALSE,
      cambios = data.frame(original = character(), corregido = character(), distancia = integer(), stringsAsFactors = FALSE)
    ))
  }

  consulta_orig <- trimws(gsub("\\s+", " ", gsub("[[:cntrl:]]", " ", as.character(consulta[1]))))
  if (nchar(consulta_orig) == 0) {
    return(list(
      consulta_original = "",
      consulta_corregida = "",
      hubo_correccion = FALSE,
      cambios = data.frame(original = character(), corregido = character(), distancia = integer(), stringsAsFactors = FALSE)
    ))
  }

  # Soportar que `modelo_corrector` sea directamente un vector character de vocabulario en pruebas unitarias simples
  if (is.character(modelo_corrector)) {
    modelo_corrector <- list(
      vocabulario = data.frame(termino = unique(tolower(normalizar_tildes_unicode(modelo_corrector))), df = 10L, stringsAsFactors = FALSE),
      marcas_tokens = character(),
      stopwords_validas = unique(c(obtener_stopwords_depuradas(), MODIFICADORES_CONSERVADOS))
    )
  }

  # Tokenizar consulta conservando unidades pegadas o números sin deformarlos
  q_clean <- estandarizar_unidades_y_puntuacion(normalizar_tildes_unicode(pasar_a_minusculas(limpiar_html_y_simbolos(consulta_orig))))
  if (nchar(q_clean) == 0) {
    return(list(
      consulta_original = consulta_orig,
      consulta_corregida = consulta_orig,
      hubo_correccion = FALSE,
      cambios = data.frame(original = character(), corregido = character(), distancia = integer(), stringsAsFactors = FALSE)
    ))
  }

  toks <- strsplit(q_clean, "\\s+")[[1]]
  vocab_df <- modelo_corrector$vocabulario
  marcas_set <- modelo_corrector$marcas_tokens
  sw_set <- modelo_corrector$stopwords_validas

  toks_corr <- toks
  reg_cambios <- list()

  for (i in seq_along(toks)) {
    tk <- toks[i]

    # Regla 1: Nunca corregir tokens que contengan dígitos (números, tamaños, unidades, multipacks: "400", "400ml", "x3", "1.5kg")
    if (grepl("[0-9]", tk)) next

    # Regla 2: Nunca corregir tokens muy cortos (<= 3 letras salvo typos de 4+ letras) o stopwords/modificadores válidos
    if (nchar(tk) <= 3 || tk %in% sw_set) next

    # Regla 3: Nunca corregir marcas válidas del gazetteer ni palabras ya válidas del vocabulario (ni sus plurales directos)
    tk_sing <- sub("s$", "", tk)
    if (tk %in% marcas_set || tk %in% vocab_df$termino || (nchar(tk_sing) >= 4 && tk_sing %in% vocab_df$termino)) {
      next
    }

    # Filtrar candidatos por longitud cercana (|len_cand - len_tk| <= 2)
    cands <- vocab_df[abs(nchar(vocab_df$termino) - nchar(tk)) <= 2, , drop = FALSE]
    if (nrow(cands) == 0) next

    dists <- as.numeric(utils::adist(tk, cands$termino))
    max_d <- if (nchar(tk) <= 5) 1L else 2L
    ratio <- dists / pmax(nchar(tk), nchar(cands$termino))

    ok <- which(dists >= 1 & dists <= max_d & ratio <= 0.34)
    if (length(ok) == 0) next

    cands_ok <- cands[ok, , drop = FALSE]
    cands_ok$dist <- dists[ok]
    # Priorizar: 1) menor distancia de edición, 2) coincidencia de letra inicial, 3) mayor frecuencia documental (df)
    cands_ok$misma_inicial <- substr(cands_ok$termino, 1, 1) == substr(tk, 1, 1)
    cands_ok <- cands_ok[order(cands_ok$dist, -as.integer(cands_ok$misma_inicial), -cands_ok$df), , drop = FALSE]

    mejor_termino <- cands_ok$termino[1]
    toks_corr[i] <- mejor_termino
    reg_cambios[[length(reg_cambios) + 1]] <- data.frame(
      original = tk,
      corregido = mejor_termino,
      distancia = as.integer(cands_ok$dist[1]),
      stringsAsFactors = FALSE
    )
  }

  cambios_df <- if (length(reg_cambios) > 0) {
    do.call(rbind, reg_cambios)
  } else {
    data.frame(original = character(), corregido = character(), distancia = integer(), stringsAsFactors = FALSE)
  }

  hubo <- nrow(cambios_df) > 0
  consulta_final <- if (hubo) paste(toks_corr, collapse = " ") else consulta_orig

  list(
    consulta_original = consulta_orig,
    consulta_corregida = consulta_final,
    hubo_correccion = hubo,
    cambios = cambios_df
  )
}


# =======================================================================
# 8. FASE 2: REPRESENTACIÓN VECTORIAL DISPERSA Y BUSCADOR (CLASES 22 Y 23)
# =======================================================================

#' Expande tokens de número+unidad con su magnitud canónica y número base
#' Ejemplo: "1.5kg" -> c("1.5kg", "1500g", "1500"); "400ml" -> c("400ml", "400")
expandir_tokens_busqueda <- function(toks) {
  if (length(toks) == 0) return(toks)
  extras <- character()
  for (tk in toks) {
    m <- str_match(tk, "^(\\d+(?:\\.\\d+)?)(kg|g|mg|ml|l|lb|oz|und|tab)$")
    if (!is.na(m[1, 1])) {
      num_v <- suppressWarnings(as.numeric(m[1, 2]))
      uni_v <- m[1, 3]
      if (!is.na(num_v)) {
        extras <- c(extras, m[1, 2])
        if (uni_v == "kg") {
          g_val <- as.character(round(num_v * 1000, 0))
          extras <- c(extras, paste0(g_val, "g"), g_val)
        } else if (uni_v == "l") {
          ml_val <- as.character(round(num_v * 1000, 0))
          extras <- c(extras, paste0(ml_val, "ml"), ml_val)
        } else if (uni_v == "lb") {
          g_val <- as.character(round(num_v * 453.592, 0))
          extras <- c(extras, paste0(g_val, "g"), g_val)
        }
      }
    }
  }
  c(toks, unique(extras))
}

#' Construye representaciones vectoriales dispersas (dgCMatrix) para TF-IDF + Coseno y BM25
#' Nunca convierte matrices completas a formato denso.
construir_indice_buscador <- function(
  df_corpus,
  min_df = NULL,
  max_doc_prop = 0.90,
  min_df_bigrama = NULL,
  k1 = 1.2,
  b = 0.75
) {
  # Completar atributos automáticamente si se invoca sobre un data.frame sintético de prueba
  cols_req_attr <- c("excluido_corpus", "marca_extraida", "contenido", "unidad", "num_unidades", "variante")
  if (!all(cols_req_attr %in% names(df_corpus))) {
    attrs <- extraer_atributos_corpus(df_corpus)
    cols_nuevas <- setdiff(names(attrs), c("id_anuncio", intersect(names(df_corpus), names(attrs))))
    df_corpus <- cbind(df_corpus, attrs[, cols_nuevas, drop = FALSE])
  }
  if (!("comercio" %in% names(df_corpus))) {
    df_corpus$comercio <- "ComercioDemo"
  }
  if (!("precio" %in% names(df_corpus))) {
    df_corpus$precio <- NA_real_
  }
  if (!("fecha_consulta" %in% names(df_corpus))) {
    df_corpus$fecha_consulta <- NA_character_
  }

  # Filtrar únicamente anuncios válidos de la categoría (excluido_corpus == 0)
  df_val <- df_corpus[is.na(df_corpus$excluido_corpus) | df_corpus$excluido_corpus == 0, , drop = FALSE]
  rownames(df_val) <- NULL
  n_docs <- nrow(df_val)
  if (n_docs == 0) stop("El corpus válido está vacío; no es posible construir el índice.")

  # Parámetros adaptativos para soportar tanto el corpus real (N=2342) como corpus sintéticos pequeños en tests
  if (is.null(min_df)) min_df <- if (n_docs >= 50L) 2L else 1L
  if (is.null(min_df_bigrama)) min_df_bigrama <- if (n_docs >= 50L) 3L else 1L

  catalogo <- obtener_catalogo_marcas_canonicas()
  marcas_prot <- unique(unlist(strsplit(tolower(normalizar_tildes_unicode(catalogo$marcas_canonicas)), "\\s+")))

  # 1. Tokenizar unigramas + expansión numérica + bigramas filtrados
  uni_base <- tokenizar_corpus(
    df_val$texto_original,
    quitar_stopwords = TRUE,
    aplicar_stemming = TRUE,
    incluir_bigramas = FALSE,
    marcas_protegidas = marcas_prot
  )
  uni_exp <- lapply(uni_base, expandir_tokens_busqueda)

  lista_bg <- lapply(uni_base, function(v) {
    if (length(v) < 2) character(0) else paste(v[-length(v)], v[-1], sep = "_")
  })
  bg_unicos <- unlist(lapply(lista_bg, unique), use.names = FALSE)
  if (length(bg_unicos) > 0) {
    tab_bg <- table(bg_unicos)
    bigramas_validos <- names(tab_bg)[tab_bg >= min_df_bigrama]
  } else {
    bigramas_validos <- character(0)
  }

  docs_tokens <- mapply(function(u, b) {
    c(u, b[b %in% bigramas_validos])
  }, uni_exp, lista_bg, SIMPLIFY = FALSE)

  # 2. Construir vocabulario crudo y aplicar filtrado por frecuencia documental (DF)
  terminos_unicos_doc <- unlist(lapply(docs_tokens, unique), use.names = FALSE)
  tab_df_crudo <- table(terminos_unicos_doc)
  n_vocab_crudo <- length(tab_df_crudo)

  max_df <- max(2L, floor(max_doc_prop * n_docs))
  vocab <- sort(names(tab_df_crudo)[tab_df_crudo >= min_df & tab_df_crudo <= max_df])
  if (length(vocab) == 0) {
    vocab <- sort(names(tab_df_crudo))
  }
  n_vocab <- length(vocab)
  vocab_map <- setNames(seq_len(n_vocab), vocab)

  # 3. Construir matriz término-documento dispersa M_tf (N_docs x V_vocab) mediante tripletas (i, j, x)
  i_list <- vector("list", n_docs)
  j_list <- vector("list", n_docs)
  x_list <- vector("list", n_docs)

  for (d in seq_len(n_docs)) {
    tk_d <- docs_tokens[[d]]
    if (length(tk_d) == 0) next
    idx_v <- vocab_map[tk_d]
    idx_v <- idx_v[!is.na(idx_v)]
    if (length(idx_v) == 0) next
    tab_d <- table(idx_v)
    i_list[[d]] <- rep.int(d, length(tab_d))
    j_list[[d]] <- as.integer(names(tab_d))
    x_list[[d]] <- as.numeric(tab_d)
  }

  i_vec <- unlist(i_list, use.names = FALSE)
  j_vec <- unlist(j_list, use.names = FALSE)
  x_vec <- unlist(x_list, use.names = FALSE)

  M_tf <- Matrix::sparseMatrix(
    i = i_vec,
    j = j_vec,
    x = x_vec,
    dims = c(n_docs, n_vocab),
    dimnames = list(df_val$id_anuncio, vocab)
  )

  # 4. Estrategia 1: TF-IDF sublineal (1 + log(tf)) con IDF suavizado y normalización L2 por fila (coseno)
  df_vec <- Matrix::colSums(M_tf > 0)
  idf_tfidf <- as.numeric(log((n_docs + 1) / (df_vec + 1)) + 1)

  M_tf_sub <- M_tf
  M_tf_sub@x <- 1 + log(M_tf_sub@x)
  M_tfidf <- M_tf_sub %*% Matrix::Diagonal(n = n_vocab, x = idf_tfidf)

  normas_l2 <- sqrt(Matrix::rowSums(M_tfidf ^ 2))
  inv_normas <- ifelse(normas_l2 > 0, 1 / normas_l2, 0)
  W_tfidf <- Matrix::Diagonal(n = n_docs, x = inv_normas) %*% M_tfidf
  W_tfidf <- methods::as(W_tfidf, "dgCMatrix")

  # 5. Estrategia 2: Okapi BM25 precalculado en formato disperso (k1, b)
  dl_vec <- as.numeric(Matrix::rowSums(M_tf))
  avgdl <- mean(dl_vec[dl_vec > 0])
  if (is.na(avgdl) || avgdl <= 0) avgdl <- 1
  idf_bm25 <- as.numeric(log((n_docs - df_vec + 0.5) / (df_vec + 0.5) + 1))

  # Operar directamente sobre las tripletas no nulas (i_vec, j_vec, x_vec)
  denom_bm25 <- x_vec + k1 * (1 - b + b * (dl_vec[i_vec] / avgdl))
  pesos_bm25 <- idf_bm25[j_vec] * ((x_vec * (k1 + 1)) / denom_bm25)

  W_bm25 <- Matrix::sparseMatrix(
    i = i_vec,
    j = j_vec,
    x = pesos_bm25,
    dims = c(n_docs, n_vocab),
    dimnames = list(df_val$id_anuncio, vocab)
  )

  # 6. Calcular precio por unidad de contenido sin mezclar unidades distintas
  df_val$precio_unidad_contenido <- ifelse(
    !is.na(df_val$precio) & df_val$precio > 0 &
      !is.na(df_val$contenido) & df_val$contenido > 0 & !is.na(df_val$unidad),
    round(df_val$precio / df_val$contenido, 2),
    NA_real_
  )
  df_val$unidad_precio_contenido <- ifelse(
    !is.na(df_val$precio_unidad_contenido),
    paste0("COP/", df_val$unidad),
    NA_character_
  )

  nnz <- length(M_tf@x)
  prop_no_cero <- nnz / (as.numeric(n_docs) * as.numeric(n_vocab))

  metricas <- list(
    n_documentos = n_docs,
    n_vocab_crudo = n_vocab_crudo,
    n_vocab_filtrado = n_vocab,
    n_bigramas_incluidos = sum(grepl("_", vocab)),
    min_df = min_df,
    max_doc_prop = max_doc_prop,
    entradas_no_cero = nnz,
    proporcion_no_cero = prop_no_cero,
    porcentaje_no_cero = round(100 * prop_no_cero, 4),
    porcentaje_dispersidad = round(100 * (1 - prop_no_cero), 4),
    avgdl_tokens = round(avgdl, 2),
    bm25_k1 = k1,
    bm25_b = b
  )

  indice <- list(
    metadatos = df_val,
    tokens_unigrama = uni_base,
    vocab = vocab,
    vocab_map = vocab_map,
    bigramas_validos = bigramas_validos,
    marcas_protegidas = marcas_prot,
    idf_tfidf = idf_tfidf,
    idf_bm25 = idf_bm25,
    M_tf = M_tf,
    W_tfidf = W_tfidf,
    W_bm25 = W_bm25,
    metricas = metricas,
    fecha_construccion = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  )
  indice$metricas$memoria_indice_mb <- round(as.numeric(utils::object.size(indice)) / (1024^2), 3)
  indice
}

#' Construye el índice completo directamente desde `comparador_precios.sqlite`
construir_indice_desde_sqlite <- function(ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(RSQLite::SQLite(), ruta_db, flags = RSQLite::SQLITE_RO)
  on.exit(dbDisconnect(con), add = TRUE)

  df_join <- dbGetQuery(con, "
    SELECT
      u.id_anuncio,
      u.id_comercio,
      u.comercio,
      u.marca_bd,
      u.texto_original,
      u.pagina_origen,
      u.categoria_t2,
      u.es_comparable_t2,
      u.precio,
      u.precio_x_und,
      u.fecha_consulta,
      u.id_ejecucion,
      u.en_promocion,
      u.estado_disponibilidad,
      at.excluido_corpus,
      at.marca_extraida,
      at.contenido,
      at.unidad,
      at.num_unidades,
      at.contenido_unitario,
      at.variante,
      at.especie,
      at.etapa,
      at.sublinea,
      at.sabor_fragancia,
      at.talla_color
    FROM v_ultimo_precio_todos u
    JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
    WHERE at.excluido_corpus = 0
    ORDER BY u.id_anuncio
  ")

  construir_indice_buscador(df_join)
}

#' Ejecuta una búsqueda por ranking vectorial sobre el índice precalculado
#' Estrategias soportadas:
#'   - "tfidf_coseno": TF-IDF sublineal de unigramas+bigramas con similitud coseno
#'   - "bm25": Okapi BM25 probabilístico sobre representación dispersa
#'   - "hibrido_bm25_atributos": BM25 combinado con coincidencia estructurada de atributos extraídos
buscar_anuncios <- function(
  consulta,
  indice,
  estrategia = c("hibrido_bm25_atributos", "bm25", "tfidf_coseno"),
  top_k = 10L,
  modelo_corrector = NULL,
  usar_correccion = TRUE,
  filtros = NULL
) {
  estrategia <- match.arg(estrategia)

  # Validación estricta de seguridad sobre la consulta
  if (is.null(consulta) || length(consulta) == 0 || is.na(consulta[1])) consulta <- ""
  q_raw <- trimws(gsub("\\s+", " ", gsub("[[:cntrl:]]", " ", as.character(consulta[1]))))
  if (nchar(q_raw) > 120L) q_raw <- substr(q_raw, 1L, 120L)

  vacio_df <- data.frame(
    posicion = integer(),
    id_anuncio = character(),
    puntaje = numeric(),
    comercio = character(),
    texto_original = character(),
    marca_extraida = character(),
    presentacion_extraida = character(),
    contenido = numeric(),
    unidad = character(),
    num_unidades = integer(),
    variante = character(),
    precio = numeric(),
    fecha_consulta = character(),
    precio_unidad_contenido = numeric(),
    unidad_precio_contenido = character(),
    es_menor_precio_unitario = logical(),
    stringsAsFactors = FALSE
  )

  if (nchar(q_raw) == 0) {
    return(list(
      resultados = vacio_df,
      consulta_original = "",
      consulta_efectiva = "",
      hubo_correccion = FALSE,
      estrategia = estrategia,
      mensaje = "Ingresa una consulta en lenguaje natural para buscar productos."
    ))
  }

  # 1. Corrección ortográfica opcional
  hubo_corr <- FALSE
  q_efectiva <- q_raw
  info_corr <- NULL
  if (isTRUE(usar_correccion) && !is.null(modelo_corrector)) {
    info_corr <- corregir_consulta(q_raw, modelo_corrector)
    if (info_corr$hubo_correccion) {
      hubo_corr <- TRUE
      q_efectiva <- info_corr$consulta_corregida
    }
  }

  # 2. Tokenización de la consulta idéntica a la del índice
  q_uni <- tokenizar_corpus(
    q_efectiva,
    quitar_stopwords = TRUE,
    aplicar_stemming = TRUE,
    incluir_bigramas = FALSE,
    marcas_protegidas = indice$marcas_protegidas
  )[[1]]

  q_exp <- expandir_tokens_busqueda(q_uni)
  q_bg <- if (length(q_uni) >= 2) paste(q_uni[-length(q_uni)], q_uni[-1], sep = "_") else character(0)
  q_toks <- c(q_exp, q_bg[q_bg %in% indice$bigramas_validos])

  idx_q <- indice$vocab_map[q_toks]
  idx_q <- idx_q[!is.na(idx_q)]

  if (length(idx_q) == 0) {
    return(list(
      resultados = vacio_df,
      consulta_original = q_raw,
      consulta_efectiva = q_efectiva,
      hubo_correccion = hubo_corr,
      estrategia = estrategia,
      mensaje = "No se encontraron anuncios relevantes para los términos ingresados en esta categoría."
    ))
  }

  tab_q <- table(idx_q)
  j_q <- as.integer(names(tab_q))
  tf_q <- as.numeric(tab_q)
  n_vocab <- length(indice$vocab)

  # 3. Cálculo vectorial disperso del puntaje según estrategia
  if (estrategia == "tfidf_coseno") {
    w_q <- (1 + log(tf_q)) * indice$idf_tfidf[j_q]
    norm_q <- sqrt(sum(w_q ^ 2))
    if (norm_q > 0) w_q <- w_q / norm_q
    q_sp <- Matrix::sparseMatrix(i = j_q, j = rep.int(1L, length(j_q)), x = w_q, dims = c(n_vocab, 1L))
    puntajes <- as.numeric(indice$W_tfidf %*% q_sp)
  } else {
    # Base BM25 disperso
    q_bin <- Matrix::sparseMatrix(i = j_q, j = rep.int(1L, length(j_q)), x = rep.int(1, length(j_q)), dims = c(n_vocab, 1L))
    s_bm25 <- as.numeric(indice$W_bm25 %*% q_bin)

    if (estrategia == "bm25") {
      puntajes <- s_bm25
    } else {
      # Estrategia 3: Híbrida (BM25 normalizado + alineación estructurada de atributos extraídos)
      puntajes <- rep(0, length(s_bm25))
      activos <- which(s_bm25 > 0)
      if (length(activos) > 0) {
        max_bm <- max(s_bm25[activos])
        s_lex <- s_bm25[activos] / ifelse(max_bm > 0, max_bm, 1)

        meta_act <- indice$metadatos[activos, , drop = FALSE]
        q_marca <- extraer_marca_texto(q_efectiva)
        q_pres  <- extraer_presentacion_texto(q_efectiva)
        q_var   <- extraer_variante_texto(q_efectiva, marca_extraida = q_marca)
        # Números sueltos en la consulta (ej. "champu anticaspa 400" donde 400 no lleva unidad explícita)
        nums_q  <- suppressWarnings(as.numeric(str_extract_all(q_efectiva, "\\b\\d+(?:[.,]\\d+)?\\b")[[1]]))
        nums_q  <- nums_q[!is.na(nums_q)]

        bonus <- rep(0, length(activos))

        # A) Coincidencia de marca
        if (!is.na(q_marca)) {
          m_eq <- !is.na(meta_act$marca_extraida) & meta_act$marca_extraida == q_marca
          m_df <- !is.na(meta_act$marca_extraida) & meta_act$marca_extraida != q_marca
          bonus[m_eq] <- bonus[m_eq] + 0.22
          bonus[m_df] <- bonus[m_df] - 0.18
        }

        # B) Coincidencia de contenido y unidad normalizados (o magnitud numérica desnuda)
        if (!is.na(q_pres$contenido) && !is.na(q_pres$unidad)) {
          tiene_c <- !is.na(meta_act$contenido) & !is.na(meta_act$unidad)
          rel_err <- ifelse(tiene_c, abs(meta_act$contenido - q_pres$contenido) / pmax(meta_act$contenido, q_pres$contenido), Inf)
          c_ok <- tiene_c & meta_act$unidad == q_pres$unidad & rel_err <= 0.02
          c_no <- tiene_c & (!c_ok)
          bonus[c_ok] <- bonus[c_ok] + 0.25
          bonus[c_no] <- bonus[c_no] - 0.16
          if (q_pres$num_unidades > 1L) {
            mp_ok <- meta_act$num_unidades == q_pres$num_unidades
            bonus[mp_ok] <- bonus[mp_ok] + 0.08
          }
        } else if (length(nums_q) > 0) {
          c_num_ok <- (!is.na(meta_act$contenido) & meta_act$contenido %in% nums_q) |
                      (!is.na(meta_act$contenido_unitario) & meta_act$contenido_unitario %in% nums_q) |
                      (meta_act$num_unidades > 1L & meta_act$num_unidades %in% nums_q)
          c_num_no <- !is.na(meta_act$contenido) & !c_num_ok
          bonus[c_num_ok] <- bonus[c_num_ok] + 0.20
          bonus[c_num_no] <- bonus[c_num_no] - 0.10
        }

        # C) Coincidencia de especie, etapa, sublínea y sabor
        if (!is.na(q_var$especie)) {
          sp_ok <- !is.na(meta_act$especie) & (meta_act$especie == q_var$especie | meta_act$especie == "Perro/Gato")
          sp_no <- !is.na(meta_act$especie) & meta_act$especie != "Perro/Gato" & meta_act$especie != q_var$especie
          bonus[sp_ok] <- bonus[sp_ok] + 0.10
          bonus[sp_no] <- bonus[sp_no] - 0.20
        }
        if (!is.na(q_var$etapa)) {
          et_ok <- !is.na(meta_act$etapa) & meta_act$etapa == q_var$etapa
          bonus[et_ok] <- bonus[et_ok] + 0.08
        }
        if (!is.na(q_var$sabor_fragancia)) {
          sb_ok <- !is.na(meta_act$sabor_fragancia) & grepl(gsub(" \\+ ", "|", q_var$sabor_fragancia), meta_act$sabor_fragancia)
          bonus[sb_ok] <- bonus[sb_ok] + 0.10
        }
        if (!is.na(q_var$sublinea)) {
          sl_ok <- !is.na(meta_act$sublinea) & meta_act$sublinea == q_var$sublinea
          bonus[sl_ok] <- bonus[sl_ok] + 0.10
        }

        puntajes[activos] <- pmax(0.0001, 0.70 * s_lex + pmin(0.30, pmax(-0.25, bonus)))
      }
    }
  }

  # 4. Filtrar positivos + filtros opcionales del panel lateral
  meta <- indice$metadatos
  keep <- puntajes > 0

  if (!is.null(filtros)) {
    if (!is.null(filtros$comercios) && length(filtros$comercios) > 0) {
      keep <- keep & (meta$comercio %in% filtros$comercios)
    }
    if (!is.null(filtros$marcas) && length(filtros$marcas) > 0) {
      keep <- keep & (!is.na(meta$marca_extraida) & meta$marca_extraida %in% filtros$marcas)
    }
    if (!is.null(filtros$especies) && length(filtros$especies) > 0) {
      keep <- keep & (!is.na(meta$especie) & toupper(meta$especie) %in% toupper(filtros$especies))
    }
    if (!is.null(filtros$subcategorias) && length(filtros$subcategorias) > 0 && "categoria_t2" %in% names(meta)) {
      keep <- keep & (meta$categoria_t2 %in% filtros$subcategorias)
    }
    if (!is.null(filtros$temas) && length(filtros$temas) > 0 && "tema_nombre" %in% names(meta)) {
      keep <- keep & (meta$tema_nombre %in% filtros$temas)
    }
    if (!is.null(filtros$precio_min) && !is.na(filtros$precio_min)) {
      keep <- keep & (!is.na(meta$precio) & meta$precio >= filtros$precio_min)
    }
    if (!is.null(filtros$precio_max) && !is.na(filtros$precio_max)) {
      keep <- keep & (!is.na(meta$precio) & meta$precio <= filtros$precio_max)
    }
    if (isTRUE(filtros$solo_comparables) && "es_comparable_t2" %in% names(meta)) {
      keep <- keep & (meta$es_comparable_t2 == 1)
    }
    if (isTRUE(filtros$solo_promociones) && "en_promocion" %in% names(meta)) {
      keep <- keep & (meta$en_promocion == 1)
    }
  }

  idx_keep <- which(keep)
  if (length(idx_keep) == 0) {
    return(list(
      resultados = vacio_df,
      consulta_original = q_raw,
      consulta_efectiva = q_efectiva,
      hubo_correccion = hubo_corr,
      estrategia = estrategia,
      mensaje = "Ningún anuncio relevante coincide con la consulta y los filtros seleccionados."
    ))
  }

  ord <- idx_keep[order(-puntajes[idx_keep], meta$precio[idx_keep], na.last = TRUE)]
  if (!is.null(top_k) && top_k > 0 && length(ord) > top_k) {
    ord <- ord[seq_len(top_k)]
  }

  res <- meta[ord, , drop = FALSE]
  res$posicion <- seq_len(nrow(res))
  res$puntaje <- round(puntajes[ord], 4)
  res$presentacion_extraida <- ifelse(
    !is.na(res$contenido) & !is.na(res$unidad),
    ifelse(res$num_unidades > 1L & res$unidad != "unidad",
           paste0(res$contenido, " ", res$unidad, " (", res$num_unidades, " und)"),
           paste0(res$contenido, " ", res$unidad)),
    NA_character_
  )

  # Señalar la opción con menor precio por unidad de contenido SIN mezclar unidades distintas (g vs mL vs unidad)
  res$es_menor_precio_unitario <- FALSE
  valid_pu <- which(!is.na(res$precio_unidad_contenido) & !is.na(res$unidad))
  if (length(valid_pu) > 0) {
    # Tomar la unidad predominante entre los resultados con precio unitario válido (p. ej. "g" en alimentos o "mL" en líquidos)
    tab_u <- sort(table(res$unidad[valid_pu]), decreasing = TRUE)
    unidad_ref <- names(tab_u)[1]
    cand_u <- valid_pu[res$unidad[valid_pu] == unidad_ref]
    min_val <- min(res$precio_unidad_contenido[cand_u], na.rm = TRUE)
    res$es_menor_precio_unitario[cand_u[res$precio_unidad_contenido[cand_u] == min_val]] <- TRUE
  }

  cols_out <- intersect(
    c("posicion", "id_anuncio", "puntaje", "comercio", "texto_original",
      "marca_extraida", "presentacion_extraida", "contenido", "unidad",
      "num_unidades", "variante", "precio", "fecha_consulta",
      "precio_unidad_contenido", "unidad_precio_contenido",
      "es_menor_precio_unitario", "en_promocion", "estado_disponibilidad", "categoria_t2"),
    names(res)
  )

  list(
    resultados = res[, cols_out, drop = FALSE],
    consulta_original = q_raw,
    consulta_efectiva = q_efectiva,
    hubo_correccion = hubo_corr,
    cambios_ortograficos = if (!is.null(info_corr)) info_corr$cambios else NULL,
    estrategia = estrategia,
    mensaje = NULL
  )
}

#' Mide el tiempo promedio de respuesta de consultas usando los objetos precalculados
medir_tiempos_buscador <- function(indice, modelo_corrector = NULL, repeticiones = 25L) {
  consultas_bench <- c(
    "alimento perro adulto chunky pollo",
    "champu antikaspa mascota 400",
    "arena sanitaria gatos lavanda 10kg",
    "dog chow cachorro raza pequena 1kg",
    "comida humeda gato salmon 85g",
    "antipulgas nexgard perro",
    "royal canin bulldog cachorro",
    "snack dental perros"
  )
  estrategias <- c("tfidf_coseno", "bm25", "hibrido_bm25_atributos")

  res_bench <- lapply(estrategias, function(est) {
    tiempos_ms <- numeric(length(consultas_bench) * repeticiones)
    k <- 0L
    for (r in seq_len(repeticiones)) {
      for (q in consultas_bench) {
        k <- k + 1L
        t0 <- proc.time()[["elapsed"]]
        buscar_anuncios(q, indice = indice, estrategia = est, top_k = 10L, modelo_corrector = modelo_corrector)
        tiempos_ms[k] <- (proc.time()[["elapsed"]] - t0) * 1000
      }
    }
    data.frame(
      estrategia = est,
      n_ejecuciones = length(tiempos_ms),
      promedio_ms = round(mean(tiempos_ms), 3),
      mediana_ms = round(stats::median(tiempos_ms), 3),
      p95_ms = round(as.numeric(stats::quantile(tiempos_ms, 0.95)), 3),
      max_ms = round(max(tiempos_ms), 3),
      stringsAsFactors = FALSE
    )
  })
  do.call(rbind, res_bench)
}

# =======================================================================
# 9. FASE 3: EMPAREJAMIENTO AUTOMÁTICO ENTRE COMERCIOS (SIN FUGA DE DATOS)
# =======================================================================

#' Verifica compatibilidad estricta de variante (especie, etapa, talla de raza, sublínea y sabor)
son_variantes_compatibles <- function(meta, i, j) {
  # 1. Especie compatible
  sp_i <- meta$especie[i]; sp_j <- meta$especie[j]
  if (!is.na(sp_i) && !is.na(sp_j) && sp_i != sp_j) return(FALSE)

  # 2. Etapa de vida y talla de raza
  et_i <- ifelse(is.na(meta$etapa[i]), "", meta$etapa[i])
  et_j <- ifelse(is.na(meta$etapa[j]), "", meta$etapa[j])

  # Cachorro y Senior son mutuamente excluyentes frente a Adulto o vacío
  cach_i <- grepl("Cachorro", et_i, fixed = TRUE)
  cach_j <- grepl("Cachorro", et_j, fixed = TRUE)
  if (cach_i != cach_j) return(FALSE)

  sen_i <- grepl("Senior", et_i, fixed = TRUE)
  sen_j <- grepl("Senior", et_j, fixed = TRUE)
  if (sen_i != sen_j) return(FALSE)

  est_i <- grepl("Esterilizado", et_i, fixed = TRUE)
  est_j <- grepl("Esterilizado", et_j, fixed = TRUE)
  if (est_i != est_j) return(FALSE)

  # Tallas de raza explícitas (Raza pequeña vs Raza mediana/grande vs Todos los tamaños)
  rp_i <- grepl("Raza pequeña", et_i, fixed = TRUE)
  rp_j <- grepl("Raza pequeña", et_j, fixed = TRUE)
  if (rp_i != rp_j) return(FALSE)

  rmg_i <- grepl("Raza mediana/grande", et_i, fixed = TRUE)
  rmg_j <- grepl("Raza mediana/grande", et_j, fixed = TRUE)
  if (rmg_i != rmg_j) return(FALSE)

  tt_i <- grepl("Todos los tamaños", et_i, fixed = TRUE)
  tt_j <- grepl("Todos los tamaños", et_j, fixed = TRUE)
  if ((tt_i && (rp_j || rmg_j)) || (tt_j && (rp_i || rmg_i))) return(FALSE)

  # 3. Sublíneas y fórmulas diferenciadoras
  sl_i <- if ("sublinea" %in% names(meta)) meta$sublinea[i] else NA_character_
  sl_j <- if ("sublinea" %in% names(meta)) meta$sublinea[j] else NA_character_
  if (!identical(sl_i, sl_j)) return(FALSE)

  # 4. Sabores / proteínas / fragancias
  sb_i <- meta$sabor_fragancia[i]
  sb_j <- meta$sabor_fragancia[j]
  if (is.na(sb_i) != is.na(sb_j)) return(FALSE)
  if (!is.na(sb_i) && !is.na(sb_j)) {
    set_i <- sort(strsplit(sb_i, " \\+ ")[[1]])
    set_j <- sort(strsplit(sb_j, " \\+ ")[[1]])
    if (!identical(set_i, set_j)) return(FALSE)
  }

  # 5. Talla / color en accesorios o medicamentos cuando ambos lo declaran
  tc_i <- if ("talla_color" %in% names(meta)) meta$talla_color[i] else NA_character_
  tc_j <- if ("talla_color" %in% names(meta)) meta$talla_color[j] else NA_character_
  if (!is.na(tc_i) && !is.na(tc_j) && tc_i != tc_j) return(FALSE)

  TRUE
}

#' Emparejamiento automático de anuncios equivalentes entre comercios distintos
#' ANTI-FUGA: Elimina explícitamente cualquier columna de identificadores manuales/homologados
#' y utiliza únicamente similitud textual sobre `texto_original` + atributos de `atributos_texto`.
emparejar_anuncios_comercios <- function(
  indice_o_df,
  umbral = 0.45,
  tolerancia_contenido = 0.015,
  exigir_marca = TRUE,
  metodo_nombre = "hibrido_tfidf_jaccard_atributos"
) {
  indice <- if (is.data.frame(indice_o_df)) {
    # Barrera anti-fuga: descartar columnas prohibidas antes de construir cualquier representación
    cols_prohibidas <- c("id_homologado", "Producto", "Comparable", "ean", "sku", "invima")
    df_limpio <- indice_o_df[, setdiff(names(indice_o_df), cols_prohibidas), drop = FALSE]
    construir_indice_buscador(df_limpio)
  } else {
    indice_o_df
  }

  # Barrera anti-fuga sobre metadatos del índice
  meta <- indice$metadatos[, setdiff(names(indice$metadatos), c("id_homologado", "Producto", "Comparable", "es_comparable_t2")), drop = FALSE]
  W_t <- Matrix::t(indice$W_tfidf) # V x N para extracción rápida de columnas dispersas
  toks_list <- indice$tokens_unigrama

  # Filtrar anuncios elegibles (presentación válida y, si exigir_marca=TRUE, marca extraída presente)
  elegibles <- which(
    !is.na(meta$contenido) & meta$contenido > 0 &
    !is.na(meta$unidad) & !is.na(meta$num_unidades) &
    (!exigir_marca | !is.na(meta$marca_extraida))
  )

  vacio_pares <- data.frame(
    id_anuncio_1 = character(),
    comercio_1 = character(),
    id_anuncio_2 = character(),
    comercio_2 = character(),
    marca = character(),
    contenido = numeric(),
    unidad = character(),
    num_unidades = integer(),
    variante_1 = character(),
    variante_2 = character(),
    sim_tfidf = numeric(),
    sim_jaccard = numeric(),
    sim_atributos = numeric(),
    puntaje = numeric(),
    metodo = character(),
    stringsAsFactors = FALSE
  )

  if (length(elegibles) < 2) return(vacio_pares)

  # Bloqueo exacto por (marca_extraida, unidad, num_unidades)
  clave_bloque <- paste(
    ifelse(is.na(meta$marca_extraida[elegibles]), "_SIN_MARCA_", meta$marca_extraida[elegibles]),
    meta$unidad[elegibles],
    meta$num_unidades[elegibles],
    sep = "||"
  )
  bloques <- split(elegibles, clave_bloque)
  bloques <- bloques[lengths(bloques) >= 2L]
  if (length(bloques) == 0) return(vacio_pares)

  # Tokens genéricos de categoría que aportan poco poder discriminativo dentro de una misma marca
  stopwords_dominio_jaccard <- c("alimento", "comida", "concentrado", "mascota")

  lista_pares <- list()

  for (idxs in bloques) {
    # Si todos pertenecen al mismo comercio, saltar bloque
    if (length(unique(meta$comercio[idxs])) < 2L) next

    # Submatriz coseno solo dentro del bloque pequeño (típicamente 2 a 30 anuncios)
    W_sub <- W_t[, idxs, drop = FALSE]
    sim_mat <- Matrix::crossprod(W_sub) # k x k simétrica

    k_b <- length(idxs)
    for (a in seq_len(k_b - 1L)) {
      for (b_idx in seq(from = a + 1L, to = k_b)) {
        i <- idxs[a]
        j <- idxs[b_idx]

        # Solo emparejar anuncios de comercios distintos
        if (meta$comercio[i] == meta$comercio[j]) next

        # Ordenar canónicamente por comercio (Exito < Jumbo < Olimpica) y luego por id_anuncio
        if (meta$comercio[i] > meta$comercio[j]) {
          tmp <- i; i <- j; j <- tmp
        }

        # Regla estricta de contenido normalizado (rechaza 400 ml vs 700 ml, 85 g vs 100 g, etc.)
        c_i <- meta$contenido[i]; c_j <- meta$contenido[j]
        if (abs(c_i - c_j) / max(c_i, c_j) > tolerancia_contenido) next

        # Regla estricta de compatibilidad de variante (especie, etapa, talla, sublínea, sabor)
        if (!son_variantes_compatibles(meta, i, j)) next

        # 1. Similitud coseno TF-IDF
        s_tfidf <- as.numeric(sim_mat[a, b_idx])

        # 2. Similitud Jaccard sobre tokens normalizados distintivos
        t_i <- setdiff(unique(toks_list[[i]]), stopwords_dominio_jaccard)
        t_j <- setdiff(unique(toks_list[[j]]), stopwords_dominio_jaccard)
        if (length(t_i) == 0 && length(t_j) == 0) {
          s_jacc <- 0
        } else {
          s_jacc <- length(intersect(t_i, t_j)) / length(union(t_i, t_j))
        }

        # 3. Puntaje de completitud y acuerdo de atributos estructurados
        tiene_esp <- !is.na(meta$especie[i]) && !is.na(meta$especie[j]) && meta$especie[i] == meta$especie[j]
        tiene_etp <- !is.na(meta$etapa[i]) && !is.na(meta$etapa[j]) && meta$etapa[i] == meta$etapa[j]
        tiene_det <- (!is.na(meta$sabor_fragancia[i]) && !is.na(meta$sabor_fragancia[j])) ||
                     ("sublinea" %in% names(meta) && !is.na(meta$sublinea[i]) && !is.na(meta$sublinea[j]))
        s_attr <- 0.60 + (if (tiene_esp) 0.15 else 0) + (if (tiene_etp) 0.10 else 0) + (if (tiene_det) 0.15 else 0)

        puntaje <- round(0.50 * s_tfidf + 0.30 * s_jacc + 0.20 * s_attr, 4)

        if (puntaje >= umbral) {
          lista_pares[[length(lista_pares) + 1L]] <- data.frame(
            id_anuncio_1 = meta$id_anuncio[i],
            comercio_1 = meta$comercio[i],
            id_anuncio_2 = meta$id_anuncio[j],
            comercio_2 = meta$comercio[j],
            marca = ifelse(is.na(meta$marca_extraida[i]), "", meta$marca_extraida[i]),
            contenido = round((c_i + c_j) / 2, 2),
            unidad = meta$unidad[i],
            num_unidades = meta$num_unidades[i],
            variante_1 = ifelse(is.na(meta$variante[i]), "", meta$variante[i]),
            variante_2 = ifelse(is.na(meta$variante[j]), "", meta$variante[j]),
            sim_tfidf = round(s_tfidf, 4),
            sim_jaccard = round(s_jacc, 4),
            sim_atributos = round(s_attr, 4),
            puntaje = puntaje,
            metodo = metodo_nombre,
            stringsAsFactors = FALSE
          )
        }
      }
    }
  }

  if (length(lista_pares) == 0) return(vacio_pares)
  out <- do.call(rbind, lista_pares)
  out[order(-out$puntaje, out$marca, out$contenido), , drop = FALSE]
}

#' Evalúa Precisión, Recall y F1 a lo largo de una rejilla de umbrales contra pares de referencia auditados
evaluar_umbrales_emparejamiento <- function(
  pares_candidatos_sin_umbral,
  pares_referencia_positivos,
  universo_ids_evaluacion,
  umbrales = seq(0.30, 0.85, by = 0.05)
) {
  hacer_llave <- function(id1, id2) {
    ifelse(id1 < id2, paste0(id1, "||", id2), paste0(id2, "||", id1))
  }

  ref_keys <- unique(hacer_llave(pares_referencia_positivos$id_anuncio_1, pares_referencia_positivos$id_anuncio_2))
  n_pos_ref <- length(ref_keys)

  # Restringir predicciones al universo de anuncios evaluados en el conjunto de referencia
  sub_pred <- pares_candidatos_sin_umbral[
    pares_candidatos_sin_umbral$id_anuncio_1 %in% universo_ids_evaluacion &
    pares_candidatos_sin_umbral$id_anuncio_2 %in% universo_ids_evaluacion,
    , drop = FALSE
  ]
  sub_pred$llave <- hacer_llave(sub_pred$id_anuncio_1, sub_pred$id_anuncio_2)

  filas <- lapply(umbrales, function(u) {
    pred_u <- unique(sub_pred$llave[sub_pred$puntaje >= u])
    tp <- sum(pred_u %in% ref_keys)
    fp <- sum(!(pred_u %in% ref_keys))
    fn <- n_pos_ref - tp
    prec <- if ((tp + fp) > 0) tp / (tp + fp) else 1
    rec  <- if (n_pos_ref > 0) tp / n_pos_ref else 0
    f1   <- if ((prec + rec) > 0) 2 * prec * rec / (prec + rec) else 0
    data.frame(
      umbral = u,
      pares_predichos_ref = length(pred_u),
      TP = tp,
      FP = fp,
      FN = fn,
      precision = round(prec, 4),
      recall = round(rec, 4),
      F1 = round(f1, 4),
      stringsAsFactors = FALSE
    )
  })
  do.call(rbind, filas)
}

#' Agrupa pares emparejados en clústeres de producto equivalente (componentes conexas)
#' y resume cuántos productos están disponibles en 3 comercios y en al menos 2 comercios
resumir_productos_emparejados <- function(df_pares, meta_anuncios) {
  if (nrow(df_pares) == 0) {
    return(list(grupos = data.frame(), n_grupos_al_menos_2 = 0L, n_grupos_3_comercios = 0L))
  }

  nodos <- sort(unique(c(df_pares$id_anuncio_1, df_pares$id_anuncio_2)))
  padre <- setNames(nodos, nodos)
  encontrar <- function(x) {
    while (padre[[x]] != x) x <- padre[[x]]
    x
  }

  for (r in seq_len(nrow(df_pares))) {
    r1 <- encontrar(df_pares$id_anuncio_1[r])
    r2 <- encontrar(df_pares$id_anuncio_2[r])
    if (r1 != r2) {
      if (r1 < r2) padre[[r2]] <- r1 else padre[[r1]] <- r2
    }
  }
  raices <- vapply(nodos, encontrar, character(1))
  comp_list <- split(nodos, raices)

  meta_sub <- meta_anuncios[match(nodos, meta_anuncios$id_anuncio), , drop = FALSE]
  mapa_com <- setNames(meta_sub$comercio, meta_sub$id_anuncio)
  mapa_mar <- setNames(meta_sub$marca_extraida, meta_sub$id_anuncio)
  mapa_txt <- setNames(meta_sub$texto_original, meta_sub$id_anuncio)

  grupos_df <- lapply(seq_along(comp_list), function(idx_g) {
    ids_g <- comp_list[[idx_g]]
    coms_g <- sort(unique(mapa_com[ids_g]))
    data.frame(
      id_grupo_auto = sprintf("EMP_%03d", idx_g),
      marca = mapa_mar[ids_g[1]],
      ejemplo_texto = mapa_txt[ids_g[1]],
      n_anuncios = length(ids_g),
      n_comercios = length(coms_g),
      comercios = paste(coms_g, collapse = "+"),
      stringsAsFactors = FALSE
    )
  })
  grupos_df <- do.call(rbind, grupos_df)

  list(
    grupos = grupos_df,
    n_grupos_al_menos_2 = sum(grupos_df$n_comercios >= 2L),
    n_grupos_3_comercios = sum(grupos_df$n_comercios == 3L),
    n_grupos_solo_2_comercios = sum(grupos_df$n_comercios == 2L)
  )
}

#' Guarda los resultados de emparejamiento en la tabla `emparejamientos_auto` de SQLite
guardar_emparejamientos_sqlite <- function(df_pares, ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con), add = TRUE)

  if (!("estado" %in% names(df_pares))) {
    df_pares$estado <- "propuesta"
  }
  if (!("id_par" %in% names(df_pares))) {
    df_pares$id_par <- seq_len(nrow(df_pares))
  }

  cols_tabla <- c(
    "id_par", "id_anuncio_1", "comercio_1", "id_anuncio_2", "comercio_2",
    "marca", "contenido", "unidad", "num_unidades", "variante_1", "variante_2",
    "sim_tfidf", "sim_jaccard", "sim_atributos", "puntaje", "metodo", "estado"
  )
  df_save <- df_pares[, intersect(cols_tabla, names(df_pares)), drop = FALSE]

  dbExecute(con, "DROP TABLE IF EXISTS emparejamientos_auto")
  dbExecute(con, "
    CREATE TABLE emparejamientos_auto (
      id_par INTEGER PRIMARY KEY,
      id_anuncio_1 TEXT NOT NULL,
      comercio_1 TEXT NOT NULL,
      id_anuncio_2 TEXT NOT NULL,
      comercio_2 TEXT NOT NULL,
      marca TEXT,
      contenido REAL,
      unidad TEXT,
      num_unidades INTEGER,
      variante_1 TEXT,
      variante_2 TEXT,
      sim_tfidf REAL,
      sim_jaccard REAL,
      sim_atributos REAL,
      puntaje REAL NOT NULL,
      metodo TEXT NOT NULL,
      estado TEXT NOT NULL CHECK (estado IN ('propuesta', 'validada', 'rechazada'))
    )
  ")
  dbWriteTable(con, "emparejamientos_auto", df_save, append = TRUE)
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emp_a1 ON emparejamientos_auto(id_anuncio_1)")
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emp_a2 ON emparejamientos_auto(id_anuncio_2)")
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emp_estado ON emparejamientos_auto(estado)")
  invisible(nrow(df_save))
}

#' Aplica las decisiones manuales de revisión de pares en `emparejamientos_auto` y resume precisión
aplicar_revision_manual_emparejamientos <- function(
  ruta_csv = "pares_revisados_manual.csv",
  ruta_db = "comparador_precios.sqlite"
) {
  if (!file.exists(ruta_csv) && file.exists("pares_revisados.csv")) {
    ruta_csv <- "pares_revisados.csv"
  }
  if (!file.exists(ruta_csv)) {
    stop("No se encontró el archivo de pares revisados manualmente: ", ruta_csv)
  }

  rev <- utils::read.csv(ruta_csv, stringsAsFactors = FALSE, encoding = "UTF-8")
  rev$decision_manual <- tolower(trimws(as.character(rev$decision_manual)))
  validos <- rev[rev$decision_manual %in% c("validada", "rechazada"), , drop = FALSE]
  if (nrow(validos) == 0) {
    stop("El archivo ", ruta_csv, " no contiene decisiones 'validada' o 'rechazada' en decision_manual.")
  }

  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con), add = TRUE)

  dbBegin(con)
  n_actualizados <- 0L
  for (r in seq_len(nrow(validos))) {
    afectadas <- dbExecute(
      con,
      "UPDATE emparejamientos_auto
       SET estado = ?
       WHERE (id_anuncio_1 = ? AND id_anuncio_2 = ?)
          OR (id_anuncio_1 = ? AND id_anuncio_2 = ?)",
      params = list(
        validos$decision_manual[r],
        validos$id_anuncio_1[r], validos$id_anuncio_2[r],
        validos$id_anuncio_2[r], validos$id_anuncio_1[r]
      )
    )
    n_actualizados <- n_actualizados + as.integer(afectadas > 0)
  }
  dbCommit(con)

  # Precisión fuera de muestra total y por estrato
  n_tot <- nrow(validos)
  n_val <- sum(validos$decision_manual == "validada")
  n_rec <- sum(validos$decision_manual == "rechazada")
  prec_muestral <- n_val / n_tot

  resumen_estratos <- validos %>%
    group_by(estrato_puntaje) %>%
    summarise(
      n_revisados = n(),
      validadas = sum(decision_manual == "validada"),
      rechazadas = sum(decision_manual == "rechazada"),
      precision = round(validadas / n_revisados, 4),
      puntaje_min = round(min(puntaje), 4),
      puntaje_max = round(max(puntaje), 4),
      .groups = "drop"
    )

  # Estimador estratificado (cada estrato representa un tercil del total de propuestas fuera de referencia)
  prec_estratificada <- round(mean(resumen_estratos$precision), 4)

  # Clasificación de patrones de error en los pares rechazados
  rechazados_df <- validos[validos$decision_manual == "rechazada", , drop = FALSE]
  if (nrow(rechazados_df) > 0 && "observaciones_manual" %in% names(rechazados_df)) {
    obs_low <- tolower(rechazados_df$observaciones_manual)
    rechazados_df$patron_error <- ifelse(
      grepl("higiene|shampoo|variante na", obs_low),
      "Variantes funcionales de higiene/shampoo con variante = NA",
      ifelse(
        grepl("sabor|colapsad|conejo", obs_low),
        "Sabores colapsados en macro-token (atún vs. pescado blanco) o ausentes (conejo)",
        ifelse(
          grepl("etapa", obs_low),
          "Etapa fisiológica omitida en título corto de un comercio",
          "Sublíneas comerciales, dietas veterinarias o razas/especies no extraídas"
        )
      )
    )
  }

  conteo_estados <- dbGetQuery(con, "
    SELECT estado, COUNT(*) AS n
    FROM emparejamientos_auto
    GROUP BY estado
    ORDER BY estado
  ")

  list(
    n_revisados = n_tot,
    n_validadas_manual = n_val,
    n_rechazadas_manual = n_rec,
    n_actualizados_bd = n_actualizados,
    precision_muestral = round(prec_muestral, 4),
    precision_estratificada = prec_estratificada,
    por_estrato = resumen_estratos,
    rechazados_detalle = rechazados_df,
    conteo_estados_bd = conteo_estados
  )
}

#' Obtiene los productos con emparejamientos `validada` presentes simultáneamente en los 3 comercios
#' (aptos para agregarse a la canasta ampliada de la Fase 6)
obtener_productos_validados_3_comercios <- function(ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(RSQLite::SQLite(), ruta_db, flags = RSQLite::SQLITE_RO)
  on.exit(dbDisconnect(con), add = TRUE)

  if (!dbExistsTable(con, "emparejamientos_auto")) {
    return(list(grupos_3_comercios = data.frame(), anuncios_3_comercios = data.frame(), resumen = list()))
  }

  emp_val <- dbGetQuery(con, "SELECT * FROM emparejamientos_auto WHERE estado = 'validada'")
  emp_act <- dbGetQuery(con, "SELECT * FROM emparejamientos_auto WHERE estado != 'rechazada'")
  meta_an <- dbGetQuery(con, "
    SELECT
      u.id_anuncio, u.comercio, u.texto_original, u.precio, u.fecha_consulta, u.es_comparable_t2,
      at.marca_extraida, at.contenido, at.unidad, at.num_unidades, at.variante
    FROM v_ultimo_precio_todos u
    JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
    WHERE at.excluido_corpus = 0
  ")

  res_val <- resumir_productos_emparejados(emp_val, meta_an)
  res_act <- resumir_productos_emparejados(emp_act, meta_an)

  # Reconstruir membresía exacta anuncio -> grupo para los grupos validados en los 3 comercios
  anuncios_3c <- data.frame()
  grupos_3c <- data.frame()
  if (nrow(emp_val) > 0 && res_val$n_grupos_3_comercios > 0) {
    nodos <- sort(unique(c(emp_val$id_anuncio_1, emp_val$id_anuncio_2)))
    padre <- setNames(nodos, nodos)
    encontrar <- function(x) { while (padre[[x]] != x) x <- padre[[x]]; x }
    for (r in seq_len(nrow(emp_val))) {
      r1 <- encontrar(emp_val$id_anuncio_1[r])
      r2 <- encontrar(emp_val$id_anuncio_2[r])
      if (r1 != r2) {
        if (r1 < r2) padre[[r2]] <- r1 else padre[[r1]] <- r2
      }
    }
    raices <- vapply(nodos, encontrar, character(1))
    comp_list <- split(nodos, raices)

    k3 <- 0L
    filas_g <- list()
    filas_a <- list()
    for (idx_g in seq_along(comp_list)) {
      ids_g <- comp_list[[idx_g]]
      sub_m <- meta_an[meta_an$id_anuncio %in% ids_g, , drop = FALSE]
      coms <- sort(unique(sub_m$comercio))
      if (length(coms) == 3L) {
        k3 <- k3 + 1L
        gid <- sprintf("VAL3C_%02d", k3)
        marca_g <- stats::na.omit(sub_m$marca_extraida)[1]
        cont_g  <- stats::na.omit(sub_m$contenido)[1]
        uni_g   <- stats::na.omit(sub_m$unidad)[1]
        var_g   <- sub_m$variante[!is.na(sub_m$variante) & nchar(sub_m$variante) > 0]
        var_lbl <- if (length(var_g) > 0) var_g[which.max(nchar(var_g))] else "Estándar"
        etiqueta <- sprintf("%s · %s %s (%s)", marca_g, cont_g, uni_g, var_lbl)
        es_nuevo_fuera_t2 <- any(sub_m$es_comparable_t2 == 0)

        filas_g[[k3]] <- data.frame(
          id_grupo_validado = gid,
          marca = marca_g,
          contenido = cont_g,
          unidad = uni_g,
          variante_resumen = var_lbl,
          nombre_amigable = etiqueta,
          n_anuncios = nrow(sub_m),
          n_comercios = 3L,
          incluye_anuncio_fuera_t2 = es_nuevo_fuera_t2,
          precio_min = min(sub_m$precio, na.rm = TRUE),
          precio_max = max(sub_m$precio, na.rm = TRUE),
          stringsAsFactors = FALSE
        )
        sub_m$id_grupo_validado <- gid
        sub_m$nombre_amigable <- etiqueta
        filas_a[[k3]] <- sub_m
      }
    }
    grupos_3c <- do.call(rbind, filas_g)
    anuncios_3c <- do.call(rbind, filas_a)
  }

  list(
    grupos_3_comercios = grupos_3c,
    anuncios_3_comercios = anuncios_3c,
    resumen = list(
      pares_validada = nrow(emp_val),
      productos_validada_al_menos_2 = res_val$n_grupos_al_menos_2,
      productos_validada_3_comercios = res_val$n_grupos_3_comercios,
      productos_validada_2_comercios = res_val$n_grupos_solo_2_comercios,
      productos_activos_al_menos_2 = res_act$n_grupos_al_menos_2,
      productos_activos_3_comercios = res_act$n_grupos_3_comercios,
      productos_activos_2_comercios = res_act$n_grupos_solo_2_comercios
    )
  )
}

# =======================================================================
# 10. FASE 4: AGRUPACIÓN TEMÁTICA NO SUPERVISADA (LSA + K-MEANS ESFÉRICO)
# =======================================================================

#' Construye la matriz término-documento dispersa para descubrimiento de temas
#' ANTI-FUGA: No utiliza `categoria_t2`, subcategorías de los comercios ni IDs homologados.
#' Filtra gramajes numéricos, conectores funcionales, marcas del gazetteer y términos ubicuos
#' (DF > max_doc_prop * N) para agrupar por tipo/tema de producto y no por marca o peso.
construir_matriz_tematica_dispersa <- function(
  indice,
  min_df = NULL,
  max_doc_prop = 0.25
) {
  M_base <- indice$M_tf
  vocab_full <- indice$vocab
  n_docs <- nrow(M_base)
  if (is.null(min_df)) min_df <- if (n_docs >= 50L) 3L else 1L

  sw_topicos <- c(
    "para", "con", "sin", "no", "mas", "muy", "s", "m", "l", "xl", "xs",
    "talla", "nuevo", "oferta", "pack", "marca", "exclusiva",
    "comida", "alimento", "concentrado"
  )
  marcas_set <- unique(c(
    indice$marcas_protegidas,
    "purina", "italcol", "attire", "petys", "coltoys"
  ))

  partes_v <- strsplit(vocab_full, "_")
  tiene_medida <- grepl("(^|_)([0-9]|x[0-9])", vocab_full)
  tiene_sw_top <- vapply(partes_v, function(p) any(p %in% sw_topicos), logical(1))
  tiene_marca  <- vapply(partes_v, function(p) any(p %in% marcas_set), logical(1))

  cols_cand <- which(!tiene_medida & !tiene_sw_top & !tiene_marca)
  if (length(cols_cand) < 5L) cols_cand <- which(!tiene_medida)

  M_top <- M_base[, cols_cand, drop = FALSE]
  colnames(M_top) <- vocab_full[cols_cand]

  df_v <- Matrix::colSums(M_top > 0)
  max_df <- max(min_df + 1L, floor(max_doc_prop * n_docs))
  keep_df <- which(df_v >= min_df & df_v <= max_df)
  if (length(keep_df) < 5L) keep_df <- which(df_v >= 1L)

  terminos_filtrados_alto_df <- colnames(M_top)[df_v > max_df]
  M_top <- M_top[, keep_df, drop = FALSE]

  df_f <- Matrix::colSums(M_top > 0)
  idf_f <- as.numeric(log((n_docs + 1) / (df_f + 1)))
  M_sub <- M_top
  M_sub@x <- 1 + log(M_sub@x)
  W_top <- M_sub %*% Matrix::Diagonal(n = ncol(M_top), x = idf_f)
  rn <- sqrt(Matrix::rowSums(W_top ^ 2))
  W_top <- Matrix::Diagonal(n = n_docs, x = ifelse(rn > 0, 1 / rn, 0)) %*% W_top
  W_top <- methods::as(W_top, "dgCMatrix")
  colnames(W_top) <- colnames(M_top)
  rownames(W_top) <- rownames(M_top)

  list(
    M_tematica = M_top,
    W_tematica = W_top,
    norma_positiva = rn > 0,
    terminos_filtrados_alto_df = terminos_filtrados_alto_df,
    min_df = min_df,
    max_doc_prop = max_doc_prop
  )
}

#' Calcula la silueta media con distancia coseno en O(N * K * d) sin construir matrices N x N densas
calcular_silueta_coseno <- function(U_norm, cl) {
  K <- max(cl)
  N <- nrow(U_norm)
  if (K <= 1L || N <= K) return(0)

  S_mat <- matrix(0, nrow = ncol(U_norm), ncol = K)
  n_g <- tabulate(cl, nbins = K)
  for (g in seq_len(K)) {
    idx <- which(cl == g)
    if (length(idx) == 1L) {
      S_mat[, g] <- U_norm[idx, ]
    } else if (length(idx) > 1L) {
      S_mat[, g] <- colSums(U_norm[idx, , drop = FALSE])
    }
  }
  dots <- U_norm %*% S_mat
  sil <- numeric(N)
  for (i in seq_len(N)) {
    g_i <- cl[i]
    if (n_g[g_i] <= 1L) {
      sil[i] <- 0
    } else {
      a_i <- pmax(0, 1 - (dots[i, g_i] - 1) / (n_g[g_i] - 1))
      otros <- which(seq_len(K) != g_i & n_g > 0L)
      b_vec <- pmax(0, 1 - (dots[i, otros] / n_g[otros]))
      b_i <- min(b_vec)
      denom <- max(a_i, b_i)
      sil[i] <- if (denom > 0) (b_i - a_i) / denom else 0
    }
  }
  mean(sil)
}

#' Calcula la coherencia temática promedio NPMI sobre los top_m términos de cada grupo
calcular_coherencia_npmi <- function(W_mat, M_bin_mat, cl, top_m = 8L) {
  K <- max(cl)
  N <- nrow(M_bin_mat)
  top_m <- min(top_m, ncol(W_mat))
  if (top_m < 2L) return(0)

  coh_k <- numeric(K)
  mean_all <- as.numeric(Matrix::colSums(W_mat)) / N
  for (g in seq_len(K)) {
    idx <- which(cl == g)
    if (length(idx) == 0L) next
    mean_w <- as.numeric(Matrix::colSums(W_mat[idx, , drop = FALSE])) / length(idx)
    top_idx <- utils::head(order(-(mean_w - 0.25 * mean_all)), top_m)
    sub_b <- M_bin_mat[, top_idx, drop = FALSE]
    co_mat <- as.matrix(Matrix::crossprod(sub_b))
    df_t <- diag(co_mat)
    vals <- numeric()
    for (m in 2:top_m) {
      for (l in 1:(m - 1)) {
        p_i  <- (df_t[m] + 0.5) / (N + 1)
        p_j  <- (df_t[l] + 0.5) / (N + 1)
        p_ij <- (co_mat[m, l] + 0.5) / (N + 1)
        pmi  <- log(p_ij / (p_i * p_j))
        vals <- c(vals, pmi / (-log(p_ij)))
      }
    }
    coh_k[g] <- mean(vals)
  }
  mean(coh_k)
}

#' K-means esférico (distancia coseno) con inicialización k-means++ sobre vectores L2-normalizados
kmeans_esferico_lsa <- function(U_norm, k, nstart = 35L, max_iter = 80L, seed = 2016325L) {
  set.seed(seed + as.integer(k))
  N <- nrow(U_norm)
  best_obj <- -Inf
  best_cl <- NULL
  best_cent <- NULL

  for (st in seq_len(nstart)) {
    cent <- matrix(0, nrow = k, ncol = ncol(U_norm))
    cent[1, ] <- U_norm[sample.int(N, 1L), ]
    if (k >= 2L) {
      for (g in 2:k) {
        sims_max <- apply(U_norm %*% t(cent[1:(g - 1), , drop = FALSE]), 1, max)
        d2 <- pmax(0, 1 - sims_max) ^ 2
        probs <- if (sum(d2) > 0) d2 / sum(d2) else rep(1 / N, N)
        cent[g, ] <- U_norm[sample.int(N, 1L, prob = probs), ]
      }
    }

    cl <- integer(N)
    for (it in seq_len(max_iter)) {
      sims <- U_norm %*% t(cent)
      cl_new <- max.col(sims, ties.method = "first")
      if (identical(cl_new, cl)) break
      cl <- cl_new
      for (g in seq_len(k)) {
        idx <- which(cl == g)
        if (length(idx) == 0L) {
          cent[g, ] <- U_norm[sample.int(N, 1L), ]
        } else if (length(idx) == 1L) {
          cent[g, ] <- U_norm[idx, ]
        } else {
          v <- colSums(U_norm[idx, , drop = FALSE])
          nv <- sqrt(sum(v ^ 2))
          cent[g, ] <- if (nv > 0) v / nv else v
        }
      }
    }

    sims_f <- U_norm %*% t(cent)
    obj <- sum(sims_f[cbind(seq_len(N), cl)])
    if (obj > best_obj) {
      best_obj <- obj
      best_cl <- cl
      best_cent <- cent
    }
  }

  sims_best <- U_norm %*% t(best_cent)
  sim_doc <- sims_best[cbind(seq_len(N), best_cl)]
  list(
    cluster = best_cl,
    centers = best_cent,
    sim_centroide = sim_doc,
    sim_intra_total = best_obj,
    disim_coseno_intra = N - best_obj
  )
}

#' Asigna un nombre interpretable en español a un clúster temático según sus términos más específicos
nombrar_tema_por_terminos <- function(top_terminos, id_tema) {
  t_str <- paste(top_terminos, collapse = " ")
  if (grepl("\\b(arena|sanitaria)\\b", t_str) &&
      grepl("\\b(collar|arne|reflectivo|isabelino|trailla|correa)\\b", t_str)) {
    return("Collares, Paseo y Arena Sanitaria")
  }
  if (grepl("\\b(collar|arne|reflectivo|isabelino|trailla|correa|pechera)\\b", t_str)) {
    return("Collares, Arneses y Accesorios de Paseo")
  }
  if (grepl("\\b(snack|cremoso|cabano|delidog|omega)\\b", t_str)) {
    return("Snacks, Premios Cremosos y Cabanos")
  }
  if (grepl("\\b(mascota|juguete|plato|cama|bebedero|cepillo|fuente|tapete|champu)\\b", t_str) &&
      !grepl("^arena", top_terminos[1])) {
    return("Camas, Juguetes, Comederos e Higiene")
  }
  if (grepl("\\b(arena|sanitaria|arenero|aglomerante)\\b", t_str)) {
    return("Arena Sanitaria y Dietas Especializadas")
  }
  if (grepl("\\b(cachorro|perro_cachorro|cachorro_leche|leche)\\b", t_str)) {
    return("Nutrición para Cachorros")
  }
  if (grepl("\\b(humedo|sobre|salsa|humedo_adulto|lata)\\b", t_str) &&
      grepl("^(humedo|salmon)", top_terminos[1])) {
    return("Alimento Húmedo (Sobres, Salsa y Patés)")
  }
  if (grepl("\\b(salmon|pescado|esterilizado|atun)\\b", t_str)) {
    return("Recetas de Salmón, Pescado y Esterilizados")
  }
  if (grepl("\\b(gatito|gato_gatito|megamix|sedentario|senior|talco)\\b", t_str)) {
    return("Alimento Seco Felino (Gatitos y Senior)")
  }
  if (grepl("\\b(hpm|raza_pequeno|urinary|gato_adulto)\\b", t_str)) {
    return("Dietas Especializadas y Razas Pequeñas")
  }
  if (grepl("\\b(pollo|mini|hueso|mini_pequeno|pavo|grain_free)\\b", t_str)) {
    return("Recetas de Pollo, Razas Mini y Masticables")
  }
  if (grepl("\\b(adulto|perro_adulto|mediano|grande|proteina|carne)\\b", t_str)) {
    return("Alimento Perro Adulto (Medianos y Grandes)")
  }
  paste0("Grupo Temático ", id_tema, " (", paste(utils::head(top_terminos, 3), collapse = " / "), ")")
}

#' Ejecuta LSA (SVD truncada sobre matriz dispersa) + K-means esférico, evalúa el rango de k y perfila temas
ajustar_agrupacion_tematica <- function(
  indice,
  ks_evaluar = 4:10,
  k_optimo = NULL,
  nv_lsa = 18L,
  max_doc_prop = 0.25,
  seed = 2016325L
) {
  prep <- construir_matriz_tematica_dispersa(indice, max_doc_prop = max_doc_prop)
  M_top <- prep$M_tematica
  W_top <- prep$W_tematica
  pos_mask <- prep$norma_positiva
  idx_pos <- which(pos_mask)
  idx_zero <- which(!pos_mask)

  nv_eff <- min(as.integer(nv_lsa), nrow(W_top) - 2L, ncol(W_top) - 2L)
  nv_eff <- max(2L, nv_eff)

  set.seed(seed)
  svd_lsa <- irlba::irlba(W_top, nv = nv_eff, maxit = 600)
  Z <- svd_lsa$u %*% diag(svd_lsa$d, nrow = length(svd_lsa$d))
  zn <- sqrt(rowSums(Z ^ 2))
  Z_norm <- Z / ifelse(zn > 1e-12, zn, 1)

  # Evaluar métricas objetivas sobre los documentos con vector unitario positivo en la esfera S^(d-1)
  U_pos <- Z_norm[idx_pos, , drop = FALSE]
  W_pos <- W_top[idx_pos, , drop = FALSE]
  M_bin_pos <- (M_top[idx_pos, , drop = FALSE] > 0) * 1

  ks_validos <- ks_evaluar[ks_evaluar >= 2L & ks_evaluar < nrow(U_pos)]
  modelos_k <- vector("list", length(ks_validos))
  filas_k <- vector("list", length(ks_validos))

  for (ii in seq_along(ks_validos)) {
    k_val <- ks_validos[ii]
    km <- kmeans_esferico_lsa(U_pos, k = k_val, nstart = 35L, max_iter = 80L, seed = seed)
    sil <- calcular_silueta_coseno(U_pos, km$cluster)
    coh <- calcular_coherencia_npmi(W_pos, M_bin_pos, km$cluster, top_m = 8L)
    tams <- tabulate(km$cluster, nbins = k_val)
    modelos_k[[ii]] <- km
    filas_k[[ii]] <- data.frame(
      k = k_val,
      disimilitud_coseno_intra = round(km$disim_coseno_intra, 2),
      similitud_media_centroide = round(km$sim_intra_total / nrow(U_pos), 4),
      silueta_coseno = round(sil, 4),
      coherencia_npmi = round(coh, 4),
      tamano_min = min(tams),
      tamano_max = max(tams),
      stringsAsFactors = FALSE
    )
  }
  tabla_k <- do.call(rbind, filas_k)

  # Si no se fija k_optimo, seleccionar el k que maximiza el índice compuesto normalizado
  # de silueta coseno (separación geométrica) + coherencia temática NPMI (interpretabilidad léxica)
  if (is.null(k_optimo)) {
    norm01 <- function(v) if (max(v) > min(v)) (v - min(v)) / (max(v) - min(v)) else rep(1, length(v))
    tabla_k$indice_compuesto <- round(0.45 * norm01(tabla_k$silueta_coseno) + 0.55 * norm01(tabla_k$coherencia_npmi), 4)
    k_optimo <- tabla_k$k[which.max(tabla_k$indice_compuesto)]
  } else {
    norm01 <- function(v) if (max(v) > min(v)) (v - min(v)) / (max(v) - min(v)) else rep(1, length(v))
    tabla_k$indice_compuesto <- round(0.45 * norm01(tabla_k$silueta_coseno) + 0.55 * norm01(tabla_k$coherencia_npmi), 4)
  }
  pos_opt <- match(k_optimo, ks_validos)
  km_opt <- modelos_k[[pos_opt]]

  # Asignación completa para los N documentos:
  # - Los anuncios con términos temáticos (norma > 0) reciben su clúster esférico LSA directo
  # - Los títulos ultra-cortos sin términos tras quitar marca/gramaje/especie (ej. "Alimento Perro Chunky 1.5kg")
  #   se asignan por máxima similitud coseno en el espacio completo W_tfidf contra los perfiles de clúster
  cl_full <- integer(nrow(W_top))
  sim_full <- numeric(nrow(W_top))
  cl_full[idx_pos] <- km_opt$cluster
  sim_full[idx_pos] <- round(km_opt$sim_centroide, 4)

  if (length(idx_zero) > 0) {
    W_busq <- indice$W_tfidf
    perfiles_full <- matrix(0, nrow = k_optimo, ncol = ncol(W_busq))
    for (g in seq_len(k_optimo)) {
      ig <- idx_pos[km_opt$cluster == g]
      v_g <- as.numeric(Matrix::colSums(W_busq[ig, , drop = FALSE]))
      nv_g <- sqrt(sum(v_g ^ 2))
      perfiles_full[g, ] <- if (nv_g > 0) v_g / nv_g else v_g
    }
    sims_zero <- as.matrix(W_busq[idx_zero, , drop = FALSE] %*% t(perfiles_full))
    cl_z <- max.col(sims_zero, ties.method = "first")
    cl_full[idx_zero] <- cl_z
    sim_full[idx_zero] <- round(sims_zero[cbind(seq_along(idx_zero), cl_z)], 4)
  }

  # Construir resumen descriptivo de cada tema/grupo y ordenar de mayor a menor tamaño para IDs estables (T01..T0K)
  orden_grupos <- order(-tabulate(cl_full, nbins = k_optimo))
  mapa_reorden <- match(seq_len(k_optimo), orden_grupos)
  cl_ord <- mapa_reorden[cl_full]
  cent_ord <- km_opt$centers[orden_grupos, , drop = FALSE]

  meta <- indice$metadatos
  mean_all <- as.numeric(Matrix::colSums(W_top)) / nrow(W_top)
  resumen_temas <- vector("list", k_optimo)
  nombres_asignados <- character(k_optimo)

  for (g in seq_len(k_optimo)) {
    idx_g <- which(cl_ord == g)
    mean_w <- as.numeric(Matrix::colSums(W_top[idx_g, , drop = FALSE])) / length(idx_g)
    top_idx <- utils::head(order(-(mean_w - 0.25 * mean_all)), 10L)
    top_terms <- colnames(W_top)[top_idx]

    nom_base <- nombrar_tema_por_terminos(top_terms, g)
    if (nom_base %in% nombres_asignados) {
      nom_base <- paste0(nom_base, " (", top_terms[1], ")")
    }
    nombres_asignados[g] <- nom_base

    # Prototipos reales más cercanos al centroide LSA (entre los de norma positiva)
    idx_g_pos <- intersect(idx_g, idx_pos)
    if (length(idx_g_pos) > 0) {
      sims_prot <- as.numeric(Z_norm[idx_g_pos, , drop = FALSE] %*% cent_ord[g, ])
      ej_ids <- idx_g_pos[utils::head(order(-sims_prot), 3L)]
    } else {
      ej_ids <- utils::head(idx_g, 3L)
    }
    ejemplos_txt <- paste(meta$texto_original[ej_ids], collapse = " || ")

    precios_g <- meta$precio[idx_g]
    precios_g <- precios_g[!is.na(precios_g) & precios_g > 0]

    resumen_temas[[g]] <- data.frame(
      id_tema = g,
      codigo_tema = sprintf("T%02d", g),
      nombre_tema = sprintf("T%02d · %s", g, nom_base),
      nombre_corto = nom_base,
      n_anuncios = length(idx_g),
      pct_corpus = round(100 * length(idx_g) / nrow(meta), 1),
      n_exito = sum(meta$comercio[idx_g] == "Exito"),
      n_jumbo = sum(meta$comercio[idx_g] == "Jumbo"),
      n_olimpica = sum(meta$comercio[idx_g] == "Olimpica"),
      precio_mediano = if (length(precios_g) > 0) round(stats::median(precios_g), 0) else NA_real_,
      precio_promedio = if (length(precios_g) > 0) round(mean(precios_g), 0) else NA_real_,
      p25_precio = if (length(precios_g) > 0) round(as.numeric(stats::quantile(precios_g, 0.25)), 0) else NA_real_,
      p75_precio = if (length(precios_g) > 0) round(as.numeric(stats::quantile(precios_g, 0.75)), 0) else NA_real_,
      terminos_representativos = paste(utils::head(top_terms, 8L), collapse = ", "),
      ejemplos_anuncios = ejemplos_txt,
      stringsAsFactors = FALSE
    )
  }
  df_resumen_temas <- do.call(rbind, resumen_temas)

  df_asignacion <- data.frame(
    id_anuncio = meta$id_anuncio,
    id_tema = cl_ord,
    codigo_tema = df_resumen_temas$codigo_tema[cl_ord],
    nombre_tema = df_resumen_temas$nombre_tema[cl_ord],
    terminos_clave = df_resumen_temas$terminos_representativos[cl_ord],
    similitud_centroide = sim_full,
    metodo = sprintf("lsa_svd%d_kmeans_esferico_k%d", nv_eff, k_optimo),
    stringsAsFactors = FALSE
  )

  # Tablas cruzadas frente a productos_homologados.categoria (categoria_t2) y comercio
  cat_ref <- if ("categoria_t2" %in% names(meta)) meta$categoria_t2 else rep("Sin categoria", nrow(meta))
  tabla_cruzada_cat <- as.data.frame.matrix(table(df_asignacion$nombre_tema, cat_ref))
  tabla_cruzada_cat$nombre_tema <- rownames(tabla_cruzada_cat)
  rownames(tabla_cruzada_cat) <- NULL
  tabla_cruzada_cat <- tabla_cruzada_cat[, c("nombre_tema", setdiff(names(tabla_cruzada_cat), "nombre_tema")), drop = FALSE]

  tabla_cruzada_comercio <- as.data.frame.matrix(table(df_asignacion$nombre_tema, meta$comercio))
  tabla_cruzada_comercio$nombre_tema <- rownames(tabla_cruzada_comercio)
  rownames(tabla_cruzada_comercio) <- NULL
  tabla_cruzada_comercio <- tabla_cruzada_comercio[, c("nombre_tema", setdiff(names(tabla_cruzada_comercio), "nombre_tema")), drop = FALSE]

  list(
    k_optimo = k_optimo,
    nv_lsa = nv_eff,
    valores_singulares = round(svd_lsa$d, 4),
    metricas_matriz_tematica = list(
      n_docs = nrow(M_top),
      n_vocab_tematico = ncol(M_top),
      nnz = length(M_top@x),
      n_docs_norma_positiva = length(idx_pos),
      n_docs_cortos_fallback = length(idx_zero),
      terminos_filtrados_alto_df = prep$terminos_filtrados_alto_df
    ),
    evaluacion_k = tabla_k,
    resumen_temas = df_resumen_temas,
    asignaciones = df_asignacion,
    tabla_cruzada_categoria_t2 = tabla_cruzada_cat,
    tabla_cruzada_comercio = tabla_cruzada_comercio,
    fecha_construccion = format(Sys.time(), "%Y-%m-%d %H:%M:%S")
  )
}

#' Guarda `temas_anuncios` en SQLite, persiste `modelo_temas.rds` e inyecta el tema en `indice_buscador.rds`
guardar_temas_sqlite <- function(
  resultado_temas,
  ruta_db = "comparador_precios.sqlite",
  ruta_rds = "modelo_temas.rds",
  ruta_indice = "indice_buscador.rds"
) {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con), add = TRUE)

  df_save <- resultado_temas$asignaciones
  dbExecute(con, "DROP TABLE IF EXISTS temas_anuncios")
  dbExecute(con, "
    CREATE TABLE temas_anuncios (
      id_anuncio TEXT PRIMARY KEY,
      id_tema INTEGER NOT NULL,
      codigo_tema TEXT NOT NULL,
      nombre_tema TEXT NOT NULL,
      terminos_clave TEXT,
      similitud_centroide REAL,
      metodo TEXT NOT NULL
    )
  ")
  dbWriteTable(con, "temas_anuncios", df_save, append = TRUE)
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_temas_id_tema ON temas_anuncios(id_tema)")
  dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_temas_nombre ON temas_anuncios(nombre_tema)")

  if (!is.null(ruta_rds) && nchar(ruta_rds) > 0) {
    saveRDS(resultado_temas, ruta_rds)
  }

  # Enriquecer metadatos de indice_buscador.rds con `id_tema` y `tema_nombre` para filtrado instantáneo en Shiny
  if (!is.null(ruta_indice) && file.exists(ruta_indice)) {
    idx_obj <- readRDS(ruta_indice)
    m_pos <- match(idx_obj$metadatos$id_anuncio, df_save$id_anuncio)
    idx_obj$metadatos$id_tema <- df_save$id_tema[m_pos]
    idx_obj$metadatos$tema_nombre <- df_save$nombre_tema[m_pos]
    saveRDS(idx_obj, ruta_indice)
  }

  invisible(nrow(df_save))
}

# =======================================================================
# 11. FASE 5: EVALUACIÓN DEL BUSCADOR (CRITERIO, 8 ESCENARIOS Y MÉTRICAS)
# =======================================================================

#' Define a priori el criterio binario de relevancia (0/1) y las 8 consultas de evaluación
obtener_criterio_y_consultas_fase5 <- function() {
  criterio <- paste(
    "CRITERIO BINARIO DE RELEVANCIA (definido a priori antes de calificar resultados):",
    "relevante = 1: El anuncio pertenece a la categoria Mascotas y satisface la intencion de compra",
    "de la consulta cumpliendo TODOS los atributos restrictivos expresados (tipo de producto, especie,",
    "marca, etapa/variante y presentacion/tamano equivalente, p. ej. 1.5 kg = 1500 g o champu = shampoo).",
    "En consultas generales de subcategoria sin marca ni gramaje, es relevante (1) cualquier anuncio",
    "del tipo de producto y especie solicitados.",
    "relevante = 0: El anuncio corresponde a otro tipo de producto, otra especie, otra marca, otra",
    "variante/sabor o una presentacion distinta a la pedida explicitamente; o bien la consulta busca",
    "un producto ajeno a Mascotas (Escenario 7), donde todo resultado recuperado por coincidencia",
    "lexica parcial recibe relevante = 0.",
    sep = " "
  )

  consultas <- data.frame(
    id_consulta = 1:8,
    escenario = c(
      "1. Terminos literales de los anuncios",
      "2. Sinonimo o abreviatura (champu vs shampoo)",
      "3. Error de digitacion (corrector ortografico)",
      "4. Consulta con presentacion explicita",
      "5. Consulta general a nivel de subcategoria",
      "6. Consulta especifica (marca + variante + presentacion)",
      "7. Producto fuera de la categoria Mascotas",
      "8. Consulta dificil con resultados poco relevantes"
    ),
    consulta = c(
      "arena sanitaria gatos lavanda",
      "champu antipulgas perro",
      "alimento cachoro razas pequenas",
      "comida humeda gato 85 g",
      "snacks dentales para perros",
      "dog chow adulto cordero 2 kg",
      "detergente liquido ropa aroma lavanda",
      "comida perro sin granos"
    ),
    intencion_esperada = c(
      "Arena sanitaria para gatos con aroma lavanda (no palas ni otros aromas)",
      "Champu o shampoo antipulgas liquido/espuma para perro (no tabletas orales ni collares)",
      "Alimento para perro cachorro de razas pequenas (corrigiendo cachoro -> cachorro)",
      "Alimento humedo para gato en sobre/pouch o lata de exactamente 85 g",
      "Snacks o palitos comestibles de cuidado dental para perros (no cepillos plasticos ni biberones)",
      "Alimento seco Dog Chow para perro adulto sabor cordero en presentacion de 2 kg (2000 g)",
      "Detergente de lavanderia para ropa humana (fuera de categoria: todo anuncio de mascotas es 0)",
      "Alimento para perro libre de granos (dificil por brecha bilingue 'Grain Free' y sobre-correccion granos->gatos)"
    ),
    stringsAsFactors = FALSE
  )

  list(criterio_relevancia = criterio, consultas = consultas)
}

#' Ejecuta las 8 consultas en todas las estrategias y exporta `evaluacion_consultas.csv` + auxiliar
generar_plantilla_evaluacion_buscador <- function(
  indice,
  modelo_corrector,
  estrategias = c("tfidf_coseno", "bm25", "hibrido_bm25_atributos"),
  top_k = 5L,
  ruta_csv = "evaluacion_consultas.csv",
  ruta_aux = "evaluacion_consultas_auxiliar.csv"
) {
  spec <- obtener_criterio_y_consultas_fase5()
  q_df <- spec$consultas

  filas_entregable <- list()
  filas_auxiliar <- list()

  for (i in seq_len(nrow(q_df))) {
    q_txt <- q_df$consulta[i]
    esc_txt <- q_df$escenario[i]

    for (est in estrategias) {
      res_b <- buscar_anuncios(
        consulta = q_txt,
        indice = indice,
        estrategia = est,
        top_k = top_k,
        modelo_corrector = modelo_corrector,
        usar_correccion = TRUE
      )
      tb <- res_b$resultados
      if (nrow(tb) == 0) next

      filas_entregable[[length(filas_entregable) + 1L]] <- data.frame(
        consulta = rep(q_txt, nrow(tb)),
        estrategia = rep(est, nrow(tb)),
        posicion = tb$posicion,
        id_anuncio = tb$id_anuncio,
        relevante = rep("", nrow(tb)),
        stringsAsFactors = FALSE
      )

      pu_fmt <- ifelse(
        !is.na(tb$precio_unidad_contenido) & !is.na(tb$unidad_precio_contenido),
        paste0(tb$precio_unidad_contenido, " ", tb$unidad_precio_contenido),
        ""
      )

      filas_auxiliar[[length(filas_auxiliar) + 1L]] <- data.frame(
        escenario = rep(esc_txt, nrow(tb)),
        consulta = rep(q_txt, nrow(tb)),
        consulta_corregida = rep(res_b$consulta_efectiva, nrow(tb)),
        estrategia = rep(est, nrow(tb)),
        posicion = tb$posicion,
        puntaje = tb$puntaje,
        comercio = tb$comercio,
        id_anuncio = tb$id_anuncio,
        texto_original = tb$texto_original,
        marca_extraida = ifelse(is.na(tb$marca_extraida), "", tb$marca_extraida),
        presentacion = ifelse(is.na(tb$presentacion_extraida), "", tb$presentacion_extraida),
        precio = tb$precio,
        precio_unitario = pu_fmt,
        relevante = rep("", nrow(tb)),
        stringsAsFactors = FALSE
      )
    }
  }

  df_ent <- do.call(rbind, filas_entregable)
  df_aux <- do.call(rbind, filas_auxiliar)

  if (!is.null(ruta_csv) && nchar(ruta_csv) > 0) {
    utils::write.csv(df_ent, file = ruta_csv, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  }
  if (!is.null(ruta_aux) && nchar(ruta_aux) > 0) {
    utils::write.csv(df_aux, file = ruta_aux, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  }

  list(
    criterio_relevancia = spec$criterio_relevancia,
    consultas = q_df,
    entregable = df_ent,
    auxiliar = df_aux
  )
}

#' Calcula Precision@k, MRR@k y nDCG@k por consulta y promediados por estrategia desde `evaluacion_consultas.csv`
calcular_metricas_evaluacion_buscador <- function(df_eval, k = 5L) {
  df_eval$relevante_num <- suppressWarnings(as.numeric(df_eval$relevante))
  if (any(is.na(df_eval$relevante_num))) {
    stop("Existen filas sin calificar (relevante vacío o NA) en evaluacion_consultas.csv.")
  }

  por_consulta <- df_eval %>%
    filter(posicion <= k) %>%
    arrange(estrategia, consulta, posicion) %>%
    group_by(consulta, estrategia) %>%
    summarise(
      relevantes_top_k = sum(relevante_num == 1),
      precision_at_k = round(sum(relevante_num == 1) / k, 4),
      primer_rango_rel = ifelse(any(relevante_num == 1), min(posicion[relevante_num == 1]), NA_integer_),
      rr_at_k = round(ifelse(any(relevante_num == 1), 1 / min(posicion[relevante_num == 1]), 0), 4),
      dcg_at_k = sum(relevante_num / log2(posicion + 1)),
      idcg_at_k = ifelse(sum(relevante_num == 1) > 0, sum(1 / log2(seq_len(sum(relevante_num == 1)) + 1)), 0),
      ndcg_at_k = round(ifelse(idcg_at_k > 0, dcg_at_k / idcg_at_k, 0), 4),
      .groups = "drop"
    ) %>%
    select(consulta, estrategia, relevantes_top_k, precision_at_k, primer_rango_rel, rr_at_k, ndcg_at_k)

  resumen_estrategia <- por_consulta %>%
    group_by(estrategia) %>%
    summarise(
      n_consultas = n(),
      mean_precision_at_k = round(mean(precision_at_k), 4),
      mrr_at_k = round(mean(rr_at_k), 4),
      mean_ndcg_at_k = round(mean(ndcg_at_k), 4),
      .groups = "drop"
    )

  list(por_consulta = por_consulta, por_estrategia = resumen_estrategia)
}

#' Regenera todos los objetos precalculados cuando ingresan anuncios nuevos (ej. botón actualizar o reconstruir_objetos.R)
actualizar_objetos_texto <- function(
  ruta_db = "comparador_precios.sqlite",
  ruta_indice = "indice_buscador.rds",
  ruta_corrector = "modelo_corrector.rds",
  ruta_temas = "modelo_temas.rds",
  umbral_emparejamiento = 0.45,
  k_temas = NULL
) {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  df_an <- dbGetQuery(con, "SELECT id_anuncio, marca, texto_original FROM anuncios")
  # Preservar validaciones manuales previas en emparejamientos_auto si la tabla ya existe
  estados_previos <- if (dbExistsTable(con, "emparejamientos_auto")) {
    dbGetQuery(con, "SELECT id_anuncio_1, id_anuncio_2, estado FROM emparejamientos_auto WHERE estado IN ('validada', 'rechazada')")
  } else {
    data.frame(id_anuncio_1 = character(), id_anuncio_2 = character(), estado = character(), stringsAsFactors = FALSE)
  }
  dbDisconnect(con)

  # 1. Extraer atributos y guardar en SQLite
  df_attr <- extraer_atributos_corpus(df_an)
  guardar_atributos_sqlite(df_attr, ruta_db = ruta_db)

  # 2. Actualizar modelo de corrección ortográfica
  textos_val <- df_an$texto_original[df_attr$excluido_corpus == 0]
  mod_corr <- construir_vocabulario_corrector(textos_val)
  saveRDS(mod_corr, ruta_corrector)

  # 3. Construir y guardar índice vectorial disperso
  indice <- construir_indice_desde_sqlite(ruta_db)
  saveRDS(indice, ruta_indice)

  # 4. Ajustar agrupación temática LSA + K-means esférico y guardar temas_anuncios + modelo_temas.rds
  res_temas <- ajustar_agrupacion_tematica(indice, ks_evaluar = 4:10, k_optimo = k_temas)
  guardar_temas_sqlite(res_temas, ruta_db = ruta_db, ruta_rds = ruta_temas, ruta_indice = ruta_indice)

  # 5. Recalcular emparejamientos automáticos preservando referencia auditada y decisiones manuales
  pares <- emparejar_anuncios_comercios(indice, umbral = umbral_emparejamiento)
  pares$estado <- "propuesta"

  if (file.exists("referencia_comparables_auditada.rds")) {
    ref_aud <- readRDS("referencia_comparables_auditada.rds")
    if (!is.null(ref_aud$pares_positivos) && nrow(ref_aud$pares_positivos) > 0) {
      hacer_k <- function(a, b) ifelse(a < b, paste0(a, "||", b), paste0(b, "||", a))
      k_ref <- unique(hacer_k(ref_aud$pares_positivos$id_anuncio_1, ref_aud$pares_positivos$id_anuncio_2))
      k_par <- hacer_k(pares$id_anuncio_1, pares$id_anuncio_2)
      pares$estado[k_par %in% k_ref] <- "validada"
    }
  }

  if (nrow(estados_previos) > 0 && nrow(pares) > 0) {
    k_prev <- paste0(estados_previos$id_anuncio_1, "||", estados_previos$id_anuncio_2)
    k_nuev <- paste0(pares$id_anuncio_1, "||", pares$id_anuncio_2)
    m_idx <- match(k_nuev, k_prev)
    tiene_prev <- !is.na(m_idx)
    pares$estado[tiene_prev] <- estados_previos$estado[m_idx[tiene_prev]]
  }
  pares$id_par <- seq_len(nrow(pares))
  guardar_emparejamientos_sqlite(pares, ruta_db = ruta_db)

  if (file.exists("pares_revisados_manual.csv") || file.exists("pares_revisados.csv")) {
    aplicar_revision_manual_emparejamientos(ruta_db = ruta_db)
  }

  invisible(list(
    n_atributos = nrow(df_attr),
    n_indexados = indice$metricas$n_documentos,
    n_temas = res_temas$k_optimo,
    n_pares = nrow(pares)
  ))
}
