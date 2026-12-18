limpiar_html_texto <- function(textos) {
  vapply(textos, function(texto) {
    if (is.na(texto) || !nzchar(texto)) return("")
    if (grepl("<[[:alpha:]/][^>]*>|&[[:alpha:]]+;", texto)) {
      texto <- tryCatch(
        xml2::xml_text(xml2::read_html(paste0("<html><body>", texto, "</body></html>"))),
        error = function(e) gsub("<[^>]+>", " ", texto)
      )
    }
    trimws(gsub("[[:space:]]+", " ", texto))
  }, character(1), USE.NAMES = FALSE)
}

texto_basico <- function(textos) {
  textos <- limpiar_html_texto(textos)
  textos <- stringi::stri_trans_nfkc(textos)
  textos <- tolower(stringi::stri_trans_general(textos, "Latin-ASCII"))
  textos <- gsub("(?<=\\d)\\.(?=\\d{3}(\\D|$))", "", textos, perl = TRUE)
  textos <- gsub("(?<=\\d),(?=\\d)", ".", textos, perl = TRUE)
  textos <- gsub("([[:alpha:]])([0-9])", "\\1 \\2", textos, perl = TRUE)
  textos <- gsub("([0-9])([[:alpha:]])", "\\1 \\2", textos, perl = TRUE)
  textos <- gsub("[^a-z0-9.]+", " ", textos, perl = TRUE)
  textos <- gsub("(?<![0-9])\\.|\\.(?![0-9])", " ", textos, perl = TRUE)
  trimws(gsub("[[:space:]]+", " ", textos))
}

normalizar_texto <- function(textos) {
  textos <- texto_basico(textos)
  textos <- gsub("\\b(mililitros?|mls?)\\b", "ml", textos, perl = TRUE)
  textos <- gsub("\\b(gramos?|grs?|gr)\\b", "g", textos, perl = TRUE)
  textos <- gsub("\\b(litros?)\\b", "l", textos, perl = TRUE)
  textos <- gsub("\\b(unidades?|unds?|uds?|unids?|sobres?|piezas?)\\b", "unidad", textos, perl = TRUE)
  trimws(gsub("[[:space:]]+", " ", textos))
}

tokenizar_texto <- function(textos) {
  lapply(textos, function(texto) {
    if (is.na(texto) || !nzchar(trimws(texto))) return(character(0))
    strsplit(trimws(texto), "[[:space:]]+", perl = TRUE)[[1]]
  })
}

contar_vocabulario <- function(textos) {
  tokens <- unlist(tokenizar_texto(textos), use.names = FALSE)
  length(unique(tokens))
}

tokenizar_caracteres <- function(textos, ngram = 3L) {
  lapply(textos, function(texto) {
    texto <- trimws(gsub("[[:space:]]+", " ", texto))
    if (is.na(texto) || nchar(texto) < ngram) return(character(0))
    inicio <- seq_len(nchar(texto) - ngram + 1L)
    substring(texto, inicio, inicio + ngram - 1L)
  })
}

crear_indice_tfidf <- function(textos, metodo = c("palabras", "caracteres"), ngram = 3L) {
  metodo <- match.arg(metodo)
  tokens <- if (metodo == "palabras") tokenizar_texto(textos) else tokenizar_caracteres(textos, ngram)
  vocabulario <- sort(unique(unlist(tokens, use.names = FALSE)))
  if (!length(vocabulario)) stop("Los textos no tienen términos para indexar")

  filas <- rep(seq_along(tokens), lengths(tokens))
  columnas <- match(unlist(tokens, use.names = FALSE), vocabulario)
  matriz <- Matrix::sparseMatrix(
    i = as.integer(filas), j = as.integer(columnas), x = rep(1, length(columnas)),
    dims = c(length(tokens), length(vocabulario))
  )
  frecuencia_documental <- as.numeric(Matrix::colSums(matriz > 0))
  idf <- log((1 + nrow(matriz)) / (1 + frecuencia_documental)) + 1
  matriz@x <- 1 + log(matriz@x)
  matriz <- matriz %*% Matrix::Diagonal(x = idf)
  norma <- sqrt(as.numeric(Matrix::rowSums(matriz ^ 2)))
  matriz <- Matrix::Diagonal(x = 1 / pmax(norma, 1e-12)) %*% matriz

  list(matriz = as(matriz, "dgCMatrix"), vocabulario = vocabulario, idf = idf,
       metodo = metodo, ngram = ngram)
}

