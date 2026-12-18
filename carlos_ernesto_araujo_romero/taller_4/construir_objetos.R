# =============================================================================
# construir_objetos.R
# Reconstruye con un solo comando el corpus de texto, las tablas nuevas de la
# base y todos los objetos precalculados que usa la aplicación.
#
#   Rscript construir_objetos.R
#
# Requisitos: comparador_precios.sqlite (Taller 2) y los archivos de evaluación
# de la carpeta evaluacion/ (se crean vacíos si no existen).
# =============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
  library(Matrix)
})

source("texto.R")
source("validacion.R")

RUTA_DB <- "comparador_precios.sqlite"
RUTA_ESQUEMA4 <- file.path("db", "schema_taller4.sql")
DIR_DATOS <- "data"
DIR_EVAL <- "evaluacion"
dir.create(DIR_DATOS, showWarnings = FALSE)
dir.create(DIR_EVAL, showWarnings = FALSE)

ahora <- function() format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")

ejecutar_sql_script <- function(con, ruta) {
  sql <- paste(readLines(ruta, warn = FALSE, encoding = "UTF-8"), collapse = "\n")
  sql <- gsub("--[^\n]*", "", sql)
  sentencias <- strsplit(sql, ";\\s*\n", perl = TRUE)[[1]]
  for (s in sentencias) {
    s <- trimws(s)
    if (nzchar(s)) DBI::dbExecute(con, s)
  }
  invisible(TRUE)
}

con <- dbConnect(SQLite(), RUTA_DB)
on.exit(dbDisconnect(con), add = TRUE)
dbExecute(con, "PRAGMA busy_timeout = 30000")
dbExecute(con, "PRAGMA foreign_keys = ON")
if (file.exists(RUTA_ESQUEMA4)) ejecutar_sql_script(con, RUTA_ESQUEMA4)

