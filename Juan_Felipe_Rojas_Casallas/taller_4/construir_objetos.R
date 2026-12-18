# construir_objetos.R - reconstruye todos los objetos del taller 4 con un solo comando
# Juan Felipe Rojas - 2016325
#
# uso (desde la carpeta taller_4):
#   Rscript construir_objetos.R           -> indice, atributos, emparejamiento y temas
#   Rscript construir_objetos.R --temas   -> igual, pero vuelve a ajustar el modelo de temas
#
# la app llama construir_objetos() despues del boton de actualizar

source("db.R")
source("texto.R")

UMBRAL_EMPAREJAMIENTO <- 0.4
K_TEMAS <- 7
MIN_COSENO <- 0.05
MIN_COSENO_CARACTERES <- 0.15

# ean de los json crudos. SOLO se usa como referencia para evaluar el
# emparejamiento, nunca como entrada del metodo
leer_ean_raw <- function(dir_raw = "raw") {
  fs <- list.files(dir_raw, pattern = "\\.json$", recursive = TRUE, full.names = TRUE)
  res <- list()
  for (f in fs) {
    tienda <- basename(dirname(dirname(f)))
    x <- tryCatch(jsonlite::fromJSON(f, simplifyDataFrame = FALSE), error = function(e) list())
    for (p in x) {
      ean <- if (length(p$items) > 0) p$items[[1]]$ean else NULL
      if (is.null(ean) || ean == "") next
      res[[length(res) + 1]] <- data.frame(comercio_id = tienda,
                                           producto_id_comercio = as.character(p$productId),
                                           ean = as.character(ean))
    }
  }
  r <- do.call(rbind, res)
  r <- r[!duplicated(r[, c("comercio_id", "producto_id_comercio")]), ]
  r$anuncio_id <- paste(r$comercio_id, r$producto_id_comercio, sep = ":")
  r
}

texto_presentacion <- function(v, u, n) {
  ifelse(is.na(v), ifelse(!is.na(n) & n > 1, paste(n, "und"), "-"),
         ifelse(!is.na(n) & n > 1 & u != "unidad",
                paste0(n, " x ", round(v / n, 1), " ", u, " (", v, " ", u, ")"),
                paste(v, ifelse(u == "unidad", "und", u))))
}

