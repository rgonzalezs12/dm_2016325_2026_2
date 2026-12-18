# ==============================================================================
# texto.R -- Modulo de Procesamiento de Lenguaje Natural y Mineria de Texto
#            (Taller 4 - Mineria de Datos 2016325, Clases 22 y 23)
# ==============================================================================
# Este modulo centraliza TODAS las funciones de NLP para evitar duplicacion de
# codigo entre la aplicacion Shiny (app.R), el script de reconstruccion
# (reconstruir_nlp.R), el informe reproducible (taller_4.qmd) y las pruebas
# unitarias (tests/test_taller4.R).
#
# Restriccion de integridad: el emparejamiento automatico NUNCA recibe ni usa
# SKU, EAN, registro INVIMA, producto_id ni comparable como entrada.
# ==============================================================================

suppressPackageStartupMessages({
  library(Matrix)
  library(stringi)
  library(stringr)
  library(stringdist)
  library(SnowballC)
  library(irlba)
  library(cluster)
  library(dplyr)
  library(tibble)
})

# ------------------------------------------------------------------------------
# 1. LISTAS DE CONTROL DEL DOMINIO (STOPWORDS CURADAS, BOILERPLATE, GAZETTEER)
# ------------------------------------------------------------------------------

# Stopwords en espanol curadas para productos farmaceuticos oculares/oticos:
# SE CONSERVAN deliberadamente palabras que cambian el producto o su empaque:
#   "sin" (sin conservantes), "con", "no", "para", "x", "pague", "lleve",
#   "dos", "uno", "doble", "gratis", "mas", "libre".
STOPWORDS_DOMINIO <- c(
  "el", "la", "los", "las", "un", "una", "unos", "unas",
  "de", "del", "al", "a", "en", "por", "para", "su", "sus", "se", "es", "son",
  "que", "como", "y", "e", "o", "u", "lo", "le", "les", "este", "esta",
  "estos", "estas", "ese", "esa", "todo", "toda", "todos", "todas",
  "muy", "entre", "sobre", "hasta", "desde", "tambien", "pero", "si",
  "cuando", "donde", "cual", "cuales", "hay", "ha", "han", "fue", "ser"
)

# Patrones de proclama legal obligatoria INVIMA repetida identicamente en
# 100 de los 127 anuncios con descripcion (Colsubsidio y Farmatodo).
# Eliminarla evita que los anuncios se agrupen por el aviso legal y no por producto.
REGEX_BOILERPLATE_LEGAL <- paste0(
  "(?i)(este\\s+producto\\s+)?es\\s+un\\s+medicamento\\.?",
  "\\s*no\\s+exceder\\s+su\\s+consumo\\.?",
  "\\s*leer\\s+indicaciones\\s+y\\s+contraindicaciones(\\s+en\\s+la\\s+etiqueta)?\\.?",
  "\\s*(si\\s+los\\s+s[ií]ntomas\\s+persisten,?\\s*consult(ar|e)\\s+al?\\s+(su\\s+)?m[eé]dico\\.?)?",
  "(\\s*venta\\s+bajo\\s+f[oó]rmula\\s+m[eé]dica\\.?)?"
)

# Sinonimos y abreviaturas frecuentes de consumidores en categoria ocular/otica
# (usados SOLO en la estrategia hibrida de recuperacion, nunca para alterar texto original)
SINONIMOS_CONSULTA <- list(
  "gotas"        = c("solucion", "oftalmica", "lubricante", "lagrimas"),
  "lagrimas"     = c("lubricante", "gotas", "humectante", "artificiales"),
  "lagrima"      = c("lubricante", "gotas", "humectante", "artificiales"),
  "lubricante"   = c("lagrimas", "gotas", "humectante", "oftalmica"),
  "colirio"      = c("gotas", "solucion", "oftalmica"),
  "oido"         = c("oticas", "otico"),
  "oidos"        = c("oticas", "otico"),
  "otico"        = c("oticas", "oido"),
  "oticas"       = c("otico", "oido"),
  "preservantes" = c("conservantes", "pf", "sp"),
  "conservantes" = c("preservantes", "pf", "sp"),
  "unidosis"     = c("ud", "viales", "vial", "respulas", "sobres"),
  "viales"       = c("unidosis", "ud", "respulas", "sobres"),
  "duopack"      = c("pack", "pague", "lleve", "oferta", "prepack"),
  "combo"        = c("pack", "duopack", "prepack", "oferta", "pague"),
  "hialuronico"  = c("hialuronato", "ha"),
  "hialuronato"  = c("hialuronico", "ha"),
  "cmc"          = c("carboximetilcelulosa"),
  "ojo"          = c("ocular", "oftalmica"),
  "ojos"         = c("ocular", "oftalmica"),
  "seco"         = c("resequedad", "sequedad", "lubricante", "lagrimas"),
  "irritacion"   = c("enrojecimiento", "nafazolina", "manzanilla", "eye")
)

# Diccionario (gazetteer) separado en:
#   (a) lineas comerciales / marcas de producto (prioridad alta)
#   (b) laboratorios fabricantes (respaldo solo para genericos sin marca comercial)
# Separar ambos evita que un laboratorio largo ("Tecnoquimicas", "Ursapharm")
# eclipse a una marca de producto mas corta ("Hiprolub", "Fixamicin", "Hylo").
GAZETTEER_PRODUCTOS <- c(
  "Tears Naturale", "Splash Tears", "Vital Vision", "Eye Zul",
  "Multi Solution", "Manzanilla Sophia", "Panotil B",
  "Systane", "Optive", "Refresh", "Freegen", "Hialtears", "Lagricel",
  "Hialsoft", "Hylo", "Cristaltears", "Glicolub", "Lagrifresh",
  "Lagrigen", "Humylub", "Hyabak", "Lacrisyn", "Lacril", "Carmelub",
  "Hiprolub", "Hialub", "Labsoft", "Nazil", "Softane", "Tearsoft",
  "Toptear", "Vitaltears", "Osmotears", "Opticel", "Renu", "Fixamicin",
  "Oticaina", "Otirilin", "Oftalmotrifresh", "Oftalmotrilub",
  "Oftalmotrimax", "Oftalmotrimox", "Oftalmotrisol", "Lagrimart",
  "Lagrimpro", "Lagrikov", "Nafvision", "Clarivis", "Ophthacril",
  "Comfortvision", "Frexcur", "Brimolol", "Gatidex", "Ialuvit",
  "Vercyt", "Ropim"
)

GAZETTEER_LABS <- c(
  "La Sante", "Alcon", "Abbvie", "Sophia", "Procaps",
  "Tecnoquimicas", "Ophtha", "Ursapharm", "Bussie", "Vitalis",
  "Scandinavia", "Incobra", "Lafrancol", "Ilab", "Megalabs", "Zambon"
)

GAZETTEER_MARCAS <- c(GAZETTEER_PRODUCTOS, GAZETTEER_LABS)

# Tokens cortos protegidos frente a correccion ortografica (unidades, siglas clinicas, labs)
TOKENS_PROTEGIDOS <- unique(c(
  "ml", "mg", "g", "gr", "l", "lt", "und", "unds", "un", "u", "ui",
  "pf", "sp", "ha", "ud", "tq", "mk", "pe", "pop", "phc", "sgs",
  "fco", "gts", "sol", "oft", "sin", "con", "no", "x", "x2", "x3",
  "2x1", "duopack", "prepack", "pack", "vial", "viales", "caja",
  tolower(unlist(strsplit(
    stringi::stri_trans_general(GAZETTEER_MARCAS, "Latin-ASCII"), "\\s+"
  )))
))

# ------------------------------------------------------------------------------
# 2. NORMALIZACION, LIMPIEZA DE HTML/BOILERPLATE Y TOKENIZACION (Clase 22)
# ------------------------------------------------------------------------------

#' Elimina etiquetas y entidades HTML devolviendo texto plano legible
limpiar_html <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- gsub("<script[^>]*>.*?</script>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<style[^>]*>.*?</style>", " ", x, ignore.case = TRUE, perl = TRUE)
  x <- gsub("<[^>]+>", " ", x, perl = TRUE)
  x <- gsub("&nbsp;", " ", x, ignore.case = TRUE)
  x <- gsub("&amp;", " ", x, ignore.case = TRUE)
  x <- gsub("&quot;|&#39;|&apos;", " ", x, ignore.case = TRUE)
  x <- gsub("&lt;|&gt;", " ", x, ignore.case = TRUE)
  x <- gsub("\u00A0", " ", x, fixed = TRUE)
  trimws(gsub("\\s+", " ", x, perl = TRUE))
}

#' Elimina la proclama legal repetida del INVIMA en descripciones
limpiar_boilerplate <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- gsub(REGEX_BOILERPLATE_LEGAL, " ", x, perl = TRUE)
  trimws(gsub("\\s+", " ", x, perl = TRUE))
}

#' Normaliza texto conservando numeros, decimales y unidades relevantes (15 ml, 0.4%, x2)
normalizar_texto <- function(x, quitar_boilerplate = TRUE, quitar_stopwords = FALSE,
                             aplicar_stemming = FALSE) {
  x <- limpiar_html(x)
  if (isTRUE(quitar_boilerplate)) x <- limpiar_boilerplate(x)

  # Normalizar Unicode y eliminar tildes/diacriticos -> ASCII minusculas
  x <- stringi::stri_trans_nfc(x)
  x <- stringi::stri_trans_general(x, "Latin-ASCII")
  x <- tolower(x)

  # Coma decimal entre digitos -> punto (0,5% -> 0.5%; 1,5 l -> 1.5 l)
  x <- gsub("(?<=\\d),(?=\\d)", ".", x, perl = TRUE)
  # Separador de miles con punto antes de 3 digitos y espacio/unidad (1.000 ml -> 1000 ml)
  x <- gsub("(?<=\\d)\\.(?=\\d{3}(\\s|$|[a-z]))", "", x, perl = TRUE)

  # Corregir concatenacion conocida del corpus ("manzanillavsolucion" -> "manzanilla solucion")
  x <- gsub("\\bmanzanillavsolucion\\b", "manzanilla solucion", x, perl = TRUE)

  # Separar unidades pegadas a numeros (400ml -> 400 ml, 15ml -> 15 ml, x2und -> x 2 und)
  x <- gsub("(\\d+(?:\\.\\d+)?)(ml|mg|gr|g|lt|l|unds|und|un|tab|caps|%)\\b", "\\1 \\2", x, perl = TRUE)
  x <- gsub("\\bx(\\d+)", "x \\1", x, perl = TRUE)
  # Unificar variantes de guiones/barras como separadores (conservando punto decimal y %)
  x <- gsub("[\\*\\(\\)\\[\\]\\{\\}\"'´`¿\\?¡!;:_\\|<>\\\\]", " ", x, perl = TRUE)
  x <- gsub("[-/+]", " ", x, perl = TRUE)
  # Quitar puntos sueltos que no sean decimales entre digitos
  x <- gsub("(?<!\\d)\\.|\\.(?!\\d)", " ", x, perl = TRUE)
  x <- trimws(gsub("\\s+", " ", x, perl = TRUE))

  if (isTRUE(quitar_stopwords) || isTRUE(aplicar_stemming)) {
    x <- vapply(strsplit(x, "\\s+"), function(toks) {
      toks <- toks[nzchar(toks)]
      if (isTRUE(quitar_stopwords)) {
        toks <- toks[!(toks %in% STOPWORDS_DOMINIO)]
      }
      if (isTRUE(aplicar_stemming) && length(toks) > 0) {
        # No aplicar stemming a tokens numericos, unidades o marcas protegidas
        es_prot <- grepl("\\d", toks) | toks %in% TOKENS_PROTEGIDOS | nchar(toks) <= 3
        toks[!es_prot] <- SnowballC::wordStem(toks[!es_prot], language = "spanish")
      }
      paste(toks, collapse = " ")
    }, character(1))
  }
  x
}

