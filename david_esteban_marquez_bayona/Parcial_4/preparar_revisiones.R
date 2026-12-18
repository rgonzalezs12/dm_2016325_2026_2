# preparar_revisiones.R — Genera las plantillas de revisión manual del Taller 4.
#
#   Rscript preparar_revisiones.R
#
# Crea (sin sobrescribir lo que ya esté revisado):
#   evaluacion_consultas.csv   primeros 5 resultados de cada consulta y estrategia; columna
#                              `relevante` VACÍA para marcar a mano (0 o 1).
#   pares_revisados.csv        >= 30 pares propuestos que no están entre los comparables:
#                              puntaje alto, cerca del umbral y desacuerdos con el EAN. Columna
#                              `revision` VACÍA (1 = mismo producto, 0 = no).
#   atributos_referencia.csv   anuncios de los productos comparables + 30 al azar no comparables,
#                              con lo que extrajeron las reglas y columnas *_ref VACÍAS.
# El EAN y los comparables se leen aquí SOLO para escoger la muestra de evaluación.
source("limpieza.R", encoding = "UTF-8"); source("db.R", encoding = "UTF-8"); source("texto.R", encoding = "UTF-8")

# Consultas y criterio de relevancia, escritos ANTES de mirar los resultados (sección 8).
CRITERIO_RELEVANCIA <- paste(
  "Un anuncio es relevante si es el tipo de producto que pide la consulta y cumple TODOS los atributos",
  "explícitos de la consulta (marca, variante, presentación o tamaño). En consultas generales basta el tipo",
  "de producto. Un kit o combo es relevante solo si la consulta pide un kit o si el producto pedido es el",
  "componente principal. En la consulta fuera de la categoría ningún anuncio es relevante.")
CONSULTAS <- data.frame(
  tipo = c("1. Términos literales", "2. Sinónimo o abreviatura", "3. Errores de digitación", "4. Con presentación",
           "5. General (subcategoría)", "6. Específica (marca + variante + presentación)", "7. Fuera de la categoría",
           "8. Difícil para alguna estrategia"),
  consulta = c("enjuague bucal listerine", "colutorio sin alcohol", "cepiyo electrico recargabel", "crema dental 75 ml x 3",
               "seda dental", "crema dental sensodyne rapido alivio 100 g", "protector solar", "pasta para dientes de niños"),
  stringsAsFactors = FALSE)

