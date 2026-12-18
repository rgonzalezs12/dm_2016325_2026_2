# Funciones de minería de texto del Taller 4.
# La base conserva los textos originales; este módulo solo crea versiones derivadas.

if (!requireNamespace("DBI", quietly = TRUE) ||
    !requireNamespace("RSQLite", quietly = TRUE) ||
    !requireNamespace("Matrix", quietly = TRUE)) {
  stop("Se requieren DBI, RSQLite y Matrix para ejecutar texto.R.")
}

# Marcas comerciales frecuentes en la categoría (gazetteer). No incluye laboratorios
# genéricos del sitio cuando el nombre ya trae la marca del producto.
MARCAS_GAZETTEER <- c(
  "centrum", "procaps", "genfar", "cebion", "vitacerebrina", "aquasol", "ecar",
  "tarrito rojo", "kola", "ensure", "pediasure", "enfamil", "similac", "glucerna",
  "benet", "naturelab", "vitahelp", "neurobion", "redoxon", "caltrate", "osteocare",
  "ferrous", "sangobion", "hidrasec", "smecta", "enterogermina", "lactobacillus",
  "omron", "ensure", "pedialyte", "gatorade", "isostar", "gummi", "gumivit",
  "lemovit", "vical", "ener c", "coboral", "milivit", "resunday", "allegra",
  "pantene", "head shoulders", "sedal", "elvive", "nivea", "colgate", "loreal"
)

SINONIMOS_CONSULTA <- list(
  champu = c("shampoo", "shampoo"),
  shampoo = c("champu"),
  "vit" = c("vitamina", "vitaminas"),
  vitamina = c("vitaminas", "vit"),
  vitaminas = c("vitamina", "vit"),
  tab = c("tableta", "tabletas", "tabl"),
  tabletas = c("tableta", "tab", "tabl"),
  tableta = c("tabletas", "tab", "tabl"),
  caps = c("capsula", "capsulas", "cap"),
  capsula = c("capsulas", "caps", "cap"),
  bloqueador = c("protector", "solar"),
  protector = c("bloqueador", "solar"),
  "acido" = c("acido"),
  folico = c("folico")
)

STOPWORDS_SEGURAS <- c(
  "de", "del", "la", "el", "los", "las", "un", "una", "y", "o", "en", "con",
  "para", "por", "al", "a", "x", "frasco", "caja", "tarro"
)

normalizar_texto <- function(x) {
  x <- ifelse(is.na(x), "", as.character(x))
  x <- gsub("<[^>]+>", " ", x)
  x <- iconv(x, from = "", to = "ASCII//TRANSLIT", sub = "")
  x <- tolower(x)
  x <- gsub("[^a-z0-9]+", " ", x)
  trimws(gsub("\\s+", " ", x))
}

tokens_texto <- function(x, quitar_stop = FALSE) {
  x <- normalizar_texto(x)
  if (!nzchar(x)) return(character())
  toks <- unlist(strsplit(x, " ", fixed = TRUE), use.names = FALSE)
  if (quitar_stop) toks <- setdiff(toks, STOPWORDS_SEGURAS)
  toks
}

distancia_edicion <- function(a, b) {
  a <- strsplit(normalizar_texto(a), "", fixed = TRUE)[[1]]
  b <- strsplit(normalizar_texto(b), "", fixed = TRUE)[[1]]
  if (!length(a)) return(length(b))
  if (!length(b)) return(length(a))
  anterior <- 0:length(b)
  for (i in seq_along(a)) {
    actual <- c(i, numeric(length(b)))
    for (j in seq_along(b)) {
      actual[j + 1] <- min(
        actual[j] + 1, anterior[j + 1] + 1,
        anterior[j] + (a[[i]] != b[[j]])
      )
    }
    anterior <- actual
  }
  anterior[[length(anterior)]]
}

normalizar_unidad <- function(u) {
  u <- normalizar_texto(u)
  if (!nzchar(u)) return(NA_character_)
  if (u %in% c("l", "litro", "litros")) return("ml")
  if (u %in% c("kg", "kilogramo", "kilogramos")) return("g")
  if (u %in% c("gr", "gramos", "gramo")) return("g")
  if (grepl("tableta|tabl|caps|cap|unidad|und|ui|u i", u)) return("unidad")
  if (u %in% c("ml", "g")) return(u)
  u
}

es_laboratorio <- function(marca) {
  m <- normalizar_texto(marca)
  grepl("\\blabs?\\b|laboratory|laboratorios|glaxo|procter|siegl?fried|finlay|health care|consumer", m)
}

TOKENS_NO_MARCA <- c(
  "vitamina", "vitaminas", "acido", "folico", "complejo", "omega", "multivitaminico",
  "alimento", "proteina", "colageno", "calcio", "magnesio", "zinc", "hierro",
  "gotas", "jarabe", "tabletas", "capsulas", "gomas", "solucion", "polvo",
  "sabor", "fresa", "kids", "women", "men", "silver", "natural", "kit"
)