message("1/8 Leyendo anuncios de los comercios activos...")
activos <- dbGetQuery(con, "SELECT id_comercio, nombre FROM comercios WHERE activo = 1 ORDER BY nombre")
ids_activos <- activos$id_comercio
total_anuncios <- dbGetQuery(con, "
  SELECT COUNT(*) AS n FROM (
    SELECT id_comercio, sku_comercio FROM observaciones GROUP BY id_comercio, sku_comercio)")$n
total_obs <- dbGetQuery(con, "SELECT COUNT(*) AS n FROM observaciones")$n

ultimas <- dbGetQuery(con, "
  WITH ranked AS (
    SELECT o.*, ROW_NUMBER() OVER (
      PARTITION BY o.id_comercio, o.sku_comercio
      ORDER BY o.fecha_consulta DESC, o.id_observacion DESC) AS rn
      FROM observaciones o
     WHERE o.id_comercio IN (SELECT id_comercio FROM comercios WHERE activo = 1)
  )
  SELECT * FROM ranked WHERE rn = 1")

conteo_obs <- dbGetQuery(con, "
  SELECT id_comercio, sku_comercio, COUNT(*) AS n_observaciones
    FROM observaciones
   WHERE id_comercio IN (SELECT id_comercio FROM comercios WHERE activo = 1)
   GROUP BY id_comercio, sku_comercio")
ultimas <- merge(ultimas, conteo_obs, by = c("id_comercio", "sku_comercio"), all.x = TRUE)

ultimas$descripcion_original[is.na(ultimas$descripcion_original)] <- ""
ultimas$texto_original[is.na(ultimas$texto_original)] <- ""

message("2/8 Construyendo gazetteer y procesando ", nrow(ultimas), " anuncios...")
gazetteer <- construir_gazetteer(ultimas$marca)
procesados <- lapply(seq_len(nrow(ultimas)), function(i) {
  procesar_anuncio(ultimas$texto_original[i], ultimas$descripcion_original[i],
                   ultimas$marca[i], gazetteer)
})
procesados <- do.call(rbind, procesados)

docs <- data.frame(
  id_documento = paste0(ultimas$id_comercio, ":", ultimas$sku_comercio),
  id_comercio = ultimas$id_comercio,
  sku_comercio = as.character(ultimas$sku_comercio),
  id_ejecucion = ultimas$id_ejecucion,
  id_observacion = ultimas$id_observacion,
  nombre_original = ultimas$texto_original,
  descripcion_original = ultimas$descripcion_original,
  nombre_limpio = procesados$nombre_limpio,
  descripcion_limpia = procesados$descripcion_limpia,
  texto_procesado = procesados$texto,
  aporta_descripcion = as.integer(procesados$aporta_descripcion),
  n_chars_nombre = procesados$n_chars_nombre,
  n_chars_texto = procesados$n_chars_texto,
  n_observaciones = ultimas$n_observaciones,
  id_producto_comun = ultimas$id_producto_comun,
  es_comparable = as.integer(!is.na(ultimas$id_producto_comun) & ultimas$es_comparable == 1),
  subcategoria = ultimas$subcategoria,
  categoria_sitio = ultimas$categoria_sitio,
  marca_sitio = ultimas$marca,
  url_producto = ultimas$url_producto,
  fecha_consulta = ultimas$fecha_consulta,
  estado_disponibilidad = ultimas$estado_disponibilidad,
  precio_cop = ultimas$precio_cop,
  precio_lista_cop = ultimas$precio_lista_cop,
  es_promocion = as.integer(ultimas$es_promocion),
  descuento_pct = ultimas$descuento_pct,
  contenido_db = ultimas$contenido_total,
  unidad_db = ultimas$unidad_normalizada,
  precio_por_unidad_db = ultimas$precio_por_unidad,
  unidad_precio_db = ultimas$unidad_precio,
  stringsAsFactors = FALSE
)

docs$marca <- procesados$marca
docs$marca_evidencia <- procesados$marca_evidencia
docs$marca_origen <- procesados$marca_origen
docs$contenido_total <- ifelse(!is.na(procesados$contenido_total),
                               procesados$contenido_total, docs$contenido_db)
docs$unidad_normalizada <- ifelse(!is.na(procesados$contenido_unidad),
                                  procesados$contenido_unidad, docs$unidad_db)
docs$unidad_normalizada[docs$unidad_normalizada == "ml"] <- "mL"
docs$contenido_unidades <- procesados$contenido_unidades
docs$contenido_origen <- procesados$contenido_origen
docs$variante <- procesados$variante
docs$precio_por_unidad <- ifelse(!is.na(docs$precio_cop) & !is.na(docs$contenido_total) &
                                   docs$contenido_total > 0,
                                 docs$precio_cop / docs$contenido_total, NA_real_)
docs$unidad_precio <- ifelse(docs$unidad_normalizada %in% c("g", "mL"),
                             paste0("COP/", docs$unidad_normalizada), "COP/unidad")
docs$tokens <- vapply(tokenizar(docs$texto_procesado, ngramas = c(1, 2)),
                      function(x) paste(x, collapse = " "), character(1))
docs$texto_normalizado <- normalizar_texto(docs$texto_procesado)
docs$comercio <- activos$nombre[match(docs$id_comercio, activos$id_comercio)]

# Duplicados exactos y casi duplicados dentro del mismo comercio.
clave_texto <- paste(docs$id_comercio, normalizar_texto(docs$nombre_limpio), sep = "|")
duplicados <- sum(duplicated(clave_texto))
duplicados_global <- sum(duplicated(normalizar_texto(docs$nombre_limpio)))

# La unidad de análisis es el anuncio; se reportan los excluidos.
excluidos <- total_anuncios - nrow(docs)

# Auditoría con pointblank del corpus procesado (reglas de la corrección del
# Taller 2). Si la librería no está instalada, el proceso continúa.
agente_docs <- auditar_documentos(docs[, c("id_documento", "nombre_original",
                                           "n_chars_nombre", "unidad_normalizada",
                                           "precio_cop", "contenido_total",
                                           "id_comercio", "sku_comercio")])
if (!is.null(agente_docs)) {
  informe <- pointblank::get_agent_report(agente_docs, display_table = FALSE)
  write.csv(informe, file.path(DIR_DATOS, "auditoria_documentos.csv"), row.names = FALSE)
}

message("3/8 Guardando documentos y atributos en SQLite...")
docs_db <- docs[, c(
  "id_documento", "id_comercio", "sku_comercio", "id_ejecucion", "id_observacion",
  "nombre_original", "descripcion_original", "nombre_limpio", "descripcion_limpia",
  "texto_procesado", "texto_normalizado", "tokens", "n_chars_nombre", "n_chars_texto",
  "aporta_descripcion", "n_observaciones", "id_producto_comun", "es_comparable",
  "subcategoria", "categoria_sitio", "marca_sitio", "url_producto", "fecha_consulta",
  "estado_disponibilidad", "precio_cop", "precio_lista_cop", "es_promocion",
  "descuento_pct", "contenido_total", "unidad_normalizada", "precio_por_unidad",
  "unidad_precio")]
attr_db <- data.frame(
  id_documento = docs$id_documento,
  marca = docs$marca,
  marca_evidencia = docs$marca_evidencia,
  marca_origen = docs$marca_origen,
  contenido_total = procesados$contenido_total,
  contenido_unidad = procesados$contenido_unidad,
  contenido_unidades = procesados$contenido_unidades,
  contenido_origen = procesados$contenido_origen,
  variante = docs$variante,
  fecha_extraccion = ahora(),
  stringsAsFactors = FALSE)

dbBegin(con)
dbExecute(con, "DELETE FROM documentos_temas")
dbExecute(con, "DELETE FROM grupos_auto")
dbExecute(con, "DELETE FROM emparejamientos_auto")
dbExecute(con, "DELETE FROM atributos_texto")
dbExecute(con, "DELETE FROM documentos_texto")
dbAppendTable(con, "documentos_texto", docs_db)
dbAppendTable(con, "atributos_texto", attr_db)
dbCommit(con)

message("4/8 Construyendo representaciones dispersas...")
tokens_texto <- tokenizar(docs$texto_procesado, ngramas = c(1, 2))
tfidf <- construir_tfidf(tokens_texto, min_df = 2, max_df = 0.95)
bm25 <- construir_bm25(tokens_texto, tfidf$vocab)
tfidf_caracteres <- construir_tfidf_caracteres(docs$texto_procesado, n = c(3, 4, 5),
                                               min_df = 3, max_df = 0.95)

tokens_nombre <- tokenizar(docs$nombre_limpio, ngramas = 1)
tfidf_nombre <- construir_tfidf(tokens_nombre, min_df = 1, max_df = 1)
tfidf_nombre$mat <- normalizar_filas(tfidf_nombre$mat)
tfidf$mat <- normalizar_filas(tfidf$mat)
tfidf_caracteres$mat <- normalizar_filas(tfidf_caracteres$mat)

message("5/8 Emparejando anuncios entre comercios...")
referencia <- dbGetQuery(con, "
  SELECT m.id_producto_comun, m.id_comercio, m.sku_comercio
    FROM mapeo_productos m
   WHERE m.id_comercio IN (SELECT id_comercio FROM comercios WHERE activo = 1)")
referencia$id_documento <- paste0(referencia$id_comercio, ":", referencia$sku_comercio)
referencia <- referencia[referencia$id_documento %in% docs$id_documento, , drop = FALSE]
pares_ref <- list()
for (p in unique(referencia$id_producto_comun)) {
  sub <- referencia[referencia$id_producto_comun == p, , drop = FALSE]
  if (nrow(sub) < 2) next
  combinaciones <- combn(sub$id_documento, 2)
  pares_ref[[length(pares_ref) + 1L]] <- data.frame(
    id_a = pmin(combinaciones[1, ], combinaciones[2, ]),
    id_b = pmax(combinaciones[1, ], combinaciones[2, ]),
    id_producto_comun = p, stringsAsFactors = FALSE)
}
referencia_pares <- if (length(pares_ref) > 0) do.call(rbind, pares_ref) else
  data.frame(id_a = character(), id_b = character(), id_producto_comun = character())

pares <- emparejar_documentos(docs, tfidf_nombre$mat, umbral = 0.65)
evaluacion_umbral <- evaluar_emparejamiento(pares, referencia_pares,
                                             umbrales = seq(0.50, 0.95, 0.05))
print(evaluacion_umbral)

# Umbral escogido después de revisar la curva y una muestra de pares. Se
# privilegia la exhaustividad porque la referencia de comparables es
# incompleta: muchos pares correctos no están en ella. La precisión se estima
# con la revisión manual de evaluacion/pares_revisados.csv.
umbral <- 0.75

pares$estado <- ifelse(pares$puntaje >= umbral, "propuesta", "baja")
pares$fecha_registro <- ahora()
pares$id_comercio_a <- docs$id_comercio[match(pares$id_a, docs$id_documento)]
pares$id_comercio_b <- docs$id_comercio[match(pares$id_b, docs$id_documento)]
pares_db <- data.frame(
  id_documento_a = pares$id_a, id_documento_b = pares$id_b,
  id_comercio_a = pares$id_comercio_a, id_comercio_b = pares$id_comercio_b,
  puntaje = round(pares$puntaje, 4), similitud = round(pares$similitud, 4),
  puntaje_atributos = round(pares$puntaje_atributos, 4), metodo = pares$metodo,
  estado = pares$estado, evidencia = pares$evidencia,
  fecha_registro = pares$fecha_registro, stringsAsFactors = FALSE)
pares_db <- pares_db[pares_db$puntaje >= 0.50, , drop = FALSE]
dbExecute(con, "DELETE FROM emparejamientos_auto")
if (nrow(pares_db) > 0) dbAppendTable(con, "emparejamientos_auto", pares_db)

grupos <- construir_grupos(pares, docs, umbral = umbral)
if (nrow(grupos$grupos) > 0) {
  asignacion <- grupos$asignacion
  grupos_db <- data.frame(
    id_grupo = asignacion$id_grupo,
    id_documento = asignacion$id_documento,
    id_comercio = asignacion$id_comercio,
    nombre_grupo = grupos$grupos$nombre_grupo[match(asignacion$id_grupo, grupos$grupos$id_grupo)],
    n_comercios = grupos$grupos$n_comercios[match(asignacion$id_grupo, grupos$grupos$id_grupo)],
    puntaje_min = grupos$grupos$puntaje_min[match(asignacion$id_grupo, grupos$grupos$id_grupo)],
    estado = "propuesta", fecha_registro = ahora(), stringsAsFactors = FALSE)
  dbExecute(con, "DELETE FROM grupos_auto")
  dbAppendTable(con, "grupos_auto", grupos_db)
}

message("6/8 Agrupando por temas...")
# Para los temas se quita la marca y el tamaño: así los grupos reflejan el
# tipo de producto y la variante, no la tienda ni la presentación.
quitar_marca <- function(nombre, marca) {
  t <- normalizar_texto(nombre)
  if (!is.na(marca) && nzchar(marca)) {
    m <- normalizar_texto(marca)
    if (nzchar(m)) t <- gsub(m, " ", t, fixed = TRUE)
  }
  t
}
tokens_tema <- lapply(seq_len(nrow(docs)), function(i) {
  t <- quitar_marca(docs$nombre_limpio[i], docs$marca[i])
  toks <- tokenizar(t, ngramas = c(1, 2))[[1]]
  toks <- toks[!grepl("^[0-9]", toks)]
  toks <- toks[!toks %in% c("g", "ml", "kg", "unidad", "gr", "grs", "marca",
                            "exclusiva", "jumbo", "carulla", "olimpica",
                            "productos", "premium")]
  if (length(toks) == 0) toks <- tokenizar(docs$nombre_limpio[i], ngramas = 1)[[1]]
  toks
})
tfidf_temas <- construir_tfidf(tokens_tema, min_df = 3, max_df = 0.90)
tfidf_temas$mat <- normalizar_filas(tfidf_temas$mat)

siluetas <- list()
modelos <- list()
for (k in 4:8) {
  modelo <- kmeans_esferico(tfidf_temas$mat, k = k, max_iter = 40, semilla = 100 + k,
                            n_inicios = 2)
  sil <- silueta_coseno(tfidf_temas$mat, modelo$asignacion, muestra = 700, semilla = 7)
  siluetas[[as.character(k)]] <- sil
  modelos[[as.character(k)]] <- modelo
  message("   k=", k, " silueta=", round(sil, 4), " objetivo=", round(modelo$objetivo, 2))
}
k_optimo <- as.integer(names(which.max(unlist(siluetas))))
modelo <- modelos[[as.character(k_optimo)]]
centros <- modelo$centros
terminos <- terminos_tema(centros, tfidf_temas$vocab, n = 12)
nombres <- nombrar_temas(terminos)
asignacion_temas <- data.frame(
  id_documento = docs$id_documento,
  tema = modelo$asignacion,
  nombre_tema = nombres[modelo$asignacion],
  distancia = 1 - apply(as.matrix(tfidf_temas$mat %*% t(centros)), 1, max),
  fecha_registro = ahora(), stringsAsFactors = FALSE)
dbExecute(con, "DELETE FROM documentos_temas")
dbAppendTable(con, "documentos_temas", asignacion_temas)

# Revisión manual de pares: si existe el archivo, actualiza estados.
ruta_revision <- file.path(DIR_EVAL, "pares_revisados.csv")
revision <- NULL
if (file.exists(ruta_revision)) {
  revision <- read.csv(ruta_revision, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
  if (all(c("id_documento_a", "id_documento_b", "revisado", "estado") %in% names(revision))) {
    for (i in seq_len(nrow(revision))) {
      dbExecute(con, "UPDATE emparejamientos_auto SET estado = ?
                       WHERE id_documento_a = ? AND id_documento_b = ?",
                params = list(revision$estado[i], revision$id_documento_a[i],
                              revision$id_documento_b[i]))
    }
    # Un grupo se valida si todos sus pares internos fueron validados.
    if (nrow(grupos$grupos) > 0) {
      for (g in grupos$grupos$id_grupo) {
        miembros <- grupos$asignacion$id_documento[grupos$asignacion$id_grupo == g]
        pares_g <- pares[pares$id_a %in% miembros & pares$id_b %in% miembros, , drop = FALSE]
        claves <- paste(pmin(pares_g$id_a, pares_g$id_b), pmax(pares_g$id_a, pares_g$id_b), sep = "|")
        rev_claves <- paste(pmin(revision$id_documento_a, revision$id_documento_b),
                            pmax(revision$id_documento_a, revision$id_documento_b), sep = "|")
        validos <- revision$estado[match(claves, rev_claves)] == "validada"
        validos[is.na(validos)] <- FALSE
        if (nrow(pares_g) == choose(length(miembros), 2) &&
            length(validos) > 0 && all(validos)) {
          dbExecute(con, "UPDATE grupos_auto SET estado = 'validada' WHERE id_grupo = ?",
                    params = list(g))
        }
      }
    }
  }
}

message("7/8 Guardando objetos precalculados...")
grupos_resumen <- dbGetQuery(con, "SELECT * FROM v_grupos_auto ORDER BY n_comercios DESC, id_grupo")
grupos_docs <- dbGetQuery(con, "SELECT g.id_grupo, g.id_documento, g.id_comercio,
                                    g.nombre_grupo, g.n_comercios, g.puntaje_min, g.estado,
                                    d.nombre_original, d.nombre_limpio,
                                    d.precio_cop, d.precio_por_unidad,
                                    d.unidad_normalizada, d.fecha_consulta,
                                    d.url_producto
                             FROM grupos_auto g
                             JOIN documentos_texto d ON d.id_documento = g.id_documento
                             ORDER BY g.id_grupo, g.id_comercio")
indice <- list(
  docs = docs,
  tfidf = tfidf,
  bm25 = bm25,
  tfidf_caracteres = tfidf_caracteres,
  tfidf_nombre = tfidf_nombre,
  tfidf_temas = tfidf_temas,
  gazetteer = gazetteer,
  temas = list(k = k_optimo, asignacion = asignacion_temas, centros = centros,
               terminos = terminos, nombres = nombres, siluetas = unlist(siluetas)),
  grupos = grupos_resumen,
  grupos_docs = grupos_docs,
  umbral_emparejamiento = umbral,
  fecha_construccion = ahora(),
  params = list(min_df = 2, max_df = 0.95, char_min_df = 3,
                char_ngramas = c(3, 4, 5), k1 = bm25$k1, b = bm25$b)
)
saveRDS(indice, file.path(DIR_DATOS, "indice_texto.rds"), compress = "xz")

resumen <- list(
  fecha = ahora(), total_obs = total_obs, total_anuncios = total_anuncios,
  docs = nrow(docs), excluidos = excluidos,
  por_comercio = as.data.frame(table(docs$comercio)),
  descripcion_aporta = sum(docs$aporta_descripcion),
  sin_descripcion = sum(!nzchar(docs$descripcion_original)),
  duplicados_mismo_comercio = duplicados, duplicados_global = duplicados_global,
  n_chars_nombre = summary(docs$n_chars_nombre),
  n_chars_texto = summary(docs$n_chars_texto),
  n_tokens = sum(lengths(tokens_texto)),
  vocab = length(unique(unlist(tokens_texto))),
  vocab_unigramas = length(unique(unlist(tokenizar(docs$texto_procesado, ngramas = 1)))),
  tfidf = list(n_terminos = tfidf$n_terminos, nnz = tfidf$nnz,
               densidad = tfidf$nnz / (tfidf$n_docs * tfidf$n_terminos),
               min_df = tfidf$min_df, max_df = tfidf$max_df),
  caracteres = list(n_terminos = tfidf_caracteres$n_terminos,
                    nnz = tfidf_caracteres$nnz,
                    densidad = tfidf_caracteres$nnz /
                      (tfidf_caracteres$n_docs * tfidf_caracteres$n_terminos)),
  temas_matriz = list(n_terminos = tfidf_temas$n_terminos, nnz = tfidf_temas$nnz),
  bm25 = list(k1 = bm25$k1, b = bm25$b, avgdl = bm25$avgdl),
  referencia_pares = nrow(referencia_pares),
  referencia_productos = length(unique(referencia_pares$id_producto_comun)),
  pares_propuestos = sum(pares$puntaje >= umbral),
  umbral = umbral,
  evaluacion_umbral = evaluacion_umbral,
  grupos_total = nrow(grupos$grupos),
  grupos_3 = sum(grupos$grupos$n_comercios == 3),
  grupos_2 = sum(grupos$grupos$n_comercios == 2),
  siluetas = unlist(siluetas), k_optimo = k_optimo,
  temas = as.data.frame(table(asignacion_temas$nombre_tema)),
  temas_terminos = lapply(terminos, function(x) paste(names(x), collapse = ", "))
)
saveRDS(resumen, file.path(DIR_DATOS, "resumen_construccion.rds"), compress = "xz")
write.csv(resumen$evaluacion_umbral, file.path(DIR_DATOS, "evaluacion_umbral.csv"),
          row.names = FALSE)

message("8/8 Listo. Documentos: ", nrow(docs),
        "; términos TF-IDF: ", tfidf$n_terminos,
        "; k temas: ", k_optimo,
        "; pares >= umbral: ", sum(pares$puntaje >= umbral))
