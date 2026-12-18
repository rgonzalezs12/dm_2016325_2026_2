# texto.R - procesamiento del texto de los anuncios (taller 4)
# Juan Felipe Rojas - 2016325
# lo usan la app, el informe y construir_objetos.R

library(stringr)
library(stringi)
library(Matrix)
library(dplyr)

## 1. normalizacion ----

limpiar_html <- function(x) {
  x[is.na(x)] <- ""
  x <- str_replace_all(x, "<[^>]*>", " ")
  ent <- c("&nbsp;" = " ", "&amp;" = " ", "&aacute;" = "á", "&eacute;" = "é",
           "&iacute;" = "í", "&oacute;" = "ó", "&uacute;" = "ú", "&ntilde;" = "ñ",
           "&quot;" = " ", "&lt;" = " ", "&gt;" = " ")
  x <- str_replace_all(x, ent)
  x <- str_replace_all(x, "&#?[A-Za-z0-9]+;", " ")
  str_squish(x)
}

# pasa numeros con unidad a una sola forma: "1,5 L" -> "1500ml", "200 gr" -> "200g"
normalizar_unidades <- function(x) {
  x <- str_replace_all(x, "(\\d)\\.(\\d{3})(?!\\d)", "\\1\\2")   # 1.000 -> 1000
  x <- str_replace_all(x, "(\\d),(\\d)", "\\1.\\2")               # 1,5 -> 1.5
  unidades <- list(
    ml  = c("ml", "mls", "mililitros?", "cc", "cm3", "c\\.c"),
    lt  = c("l", "lt", "lts", "litros?"),
    g   = c("g", "gr", "grs", "gramos?"),
    kg  = c("kg", "kgs", "kilos?", "kilogramos?"),
    und = c("und", "unds", "unid", "unidades?", "u", "un", "uds")
  )
  for (u in names(unidades)) {
    patron <- sprintf("(\\d+(?:\\.\\d+)?)\\s*(?:%s)(?![a-z])", paste(unidades[[u]], collapse = "|"))
    x <- str_replace_all(x, patron, function(m) {
      v <- as.numeric(str_extract(m, "\\d+(?:\\.\\d+)?"))
      fmt <- function(z) sapply(z, format, scientific = FALSE, trim = TRUE, drop0trailing = TRUE)
      if (u == "lt") return(paste0(fmt(v * 1000), "ml"))
      if (u == "kg") return(paste0(fmt(v * 1000), "g"))
      paste0(fmt(v), u)
    })
  }
  # palabras que cuentan unidades: "12 repuestos" -> "12und repuestos"
  x <- str_replace_all(x, "(\\d+)\\s*(?=(rptos?|repuestos?|pastillas|tabletas|toallitas|sobres|trampas|espirales|laminas)\\b)", "\\1und ")
  # "x3", "x 3" -> "3und", y "x120ml" -> "120ml"
  x <- str_replace_all(x, "\\bx\\s*(?=\\d+(\\.\\d+)?(ml|g|und)\\b)", "")
  x <- str_replace_all(x, "\\bx\\s*(\\d+)\\b", "\\1und")
  x
}

normalizar_texto <- function(x) {
  x <- limpiar_html(x)
  x <- stri_trans_nfc(x)
  x <- tolower(x)
  x <- stri_trans_general(x, "Latin-ASCII")   # quita tildes y la enie
  x <- str_replace_all(x, "roll\\s*-?\\s*on", "rollon")
  x <- normalizar_unidades(x)
  x <- str_replace_all(x, "(?<=[a-z])\\.(?=[a-z])", " ")
  x <- str_replace_all(x, "[^a-z0-9. ]", " ")
  x <- str_replace_all(x, "(?<!\\d)\\.|\\.(?!\\d)", " ")
  str_squish(x)
}