puntaje_tfidf <- function(indice, consulta) {
  consulta <- normalizar_texto(consulta)[1]
  tokens <- if (indice$metodo == "palabras") {
    tokenizar_texto(consulta)[[1]]
  } else {
    tokenizar_caracteres(consulta, indice$ngram)[[1]]
  }
  conteos <- table(tokens)
  columnas <- match(names(conteos), indice$vocabulario)
  valido <- !is.na(columnas)
  if (!any(valido)) return(rep(0, nrow(indice$matriz)))

  indice_q <- columnas[valido]
  valor <- (1 + log(as.numeric(conteos)[valido])) * indice$idf[indice_q]
  consulta_vector <- Matrix::sparseMatrix(
    i = as.integer(indice_q), j = rep(1L, length(indice_q)), x = valor,
    dims = c(length(indice$vocabulario), 1L)
  )
  consulta_vector <- consulta_vector / sqrt(sum(consulta_vector@x ^ 2))
  as.numeric(indice$matriz %*% consulta_vector)
}

buscar_tfidf <- function(modelo, consulta, metodo = c("palabras", "caracteres"), n = 10L) {
  metodo <- match.arg(metodo)
  if (!is.character(consulta) || length(consulta) != 1L || is.na(consulta) ||
      !nzchar(trimws(consulta)) || nchar(consulta) > 160L) {
    stop("Escribe una consulta de entre 1 y 160 caracteres")
  }
  n <- as.integer(n)
  if (is.na(n) || n < 1L || n > 100L) stop("n debe estar entre 1 y 100")

  puntajes <- puntaje_tfidf(modelo[[metodo]], consulta)
  posiciones <- which(puntajes > 0)
  posiciones <- posiciones[order(-puntajes[posiciones], modelo$corpus$comercio[posiciones],
                                 modelo$corpus$nombre_original[posiciones])]
  posiciones <- head(posiciones, n)

  resultado <- modelo$corpus[posiciones, , drop = FALSE]
  resultado$posicion <- seq_along(posiciones)
  resultado$puntaje <- round(puntajes[posiciones], 4)
  columnas <- c("posicion", "puntaje", "comercio", "nombre_original", "marca_original",
                "ultimo_precio", "ultima_fecha", "contenido_total", "unidad_normalizada",
                "precio_unitario", "url", "sku")
  resultado[, intersect(columnas, names(resultado)), drop = FALSE]
}

crear_diccionario_marcas <- function(marcas) {
  base <- unique(normalizar_texto(marcas))
  base <- base[nzchar(base)]
  observadas <- c("scanmed", "comerlife test", "ludika", "indiker", "unitest",
                 "unique", "uniq", "trojan", "cosmonova", "profamilia")
  sort(unique(c(base, observadas)))
}

extraer_marca_texto <- function(nombre, diccionario) {
  texto <- normalizar_texto(nombre)[1]
  nombres <- diccionario[order(nchar(diccionario), decreasing = TRUE)]
  for (marca in nombres) {
    patron <- paste0("(?<![a-z0-9])", gsub(" ", "\\\\s+", marca), "(?![a-z0-9])")
    if (grepl(patron, texto, perl = TRUE)) {
      if (marca == "unique") return("uniq")
      return(marca)
    }
  }
  palabras <- unique(tokenizar_texto(texto)[[1]])
  palabras <- palabras[nchar(palabras) >= 6 & !grepl("[0-9]", palabras)]
  simples <- nombres[!grepl(" ", nombres) & nchar(nombres) >= 6]
  if (!length(palabras) || !length(simples)) return(NA_character_)
  distancias <- adist(palabras, simples)
  i <- which(distancias <= 1L, arr.ind = TRUE)
  if (nrow(i) == 1L) return(simples[i[1, 2]])
  NA_character_
}

