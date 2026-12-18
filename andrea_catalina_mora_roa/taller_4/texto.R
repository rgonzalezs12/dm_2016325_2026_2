# Procesamiento de texto y minería de texto del Taller 4. Lo usan la aplicación (app.R), el script de
# construcción (construir_texto.R), el documento (taller_4.Rmd) y las pruebas: nadie repite este código.
#
#   1. Limpieza y normalización          limpiar_html(), normalizar(), normalizar_medidas(), tokenizar()
#   2. Corpus                            leer_corpus(), preparar_corpus()
#   3. Atributos con reglas              construir_gazetteer(), extraer_atributos()
#   4. Corrección de la consulta         corregir_consulta()
#   5. Vectorización y buscador          construir_indice(), buscar()
#   6. Emparejamiento entre comercios    puntuar_pares(), emparejar(), evaluar_emparejamiento()
#   7. Temas                             svd_truncada(), elegir_k(), agrupar_temas()
#   8. Métricas del buscador             precision_at(), rr_at()
#
# El texto original de la base nunca se modifica. Los campos que contienen la respuesta del
# emparejamiento (EAN, registro INVIMA, SKU, URL, producto_id) no se leen en leer_corpus() y, si
# aparecen dentro de un texto, se eliminan en quitar_identificadores().

suppressPackageStartupMessages({
  library(DBI)
  library(Matrix)
})
# Diccionarios de principios activos del Taller 1 (ACT_A, ACT_ADY) y detectar()
if (!exists("ACT_A")) source("limpieza.R", encoding = "UTF-8")

# ---------------------------------------------------------------------------------------------------
# 1. Limpieza y normalización
# ---------------------------------------------------------------------------------------------------

# HTML -> texto plano: etiquetas fuera y entidades decodificadas (&oacute; -> o; la tilde se quita luego)
limpiar_html <- function(x) {
  x <- as.character(x); x[is.na(x)] <- ""
  x <- gsub("(?is)<(script|style)[^>]*>.*?</\\1>", " ", x, perl = TRUE)
  x <- gsub("(?s)<[^>]*>", " ", x, perl = TRUE)
  x <- gsub("\\\\[nrt]", " ", x)                                  # "\n" escrito como texto en La Rebaja
  x <- gsub("&([a-zA-Z])(acute|grave|circ|tilde|uml|cedil);", "\\1", x)
  ent <- c("&nbsp;" = " ", "&amp;" = "&", "&lt;" = "<", "&gt;" = ">", "&quot;" = "\"", "&ndash;" = "-",
           "&mdash;" = "-", "&reg;" = " ", "&trade;" = " ", "&deg;" = "", "&ordm;" = "", "&middot;" = " ")
  for (e in names(ent)) x <- gsub(e, ent[[e]], x, fixed = TRUE)
  gsub("&#?[a-zA-Z0-9]+;", " ", x)
}

# Identificadores que darían la respuesta al emparejamiento: registro sanitario y códigos de barras
quitar_identificadores <- function(x) {
  x <- gsub("(?i)(reg(istro|\\.)?\\s*\\.?\\s*(san(itario|\\.)?|invima)|invima)[^A-Za-z0-9]{0,6}(n[oº°.]*\\s*)?(invima)?[^A-Za-z0-9]{0,3}(m?-?\\s*\\d{4}\\s*[a-z]{0,2}\\s*-?\\s*[a-z]?-?\\s*\\d{4,8}[a-z0-9-]*(\\s*r-?\\d)?|nsoc[0-9a-z-]+)?",
            " ", x, perl = TRUE)
  gsub("\\b\\d{8,14}\\b", " ", x, perl = TRUE)
}

# Unicode (NFKC), sin tildes, minúsculas, sin emojis ni signos raros. Conserva % / + . , - que
# forman parte de la presentación ("1%", "500/65 mg", "2+", "1,5 L").
normalizar <- function(x) {
  x <- limpiar_html(x)
  x <- gsub("[°ºª´’']", "", x)           # N°2, Atletic's
  x <- stringi::stri_trans_general(stringi::stri_trans_nfkc(x), "Latin-ASCII")
  x <- tolower(x)
  x <- gsub("[^a-z0-9%/+.,#& -]", " ", x)
  trimws(gsub("\\s+", " ", x))
}

# Escrituras distintas de lo mismo que la tokenización separaría (revisadas en el corpus)
EQUIVALENCIAS <- c(
  "\\bx[ -]?ray ?(?=dol\\b)" = "xray ", "\\bx[ -]?ray\\b" = "xray", "\\bcafi aspirina\\b" = "cafiaspirina", "\\bo\\.?k\\.?a\\.?p\\b" = "okap",
  "\\bextra ?fuerte\\b" = "extrafuerte", "\\bactiv ?gel\\b" = "activgel", "\\bemul ?gel\\b" = "emulgel",
  "\\bla sante\\b" = "lasante", "\\bamerican generics?\\b" = "ag", "\\bfin[ -]espam\\b" = "finespam",
  "\\bduo ?pas\\b" = "duopas", "\\b(liquid|liquido) gels?\\b" = "capsula liquida", "\\bgelcaps?\\b" = "capsula liquida",
  "\\bmovidol m\\b" = "movidol muscular", "\\bn ?-? ?butil ?bromuro\\b" = "butilbromuro", "\\bback & neck\\b" = "espalda y cuello",
  "\\btutti ?frutti\\b|\\btutifrutti\\b" = "tuttifrutti", "\\bsin azucar\\b" = "sinazucar",
  "(\\bn|\\bno\\.?|#) ?([0-9])\\b(?! ?(mg|ml|g|%))" = "n\\2")

# Números y unidades en una sola forma: "1.000 ml" -> "1000ml", "1,5 L" -> "1500ml", "x 30 tabletas" ->
# "30un tableta", "500/65 mg" -> "500mg 65mg", "160 mg/5 ml" -> "160mg" (el "/5 ml" es el
# denominador de la concentración, no el contenido), "2+" / "+ 2 años" -> "edad2".
RE_FORMAS <- "tabletas?|tabs?|comprimidos?|comp|capsulas?|caps?|caplets?|capletas?|grageas?|sobres?|sachets?|parches?|ampollas?|ampolletas?|ampoll|jeringas?|supositorios?|pastillas?|softgels?|unidades|unidad|unds?|un"
normalizar_medidas <- function(x) {
  for (p in names(EQUIVALENCIAS)) x <- gsub(p, EQUIVALENCIAS[[p]], x, perl = TRUE)
  g <- function(p, r) x <<- gsub(p, r, x, perl = TRUE)
  g("(?<![0-9.,])(\\d{1,3})\\.(\\d{3})(?= ?(ml|cc|g|gr|grs|gramos|mg|mcg|un|und|tabletas|capsulas)\\b)", "\\1\\2")
  g("(\\d),(\\d)", "\\1.\\2"); g("(^|[^0-9])\\.(\\d+ ?%)", "\\10.\\2"); g("(\\d)\\.0+\\b", "\\1")   # ".5%", "28.00"
  g("(\\d) ?(mgr|mgs|miligramos?)\\b", "\\1 mg"); g("(\\d) ?(cc|mls?|mililitros?)\\b", "\\1 ml")
  g("(\\d) ?(grs?|gramos?)\\b", "\\1 g")
  for (u in list(c("(l|lt|lts|litros?)", "ml"), c("(kg|kgs|kilos?)", "g"))) {
    m <- regmatches(x, gregexpr(paste0("(?<![0-9./])\\d+(\\.\\d+)? ?", u[1], "\\b"), x, perl = TRUE))
    for (i in which(lengths(m) > 0)) for (s in unique(m[[i]])) {
      v <- as.numeric(sub(" ?[a-z]+$", "", s)) * 1000
      x[i] <- sub(s, paste0(format(v, scientific = FALSE, trim = TRUE), " ", u[2]), x[i], fixed = TRUE)
    }
  }
  # concentraciones: denominador fuera ("mg/ml", "mg / 5 ml", "mg en 5 ml", "100 en 5 ml")
  g("(\\d+(?:\\.\\d+)?) ?(mg|mcg|g) ?(?:/|en) ?\\d*(?:\\.\\d+)? ?ml\\b", "\\1\\2 ")
  g("\\b(\\d+) en 5 ?ml\\b", "\\1mg ")
  # combinaciones: "400 / 250 / 65 mg" -> cada número con su unidad
  g("(\\d+(?:\\.\\d+)?) ?/ ?(\\d+(?:\\.\\d+)?) ?/ ?(\\d+(?:\\.\\d+)?) ?mg\\b", "\\1mg \\2mg \\3mg ")
  g("(\\d+(?:\\.\\d+)?) ?[/+] ?(\\d+(?:\\.\\d+)?) ?mg\\b", "\\1mg \\2mg ")
  g("(\\d+(?:\\.\\d+)?) ?(mg|mcg|ml|g|ui)\\b", "\\1\\2 "); g("(\\d+(?:\\.\\d+)?) ?%", "\\1% ")
  # edades (Dolex Niños 2+ y 7+ son productos distintos)
  g("\\b(\\d{1,2}) ?\\+ ?(?=anos|jarabe|caja|\\d+ ?ml|$|frasco)", "edad\\1 "); g("\\+ ?(\\d) anos\\b", "edad\\1 ")
  g("\\b1 ?- ?24 meses\\b", "bebe ")
  # conteos con forma farmacéutica o con "x"
  g(sprintf("\\b(\\d+) ?(%s)\\b", RE_FORMAS), "\\1un \\2 ")
  g("\\bx ?(\\d+)\\b(?![.%]|un\\b)", " \\1un ")
  trimws(gsub("\\s+", " ", x))
}