# stopwords en espanol revisadas a mano: deje por fuera "sin" y "no"
# porque cambian el producto ("sin olor", "no graso")
stopwords_es <- c(
  "a", "al", "algo", "ante", "como", "con", "contra", "cual", "cuando", "de", "del",
  "desde", "donde", "durante", "e", "el", "ella", "ellos", "en", "entre", "es", "esa",
  "ese", "eso", "esta", "este", "esto", "fue", "ha", "hace", "hasta", "la", "las",
  "le", "les", "lo", "los", "mas", "me", "mi", "muy", "nos", "o", "para", "pero",
  "por", "que", "se", "ser", "si", "sobre", "son", "su", "sus", "tambien", "te", "tu",
  "tus", "u", "un", "una", "uno", "unos", "unas", "y", "ya", "x", "and", "the", "of",
  "for", "with", "to", "your", "you", "on", "in", "is", "it", "this", "puede", "pueden",
  "cada", "todo", "todos", "toda", "todas", "otros", "otras", "hay", "tiene", "sea"
)

# abreviaturas que salen en los nombres (sobre todo en exito que corta los nombres)
abreviaturas <- c(
  rpto = "repuesto", rptos = "repuesto", repto = "repuesto", vol = "volador",
  vola = "volador", volad = "volador", rast = "rastrero", rastre = "rastrero",
  acci = "accion", tot = "total", insec = "insecto", fco = "frasco",
  fspray = "spray", esprai = "spray", kids = "nino", infantil = "nino", baby = "bebe",
  familiar = "family", atomizador = "spray", ato = "spray", fra = "frasco",
  aer = "aerosol", liq = "liquido", past = "pastilla", mosq = "mosquito",
  zanc = "zancudo", multip = "multiproposito", multi = "multiproposito",
  multiusos = "multiproposito", matavoladores = "volador", matarastreros = "rastrero",
  insceticida = "insecticida", insecticidad = "insecticida", insectisida = "insecticida"
)

quitar_plural <- function(tok) {
  ok <- nchar(tok) > 4 & !grepl("[0-9]", tok)
  es_es <- ok & grepl("[lrndz]es$", tok)          # voladores -> volador
  tok[es_es] <- sub("es$", "", tok[es_es])
  es_s <- ok & !es_es & grepl("[aeiou]s$", tok)   # insectos -> insecto
  tok[es_s] <- sub("s$", "", tok[es_s])
  tok
}

# de texto normalizado a tokens: stopwords, abreviaturas y plurales
tokenizar <- function(x, quitar_stop = TRUE, stem = TRUE, protegidas = character(0)) {
  lapply(str_split(x, "\\s+"), function(t) {
    t <- t[nchar(t) > 1 | grepl("[0-9]", t)]
    if (quitar_stop) t <- t[!t %in% stopwords_es]
    ab <- t %in% names(abreviaturas)
    t[ab] <- abreviaturas[t[ab]]
    if (stem) {
      cambiar <- !t %in% protegidas
      t[cambiar] <- quitar_plural(t[cambiar])
      ab <- t %in% names(abreviaturas)
      t[ab] <- abreviaturas[t[ab]]
    }
    t[t != ""]
  })
}

agregar_bigramas <- function(toks) {
  lapply(toks, function(t) {
    if (length(t) < 2) return(t)
    c(t, paste(head(t, -1), tail(t, -1), sep = "_"))
  })
}

## 2. extraccion de atributos ----

# marcas que vienen en el campo marca pero no son marcas
no_marcas <- c("generico", "importado", "perduoutlet", "telecompras colombia",
               "belleza express", "best soul")

# diccionario de marcas sacado del corpus. une las que se escriben distinto
# usando levenshtein relativo <= 0.2 (johnson / johnsons / johnson s)
construir_gazetteer <- function(marcas_campo, umbral = 0.2) {
  m <- normalizar_texto(marcas_campo)
  m <- m[m != "" & !m %in% no_marcas]
  frec <- sort(table(m), decreasing = TRUE)
  formas <- names(frec)
  canon <- formas
  pegadas <- gsub(" ", "", formas)   # se compara sin espacios: "johnson s" = "johnsons"
  for (i in seq_along(formas)) {
    for (j in seq_len(i - 1)) {
      d <- adist(pegadas[i], pegadas[j])[1, 1]
      if (d / max(nchar(pegadas[i]), nchar(pegadas[j])) <= umbral && d <= 2) {
        canon[i] <- canon[j]
        break
      }
    }
  }
  # algunas que salen en los nombres pero no en el campo marca
  extra <- c("off", "stay off", "raid", "baygon", "autan", "nopikex", "bacterion",
             "extermin", "rayol", "repeblanc", "alublock", "johnsons")
  g <- data.frame(forma = c(formas, extra), marca = c(canon, extra))
  g <- g[!duplicated(g$forma), ]
  g$forma_sin_espacio <- gsub(" ", "", g$forma)
  g[order(-nchar(g$forma)), ]
}