#' Construye el texto combinado de cada anuncio (nombre + presentacion + descripcion limpia)
#' Sin usar nunca SKU, INVIMA, EAN, producto_id ni categoria_sitio.
construir_texto_anuncio <- function(df) {
  nom  <- limpiar_html(df$nombre_original)
  pres <- if ("presentacion" %in% names(df)) limpiar_html(df$presentacion) else rep("", nrow(df))
  desc <- if ("descripcion_original" %in% names(df)) limpiar_boilerplate(limpiar_html(df$descripcion_original)) else rep("", nrow(df))

  # Si la descripcion es identica al nombre (repetida en Pasteur/Colsubsidio), no duplicar
  desc_norm <- tolower(stringi::stri_trans_general(desc, "Latin-ASCII"))
  nom_norm  <- tolower(stringi::stri_trans_general(nom, "Latin-ASCII"))
  desc[desc_norm == nom_norm] <- ""

  # Si la presentacion ya esta contenida literalmente en el nombre, no duplicar
  pres_norm <- tolower(stringi::stri_trans_general(pres, "Latin-ASCII"))
  pres_dup <- nzchar(pres_norm) & mapply(function(p, n) grepl(p, n, fixed = TRUE), pres_norm, nom_norm)
  pres[pres_dup] <- ""

  # Evitar agregar "Frasco"/"Caja"/"Unica" sueltos sin volumen
  pres[grepl("^(frasco|caja|unica|fco)$", trimws(pres_norm))] <- ""

  comb <- trimws(paste(nom, pres, desc))
  trimws(gsub("\\s+", " ", comb, perl = TRUE))
}

#' Tokeniza vector de textos normalizados en palabras y opcionalmente bigramas
tokenizar_palabras <- function(textos, incluir_bigramas = FALSE) {
  lapply(textos, function(txt) {
    if (is.na(txt) || !nzchar(txt)) return(character())
    toks <- unlist(strsplit(txt, "\\s+"))
    toks <- toks[nzchar(toks)]
    if (isTRUE(incluir_bigramas) && length(toks) >= 2) {
      bigs <- paste(toks[-length(toks)], toks[-1], sep = "_")
      return(c(toks, bigs))
    }
    toks
  })
}

#' Genera n-gramas de caracteres (3 a 5 caracteres con delimitadores de palabra)
tokenizar_char_ngrams <- function(textos, n_min = 3L, n_max = 5L) {
  lapply(textos, function(txt) {
    if (is.na(txt) || !nzchar(txt)) return(character())
    palabras <- unlist(strsplit(txt, "\\s+"))
    palabras <- palabras[nzchar(palabras)]
    out <- character()
    for (p in palabras) {
      s <- paste0("_", p, "_")
      L <- nchar(s)
      for (n in seq(n_min, min(n_max, L))) {
        starts <- seq_len(L - n + 1L)
        out <- c(out, substring(s, starts, starts + n - 1L))
      }
    }
    out
  })
}

#' Audita el impacto de cada paso de normalizacion sobre el tamano del vocabulario
auditar_pasos_normalizacion <- function(textos_brutos) {
  vocab_size <- function(v) {
    toks <- unlist(strsplit(paste(v, collapse = " "), "\\s+"))
    toks <- toks[nzchar(toks)]
    length(unique(toks))
  }
  total_toks <- function(v) {
    toks <- unlist(strsplit(paste(v, collapse = " "), "\\s+"))
    sum(nzchar(toks))
  }

  p0 <- ifelse(is.na(textos_brutos), "", as.character(textos_brutos))
  p1 <- limpiar_html(p0)
  p2 <- limpiar_boilerplate(p1)
  p3 <- tolower(stringi::stri_trans_general(stringi::stri_trans_nfc(p2), "Latin-ASCII"))
  p4 <- normalizar_texto(p0, quitar_boilerplate = TRUE, quitar_stopwords = FALSE, aplicar_stemming = FALSE)
  p5 <- normalizar_texto(p0, quitar_boilerplate = TRUE, quitar_stopwords = TRUE,  aplicar_stemming = FALSE)
  p6 <- normalizar_texto(p0, quitar_boilerplate = TRUE, quitar_stopwords = TRUE,  aplicar_stemming = TRUE)

  pasos <- list(
    "0. Texto crudo combinado (nombre + presentacion + descripcion)" = p0,
    "1. Eliminacion de HTML y espacios no separables"              = p1,
    "2. Remocion de proclama legal repetida (INVIMA)"              = p2,
    "3. Normalizacion Unicode, sin tildes y minusculas"            = p3,
    "4. Puntuacion y separacion numero-unidad (15ml -> 15 ml)"     = p4,
    "5. Eliminacion de stopwords curadas (conservando 'sin', 'x')" = p5,
    "6. Stemming en espanol (protegiendo marcas y numeros)"        = p6
  )

  tibble(
    paso = names(pasos),
    vocabulario_unico = vapply(pasos, vocab_size, integer(1)),
    tokens_totales    = vapply(pasos, total_toks, integer(1))
  ) |>
    mutate(
      reduccion_vocab_pct = round(100 * (1 - vocabulario_unico / vocabulario_unico[1]), 1)
    )
}

# ------------------------------------------------------------------------------
# 3. EXTRACCION DE ATRIBUTOS CON REGLAS + UNIFICACION LEVENSHTEIN (Seccion 4.2)
# ------------------------------------------------------------------------------

#' Unifica variantes de escritura de una misma marca mediante distancia de Levenshtein
#' normalizada sobre la forma alfanumerica compacta (sin espacios ni guiones).
#' Umbral por defecto: similitud >= 0.85 (ej. "L'Oréal"/"LOREAL", "Vitalvision"/"Vital Vision",
#' "Tears Naturales"/"Tears Naturale", "Osmotear"/"Osmotears").
unificar_marcas_levenshtein <- function(marcas, umbral_sim = 0.85) {
  x <- trimws(as.character(marcas))
  x[is.na(x) | !nzchar(x)] <- NA_character_
  no_na <- which(!is.na(x))
  if (length(no_na) == 0) return(x)

  vals <- x[no_na]
  # Forma canonica compacta para medir distancia de edicion (sin tildes, minusculas, sin espacios/guiones)
  compact <- function(s) {
    s <- tolower(stringi::stri_trans_general(s, "Latin-ASCII"))
    # Remover sufijos genericos geograficos frecuentes en marcas (ej. "paris", "colombia", "sas")
    s <- gsub("\\b(paris|colombia|sas|ltda|sa)\\b", "", s, perl = TRUE)
    gsub("[^a-z0-9]", "", s)
  }

  freq <- sort(table(vals), decreasing = TRUE)
  unicas <- names(freq)
  comp_u <- compact(unicas)

  # Agrupar greedy desde las variantes mas frecuentes hacia las menos frecuentes
  mapa <- setNames(unicas, unicas)
  canonicos <- character()
  canon_comp <- character()

  for (i in seq_along(unicas)) {
    u <- unicas[i]
    cu <- comp_u[i]
    if (!nzchar(cu)) next
    if (length(canonicos) == 0) {
      canonicos <- u
      canon_comp <- cu
      mapa[u] <- u
    } else {
      dists <- stringdist::stringdist(cu, canon_comp, method = "lv")
      max_len <- pmax(nchar(cu), nchar(canon_comp))
      sims <- 1 - dists / pmax(1, max_len)
      best_j <- which.max(sims)
      # Regla de seguridad: para cadenas cortas (<=4 chars) exigir coincidencia exacta,
      # y no fusionar dos marcas comerciales distintas ya catalogadas en GAZETTEER_PRODUCTOS
      # (ej. Oftalmotrimox [moxifloxacino] vs Oftalmotrimax [lubricante])
      ambas_en_gaz <- (u %in% GAZETTEER_PRODUCTOS) && (canonicos[best_j] %in% GAZETTEER_PRODUCTOS) && (u != canonicos[best_j])
      if (!ambas_en_gaz && sims[best_j] >= umbral_sim &&
          (min(nchar(cu), nchar(canon_comp[best_j])) >= 5 || dists[best_j] == 0)) {
        mapa[u] <- canonicos[best_j]
      } else {
        canonicos <- c(canonicos, u)
        canon_comp <- c(canon_comp, cu)
        mapa[u] <- u
      }
    }
  }

  out <- x
  out[no_na] <- unname(mapa[vals])
  out
}