# Palabras vacías revisadas para esta categoría. NO están: "sin" (sin azúcar), "forte", "max", "ultra",
# "extra", "plus" (variantes), "ninos"/"bebe" (población) ni los números.
STOPWORDS <- c("a", "al", "ante", "c", "como", "con", "cada", "cu", "da", "de", "del", "el", "ella", "en", "es", "esta",
               "este", "la", "las", "lo", "los", "mas", "muy", "no", "o", "para", "por", "que", "se", "si", "su",
               "sus", "tu", "tus", "un", "una", "uno", "und", "x", "y", "e", "u", "s", "t", "d", "i",
               # palabras con las que se pide algo, sin información sobre el producto
               "algo", "busco", "necesito", "quiero", "comprar", "precio", "barato", "barata", "sirve", "sirva", "bueno")
# Sinónimos y abreviaturas -> forma canónica. Se aplican igual al corpus y a la consulta.
SINONIMOS <- c(
  tab = "tableta", tabs = "tableta", comprimido = "tableta", comp = "tableta", gragea = "tableta", caplet = "tableta",
  capleta = "tableta", pastilla = "tableta", pasta = "tableta", pepa = "tableta",
  cap = "capsula", caps = "capsula", softgel = "capsula", jbe = "jarabe", jar = "jarabe", syrup = "jarabe",
  gts = "gota", susp = "suspension", sus = "suspension", sol = "solucion", cre = "crema", ung = "unguento", pomada = "unguento",
  amp = "ampolla", ampoll = "ampolla", ampolleta = "ampolla", ampoule = "ampolla", inyeccion = "inyectable",
  spray = "aerosol", kid = "nino", kids = "nino", children = "nino", infantil = "nino", pediatrico = "nino", ninito = "nino", ni = "nino",
  baby = "bebe", bebito = "bebe", teens = "adolescente", paracetamol = "acetaminofen", acetamonifen = "acetaminofen", acetaminofem = "acetaminofen",
  metamizol = "dipirona", asa = "acetilsalicilico", aas = "acetilsalicilico", cafeinum = "cafeina", migran = "migrana",
  jaqueca = "migrana", nf = "", espasmo = "colico", menstrual = "menstrual", of = "oferta", promo = "oferta",
  promocion = "oferta", naproxen = "naproxeno", ibuprofen = "ibuprofeno", topica = "topico")

# Singularización ligera. No se usa un stemmer (Porter/Snowball): en esta categoría casi todas las
# palabras útiles son marcas y principios activos, y recortarlas une productos distintos.
NO_SINGULAR <- c("artrites", "lertus", "prolertus", "tolmus", "atletics", "strepsils", "dolores", "vitalis", "memphis")
singular <- function(w) {
  sing <- w
  k <- nchar(w) > 4 & !(w %in% NO_SINGULAR)
  es <- k & grepl("[lrndj]es$", w) & !grepl("bles$", w); s <- k & !es & grepl("[aeiou]s$", w)
  sing[es] <- sub("es$", "", w[es]); sing[s] <- sub("s$", "", w[s])
  sing[w == "dolores"] <- "dolor"
  sing
}

# Tokens de un vector de textos (lista). Los números con unidad se guardan completos ("400mg") y, con
# numeros_sueltos = TRUE, también sin ella ("400"), para que "ibuprofeno 400" encuentre "400 mg".
tokenizar <- function(x, stopwords = TRUE, sinonimos = TRUE, singularizar = TRUE, medidas = TRUE,
                      numeros_sueltos = TRUE) {
  t <- normalizar(x)
  if (medidas) t <- normalizar_medidas(t)
  tk <- stringi::stri_extract_all_regex(t, "\\d+(?:\\.\\d+)?(?:mg|mcg|ml|g|un|ui|%)?|[a-z]+[0-9]*", omit_no_match = TRUE)
  lapply(tk, function(w) {
    if (singularizar) w <- singular(w)
    if (sinonimos) { k <- w %in% names(SINONIMOS); w[k] <- SINONIMOS[w[k]] }
    if (stopwords) w <- w[!(w %in% STOPWORDS)]
    w <- w[nzchar(w)]
    if (numeros_sueltos) {
      m <- grepl("^\\d.*(mg|mcg|ml|g|un|%)$", w)
      w <- c(w, sub("(mg|mcg|ml|g|un|%)$", "", w[m]))
    }
    unname(w)
  })
}

es_numerico <- function(w) grepl("^\\d", w)

ngramas_palabras <- function(w, n = 2) {
  if (length(w) < n) return(character())
  vapply(seq_len(length(w) - n + 1), function(i) paste(w[i:(i + n - 1)], collapse = "_"), character(1))
}

# n-gramas de caracteres dentro de cada palabra, con marca de borde: "dolex" -> "_do", "dol", ...
ngramas_caracteres <- function(w, n = 3:4) {
  w <- paste0("_", w[nzchar(w)], "_")
  unlist(lapply(n, function(k) unlist(lapply(w, function(s) {
    L <- nchar(s); if (L <= k) return(if (k == min(n)) s else NULL)
    substring(s, seq_len(L - k + 1), k:L)
  }))))
}

# ---------------------------------------------------------------------------------------------------
# 2. Corpus: un documento por anuncio de la categoría
# ---------------------------------------------------------------------------------------------------

# Solo se leen columnas de texto permitidas. La ficha (texto_original) se abre campo por campo y de ella
# se toman únicamente los de CAMPOS_FICHA (ni EAN, ni registro sanitario, ni fotos, ni garantías).
CAMPOS_FICHA <- c(principio = "Principio activo", pres_lr = "Presentacionunidadmedida", unidad_lr = "Unidadmedida",
                  cant_lr = "Cantidadunidadesmedida", pum_unidad = "PUM - Unidad de Medida", pum_medida = "PUM - Medida",
                  envase = "Presentación", desc_lr = "DescripcionContenido", proveedor = "Proveedor")

campo_ficha <- function(txt, campo) {
  m <- regmatches(txt, regexec(paste0("(?s)(?:^|\\| )", campo, ": (.*?)(?= \\| |$)"), txt, perl = TRUE))
  vapply(m, function(z) if (length(z) >= 2) trimws(z[2]) else NA_character_, character(1))
}