buscar_marca <- function(texto_norm, marca_campo_norm, gaz) {
  res <- rep(NA_character_, length(texto_norm))
  for (i in seq_along(texto_norm)) {
    t <- texto_norm[i]
    # 1) marca escrita en el nombre (la mas larga primero)
    hit <- which(str_detect(t, paste0("\\b", gaz$forma, "\\b")))
    if (length(hit) > 0) { res[i] <- gaz$marca[hit[1]]; next }
    # 2) palabra del nombre parecida a una marca (nopikes -> nopikex)
    toks <- unique(str_split_1(t, " "))
    toks <- toks[nchar(toks) >= 5 & !grepl("[0-9]", toks)]
    marcas1 <- gaz[!grepl(" ", gaz$forma) & nchar(gaz$forma) >= 5, ]
    if (length(toks) > 0 && nrow(marcas1) > 0) {
      d <- adist(toks, marcas1$forma)
      if (min(d) <= 1) { res[i] <- marcas1$marca[which(d == min(d), arr.ind = TRUE)[1, 2]]; next }
    }
    # 3) el campo marca del comercio
    mc <- marca_campo_norm[i]
    if (!is.na(mc) && mc != "" && !mc %in% no_marcas) {
      k <- match(mc, gaz$forma)
      res[i] <- if (!is.na(k)) gaz$marca[k] else mc
    }
  }
  res
}

# palabras de variante y de forma del producto. la variante tiene 3 grupos:
# para quien es, la linea del producto y el insecto
variantes_grupos <- list(
  publico = c("adulto", "nino", "bebe", "family"),
  linea = c("amazonic", "extreme", "selvatic", "botanik", "sport", "max", "plus",
            "doble accion", "accion total", "multiproposito", "extra proteccion",
            "secado rapido", "sin olor", "citronela", "eucalipto", "lavanda",
            "45 noche", "mata todo", "matatodo", "verde", "azul"),
  insecto = c("volador", "rastrero", "cucaracha", "hormiga", "pulga", "acaro", "mosca",
              "polilla", "arana", "garrapata")
)
variantes_lista <- unlist(variantes_grupos, use.names = FALSE)

# dos variantes chocan si en algun grupo las dos dicen algo y es distinto
variante_compatible <- function(v1, v2) {
  if (is.na(v1) || is.na(v2)) return(TRUE)
  a <- str_split_1(v1, "\\+"); b <- str_split_1(v2, "\\+")
  for (g in variantes_grupos) {
    ga <- sort(intersect(a, g)); gb <- sort(intersect(b, g))
    if (length(ga) > 0 && length(gb) > 0 && !identical(ga, gb)) return(FALSE)
  }
  TRUE
}
formas_lista <- list(
  repuesto = "repuesto", pastilla = c("pastilla", "tableta"), espiral = "espiral",
  trampa = c("trampa", "cebo"), aparato = c("aparato", "electrico", "difusor", "sonic", "ultrasonido", "ahuyentador"),
  barra = "barra", rollon = "rollon", crema = "crema", gel = "gel", toallita = c("toallita", "panito"),
  spray = c("spray", "aerosol", "liquido", "locion", "atomizador")
)

extraer_variante <- function(tokens_txt) {
  sapply(tokens_txt, function(t) {
    v <- variantes_lista[str_detect(t, paste0("\\b", variantes_lista, "\\b"))]
    v <- sub("matatodo", "mata todo", v)
    if (length(v) == 0) NA_character_ else paste(sort(unique(v)), collapse = "+")
  })
}

extraer_forma <- function(tokens_txt) {
  sapply(tokens_txt, function(t) {
    for (f in names(formas_lista)) {
      if (any(str_detect(t, paste0("\\b", formas_lista[[f]], "\\b")))) return(f)
    }
    NA_character_
  })
}