#' Extrae contenido normalizado (mL, g o unidad) y numero de unidades (incluyendo multipacks)
#' Ejemplos:
#'   "Pack x 3 de 200 g"               -> valor = 600, unidad = "g",      num_unidades = 3
#'   "2 unidades de 400 g"             -> valor = 800, unidad = "g",      num_unidades = 2
#'   "Caja x 30 tabletas"              -> valor = 30,  unidad = "unidad", num_unidades = 30
#'   "Frasco 15+10Ml"                  -> valor = 25,  unidad = "mL",     num_unidades = 2
#'   "Lagrifresh 15 mL Pague 1 Lleve 2"-> valor = 30,  unidad = "mL",     num_unidades = 2
extraer_contenido_y_unidades <- function(texto_raw) {
  n <- length(texto_raw)
  val_out  <- rep(NA_real_, n)
  uni_out  <- rep(NA_character_, n)
  nund_out <- rep(1L, n)

  for (i in seq_len(n)) {
    s0 <- limpiar_html(texto_raw[i])
    s  <- tolower(stringi::stri_trans_general(s0, "Latin-ASCII"))
    s  <- gsub("(?<=\\d),(?=\\d)", ".", s, perl = TRUE)
    s  <- gsub("(?<=\\d)\\.(?=\\d{3}(\\s|$|[a-z]))", "", s, perl = TRUE)

    # Eliminar concentraciones tipo "4 mg/ml", "0.4%", "20 mg/ml", "5 mg/5 ml", "3ml/1mg", "10000u/3.75mg"
    s_sin_conc <- gsub("\\b\\d+(?:\\.\\d+)?\\s*(mg|mcg|ug|ui|u|g|ml)\\s*/\\s*\\d*(?:\\.\\d+)?\\s*(ml|mg|g|l)\\b", " ", s, perl = TRUE)
    s_sin_conc <- gsub("\\b\\d+(?:\\.\\d+)?\\s*%", " ", s_sin_conc, perl = TRUE)
    # Quitar concentraciones tipo "5 mg" o "4 mg" sueltas (principio activo, no peso de envase)
    s_sin_conc <- gsub("\\b\\d+(?:\\.\\d+)?\\s*mg\\b", " ", s_sin_conc, perl = TRUE)
    # Quitar numero de polimero "polietilenglicol 400" o "dextran 70"
    s_sin_conc <- gsub("(polietilenglicol|dextran)\\s*\\d+", "\\1", s_sin_conc, perl = TRUE)

    # 1) Detectar suma explicita de volumenes: "15+10ml", "120+30 ml", "15ml + gts 10ml"
    m_sum <- stringr::str_match(s_sin_conc, "(\\d+(?:\\.\\d+)?)\\s*(?:ml|g|gr)?\\s*\\+\\s*(?:gts\\s*|frasco\\s*|fco\\s*)?(\\d+(?:\\.\\d+)?)\\s*(ml|g|gr)\\b")
    if (!is.na(m_sum[1, 1])) {
      v1 <- as.numeric(m_sum[1, 2]); v2 <- as.numeric(m_sum[1, 3])
      u  <- ifelse(m_sum[1, 4] == "ml", "mL", "g")
      val_out[i]  <- v1 + v2
      uni_out[i]  <- u
      nund_out[i] <- 2L
      next
    }

    # 2) Caso especial: "Oferta ... Gratis ... Frasco x 10 ml ... Frasco x 15 ml" o "15ml/10ml + ... 10ml Pack x 2"
    m_gratis <- stringr::str_match_all(s_sin_conc, "(\\d+(?:\\.\\d+)?)\\s*(ml|l|lt|gr|g)\\b")[[1]]
    es_gratis_combo <- grepl("gratis\\s+.*?(frasco|fco|refresh|gotas)?\\s*x?\\s*\\d+\\s*ml", s_sin_conc, perl = TRUE) ||
                       grepl("15\\s*ml\\s*/\\s*10\\s*ml", s_sin_conc, perl = TRUE)
    if (es_gratis_combo && nrow(m_gratis) >= 2) {
      vols <- unique(as.numeric(m_gratis[, 2]))
      if (length(vols) >= 2) {
        val_out[i]  <- sum(vols[1:2])
        uni_out[i]  <- ifelse(m_gratis[1, 3] %in% c("ml", "l", "lt"), "mL", "g")
        nund_out[i] <- 2L
        next
      }
    }

    # 3) Detectar multipack explicito: "pack x 3 de 200 g", "2 unidades de 400 g", "3 x 15 ml",
    #    "x 15 ml x 2 und", "pack 2x1 ... 15 ml", "pague 1 lleve 2", "duopack"
    n_pack <- 1L
    m_p1 <- stringr::str_match(s_sin_conc, "(?:pack|paquete|caja|estuche|combo)?\\s*(?:x\\s*)?(\\d+)\\s*(?:unidades|unidad|unds|und|un|frascos|fcos|sobres|viales)?\\s*(?:de|x)\\s*(\\d+(?:\\.\\d+)?)\\s*(ml|l|lt|gr|g)\\b")
    m_p2 <- stringr::str_match(s_sin_conc, "(\\d+(?:\\.\\d+)?)\\s*(ml|l|lt|gr|g)\\s*(?:x|\\*)\\s*(\\d+)\\s*(?:unidades|unidad|unds|und|un|frascos|fcos)?\\b")
    m_p3 <- stringr::str_match(s_sin_conc, "\\bpack\\s*x\\s*(\\d+)\\b|\\bx\\s*(\\d+)\\s*(?:unds|und|un)\\b")

    if (!is.na(m_p1[1, 1]) && as.numeric(m_p1[1, 2]) >= 2 && as.numeric(m_p1[1, 2]) <= 100) {
      n_pack <- as.integer(m_p1[1, 2])
      v_unit <- as.numeric(m_p1[1, 3])
      u_raw  <- m_p1[1, 4]
      if (u_raw %in% c("l", "lt")) { v_unit <- v_unit * 1000; u_raw <- "ml" }
      val_out[i]  <- v_unit * n_pack
      uni_out[i]  <- ifelse(u_raw == "ml", "mL", "g")
      nund_out[i] <- n_pack
      next
    }
    if (!is.na(m_p2[1, 1]) && as.numeric(m_p2[1, 4]) >= 2 && as.numeric(m_p2[1, 4]) <= 100) {
      n_pack <- as.integer(m_p2[1, 4])
      v_unit <- as.numeric(m_p2[1, 2])
      u_raw  <- m_p2[1, 3]
      if (u_raw %in% c("l", "lt")) { v_unit <- v_unit * 1000; u_raw <- "ml" }
      val_out[i]  <- v_unit * n_pack
      uni_out[i]  <- ifelse(u_raw == "ml", "mL", "g")
      nund_out[i] <- n_pack
      next
    }

    # Determinar multiplicador por promo 2x1 / pague 1 lleve 2 / duopack / x 2 und
    if (grepl("pague\\s*:?\\s*1\\s*(?:un|und)?\\s*lleve\\s*:?\\s*2|duopack|duo\\s*pack|pack\\s*2\\s*x\\s*1|\\b2\\s*x\\s*1\\b", s_sin_conc, perl = TRUE)) {
      n_pack <- 2L
    } else if (!is.na(m_p3[1, 1])) {
      cand_n <- as.integer(ifelse(!is.na(m_p3[1, 2]), m_p3[1, 2], m_p3[1, 3]))
      if (!is.na(cand_n) && cand_n >= 2 && cand_n <= 60) n_pack <- cand_n
    }

    # 4) Extraer volumen/masa unitario (mL, L, g, gr)
    m_vol <- stringr::str_match(s_sin_conc, "(\\d+(?:\\.\\d+)?)\\s*(ml|l|lt|gr|g)\\b")
    if (!is.na(m_vol[1, 1])) {
      v_unit <- as.numeric(m_vol[1, 2])
      u_raw  <- m_vol[1, 3]
      if (u_raw %in% c("l", "lt")) { v_unit <- v_unit * 1000; u_raw <- "ml" }
      val_out[i]  <- v_unit * n_pack
      uni_out[i]  <- ifelse(u_raw == "ml", "mL", "g")
      nund_out[i] <- n_pack
      next
    }

    # 5) Sin mL/g: presentaciones por unidades (caja x 30 tabletas / viales / unds / respulas)
    m_un <- stringr::str_match(s_sin_conc, "(?:caja|pack|sobre|blister|frasco)?\\s*x\\s*(\\d+)\\s*(?:tabletas|tabs|capsulas|viales|vial|ampollas|sobres|respulas|unidades|unidad|unds|und|un)\\b")
    if (!is.na(m_un[1, 1])) {
      cnt <- as.integer(m_un[1, 2])
      val_out[i]  <- as.numeric(cnt)
      uni_out[i]  <- "unidad"
      nund_out[i] <- cnt
      next
    }

    # 6) Si solo sabemos que es multipack (ej. "Pague 1 Lleve 2" sin volumen explicito en texto)
    if (n_pack >= 2L) {
      val_out[i]  <- as.numeric(n_pack)
      uni_out[i]  <- "unidad"
      nund_out[i] <- n_pack
    }
  }

  tibble(
    contenido_valor_txt  = val_out,
    contenido_unidad_txt = uni_out,
    num_unidades_txt     = nund_out
  )
}

#' Extrae la marca/laboratorio del texto usando primero el gazetteer de marcas comerciales,
#' luego el de laboratorios (genericos) y finalmente marca_original como respaldo.
extraer_marca_texto <- function(nombre_raw, marca_orig = NULL,
                                gazetteer_prod = GAZETTEER_PRODUCTOS,
                                gazetteer_labs = GAZETTEER_LABS) {
  n <- length(nombre_raw)
  nom_clean <- tolower(stringi::stri_trans_general(limpiar_html(nombre_raw), "Latin-ASCII"))
  nom_clean <- gsub("[-_]", " ", nom_clean)
  nom_clean <- gsub("\\s+", " ", nom_clean)

  prep_gaz <- function(g) {
    gc <- tolower(stringi::stri_trans_general(g, "Latin-ASCII"))
    ord <- order(-nchar(gc))
    list(orig = g[ord], clean = gc[ord])
  }
  gp <- prep_gaz(gazetteer_prod)
  gl <- prep_gaz(gazetteer_labs)

  out <- rep(NA_character_, n)
  for (i in seq_len(n)) {
    txt <- nom_clean[i]
    # Reglas de normalizacion lexica puntual antes de buscar en gazetteer
    txt_match <- gsub("\\bvital\\s+tears\\b", "vitaltears", txt)
    txt_match <- gsub("\\bvitalvision\\b", "vital vision", txt_match)
    txt_match <- gsub("\\btears\\s+naturales\\b", "tears naturale", txt_match)
    txt_match <- gsub("\\bosmotear\\b", "osmotears", txt_match)
    txt_match <- gsub("\\bi\\s+lab\\b", "ilab", txt_match)
    txt_match <- gsub("\\bmanzanilla\\s+sophia\\b|\\bsophia\\s+manzanilla", "manzanilla sophia", txt_match)
    txt_match <- gsub("\\bmanzanilla\\b", "manzanilla sophia", txt_match)

    encontrada <- NA_character_
    # Prioridad 1: marcas / lineas comerciales de producto
    for (j in seq_along(gp$clean)) {
      pat <- paste0("(^|\\b)", gp$clean[j], "(\\b|$)")
      if (grepl(pat, txt_match, perl = TRUE)) {
        encontrada <- gp$orig[j]
        break
      }
    }
    # Prioridad 2: laboratorios (solo si es generico sin marca comercial)
    if (is.na(encontrada)) {
      for (j in seq_along(gl$clean)) {
        pat <- paste0("(^|\\b)", gl$clean[j], "(\\b|$)")
        if (grepl(pat, txt_match, perl = TRUE)) {
          encontrada <- gl$orig[j]
          break
        }
      }
    }
    # Prioridad 3: respaldo con marca_original
    if (is.na(encontrada) && !is.null(marca_orig)) {
      mo <- trimws(as.character(marca_orig[i]))
      if (!is.na(mo) && nzchar(mo)) encontrada <- mo
    }
    out[i] <- encontrada
  }
  out
}

