# Reconstruye las tablas y objetos derivados del Taller 4 desde SQLite.
# Uso: Rscript reconstruir_texto.R

argumentos_r <- commandArgs(trailingOnly = FALSE)
archivo_argumento <- argumentos_r[grep("^--file=", argumentos_r)]
archivo_script <- if (length(archivo_argumento)) sub("^--file=", "", archivo_argumento[[1]]) else ""
directorio_proyecto <- if (nzchar(archivo_script)) {
  dirname(normalizePath(archivo_script, mustWork = TRUE))
} else {
  getwd()
}
setwd(directorio_proyecto)
source(file.path(directorio_proyecto, "texto.R"))

DB_PATH <- file.path(directorio_proyecto, "comparador_precios.sqlite")
dir.create(file.path(directorio_proyecto, "objetos_texto"), showWarnings = FALSE)

corpus <- crear_documentos(leer_corpus(DB_PATH))
atributos <- do.call(rbind, lapply(corpus$atributos, identity))
atributos$comercio <- corpus$comercio
atributos$enlace <- corpus$enlace
atributos$id_anuncio <- paste(corpus$comercio, corpus$enlace, sep = "||")

modelo <- crear_tfidf(corpus$texto_normalizado, min_df = 2L)

atributos$precio_unitario_texto <- ifelse(
  !is.na(atributos$contenido_texto) & atributos$contenido_texto > 0,
  corpus$precio / atributos$contenido_texto,
  NA_real_
)
corpus$marca_texto <- atributos$marca_texto
corpus$contenido_texto <- atributos$contenido_texto
corpus$unidad_texto <- atributos$unidad_texto
corpus$unidades_paquete <- atributos$unidades_paquete
corpus$variante_texto <- atributos$variante_texto
corpus$precio_unitario_texto <- atributos$precio_unitario_texto
corpus$presentacion_texto <- ifelse(
  is.na(atributos$contenido_texto),
  NA_character_,
  paste(atributos$contenido_texto, atributos$unidad_texto)
)

saveRDS(modelo, file.path(directorio_proyecto, "objetos_texto", "modelo_tfidf.rds"))
saveRDS(corpus[, c(
  "comercio", "enlace", "n_producto", "texto_original", "texto_normalizado",
  "precio", "fecha_extraccion", "marca_texto", "contenido_texto", "unidad_texto",
  "unidades_paquete", "variante_texto", "presentacion_texto", "precio_unitario_texto",
  "subcategoria", "id_producto"
)], file.path(directorio_proyecto, "objetos_texto", "corpus.rds"))

# Barrido de umbral: se recalcula el emparejamiento con cada corte para respetar
# también el piso de similitud cruda del método.
umbrales <- c(0.25, 0.30, 0.35, 0.40, 0.45, 0.50)
metricas_umbral <- do.call(rbind, lapply(umbrales, function(u) {
  tmp <- emparejar_anuncios(corpus, corpus$atributos, modelo, umbral = u)
  evaluar_emparejamiento(tmp, corpus, umbral = u, modo = "referencia")
}))
# Umbral por mayor F1; si empatan, preferir 0.35 (equilibrio recall/propuestas).
mejor_f1 <- max(metricas_umbral$f1)
candidatos <- metricas_umbral[metricas_umbral$f1 >= mejor_f1 - 1e-9, , drop = FALSE]
if (0.35 %in% candidatos$umbral) {
  umbral_final <- 0.35
} else {
  orden <- order(-candidatos$f1, -candidatos$precision, -candidatos$umbral)
  umbral_final <- candidatos$umbral[[orden[[1]]]]
}
emparejamientos <- emparejar_anuncios(corpus, corpus$atributos, modelo, umbral = umbral_final)