# contenido total, unidad y numero de unidades del paquete
# regla: el numero con unidad es el total, salvo que diga que es por unidad
# ("c/u", "cada uno", "3und de 200g", o el tamano va antes del conteo "400ml 2und")
extraer_contenido_pack <- function(texto_norm) {
  out <- data.frame(contenido_valor = rep(NA_real_, length(texto_norm)),
                    contenido_unidad = NA_character_, n_unidades = NA_integer_)
  for (i in seq_along(texto_norm)) {
    s <- texto_norm[i]
    tam <- str_locate(s, "\\b(\\d+(?:\\.\\d+)?)(ml|g)\\b")
    cnt <- str_locate(s, "\\b(\\d+)und\\b")
    n <- if (!is.na(cnt[1, 1])) as.integer(str_extract(str_sub(s, cnt[1, 1], cnt[1, 2]), "\\d+")) else NA_integer_
    if (!is.na(n) && (n < 1 || n > 500)) n <- NA_integer_
    if (!is.na(tam[1, 1])) {
      txt_tam <- str_sub(s, tam[1, 1], tam[1, 2])
      v <- as.numeric(str_extract(txt_tam, "\\d+(?:\\.\\d+)?"))
      u <- str_extract(txt_tam, "(ml|g)$")
      por_unidad <- str_detect(s, "\\bc u\\b|\\bcu\\b|cada uno|cada una|\\d+und de \\d") ||
        (!is.na(n) && tam[1, 1] < cnt[1, 1])
      if (!is.na(n) && n > 1 && por_unidad) v <- v * n
      out$contenido_valor[i] <- v
      out$contenido_unidad[i] <- u
      out$n_unidades[i] <- if (is.na(n)) 1L else n
    } else if (!is.na(n) && n > 1) {
      out$contenido_valor[i] <- n
      out$contenido_unidad[i] <- "unidad"
      out$n_unidades[i] <- n
    } else if (!is.na(n)) {
      out$n_unidades[i] <- n   # "1und" sin tamano: no se sabe el contenido
    }
  }
  out
}

# arma el corpus: un documento por anuncio. el titulo es nombre + presentacion
# (en la rebaja el tamano solo esta en la presentacion) y la descripcion va aparte
preparar_corpus <- function(anuncios, gaz = NULL, max_palabras_desc = 50) {
  a <- anuncios
  a$anuncio_id <- paste(a$comercio_id, a$producto_id_comercio, sep = ":")
  a$descripcion <- ifelse(str_detect(a$texto_original, fixed(" | ")),
                          str_replace(a$texto_original, "^.*? \\| ", ""), "")
  pres <- ifelse(is.na(a$presentacion), "", a$presentacion)
  agrega_pres <- normalizar_texto(pres) != normalizar_texto(a$nombre_producto)
  a$titulo <- ifelse(agrega_pres & pres != "", paste(a$nombre_producto, "-", pres), a$nombre_producto)
  a$titulo_norm <- normalizar_texto(a$titulo)
  a$descripcion_norm <- normalizar_texto(a$descripcion)
  if (is.null(gaz)) gaz <- construir_gazetteer(a$marca)
  marcas_tokens <- unique(unlist(str_split(gaz$forma, " ")))
  tt <- tokenizar(a$titulo_norm, protegidas = marcas_tokens)
  td <- tokenizar(a$descripcion_norm, protegidas = marcas_tokens)
  a$tokens_titulo <- sapply(tt, paste, collapse = " ")
  a$tokens_desc <- sapply(td, function(t) paste(head(t, max_palabras_desc), collapse = " "))
  # atributos
  a$marca_ext <- buscar_marca(a$titulo_norm, normalizar_texto(a$marca), gaz)
  cp <- extraer_contenido_pack(a$titulo_norm)
  a$contenido_valor_ext <- cp$contenido_valor
  a$contenido_unidad_ext <- cp$contenido_unidad
  a$n_unidades_ext <- cp$n_unidades
  a$variante_ext <- unname(extraer_variante(a$tokens_titulo))
  a$forma_ext <- unname(extraer_forma(a$tokens_titulo))
  list(anuncios = a, tokens_titulo = tt, tokens_desc = td, gaz = gaz,
       marcas_tokens = marcas_tokens)
}

# el documento del buscador: el titulo pesa doble y de la descripcion
# solo entran las primeras palabras
tokens_busqueda <- function(tt, td, max_palabras_desc = 50) {
  mapply(function(x, y) c(x, x, head(y, max_palabras_desc)), tt, td, SIMPLIFY = FALSE)
}

## 3. correccion de la consulta ----

