# =============================================================================
# construir_objetos.R  -  Reconstruye TODOS los objetos precalculados del Taller 4
# -----------------------------------------------------------------------------
#   Rscript construir_objetos.R            # un solo comando (desde esta carpeta)
#
# Lee los anuncios ya almacenados en comparador_precios.sqlite (no hace scraping),
# y escribe:
#   - tablas nuevas en la base: documentos_texto, atributos_texto,
#     emparejamientos_auto, grupos_auto, temas, temas_anuncios
#   - objetos/indice_busqueda.rds  (matrices dispersas TF-IDF/BM25/n-gramas,
#     vocabularios, gazetteer y atributos)
#   - objetos/temas.rds            (LSA, silueta por k, terminos por tema)
#   - objetos/gazetteer_marcas.csv, objetos/parametros.json
# La aplicacion llama a construir_objetos() tras cada actualizacion de precios.
# Los estados de los emparejamientos (validada / rechazada) se leen de
# pares_revisados.csv: la revision manual SOBREVIVE a cada reconstruccion.
# =============================================================================

PARAM_TEXTO <- list(
  umbral_pareja = 0.40,   # coseno TF-IDF minimo (justificado en taller_4.qmd)
  k_temas = NULL,         # NULL = menor k con silueta >= 90 % de la maxima en 5:12
  dims_lsa = 12,
  semilla = 7
)