extraer_marca <- function(limpio, marca_base = NA_character_) {
  # 1) Gazetteer sobre el nombre (prioridad: marca comercial del producto).
  for (marca in MARCAS_GAZETTEER) {
    patron <- paste0("\\b", gsub(" ", "\\\\s+", marca), "\\b")
    if (grepl(patron, limpio, perl = TRUE)) return(normalizar_texto(marca))
  }
  # 2) Marca del sitio: si es laboratorio, intentar rescatar la marca comercial.
  mb <- normalizar_texto(marca_base)
  if (nzchar(mb)) {
    if (es_laboratorio(mb)) {
      for (marca in MARCAS_GAZETTEER) {
        if (grepl(marca, mb, fixed = TRUE)) return(marca)
      }
      # "LABS ECAR" -> ecar
      toks_lab <- setdiff(tokens_texto(mb), c("lab", "labs", "laboratorio", "laboratorios"))
      hit <- intersect(toks_lab, MARCAS_GAZETTEER)
      if (length(hit)) return(hit[[1]])
    } else {
      dists <- vapply(MARCAS_GAZETTEER, distancia_edicion, numeric(1), b = mb)
      if (length(dists) && min(dists) <= 2) return(MARCAS_GAZETTEER[[which.min(dists)]])
      if (!(mb %in% TOKENS_NO_MARCA)) return(mb)
    }
  }
  # 3) Primer token no genérico del nombre.
  toks <- setdiff(tokens_texto(limpio), c(STOPWORDS_SEGURAS, TOKENS_NO_MARCA))
  toks <- toks[!grepl("^[0-9]+$", toks)]
  if (length(toks)) return(toks[[1]])
  NA_character_
}

extraer_atributos_texto <- function(nombre, descripcion = NA_character_,
                                     marca_base = NA_character_,
                                     contenido_base = NA_real_,
                                     unidad_base = NA_character_) {
  original <- paste(na.omit(c(nombre, descripcion)), collapse = " ")
  limpio <- normalizar_texto(original)
  marca <- extraer_marca(limpio, marca_base)

  unidades <- NA_character_
  contenido <- NA_real_
  n_unidades <- 1L

  paquete <- regexec(
    "\\b(?:pack|paquete|caja)\\s*x?\\s*([0-9]+)\\s*(?:de\\s*)?([0-9]+(?:[.,][0-9]+)?)\\s*(ml|l|g|kg|gr|tabletas?|tabl|capsulas?|caps?|unidades?|und)\\b",
    limpio, perl = TRUE
  )
  p <- regmatches(limpio, paquete)[[1]]
  if (length(p)) {
    n_unidades <- as.integer(p[[2]])
    contenido <- as.numeric(sub(",", ".", p[[3]], fixed = TRUE)) * n_unidades
    unidades <- p[[4]]
  }

  if (!length(p)) {
    m <- regexec(
      "(?:x|con)\\s*([0-9]+(?:[.,][0-9]+)?)\\s*(ml|l|g|kg|gr|tabletas?|tabl|capsulas?|caps?|unidades?|und)\\b",
      limpio, perl = TRUE
    )
    hit <- regmatches(limpio, m)[[1]]
    if (length(hit)) {
      contenido <- as.numeric(sub(",", ".", hit[[2]], fixed = TRUE))
      unidades <- hit[[3]]
    } else {
      m <- regexec(
        "([0-9]+(?:[.,][0-9]+)?)\\s*(ml|l|g|kg|gr|tabletas?|tabl|capsulas?|caps?|unidades?|und)\\b",
        limpio, perl = TRUE
      )
      hit <- regmatches(limpio, m)[[1]]
      if (length(hit)) {
        contenido <- as.numeric(sub(",", ".", hit[[2]], fixed = TRUE))
        unidades <- hit[[3]]
      }
    }
  }

  # "caja con 30 capsulas" / "frasco con 100 tabletas"
  if (is.na(contenido)) {
    m <- regexec(
      "\\b(?:con|x)\\s*([0-9]+)\\s*(tabletas?|tabl|capsulas?|caps?|unidades?|und|ml|g|gr)\\b",
      limpio, perl = TRUE
    )
    hit <- regmatches(limpio, m)[[1]]
    if (length(hit)) {
      contenido <- as.numeric(hit[[2]])
      unidades <- hit[[3]]
    }
  }

  unidades <- normalizar_unidad(unidades)
  if (!is.na(unidades) && unidades == "ml" && !is.na(contenido) &&
      grepl("\\b(l|litro|litros)\\b", limpio) && contenido < 20) {
    contenido <- contenido * 1000
  }
  if (!is.na(unidades) && unidades == "g" && grepl("\\b(kg)\\b", limpio) &&
      !is.na(contenido) && contenido < 20) {
    contenido <- contenido * 1000
  }

  # Si el nombre no trae presentación, se reutiliza el contenido ya estandarizado
  # en anuncios (misma fuente textual de talleres previos), sin usar id_producto.
  if (is.na(contenido) && is.finite(contenido_base) && contenido_base > 0) {
    contenido <- as.numeric(contenido_base)
    unidades <- normalizar_unidad(unidad_base)
    if (is.na(unidades)) unidades <- "unidad"
  }
  if (is.na(unidades) && !is.na(contenido)) unidades <- "unidad"

  # Variante comercial (sabor, público, línea). No se usa la forma farmacéutica
  # (gotas, jarabe) porque distingue presentación galénica, no el producto.
  variante <- {
    v <- regmatches(
      limpio,
      regexec("\\b(fresa|frutos rojos|limon|naranja|vainilla|caramelo|sin azucar|sensitive|kids|women|men|silver)\\b",
              limpio, perl = TRUE)
    )[[1]]
    if (length(v)) v[[2]] else NA_character_
  }

  data.frame(
    texto_original = original,
    texto_normalizado = limpio,
    marca_texto = marca,
    contenido_texto = contenido,
    unidad_texto = unidades,
    unidades_paquete = n_unidades,
    variante_texto = variante,
    longitud_tokens = length(tokens_texto(limpio)),
    stringsAsFactors = FALSE
  )
}