# corrige palabras que no estan en el vocabulario usando levenshtein.
# no toca numeros, palabras cortas, marcas ni palabras que ya existen
corregir_consulta <- function(tokens, vocab_df, marcas = character(0), validas = character(0)) {
  vocab <- vocab_df$termino
  sapply(tokens, function(t) {
    if (t %in% vocab || t %in% marcas || t %in% validas || grepl("[0-9]", t) || nchar(t) < 4) return(t)
    maxd <- if (nchar(t) <= 6) 1 else 2
    d <- adist(t, vocab)[1, ]
    if (min(d) > maxd) return(t)
    cand <- which(d == min(d))
    vocab[cand[which.max(vocab_df$df[cand])]]   # si empatan, la mas frecuente
  }, USE.NAMES = FALSE)
}

sinonimos <- list(
  zancudo = "mosquito", mosquito = "zancudo", aerosol = "spray", spray = "aerosol",
  veneno = "insecticida", matainsecto = "insecticida", tableta = "pastilla",
  pastilla = "tableta", tab = "tableta", panito = "toallita", toallita = "panito",
  champu = "shampoo", bloqueador = "protector", cucaracha = "rastrero", mata = "insecticida"
)

# consulta -> tokens listos para el indice
procesar_consulta <- function(consulta, indice, corregir = TRUE) {
  norm <- normalizar_texto(consulta)
  tok <- tokenizar(norm, protegidas = indice$marcas_tokens)[[1]]
  original <- tok
  if (corregir && length(tok) > 0) {
    # las palabras del diccionario de sinonimos tambien son validas (champu no es "campo")
    tok <- corregir_consulta(tok, indice$vocab_unigramas, indice$marcas_tokens, names(sinonimos))
  }
  # un numero suelto ("400") se busca como 400ml, 400g o 400und si existen
  extra <- c()
  for (t in tok[grepl("^\\d+(\\.\\d+)?$", tok)]) {
    extra <- c(extra, intersect(paste0(t, c("ml", "g", "und")), indice$vocab$termino))
  }
  sin <- unlist(sinonimos[tok[tok %in% names(sinonimos)]])
  final <- unique(c(agregar_bigramas(list(tok))[[1]], extra, sin))
  list(tokens = final, corregida = paste(tok, collapse = " "),
       cambio = !identical(tok, original), original = paste(original, collapse = " "))
}

## 4. representacion vectorial ----

matriz_conteos <- function(toks, vocab) {
  i <- rep(seq_along(toks), lengths(toks))
  j <- match(unlist(toks), vocab)
  ok <- !is.na(j)
  sparseMatrix(i = i[ok], j = j[ok], x = 1, dims = c(length(toks), length(vocab)),
               dimnames = list(NULL, vocab))
}

normalizar_filas <- function(M) {
  nr <- sqrt(rowSums(M^2))
  nr[nr == 0] <- 1
  Diagonal(x = 1 / nr) %*% M
}

# indice del buscador: tf-idf (con coseno) y bm25 sobre los mismos tokens
construir_indice <- function(toks, k1 = 1.2, b = 0.75, min_df_bigrama = 2) {
  toks <- agregar_bigramas(toks)
  df_t <- table(unlist(lapply(toks, unique)))
  es_bi <- grepl("_", names(df_t))
  vocab <- names(df_t)[!es_bi | df_t >= min_df_bigrama]   # bigramas que salen una vez no sirven
  C <- matriz_conteos(toks, vocab)
  N <- nrow(C)
  df <- colSums(C > 0)
  # tf-idf: tf sublineal y filas normalizadas
  idf <- log((N + 1) / (df + 1)) + 1
  TF <- C
  TF@x <- 1 + log(TF@x)
  M_tfidf <- normalizar_filas(TF %*% Diagonal(x = idf))
  colnames(M_tfidf) <- vocab
  # bm25
  dl <- rowSums(C)
  avgdl <- mean(dl)
  idf_bm25 <- log(1 + (N - df + 0.5) / (df + 0.5))
  B <- as(C, "TsparseMatrix")
  B@x <- B@x * (k1 + 1) / (B@x + k1 * (1 - b + b * dl[B@i + 1] / avgdl))
  M_bm25 <- as(B, "CsparseMatrix") %*% Diagonal(x = idf_bm25)
  colnames(M_bm25) <- vocab
  list(vocab = data.frame(termino = vocab, df = as.numeric(df)), idf = idf,
       M_tfidf = M_tfidf, M_bm25 = M_bm25, conteos = C,
       params = list(k1 = k1, b = b, min_df_bigrama = min_df_bigrama))
}