#' Extrae concentracion normalizada a porcentaje (%) para comparar mg/mL vs %
extraer_concentracion_norm <- function(texto_raw) {
  s <- tolower(stringi::stri_trans_general(limpiar_html(texto_raw), "Latin-ASCII"))
  s <- gsub("(?<=\\d),(?=\\d)", ".", s, perl = TRUE)
  n <- length(s)
  out <- rep(NA_character_, n)
  for (i in seq_len(n)) {
    # Prioridad 1: porcentaje explicito (ej. 0.4%, 0.15%, 1%, 0.9% + 0.5%)
    m_pct <- stringr::str_extract_all(s[i], "\\b\\d+(?:\\.\\d+)?\\s*%")[[1]]
    if (length(m_pct) > 0) {
      nums <- sort(unique(as.numeric(gsub("%|\\s+", "", m_pct))))
      nums <- nums[nums > 0 & nums <= 20]
      if (length(nums) > 0) {
        out[i] <- paste0(format(nums, trim = TRUE, scientific = FALSE), "%", collapse = "+")
        next
      }
    }
    # Prioridad 2: mg/mL convertido a % (10 mg/mL = 1%, 4 mg/mL = 0.4%, 1 mg/mL = 0.1%)
    m_mg <- stringr::str_match_all(s[i], "\\b(\\d+(?:\\.\\d+)?)\\s*mg\\s*/\\s*ml\\b")[[1]]
    if (nrow(m_mg) > 0) {
      nums <- sort(unique(round(as.numeric(m_mg[, 2]) / 10, 4)))
      nums <- nums[nums > 0 & nums <= 20]
      if (length(nums) > 0) {
        out[i] <- paste0(format(nums, trim = TRUE, scientific = FALSE), "%", collapse = "+")
        next
      }
    }
    # Prioridad 3: mg suelto en formulaciones oculares ("4 mg", "5 mg") -> equivalente aproximado
    m_mg2 <- stringr::str_match_all(s[i], "\\b(\\d+(?:\\.\\d+)?)\\s*mg\\b")[[1]]
    if (nrow(m_mg2) > 0) {
      nums <- sort(unique(round(as.numeric(m_mg2[, 2]) / 10, 4)))
      nums <- nums[nums > 0 & nums <= 5]
      if (length(nums) > 0) {
        out[i] <- paste0(format(nums, trim = TRUE, scientific = FALSE), "%", collapse = "+")
      }
    }
  }
  out
}

#' Extrae la variante clinica/comercial clave (linea, forma, modificador sin conservantes)
extraer_variante_texto <- function(texto_raw) {
  s <- tolower(stringi::stri_trans_general(limpiar_html(texto_raw), "Latin-ASCII"))
  s <- gsub("[-_/]", " ", s)
  s <- gsub("\\s+", " ", s)
  n <- length(s)
  out <- rep(NA_character_, n)

  for (i in seq_len(n)) {
    txt <- s[i]
    vars <- character()
    # Variantes especificas de lineas oculares/oticas
    if (grepl("\\bha\\s+sp\\b", txt))                  vars <- c(vars, "ha sp")
    else if (grepl("\\bha\\b", txt))                   vars <- c(vars, "ha")
    if (grepl("\\bultra\\b", txt))                     vars <- c(vars, "ultra")
    if (grepl("\\bbalance\\b", txt))                   vars <- c(vars, "balance")
    if (grepl("\\bcomplete\\b", txt))                  vars <- c(vars, "complete")
    if (grepl("\\bfusion\\b", txt))                    vars <- c(vars, "fusion")
    if (grepl("\\bliquigel\\b", txt))                  vars <- c(vars, "liquigel")
    if (grepl("\\bcomod\\b", txt))                     vars <- c(vars, "comod")
    if (grepl("\\bdual\\b", txt))                      vars <- c(vars, "dual")
    if (grepl("\\bfresh\\b", txt) && grepl("\\bhylo\\b", txt)) vars <- c(vars, "fresh")
    if (grepl("\\btearsgel\\b", txt))                  vars <- c(vars, "tearsgel")
    else if (grepl("\\bgel\\b", txt) && !grepl("\\bliquigel\\b", txt)) vars <- c(vars, "gel")
    if (grepl("\\bpf\\b|sin\\s+conservantes|sin\\s+preservantes", txt)) vars <- c(vars, "pf")
    if (grepl("\\bplus\\b", txt) && !grepl("multi\\s+plus", txt))       vars <- c(vars, "plus")
    if (grepl("\\bmulti\\s+plus\\b", txt))             vars <- c(vars, "multi plus")
    if (grepl("\\bmultisol\\s+oxi\\b", txt))           vars <- c(vars, "multisol oxi")
    if (grepl("\\badvanced\\b", txt))                  vars <- c(vars, "advanced")
    if (grepl("\\btoptear\\s+p\\b", txt))              vars <- c(vars, "p 0.2%")
    if (grepl("\\bdexacipro\\b", txt))                 vars <- c(vars, "dexacipro")
    if (grepl("\\bneomicina\\b", txt) && grepl("\\bfixamicin\\b", txt)) vars <- c(vars, "neomicina+hidrocortisona")
    if (grepl("\\bnafazolina\\b", txt))                vars <- c(vars, "nafazolina")
    if (grepl("\\boximetazolina\\b", txt))             vars <- c(vars, "oximetazolina")
    if (grepl("\\bmoxifloxacin", txt))                 vars <- c(vars, "moxifloxacino")
    if (grepl("\\bgatifloxacin", txt))                 vars <- c(vars, "gatifloxacina")
    if (grepl("\\bbrimonidin", txt))                   vars <- c(vars, "brimonidina")
    if (grepl("\\bud\\b|unidosis|vial|viales|respulas|sobres", txt))    vars <- c(vars, "unidosis")
    if (grepl("\\botic[ao]s?\\b", txt))                vars <- c(vars, "otico")
    if (grepl("pague\\s*:?\\s*1\\s*(?:un|und)?\\s*lleve\\s*:?\\s*2|duopack|duo\\s*pack|prepack|pack\\s*2\\s*x\\s*1|x\\s*2\\s*und|gratis\\s+.*?(frasco|fco|refresh)?\\s*x?\\s*\\d+\\s*ml|15\\s*\\+\\s*10", txt)) {
      vars <- c(vars, "pack")
    }

    if (length(vars) > 0) {
      out[i] <- paste(unique(vars), collapse = " | ")
    } else {
      # Si no hay variante de linea, usar concentracion como variante cuando exista
      conc <- extraer_concentracion_norm(txt)
      out[i] <- if (!is.na(conc)) conc else "estandar"
    }
  }
  out
}

#' Pipeline completo de extraccion de atributos a partir del texto de los anuncios
extraer_atributos_texto <- function(df, umbral_levenshtein = 0.85) {
  texto_nom_pres <- trimws(paste(
    limpiar_html(df$nombre_original),
    if ("presentacion" %in% names(df)) limpiar_html(df$presentacion) else ""
  ))
  marca_raw <- extraer_marca_texto(df$nombre_original,
                                   marca_orig = if ("marca_original" %in% names(df)) df$marca_original else NULL)
  marca_uni <- unificar_marcas_levenshtein(marca_raw, umbral_sim = umbral_levenshtein)
  cont_df   <- extraer_contenido_y_unidades(texto_nom_pres)
  conc_norm <- extraer_concentracion_norm(df$nombre_original)
  variante  <- extraer_variante_texto(texto_nom_pres)

  tibble(
    anuncio_id           = if ("id" %in% names(df)) as.integer(df$id) else seq_len(nrow(df)),
    marca_extraida_raw   = marca_raw,
    marca_extraida       = marca_uni,
    contenido_valor_txt  = cont_df$contenido_valor_txt,
    contenido_unidad_txt = cont_df$contenido_unidad_txt,
    num_unidades_txt     = cont_df$num_unidades_txt,
    concentracion_txt    = conc_norm,
    variante_extraida    = variante
  )
}

# ------------------------------------------------------------------------------
# 4. CORRECCION ORTOGRAFICA DE LA CONSULTA (Seccion 4.3)
# ------------------------------------------------------------------------------

#' Corrige errores de digitacion en la consulta usando distancia de edicion (OSA / Levenshtein)
#' frente al vocabulario del corpus, protegiendo palabras validas, marcas y numeros.
corregir_consulta <- function(consulta, vocabulario, vocab_freq = NULL,
                              marcas_protegidas = TOKENS_PROTEGIDOS,
                              max_dist = 2L) {
  q_orig <- if (is.null(consulta) || length(consulta) == 0 || is.na(consulta[1])) "" else trimws(as.character(consulta[1]))
  if (!nzchar(q_orig)) {
    return(list(original = "", corregida = "", hubo_correccion = FALSE, cambios = tibble()))
  }

  q_norm <- normalizar_texto(q_orig, quitar_boilerplate = FALSE, quitar_stopwords = FALSE, aplicar_stemming = FALSE)
  toks   <- unlist(strsplit(q_norm, "\\s+"))
  toks   <- toks[nzchar(toks)]
  if (length(toks) == 0) {
    return(list(original = q_orig, corregida = "", hubo_correccion = FALSE, cambios = tibble()))
  }

  # Vocabulario candidato: solo terminos alfabeticos (>= 4 caracteres) presentes en el corpus
  vocab_clean <- unique(vocabulario[!grepl("\\d", vocabulario) & nchar(vocabulario) >= 4])
  # Palabras de control en espanol que nunca deben alterarse aunque no aparezcan en el corpus
  palabras_validas_es <- unique(c(
    STOPWORDS_DOMINIO, marcas_protegidas, names(SINONIMOS_CONSULTA),
    "para", "sin", "con", "ojo", "ojos", "seco", "secos", "ardor", "picazon",
    "dolor", "oido", "oidos", "infeccion", "alergia", "barato", "economico",
    "precio", "frasco", "gotas", "gel", "solucion", "champu", "shampoo",
    "protector", "solar", "anticaspa", "tabletas", "jarabe", "crema", "pasta",
    "dental", "bloqueador", "acetaminofen", "ibuprofeno", "lentes", "contacto"
  ))

  toks_corr <- toks
  cambios_l <- list()

  for (i in seq_along(toks)) {
    w <- toks[i]
    # Reglas de proteccion:
    # 1) Numeros o codigos alfanumericos (400, 15, 0.4, 2x1) -> NO corregir
    # 2) Tokens cortos (< 4 chars: ml, mg, pf, ha, sp, ud, x) -> NO corregir
    # 3) Palabra ya presente en vocabulario del corpus o palabras validas/marcas -> NO corregir
    if (grepl("\\d", w) || nchar(w) < 4L || w %in% vocabulario || w %in% palabras_validas_es) {
      next
    }

    # Limite de distancia proporcional a la longitud (4-5 chars: dist <= 1; >=6 chars: dist <= max_dist)
    lim_d <- if (nchar(w) <= 5L) 1L else as.integer(max_dist)

    dists <- stringdist::stringdist(w, vocab_clean, method = "osa")
    min_d <- min(dists)
    if (is.finite(min_d) && min_d >= 1L && min_d <= lim_d) {
      cands <- vocab_clean[dists == min_d]
      # Exigir similitud relativa >= 0.65 para evitar reemplazos absurdos (ej. palabras fuera de categoria)
      sim_rel <- 1 - min_d / pmax(nchar(w), nchar(cands))
      ok <- sim_rel >= 0.65
      # Adicionalmente exigir coincidencia en la primera letra para palabras <= 6 chars
      if (nchar(w) <= 6L) ok <- ok & (substr(cands, 1, 1) == substr(w, 1, 1))
      cands <- cands[ok]
      if (length(cands) > 0) {
        if (!is.null(vocab_freq)) {
          freqs <- vocab_freq[cands]
          freqs[is.na(freqs)] <- 0
          mejor <- cands[which.max(freqs)]
        } else {
          mejor <- cands[1]
        }
        toks_corr[i] <- mejor
        cambios_l[[length(cambios_l) + 1L]] <- tibble(original = w, corregida = mejor, distancia = as.integer(min_d))
      }
    }
  }

  q_corr <- paste(toks_corr, collapse = " ")
  hubo   <- length(cambios_l) > 0
  list(
    original        = q_orig,
    corregida       = if (hubo) q_corr else q_orig,
    consulta_norm   = q_corr,
    hubo_correccion = hubo,
    cambios         = if (hubo) bind_rows(cambios_l) else tibble(original = character(), corregida = character(), distancia = integer())
  )
}