marcas_compatibles <- function(a, b) {
  a <- normalizar_texto(a); b <- normalizar_texto(b)
  if (!nzchar(a) || !nzchar(b)) return(FALSE)
  if (identical(a, b)) return(TRUE)
  if (grepl(a, b, fixed = TRUE) || grepl(b, a, fixed = TRUE)) return(TRUE)
  # Alias frecuentes de la categoría.
  aliases <- list(
    c("tarrito rojo", "kola", "jgb"),
    c("cebion", "cebion"),
    c("ecar", "acido folico"),
    c("aquasol", "aquasol e")
  )
  for (grupo in aliases) {
    if (a %in% grupo && b %in% grupo) return(TRUE)
  }
  distancia_edicion(a, b) <= 2
}

contenido_compatible <- function(ca, ua, cb, ub, tol = 0.02) {
  if (is.na(ca) || is.na(cb)) return(is.na(ca) && is.na(cb))
  ua <- ifelse(is.na(ua), "unidad", ua)
  ub <- ifelse(is.na(ub), "unidad", ub)
  if (!identical(ua, ub)) return(FALSE)
  abs(ca - cb) <= pmax(tol * pmax(ca, cb), 0.5)
}

variante_compatible <- function(va, vb) {
  if (is.na(va) || is.na(vb)) return(TRUE)
  identical(normalizar_texto(va), normalizar_texto(vb))
}