# tercera estrategia: tf-idf de 3-gramas de caracteres (no necesita corrector)
construir_indice_caracteres <- function(toks, n = 3) {
  ch <- ngramas_caracteres(toks, n)
  voc <- sort(unique(unlist(ch)))
  C <- matriz_conteos(ch, voc)
  df <- colSums(C > 0)
  idf <- log((nrow(C) + 1) / (df + 1)) + 1
  C@x <- 1 + log(C@x)
  M <- normalizar_filas(C %*% Diagonal(x = idf))
  colnames(M) <- voc
  list(vocab = voc, idf = idf, M = M)
}

# ranking. devuelve posicion, fila del anuncio y puntaje
rankear <- function(tokens, indice, estrategia = c("tfidf", "bm25", "caracteres"), n = 10, min_puntaje = 0) {
  estrategia <- match.arg(estrategia)
  if (estrategia == "caracteres") {
    ic <- indice$caracteres
    q <- table(ngramas_caracteres(list(tokens))[[1]])
    q <- q[names(q) %in% ic$vocab]
    if (length(q) == 0) return(data.frame(posicion = integer(0), fila = integer(0), puntaje = numeric(0)))
    j <- match(names(q), ic$vocab)
    w <- (1 + log(as.numeric(q))) * ic$idf[j]
    s <- as.numeric(ic$M[, j, drop = FALSE] %*% (w / sqrt(sum(w^2))))
    orden <- order(-s)
    orden <- head(orden[s[orden] > min_puntaje], n)
    return(data.frame(posicion = seq_along(orden), fila = orden, puntaje = round(s[orden], 4)))
  }
  vocab <- indice$vocab$termino
  q <- table(tokens[tokens %in% vocab])
  if (length(q) == 0) return(data.frame(posicion = integer(0), fila = integer(0), puntaje = numeric(0)))
  j <- match(names(q), vocab)
  if (estrategia == "tfidf") {
    w <- (1 + log(as.numeric(q))) * indice$idf[j]
    w <- w / sqrt(sum(w^2))
    s <- as.numeric(indice$M_tfidf[, j, drop = FALSE] %*% w)
  } else {
    s <- as.numeric(indice$M_bm25[, j, drop = FALSE] %*% as.numeric(q))
  }
  orden <- order(-s)
  orden <- orden[s[orden] > min_puntaje]
  orden <- head(orden, n)
  data.frame(posicion = seq_along(orden), fila = orden, puntaje = round(s[orden], 4))
}

# lo que llama la app: consulta en texto -> tabla con los anuncios
# permitidos: ids de anuncios que dejan pasar los filtros de la app (NULL = todos)
buscar <- function(consulta, obj, estrategia = "bm25", n = 10, corregir = TRUE, permitidos = NULL) {
  if (is.null(consulta) || str_squish(consulta) == "") {
    return(list(resultados = NULL, mensaje = "Escriba lo que busca."))
  }
  pc <- procesar_consulta(consulta, obj, corregir = corregir)
  min_p <- switch(estrategia, tfidf = obj$min_coseno, bm25 = 0, caracteres = obj$min_coseno_caracteres)
  # la de caracteres usa la consulta sin corregir: la idea es ver si aguanta errores sola
  toks <- if (estrategia == "caracteres") str_split_1(pc$original, " ") else pc$tokens
  r <- rankear(toks, obj, estrategia, n = nrow(obj$anuncios), min_puntaje = min_p)
  if (!is.null(permitidos)) r <- r[obj$anuncios$anuncio_id[r$fila] %in% permitidos, ]
  r <- head(r, n)
  r$posicion <- seq_len(nrow(r))
  msj <- if (nrow(r) == 0) "Ningun anuncio de la categoria es relevante para esa consulta." else NULL
  res <- cbind(r[, c("posicion", "puntaje")], obj$anuncios[r$fila, , drop = FALSE])
  list(resultados = res, mensaje = msj, consulta = pc)
}

## 5. emparejamiento entre comercios ----

