# =============================================================================
# crear_evaluacion_consultas.R  -  Marcas de relevancia (Taller 4, seccion 8)
# -----------------------------------------------------------------------------
# Para cada consulta de consultas_evaluacion.csv y cada estrategia se corren los
# primeros 5 resultados y se anota si son relevantes SEGUN EL CRITERIO ESCRITO
# (consultas_evaluacion.csv, columna criterio_relevancia, definido antes de ver
# los resultados). Las marcas de abajo (`relevantes`) son los id_anuncio que, tras
# leer el nombre de cada resultado, cumplen el criterio de esa consulta; el
# resto de los resultados devueltos se marca 0. Si cambian los datos o el
# metodo, hay que REVISAR de nuevo (el script avisa de resultados sin revisar).
#   Rscript crear_evaluacion_consultas.R
# Salidas: evaluacion_consultas.csv (consulta, estrategia, posicion, id_anuncio,
# relevante) y evaluacion_consultas_detalle.csv (con nombre y puntaje).
# =============================================================================
source("texto.R", encoding = "UTF-8")
idx <- readRDS("objetos/indice_busqueda.rds")
q <- read.csv("consultas_evaluacion.csv", stringsAsFactors = FALSE)

# id_anuncio relevantes por consulta (revision manual de los nombres)
relevantes <- list(
  Q01 = c("36", "124", "186"),
  Q02 = c("30", "123", "36", "28", "133", "115"),
  Q03 = c("250", "91", "251", "249", "229", "93"),
  Q04 = c("36", "124", "186"),
  Q05 = c("145", "244", "152", "228", "75", "71"),
  Q06 = c("86", "237", "148", "238", "149", "94", "89", "157", "239", "88"),
  Q07 = c("34", "140", "199"),
  Q08 = character(),
  Q09 = character(),
  Q10 = c("96", "108", "1"),
  Q11 = c("61", "139", "188", "62", "204"),
  Q12 = c("106", "107", "2", "16"))
# resultados ya revisados (todo lo que puede aparecer en el top 5)
revisados <- list(
  Q01 = c("36","30","123","35","398","34","140","199","124","186"),
  Q02 = c("30","123","36","28","133","115"),
  Q03 = c("250","91","251","249","229","93"),
  Q04 = c("36","30","123","35","398","34","140","199","124","186"),
  Q05 = c("145","244","152","228","75","71"),
  Q06 = c("86","237","148","238","149","94","89","157","239","88"),
  Q07 = c("34","140","199","398","161","42","43","64"),
  Q08 = character(),
  Q09 = c("39","36","125","185","398","58","34","42"),
  Q10 = c("96","108","1","3","173","169"),
  Q11 = c("61","139","188","62","59","204"),
  Q12 = c("106","107","2","16","101"))

filas <- list()
for (i in seq_len(nrow(q))) for (e in names(ESTRATEGIAS)) {
  r <- buscar_anuncios(q$consulta[i], idx, e, k = 5)$resultados
  if (!nrow(r)) next
  sin_revisar <- setdiff(r$id_anuncio, revisados[[q$id[i]]])
  if (length(sin_revisar))
    stop("Resultados sin revisar en ", q$id[i], " / ", e, ": ", paste(sin_revisar, collapse = ", "))
  filas[[length(filas) + 1]] <- data.frame(
    id_consulta = q$id[i], consulta = q$consulta[i], estrategia = e,
    posicion = r$posicion, id_anuncio = r$id_anuncio,
    relevante = as.integer(r$id_anuncio %in% relevantes[[q$id[i]]]),
    puntaje = r$puntaje, nombre = idx$productos[match(r$id_anuncio, idx$ids)],
    stringsAsFactors = FALSE)
}
det <- do.call(rbind, filas)
write.csv(det[, c("consulta", "estrategia", "posicion", "id_anuncio", "relevante")],
          "evaluacion_consultas.csv", row.names = FALSE, fileEncoding = "UTF-8")
write.csv(det, "evaluacion_consultas_detalle.csv", row.names = FALSE, fileEncoding = "UTF-8")
cat(nrow(det), "filas escritas\n")
