if (!requireNamespace("DBI", quietly = TRUE) ||
    !requireNamespace("RSQLite", quietly = TRUE)) {
  stop("Faltan los paquetes DBI o RSQLite")
}

base <- "comparador_precios_taller2.sqlite"
if (!file.exists(base)) stop("No se encontró la base del Taller 4: ", base)

leer <- function(nombre) {
  ruta <- file.path("datos_procesados", nombre)
  if (!file.exists(ruta)) stop("Falta el archivo: ", ruta)
  read.csv(ruta, stringsAsFactors = FALSE, fileEncoding = "UTF-8-BOM",
           check.names = FALSE)
}

corpus <- leer("corpus_normalizado_t4.csv")
atributos <- leer("atributos_texto_t4.csv")
propuestas <- leer("emparejamientos_propuestos_t4.csv")
revision <- leer("pares_revisados_t4.csv")
grupos <- leer("grupos_anuncios_t4.csv")
resumen <- leer("resumen_grupos_t4.csv")
evaluacion <- leer("evaluacion_consultas.csv")

exigir <- function(datos, columnas, nombre) {
  faltantes <- setdiff(columnas, names(datos))
  if (length(faltantes)) {
    stop(nombre, ": faltan columnas: ", paste(faltantes, collapse = ", "))
  }
  if (!nrow(datos)) stop(nombre, " está vacío")
}

exigir(corpus, c("comercio", "sku", "nombre_original", "texto_normalizado"), "Corpus")
exigir(atributos, c("comercio", "sku", "marca_extraida", "unidad_extraida",
                    "contenido_total_extraido"), "Atributos")
exigir(grupos, c("comercio", "sku", "grupo", "nombre_grupo"), "Grupos")
exigir(resumen, c("grupo", "nombre", "anuncios", "precio_mediano_cop"), "Resumen")
exigir(propuestas, c("comercio_a", "sku_a", "comercio_b", "sku_b", "puntaje"), "Propuestas")
exigir(revision, c("comercio_a", "sku_a", "comercio_b", "sku_b", "revision_manual"), "Revisión")
exigir(evaluacion, c("consulta", "estrategia", "posicion", "identificador_anuncio", "relevante"),
       "Evaluación del buscador")

clave_anuncio <- function(d) paste(d$comercio, d$sku, sep = "|")
clave_par <- function(d) {
  a <- paste(d$comercio_a, d$sku_a, sep = "|")
  b <- paste(d$comercio_b, d$sku_b, sep = "|")
  ifelse(a < b, paste(a, b, sep = "||"), paste(b, a, sep = "||"))
}

if (anyDuplicated(clave_anuncio(corpus)) ||
    !setequal(clave_anuncio(corpus), clave_anuncio(atributos)) ||
    !setequal(clave_anuncio(corpus), clave_anuncio(grupos))) {
  stop("Las claves de los anuncios no coinciden entre corpus, atributos y grupos")
}
if (anyDuplicated(clave_par(propuestas)) || anyDuplicated(clave_par(revision))) {
  stop("Se encontraron pares duplicados")
}
if (!all(clave_par(revision) %in% clave_par(propuestas))) {
  stop("Hay pares revisados que no están en las propuestas")
}
if (anyNA(propuestas$puntaje) || any(propuestas$puntaje < 0 | propuestas$puntaje > 1)) {
  stop("Hay puntajes de similitud inválidos")
}

revision$revision_manual <- suppressWarnings(as.integer(as.character(revision$revision_manual)))
if (anyNA(revision$revision_manual) || !all(revision$revision_manual %in% c(0L, 1L))) {
  stop("La revisión debe contener únicamente 0 o 1")
}

indice_revision <- match(clave_par(propuestas), clave_par(revision))
propuestas$revision_manual <- revision$revision_manual[indice_revision]
propuestas$estado <- ifelse(is.na(propuestas$revision_manual), "propuesta",
                             ifelse(propuestas$revision_manual == 1L, "validada", "rechazada"))
propuestas$tipo_revision <- if ("tipo_revision" %in% names(revision)) {
  revision$tipo_revision[indice_revision]
} else {
  ifelse(is.na(propuestas$revision_manual), NA_character_, "revisión asistida")
}
propuestas$observacion_revision <- if ("observacion" %in% names(revision)) {
  revision$observacion[indice_revision]
} else {
  rep(NA_character_, nrow(propuestas))
}
propuestas$fuente_verificacion <- if ("fuente_verificacion" %in% names(revision)) {
  revision$fuente_verificacion[indice_revision]
} else {
  rep(NA_character_, nrow(propuestas))
}

source("16_canasta_ampliada_t4.R", local=TRUE)
equivalencias_canasta <- crear_equivalencias_triples_t4(propuestas, atributos, corpus)

con <- DBI::dbConnect(RSQLite::SQLite(), base)
tryCatch({
  productos <- DBI::dbGetQuery(con, "SELECT comercio, sku FROM productos")
  if (!setequal(clave_anuncio(productos), clave_anuncio(corpus))) {
    stop("El corpus no coincide con los productos de esta base SQLite")
  }
  if (!all(c(paste(propuestas$comercio_a, propuestas$sku_a, sep = "|"),
             paste(propuestas$comercio_b, propuestas$sku_b, sep = "|")) %in%
           clave_anuncio(productos))) {
    stop("Hay pares con anuncios que no existen en la base")
  }
  if (sum(resumen$anuncios) != nrow(corpus) || nrow(grupos) != nrow(corpus)) {
    stop("Los grupos no cubren exactamente el corpus")
  }

  DBI::dbWithTransaction(con, {
    DBI::dbWriteTable(con, "corpus_texto_t4", corpus, overwrite = TRUE)
    DBI::dbWriteTable(con, "atributos_texto", atributos, overwrite = TRUE)
    DBI::dbWriteTable(con, "emparejamientos_auto", propuestas, overwrite = TRUE)
    DBI::dbWriteTable(con, "grupos_texto", grupos, overwrite = TRUE)
    DBI::dbWriteTable(con, "resumen_grupos_texto", resumen, overwrite = TRUE)
    DBI::dbWriteTable(con, "evaluacion_consultas_t4", evaluacion, overwrite = TRUE)
    DBI::dbWriteTable(con, "equivalencias_canasta_t4", equivalencias_canasta, overwrite = TRUE)
    DBI::dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_canasta_t4 ON equivalencias_canasta_t4(grupo_id, comercio)")
    DBI::dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_atributos_t4 ON atributos_texto(comercio, sku)")
    DBI::dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_grupos_t4 ON grupos_texto(comercio, sku)")
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emparejamientos_t4_a ON emparejamientos_auto(comercio_a, sku_a)")
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emparejamientos_t4_b ON emparejamientos_auto(comercio_b, sku_b)")
  })

  tablas <- c("corpus_texto_t4", "atributos_texto", "emparejamientos_auto",
              "grupos_texto", "resumen_grupos_texto", "evaluacion_consultas_t4",
              "equivalencias_canasta_t4")
  conteos <- vapply(tablas, function(t) DBI::dbGetQuery(
    con, paste0("SELECT COUNT(*) AS n FROM ", t))$n, numeric(1))
  print(data.frame(tabla = tablas, registros = as.integer(conteos)), row.names = FALSE)
  cat("\nTablas del Taller 4 guardadas en ", base, "\n", sep = "")
  cat("Las tablas originales de productos, observaciones y ejecuciones se conservaron.\n")
  cat("Nuevas equivalencias de tres comercios para canasta:",
      length(unique(equivalencias_canasta$grupo_id)), "\n")
}, finally = DBI::dbDisconnect(con))