contenido_compatible <- function(v1, u1, v2, u2, tol = 0.03) {
  if (is.na(v1) || is.na(v2)) return(TRUE)        # si no se sabe el tamano no se descarta
  if (u1 != u2 && !(u1 %in% c("ml", "g") && u2 %in% c("ml", "g"))) return(FALSE)
  abs(v1 - v2) / max(v1, v2) <= tol               # ml y g se dejan pasar (cremas y barras)
}

reglas_ok <- function(a, b) {
  if (is.na(a$marca) || is.na(b$marca) || a$marca != b$marca) return(FALSE)
  if (!contenido_compatible(a$contenido_valor, a$contenido_unidad, b$contenido_valor, b$contenido_unidad)) return(FALSE)
  if (!is.na(a$n_unidades) && !is.na(b$n_unidades) && a$n_unidades != b$n_unidades) return(FALSE)
  if (!variante_compatible(a$variante, b$variante)) return(FALSE)
  if (!is.na(a$forma) && !is.na(b$forma) && a$forma != b$forma) return(FALSE)
  TRUE
}

# n-gramas de caracteres de cada palabra (con espacio al inicio y al final)
ngramas_caracteres <- function(toks, n = 3) {
  lapply(toks, function(t) {
    s <- paste0(" ", t, " ")
    unlist(lapply(s, function(w) if (nchar(w) <= n) w else substring(w, 1:(nchar(w) - n + 1), n:nchar(w))))
  })
}

# similitud coseno entre titulos de todos contra todos. con "caracteres" usa
# tf-idf de 3-gramas de caracteres (aguanta "x120ml", "fspray", "nopikes")
similitud_titulos <- function(toks_titulo, tipo = "caracteres") {
  if (tipo == "palabras") {
    M <- construir_indice(toks_titulo, min_df_bigrama = 1)$M_tfidf
  } else {
    ch <- ngramas_caracteres(toks_titulo)
    voc <- sort(unique(unlist(ch)))
    C <- matriz_conteos(ch, voc)
    df <- colSums(C > 0)
    C@x <- 1 + log(C@x)
    M <- normalizar_filas(C %*% Diagonal(x = log((nrow(C) + 1) / (df + 1)) + 1))
  }
  as.matrix(tcrossprod(M))   # anuncios x anuncios (356 x 356), es pequena
}

# para cada anuncio y cada otro comercio se propone el mas parecido que cumpla
# las reglas; solo se queda el par si la eleccion es mutua y pasa el umbral
emparejar <- function(attr, S, umbral = 0.5, usar_reglas = TRUE) {
  n <- nrow(attr)
  ok <- matrix(TRUE, n, n)
  if (usar_reglas) {
    for (i in 1:n) for (j in 1:n) {
      if (j > i && attr$comercio_id[i] != attr$comercio_id[j]) {
        ok[i, j] <- ok[j, i] <- reglas_ok(attr[i, ], attr[j, ])
      }
    }
  }
  S2 <- S
  S2[!ok] <- -1
  S2[outer(attr$comercio_id, attr$comercio_id, "==")] <- -1
  comercios <- unique(attr$comercio_id)
  pares <- list()
  for (i in 1:n) {
    for (cm in setdiff(comercios, attr$comercio_id[i])) {
      js <- which(attr$comercio_id == cm)
      j <- js[which.max(S2[i, js])]
      if (S2[i, j] < umbral || S2[i, j] < 0) next
      # eleccion mutua: i tambien es el mejor de j en el comercio de i
      is_ <- which(attr$comercio_id == attr$comercio_id[i])
      if (is_[which.max(S2[j, is_])] != i) next
      if (i < j) pares[[length(pares) + 1]] <- data.frame(a = i, b = j, puntaje = S[i, j])
    }
  }
  if (length(pares) == 0) return(data.frame(a = integer(0), b = integer(0), puntaje = numeric(0)))
  p <- do.call(rbind, pares)
  p[!duplicated(p[, c("a", "b")]), ]
}

# precision, recall y f1 contra los pares de referencia (claves "id1|id2" ordenadas)
clave_par <- function(x, y) ifelse(x < y, paste(x, y, sep = "|"), paste(y, x, sep = "|"))