primera_coincidencia <- function(texto, patron) {
  x <- regmatches(texto, regexec(patron, texto, perl = TRUE))[[1]]
  if (length(x)) x[-1] else character(0)
}

extraer_presentacion_t4 <- function(nombre) {
  texto <- normalizar_texto(nombre)[1]
  cantidad <- NA_real_
  tamano <- NA_real_
  unidad <- NA_character_
  fuente <- "no_observada"

  especial <- primera_coincidencia(texto, "\\bpague\\s+([0-9]+)\\s+lleve\\s+([0-9]+)")
  if (length(especial)) {
    cantidad <- as.numeric(especial[2])
    fuente <- "pague_lleve"
  }

  medidas <- gregexpr("\\b[0-9]+(?:\\.[0-9]+)?\\s*(?:ml|mg|kg|g|l)\\b", texto, perl = TRUE)
  valores <- regmatches(texto, medidas)[[1]]
  if (length(valores)) {
    ultimo <- tail(valores, 1)
    dato <- primera_coincidencia(ultimo, "([0-9]+(?:\\.[0-9]+)?)\\s*(ml|mg|kg|g|l)")
    tamano <- as.numeric(dato[1])
    unidad <- dato[2]
    if (unidad == "l") {tamano <- tamano * 1000; unidad <- "ml"}
    if (unidad == "kg") {tamano <- tamano * 1000; unidad <- "g"}
    if (unidad == "mg") {tamano <- tamano / 1000; unidad <- "g"}
  }

  patrones <- c(
    "\\b(?:pack|paquete|caja|blister|bli|estuche)\\s+(?:de|con|por)?\\s*x?\\s*([0-9]+)\\s*(?:unidad|condones?|preservativos?|sobres?)?\\b",
    "\\bx\\s*([0-9]+)\\b(?!\\s*(?:ml|mg|kg|g|l)\\b)",
    "\\b([0-9]+)\\s*(?:unidad|condones?|preservativos?|sobres?|tubos?)\\b",
    "\\b([0-9]+)\\s+unidad\\s+de\\s+[0-9]+"
  )
  if (is.na(cantidad)) {
    for (patron in patrones) {
      capt <- primera_coincidencia(texto, patron)
      if (length(capt)) {
        cantidad <- as.numeric(capt[1])
        fuente <- "explicita"
        break
      }
    }
  }
  if (is.na(cantidad) && !is.na(tamano)) {
    cantidad <- 1
    fuente <- "unidad_individual_inferida"
  }
  if (is.na(unidad) && !is.na(cantidad)) {
    tamano <- 1
    unidad <- "unidad"
  }
  total <- if (is.finite(tamano) && is.finite(cantidad)) tamano * cantidad else NA_real_
  list(unidades_paquete = cantidad, tamano_por_unidad = tamano,
       unidad = unidad, contenido_total = total, origen_cantidad = fuente)
}

