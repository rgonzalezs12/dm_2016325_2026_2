# revision.R - Archivos que se revisan A MANO y métricas que salen de ellos.
#
# En cada archivo de revision/ hay una columna "sugerencia" (una primera lectura
# asistida) y una columna vacía que llena el estudiante. Las métricas usan la
# marca del estudiante; si falta, usan la sugerencia y lo avisan.
#
#   relevancia.csv            -> columna relevante (0/1)
#   pares.csv                 -> columna decision  (validada/rechazada)
#   referencia_atributos.csv  -> columna revisado  (1 cuando la fila se verificó)
#
# Se pueden editar en Excel: se aceptan "," o ";" como separador.

DIR_REVISION <- "revision"

leer_revision <- function(archivo, dir = DIR_REVISION) {
  ruta <- file.path(dir, archivo)
  if (!file.exists(ruta)) return(NULL)
  l <- readLines(ruta, warn = FALSE)
  # Excel puede guardar en Windows-1252 en lugar de UTF-8.
  cod <- if (all(validUTF8(l))) "UTF-8-BOM" else "windows-1252"
  sep <- if (grepl(";", l[1], fixed = TRUE, useBytes = TRUE)) ";" else ","
  utils::read.csv(ruta, sep = sep, fileEncoding = cod, stringsAsFactors = FALSE,
                  na.strings = c("", "NA"), strip.white = TRUE)
}
escribir_revision <- function(d, archivo, dir = DIR_REVISION) {
  dir.create(dir, showWarnings = FALSE)
  readr::write_excel_csv(d, file.path(dir, archivo), na = "")
}

# ---- 1. Relevancia de las consultas ---------------------------------------

# Primeros 5 resultados de cada consulta y estrategia, con la misma función
# buscar() y la misma corrección ortográfica que usa la aplicación.
resultados_consultas <- function(modelo, consultas, n = 5) {
  filas <- lapply(seq_len(nrow(consultas)), function(i) {
    q <- corregir_consulta(consultas$consulta[i], modelo$vocab_correccion)$corregida
    lapply(ESTRATEGIAS, function(e) {
      r <- buscar(q, modelo, e, n)
      if (nrow(r) == 0) return(NULL)
      cbind(consulta = consultas$consulta[i], estrategia = unname(e), r)
    })
  })
  d <- do.call(rbind, unlist(filas, recursive = FALSE))
  k <- match(d$id_anuncio, modelo$anuncios$id_anuncio)
  d$comercio <- modelo$anuncios$comercio[k]; d$titulo <- modelo$anuncios$titulo[k]
  rownames(d) <- NULL
  d[, c("consulta", "estrategia", "posicion", "id_anuncio", "puntaje", "comercio", "titulo")]
}

# Conserva las marcas ya puestas: la clave es (consulta, anuncio), así que un
# anuncio que sale en las dos estrategias se marca una vez y vale para ambas.
actualizar_relevancia <- function(modelo, dir = DIR_REVISION) {
  consultas <- leer_revision("consultas.csv", dir)
  d <- resultados_consultas(modelo, consultas)
  previo <- leer_revision("relevancia.csv", dir)
  clave <- function(x) paste(x$consulta, x$id_anuncio)
  d$sugerencia <- NA_integer_; d$relevante <- NA_integer_
  if (!is.null(previo)) {
    for (col in c("sugerencia", "relevante")) {
      p <- previo[!is.na(previo[[col]]), ]
      d[[col]] <- p[[col]][match(clave(d), clave(p))]
    }
  }
  escribir_revision(d, "relevancia.csv", dir)
  # Archivo de entrega, con las columnas que pide el enunciado.
  readr::write_csv(d[, c("consulta", "estrategia", "posicion", "id_anuncio", "relevante")],
                   file.path(dir, "..", "evaluacion_consultas.csv"), na = "")
  d
}

# Precision@5, RR@5 y nDCG@5 por consulta y estrategia. Si hay menos de 5
# resultados, los puestos vacíos cuentan como no relevantes.
metricas_buscador <- function(d, consultas) {
  d$marca <- ifelse(is.na(d$relevante), d$sugerencia, d$relevante)
  g <- expand.grid(consulta = consultas, estrategia = unname(ESTRATEGIAS), stringsAsFactors = FALSE)
  m <- lapply(seq_len(nrow(g)), function(i) {
    x <- d[d$consulta == g$consulta[i] & d$estrategia == g$estrategia[i], ]
    rel <- rep(0, 5); if (nrow(x) > 0) rel[x$posicion] <- x$marca
    # Ideal de nDCG: los relevantes distintos que encontró cualquiera de las dos.
    n_rel <- length(unique(d$id_anuncio[d$consulta == g$consulta[i] & d$marca %in% 1]))
    dcg <- sum(rel / log2(2:6)); ideal <- sum((seq_len(5) <= n_rel) / log2(2:6))
    data.frame(g[i, ], resultados = nrow(x), P5 = mean(rel),
               RR5 = if (any(rel == 1, na.rm = TRUE)) 1 / which(rel == 1)[1] else 0,
               nDCG5 = if (ideal > 0) round(dcg / ideal, 3) else NA_real_)
  })
  do.call(rbind, c(m, make.row.names = FALSE))
}