leer_corpus <- function(path = "comparador_precios.sqlite") {
  con <- DBI::dbConnect(RSQLite::SQLite(), path)
  on.exit(DBI::dbDisconnect(con), add = TRUE)
  DBI::dbGetQuery(con, "
    SELECT a.comercio, a.enlace, a.n_producto, a.marca, a.subcategoria,
           a.cantidad, a.unidad, a.id_producto, a.motivo_descarte,
           COALESCE(h.precio_num, 0) AS precio, h.fecha_extraccion
    FROM anuncios a
    LEFT JOIN historico_productos h
      ON h.comercio = a.comercio AND h.enlace = a.enlace
     AND h.id_observacion = (
       SELECT h2.id_observacion FROM historico_productos h2
       WHERE h2.comercio = a.comercio AND h2.enlace = a.enlace
       ORDER BY h2.fecha_extraccion DESC, h2.id_observacion DESC LIMIT 1)
    WHERE a.motivo_descarte IS NULL")
}

crear_documentos <- function(corpus) {
  atributos <- Map(
    function(nom, marca, cant, und) {
      extraer_atributos_texto(nom, NA_character_, marca, cant, und)
    },
    corpus$n_producto, corpus$marca, corpus$cantidad, corpus$unidad
  )
  atributos <- do.call(rbind, atributos)
  corpus$texto_original <- atributos$texto_original
  corpus$texto_normalizado <- atributos$texto_normalizado
  corpus$atributos <- I(unname(split(atributos, seq_len(nrow(atributos)))))
  corpus
}

crear_tfidf <- function(textos, min_df = 2L) {
  tokens <- lapply(textos, tokens_texto, quitar_stop = TRUE)
  vocab <- sort(unique(unlist(tokens)))
  if (!length(vocab)) {
    return(list(
      matriz = Matrix::Matrix(0, nrow = length(textos), ncol = 0, sparse = TRUE),
      vocab = character(), idf = numeric()
    ))
  }
  df <- tabulate(match(unlist(lapply(tokens, unique)), vocab), nbins = length(vocab))
  vocab <- vocab[df >= min_df]
  if (!length(vocab)) vocab <- sort(unique(unlist(tokens)))
  i <- integer(); j <- integer(); x <- numeric()
  for (r in seq_along(tokens)) {
    frec <- table(tokens[[r]])
    frec <- frec[names(frec) %in% vocab]
    if (length(frec)) {
      i <- c(i, rep.int(r, length(frec)))
      j <- c(j, match(names(frec), vocab))
      x <- c(x, as.numeric(frec) / sum(frec))
    }
  }
  m <- Matrix::sparseMatrix(
    i = i, j = j, x = x,
    dims = c(length(textos), length(vocab)),
    dimnames = list(NULL, vocab)
  )
  idf <- log((1 + nrow(m)) / (1 + Matrix::colSums(m > 0))) + 1
  m <- m %*% Matrix::Diagonal(x = as.numeric(idf))
  list(matriz = m, vocab = vocab, idf = as.numeric(idf))
}

similaridad_coseno <- function(matriz, consulta) {
  q <- if (inherits(consulta, "Matrix")) consulta else Matrix::Matrix(consulta, nrow = 1, sparse = TRUE)
  numerador <- as.numeric(matriz %*% Matrix::t(q))
  norma <- sqrt(Matrix::rowSums(matriz ^ 2))
  qnorma <- sqrt(sum(q ^ 2))
  if (!qnorma) return(rep(0, nrow(matriz)))
  salida <- numerador / pmax(norma * qnorma, .Machine$double.eps)
  salida[!is.finite(salida)] <- 0
  salida
}

vectorizar_consulta <- function(consulta, modelo) {
  toks <- tokens_texto(consulta, quitar_stop = TRUE)
  # Expansión ligera de sinónimos para la consulta.
  extra <- unlist(lapply(toks, function(t) SINONIMOS_CONSULTA[[t]]), use.names = FALSE)
  toks <- unique(c(toks, extra))
  frecuencia <- table(toks)
  valores <- numeric(length(modelo$vocab))
  posiciones <- match(names(frecuencia), modelo$vocab)
  validas <- !is.na(posiciones)
  if (any(validas)) {
    valores[posiciones[validas]] <- as.numeric(frecuencia[validas]) /
      max(1, sum(as.numeric(frecuencia[validas])))
  }
  valores <- valores * modelo$idf
  Matrix::Matrix(valores, nrow = 1, sparse = TRUE)
}

puntaje_bm25 <- function(textos, consulta, k1 = 1.2, b = 0.75) {
  docs <- lapply(textos, tokens_texto, quitar_stop = TRUE)
  q <- unique(tokens_texto(consulta, quitar_stop = TRUE))
  extra <- unlist(lapply(q, function(t) SINONIMOS_CONSULTA[[t]]), use.names = FALSE)
  q <- unique(c(q, extra))
  if (!length(q)) return(numeric(length(docs)))
  n <- length(docs)
  promedio <- mean(lengths(docs))
  salida <- numeric(n)
  for (termino in q) {
    df <- sum(vapply(docs, function(d) termino %in% d, logical(1)))
    idf <- log(1 + (n - df + 0.5) / (df + 0.5))
    for (i in seq_len(n)) {
      tf <- sum(docs[[i]] == termino)
      salida[[i]] <- salida[[i]] + idf * (tf * (k1 + 1)) /
        (tf + k1 * (1 - b + b * length(docs[[i]]) / max(promedio, 1)))
    }
  }
  salida
}

corregir_consulta <- function(consulta, vocabulario, max_distancia = 1L) {
  partes <- tokens_texto(consulta)
  corregidas <- vapply(partes, function(palabra) {
    if (grepl("^[0-9]+$", palabra) || palabra %in% vocabulario) return(palabra)
    if (palabra %in% names(SINONIMOS_CONSULTA)) return(palabra)
    # No corregir marcas del gazetteer.
    if (palabra %in% MARCAS_GAZETTEER) return(palabra)
    distancias <- vapply(vocabulario, distancia_edicion, numeric(1), b = palabra)
    if (!length(distancias) || min(distancias) > max_distancia) palabra else vocabulario[[which.min(distancias)]]
  }, character(1))
  paste(corregidas, collapse = " ")
}

cobertura_consulta <- function(textos, consulta) {
  q <- unique(tokens_texto(consulta, quitar_stop = TRUE))
  extra <- unlist(lapply(q, function(t) SINONIMOS_CONSULTA[[t]]), use.names = FALSE)
  q <- unique(c(q, extra))
  if (!length(q)) return(numeric(length(textos)))
  vapply(textos, function(txt) {
    toks <- unique(tokens_texto(txt, quitar_stop = TRUE))
    mean(q %in% toks)
  }, numeric(1))
}

rankear_anuncios <- function(consulta, corpus, modelo, estrategia = c("tfidf", "bm25"),
                             corregir = TRUE) {
  estrategia <- match.arg(estrategia)
  usada <- if (isTRUE(corregir)) corregir_consulta(consulta, modelo$vocab) else normalizar_texto(consulta)
  if (estrategia == "tfidf") {
    q <- vectorizar_consulta(usada, modelo)
    puntaje <- similaridad_coseno(modelo$matriz, q)
  } else {
    puntaje <- puntaje_bm25(corpus$texto_normalizado, usada)
  }
  # Bonifica documentos que cubren más términos de la consulta (evita que una
  # sola palabra frecuente domine el ranking en textos cortos).
  cub <- cobertura_consulta(corpus$texto_normalizado, usada)
  if (max(puntaje) > 0) puntaje <- puntaje / max(puntaje)
  puntaje <- 0.7 * puntaje + 0.3 * cub
  orden <- order(puntaje, decreasing = TRUE, cub, na.last = TRUE)
  data.frame(
    posicion = seq_along(orden),
    puntaje = puntaje[orden],
    consulta_corregida = usada,
    corpus[orden, , drop = FALSE],
    row.names = NULL
  )
}

canonizar_marca <- function(m, umbral_levenshtein = 2L) {
  m <- normalizar_texto(m)
  if (!nzchar(m)) return(NA_character_)
  if (m %in% c("kola", "jgb", "tarrito rojo", "kola granulada")) return("tarrito rojo")
  if (grepl("tarrito", m)) return("tarrito rojo")
  if (grepl("aquasol", m)) return("aquasol")
  if (grepl("centrum", m)) return("centrum")
  if (grepl("cebion", m)) return("cebion")
  if (grepl("ecar", m)) return("ecar")
  if (grepl("vitacerebrina", m)) return("vitacerebrina")
  if (grepl("procaps", m)) return("procaps")
  if (grepl("genfar", m)) return("genfar")
  # Unificación de variantes ortográficas contra el gazetteer (umbral documentado).
  if (!(m %in% MARCAS_GAZETTEER) && nchar(m) >= 4) {
    dists <- vapply(MARCAS_GAZETTEER, distancia_edicion, numeric(1), b = m)
    if (length(dists) && min(dists) <= umbral_levenshtein) {
      return(MARCAS_GAZETTEER[[which.min(dists)]])
    }
  }
  m
}

# Emparejamiento híbrido vectorizado por par de comercios.
# No usa EAN, SKU, INVIMA ni id_producto como entrada.
emparejar_anuncios <- function(corpus, atributos, modelo, umbral = 0.35) {
  n_docs <- nrow(corpus)
  marcas <- vapply(atributos, function(a) canonizar_marca(a$marca_texto), character(1))
  contenidos <- vapply(atributos, function(a) {
    v <- a$contenido_texto; if (length(v) != 1 || is.null(v)) NA_real_ else as.numeric(v)
  }, numeric(1))
  unidades <- vapply(atributos, function(a) {
    v <- a$unidad_texto; if (length(v) != 1 || is.null(v) || is.na(v)) NA_character_ else as.character(v)
  }, character(1))
  variantes <- vapply(atributos, function(a) {
    v <- a$variante_texto; if (length(v) != 1 || is.null(v) || is.na(v)) NA_character_ else normalizar_texto(v)
  }, character(1))

  matriz <- modelo$matriz
  normas <- as.numeric(sqrt(Matrix::rowSums(matriz ^ 2)))
  token_sets <- lapply(corpus$texto_normalizado, function(txt) {
    unique(tokens_texto(txt, quitar_stop = TRUE))
  })
  jaccard_par <- function(i, j) {
    a <- token_sets[[i]]; b <- token_sets[[j]]
    if (!length(a) || !length(b)) return(0)
    length(intersect(a, b)) / length(union(a, b))
  }
  comercios <- unique(corpus$comercio)
  salida <- list()
  n <- 0L

  for (ca in seq_along(comercios)) {
    for (cb in seq_along(comercios)) {
      if (cb <= ca) next
      ia <- which(corpus$comercio == comercios[[ca]])
      ib <- which(corpus$comercio == comercios[[cb]])
      if (!length(ia) || !length(ib)) next

      # Bloque coseno solo entre los dos comercios (mucho más liviano).
      num <- as.matrix(matriz[ia, , drop = FALSE] %*% Matrix::t(matriz[ib, , drop = FALSE]))
      den <- outer(normas[ia], normas[ib])
      sims <- num / pmax(den, .Machine$double.eps)
      sims[!is.finite(sims)] <- 0

      # A -> B
      for (row in seq_along(ia)) {
        i <- ia[[row]]
        marca_ok <- !is.na(marcas[[i]]) & !is.na(marcas[ib]) & marcas[ib] == marcas[[i]]
        misma_und <- is.na(unidades[[i]]) | is.na(unidades[ib]) | unidades[ib] == unidades[[i]]
        cont_ok <- !is.na(contenidos[[i]]) & !is.na(contenidos[ib]) & misma_und &
          abs(contenidos[ib] - contenidos[[i]]) <= pmax(0.02 * pmax(contenidos[[i]], contenidos[ib]), 0.5)
        var_ok <- is.na(variantes[[i]]) | is.na(variantes[ib]) | variantes[ib] == variantes[[i]]
        estrictos <- which(marca_ok & cont_ok & var_ok)
        flexibles <- which(
          marca_ok & var_ok &
            (is.na(contenidos[[i]]) | is.na(contenidos[ib])) &
            sims[row, ] >= max(umbral + 0.1, 0.45)
        )
        if (length(estrictos)) {
          jloc <- estrictos[[which.max(sims[row, estrictos])]]
          # Similitud textual cruda + bonus por atributos alineados.
          sim_cruda <- sims[row, jloc]
          jac <- jaccard_par(i, ib[[jloc]])
          puntaje <- min(1, sim_cruda + 0.05 + 0.05 * (jac >= 0.4))
          # Jaccard más permisivo con atributos estrictos: nombres cortos de un
          # comercio frente a nombres largos del otro.
          estado <- if (sim_cruda >= 0.22 && jac >= 0.15 && puntaje >= umbral) "propuesta" else "rechazada"
        } else if (length(flexibles)) {
          jloc <- flexibles[[which.max(sims[row, flexibles])]]
          jac <- jaccard_par(i, ib[[jloc]])
          puntaje <- sims[row, jloc]
          estado <- if (puntaje >= max(umbral, 0.5) && jac >= 0.40) "propuesta" else "rechazada"
        } else {
          jloc <- which.max(sims[row, ])
          puntaje <- sims[row, jloc]
          estado <- "rechazada"
        }
        n <- n + 1L
        salida[[n]] <- data.frame(
          comercio_origen = comercios[[ca]], enlace_origen = corpus$enlace[[i]],
          comercio_destino = comercios[[cb]], enlace_destino = corpus$enlace[[ib[[jloc]]]],
          puntaje = puntaje, metodo = "tfidf_atributos", estado = estado,
          stringsAsFactors = FALSE
        )
      }

      # B -> A
      for (col in seq_along(ib)) {
        i <- ib[[col]]
        marca_ok <- !is.na(marcas[[i]]) & !is.na(marcas[ia]) & marcas[ia] == marcas[[i]]
        misma_und <- is.na(unidades[[i]]) | is.na(unidades[ia]) | unidades[ia] == unidades[[i]]
        cont_ok <- !is.na(contenidos[[i]]) & !is.na(contenidos[ia]) & misma_und &
          abs(contenidos[ia] - contenidos[[i]]) <= pmax(0.02 * pmax(contenidos[[i]], contenidos[ia]), 0.5)
        var_ok <- is.na(variantes[[i]]) | is.na(variantes[ia]) | variantes[ia] == variantes[[i]]
        estrictos <- which(marca_ok & cont_ok & var_ok)
        flexibles <- which(
          marca_ok & var_ok &
            (is.na(contenidos[[i]]) | is.na(contenidos[ia])) &
            sims[, col] >= max(umbral + 0.1, 0.45)
        )
        if (length(estrictos)) {
          jloc <- estrictos[[which.max(sims[estrictos, col])]]
          sim_cruda <- sims[jloc, col]
          jac <- jaccard_par(i, ia[[jloc]])
          puntaje <- min(1, sim_cruda + 0.05 + 0.05 * (jac >= 0.4))
          estado <- if (sim_cruda >= 0.22 && jac >= 0.15 && puntaje >= umbral) "propuesta" else "rechazada"
        } else if (length(flexibles)) {
          jloc <- flexibles[[which.max(sims[flexibles, col])]]
          jac <- jaccard_par(i, ia[[jloc]])
          puntaje <- sims[jloc, col]
          estado <- if (puntaje >= max(umbral, 0.5) && jac >= 0.40) "propuesta" else "rechazada"
        } else {
          jloc <- which.max(sims[, col])
          puntaje <- sims[jloc, col]
          estado <- "rechazada"
        }
        n <- n + 1L
        salida[[n]] <- data.frame(
          comercio_origen = comercios[[cb]], enlace_origen = corpus$enlace[[i]],
          comercio_destino = comercios[[ca]], enlace_destino = corpus$enlace[[ia[[jloc]]]],
          puntaje = puntaje, metodo = "tfidf_atributos", estado = estado,
          stringsAsFactors = FALSE
        )
      }
    }
  }
  if (!length(salida)) return(data.frame())
  do.call(rbind, salida)
}

evaluar_emparejamiento <- function(emparejamientos, corpus, umbral = 0.35,
                                    modo = c("referencia", "abierto")) {
  modo <- match.arg(modo)
  ref <- subset(corpus, !is.na(id_producto) & nzchar(as.character(id_producto)))
  claves_ref <- paste(ref$comercio, ref$enlace, sep = "||")

  # Positivos de la referencia (misma presentación comparable, comercios distintos).
  pares <- list(); z <- 0L
  for (id in unique(ref$id_producto)) {
    filas <- ref[ref$id_producto == id, , drop = FALSE]
    if (nrow(filas) < 2) next
    for (a in seq_len(nrow(filas) - 1L)) {
      for (b in (a + 1L):nrow(filas)) {
        if (identical(filas$comercio[[a]], filas$comercio[[b]])) next
        z <- z + 1L
        o <- paste(filas$comercio[[a]], filas$enlace[[a]], sep = "||")
        d <- paste(filas$comercio[[b]], filas$enlace[[b]], sep = "||")
        pares[[z]] <- paste(pmin(o, d), pmax(o, d), sep = "::")
      }
    }
  }
  pref <- unique(unlist(pares))
  emp <- subset(emparejamientos, estado %in% c("propuesta", "validada") & puntaje >= umbral)
  if (!nrow(emp)) {
    return(data.frame(umbral = umbral, modo = modo, precision = 0, recall = 0, f1 = 0,
                      tp = 0, fp = 0, fn = length(pref)))
  }
  o <- paste(emp$comercio_origen, emp$enlace_origen, sep = "||")
  d <- paste(emp$comercio_destino, emp$enlace_destino, sep = "||")
  pred <- unique(paste(pmin(o, d), pmax(o, d), sep = "::"))

  if (modo == "referencia") {
    # Solo pares cuyo ambos anuncios están en la referencia de comparables.
    pred <- pred[vapply(pred, function(p) {
      partes <- strsplit(p, "::", fixed = TRUE)[[1]]
      all(partes %in% claves_ref)
    }, logical(1))]
  }

  tp <- sum(pred %in% pref)
  fp <- sum(!(pred %in% pref))
  fn <- sum(!(pref %in% pred))
  precision <- if ((tp + fp) == 0) 0 else tp / (tp + fp)
  recall <- if ((tp + fn) == 0) 0 else tp / (tp + fn)
  f1 <- if ((precision + recall) == 0) 0 else 2 * precision * recall / (precision + recall)
  data.frame(umbral = umbral, modo = modo, precision = precision, recall = recall,
             f1 = f1, tp = tp, fp = fp, fn = fn)
}

asignar_temas <- function(modelo, k = NULL) {
  m <- modelo$matriz
  if (nrow(m) < 4 || ncol(m) < 2) {
    return(list(grupos = rep(1L, nrow(m)), k = 1L, terminos = list("general"), silueta = NA_real_))
  }
  # Más columnas + filas normalizadas para evitar un tema dominante.
  vars <- Matrix::colMeans(m ^ 2) - Matrix::colMeans(m) ^ 2
  keep <- order(as.numeric(vars), decreasing = TRUE)[seq_len(min(120L, ncol(m)))]
  reducido <- as.matrix(m[, keep, drop = FALSE])
  normas <- sqrt(rowSums(reducido ^ 2))
  reducido[normas == 0, 1] <- 1e-6
  reducido <- reducido / pmax(sqrt(rowSums(reducido ^ 2)), 1e-9)

  candidatos_k <- if (is.null(k)) 6:10 else k
  candidatos_k <- candidatos_k[candidatos_k >= 2 & candidatos_k <= max(2, floor(nrow(m) / 15))]
  if (!length(candidatos_k)) candidatos_k <- 6L

  mejor <- list(sil = -Inf, k = candidatos_k[[1]], grupos = rep(1L, nrow(m)), score = -Inf)
  for (kk in candidatos_k) {
    set.seed(2016325)
    km <- stats::kmeans(reducido, centers = kk, nstart = 30, iter.max = 100)
    idx <- if (nrow(reducido) > 500) sort(sample.int(nrow(reducido), 500)) else seq_len(nrow(reducido))
    sil <- tryCatch({
      d <- as.matrix(dist(reducido[idx, , drop = FALSE]))
      cl <- km$cluster[idx]
      mean(vapply(seq_along(cl), function(i) {
        mismos <- which(cl == cl[[i]]); mismos <- mismos[mismos != i]
        otros <- which(cl != cl[[i]])
        a <- if (length(mismos)) mean(d[i, mismos]) else 0
        b <- if (length(otros)) min(tapply(d[i, otros], cl[otros], mean)) else 0
        if (max(a, b) == 0) 0 else (b - a) / max(a, b)
      }, numeric(1)))
    }, error = function(e) NA_real_)
    props <- as.numeric(table(km$cluster)) / length(km$cluster)
    pen <- if (max(props) > 0.55) 0.15 else 0
    score <- ifelse(is.finite(sil), sil - pen, -Inf)
    if (score > mejor$score) {
      mejor <- list(sil = sil, k = kk, grupos = km$cluster, score = score)
    }
  }

  terminos <- lapply(sort(unique(mejor$grupos)), function(g) {
    scores <- Matrix::colSums(m[mejor$grupos == g, , drop = FALSE])
    names(scores) <- modelo$vocab
    names(sort(scores, decreasing = TRUE))[seq_len(min(8L, length(scores)))]
  })
  list(grupos = as.integer(mejor$grupos), k = mejor$k, terminos = terminos, silueta = mejor$sil)
}

# Componentes conectados de emparejamientos → grupos con 3 comercios para la canasta.
construir_canasta_auto <- function(emp, corpus, max_grupos = 40L) {
  prop <- emp[emp$estado %in% c("propuesta", "validada"), , drop = FALSE]
  if (!nrow(prop)) return(data.frame())
  id_nodo <- function(com, enl) paste(com, enl, sep = "||")
  nodos_o <- id_nodo(prop$comercio_origen, prop$enlace_origen)
  nodos_d <- id_nodo(prop$comercio_destino, prop$enlace_destino)
  todos <- unique(c(nodos_o, nodos_d))
  padre <- setNames(todos, todos)
  encontrar <- function(x) {
    while (!identical(padre[[x]], x)) {
      padre[[x]] <<- padre[[padre[[x]]]]
      x <- padre[[x]]
    }
    x
  }
  for (i in seq_along(nodos_o)) {
    a <- encontrar(nodos_o[[i]]); b <- encontrar(nodos_d[[i]])
    if (!identical(a, b)) padre[[a]] <- b
  }
  raiz <- vapply(todos, encontrar, character(1))
  comp <- split(todos, raiz)
  clave <- id_nodo(corpus$comercio, corpus$enlace)

  filas <- list(); z <- 0L
  for (miembros in comp) {
    comercios <- sub("\\|\\|.*", "", miembros)
    if (length(unique(comercios)) < 3) next
    elegir <- function(com) {
      cand <- miembros[comercios == com]
      if (length(cand) == 1) return(cand)
      scores <- vapply(cand, function(n) {
        mean(c(prop$puntaje[nodos_o == n | nodos_d == n], 0), na.rm = TRUE)
      }, numeric(1))
      cand[[which.max(scores)]]
    }
    ids <- unique(vapply(unique(comercios), elegir, character(1)))
    comercios_e <- sub("\\|\\|.*", "", ids)
    if (length(unique(comercios_e)) < 3) next
    keep <- !duplicated(comercios_e)
    ids <- ids[keep]; comercios_e <- comercios_e[keep]
    enlaces <- sub(".*\\|\\|", "", ids)
    pos <- match(ids, clave)
    if (any(is.na(pos))) next
    z <- z + 1L
    marca <- tryCatch({
      a <- corpus$atributos[[pos[[1]]]]
      if (!is.null(a$marca_texto) && !is.na(a$marca_texto)) a$marca_texto else "Grupo"
    }, error = function(e) "Grupo")
    etiqueta <- paste(marca, substr(corpus$n_producto[pos[[1]]], 1, 48))
    filas[[z]] <- data.frame(
      id_grupo = sprintf("AUTO_%03d", z),
      etiqueta = etiqueta,
      comercio = comercios_e,
      enlace = enlaces,
      n_producto = corpus$n_producto[pos],
      precio = corpus$precio[pos],
      stringsAsFactors = FALSE
    )
  }
  out <- if (length(filas)) do.call(rbind, filas) else data.frame()
  if (nrow(out) && length(unique(out$id_grupo)) > max_grupos) {
    keep_ids <- unique(out$id_grupo)[seq_len(max_grupos)]
    out <- out[out$id_grupo %in% keep_ids, , drop = FALSE]
  }
  out
}

nombrar_tema <- function(terminos) {
  t <- paste(terminos, collapse = " ")
  if (grepl("omega|aceite|pescado|dha|epa", t)) return("Omega 3 y aceites")
  if (grepl("centrum|multivit|silver|bion", t)) return("Multivitamínicos")
  if (grepl("colageno|biotina|piel|cabello|beauty", t)) return("Colágeno y belleza")
  if (grepl("proteina|whey|ensure|nutric|pediasure|fortini", t)) return("Nutrición y proteínas")
  if (grepl("calcio|magnesio|zinc|hierro|mineral|ferro", t)) return("Minerales")
  if (grepl("kola|tarrito|tonico|vitacerebrina|jarabe", t)) return("Tónicos y kola")
  if (grepl("folico|complejo|b12|neurobion|folic", t)) return("Complejo B y ácido fólico")
  if (grepl("cebion|redoxon|ascorb|cevimax|vitamina", t)) return("Vitaminas específicas")
  if (grepl("capsula|tableta|blanda|cap\\b", t)) return("Presentaciones en cápsulas/tabletas")
  if (grepl("\\bg\\b|\\bml\\b|\\bmg\\b|gr\\b", t)) return("Presentaciones con contenido medido")
  paste(utils::head(terminos, 3), collapse = " / ")
}

metricas_busqueda <- function(evaluacion) {
  # evaluacion: consulta, estrategia, posicion, relevante
  ev <- evaluacion[!is.na(evaluacion$relevante), , drop = FALSE]
  if (!nrow(ev)) return(data.frame())
  do.call(rbind, lapply(split(ev, ev$estrategia), function(d) {
    consultas <- split(d, d$consulta)
    p_at_5 <- mean(vapply(consultas, function(x) mean(as.integer(x$relevante[x$posicion <= 5])), numeric(1)))
    mrr <- mean(vapply(consultas, function(x) {
      x <- x[order(x$posicion), , drop = FALSE]
      hit <- which(as.integer(x$relevante) == 1L & x$posicion <= 5)
      if (!length(hit)) 0 else 1 / x$posicion[[hit[[1]]]]
    }, numeric(1)))
    data.frame(
      estrategia = d$estrategia[[1]],
      precision_at_5 = p_at_5,
      mrr_at_5 = mrr,
      n_consultas = length(consultas),
      stringsAsFactors = FALSE
    )
  }))
}