extraer_variante_t4 <- function(nombre) {
  texto <- normalizar_texto(nombre)[1]
  variantes <- c(
    "placer prolongado" = "placer prolongado", "extra seguro" = "extra seguro",
    "real feel" = "real feel", "maximo placer" = "maximo placer",
    "long action" = "long action", "mutual sensation" = "mutual sensation",
    "real sensation" = "real sensation", "real sentation" = "real sensation",
    "triple pleasure" = "triple pleasure", "triple placer" = "triple pleasure",
    "punto g" = "punto g", "g sensation" = "g sensation",
    "hot sensation" = "hot sensation", "ultra estimulante" = "ultra estimulante",
    "ultra sensible" = "ultrasensible", "ultrasensible" = "ultrasensible",
    "sin lubricar" = "sin lubricar", "sin lubricante" = "sin lubricar",
    "normal lubricado" = "normal lubricado", "lubricado" = "lubricado",
    "invisible" = "invisible", "invisble" = "invisible",
    "clasico" = "clasico", "classic" = "clasico",
    "retardante" = "retardante", "resistente" = "resistente",
    "sensitivo" = "sensitivo", "sabores" = "sabores",
    "cereza" = "cereza", "fresa" = "fresa", "frambuesa" = "frambuesa",
    "natural" = "natural", "cosquillas" = "cosquillas", "neutro" = "neutro"
  )
  for (i in order(nchar(names(variantes)), decreasing = TRUE)) {
    patron <- paste0("\\b", gsub(" ", "\\\\s+", names(variantes)[i]), "\\b")
    if (grepl(patron, texto, perl = TRUE)) return(unname(variantes[i]))
  }
  NA_character_
}

extraer_atributos_t4 <- function(nombres, diccionario) {
  datos <- lapply(nombres, function(nombre) {
    p <- extraer_presentacion_t4(nombre)
    data.frame(marca_extraida = extraer_marca_texto(nombre, diccionario),
               variante_extraida = extraer_variante_t4(nombre),
               unidades_paquete = p$unidades_paquete,
               tamano_por_unidad = p$tamano_por_unidad,
               unidad_extraida = p$unidad,
               contenido_total_extraido = p$contenido_total,
               origen_cantidad = p$origen_cantidad)
  })
  do.call(rbind, datos)
}


tipo_producto_t4 <- function(nombre) {
  texto <- normalizar_texto(nombre)[1]
  if (grepl("\\b(condon|condones|preservativo|preservativos)\\b", texto)) return("preservativo")
  if (grepl("\\b(ovulacion)\\b", texto)) return("ovulacion")
  if (grepl("\\b(embarazo|test emb)\\b", texto)) return("embarazo")
  if (grepl("\\b(lubricante|gel intimo)\\b", texto)) return("lubricante")
  NA_character_
}

compatibles_t4 <- function(a, b) {
  campos <- c("marca_extraida", "unidades_paquete", "unidad_extraida",
              "contenido_total_extraido", "tipo_t4")
  for (campo in campos) {
    x <- a[[campo]]
    y <- b[[campo]]
    if (length(x) != 1L || length(y) != 1L || is.na(x) || is.na(y)) return(FALSE)
    if (campo == "contenido_total_extraido") {
      if (abs(x - y) > 1e-6) return(FALSE)
    } else if (!identical(as.character(x), as.character(y))) {
      return(FALSE)
    }
  }
  v1 <- a[["variante_extraida"]]
  v2 <- b[["variante_extraida"]]
  if (is.na(v1) != is.na(v2)) return(FALSE)
  if (!is.na(v1) && !identical(as.character(v1), as.character(v2))) return(FALSE)
  TRUE
}

similitud_pares_t4 <- function(modelo, i, j, metodo = c("palabras", "caracteres")) {
  metodo <- match.arg(metodo)
  matriz <- modelo[[metodo]]$matriz
  if (!length(i)) return(numeric(0))
  as.numeric(Matrix::rowSums(matriz[i, , drop = FALSE] * matriz[j, , drop = FALSE]))
}