# ------------------------------------------------------------------------------
# 5. REPRESENTACIONES VECTORIALES DISPERSAS Y RECUPERACION (Clase 23)
# ------------------------------------------------------------------------------

#' Construye una matriz dispersa documento-termino (dgCMatrix) a partir de listas de tokens
construir_dtm_dispersa <- function(lista_tokens, vocab = NULL, min_df = 1L, max_df_prop = 0.98) {
  n_docs <- length(lista_tokens)
  if (n_docs == 0) {
    return(list(dtm = Matrix::sparseMatrix(i = integer(), j = integer(), x = numeric(), dims = c(0, 0)),
                vocab = character(), df = integer()))
  }

  lens <- lengths(lista_tokens)
  doc_idx <- rep(seq_len(n_docs), lens)
  all_tok <- unlist(lista_tokens, use.names = FALSE)

  if (is.null(vocab)) {
    # Calcular document frequency (DF) sin expandir a denso
    pairs_u <- unique(data.frame(d = doc_idx, t = all_tok, stringsAsFactors = FALSE))
    df_tab  <- table(pairs_u$t)
    max_df  <- max(1L, floor(max_df_prop * n_docs))
    keep    <- names(df_tab)[df_tab >= min_df & df_tab <= max_df]
    vocab   <- sort(keep)
    df_vec  <- as.integer(df_tab[vocab])
    names(df_vec) <- vocab
  } else {
    df_vec <- NULL
  }

  col_idx <- match(all_tok, vocab)
  ok <- !is.na(col_idx)
  dtm <- Matrix::sparseMatrix(
    i = doc_idx[ok],
    j = col_idx[ok],
    x = rep(1.0, sum(ok)),
    dims = c(n_docs, length(vocab)),
    dimnames = list(NULL, vocab)
  )
  # sparseMatrix suma automaticamente duplicados (i, j) -> frecuencia TF exacta
  list(dtm = as(dtm, "CsparseMatrix"), vocab = vocab, df = df_vec)
}

#' Calcula pesos TF-IDF dispersos (sublinear TF, smooth IDF, normalizacion L2 por fila)
calcular_tfidf_disperso <- function(dtm, idf = NULL) {
  n_docs <- nrow(dtm)
  if (is.null(idf)) {
    df <- Matrix::colSums(dtm > 0)
    idf <- log((n_docs + 1) / (df + 1)) + 1
  }
  tf <- dtm
  if (length(tf@x) > 0) tf@x <- 1 + log(tf@x)
  tfidf <- tf %*% Matrix::Diagonal(x = as.numeric(idf))
  colnames(tfidf) <- colnames(dtm)

  # Normalizacion L2 por documento para que el producto punto sea similitud coseno exacta
  row_norms <- sqrt(Matrix::rowSums(tfidf^2))
  inv_norms <- ifelse(row_norms > 0, 1 / row_norms, 0)
  tfidf_norm <- Matrix::Diagonal(x = inv_norms) %*% tfidf
  colnames(tfidf_norm) <- colnames(dtm)

  list(mat = as(tfidf_norm, "CsparseMatrix"), idf = as.numeric(idf))
}

#' Construye indice disperso precalculado con TF-IDF palabras+bigramas,
#' TF-IDF n-gramas de caracteres y estadisticos BM25 (todo disperso, < 2 MB).
construir_indice_buscador <- function(df_corpus, atributos_df) {
  textos_comb <- construir_texto_anuncio(df_corpus)
  textos_norm <- normalizar_texto(textos_comb, quitar_boilerplate = TRUE, quitar_stopwords = TRUE, aplicar_stemming = FALSE)
  textos_stem <- normalizar_texto(textos_comb, quitar_boilerplate = TRUE, quitar_stopwords = TRUE, aplicar_stemming = TRUE)

  # 1) Matriz dispersa de palabras + bigramas (para TF-IDF coseno)
  toks_pal_big <- tokenizar_palabras(textos_norm, incluir_bigramas = TRUE)
  dtm_w_obj    <- construir_dtm_dispersa(toks_pal_big, min_df = 1L, max_df_prop = 0.95)
  tfidf_w_obj  <- calcular_tfidf_disperso(dtm_w_obj$dtm)

  # 2) Matriz dispersa solo palabras (unigramas) para BM25 y diccionario de correccion ortografica
  toks_uni  <- tokenizar_palabras(textos_norm, incluir_bigramas = FALSE)
  dtm_u_obj <- construir_dtm_dispersa(toks_uni, min_df = 1L, max_df_prop = 0.99)
  doc_len   <- Matrix::rowSums(dtm_u_obj$dtm)
  avgdl     <- mean(doc_len[doc_len > 0])
  N_docs    <- nrow(dtm_u_obj$dtm)
  df_u      <- Matrix::colSums(dtm_u_obj$dtm > 0)
  # IDF BM25 estandar suavizado (siempre positivo)
  idf_bm25  <- log((N_docs - df_u + 0.5) / (df_u + 0.5) + 1)
  vocab_freq <- Matrix::colSums(dtm_u_obj$dtm)
  names(vocab_freq) <- dtm_u_obj$vocab

  # 3) Matriz dispersa de n-gramas de caracteres (3-5) para tolerancia morfologica/abreviaturas
  toks_chr   <- tokenizar_char_ngrams(textos_norm, n_min = 3L, n_max = 5L)
  dtm_c_obj  <- construir_dtm_dispersa(toks_chr, min_df = 2L, max_df_prop = 0.95)
  tfidf_c_obj <- calcular_tfidf_disperso(dtm_c_obj$dtm)

  # Estadisticas de densidad/dimension para documentar en Seccion 5.1
  resumen_rep <- tibble(
    representacion = c(
      "TF-IDF palabras + bigramas (coseno)",
      "Unigramas BM25 (Okapi k1=1.5, b=0.75)",
      "TF-IDF n-gramas de caracteres (3-5)"
    ),
    n_documentos = c(nrow(tfidf_w_obj$mat), nrow(dtm_u_obj$dtm), nrow(tfidf_c_obj$mat)),
    vocabulario  = c(ncol(tfidf_w_obj$mat), ncol(dtm_u_obj$dtm), ncol(tfidf_c_obj$mat)),
    min_df       = c(1L, 1L, 2L),
    max_df_prop  = c(0.95, 0.99, 0.95),
    entradas_no_cero = c(Matrix::nnzero(tfidf_w_obj$mat), Matrix::nnzero(dtm_u_obj$dtm), Matrix::nnzero(tfidf_c_obj$mat)),
    densidad_pct = round(100 * c(
      Matrix::nnzero(tfidf_w_obj$mat) / length(tfidf_w_obj$mat),
      Matrix::nnzero(dtm_u_obj$dtm)   / length(dtm_u_obj$dtm),
      Matrix::nnzero(tfidf_c_obj$mat) / length(tfidf_c_obj$mat)
    ), 3)
  )

  list(
    anuncio_ids  = as.integer(df_corpus$id),
    textos_comb  = textos_comb,
    textos_norm  = textos_norm,
    textos_stem  = textos_stem,
    # TF-IDF palabras + bigramas
    tfidf_w      = tfidf_w_obj$mat,
    idf_w        = tfidf_w_obj$idf,
    vocab_w      = dtm_w_obj$vocab,
    # BM25 unigramas
    dtm_u        = dtm_u_obj$dtm,
    idf_bm25     = as.numeric(idf_bm25),
    vocab_u      = dtm_u_obj$vocab,
    vocab_freq   = vocab_freq,
    doc_len      = as.numeric(doc_len),
    avgdl        = as.numeric(avgdl),
    # TF-IDF char n-grams
    tfidf_c      = tfidf_c_obj$mat,
    idf_c        = tfidf_c_obj$idf,
    vocab_c      = dtm_c_obj$vocab,
    # Atributos alineados por anuncio_id
    atributos    = atributos_df[match(as.integer(df_corpus$id), atributos_df$anuncio_id), ],
    resumen_rep  = resumen_rep
  )
}

#' Calcula puntajes BM25 dispersos para una lista de tokens de consulta
puntuar_bm25 <- function(indice, q_tokens, k1 = 1.5, b = 0.75) {
  n_docs <- length(indice$anuncio_ids)
  scores <- numeric(n_docs)
  if (length(q_tokens) == 0) return(scores)

  idx_terms <- unique(match(q_tokens, indice$vocab_u))
  idx_terms <- idx_terms[!is.na(idx_terms)]
  if (length(idx_terms) == 0) return(scores)

  denom_len <- k1 * (1 - b + b * (indice$doc_len / pmax(1, indice$avgdl)))
  for (j in idx_terms) {
    tf_col <- as.numeric(indice$dtm_u[, j])
    nz <- which(tf_col > 0)
    if (length(nz) > 0) {
      scores[nz] <- scores[nz] + indice$idf_bm25[j] * (tf_col[nz] * (k1 + 1)) / (tf_col[nz] + denom_len[nz])
    }
  }
  scores
}

