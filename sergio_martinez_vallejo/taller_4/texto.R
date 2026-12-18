# ============================================================
# texto.R  —  Taller 4: normalización, tokenización y corpus
# ============================================================
suppressPackageStartupMessages({
  library(DBI); library(RSQLite); library(dplyr); library(stringr); library(stringi)
})

# ---------- 1. Limpieza de HTML ----------
limpiar_html <- function(x) {
  if (is.null(x)) return("")
  x <- as.character(x)
  x[is.na(x)] <- ""
  # Decodificar entidades HTML basicas
  x <- gsub("&nbsp;", " ", x)
  x <- gsub("&amp;", "&", x)
  x <- gsub("&lt;", "<", x)
  x <- gsub("&gt;", ">", x)
  x <- gsub("&quot;", "\"", x)
  x <- gsub("&#39;", "'", x)
  # Quitar etiquetas HTML
  x <- gsub("<[^>]+>", " ", x, perl = TRUE)
  # Colapsar espacios
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

# ---------- 2. Normalizacion de texto ----------
normalizar_texto <- function(x, quitar_tildes = TRUE) {
  x <- limpiar_html(x)
  x <- tolower(x)
  if (quitar_tildes) {
    x <- stringi::stri_trans_general(x, "Latin-ASCII")
  }
  # Normalizar espacios
  x <- gsub("\\s+", " ", x)
  trimws(x)
}

# ---------- 3. Tokenizacion que preserva numeros y unidades ----------
tokenizar <- function(texto_norm) {
  if (is.na(texto_norm) || texto_norm == "") return(character(0))
  # Unir numero+unidad pegados: "400ml" -> "400 ml", "200g" -> "200 g"
  x <- gsub("(\\d)(ml|mL|l|L|g|G|gr|kg|oz|und|unid|unidades?|m|cm|mm|rollos?|hojas?|servilletas?|vasos?|platos?|tenedores?)\\b",
            "\\1 \\2", texto_norm, perl = TRUE)
  # Separar x3, x12 (multiplicador) -> "x 3"
  x <- gsub("\\bx(\\d+)", "x \\1", x, perl = TRUE)
  # Separar por cualquier no-alfanumerico, pero conservar numeros y letras
  toks <- unlist(stringr::str_split(x, "[^[:alnum:]]+"))
  toks <- toks[toks != ""]
  toks
}

# ---------- 4. Stopwords revisadas (es + en solo marcas/anglicismos) ----------
# NO incluye: sin, con, para, de (cambian producto: "sin azucar", "para bebe")
stopwords_revisadas <- c(
  # espanol basicas
  "el","la","los","las","un","una","unos","unas","y","o","u","e","en","a","al",
  "del","lo","se","su","sus","que","por","es","son","como","mas","pero","ya",
  "este","esta","estos","estas","entre","cuando","muy","tambien","hasta","desde",
  "cada","todo","toda","todos","todas","otro","otra","otros","otras","mismo","misma",
  # ingles basicas (para marcas/anglicismos)
  "the","and","of","in","to","for","with","on","at","by","from","as","is","are",
  "this","that","these","those","it","its","or","an","be"
)

quitar_stopwords <- function(tokens) {
  tokens[!tokens %in% stopwords_revisadas]
}

# ---------- 5. N-gramas ----------
construir_ngramas_palabras <- function(tokens, n = 2) {
  if (length(tokens) < n) return(character(0))
  if (n == 1) return(tokens)
  sapply(seq_len(length(tokens) - n + 1), function(i) paste(tokens[i:(i+n-1)], collapse = " "))
}

construir_ngramas_caracteres <- function(texto_norm, n = 3) {
  if (is.na(texto_norm) || nchar(texto_norm) < n) return(character(0))
  # quitar espacios para n-gramas de caracteres
  x <- gsub("\\s+", "", texto_norm)
  substring(x, seq_len(nchar(x) - n + 1), seq_len(nchar(x) - n + 1) + n - 1)
}

# ---------- 6. Reporte de vocabulario por paso ----------
reporte_vocabulario <- function(nombres, descripciones = NULL) {
  # nombres: vector de nombre_original (1721)
  textos <- if (is.null(descripciones)) nombres else paste(nombres, descripciones)
  pasos <- list()
  t0 <- nombres
  pasos$crudo <- length(unique(unlist(str_split(tolower(t0), "\\W+"))))
  t1 <- limpiar_html(t0)
  pasos$sin_html <- length(unique(unlist(str_split(tolower(t1), "\\W+"))))
  t2 <- normalizar_texto(t0, quitar_tildes = TRUE)
  pasos$normalizado <- length(unique(unlist(str_split(t2, "\\W+"))))
  t3 <- unlist(lapply(t2, tokenizar))
  t3 <- t3[t3 != ""]
  pasos$tokenizado <- length(unique(t3))
  t4 <- quitar_stopwords(t3)
  pasos$sin_stopwords <- length(unique(t4))
  data.frame(paso = names(pasos), vocab = unlist(pasos), row.names = NULL)
}

# ---------- 7. Crear corpus t4_corpus (corregido) ----------
crear_corpus_t4 <- function(db_path = "comparador_precios.sqlite",
                            tabla = "t4_corpus") {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  
  # Ultima observacion por (comercio, sku)
  ult <- dbGetQuery(con, "
    WITH ranked AS (
      SELECT *, ROW_NUMBER() OVER (PARTITION BY comercio, sku ORDER BY fecha_hora_consulta DESC) AS rn
      FROM observaciones WHERE descartada = 0
    )
    SELECT comercio, sku, nombre_original, descripcion_original, marca, subcategoria,
           ean, url, precio, fecha_hora_consulta
    FROM ranked WHERE rn = 1
  ")
  
  ult <- ult %>%
    mutate(
      texto_limpio    = normalizar_texto(nombre_original),
      desc_limpia     = normalizar_texto(descripcion_original),
      tokens          = lapply(texto_limpio, tokenizar),
      tokens_sin_stop = lapply(tokens, quitar_stopwords),
      n_tokens        = lengths(tokens),
      n_palabras      = str_count(nombre_original, "\\S+")
    )
  
  # Convertir listas a texto para SQLite
  ult_sql <- ult %>%
    mutate(
      tokens          = vapply(tokens, paste, character(1), collapse = " "),
      tokens_sin_stop = vapply(tokens_sin_stop, paste, character(1), collapse = " "),
      # opcional: guardar tambien como JSON
      tokens_json     = vapply(tokens, function(x) jsonlite::toJSON(x, auto_unbox = TRUE), character(1))
    )
  
  # Guardar en base (sin tocar tablas existentes)
  dbWriteTable(con, tabla, as.data.frame(ult_sql), overwrite = TRUE)
  
  # Reporte
  cat("\n=== REPORTE VOCABULARIO (nombres) ===\n")
  print(reporte_vocabulario(ult$nombre_original, ult$descripcion_original))
  cat("\n=== t4_corpus guardada:", nrow(ult), "filas ===\n")
  invisible(ult)
}






# ============================================================
# FASE 2: Extraccion de atributos con reglas
# ============================================================

# --- Normalizar marca (canonicalizacion) ---
normalizar_marca <- function(m) {
  if (is.na(m) || trimws(m) == "") return(NA_character_)
  m <- toupper(trimws(m))
  m <- gsub("\\s+", " ", m)
  # Unificaciones manuales conocidas del corpus
  m <- recode(m,
              "EXITO MARCA PROPIA" = "EXITO",
              "EXITO" = "EXITO",
              "CARULLA" = "CARULLA",
              "OLIMPICA" = "OLIMPICA",
              "SIN MARCA" = "SIN MARCA",
              "GENERICO" = "GENERICO",
              "T/L/D TODOS LOS DIAS" = "TODOS LOS DIAS",
              "BOLSAS Y EMPAQUES COLOMBIA" = "BOLSAS Y EMPAQUES COLOMBIA",
              "GREEN PACKING MARCA EXCLUSIVA" = "GREEN PACKING",
              .default = m
  )
  m
}

# --- Extraer contenido, unidad, n_unidades, variante ---
extraer_atributos <- function(nombre_original, marca_base = NA_character_) {
  txt <- normalizar_texto(nombre_original)
  
  # --- 1. n_unidades (multiplicador) ---
  n_unidades <- NA_integer_
  m1 <- str_match(txt, "x\\s*([0-9]{1,4})\\s*(unds?\\.?|unidades?|rollos?|hojas?|servilletas?|vasos?|platos?|tenedores?|cucharas?|cubiertos?|pares?)")
  m2 <- str_match(txt, "\\(\\s*([0-9]{1,4})\\s*(unds?\\.?|unidades?|rollos?|hojas?)\\s*\\)")
  m3 <- str_match(txt, "\\bx\\s*([0-9]{1,4})\\b(?!\\s*(?:cm|mm|mts?|m\\b|oz|onz))")
  if (!is.na(m1[1,2])) {
    n_unidades <- as.integer(m1[1,2])
  } else if (!is.na(m2[1,2])) {
    n_unidades <- as.integer(m2[1,2])
  } else if (!is.na(m3[1,2])) {
    n_unidades <- as.integer(m3[1,2])
  }
  
  # --- 2. Quitar dimensiones NxM (antes de buscar contenido) ---
  txt_sin_dim <- gsub("\\b[0-9]+(?:[.,][0-9]+)?\\s*x\\s*[0-9]+(?:[.,][0-9]+)?\\s*(cm|mm)?\\b", " ", txt, perl = TRUE)
  
  # --- 3. contenido (m, ml, L, g, kg, oz/onz/onzas) ---
  contenido <- NA_real_
  unidad <- NA_character_
  m_cont <- str_match(txt_sin_dim, "([0-9]+(?:[.,][0-9]+)?)\\s*(mts?|ml|l|g|gr|kg|oz|onz|onzas?)\\b")
  if (!is.na(m_cont[1,2])) {
    num <- as.numeric(gsub(",", ".", m_cont[1,2]))
    u <- tolower(m_cont[1,3])
    unidad <- dplyr::case_when(
      u %in% c("mts","mt","m") ~ "m",
      u == "ml" ~ "ml",
      u == "l" ~ "L",
      u %in% c("g","gr") ~ "g",
      u == "kg" ~ "kg",
      u %in% c("oz","onz","onza","onzas") ~ "oz",
      TRUE ~ u
    )
    contenido <- num
  }
  
  # --- 4. dimension_cm (cm/mm) separada ---
  dimension_cm <- NA_real_
  m_dim <- str_match(txt, "([0-9]+(?:[.,][0-9]+)?)\\s*(cm|mm)\\b")
  if (!is.na(m_dim[1,2])) {
    num_d <- as.numeric(gsub(",", ".", m_dim[1,2]))
    dimension_cm <- if (tolower(m_dim[1,3]) == "mm") num_d / 10 else num_d
  }
  
  # --- 5. variante ---
  variantes <- c(
    "rojo","roja","blanco","blanca","negro","negra","amarillo","amarilla",
    "azul","verde","rosado","rosada","fucsia","transparente","celeste","morado","violeta",
    "grande","mediano","mediana","pequeno","pequena","jumbo","estandar","deluxe",
    "carton","plastico","madera","foam","eco","biodegradable","reutilizable",
    "vainilla","limon","lavanda","floral","menta",
    "bebe","nino","nina","adulto","mayor",
    "silver","gold","microfibra","doble hoja","triple hoja","acolchado","dulceras"
  )
  encontradas <- variantes[vapply(variantes, function(v) str_detect(txt, paste0("\\b", v, "\\b")), logical(1))]
  variante <- if (length(encontradas) > 0) paste(encontradas, collapse = ";") else NA_character_
  
  list(
    n_unidades   = n_unidades,
    contenido    = contenido,
    unidad       = unidad,
    dimension_cm = dimension_cm,
    variante     = variante,
    marca        = normalizar_marca(marca_base)
  )
}