local({
  con <- abrir_conexion("comparador_precios.sqlite")
  on.exit(cerrar_conexion(con))
  obj <- leer_objetos(); d <- datos_buscador(con); obj$anuncios <- d[match(obj$anuncio_id, d$anuncio_id), ]

  # ---- 1. Consultas ----
  if (!file.exists("evaluacion_consultas.csv")) {
    filas <- list()
    for (i in seq_len(nrow(CONSULTAS))) for (e in ESTRATEGIAS) {
      r <- buscar(obj, CONSULTAS$consulta[i], e, n = 5L)
      if (is.null(r$resultados)) next
      filas[[length(filas) + 1]] <- data.frame(consulta = CONSULTAS$consulta[i], tipo_consulta = CONSULTAS$tipo[i],
        estrategia = e, posicion = r$resultados$posicion, anuncio_id = r$resultados$anuncio_id,
        comercio = r$resultados$comercio, nombre = r$resultados$nombre_original, puntaje = r$resultados$puntaje,
        relevante = NA_integer_, stringsAsFactors = FALSE)
    }
    utils::write.csv(do.call(rbind, filas), "evaluacion_consultas.csv", row.names = FALSE, fileEncoding = "UTF-8", na = "")
    writeLines(c("# Criterio de relevancia (escrito antes de revisar los resultados)", "", CRITERIO_RELEVANCIA, "",
                 "# Consultas", "", sprintf("- %s: «%s»", CONSULTAS$tipo, CONSULTAS$consulta)),
               "criterio_relevancia.md", useBytes = TRUE)
    message("evaluacion_consultas.csv creado: marque la columna `relevante` (0 o 1).")
  } else message("evaluacion_consultas.csv ya existe: no se sobrescribe.")

  # ---- 2. Pares ----
  if (!file.exists(RUTA_REVISION_PARES)) {
    emp <- DBI::dbGetQuery(con, "SELECT anuncio_a, anuncio_b, comercio_a, comercio_b, puntaje FROM emparejamientos_auto WHERE metodo NOT LIKE 'revisión%'")
    ref <- DBI::dbGetQuery(con, "SELECT anuncio_id, ean_valido, comparable, producto_id FROM anuncios WHERE incluido = 1")
    pa <- ref[match(emp$anuncio_a, ref$anuncio_id), ]; pb <- ref[match(emp$anuncio_b, ref$anuncio_id), ]
    en_comparables <- pa$comparable == 1 & pb$comparable == 1 & pa$producto_id == pb$producto_id
    emp$ean_coincide <- ifelse(is.na(pa$ean_valido) | is.na(pb$ean_valido), NA, pa$ean_valido == pb$ean_valido)
    emp <- emp[!en_comparables, ]
    set.seed(2016325)
    alto <- emp[emp$puntaje >= 0.85, ]; cerca <- emp[emp$puntaje < UMBRAL_PARES + 0.1, ]
    desac <- emp[!is.na(emp$ean_coincide) & !emp$ean_coincide, ]
    tomar <- function(x, n, etiqueta) if (nrow(x)) cbind(x[sample(nrow(x), min(n, nrow(x))), ], tipo_muestra = etiqueta) else NULL
    m <- rbind(tomar(desac, 12, "desacuerdo con el EAN"), tomar(alto, 10, "puntaje alto"), tomar(cerca, 12, "cerca del umbral"))
    m <- m[!duplicated(paste(m$anuncio_a, m$anuncio_b)), ]
    nombres <- DBI::dbGetQuery(con, "SELECT anuncio_id, nombre_original, url_producto FROM anuncios")
    m$nombre_a <- nombres$nombre_original[match(m$anuncio_a, nombres$anuncio_id)]
    m$nombre_b <- nombres$nombre_original[match(m$anuncio_b, nombres$anuncio_id)]
    m$url_a <- nombres$url_producto[match(m$anuncio_a, nombres$anuncio_id)]
    m$url_b <- nombres$url_producto[match(m$anuncio_b, nombres$anuncio_id)]
    m$revision <- NA_integer_; m$nota <- ""
    utils::write.csv(m[, c("anuncio_a", "anuncio_b", "comercio_a", "nombre_a", "comercio_b", "nombre_b", "puntaje",
                           "tipo_muestra", "ean_coincide", "url_a", "url_b", "revision", "nota")],
                     RUTA_REVISION_PARES, row.names = FALSE, fileEncoding = "UTF-8", na = "")
    message(RUTA_REVISION_PARES, " creado con ", nrow(m), " pares: marque `revision` (1 = mismo producto, 0 = no).")
  } else message(RUTA_REVISION_PARES, " ya existe: no se sobrescribe.")

  # ---- 3. Atributos ----
  if (!file.exists("atributos_referencia.csv")) {
    at <- DBI::dbGetQuery(con, paste("SELECT t.anuncio_id, t.comercio_id, a.nombre_original, a.comparable, t.marca, t.contenido_total,",
                                     "t.unidad, t.n_unidades, t.variante FROM atributos_texto t JOIN anuncios a ON a.anuncio_id = t.anuncio_id"))
    ref8 <- DBI::dbGetQuery(con, paste("SELECT a.anuncio_id FROM anuncios a JOIN comparables_referencia r ON r.producto_id = a.producto_id",
                                       "WHERE a.incluido = 1"))$anuncio_id
    set.seed(2016325)
    otros <- at$anuncio_id[at$comparable == 0]; muestra <- sample(otros, 30)
    m <- at[at$anuncio_id %in% c(ref8, muestra), ]
    m$grupo <- ifelse(m$anuncio_id %in% ref8, "comparable de referencia", "muestra aleatoria no comparable")
    names(m)[names(m) %in% c("marca", "contenido_total", "unidad", "n_unidades", "variante")] <-
      paste0(c("marca", "contenido_total", "unidad", "n_unidades", "variante"), "_extraido")
    for (k in c("marca", "contenido_total", "unidad", "n_unidades", "variante")) m[[paste0(k, "_ref")]] <- NA
    m$comparable <- NULL
    utils::write.csv(m[order(m$grupo, m$comercio_id), ], "atributos_referencia.csv", row.names = FALSE, fileEncoding = "UTF-8", na = "")
    message("atributos_referencia.csv creado con ", nrow(m), " anuncios: llene las columnas *_ref mirando el anuncio.")
  } else message("atributos_referencia.csv ya existe: no se sobrescribe.")
})