#' Busca anuncios en lenguaje natural usando una de 3 estrategias precalculadas:
#'   - "tfidf_coseno": TF-IDF palabras + bigramas con similitud coseno
#'   - "bm25":         Okapi BM25 sobre terminos normalizados
#'   - "hibrida":      BM25 + TF-IDF n-gramas de caracteres + expansion de sinonimos +
#'                     bonificacion por coincidencia de atributos extraidos (marca, contenido, unidad)
buscar_anuncios <- function(consulta, indice, estrategia = c("hibrida", "bm25", "tfidf_coseno"),
                            top_k = 10L, usar_correccion = TRUE,
                            umbral_min = 0.05) {
  estrategia <- match.arg(estrategia)
  t0 <- proc.time()[["elapsed"]]

  q_raw <- if (is.null(consulta) || length(consulta) == 0 || is.na(consulta[1])) "" else trimws(as.character(consulta[1]))
  if (!nzchar(q_raw)) {
    return(list(
      resultados = tibble(),
      correccion = list(original = "", corregida = "", hubo_correccion = FALSE, cambios = tibble()),
      estrategia = estrategia,
      tiempo_ms  = round((proc.time()[["elapsed"]] - t0) * 1000, 2),
      mensaje    = "Escribe una consulta para buscar productos (por ejemplo: 'gotas hialuronato 10 ml' o 'systane ultra')."
    ))
  }

  corr <- if (isTRUE(usar_correccion)) {
    corregir_consulta(q_raw, indice$vocab_u, indice$vocab_freq)
  } else {
    list(original = q_raw, corregida = q_raw, hubo_correccion = FALSE, cambios = tibble())
  }
  q_efectiva <- if (isTRUE(usar_correccion) && corr$hubo_correccion) corr$corregida else q_raw
  q_norm     <- normalizar_texto(q_efectiva, quitar_boilerplate = FALSE, quitar_stopwords = TRUE, aplicar_stemming = FALSE)
  q_toks_uni <- tokenizar_palabras(q_norm, incluir_bigramas = FALSE)[[1]]

  if (length(q_toks_uni) == 0) {
    return(list(
      resultados = tibble(),
      correccion = corr,
      estrategia = estrategia,
      tiempo_ms  = round((proc.time()[["elapsed"]] - t0) * 1000, 2),
      mensaje    = "La consulta solo contiene palabras vacias o caracteres no validos. Intenta con terminos del producto."
    ))
  }

  n_docs <- length(indice$anuncio_ids)

  if (estrategia == "tfidf_coseno") {
    q_toks <- tokenizar_palabras(q_norm, incluir_bigramas = TRUE)[[1]]
    q_dtm  <- construir_dtm_dispersa(list(q_toks), vocab = indice$vocab_w)$dtm
    q_vec  <- calcular_tfidf_disperso(q_dtm, idf = indice$idf_w)$mat
    scores <- as.numeric(indice$tfidf_w %*% Matrix::t(q_vec))
    umbral_ef <- umbral_min

  } else if (estrategia == "bm25") {
    scores_raw <- puntuar_bm25(indice, q_toks_uni)
    # Normalizar a [0, 1] usando cota maxima teorica de la consulta para comparabilidad
    idx_q <- unique(match(q_toks_uni, indice$vocab_u))
    idx_q <- idx_q[!is.na(idx_q)]
    max_teor <- if (length(idx_q) > 0) sum(indice$idf_bm25[idx_q] * 2.5) else 1
    scores <- if (max_teor > 0) scores_raw / max_teor else scores_raw
    umbral_ef <- 0.03

  } else {
    # Estrategia HIBRIDA (BM25 + char n-grams + sinonimos suaves + coincidencia de atributos)
    # 1) BM25 con tokens originales (peso 1.0) + expansion controlada de sinonimos (peso 0.55 para terminos OOV / 0.35 general)
    bm_orig <- puntuar_bm25(indice, q_toks_uni)
    q_con_sin <- intersect(q_toks_uni, names(SINONIMOS_CONSULTA))
    sins <- unique(unlist(SINONIMOS_CONSULTA[q_con_sin]))
    sins <- setdiff(sins, q_toks_uni)
    bm_sin  <- if (length(sins) > 0) puntuar_bm25(indice, sins) else numeric(n_docs)

    # Dar mas peso a los sinonimos cuando el termino de consulta es OOV (ej. "oido" -> "oticas", "preservantes" -> "pf"/"conservantes")
    tiene_oov_sin <- any(!(q_con_sin %in% indice$vocab_u))
    peso_sin <- if (tiene_oov_sin) 0.65 else 0.30

    idx_q <- unique(match(q_toks_uni, indice$vocab_u))
    idx_q <- idx_q[!is.na(idx_q)]
    denom_bm <- if (length(idx_q) > 0) sum(indice$idf_bm25[idx_q] * 2.5) else max(1, max(bm_orig, bm_sin, 1e-6))
    s_bm25 <- pmin(1, (bm_orig + peso_sin * bm_sin) / max(denom_bm, 1e-6))

    # 2) Similitud coseno en n-gramas de caracteres (3-5)
    q_chr <- tokenizar_char_ngrams(q_norm, n_min = 3L, n_max = 5L)[[1]]
    q_cdtm <- construir_dtm_dispersa(list(q_chr), vocab = indice$vocab_c)$dtm
    q_cvec <- calcular_tfidf_disperso(q_cdtm, idf = indice$idf_c)$mat
    s_char <- as.numeric(indice$tfidf_c %*% Matrix::t(q_cvec))

    # 3) Coincidencia de atributos extraidos de la consulta (marca, contenido, unidad, variante/uso)
    q_attr_marca <- extraer_marca_texto(q_efectiva)
    q_attr_cont  <- extraer_contenido_y_unidades(q_efectiva)
    q_attr_var   <- extraer_variante_texto(q_efectiva)
    # Mapear sinonimos de uso ("oido" -> "otico", "sin preservantes" -> "pf") a variante buscada
    if (grepl("\\boido|oidos\\b", q_norm) && !grepl("otico", ifelse(is.na(q_attr_var), "", q_attr_var))) {
      q_attr_var <- if (is.na(q_attr_var) || q_attr_var == "estandar") "otico" else paste(q_attr_var, "otico", sep = " | ")
    }

    atr <- indice$atributos
    boost_attr <- numeric(n_docs)
    if (!is.na(q_attr_marca) && nzchar(q_attr_marca)) {
      qm <- tolower(stringi::stri_trans_general(q_attr_marca, "Latin-ASCII"))
      am <- tolower(stringi::stri_trans_general(ifelse(is.na(atr$marca_extraida), "", atr$marca_extraida), "Latin-ASCII"))
      boost_attr <- boost_attr + ifelse(am == qm, 0.25, 0)
    }
    if (!is.na(q_attr_cont$contenido_valor_txt) && !is.na(q_attr_cont$contenido_unidad_txt)) {
      mismo_cont <- !is.na(atr$contenido_valor_txt) &
                    !is.na(atr$contenido_unidad_txt) &
                    atr$contenido_unidad_txt == q_attr_cont$contenido_unidad_txt &
                    abs(atr$contenido_valor_txt - q_attr_cont$contenido_valor_txt) <= 0.1
      boost_attr <- boost_attr + ifelse(mismo_cont, 0.20, 0)
    }
    if (!is.na(q_attr_var) && q_attr_var != "estandar") {
      av <- ifelse(is.na(atr$variante_extraida), "", atr$variante_extraida)
      q_vtoks <- trimws(unlist(strsplit(q_attr_var, "\\|")))
      hits_v <- vapply(av, function(x) sum(vapply(q_vtoks, function(vt) grepl(vt, x, fixed = TRUE), logical(1))), numeric(1))
      boost_attr <- boost_attr + 0.22 * (hits_v / length(q_vtoks))
    }

    # Regla de corte contra consultas fuera de la categoria (ej. "shampoo anticaspa 400 ml"):
    # si la consulta contiene palabras alfabeticas de producto (>=3 chars, excluyendo unidades)
    # y NINGUNA palabra alfabetica ni sinonimo aparece en el corpus ni en marcas, rechazar falsos
    # positivos generados unicamente por numeros ("400") o unidades ("ml").
    unidades_q <- c("ml", "mg", "g", "gr", "l", "lt", "und", "unds", "un", "x")
    toks_alfa <- q_toks_uni[grepl("^[a-z]{3,}$", q_toks_uni) & !(q_toks_uni %in% unidades_q)]
    if (length(toks_alfa) > 0) {
      bm_alfa <- puntuar_bm25(indice, unique(c(toks_alfa, sins)))
      tiene_senal <- (bm_alfa > 0) | (boost_attr > 0)
    } else {
      tiene_senal <- (bm_orig > 0) | (bm_sin > 0) | (boost_attr > 0)
    }
    scores <- ifelse(tiene_senal, 0.55 * s_bm25 + 0.25 * s_char + boost_attr, 0)
    umbral_ef <- 0.09
  }

  ok <- which(scores >= umbral_ef)
  if (length(ok) == 0) {
    return(list(
      resultados = tibble(),
      correccion = corr,
      estrategia = estrategia,
      tiempo_ms  = round((proc.time()[["elapsed"]] - t0) * 1000, 2),
      mensaje    = paste0("No se encontraron anuncios relevantes en esta categoría para '", q_efectiva, "'.")
    ))
  }

  ord <- ok[order(-scores[ok])]
  if (!is.null(top_k) && is.finite(top_k) && length(ord) > top_k) {
    ord <- ord[seq_len(as.integer(top_k))]
  }

  res <- tibble(
    posicion   = seq_along(ord),
    anuncio_id = indice$anuncio_ids[ord],
    puntaje    = round(scores[ord], 4),
    estrategia = estrategia
  )

  list(
    resultados = res,
    correccion = corr,
    estrategia = estrategia,
    tiempo_ms  = round((proc.time()[["elapsed"]] - t0) * 1000, 2),
    mensaje    = NULL
  )
}

# ------------------------------------------------------------------------------
# 6. EMPAREJAMIENTO AUTOMATICO ENTRE COMERCIOS (Seccion 6)
# ------------------------------------------------------------------------------
# IMPORTANTE: Usa UNICAMENTE texto normalizado y atributos extraidos por texto.R.
# NUNCA recibe SKU, EAN, registro INVIMA, producto_id ni comparable.