leer_corpus <- function(con) {
  d <- dbGetQuery(con, "
    SELECT a.anuncio_id, a.comercio, a.nombre_original, a.marca_original, a.descripcion_original, a.texto_original
    FROM anuncios a JOIN clasificacion cl ON cl.anuncio_id = a.anuncio_id
    WHERE cl.en_categoria = 1 ORDER BY a.anuncio_id")
  preparar_corpus(d)
}

# Frases de relleno de los comercios y todo lo que sigue a contraindicaciones o advertencias: allí se nombran
# medicamentos que el producto NO contiene ("alergia al ácido acetilsalicílico") y el buscador los confundiría.
RE_RELLENO <- "(?i)(¡?no dejes que la mala salud.*|consulta con tu médico.*|consumir bajo recomendaci.n.*)"
RE_CORTE <- "(?is)(contraindicaci|advertencia|precauci|efectos? (secundario|adverso)|reacciones adversas|hipersensibilidad|no exceder su consumo|es un medicamento|dosificaci|posolog|modo de uso|interaccion).*"

preparar_corpus <- function(d) {
  tx <- ifelse(is.na(d$texto_original), "", d$texto_original)
  for (k in names(CAMPOS_FICHA)) d[[k]] <- campo_ficha(tx, CAMPOS_FICHA[[k]])
  # Descripción: en Cafam es el código de la fórmula ("IBUPROFENO 400mg TAB ORAL"); en La Rebaja el campo
  # descripcion_original repite el nombre y la descripción real está en la ficha.
  desc <- ifelse(d$comercio == "larebaja", d$desc_lr, d$descripcion_original)
  desc <- quitar_identificadores(limpiar_html(desc))
  desc <- gsub(RE_RELLENO, " ", desc, perl = TRUE)
  desc <- gsub(RE_CORTE, " ", desc, perl = TRUE)
  # se quita el nombre repetido al inicio de la descripción
  nn <- normalizar(d$nombre_original); dn <- normalizar(desc)
  rep_ini <- startsWith(dn, nn) & nzchar(nn)
  dn[rep_ini] <- trimws(substring(dn[rep_ini], nchar(nn[rep_ini]) + 1))
  d$formula <- ifelse(d$comercio == "cafam", dn, "")
  d$descripcion_limpia <- substr(ifelse(d$comercio == "cafam", "", dn), 1, 600)
  d$nombre_norm_txt <- nn
  # Presentación de la ficha en palabras: "CAJA X 100 TAB", "TUBO X 30 GR"; en Locatel "30 Tableta"
  pl <- normalizar(d$pres_lr); ul <- normalizar(d$unidad_lr)
  uni <- grepl("^(unidad|tableta|capsula|capsula blanda|ampolla|sobre)", ul) & grepl("x \\d+$", pl)
  pl[uni] <- paste(pl[uni], ul[uni])                              # "BLISTER X 10" + TABLETA
  # "UND X 1 UND" y "x 1" no describen el contenido
  pl[grepl("\\bx 1( (und?|tab|cap|tableta|unidad|capsula|gr|ml))?( blanda)?$", pl)] <- ""
  pum <- ifelse(is.na(d$pum_medida) | is.na(d$pum_unidad), "", paste(d$pum_medida, d$pum_unidad))
  d$presentacion_txt <- ifelse(d$comercio == "larebaja", pl, ifelse(d$comercio == "locatel", normalizar(pum), ""))
  d$presentacion_txt[grepl("^1 (unidad|tableta|capsula|gramo|mililitro|ampolla)$", d$presentacion_txt)] <- ""
  pa <- normalizar(d$principio)
  pa[grepl("^(n/?a|no aplica|no codificado.*|ninguno|-*|0)$", pa)] <- ""
  d$principio_txt <- pa
  d
}

# ---------------------------------------------------------------------------------------------------
# 3. Atributos con reglas
# ---------------------------------------------------------------------------------------------------

# Similitud de Levenshtein normalizada: 1 - distancia / longitud mayor
sim_lev <- function(a, b) 1 - utils::adist(a, b) / outer(nchar(a), nchar(b), pmax)

UMBRAL_MARCA <- 0.85   # "durafex"/"duraflex" = 0,88 y "athletics"/"atletics" = 0,89 se unen;
                       # "dolofen"/"diclofen" = 0,75 y "mejoral"/"mejoralito" = 0,70 quedan separadas

# Palabras que encabezan un nombre sin ser marca
NO_MARCA <- c("acetaminofen", "ibuprofeno", "naproxeno", "naproxen", "diclofenaco", "ketoprofeno", "ketorolaco", "piroxicam", "meloxicam",
              "meloxican", "etoricoxib", "celecoxib", "tramadol", "dipirona", "acido", "asa", "hioscina", "metocarbamol",
              "mentol", "oferta", "of", "crema", "gel", "jarabe", "unguento", "pomada", "linimento", "linamiento", "cool",
              "pague", "super", "frio", "precio", "spray", "mentolado", "sport", "triple", "codeina", "paracetamol", "acetaminof", "n2", "alcanfor", "forte")

clave_marca <- function(x) {                                      # "X-Ray Dol" y "XRAY DOL" -> "xray dol"
  x <- normalizar(x)
  for (p in names(EQUIVALENCIAS)) x <- gsub(p, EQUIVALENCIAS[[p]], x, perl = TRUE)
  x <- gsub("\\b(s\\.? ?a\\.?( ?s)?|lab(oratorios?)?|colombiana|pharmaceutical|ltda)\\b\\.?", " ", x, perl = TRUE)
  x <- gsub("[^a-z0-9 ]", " ", x)
  trimws(gsub("\\s+", " ", x))
}

# Gazetteer construido con el corpus: campo marca + primera palabra del nombre cuando no es un principio
# activo ni una palabra genérica. tipo = "laboratorio" si la marca firma anuncios cuyo nombre empieza
# por el principio activo (MK, Genfar); "comercial" en otro caso (Dolex, Advil).
construir_gazetteer <- function(d, umbral = UMBRAL_MARCA) {
  campo <- sub(" .*$", "", clave_marca(d$marca_original))
  nom <- clave_marca(d$nombre_original)
  nom <- gsub("^(oferta|of|pague \\d+ lleve \\d+|jarabe|crema|gel|linimento|super|deportivo|unguento|pomada|cool|aerosol|spray|frio|triple efecto|precio especial| )+\\b ?", "", nom)
  prim <- sub(" .*$", "", nom)
  prim[prim %in% NO_MARCA | nchar(prim) < 4 | grepl("^\\d", prim)] <- NA
  campo[campo %in% c(NO_MARCA, "ung", "2", "") | grepl("^\\d", campo)] <- NA
  generico <- sub(" .*$", "", clave_marca(d$nombre_original)) %in% setdiff(NO_MARCA, c("oferta", "crema", "gel", "jarabe", "linimento", "super", "cool", "of"))
  v <- c(campo, prim); v <- v[!is.na(v)]
  fr <- sort(table(v), decreasing = TRUE)
  term <- names(fr); canon <- term
  # cada variante se une a la marca más frecuente con similitud >= umbral (solo nombres de 5+ letras)
  S <- sim_lev(term, term)
  for (i in seq_along(term)) if (nchar(term[i]) >= 5) {
    j <- which(S[i, seq_len(i - 1)] >= umbral & nchar(term[seq_len(i - 1)]) >= 5)
    if (length(j)) canon[i] <- canon[j[1]]
  }
  lab <- unique(campo[generico & !is.na(campo)])
  comercial <- unique(prim[!is.na(prim)])
  lab <- setdiff(lab, setdiff(comercial, c("genfar", "asa")))
  g <- data.frame(variante = term, marca = canon, frecuencia = as.integer(fr),
                  tipo = ifelse(canon %in% canon[term %in% lab], "laboratorio", "comercial"), stringsAsFactors = FALSE)
  # laboratorios que solo aparecen en el campo marca de productos con marca propia (MSD en Arcoxia)
  solo_campo <- !(g$variante %in% comercial) & !(g$variante %in% lab) &
    !vapply(g$variante, function(v) any(grepl(paste0("\\b", v, "\\b"), clave_marca(d$nombre_original))), logical(1))
  g$tipo[solo_campo] <- "laboratorio"
  g$tipo <- g$tipo[match(g$marca, g$variante)]                    # las variantes heredan el tipo de su marca
  g
}

# Marca de cada texto: 1) marca comercial en el nombre; 2) en el campo marca; 3) laboratorio en el nombre;
# 4) laboratorio en el campo marca.
extraer_marca <- function(nombre, campo, gaz) {
  pn <- strsplit(clave_marca(nombre), " "); pc <- strsplit(clave_marca(ifelse(is.na(campo), "", campo)), " ")
  com <- gaz[gaz$tipo == "comercial", ]; lab <- gaz[gaz$tipo == "laboratorio", ]
  primera <- function(w, g) { i <- match(w, g$variante); i <- i[!is.na(i)]; if (length(i)) g$marca[i[1]] else NA_character_ }
  vapply(seq_along(pn), function(i) {
    for (m in list(primera(pn[[i]], com), primera(pc[[i]], com), primera(pn[[i]], lab), primera(pc[[i]], lab)))
      if (!is.na(m)) return(m)
    NA_character_
  }, character(1))
}

# Variante: línea del producto, población y sabor (el orden alfabético hace comparables los conjuntos)
LINEAS <- c(forte = "forte|forta", extrafuerte = "extrafuerte", max = "max", ultra = "ultra", plus = "plus",
            avanzado = "avanzado", rapida = "rapid[ao] accion|rapido alivio(?=.*apronax)|fastgel", activgel = "activgel", xtra = "xtra",
            fem = "fem", migrana = "migran|migrana", espalda = "espalda", advance = "advance", compuesto = "compuesto|compositum|compusitum",
            caf = "caf", soft = "soft", sport = "sport", super = "super", triple = "triple", teens = "teens", retard = "retard|liberacion (prolongada|retardada)",
            protect = "protect", muscular = "movidol muscular", rosa = "rosa", verde = "verde", f = "(?<=winadeine |algimide )f",
            l = "(?<=cronofen )l", n2 = "n2")
POBLACION <- c(bebe = "bebes?|baby|syrup", nino = "ninos?|kids?|children|pediatrico|infantil|ni$", edad2 = "edad2", edad7 = "edad7")
SABORES <- c(cereza = "cereza", fresa = "fresa", frutas = "sabor (a )?frutas", frutosrojos = "frutos rojos",
             tuttifrutti = "tuttifrutti", miel = "miel", naranja = "naranja", frambuesa = "frambues")
FORMAS <- c(inyectable = "inyec[a-z]*|ampoll[a-z]*|jering[a-z]*", masticable = "mastica[a-z]*", efervescente = "eferves[a-z]*", supositorio = "supositor[a-z]*",
            gotas = "gotas?|gotero", aerosol = "aerosol|spray|linimento", gel = "gel|emulgel", crema = "crema|\\bcre\\b", unguento = "unguento|pomada|mentol n2",
            jarabe = "jarabe|jbe|suspension|syrup|\\bsus\\b|\\bjar\\b|solucion oral|\\bsusp\\b", capsula = "capsulas?|caps?\\b|activgel",
            tableta = "tabletas?|tabs?|comprimidos?|grageas?|tableta|capletas?")

marcar <- function(t, dic, todas = TRUE) {
  H <- vapply(dic, function(p) grepl(paste0("(?<![a-z0-9])(?:", p, ")(?![a-z0-9])"), t, perl = TRUE), logical(length(t)))
  H <- matrix(H, nrow = length(t), dimnames = list(NULL, names(dic)))
  if (todas) apply(H, 1, function(h) paste(sort(names(dic)[h]), collapse = "+"))
  else apply(H, 1, function(h) if (any(h)) names(dic)[which(h)[1]] else "")
}

# Contenido total, unidad y número de unidades de una presentación ya normalizada.
#   "pack x 3 de 200 g"            -> 600 g, 3 unidades     "caja x 30 tabletas"     -> 30 unidad, 30 unidades
#   "pague 16 lleve 20 capsulas"   -> 20 unidad             "2 cajas con 12 tabletas" -> 24 unidad
contenido_texto <- function(t) {
  n <- length(t); val <- rep(NA_real_, n); uni <- rep(NA_character_, n); num <- rep(NA_real_, n)
  nums <- function(s, p) as.numeric(regmatches(s, gregexpr(p, s, perl = TRUE))[[1]])
  for (i in seq_len(n)) {
    s <- t[i]; if (is.na(s) || !nzchar(s)) next
    paquete <- 1
    # multiplicadores explícitos de empaques
    m <- regmatches(s, regexec("\\b(?:pack|paquete|kit|set|combo)(?: de| por)? ?(\\d+)(?:un)?\\b", s, perl = TRUE))[[1]]
    if (length(m)) { paquete <- as.numeric(m[2]); s <- sub(m[1], " ", s, fixed = TRUE) }
    m <- regmatches(s, regexec("\\b(\\d+)(?:un)? ?(?:unds?|unidades|cajas|frascos|tubos|sobres|paquetes|blisters?)? ?(?:de|con) (?=\\d+(?:\\.\\d+)?(?:ml|g|un)\\b)", s, perl = TRUE))[[1]]
    if (length(m) && paquete == 1) { paquete <- as.numeric(m[2]); s <- sub(m[1], " ", s, fixed = TRUE) }
    m <- regmatches(s, regexec("display (\\d+)un.*? de (\\d+)un", s, perl = TRUE))[[1]]
    if (length(m)) { paquete <- as.numeric(m[2]); s <- sub("display \\d+un", " ", s) }
    m <- regmatches(s, regexec("pague? (\\d+)(?:un)?.*? lleve (\\d+)(?:un)?", s, perl = TRUE))[[1]]
    lleve <- if (length(m)) as.numeric(m[3]) else NA
    if (length(m)) {
      s <- sub(m[1], " ", s, fixed = TRUE)
      if (lleve <= 3) { paquete <- lleve; lleve <- NA }          # "pague 1 lleve 2": dos empaques
    }
    inyect <- grepl("inyec|ampoll|jering", s)
    u <- nums(s, "(?<![\\d.])\\d+(?=un\\b)"); ml <- nums(s, "(?<![\\d.])\\d+(?:\\.\\d+)?(?=ml\\b)"); g <- nums(s, "(?<![\\d.])\\d+(?:\\.\\d+)?(?=g\\b)")
    u <- u[u > 0]
    # "dipirona 1 g", "ibuprofeno 800g x 30 tabletas": gramos del principio activo, no contenido del envase
    g <- g[g >= 5]; if (length(u) && grepl("tableta|tab\\b|capsula|comprimido", s)) g <- numeric()
    if (!is.na(lleve)) { val[i] <- lleve; uni[i] <- "unidad"; num[i] <- lleve
    } else if ((length(ml) || length(g)) && !inyect) {
      v <- if (length(ml)) ml[length(ml)] else g[length(g)]
      if (paquete == 1 && length(u) && u[length(u)] > 1 && u[length(u)] <= 12) paquete <- u[length(u)]
      val[i] <- v * paquete; uni[i] <- if (length(ml)) "mL" else "g"; num[i] <- paquete
    } else if (length(u)) {
      v <- if (length(u) >= 2 && grepl("tableta|tab|capsula|cap", s) && u[length(u)] <= 3) u[1] * u[length(u)]
           else if (length(u) >= 2 && grepl("\\+", s)) sum(u) else u[1]
      val[i] <- v * paquete; uni[i] <- "unidad"; num[i] <- v * paquete
    } else if (paquete > 1) num[i] <- paquete
  }
  data.frame(contenido_total = val, unidad = uni, n_unidades = num)
}

# Concentración: miligramos (o %) en orden ascendente, p. ej. "65+500 mg". Primero el nombre; si no la
# trae, la fórmula de Cafam.
concentracion_texto <- function(t) vapply(t, function(s) {
  if (is.na(s)) return(NA_character_)
  # "1g/2ml" en inyectables son 1000 mg
  mg <- as.numeric(regmatches(s, gregexpr("(?<![\\d.])\\d+(?:\\.\\d+)?(?=mg\\b)", s, perl = TRUE))[[1]])
  gr <- as.numeric(regmatches(s, gregexpr("(?<![\\d.])\\d+(?:\\.\\d+)?(?=g\\b)", s, perl = TRUE))[[1]])
  if (grepl("dipirona|novalgina", s)) mg <- c(mg, 1000 * gr[gr < 5])
  p <- as.numeric(regmatches(s, gregexpr("(?<![\\d.])\\d+(?:\\.\\d+)?(?=%)", s, perl = TRUE))[[1]])
  if (length(mg)) paste(paste(sort(unique(mg)), collapse = "+"), "mg")
  else if (length(p)) paste(paste(sort(unique(p)), collapse = "+"), "%") else NA_character_
}, character(1), USE.NAMES = FALSE)

vacio_na <- function(x) ifelse(nzchar(x), x, NA_character_)

# d: salida de preparar_corpus() (o de corpus_desde_texto() para pruebas y consultas)
extraer_atributos <- function(d, gaz) {
  nom <- normalizar_medidas(d$nombre_norm_txt); pres <- normalizar_medidas(d$presentacion_txt)
  form <- normalizar_medidas(d$formula)
  cn <- contenido_texto(nom); cp <- contenido_texto(pres)
  # La Rebaja publica la presentación en la ficha; en los demás manda el nombre y la ficha completa
  usa_ficha <- !is.na(cp$contenido_total) & (d$comercio %in% "larebaja" | is.na(cn$contenido_total))
  ct <- cn; ct[usa_ficha, ] <- cp[usa_ficha, ]
  conc <- concentracion_texto(nom); cf <- concentracion_texto(form)
  txt_act <- toupper(paste(d$nombre_norm_txt, "|", d$principio_txt, "|", d$formula))
  act <- detectar(txt_act, c(ACT_A, ACT_ADY))
  fo <- marcar(nom, FORMAS, todas = FALSE)
  fo2 <- marcar(paste(pres, form, normalizar(d$unidad_lr)), FORMAS, todas = FALSE)
  # "capsula liquid gel" no es un gel tópico
  fo[fo == "gel" & grepl("capsula|activgel", paste(nom, pres))] <- "capsula"
  fo <- ifelse(nzchar(fo), fo, fo2)
  fo[!nzchar(fo) & grepl("^ampolla", normalizar(d$envase))] <- "inyectable"
  # frascos en mL sin forma declarada: gotas hasta 30 mL y jarabe desde ahí, salvo activos tópicos
  liq <- !nzchar(fo) & ct$unidad %in% "mL" & !grepl("DICLOFENACO|SALICILATO|MENTOL", act)
  fo[liq] <- ifelse(ct$contenido_total[liq] <= 30, "gotas", "jarabe")
  sab <- marcar(paste(nom), SABORES); pob <- marcar(nom, POBLACION); lin <- marcar(nom, LINEAS)
  # "Dolex Avanzado Rápida Acción" es el Dolex Avanzado; "Dolex Rápida Acción" es otro producto
  lin <- ifelse(grepl("avanzado", lin), gsub("\\+rapida", "", lin), lin)
  una <- function(...) { x <- paste(..., sep = "+"); gsub("^\\++|\\++$", "", gsub("\\++", "+", x)) }
  data.frame(anuncio_id = d$anuncio_id,
             marca = toupper(extraer_marca(d$nombre_original, d$marca_original, gaz)),
             principio_activo = vacio_na(act),
             contenido_total = ct$contenido_total, unidad = ct$unidad, n_unidades = ct$n_unidades,
             concentracion = ifelse(is.na(conc), cf, conc),
             forma = vacio_na(fo), linea = vacio_na(lin), poblacion = vacio_na(pob), sabor = vacio_na(sab),
             variante = vacio_na(una(lin, pob, sab)),
             # La Rebaja vende cajas y también el blíster suelto de una caja mayor; los otros dos solo cajas
             empaque = ifelse(grepl("^(blister|sobre)\\b", d$presentacion_txt), "blister", "completo"),
             es_oferta = as.integer(grepl("oferta|^of\\b|pague|lleve|gratis", nom)),
             fuente_contenido = ifelse(is.na(ct$contenido_total), "no encontrado", ifelse(usa_ficha, "ficha", "nombre")),
             stringsAsFactors = FALSE)
}

# Convierte textos sueltos (consultas, ejemplos de las pruebas) en filas con la estructura del corpus
corpus_desde_texto <- function(nombre, marca = NA_character_, comercio = "cafam", id = seq_along(nombre)) {
  preparar_corpus(data.frame(anuncio_id = id, comercio = comercio, nombre_original = nombre, marca_original = marca,
                             descripcion_original = NA_character_, texto_original = NA_character_, stringsAsFactors = FALSE))
}

# ---------------------------------------------------------------------------------------------------
# 4. Corrección de la consulta
# ---------------------------------------------------------------------------------------------------

# Dos vocabularios: las palabras CONOCIDAS (todo el corpus, marcas y sinónimos) no se corrigen nunca; las
# CANDIDATAS a reemplazo salen solo de nombres, marcas y principios activos, con su frecuencia. Así
# "colgate" no se convierte en "combate", una palabra que solo está en una descripción.
vocabulario_corrector <- function(nombres, otros, gaz) {
  palabras <- function(x) lapply(tokenizar(x, sinonimos = FALSE, singularizar = FALSE, numeros_sueltos = FALSE), unique)
  f <- table(unlist(palabras(nombres))); f <- f[!grepl("[0-9]", names(f)) & nchar(names(f)) >= 4]
  f <- f[f >= 2 | names(f) %in% gaz$variante]
  list(candidata = names(f), frecuencia = as.integer(f),
       conocida = unique(c(names(f), unlist(palabras(c(nombres, otros))), gaz$variante, names(SINONIMOS), STOPWORDS)))
}

# Distancia de Levenshtein, con el intercambio de dos letras vecinas contado como un solo error
distancia_edicion <- function(p, v) {
  d <- as.integer(utils::adist(p, v))
  L <- strsplit(p, "")[[1]]
  if (length(L) > 1) {
    inter <- vapply(seq_len(length(L) - 1), function(i) { x <- L; x[c(i, i + 1)] <- x[c(i + 1, i)]; paste(x, collapse = "") }, character(1))
    d[v %in% inter] <- 1L
  }
  d
}

# Corrige palabra por palabra. No toca números ni medidas, palabras de 3 letras o menos, ni palabras
# conocidas (marcas incluidas). Admite 1 error, o 2 en palabras de 10 letras o más ("acetominofem"): con 2
# errores en palabras cortas, "protector" pasaría a "protect" (Ocam Protect).
corregir_consulta <- function(consulta, vocab) {
  t <- normalizar_medidas(normalizar(consulta))
  w <- strsplit(gsub("[^a-z0-9%. ]", " ", t), " +")[[1]]; w <- w[nzchar(w)]
  cambios <- data.frame(original = character(), corregida = character(), distancia = numeric())
  conocidas <- c(vocab$conocida, singular(vocab$conocida))
  for (p in unique(w)) {
    if (grepl("[0-9]", p) || nchar(p) <= 3 || p %in% conocidas || singular(p) %in% conocidas) next
    maxd <- if (nchar(p) >= 10) 2 else 1
    d <- distancia_edicion(p, vocab$candidata); ok <- which(d <= maxd)
    if (!length(ok)) next
    k <- ok[order(d[ok], -vocab$frecuencia[ok])[1]]
    # si el comercio también escribió mal la palabra ("acetaminofem"), se ofrece la forma 10 veces más frecuente
    h <- which(vocab$frecuencia >= 10 * vocab$frecuencia[k]); h <- h[distancia_edicion(vocab$candidata[k], vocab$candidata[h]) == 1]
    if (length(h)) k <- h[which.max(vocab$frecuencia[h])]
    cambios[nrow(cambios) + 1, ] <- list(p, vocab$candidata[k], d[k])
  }
  list(original = trimws(consulta), corregida = if (nrow(cambios)) mostrar_correccion(consulta, cambios) else trimws(consulta),
       cambio = nrow(cambios) > 0, cambios = cambios)
}
mostrar_correccion <- function(consulta, cambios) {
  x <- tolower(trimws(consulta)); xn <- normalizar(consulta)
  base <- if (nchar(x) == nchar(xn)) xn else x
  for (i in seq_len(nrow(cambios))) base <- sub(cambios$original[i], cambios$corregida[i], base, fixed = TRUE)
  base
}

# ---------------------------------------------------------------------------------------------------
# 5. Vectorización y buscador
# ---------------------------------------------------------------------------------------------------

# Matriz dispersa documentos x términos. tks: lista de vectores de tokens; pesos: lista paralela (o NULL)
matriz_terminos <- function(tks, vocab = NULL, min_df = 1, pesos = NULL) {
  i <- rep(seq_along(tks), lengths(tks)); t <- unlist(tks); x <- if (is.null(pesos)) rep(1, length(t)) else unlist(pesos)
  if (is.null(vocab)) {
    df <- table(unique(data.frame(i = i, t = t))$t)
    vocab <- sort(names(df)[df >= min_df], method = "radix")
  }
  j <- match(t, vocab); ok <- !is.na(j)
  sparseMatrix(i = i[ok], j = j[ok], x = x[ok], dims = c(length(tks), length(vocab)), dimnames = list(NULL, vocab))
}
idf_suave <- function(M) log(1 + (nrow(M) - colSums(M > 0) + 0.5) / (colSums(M > 0) + 0.5))
normalizar_filas <- function(M) { n <- sqrt(rowSums(M^2)); n[n == 0] <- 1; Diagonal(x = 1 / n) %*% M }
tfidf <- function(M, idf) {                                      # (1 + log tf) * idf, con filas de norma 1
  v <- colnames(M); M@x <- 1 + log(pmax(M@x, 1))
  W <- as(normalizar_filas(M %*% Diagonal(x = idf)), "CsparseMatrix"); colnames(W) <- v; W
}

# BM25 precalculado: cada celda guarda el aporte del término al documento; buscar es sumar columnas.
# b = 0,3 (no 0,75): los documentos largos lo son porque el comercio publica una descripción, no porque
# traten de más cosas, y con b alto Locatel quedaría penalizado frente a Cafam.
BM25 <- list(k1 = 1.2, b = 0.3)
matriz_bm25 <- function(M, idf, k1 = BM25$k1, b = BM25$b) {
  L <- rowSums(M); K <- k1 * (1 - b + b * L / mean(L))
  P <- as(M, "TsparseMatrix")
  P@x <- P@x * (k1 + 1) / (P@x + K[P@i + 1]) * idf[P@j + 1]
  as(P, "CsparseMatrix")
}

# Peso de cada campo del documento (el nombre manda; la descripción solo ayuda)
PESO_CAMPO <- c(nombre = 3, marca = 1, principio = 1.5, presentacion = 1.5, descripcion = 0.4)

construir_indice <- function(d, atr, gaz) {
  campos <- list(nombre = d$nombre_original,
                 marca = ifelse(is.na(atr$marca), "", atr$marca),
                 principio = paste(gsub("[+_]", " ", ifelse(is.na(atr$principio_activo), "", atr$principio_activo))),
                 presentacion = paste(d$presentacion_txt, d$formula),
                 descripcion = d$descripcion_limpia)
  tks <- lapply(campos, tokenizar)
  # BM25: palabras de todos los campos, con su peso
  n <- nrow(d)
  tk_doc <- lapply(seq_len(n), function(i) unlist(lapply(tks, `[[`, i), use.names = FALSE))
  ps_doc <- lapply(seq_len(n), function(i) unlist(lapply(names(tks), function(k) rep(PESO_CAMPO[[k]], length(tks[[k]][[i]])))))
  M <- matriz_terminos(tk_doc, pesos = ps_doc)
  # TF-IDF de n-gramas de caracteres: solo el texto corto (nombre, marca, principio activo, presentación)
  tk_corto <- lapply(seq_len(n), function(i) unique(unlist(lapply(tks[c("nombre", "marca", "principio", "presentacion")], `[[`, i), use.names = FALSE)))
  C <- matriz_terminos(lapply(tk_corto, ngramas_caracteres), min_df = 2)
  idf_w <- idf_suave(M); idf_c <- idf_suave(C)
  list(ids = d$anuncio_id, comercio = d$comercio, bm25 = matriz_bm25(M, idf_w), vocab_w = colnames(M), idf_w = idf_w,
       tfidf_c = tfidf(C, idf_c), vocab_c = colnames(C), idf_c = idf_c,
       atributos = atr, gazetteer = gaz,
       corrector = vocabulario_corrector(paste(d$nombre_original, d$marca_original, d$principio_txt), d$descripcion_limpia, gaz),
       creado = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"))
}

ESTRATEGIAS <- c("BM25 de palabras" = "bm25", "Híbrida: n-gramas + atributos" = "hibrida")
PESO_ATRIBUTOS <- 0.35     # híbrida = 0,65 * coseno + 0,35 * proporción de atributos de la consulta que coinciden
UMBRAL_HIBRIDA <- 0.22     # coseno mínimo para considerar que el anuncio tiene algo que ver con la consulta

# Atributos que el usuario menciona en la consulta
atributos_consulta <- function(q, gaz) {
  a <- extraer_atributos(corpus_desde_texto(q), gaz)
  a[, c("marca", "principio_activo", "contenido_total", "unidad", "concentracion", "forma", "linea", "poblacion")]
}
contiene_todo <- function(pedido, tiene) {                        # conjuntos "a+b": ¿tiene todo lo pedido?
  p <- strsplit(pedido, "+", fixed = TRUE)[[1]]
  vapply(strsplit(ifelse(is.na(tiene), "", tiene), "+", fixed = TRUE), function(h) all(p %in% h), logical(1))
}
coincidencia_atributos <- function(qa, atr) {
  s <- list()
  if (!is.na(qa$marca)) s$marca <- atr$marca %in% qa$marca
  if (!is.na(qa$principio_activo)) s$principio <- contiene_todo(qa$principio_activo, atr$principio_activo)
  if (!is.na(qa$contenido_total)) s$contenido <- atr$contenido_total %in% qa$contenido_total & atr$unidad %in% qa$unidad
  if (!is.na(qa$concentracion)) {
    num <- function(x) gsub(" (mg|%)$", "", x)
    s$concentracion <- contiene_todo(num(qa$concentracion), num(atr$concentracion))
  }
  if (!is.na(qa$forma)) s$forma <- atr$forma %in% qa$forma
  if (!is.na(qa$linea)) s$linea <- contiene_todo(qa$linea, atr$linea)
  if (!is.na(qa$poblacion)) s$poblacion <- contiene_todo(qa$poblacion, atr$poblacion)
  if (!length(s)) return(NULL)
  rowMeans(do.call(cbind, s))
}

# Devuelve los anuncios ordenados de más a menos relevantes: posicion, anuncio_id, puntaje (0-100, relativo
# al máximo posible de la consulta), relevante (TRUE si alcanza la mitad del primer puntaje).
# permitidos: anuncio_id que pasan los filtros del panel lateral (NULL = todos).
buscar <- function(indice, consulta, estrategia = c("bm25", "hibrida"), n = 10, permitidos = NULL, corregir = TRUE) {
  estrategia <- match.arg(estrategia)
  vacia <- data.frame(posicion = integer(), anuncio_id = integer(), puntaje = numeric(), relevante = logical())
  if (is.null(consulta) || is.na(consulta) || !nzchar(trimws(consulta)))
    return(list(estado = "vacia", mensaje = "Escriba lo que busca, por ejemplo: ibuprofeno 400 mg.", resultados = vacia, correccion = NULL))
  cr <- corregir_consulta(consulta, indice$corrector)
  q <- if (corregir) cr$corregida else cr$original
  tk <- unique(tokenizar(q)[[1]])
  palabras <- tk[!es_numerico(tk)]
  sin_res <- function(m) list(estado = "sin_resultados", mensaje = m, resultados = vacia, correccion = cr, consulta_usada = q)
  if (!length(palabras)) return(sin_res("Agregue al menos una palabra: marca, medicamento o síntoma."))
  # si menos de la mitad de las palabras existe en el corpus, la consulta es de otra categoría
  if (mean(palabras %in% indice$vocab_w) < 0.5) return(sin_res("Ning\u00fan anuncio de la categor\u00eda responde a esa b\u00fasqueda."))
  if (estrategia == "bm25") {
    j <- match(tk, indice$vocab_w); jp <- match(palabras, indice$vocab_w); jp <- jp[!is.na(jp)]
    if (!length(jp)) return(sin_res("Ningún anuncio de la categoría responde a esa búsqueda."))
    j <- j[!is.na(j)]
    s <- rowSums(indice$bm25[, j, drop = FALSE])
    # un número no basta: "shampoo 400" no debe devolver ibuprofeno de 400 mg. Debe coincidir al menos
    # la mitad del peso (idf) de las palabras pedidas.
    peso <- c(indice$idf_w[jp], rep(max(indice$idf_w), length(palabras) - length(jp)))
    cubre <- as.numeric((indice$bm25[, jp, drop = FALSE] > 0) %*% indice$idf_w[jp]) / sum(peso)
    s[cubre < 0.34] <- 0
    tope <- sum(indice$idf_w[j]) * (BM25$k1 + 1)
    s <- s / tope
  } else {
    cg <- ngramas_caracteres(tk); Q <- matriz_terminos(list(cg), vocab = indice$vocab_c)
    if (!length(Q@x)) return(sin_res("Ningún anuncio de la categoría responde a esa búsqueda."))
    # la norma incluye los n-gramas desconocidos: una palabra ajena al corpus baja el coseno
    desc <- sum(!(unique(cg) %in% indice$vocab_c))
    v <- (1 + log(pmax(Q@x, 1))) * indice$idf_c[which(diff(Q@p) > 0)]
    Qn <- sqrt(sum(v^2) + desc * max(indice$idf_c)^2)
    cs <- as.numeric(indice$tfidf_c[, which(diff(Q@p) > 0), drop = FALSE] %*% v) / Qn
    at <- coincidencia_atributos(atributos_consulta(q, indice$gazetteer), indice$atributos)
    s <- if (is.null(at)) cs else (1 - PESO_ATRIBUTOS) * cs + PESO_ATRIBUTOS * at
    s[cs < UMBRAL_HIBRIDA] <- 0
  }
  if (!is.null(permitidos)) s[!(indice$ids %in% permitidos)] <- 0
  o <- order(-s, indice$ids); o <- o[s[o] > 0]
  if (!length(o)) return(sin_res(if (is.null(permitidos)) "Ningún anuncio de la categoría responde a esa búsqueda."
                                 else "Ningún anuncio responde a esa búsqueda con los filtros elegidos."))
  o <- head(o, n)
  list(estado = "ok", mensaje = "", consulta_usada = q, correccion = cr,
       resultados = data.frame(posicion = seq_along(o), anuncio_id = indice$ids[o], puntaje = round(100 * s[o], 1),
                               relevante = s[o] >= 0.5 * s[o[1]]))
}

# Señala la opción más barata por unidad de contenido entre los resultados relevantes, por separado para
# cada unidad (mL, g, unidad). x: puntaje/relevante + precio_unitario, unidad y disponibilidad.
marcar_mas_barato <- function(x) {
  x$mas_barato <- FALSE
  ok <- x$relevante & !is.na(x$precio_unitario) & !is.na(x$unidad) & !(x$disponibilidad %in% "agotado")
  for (u in unique(x$unidad[ok])) { k <- which(ok & x$unidad == u); x$mas_barato[k[x$precio_unitario[k] == min(x$precio_unitario[k])]] <- TRUE }
  x
}

# ---------------------------------------------------------------------------------------------------
# 6. Emparejamiento automático entre comercios
# ---------------------------------------------------------------------------------------------------

conj <- function(x) strsplit(ifelse(is.na(x), "", x), "+", fixed = TRUE)
# Relación entre dos conjuntos: 1 iguales, 0.5 uno vacío, 0.25 uno contiene al otro, 0 incompatibles
relacion <- function(a, b) mapply(function(x, y) {
  if (!length(x) && !length(y)) return(1)
  if (!length(x) || !length(y)) return(0.5)
  if (setequal(x, y)) 1 else if (all(x %in% y) || all(y %in% x)) 0.25 else 0
}, conj(a), conj(b))

GRUPO_FORMA <- c(tableta = "tableta", capsula = "capsula", efervescente = "efervescente", masticable = "masticable",
                 jarabe = "liquido", gotas = "gotas", gel = "gel", crema = "crema", unguento = "crema", aerosol = "aerosol",
                 inyectable = "inyectable", supositorio = "supositorio")

# Laboratorios que firman genéricos: en ellos el principio activo es el producto y no se puede omitir
MARCAS_LABORATORIO <- c("mk", "genfar", "ag", "lasante", "coaspharma", "memphis", "laproff", "best", "vitalis", "colmed", "ecar", "ryan",
                        "tecnoquimicas", "medicbrand")

# Tableta y cápsula no se descartan entre sí (solo restan): La Rebaja registra como TABLETA varias cápsulas
SOLIDOS <- c("tableta", "capsula")

# Texto que se compara: el nombre sin medidas ni palabras de empaque, más la marca extraída
texto_emparejar <- function(d, atr) {
  tk <- tokenizar(d$nombre_original, numeros_sueltos = FALSE)
  empaque <- c("caja", "frasco", "tubo", "pote", "gotero", "sabor", "oferta", "pague", "lleve", "cubierta", "recubierta", "tableta",
               "capsula", "blanda", "dura", "gelatina", "liquida", "mg", "ml", "g", "especial", "precio", "display", "blister", "analgesico",
               # frases publicitarias e indicaciones que un comercio agrega al nombre y otro no
               "dolor", "cabeza", "fiebre", "severo", "todo", "alivio", "rapido", "accion", "efecto", "hora", "potencializador", "nueva", "formula",
               # ya se comparan como atributos (forma y sabor)
               "jarabe", "suspension", "gota", "solucion", "oral", "topico", "fruta", "fruto", "rojo", "cereza", "fresa", "caramelo",
               "tuttifrutti", "single", "pr", "base", "via")
  # con marca propia, el principio activo en el nombre es un dato opcional ("Aspirina Ultra Ácido Acetilsalicílico")
  activos <- c("acido", "acetilsalicilico", "naproxeno", "sodico", "cafeina", "ibuprofeno", "diclofenaco", "dietilamonio", "dipirona",
               "acetaminofen", "potasico")
  generica <- is.na(atr$marca) | atr$marca %in% toupper(MARCAS_LABORATORIO)
  lapply(seq_along(tk), function(i) {
    w <- tk[[i]]; if (!generica[i]) w <- setdiff(w, activos)
    w <- w[!(w %in% empaque) & !grepl("^\\d+(\\.\\d+)?(un|ml|g)?$", w)]
    unique(c(w, if (!is.na(atr$marca[i])) tolower(atr$marca[i])))
  })
}

# Pares candidatos de comercios distintos con su puntaje. Las reglas descartan (bloquean) los pares que se
# contradicen: marca, concentración, forma, línea, población o sabor. El contenido, la unidad y el número de
# unidades deben conocerse en los dos y ser iguales. Los demás atributos, si faltan en uno de los dos, no
# bloquean pero restan: no se pueden confirmar.
PESO_TEXTO <- 0.5
puntuar_pares <- function(d, atr, reglas = TRUE) {
  C <- matriz_terminos(lapply(texto_emparejar(d, atr), ngramas_caracteres)); C <- tfidf(C, idf_suave(C))
  S <- as(as(tcrossprod(C), "generalMatrix"), "TsparseMatrix")
  p <- data.frame(i = S@i + 1L, j = S@j + 1L, sim_texto = S@x)
  ord <- c(larebaja = 1, cafam = 2, locatel = 3)
  p <- p[ord[d$comercio[p$i]] < ord[d$comercio[p$j]], ]
  a <- atr[p$i, ]; b <- atr[p$j, ]
  if (!reglas) {
    p$puntaje <- p$sim_texto; p$motivo <- "solo texto"
  } else {
    ambos <- function(x, y) !is.na(x) & !is.na(y)
    igual <- function(x, y) ambos(x, y) & x == y
    distinto <- function(x, y) ambos(x, y) & x != y
    fa <- unname(GRUPO_FORMA[a$forma]); fb <- unname(GRUPO_FORMA[b$forma])
    ok <- !distinto(a$marca, b$marca) & igual(a$unidad, b$unidad) & igual(a$contenido_total, b$contenido_total) &
      !distinto(a$n_unidades, b$n_unidades) & p$sim_texto >= 0.2 &
      (!distinto(fa, fb) | (fa %in% SOLIDOS & fb %in% SOLIDOS))
    p <- p[ok, ]; a <- a[ok, ]; b <- b[ok, ]; fa <- fa[ok]; fb <- fb[ok]
    num <- function(x) sub(" (mg|%)$", "", x)
    tipo <- function(x) sub("^.* ", "", x)
    r_conc <- relacion(num(a$concentracion), num(b$concentracion)); r_conc[distinto(tipo(a$concentracion), tipo(b$concentracion))] <- 0.5
    r_lin <- relacion(a$linea, b$linea); r_pob <- relacion(a$poblacion, b$poblacion); r_sab <- relacion(a$sabor, b$sabor)
    # La Rebaja suele declarar solo el activo principal de una combinación: contenido en el otro = casi igual
    r_act <- relacion(a$principio_activo, b$principio_activo); r_act[r_act == 0.25] <- 0.75
    ok <- r_conc > 0 & r_lin > 0 & r_pob > 0 & r_sab > 0 & r_act > 0
    p <- p[ok, ]; a <- a[ok, ]; b <- b[ok, ]; fa <- fa[ok]; fb <- fb[ok]
    A <- cbind(marca = ifelse(igual(a$marca, b$marca), 1, 0), concentracion = r_conc[ok], variante = (r_lin[ok] + r_pob[ok]) / 2, activo = r_act[ok],
               forma = ifelse(igual(fa, fb), 1, ifelse(distinto(fa, fb), 0, 0.5)), oferta = as.numeric(a$es_oferta == b$es_oferta),
               empaque = as.numeric(a$empaque == b$empaque))
    w <- c(marca = 2, concentracion = 1.5, variante = 2, activo = 1, forma = 1, oferta = 1, empaque = 1)
    p$sim_atributos <- as.numeric(A %*% w) / sum(w)
    p$puntaje <- PESO_TEXTO * p$sim_texto + (1 - PESO_TEXTO) * p$sim_atributos
    falta <- ifelse(A < 1, matrix(colnames(A), nrow(A), ncol(A), byrow = TRUE), NA)
    p$motivo <- apply(matrix(falta, nrow(A)), 1, function(z) { z <- z[!is.na(z)]; if (length(z)) paste("no confirma:", paste(z, collapse = ", ")) else "todos los atributos coinciden" })
  }
  p$anuncio_a <- d$anuncio_id[p$i]; p$anuncio_b <- d$anuncio_id[p$j]
  p$comercio_a <- d$comercio[p$i]; p$comercio_b <- d$comercio[p$j]
  p[order(-p$puntaje), setdiff(names(p), c("i", "j"))]
}

# Mejor pareja recíproca por par de comercios: a es el mejor candidato de b y b el mejor de a.
emparejar <- function(p, umbral) {
  p <- p[p$puntaje >= umbral, ]
  if (!nrow(p)) return(p)
  par <- paste(p$comercio_a, p$comercio_b)
  ma <- ave(p$puntaje, p$anuncio_a, par, FUN = max); mb <- ave(p$puntaje, p$anuncio_b, par, FUN = max)
  p <- p[p$puntaje >= ma - 1e-9 & p$puntaje >= mb - 1e-9, ]
  p <- p[order(-p$puntaje, p$anuncio_a, p$anuncio_b), ]
  par <- paste(p$comercio_a, p$comercio_b)                       # empates: un solo par por anuncio
  usados <- character(); dejar <- logical(nrow(p))
  for (k in seq_len(nrow(p))) {
    id <- paste(c(p$anuncio_a[k], p$anuncio_b[k]), par[k])
    if (!any(id %in% usados)) { dejar[k] <- TRUE; usados <- c(usados, id) }
  }
  p[dejar, ]
}

UMBRAL_EMPAREJAR <- 0.70   # justificado con la curva precisión/exhaustividad del documento

# ref: pares correctos (anuncio_a, anuncio_b) con a en el comercio de menor orden. Un par propuesto es
# un acierto si está en la referencia y un error si une un anuncio de la referencia con otro distinto de su
# equivalente conocido en ese comercio. Los demás quedan fuera de la referencia (se revisan a mano).
evaluar_emparejamiento <- function(prop, ref) {
  k <- function(x) paste(x$anuncio_a, x$anuncio_b)
  ref$ca <- ref$comercio_a; ref$cb <- ref$comercio_b
  tp <- sum(k(prop) %in% k(ref))
  con_a <- paste(prop$anuncio_a, prop$comercio_b) %in% paste(ref$anuncio_a, ref$comercio_b)
  con_b <- paste(prop$anuncio_b, prop$comercio_a) %in% paste(ref$anuncio_b, ref$comercio_a)
  fp <- sum((con_a | con_b) & !(k(prop) %in% k(ref)))
  P <- if (tp + fp) tp / (tp + fp) else NA; R <- tp / nrow(ref)
  data.frame(propuestos = nrow(prop), aciertos = tp, errores = fp, omitidos = nrow(ref) - tp, precision = P, recall = R,
             f1 = if (is.na(P) || P + R == 0) NA else 2 * P * R / (P + R))
}

# Grupos de anuncios unidos por pares (componentes conexas) con a lo sumo un anuncio por comercio
grupos_de_pares <- function(p, comercio_de) {
  ids <- unique(c(p$anuncio_a, p$anuncio_b)); g <- setNames(seq_along(ids), ids)
  repeat {
    m <- pmin(g[as.character(p$anuncio_a)], g[as.character(p$anuncio_b)]); ant <- g
    for (k in seq_len(nrow(p))) { v <- min(g[as.character(c(p$anuncio_a[k], p$anuncio_b[k]))]); g[as.character(c(p$anuncio_a[k], p$anuncio_b[k]))] <- v }
    if (identical(g, ant)) break
  }
  x <- data.frame(anuncio_id = as.integer(names(g)), grupo = as.integer(factor(g)), stringsAsFactors = FALSE)
  x$comercio <- unname(comercio_de[as.character(x$anuncio_id)])
  x$n_comercios <- ave(x$comercio, x$grupo, FUN = function(z) length(unique(z))); x$n_comercios <- as.integer(x$n_comercios)
  x$consistente <- as.integer(ave(x$comercio, x$grupo, FUN = function(z) !anyDuplicated(z)) == "TRUE")
  x
}

# ---------------------------------------------------------------------------------------------------
# 7. Temas: TF-IDF -> LSA (SVD truncada) -> K-means
# ---------------------------------------------------------------------------------------------------

# SVD truncada aleatorizada (Halko et al., 2011): solo multiplica la matriz dispersa por bloques de k + 10
# columnas, así que nunca se convierte a densa.
svd_truncada <- function(M, k, iter = 4, semilla = 2026) {
  set.seed(semilla)
  l <- min(k + 10, ncol(M), nrow(M))
  Q <- qr.Q(qr(as.matrix(M %*% matrix(rnorm(ncol(M) * l), ncol(M)))))
  for (z in seq_len(iter)) { Q <- qr.Q(qr(as.matrix(crossprod(M, Q)))); Q <- qr.Q(qr(as.matrix(M %*% Q))) }
  s <- svd(as.matrix(crossprod(Q, M)), nu = k, nv = k)
  list(u = Q %*% s$u, d = s$d[seq_len(k)], v = s$v, varianza = s$d[seq_len(k)]^2 / sum(M^2))
}

# Tokens para los temas: sin números, sin marcas ni laboratorios y sin palabras de empaque u oferta. Con
# ellos los grupos serían "los productos de MK" o "cajas de 10", no temas.
tokens_tema <- function(d, atr, gaz) {
  ruido <- c(gaz$variante, "caja", "frasco", "tubo", "pote", "oferta", "pague", "lleve", "cubierta", "recubierta", "blanda", "gelatina", "oral",
             "especial", "unidad", "via", "administracion", "componente", "activo", "principio", "rec", "glt", "bla", "blister", "display", "sabor",
             "gratis", "producto", "sodico", "solucion", "uso", "criterio", "medico", "topico", "liquida", "mg", "ml", "nueva", "formula",
             "gramo", "mililitro", "tto", "und", "jeringa", "prellenada", "estuche", "gotero", "un", "n2", "adulto", "recubierto",
             # nombres de línea: son mercadeo de cada marca ("Max", "Forte"), no un tema
             "forte", "max", "ultra", "plus", "extrafuerte", "avanzado", "activgel", "xtra", "unigel", "advance", "compuesto", "compositum",
             "super", "sport", "triple", "accion", "rapida", "rapido", "alivio", "intensive", "dol", "potencializador", "emulgel",
             # sabores
             "fruta", "fruto", "rojo", "cereza", "fresa", "miel", "limon", "caramelo", "tuttifrutti", "naranja")
  base <- tokenizar(paste(d$nombre_original, gsub("[+_]", " ", ifelse(is.na(atr$principio_activo), "", atr$principio_activo)), d$presentacion_txt, d$formula),
                    numeros_sueltos = FALSE)
  forma <- ifelse(is.na(atr$forma), "", atr$forma)
  # la forma se resume en cuatro vías: tableta y cápsula, o jarabe y gotas, no distinguen temas
  via <- c(tableta = "oral_solido", capsula = "oral_solido", efervescente = "oral_solido", masticable = "nino", jarabe = "oral_liquido",
           gotas = "oral_liquido", suspension = "oral_liquido", gota = "oral_liquido", gel = "uso_en_piel", crema = "uso_en_piel",
           unguento = "uso_en_piel", aerosol = "uso_en_piel", linimento = "uso_en_piel", inyectable = "inyectable", ampolla = "inyectable",
           metil = "salicilato", metilo = "salicilato", relajante = "metocarbamol", butilbromuro = "hioscina", acido = "acetilsalicilico")
  forma <- unname(via[forma])
  lapply(seq_along(base), function(i) {
    w <- base[[i]]; w <- w[!es_numerico(w) & !(w %in% ruido) & !(w %in% c("tableta", "capsula")) & nchar(w) > 2]
    h <- w %in% names(via); w[h] <- via[w[h]]
    w[w %in% c("bebe", "edad2", "edad7", "masticable", "adolescente")] <- "nino"
    unique(c(w, if (!is.na(forma[i])) forma[i]))
  })
}

silueta <- function(X, g) {                                       # silueta media con distancia coseno (X normalizada)
  D <- 1 - tcrossprod(X); D[D < 0] <- 0; n <- nrow(X); k <- sort(unique(g))
  m <- vapply(k, function(c) rowSums(D[, g == c, drop = FALSE]), numeric(n)); nk <- vapply(k, function(c) sum(g == c), numeric(1))
  gi <- match(g, k); a <- m[cbind(seq_len(n), gi)] / pmax(nk[gi] - 1, 1)
  B <- sweep(m, 2, nk, "/"); B[cbind(seq_len(n), gi)] <- Inf; b <- apply(B, 1, min)
  s <- ifelse(nk[gi] > 1, (b - a) / pmax(a, b), 0); s[is.nan(s)] <- 0; s
}

representacion_temas <- function(d, atr, gaz, dim = 30) {
  M <- matriz_terminos(tokens_tema(d, atr, gaz), min_df = 3); W <- tfidf(M, idf_suave(M))
  s <- svd_truncada(W, dim); X <- s$u %*% diag(s$d); n <- sqrt(rowSums(X^2)); n[n == 0] <- 1
  list(M = M, W = W, X = X / n, svd = s)
}
kmeans_temas <- function(X, k, semilla = 2026) { set.seed(semilla); kmeans(X, k, nstart = 30, iter.max = 60) }
elegir_k <- function(X, ks = 4:18) do.call(rbind, lapply(ks, function(k) {
  g <- kmeans_temas(X, k); s <- silueta(X, g$cluster)
  data.frame(k = k, silueta = mean(s), menor_grupo = min(g$size), inercia = g$tot.withinss)
}))

# Términos representativos: peso TF-IDF medio dentro del grupo menos el peso medio fuera
terminos_tema <- function(W, g, n = 6) do.call(rbind, lapply(sort(unique(g)), function(c) {
  d <- colMeans(W[g == c, , drop = FALSE]) - colMeans(W[g != c, , drop = FALSE])
  o <- order(-d)[seq_len(n)]; o <- o[d[o] > 0.02]
  data.frame(tema = c, terminos = paste(colnames(W)[o], collapse = ", "), stringsAsFactors = FALSE)
}))

# ---------------------------------------------------------------------------------------------------
# 8. Métricas del buscador
# ---------------------------------------------------------------------------------------------------
precision_at <- function(rel, k = 5) sum(rel[seq_len(min(k, length(rel)))]) / k
rr_at <- function(rel, k = 5) { r <- which(rel[seq_len(min(k, length(rel)))] == 1); if (length(r)) 1 / r[1] else 0 }

# Exactitud de cada atributo frente a la referencia revisada. Un vacío cuenta como acierto solo si la
# referencia también está vacía. La variante se compara como conjunto (línea + población + sabor).
evaluar_atributos <- function(atr, ref) {
  a <- atr[match(ref$anuncio_id, atr$anuncio_id), ]
  txt <- function(x) ifelse(is.na(x), "", as.character(x))
  orden <- function(x) vapply(strsplit(txt(x), "+", fixed = TRUE), function(z) paste(sort(z), collapse = "+"), character(1))
  campos <- c("marca", "contenido_total", "unidad", "n_unidades", "concentracion", "variante")
  ok <- sapply(campos, function(k) if (k == "variante") orden(a[[k]]) == orden(ref[[k]]) else txt(a[[k]]) == txt(ref[[k]]))
  list(exactitud = colMeans(ok), por_grupo = apply(ok, 2, function(v) tapply(v, ref$grupo, mean)),
       errores = do.call(rbind, lapply(campos, function(k) { i <- which(!ok[, k]); if (length(i)) data.frame(
         anuncio_id = ref$anuncio_id[i], nombre = ref$nombre_original[i], atributo = k, extraido = txt(a[[k]][i]), correcto = txt(ref[[k]][i])) })))
}