evaluar_pares <- function(propuestos, referencia) {
  tp <- length(intersect(propuestos, referencia))
  p <- if (length(propuestos) > 0) tp / length(propuestos) else NA
  r <- tp / length(referencia)
  f1 <- if (!is.na(p) && (p + r) > 0) 2 * p * r / (p + r) else 0
  data.frame(propuestos = length(propuestos), aciertos = tp, precision = p, recall = r, f1 = f1)
}

# grupos de anuncios que son el mismo producto (componentes conexas de los pares)
grupos_de_pares <- function(ids, pares_a, pares_b) {
  g <- setNames(seq_along(ids), ids)
  for (k in seq_along(pares_a)) {
    ga <- g[pares_a[k]]; gb <- g[pares_b[k]]
    if (ga != gb) g[g == gb] <- ga
  }
  g
}

## 6. temas (nmf) ----

# para los temas se quitan numeros, marcas y palabras de empaque: la idea es
# agrupar por tipo de producto y no por marca o tamano
tokens_temas <- function(toks, marcas_tokens) {
  fuera <- c(marcas_tokens, "frasco", "display", "caja", "tubo", "oferta", "prom")
  lapply(toks, function(t) t[!grepl("[0-9]", t) & !t %in% fuera])
}

# matriz tf-idf (filas normalizadas) con un vocabulario y un idf fijos
matriz_temas <- function(toks, vocab, idf) {
  C <- matriz_conteos(agregar_bigramas(toks), vocab)
  C@x <- 1 + log(C@x)
  normalizar_filas(C %*% Diagonal(x = idf))
}

# nmf con actualizaciones multiplicativas (lee y seung). X es dispersa y
# solo W (anuncios x k) y H (k x terminos) son densas, que son pequenas
nmf_simple <- function(X, k, iter = 400, semilla = 2016325, H = NULL) {
  set.seed(semilla)
  W <- matrix(runif(nrow(X) * k), nrow(X), k)
  fijo <- !is.null(H)
  if (!fijo) H <- matrix(runif(k * ncol(X)), k, ncol(X))
  for (it in 1:iter) {
    if (!fijo) H <- H * as.matrix(crossprod(W, X)) / (crossprod(W) %*% H + 1e-9)
    W <- W * as.matrix(X %*% t(H)) / (W %*% tcrossprod(H) + 1e-9)
  }
  list(W = W, H = H)
}

ajustar_temas <- function(toks, k, semilla = 2016325) {
  bi <- agregar_bigramas(toks)
  df <- table(unlist(lapply(bi, unique)))
  vocab <- names(df)[df >= 2]   # terminos de un solo anuncio no ayudan a agrupar
  idf <- log((length(toks) + 1) / (as.numeric(df[vocab]) + 1)) + 1
  X <- matriz_temas(toks, vocab, idf)
  r <- nmf_simple(X, k, semilla = semilla)
  list(vocab = vocab, idf = idf, H = r$H, X = X)
}

# terminos mas representativos de cada tema: los de mayor peso en H
terminos_tema <- function(modelo, n = 8) {
  apply(modelo$H, 1, function(h) paste(modelo$vocab[order(-h)][1:n], collapse = ", "))
}

# cada anuncio va al tema con mayor peso. con H fija sirve tambien para
# anuncios nuevos sin volver a ajustar el modelo
asignar_temas <- function(modelo, toks) {
  X <- matriz_temas(toks, modelo$vocab, modelo$idf)
  W <- nmf_simple(X, nrow(modelo$H), iter = 200, H = modelo$H)$W
  tema <- max.col(W, ties.method = "first")
  tema[rowSums(W) < 1e-6] <- NA   # anuncios sin palabras del vocabulario
  list(tema = tema, W = W)
}

# alternativa que probe: lsa (svd truncada) + kmeans. queda para comparar en el informe
ajustar_temas_lsa <- function(toks, k, dims = 20, semilla = 2016325) {
  m <- ajustar_temas(toks, 2, semilla)
  set.seed(semilla)
  sv <- irlba::irlba(m$X, nv = dims)
  Z <- sv$u %*% diag(sv$d)
  Z <- Z / pmax(sqrt(rowSums(Z^2)), 1e-9)
  set.seed(semilla)
  km <- kmeans(Z, centers = k, nstart = 30, iter.max = 100)
  list(cluster = km$cluster, Z = Z)
}