#' Verifica compatibilidad estricta de variantes y concentracion entre dos anuncios
variantes_compatibles <- function(var_a, var_b, conc_a, conc_b, marca_a) {
  va <- ifelse(is.na(var_a), "estandar", var_a)
  vb <- ifelse(is.na(var_b), "estandar", var_b)

  split_v <- function(v) {
    if (v == "estandar") return(character())
    toks <- trimws(unlist(strsplit(v, "\\|")))
    # Ignorar tokens puramente porcentuales aqui (se validan con conc_a/conc_b)
    toks[!grepl("%$", toks)]
  }
  ta <- split_v(va)
  tb <- split_v(vb)

  # Modificadores excluyentes: si uno los tiene y el otro no, son presentaciones distintas
  excluyentes <- c("ultra", "balance", "complete", "ha sp", "ha", "gel", "liquigel",
                   "fusion", "comod", "dual", "fresh", "tearsgel", "plus",
                   "multi plus", "multisol oxi", "advanced", "dexacipro",
                   "neomicina+hidrocortisona", "nafazolina", "oximetazolina",
                   "moxifloxacino", "gatifloxacina", "brimonidina",
                   "unidosis", "pack", "otico")
  for (ex in excluyentes) {
    if (xor(ex %in% ta, ex %in% tb)) return(FALSE)
  }

  # Regla PF (sin conservantes): critico en marcas que venden ambas versiones (Freegen, Hialtears, Humylub)
  # En Lagricel Ofteno 10 mL, Colsubsidio/Farmatodo omiten "PF" aunque solo existe la version PF de 10 mL
  marcas_con_doble_pf <- c("Freegen", "Hialtears", "Humylub", "Hialub")
  if (marca_a %in% marcas_con_doble_pf) {
    if (xor("pf" %in% ta, "pf" %in% tb)) return(FALSE)
  }

  # Regla Toptear P (0.2%) vs Toptear (0.4%)
  if (xor("p 0.2%" %in% ta, "p 0.2%" %in% tb)) return(FALSE)

  # Concentracion: si ambos la reportan y difieren claramente, rechazar (ej. 0.4% vs 0.2%, 0.5% vs 1%),
  # salvo en sublineas comerciales compuestas de formula fija (ej. Optive Fusion = 0.5% CMC + 0.9% glicerina,
  # donde un comercio escribe 0.5% y otro escribe 0.9%).
  sublineas_formula_fija <- c("ultra", "balance", "complete", "fusion", "comod", "dual", "fresh", "ha sp", "liquigel", "tearsgel")
  tiene_sublinea_fija <- any(ta %in% sublineas_formula_fija) && any(tb %in% sublineas_formula_fija)
  if (!tiene_sublinea_fija && !is.na(conc_a) && !is.na(conc_b) && nzchar(conc_a) && nzchar(conc_b)) {
    ca <- unique(as.numeric(gsub("%", "", unlist(strsplit(conc_a, "\\+")))))
    cb <- unique(as.numeric(gsub("%", "", unlist(strsplit(conc_b, "\\+")))))
    coincide <- any(outer(ca, cb, function(x, y) abs(x - y) <= 0.06))
    if (!coincide) return(FALSE)
  }

  TRUE
}

#' Calcula TODOS los pares candidatos entre comercios distintos con puntaje textual y
#' compatibilidad de atributos (sin usar identificadores de respuesta).
generar_pares_candidatos <- function(df_corpus, indice = NULL, atributos = NULL) {
  if (is.null(atributos)) atributos <- extraer_atributos_texto(df_corpus)
  if (is.null(indice))    indice    <- construir_indice_buscador(df_corpus, atributos)

  n <- nrow(df_corpus)
  # Similitud coseno dispersa (palabras+bigramas y n-gramas de caracteres) sobre nombres normalizados
  # Usamos nombre + presentacion (sin descripcion larga) para evitar sesgo por anuncios sin descripcion
  nom_pres_norm <- normalizar_texto(
    paste(limpiar_html(df_corpus$nombre_original),
          if ("presentacion" %in% names(df_corpus)) limpiar_html(df_corpus$presentacion) else ""),
    quitar_boilerplate = TRUE, quitar_stopwords = TRUE, aplicar_stemming = FALSE
  )
  dtm_nw <- construir_dtm_dispersa(tokenizar_palabras(nom_pres_norm, incluir_bigramas = TRUE), min_df = 1L, max_df_prop = 0.98)$dtm
  tf_nw  <- calcular_tfidf_disperso(dtm_nw)$mat
  sim_w  <- as.matrix(Matrix::tcrossprod(tf_nw))

  dtm_nc <- construir_dtm_dispersa(tokenizar_char_ngrams(nom_pres_norm, 3L, 5L), min_df = 1L, max_df_prop = 0.98)$dtm
  tf_nc  <- calcular_tfidf_disperso(dtm_nc)$mat
  sim_c  <- as.matrix(Matrix::tcrossprod(tf_nc))

  # Coeficiente de solapamiento de Szymkiewicz-Simpson sobre tokens unicos (maneja asimetria de longitud
  # entre titulos extensos con principio activo y titulos breves de otro comercio, 100% basado en texto)
  toks_u_list <- lapply(tokenizar_palabras(nom_pres_norm, incluir_bigramas = FALSE), unique)
  sim_ov <- matrix(0, nrow = n, ncol = n)
  for (i in seq_len(n)) {
    ti <- toks_u_list[[i]]
    if (length(ti) == 0) next
    for (j in seq(i, n)) {
      tj <- toks_u_list[[j]]
      denom <- min(length(ti), length(tj))
      if (denom > 0) {
        val <- length(intersect(ti, tj)) / denom
        sim_ov[i, j] <- val
        sim_ov[j, i] <- val
      }
    }
  }

  sim_comb <- 0.35 * sim_w + 0.35 * sim_c + 0.30 * sim_ov

  atr <- atributos[match(as.integer(df_corpus$id), atributos$anuncio_id), ]
  coms <- as.character(df_corpus$comercio)
  ids  <- as.integer(df_corpus$id)

  pares <- list()
  k <- 0L
  for (i in seq_len(n - 1L)) {
    for (j in seq(i + 1L, n)) {
      # Solo comparar anuncios de comercios DISTINTOS
      if (coms[i] == coms[j]) next

      # Regla 1: Misma marca unificada (ambas presentes)
      ma <- atr$marca_extraida[i]; mb <- atr$marca_extraida[j]
      if (is.na(ma) || is.na(mb) || ma != mb) next

      # Regla 2: Mismo contenido normalizado, misma unidad y mismo numero de unidades
      va <- atr$contenido_valor_txt[i]; vb <- atr$contenido_valor_txt[j]
      ua <- atr$contenido_unidad_txt[i]; ub <- atr$contenido_unidad_txt[j]
      na_u <- atr$num_unidades_txt[i]; nb_u <- atr$num_unidades_txt[j]

      if (is.na(na_u) || is.na(nb_u) || na_u != nb_u) next

      # Si ambos tienen contenido en mL/g, deben coincidir exactamente (tolerancia 0.1) y misma unidad
      if (!is.na(va) && !is.na(vb) && !is.na(ua) && !is.na(ub)) {
        if (ua != ub) {
          # Permitir caso borde de multipack donde un comercio omite mL (ej. "Pague 1 Lleve 2" -> 2 unidad vs 30 mL)
          es_pack_ambos <- (na_u >= 2L) && ("unidad" %in% c(ua, ub))
          if (!es_pack_ambos) next
        } else {
          if (abs(va - vb) > 0.1) next
        }
      } else {
        # Si alguno no tiene contenido extraido, rechazar salvo que ambos sean packs del mismo numero de unidades
        if (!(na_u >= 2L && na_u == nb_u)) next
      }

      # Regla 3: Misma variante y concentracion compatible
      if (!variantes_compatibles(atr$variante_extraida[i], atr$variante_extraida[j],
                                 atr$concentracion_txt[i], atr$concentracion_txt[j], ma)) next

      # Ordenar siempre anuncio_id_a < anuncio_id_b para unicidad canonica
      a_id <- if (ids[i] < ids[j]) ids[i] else ids[j]
      b_id <- if (ids[i] < ids[j]) ids[j] else ids[i]
      c_a  <- if (ids[i] < ids[j]) coms[i] else coms[j]
      c_b  <- if (ids[i] < ids[j]) coms[j] else coms[i]

      k <- k + 1L
      pares[[k]] <- tibble(
        anuncio_id_a = a_id,
        anuncio_id_b = b_id,
        comercio_a   = c_a,
        comercio_b   = c_b,
        marca        = ma,
        variante     = atr$variante_extraida[i],
        contenido    = ifelse(!is.na(va), paste(va, ua), paste(vb, ub)),
        num_unidades = na_u,
        sim_palabras = round(sim_w[i, j], 4),
        sim_char     = round(sim_c[i, j], 4),
        puntaje      = round(sim_comb[i, j], 4)
      )
    }
  }

  if (length(pares) == 0) {
    return(tibble(
      anuncio_id_a = integer(), anuncio_id_b = integer(),
      comercio_a = character(), comercio_b = character(),
      marca = character(), variante = character(),
      contenido = character(), num_unidades = integer(),
      sim_palabras = numeric(), sim_char = numeric(), puntaje = numeric()
    ))
  }

  bind_rows(pares) |>
    arrange(desc(puntaje), anuncio_id_a, anuncio_id_b)
}

#' Filtra pares candidatos por umbral y selecciona la mejor correspondencia entre cada par de comercios
emparejar_productos_auto <- function(df_corpus, umbral = 0.35, indice = NULL, atributos = NULL) {
  cands <- generar_pares_candidatos(df_corpus, indice = indice, atributos = atributos)
  if (nrow(cands) == 0) return(cands |> mutate(metodo = character(), estado = character()))

  cands |>
    filter(puntaje >= umbral) |>
    mutate(
      metodo = sprintf("TF-IDF(pal+char) + reglas atributos (umbral=%.2f)", umbral),
      estado = "propuesta"
    )
}

#' Evalua Precision, Recall y F1 sobre una referencia de pares positivos a traves de umbrales
evaluar_umbrales_emparejamiento <- function(cands, pares_ref, umbrales = seq(0.20, 0.85, by = 0.05)) {
  ref_keys <- paste(pmin(pares_ref$anuncio_id_a, pares_ref$anuncio_id_b),
                    pmax(pares_ref$anuncio_id_a, pares_ref$anuncio_id_b), sep = "_")
  # Subconjunto de anuncios evaluables (los que pertenecen a la referencia de comparables)
  ids_ref <- unique(c(pares_ref$anuncio_id_a, pares_ref$anuncio_id_b))
  cands_ref <- cands |>
    filter(anuncio_id_a %in% ids_ref & anuncio_id_b %in% ids_ref) |>
    mutate(key = paste(pmin(anuncio_id_a, anuncio_id_b), pmax(anuncio_id_a, anuncio_id_b), sep = "_"))

  bind_rows(lapply(umbrales, function(u) {
    pred_keys <- cands_ref$key[cands_ref$puntaje >= u]
    tp <- sum(pred_keys %in% ref_keys)
    fp <- sum(!(pred_keys %in% ref_keys))
    fn <- sum(!(ref_keys %in% pred_keys))
    prec <- if ((tp + fp) > 0) tp / (tp + fp) else NA_real_
    rec  <- if ((tp + fn) > 0) tp / (tp + fn) else NA_real_
    f1   <- if (!is.na(prec) && !is.na(rec) && (prec + rec) > 0) 2 * prec * rec / (prec + rec) else 0
    tibble(
      umbral = round(u, 2),
      tp = tp, fp = fp, fn = fn,
      precision = round(prec, 4),
      recall    = round(rec, 4),
      f1        = round(f1, 4),
      total_pares_categoria = sum(cands$puntaje >= u)
    )
  }))
}