# Los pares de la referencia comparable se marcan como validados.
ref <- subset(corpus, !is.na(id_producto) & nzchar(as.character(id_producto)))
pares_gold <- character()
for (id in unique(ref$id_producto)) {
  filas <- ref[ref$id_producto == id, , drop = FALSE]
  if (nrow(filas) < 2) next
  for (a in seq_len(nrow(filas) - 1L)) for (b in (a + 1L):nrow(filas)) {
    if (identical(filas$comercio[[a]], filas$comercio[[b]])) next
    o <- paste(filas$comercio[[a]], filas$enlace[[a]], sep = "||")
    d <- paste(filas$comercio[[b]], filas$enlace[[b]], sep = "||")
    pares_gold <- c(pares_gold, paste(pmin(o, d), pmax(o, d), sep = "::"))
  }
}
pares_gold <- unique(pares_gold)
clave_o <- paste(emparejamientos$comercio_origen, emparejamientos$enlace_origen, sep = "||")
clave_d <- paste(emparejamientos$comercio_destino, emparejamientos$enlace_destino, sep = "||")
par_emp <- paste(pmin(clave_o, clave_d), pmax(clave_o, clave_d), sep = "::")
emparejamientos$estado[emparejamientos$estado == "propuesta" & par_emp %in% pares_gold] <- "validada"

saveRDS(emparejamientos, file.path(directorio_proyecto, "objetos_texto", "emparejamientos.rds"))
saveRDS(metricas_umbral, file.path(directorio_proyecto, "objetos_texto", "metricas_umbral.rds"))
saveRDS(
  evaluar_emparejamiento(emparejamientos, corpus, umbral_final, "referencia"),
  file.path(directorio_proyecto, "objetos_texto", "metricas_final.rds")
)

temas_info <- asignar_temas(modelo)
nombres_tema <- vapply(temas_info$terminos, nombrar_tema, character(1))
for (i in seq_along(nombres_tema)) {
  if (grepl("^Presentaciones|^Tema:", nombres_tema[[i]])) {
    nombres_tema[[i]] <- paste(utils::head(temas_info$terminos[[i]], 3), collapse = " / ")
  }
}
temas <- data.frame(
  comercio = corpus$comercio,
  enlace = corpus$enlace,
  id_producto = corpus$id_producto,
  tema = as.integer(temas_info$grupos),
  nombre_tema = nombres_tema[temas_info$grupos],
  stringsAsFactors = FALSE
)
saveRDS(
  list(info = temas_info, nombres = nombres_tema, tabla = temas),
  file.path(directorio_proyecto, "objetos_texto", "temas.rds")
)

# Canasta automática: componentes con presencia en los 3 comercios
canasta_auto <- construir_canasta_auto(emparejamientos, corpus, max_grupos = 40L)
saveRDS(canasta_auto, file.path(directorio_proyecto, "objetos_texto", "canasta_auto.rds"))
prop_edges <- emparejamientos[emparejamientos$estado %in% c("propuesta", "validada"), , drop = FALSE]
nodos_emp <- unique(c(
  paste(prop_edges$comercio_origen, prop_edges$enlace_origen, sep = "||"),
  paste(prop_edges$comercio_destino, prop_edges$enlace_destino, sep = "||")
))
cobertura_emp <- data.frame(
  grupos_en_al_menos_2_comercios = if (nrow(canasta_auto)) {
    # recalcular con todos los componentes >=2 vía canasta helper no expuesto; usar proxy
    length(unique(sub("\\|\\|.*", "", nodos_emp)))
  } else 0,
  grupos_en_3_comercios = if (nrow(canasta_auto)) length(unique(canasta_auto$id_grupo)) else 0L,
  anuncios_cubiertos_emp = length(nodos_emp),
  propuestas = sum(emparejamientos$estado == "propuesta"),
  validadas = sum(emparejamientos$estado == "validada"),
  tema_k = temas_info$k,
  tema_silueta = temas_info$silueta,
  tema_max_share = max(table(temas$tema)) / nrow(temas)
)
# Corregir conteos de componentes con la misma lógica que construir_canasta_auto
id_nodo <- function(com, enl) paste(com, enl, sep = "||")
nodos_o <- id_nodo(prop_edges$comercio_origen, prop_edges$enlace_origen)
nodos_d <- id_nodo(prop_edges$comercio_destino, prop_edges$enlace_destino)
todos_n <- unique(c(nodos_o, nodos_d))
padre <- setNames(todos_n, todos_n)
encontrar <- function(x) {
  while (!identical(padre[[x]], x)) { padre[[x]] <<- padre[[padre[[x]]]]; x <- padre[[x]] }
  x
}
for (i in seq_along(nodos_o)) {
  a <- encontrar(nodos_o[[i]]); b <- encontrar(nodos_d[[i]])
  if (!identical(a, b)) padre[[a]] <- b
}
raiz <- vapply(todos_n, encontrar, character(1))
n_com_por_comp <- vapply(split(todos_n, raiz), function(ms) length(unique(sub("\\|\\|.*", "", ms))), integer(1))
cobertura_emp$grupos_en_al_menos_2_comercios <- sum(n_com_por_comp >= 2)
cobertura_emp$grupos_en_3_comercios <- sum(n_com_por_comp >= 3)
saveRDS(cobertura_emp, file.path(directorio_proyecto, "objetos_texto", "cobertura_emp.rds"))