construir_objetos <- function(con, refit_temas = FALSE, umbral = UMBRAL_EMPAREJAMIENTO, leer_ean = TRUE,
                              dir_obj = "objetos") {
  t0 <- Sys.time()
  if (!dir.exists(dir_obj)) dir.create(dir_obj)
  message("leyendo anuncios y armando el corpus...")
  an <- db_get_anuncios(con)
  cp <- preparar_corpus(an)
  a <- cp$anuncios

  message("indice del buscador...")
  tb <- tokens_busqueda(cp$tokens_titulo, cp$tokens_desc)
  ind <- construir_indice(tb)
  ind_car <- construir_indice_caracteres(tb)
  uni <- ind$vocab[!grepl("_", ind$vocab$termino), ]

  message("emparejamiento...")
  # solo texto y atributos extraidos, nada de ean/sku/comparables
  S <- similitud_titulos(cp$tokens_titulo)
  attr <- data.frame(anuncio_id = a$anuncio_id, comercio_id = a$comercio_id,
                     marca = a$marca_ext, contenido_valor = a$contenido_valor_ext,
                     contenido_unidad = a$contenido_unidad_ext, n_unidades = a$n_unidades_ext,
                     variante = a$variante_ext, forma = a$forma_ext)
  pares <- emparejar(attr, S, umbral = umbral)
  emp <- data.frame(anuncio_a = a$anuncio_id[pares$a], anuncio_b = a$anuncio_id[pares$b],
                    comercio_a = a$comercio_id[pares$a], comercio_b = a$comercio_id[pares$b],
                    puntaje = round(pares$puntaje, 4),
                    metodo = sprintf("coseno tfidf 3-gramas caracteres + reglas, umbral %.2f", umbral),
                    estado = "propuesta")
  emp$clave <- clave_par(emp$anuncio_a, emp$anuncio_b)
  if (file.exists("revision/pares_revisados.csv")) {
    rev <- read.csv("revision/pares_revisados.csv", stringsAsFactors = FALSE)
    rev$clave <- clave_par(rev$anuncio_a, rev$anuncio_b)
    k <- match(emp$clave, rev$clave)
    emp$estado[!is.na(k)] <- ifelse(rev$correcto[k[!is.na(k)]] == 1, "validada", "rechazada")
  }

  message("grupos y temas...")
  # grupos de productos con pares validados
  val <- emp[emp$estado == "validada", ]
  g <- grupos_de_pares(a$anuncio_id, val$anuncio_a, val$anuncio_b)
  grupos <- data.frame(anuncio_id = a$anuncio_id, comercio_id = a$comercio_id,
                       producto_id_comercio = a$producto_id_comercio, g = g)
  n_com <- tapply(grupos$comercio_id, grupos$g, function(z) length(unique(z)))
  grupos <- grupos[grupos$g %in% names(n_com)[n_com >= 2], ]
  grupos$n_comercios <- as.integer(n_com[as.character(grupos$g)])
  # el nombre del grupo sale del anuncio de jumbo o exito (la rebaja no trae tamano en el nombre)
  orden_g <- unique(grupos$g)
  grupos$grupo_id <- sprintf("G%02d", match(grupos$g, orden_g))
  nombre_g <- sapply(orden_g, function(z) {
    ids <- grupos$anuncio_id[grupos$g == z]
    fila <- a[match(ids, a$anuncio_id), ]
    fila <- fila[order(fila$comercio_id != "jumbo", fila$comercio_id != "exito"), ]
    fila$nombre_producto[1]
  })
  grupos$nombre_grupo <- nombre_g[match(grupos$g, orden_g)]
  grupos$g <- NULL

  # temas
  f_temas <- file.path(dir_obj, "modelo_temas.rds")
  toks_t <- tokens_temas(cp$tokens_titulo, cp$marcas_tokens)
  if (refit_temas || !file.exists(f_temas)) {
    modelo <- ajustar_temas(toks_t, k = K_TEMAS)
    modelo$terminos <- terminos_tema(modelo)
    saveRDS(modelo[c("vocab", "idf", "H", "terminos")], f_temas)
  }
  modelo <- readRDS(f_temas)
  a$tema_id <- asignar_temas(modelo, toks_t)$tema
  nombres <- if (file.exists("revision/nombres_temas.csv")) {
    read.csv("revision/nombres_temas.csv", stringsAsFactors = FALSE)
  } else data.frame(tema_id = seq_len(nrow(modelo$H)), nombre = paste("Tema", seq_len(nrow(modelo$H))))
  a$tema <- nombres$nombre[match(a$tema_id, nombres$tema_id)]
  a$tema[is.na(a$tema_id)] <- "Sin texto suficiente"

  # tablas nuevas en la base (los campos originales no se tocan)
  a$presentacion_ext <- texto_presentacion(a$contenido_valor_ext, a$contenido_unidad_ext, a$n_unidades_ext)
  a$precio_unitario <- ifelse(!is.na(a$contenido_valor_ext) & a$contenido_valor_ext > 0,
                              round(a$ultimo_precio / a$contenido_valor_ext, 2), NA)
  a$unidad_pu <- ifelse(is.na(a$contenido_unidad_ext), NA, paste0("COP/", a$contenido_unidad_ext))

  message("guardando tablas en la base...")
  dbBegin(con)
  tryCatch({
    db_guardar_tabla_texto(con, "textos_proc", data.frame(
      anuncio_id = a$anuncio_id, comercio_id = a$comercio_id,
      producto_id_comercio = a$producto_id_comercio, titulo = a$titulo,
      titulo_norm = a$titulo_norm, descripcion_norm = a$descripcion_norm,
      tokens_titulo = a$tokens_titulo, tokens_desc = a$tokens_desc))
    db_guardar_tabla_texto(con, "atributos_texto", data.frame(
      anuncio_id = a$anuncio_id, comercio_id = a$comercio_id,
      producto_id_comercio = a$producto_id_comercio, marca = a$marca_ext,
      contenido_valor = a$contenido_valor_ext, contenido_unidad = a$contenido_unidad_ext,
      n_unidades = a$n_unidades_ext, variante = a$variante_ext, forma = a$forma_ext))
    db_guardar_tabla_texto(con, "emparejamientos_auto", emp[, names(emp) != "clave"])
    db_guardar_tabla_texto(con, "grupos_emparejados", grupos)
    db_guardar_tabla_texto(con, "temas_anuncio", data.frame(
      anuncio_id = a$anuncio_id, tema_id = a$tema_id, tema = a$tema))
    if (leer_ean && dir.exists("raw")) db_guardar_tabla_texto(con, "referencia_ean", leer_ean_raw("raw"))
    dbCommit(con)
  }, error = function(e) {
    dbRollback(con)
    stop(e)
  })

  # objeto que carga la app
  obj <- list(
    anuncios = a[, c("anuncio_id", "comercio_id", "comercio_nombre", "producto_id_comercio",
                     "nombre_producto", "subcategoria", "url", "disponibilidad",
                     "ultimo_precio", "fecha_precio", "marca_ext", "contenido_valor_ext",
                     "contenido_unidad_ext", "n_unidades_ext", "variante_ext",
                     "presentacion_ext", "precio_unitario", "unidad_pu", "tema_id", "tema")],
    vocab = ind$vocab, idf = ind$idf, M_tfidf = ind$M_tfidf, M_bm25 = ind$M_bm25,
    caracteres = ind_car, min_coseno_caracteres = MIN_COSENO_CARACTERES,
    vocab_unigramas = uni, marcas_tokens = cp$marcas_tokens, min_coseno = MIN_COSENO,
    emparejamientos = emp, grupos = grupos, temas_terminos = modelo$terminos,
    temas_nombres = nombres, umbral = umbral, creado = format(Sys.time(), "%Y-%m-%d %H:%M"))
  saveRDS(obj, file.path(dir_obj, "indice.rds"))
  message("objetos listos en ", round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1), " s")
  invisible(obj)
}

if (sys.nframe() == 0) {
  con <- db_connect()
  construir_objetos(con, refit_temas = "--temas" %in% commandArgs(trailingOnly = TRUE))
  db_disconnect(con)
}