# ---- 2. Pares propuestos --------------------------------------------------

# Todos los pares nuevos con Jumbo (los difíciles: el nombre cambia), más una
# muestra de Carulla-Éxito. Los comparables del Taller 1 no entran.
actualizar_pares <- function(con, dir = DIR_REVISION, n_faciles = 10) {
  p <- db_pares(con)
  p <- p[p$comparable == 0, ]
  jumbo <- p[p$comercio_a == "Jumbo" | p$comercio_b == "Jumbo", ]
  otros <- p[!(p$comercio_a == "Jumbo" | p$comercio_b == "Jumbo"), ]
  set.seed(SEMILLA)
  otros <- otros[sort(sample(nrow(otros), min(n_faciles, nrow(otros)))), ]
  d <- rbind(jumbo, otros)
  d$zona <- ifelse(d$puntaje >= 0.95, "puntaje alto",
                   ifelse(d$puntaje < UMBRAL_PARES + 0.12, "cerca del umbral", "intermedio"))
  d <- d[, c("id_a", "id_b", "comercio_a", "titulo_a", "comercio_b", "titulo_b", "coseno",
             "jaccard", "puntaje", "zona")]
  previo <- leer_revision("pares.csv", dir)
  for (col in c("sugerencia", "nota", "decision")) {
    d[[col]] <- if (is.null(previo)) NA_character_ else
      as.character(previo[[col]][match(paste(d$id_a, d$id_b), paste(previo$id_a, previo$id_b))])
  }
  # Lo decidido en la aplicación también cuenta.
  v <- consultar(con, "SELECT id_a, id_b, decision FROM validaciones_pares WHERE origen LIKE 'revisión manual%'")
  k <- match(paste(d$id_a, d$id_b), paste(v$id_a, v$id_b))
  d$decision <- ifelse(is.na(d$decision), v$decision[k], d$decision)
  escribir_revision(d, "pares.csv", dir)
  d
}

# Pasa a la base las decisiones escritas en pares.csv.
importar_decisiones <- function(con, dir = DIR_REVISION) {
  d <- leer_revision("pares.csv", dir)
  if (is.null(d)) return(0L)
  d$decision <- tolower(trimws(d$decision))
  d <- d[!is.na(d$decision) & d$decision %in% c("validada", "rechazada"), ]
  if (nrow(d) > 0) {
    DBI::dbWithTransaction(con, for (i in seq_len(nrow(d))) {
      db_decidir_par(con, d$id_a[i], d$id_b[i], d$decision[i], "revisión manual (pares.csv)")
    })
  }
  actualizar_productos_auto(con)
  nrow(d)
}

# ---- 3. Referencia de atributos -------------------------------------------

ATRIBUTOS_EVALUADOS <- c("marca", "contenido_total", "unidad_medida", "unidades_paquete", "variante")

# Acierto de cada atributo frente a la referencia leída a mano. NA = "el anuncio
# no lo dice": acierta si las reglas tampoco encontraron nada.
evaluar_atributos <- function(ref, atr) {
  x <- atr[match(ref$id_anuncio, atr$id_anuncio), ]
  norm <- function(v) {
    v <- tolower(stringi::stri_trans_general(trimws(as.character(v)), "Latin-ASCII"))
    v <- gsub("[^a-z0-9+.]", "", v)
    vapply(strsplit(v, "+", fixed = TRUE), function(p) paste(sort(p), collapse = "+"), "")
  }
  igual <- function(a, b) {
    num <- suppressWarnings(abs(as.numeric(a) - as.numeric(b)) < 0.5)
    r <- ifelse(is.na(num), norm(a) == norm(b), num)
    ifelse(is.na(a) & is.na(b), TRUE, ifelse(is.na(a) | is.na(b), FALSE, r))
  }
  r <- as.data.frame(lapply(setNames(ATRIBUTOS_EVALUADOS, ATRIBUTOS_EVALUADOS),
                            function(c) igual(x[[c]], ref[[paste0(c, "_ref")]])))
  cbind(ref[, c("id_anuncio", "comercio", "titulo", "muestra")], r)
}

# ---- 4. Todo junto --------------------------------------------------------

sincronizar_revision <- function(ruta = ruta_base(), ruta_modelo = RUTA_MODELO, dir = DIR_REVISION) {
  con <- abrir_con(ruta); on.exit(cerrar_con(con))
  m <- readRDS(ruta_modelo)
  n <- importar_decisiones(con, dir)
  p <- actualizar_pares(con, dir)
  r <- actualizar_relevancia(m, dir)
  a <- leer_revision("referencia_atributos.csv", dir)
  data.frame(
    archivo = c("revision/relevancia.csv", "revision/pares.csv", "revision/referencia_atributos.csv"),
    filas = c(nrow(r), nrow(p), if (is.null(a)) 0 else nrow(a)),
    pendientes = c(sum(is.na(r$relevante)), sum(is.na(p$decision)),
                   if (is.null(a)) 0 else sum(!(a$revisado %in% 1))))
}