crear_pares_t4 <- function(modelo, atributos, umbral = 0.35) {
  corpus <- modelo$corpus
  claves_corpus <- paste(corpus$comercio, corpus$sku, sep = "|")
  claves_atributos <- paste(atributos$comercio, atributos$sku, sep = "|")
  if (anyDuplicated(claves_corpus) || anyDuplicated(claves_atributos)) {
    stop("Se encontraron anuncios duplicados")
  }
  orden <- match(claves_corpus, claves_atributos)
  if (anyNA(orden)) stop("No coinciden los anuncios del buscador y sus atributos")
  atributos <- atributos[orden, , drop = FALSE]
  atributos$tipo_t4 <- vapply(corpus$nombre_original, tipo_producto_t4, character(1))

  pares <- t(utils::combn(seq_len(nrow(corpus)), 2L))
  pares <- pares[corpus$comercio[pares[, 1]] != corpus$comercio[pares[, 2]], , drop = FALSE]
  compatibles <- vapply(seq_len(nrow(pares)), function(k) {
    i <- pares[k, 1]; j <- pares[k, 2]
    compatibles_t4(as.list(atributos[i, , drop = FALSE]),
                   as.list(atributos[j, , drop = FALSE]))
  }, logical(1))
  pares <- pares[compatibles, , drop = FALSE]
  if (!nrow(pares)) return(data.frame())

  p <- similitud_pares_t4(modelo, pares[, 1], pares[, 2], "palabras")
  c <- similitud_pares_t4(modelo, pares[, 1], pares[, 2], "caracteres")
  puntaje <- 0.45 * p + 0.55 * c
  conservar <- which(puntaje >= umbral)
  if (!length(conservar)) return(data.frame())
  i <- pares[conservar, 1]; j <- pares[conservar, 2]
  salida <- data.frame(
    comercio_a = corpus$comercio[i], sku_a = as.character(corpus$sku[i]),
    nombre_a = corpus$nombre_original[i],
    comercio_b = corpus$comercio[j], sku_b = as.character(corpus$sku[j]),
    nombre_b = corpus$nombre_original[j],
    marca = atributos$marca_extraida[i],
    variante = atributos$variante_extraida[i],
    unidades_paquete = atributos$unidades_paquete[i],
    contenido_total = atributos$contenido_total_extraido[i],
    unidad = atributos$unidad_extraida[i],
    puntaje_palabras = round(p[conservar], 4),
    puntaje_caracteres = round(c[conservar], 4),
    puntaje = round(puntaje[conservar], 4),
    metodo = "TF-IDF palabras+caracteres y atributos",
    estado = "propuesta", stringsAsFactors = FALSE
  )
  salida[order(-salida$puntaje, salida$comercio_a, salida$sku_a), , drop = FALSE]
}


# Correccion conservadora de consultas con el vocabulario del corpus.
corregir_consulta_t4 <- function(consulta, corpus) {
  original <- normalizar_texto(consulta)[1]
  if (!nzchar(original)) return(original)
  todos <- unlist(tokenizar_texto(corpus$texto_normalizado), use.names = FALSE)
  frecuentes <- sort(table(todos), decreasing = TRUE)
  vocab <- names(frecuentes)
  marcas <- unique(unlist(tokenizar_texto(normalizar_texto(corpus$marca_original)), use.names = FALSE))
  palabras <- tokenizar_texto(original)[[1]]
  corregidas <- vapply(palabras, function(p) {
    if (nchar(p) < 5L || grepl("[0-9]", p) || p %in% vocab || p %in% marcas) return(p)
    candidatas <- vocab[nchar(vocab) >= 5L & abs(nchar(vocab) - nchar(p)) <= 2L]
    if (!length(candidatas)) return(p)
    distancias <- as.numeric(utils::adist(p, candidatas)[1, ])
    limite <- if (nchar(p) >= 7L) 2L else 1L
    elegibles <- which(distancias <= limite & as.numeric(frecuentes[candidatas]) >= 2L)
    if (!length(elegibles)) return(p)
    mejor_dist <- min(distancias[elegibles])
    mejores <- elegibles[distancias[elegibles] == mejor_dist]
    if (length(mejores) != 1L) return(p)
    candidatas[mejores]
  }, character(1))
  paste(corregidas, collapse = " ")
}