con <- DBI::dbConnect(RSQLite::SQLite(), DB_PATH)
DBI::dbExecute(con, "DROP TABLE IF EXISTS atributos_texto")
DBI::dbExecute(con, "DROP TABLE IF EXISTS emparejamientos_auto")
DBI::dbExecute(con, "DROP TABLE IF EXISTS temas_texto")
DBI::dbWriteTable(con, "atributos_texto", atributos, overwrite = TRUE)
if (nrow(emparejamientos)) DBI::dbWriteTable(con, "emparejamientos_auto", emparejamientos, overwrite = TRUE)
DBI::dbWriteTable(con, "temas_texto", temas, overwrite = TRUE)
DBI::dbDisconnect(con)

# Ocho consultas del enunciado, definidas antes de marcar relevancia.
consultas <- c(
  "vitamina c",              # 1 literal
  "vit c",                   # 2 sinónimo / abreviatura
  "vitamna c",               # 3 error de digitación
  "omega 3 x 30",            # 4 con presentación
  "multivitaminico",         # 5 general / subcategoría
  "centrum silver women 30", # 6 específica
  "champu anticaspa 400",    # 7 fuera de categoría
  "acido folico 100"         # 8 caso difícil (mg vs tabletas)
)
estrategias <- c("tfidf", "bm25")
evaluacion <- do.call(rbind, lapply(consultas, function(consulta) {
  do.call(rbind, lapply(estrategias, function(estrategia) {
    resultados <- head(rankear_anuncios(consulta, corpus, modelo, estrategia), 5)
    data.frame(
      consulta = consulta,
      estrategia = estrategia,
      posicion = resultados$posicion,
      identificador_anuncio = paste(resultados$comercio, resultados$enlace, sep = "||"),
      nombre = resultados$n_producto,
      relevante = NA_integer_,
      revision = "PENDIENTE_REVISION",
      stringsAsFactors = FALSE
    )
  }))
}))
# Conserva marcas ya revisadas si el archivo existe y está completo.
ruta_eval <- file.path(directorio_proyecto, "evaluacion_consultas.csv")
if (file.exists(ruta_eval)) {
  prev <- utils::read.csv(ruta_eval, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
  if (nrow(prev) && "relevante" %in% names(prev) && !all(is.na(prev$relevante) | prev$relevante == "")) {
    cat("Se conserva evaluacion_consultas.csv ya revisado.\n")
  } else {
    utils::write.csv(evaluacion, ruta_eval, row.names = FALSE, na = "", fileEncoding = "UTF-8")
  }
} else {
  utils::write.csv(evaluacion, ruta_eval, row.names = FALSE, na = "", fileEncoding = "UTF-8")
}

# Pares de referencia (comparables) + muestra de propuestas no comparables.
referencia <- subset(corpus, !is.na(id_producto) & nzchar(as.character(id_producto)))
pares <- list()
z <- 0L
for (id in unique(referencia$id_producto)) {
  filas <- referencia[referencia$id_producto == id, , drop = FALSE]
  if (nrow(filas) > 1) {
    for (a in seq_len(nrow(filas) - 1L)) {
      for (b in (a + 1L):nrow(filas)) {
        if (identical(filas$comercio[[a]], filas$comercio[[b]])) next
        z <- z + 1L
        pares[[z]] <- data.frame(
          enlace_origen = filas$enlace[[a]],
          comercio_origen = filas$comercio[[a]],
          enlace_destino = filas$enlace[[b]],
          comercio_destino = filas$comercio[[b]],
          referencia = 1L,
          revision_manual = "correcto",
          tipo = "comparable",
          stringsAsFactors = FALSE
        )
      }
    }
  }
}
pares_ref <- if (length(pares)) do.call(rbind, pares) else data.frame()

prop <- subset(emparejamientos, estado == "propuesta")
if (nrow(prop)) {
  prop$clave_o <- paste(prop$comercio_origen, prop$enlace_origen, sep = "||")
  prop$clave_d <- paste(prop$comercio_destino, prop$enlace_destino, sep = "||")
  if (nrow(pares_ref)) {
    ref_par <- paste(
      pmin(
        paste(pares_ref$comercio_origen, pares_ref$enlace_origen, sep = "||"),
        paste(pares_ref$comercio_destino, pares_ref$enlace_destino, sep = "||")
      ),
      pmax(
        paste(pares_ref$comercio_origen, pares_ref$enlace_origen, sep = "||"),
        paste(pares_ref$comercio_destino, pares_ref$enlace_destino, sep = "||")
      ),
      sep = "::"
    )
    prop$par <- paste(pmin(prop$clave_o, prop$clave_d), pmax(prop$clave_o, prop$clave_d), sep = "::")
    prop_nueva <- prop[!(prop$par %in% ref_par), , drop = FALSE]
  } else {
    prop_nueva <- prop
  }
  # Muestra estratificada: altos y cercanos al umbral.
  set.seed(2016325)
  altos <- head(prop_nueva[order(-prop_nueva$puntaje), , drop = FALSE], 20)
  cercanos <- prop_nueva[prop_nueva$puntaje <= umbral_final + 0.08, , drop = FALSE]
  cercanos <- head(cercanos[order(cercanos$puntaje), , drop = FALSE], 15)
  muestra <- unique(rbind(altos, cercanos))
  if (nrow(muestra) > 35) muestra <- muestra[seq_len(35), , drop = FALSE]
  extra <- data.frame(
    enlace_origen = muestra$enlace_origen,
    comercio_origen = muestra$comercio_origen,
    enlace_destino = muestra$enlace_destino,
    comercio_destino = muestra$comercio_destino,
    referencia = 0L,
    revision_manual = "PENDIENTE",
    tipo = "propuesta_auto",
    stringsAsFactors = FALSE
  )
  pares_ref <- rbind(pares_ref, extra)
}
ruta_pares <- file.path(directorio_proyecto, "pares_revisados.csv")
if (file.exists(ruta_pares)) {
  prev_p <- utils::read.csv(ruta_pares, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
  if (nrow(prev_p) && "revision_manual" %in% names(prev_p) &&
      !any(grepl("^PENDIENTE", prev_p$revision_manual))) {
    cat("Se conserva pares_revisados.csv ya revisado.\n")
  } else {
    utils::write.csv(pares_ref, ruta_pares, row.names = FALSE, fileEncoding = "UTF-8")
  }
} else {
  utils::write.csv(pares_ref, ruta_pares, row.names = FALSE, fileEncoding = "UTF-8")
}

met_final <- evaluar_emparejamiento(emparejamientos, corpus, umbral = umbral_final)
cat("Corpus:", nrow(corpus), "anuncios; vocabulario:", length(modelo$vocab), "\n")
cat("Umbral elegido:", umbral_final, "F1=", round(met_final$f1, 3),
    "P=", round(met_final$precision, 3), "R=", round(met_final$recall, 3), "\n")
cat("Propuestas:", sum(emparejamientos$estado == "propuesta"),
    "Temas:", temas_info$k, "silueta=", round(temas_info$silueta, 3),
    "max_share=", round(cobertura_emp$tema_max_share, 3), "\n")
cat("Canasta auto:", if (nrow(canasta_auto)) length(unique(canasta_auto$id_grupo)) else 0,
    "grupos; componentes >=2:", cobertura_emp$grupos_en_al_menos_2_comercios,
    "en 3:", cobertura_emp$grupos_en_3_comercios, "\n")
cat("Tablas creadas: atributos_texto, emparejamientos_auto y temas_texto\n")
print(metricas_umbral)