construir_objetos <- function(db_path = "comparador_precios.sqlite",
                              dir_objetos = "objetos",
                              archivo_revisados = "pares_revisados.csv",
                              param = PARAM_TEXTO, verbose = TRUE) {
  if (!exists("normalizar_texto", mode = "function")) source("texto.R", encoding = "UTF-8")
  if (!exists("asegurar_esquema_texto", mode = "function")) source("db.R", encoding = "UTF-8")
  msg <- function(...) if (verbose) cat(format(Sys.time(), "%H:%M:%S"), ..., "\n")
  dir.create(dir_objetos, showWarnings = FALSE)
  t0 <- Sys.time()
  con <- abrir_conexion(db_path)
  on.exit(cerrar_conexion(con), add = TRUE)
  asegurar_esquema_texto(con)
  ahora <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z")

  # ---- 1. corpus: un documento por anuncio ---------------------------------
  corp <- leer_corpus_anuncios(con)
  msg("corpus:", nrow(corp), "anuncios;", sum(contar_excluidos_categoria(con)$excluidos),
      "excluidos por estar fuera de la categoria")

  # ---- 2. gazetteer + atributos --------------------------------------------
  gaz <- construir_gazetteer(corp$producto, corp$marca_campo)
  A <- procesar_anuncios(corp$producto, corp$marca_campo, gaz)
  msg("gazetteer:", length(unique(gaz$clave)), "marcas")

  # anuncios repetidos DENTRO de un comercio: (a) mismo texto normalizado, o (b) casi
  # repetidos: misma marca, tipo, contenido, unidades, kit y variante (la misma
  # presentacion publicada dos veces con otro URL). Se conserva el primero.
  llave <- paste(corp$comercio, A$texto_norm)
  llave2 <- ifelse(is.na(A$marca_clave), paste("unico", seq_len(nrow(A))),
                   paste(corp$comercio, A$marca_clave, A$tipo, A$contenido_valor,
                         A$contenido_unidad, A$n_unidades, A$es_kit, A$variante))
  dup_idx <- duplicated(llave) | duplicated(llave2)
  primero <- ifelse(duplicated(llave), match(llave, llave), match(llave2, llave2))
  dup_de <- ifelse(dup_idx, corp$id_anuncio[primero], NA_character_)

  docs <- data.frame(
    id_anuncio = corp$id_anuncio, comercio = corp$comercio, url = corp$url,
    producto = corp$producto, texto_norm = A$texto_norm, tokens = A$tokens,
    n_tokens = lengths(strsplit(A$tokens, " ")),
    tiene_descripcion = 0L,   # la descripcion no se recolecto en los talleres 1-2
    duplicado_de = dup_de, fecha_proceso = ahora, stringsAsFactors = FALSE)
  attr_df <- data.frame(
    id_anuncio = corp$id_anuncio, marca = A$marca, marca_clave = A$marca_clave,
    tipo = A$tipo, contenido_valor = A$contenido_valor,
    contenido_unidad = A$contenido_unidad, n_unidades = A$n_unidades,
    es_kit = as.integer(A$es_kit), variante = A$variante, fecha_proceso = ahora,
    stringsAsFactors = FALSE)

  # ---- 3. indice de busqueda ------------------------------------------------
  idx <- construir_indice(corp[, c("id_anuncio", "comercio", "url", "producto")], A, gaz)
  idx$comercios <- corp$comercio
  idx$es_dup <- !is.na(dup_de)
  idx$productos <- corp$producto
  msg("indice:", nrow(idx$X), "x", ncol(idx$X), "palabras;", ncol(idx$Xc), "n-gramas de caracteres")

  # ---- 4. emparejamiento automatico ----------------------------------------
  pc <- pares_candidatos(idx, corp$comercio)
  es_dup <- !is.na(dup_de)
  pc <- pc[!(es_dup[pc$i] | es_dup[pc$j]), ]
  sel <- seleccionar_pares(pc, param$umbral_pareja, corp$comercio, usar_reglas = TRUE)
  rev <- if (file.exists(archivo_revisados))
    utils::read.csv(archivo_revisados, stringsAsFactors = FALSE, colClasses = "character") else NULL
  estado <- rep("propuesta", nrow(sel))
  if (!is.null(rev) && nrow(rev)) {
    k_sel <- ifelse(sel$id_a < sel$id_b, paste(sel$id_a, sel$id_b), paste(sel$id_b, sel$id_a))
    k_rev <- ifelse(rev$id_a < rev$id_b, paste(rev$id_a, rev$id_b), paste(rev$id_b, rev$id_a))
    m <- match(k_sel, k_rev)
    estado[!is.na(m)] <- ifelse(rev$decision[m[!is.na(m)]] == "validada", "validada",
                                ifelse(rev$decision[m[!is.na(m)]] == "rechazada", "rechazada", "propuesta"))
  }
  emp <- data.frame(
    id_a = sel$id_a, id_b = sel$id_b,
    comercio_a = corp$comercio[sel$i], comercio_b = corp$comercio[sel$j],
    puntaje = round(sel$coseno, 4),
    metodo = sprintf("tfidf_coseno>=%.2f + reglas(marca,tipo,contenido,unidades,kit,variante)",
                     param$umbral_pareja),
    reciproco = as.integer(sel$reciproco), estado = estado, fecha_proceso = ahora,
    stringsAsFactors = FALSE)
  # pares rechazados por revision que ya no se proponen no se guardan; los que si
  # se proponen conservan su estado
  msg("emparejamientos:", nrow(emp), "(validadas:", sum(emp$estado == "validada"),
      "rechazadas:", sum(emp$estado == "rechazada"), ")")

  # grupos de anuncios equivalentes a partir de pares VALIDADOS
  val <- emp[emp$estado == "validada", ]
  grp <- grupos_desde_pares(corp$id_anuncio, val$id_a, val$id_b)
  # Solo para saber si un grupo ya era un comparable del Taller 2 (y no duplicarlo
  # en la canasta). NO interviene en el emparejamiento: el metodo no lo usa.
  comun_rep <- corp$ref_id_comun
  for (k in which(!is.na(dup_de))) {
    r <- match(dup_de[k], corp$id_anuncio)
    if (is.na(comun_rep[r])) comun_rep[r] <- corp$ref_id_comun[k]
  }
  tam <- table(grp)
  coms <- sort(unique(corp$comercio))
  grupos <- do.call(rbind, lapply(names(tam)[tam > 1], function(g) {
    ix <- which(grp == as.integer(g))
    cm <- corp$comercio[ix]
    completo <- as.integer(all(coms %in% cm) && !any(duplicated(cm)))
    comp <- comun_rep[ix]
    # "nuevo": el grupo no coincide con un comparable ya existente (Taller 2)
    nuevo <- as.integer(!(all(!is.na(comp)) && length(unique(comp)) == 1))
    a1 <- A[ix[1], ]
    et <- paste0("auto: ", paste(na.omit(c(a1$marca, a1$tipo,
            if (!is.na(a1$contenido_valor)) paste0(a1$contenido_valor, a1$contenido_unidad),
            a1$variante)), collapse = " "))
    data.frame(id_anuncio = corp$id_anuncio[ix], id_grupo = paste0("auto-", min(corp$id_anuncio[ix])),
               etiqueta = et, completo = completo, nuevo = nuevo, stringsAsFactors = FALSE)
  }))
  if (is.null(grupos)) grupos <- data.frame(id_anuncio = character(), id_grupo = character(),
                                            etiqueta = character(), completo = integer(), nuevo = integer())
  msg("grupos validados:", length(unique(grupos$id_grupo)), "; completos y nuevos:",
      length(unique(grupos$id_grupo[grupos$completo == 1 & grupos$nuevo == 1])))

  # ---- 5. temas (LSA + K-means) --------------------------------------------
  mt <- matriz_tematica(A$tokens, idx$marcas, min_df = 2)
  lsa <- lsa_ajustar(mt$X, k = param$dims_lsa)
  ks <- 5:12
  sil <- evaluar_k_temas(lsa$Z, ks, semilla = param$semilla)
  k <- if (is.null(param$k_temas)) elegir_k(sil) else param$k_temas
  set.seed(param$semilla)
  km <- stats::kmeans(lsa$Z, centers = k, nstart = 50, iter.max = 200)
  cl <- km$cluster
  # ordenar los temas por tamano para tener ids estables en lo posible
  ord <- order(-table(cl)); cl <- match(cl, ord)
  top <- terminos_tema(mt$X, cl, 8)
  nombres <- vapply(top, function(t) paste(t[1:3], collapse = " / "), character(1))
  temas <- data.frame(id_tema = seq_len(k), nombre = nombres,
                      terminos = vapply(top, paste, character(1), collapse = ", "),
                      n_anuncios = as.integer(table(cl)), stringsAsFactors = FALSE)
  temas_anun <- data.frame(id_anuncio = corp$id_anuncio, id_tema = as.integer(cl),
                           stringsAsFactors = FALSE)
  msg("temas: k =", k, "(silueta", round(max(sil$silueta), 3), ")")

  # ---- 6. persistencia -------------------------------------------------------
  DBI::dbExecute(con, "BEGIN")
  tryCatch({
    reemplazar_tabla(con, "documentos_texto", docs)
    reemplazar_tabla(con, "atributos_texto", attr_df)
    reemplazar_tabla(con, "emparejamientos_auto", emp)
    reemplazar_tabla(con, "grupos_auto", grupos)
    reemplazar_tabla(con, "temas", temas)
    reemplazar_tabla(con, "temas_anuncios", temas_anun)
    DBI::dbExecute(con, "COMMIT")
  }, error = function(e) { DBI::dbExecute(con, "ROLLBACK"); stop(e) })

  saveRDS(idx, file.path(dir_objetos, "indice_busqueda.rds"), compress = "xz")
  saveRDS(list(lsa = lsa, silueta = sil, k = k, cluster = setNames(cl, corp$id_anuncio),
               vocab = mt$vocab,
               terminos = top, ids = corp$id_anuncio),
          file.path(dir_objetos, "temas.rds"), compress = "xz")
  utils::write.csv(gaz, file.path(dir_objetos, "gazetteer_marcas.csv"), row.names = FALSE,
                   fileEncoding = "UTF-8")
  writeLines(jsonlite::toJSON(c(param[!vapply(param, is.null, logical(1))],
        list(construido = ahora, n_anuncios = nrow(corp), k_temas_usado = k)),
        auto_unbox = TRUE, pretty = TRUE),
        file.path(dir_objetos, "parametros.json"))
  msg("listo en", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), "s")
  invisible(list(docs = docs, atributos = attr_df, emparejamientos = emp,
                 grupos = grupos, temas = temas, idx = idx))
}

if (!interactive() && sys.nframe() == 0L) {
  suppressPackageStartupMessages({ library(DBI); library(RSQLite); library(jsonlite) })
  source("texto.R", encoding = "UTF-8")
  source("db.R", encoding = "UTF-8")
  construir_objetos()
}