#' Agrupa anuncios emparejados en componentes conexos para identificar productos en 2 o 3 comercios
agrupar_componentes_emparejados <- function(pares_df, df_corpus, atributos_df) {
  if (nrow(pares_df) == 0) return(tibble())
  pares_act <- pares_df |> filter(estado != "rechazada")
  if (nrow(pares_act) == 0) return(tibble())

  nodos <- sort(unique(c(pares_act$anuncio_id_a, pares_act$anuncio_id_b)))
  padre <- setNames(nodos, as.character(nodos))

  find_root <- function(x) {
    r <- as.character(x)
    while (padre[[r]] != as.integer(r)) r <- as.character(padre[[r]])
    as.integer(r)
  }
  for (i in seq_len(nrow(pares_act))) {
    ra <- find_root(pares_act$anuncio_id_a[i])
    rb <- find_root(pares_act$anuncio_id_b[i])
    if (ra != rb) padre[[as.character(max(ra, rb))]] <- min(ra, rb)
  }

  comp_id <- vapply(nodos, find_root, integer(1))
  res <- tibble(anuncio_id = nodos, grupo_auto_id = as.integer(factor(comp_id))) |>
    left_join(df_corpus |> select(id, comercio, nombre_original, producto_id, comparable),
              by = c("anuncio_id" = "id")) |>
    left_join(atributos_df |> select(anuncio_id, marca_extraida, variante_extraida,
                                     contenido_valor_txt, contenido_unidad_txt, num_unidades_txt),
              by = "anuncio_id")
  res
}

# ------------------------------------------------------------------------------
# 7. AGRUPACION DE LA CATEGORIA POR TEMAS: LSA + CLUSTERING ESFERICO (Seccion 7)
# ------------------------------------------------------------------------------
# Descubre la estructura tematica SIN usar categoria_sitio ni subcategoria.

agrupar_temas_corpus <- function(df_corpus, indice = NULL, k_rango = 3:8, k_elegido = NULL, seed = 2026L) {
  if (is.null(indice)) {
    atr <- extraer_atributos_texto(df_corpus)
    indice <- construir_indice_buscador(df_corpus, atr)
  }

  # Usar TF-IDF de palabras (min_df = 2, max_df = 0.75) excluyendo palabras genericas de toda la categoria
  # ("gotas", "solucion", "oftalmica", "frasco", "ml") para que los temas reflejen principios activos, usos y formatos
  toks_tema <- tokenizar_palabras(indice$textos_norm, incluir_bigramas = FALSE)
  genericas_cat <- c(
    "ml", "mg", "gr", "g", "und", "unds", "un", "x", "fco", "frasco", "caja", "%",
    "gotas", "gota", "solucion", "oftalmica", "oftalmicas", "oftalmologica",
    "lubricante", "lubricantes", "ocular", "oculares", "humectante", "humectantes",
    "gotero", "aplicacion", "uso", "tratamiento", "topico", "esteril", "sgs", "phc", "pop"
  )
  toks_tema <- lapply(toks_tema, function(t) t[!grepl("^\\d+(\\.\\d+)?%?$", t) & !(t %in% genericas_cat)])

  dtm_t   <- construir_dtm_dispersa(toks_tema, min_df = 2L, max_df_prop = 0.75)
  tfidf_t <- calcular_tfidf_disperso(dtm_t$dtm)$mat

  # Reduccion LSA dispersa (SVD truncada via irlba) -> espacio semantico de baja dimension
  n_dim <- min(12L, nrow(tfidf_t) - 2L, ncol(tfidf_t) - 2L)
  set.seed(seed)
  svd_res <- irlba::irlba(tfidf_t, nv = n_dim)
  emb <- svd_res$u %*% diag(svd_res$d, nrow = n_dim, ncol = n_dim)
  # Normalizacion L2 por fila (clustering esferico sobre espacio LSA == distancia coseno)
  rn <- sqrt(rowSums(emb^2))
  emb_norm <- emb / pmax(rn, 1e-8)

  d_mat <- 1 - tcrossprod(emb_norm)
  d_mat[d_mat < 0] <- 0
  diag(d_mat) <- 0
  dist_cos <- stats::as.dist(d_mat)

  # Evaluar clustering esferico (k-means sobre vectores unitarios LSA) para k en k_rango
  km_modelos <- list()
  eval_k <- bind_rows(lapply(k_rango, function(k) {
    set.seed(seed)
    km <- stats::kmeans(emb_norm, centers = k, nstart = 50L, iter.max = 50L)
    km_modelos[[as.character(k)]] <<- km
    sil <- cluster::silhouette(km$cluster, dist_cos)
    sil_por_g <- tapply(sil[, 3], km$cluster, mean)
    tibble(
      k = as.integer(k),
      silueta_media    = round(mean(sil[, 3]), 4),
      tamano_min       = min(table(km$cluster)),
      tamano_max       = max(table(km$cluster)),
      grupos_sil_neg   = as.integer(sum(sil_por_g < 0))
    )
  }))

  if (is.null(k_elegido)) {
    # Elegir k con mayor silueta media sin grupos degenerados (tamano >= 10 y sin silueta media negativa)
    cand_k <- eval_k |> filter(tamano_min >= 10, grupos_sil_neg == 0)
    if (nrow(cand_k) == 0) cand_k <- eval_k |> filter(tamano_min >= 4)
    if (nrow(cand_k) == 0) cand_k <- eval_k
    k_elegido <- cand_k$k[which.max(cand_k$silueta_media)]
  }

  clusters <- as.integer(km_modelos[[as.character(k_elegido)]]$cluster)
  sil_opt  <- cluster::silhouette(clusters, dist_cos)

  # Extraer terminos mas representativos por tema (promedio TF-IDF por grupo - promedio global)
  global_mean <- Matrix::colMeans(tfidf_t)
  temas_info <- bind_rows(lapply(seq_len(k_elegido), function(g) {
    idx <- which(clusters == g)
    m_g <- Matrix::colMeans(tfidf_t[idx, , drop = FALSE])
    score_t <- m_g - 0.5 * global_mean
    top_t <- names(sort(score_t, decreasing = TRUE))[1:min(8, length(score_t))]
    # Ejemplos mas cercanos al centroide del tema
    centro <- colMeans(emb_norm[idx, , drop = FALSE])
    centro <- centro / max(sqrt(sum(centro^2)), 1e-8)
    sim_c  <- as.numeric(emb_norm[idx, , drop = FALSE] %*% centro)
    ej_idx <- idx[order(-sim_c)[1:min(3, length(idx))]]
    ejemplos <- paste(df_corpus$nombre_original[ej_idx], collapse = " ; ")

    # Nombre automatico interpretable basado en los terminos dominantes del tema
    t_str <- paste(head(top_t, 5), collapse = " ")
    nombre_tema <- if (grepl("lleve|pague", t_str)) {
      "Promociones Pague 1 Lleve 2 y multipacks"
    } else if (grepl("systane|polietilenglicol|propilenglicol", t_str)) {
      "Lubricantes polietilenglicol / propilenglicol (familia Systane)"
    } else if (grepl("ofteno|humylub|lagricel|nazil", t_str)) {
      "Linea oftalmica Sophia Ofteno (Lagricel, Humylub, Nazil)"
    } else if (grepl("freegen|carboximetilcelulosa|ophtha", t_str)) {
      "Lagrimas sin conservantes (PF) y carboximetilcelulosa (Freegen)"
    } else if (grepl("hialtears|hialuronato|sodico|hialsoft", t_str)) {
      "Lubricantes con hialuronato de sodio (Hialtears y afines)"
    } else if (grepl("lagrimas|artificiales|oticas|sante|hiprolub", t_str)) {
      "Lagrimas artificiales basicas y soluciones oticas"
    } else if (grepl("optive|hylo|tears|refresh|glicolub", t_str)) {
      "Lineas multidosis y lubricantes especializados (Optive, Hylo, Refresh)"
    } else {
      paste0("Grupo ", g, ": ", paste(head(top_t, 3), collapse = ", "))
    }

    tibble(
      tema_id       = g,
      tema_nombre   = nombre_tema,
      n_anuncios    = length(idx),
      silueta_tema  = round(mean(sil_opt[idx, 3]), 4),
      terminos_top  = paste(top_t, collapse = ", "),
      ejemplos      = ejemplos
    )
  }))

  # Asegurar nombres unicos en caso de dos temas cercanos
  if (any(duplicated(temas_info$tema_nombre))) {
    temas_info$tema_nombre <- make.unique(temas_info$tema_nombre, sep = " #")
  }

  asignacion <- tibble(
    anuncio_id  = as.integer(df_corpus$id),
    tema_id     = clusters,
    silueta_doc = round(as.numeric(sil_opt[, 3]), 4)
  ) |>
    left_join(temas_info |> select(tema_id, tema_nombre), by = "tema_id")

  list(
    k_elegido  = as.integer(k_elegido),
    eval_k     = eval_k,
    temas_info = temas_info,
    asignacion = asignacion,
    n_dim_lsa  = n_dim,
    var_explicada_lsa = round(sum(svd_res$d^2) / sum(tfidf_t^2), 4)
  )
}

# ------------------------------------------------------------------------------
# 8. METRICAS DE EVALUACION DEL BUSCADOR (Seccion 8)
# ------------------------------------------------------------------------------

#' Calcula Precision@k, MRR@k y nDCG@k a partir de evaluacion_consultas.csv
calcular_metricas_buscador <- function(eval_df, k = 5L) {
  por_consulta <- eval_df |>
    filter(posicion <= k) |>
    group_by(estrategia, consulta) |>
    summarise(
      precision_at_k = sum(relevante == 1, na.rm = TRUE) / k,
      primer_rel     = {
        pos_r <- posicion[relevante == 1]
        if (length(pos_r) == 0) NA_real_ else min(pos_r)
      },
      rr_at_k = ifelse(is.na(primer_rel), 0, 1 / primer_rel),
      ndcg_at_k = {
        dcg <- sum((relevante == 1) / log2(posicion + 1), na.rm = TRUE)
        n_rel <- sum(relevante == 1, na.rm = TRUE)
        idcg <- if (n_rel > 0) sum(1 / log2(seq_len(n_rel) + 1)) else 0
        if (idcg > 0) dcg / idcg else 0
      },
      .groups = "drop"
    )

  resumen <- por_consulta |>
    group_by(estrategia) |>
    summarise(
      n_consultas     = n(),
      Precision_at_5  = round(mean(precision_at_k), 4),
      MRR_at_5        = round(mean(rr_at_k), 4),
      nDCG_at_5       = round(mean(ndcg_at_k), 4),
      .groups = "drop"
    ) |>
    arrange(desc(MRR_at_5), desc(Precision_at_5))

  list(por_consulta = por_consulta, resumen = resumen)
}
