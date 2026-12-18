# indice.R - Construye las tablas y los objetos precalculados del Taller 4.
#
# La aplicación NO calcula vocabularios ni matrices al buscar: los carga desde
# objetos/modelo_texto.rds. Este módulo los crea a partir de productos.sqlite.
# Lo usan reconstruir.R (un solo comando) y el botón de actualización de la app.
#
# Requiere tener cargados texto.R, db.R y sql_consult.R.

RUTA_MODELO <- file.path("objetos", "modelo_texto.rds")

# ---- 1. Corpus: un documento por anuncio ----------------------------------

# Agrega los anuncios nuevos (los que ya estaban conservan su id) y actualiza
# sus datos descriptivos. Los que no son de la categoría quedan excluido = 1.
sincronizar_anuncios <- function(con) {
  d <- consultar(con,
    "SELECT p.comercio, p.titulo_norm,
            (SELECT COUNT(DISTINCT id_ejecucion) FROM productos q
              WHERE q.comercio = p.comercio AND q.titulo_norm = p.titulo_norm) AS n_ejecuciones,
            (SELECT GROUP_CONCAT(s, ', ') FROM (SELECT DISTINCT subcategoria AS s FROM productos q
              WHERE q.comercio = p.comercio AND q.titulo_norm = p.titulo_norm ORDER BY s)) AS subcategorias,
            p.titulo, p.marca_producto AS marca_sitio, p.subcategoria,
            p.enlace, p.codigo_sitio, p.ean,
            (SELECT MAX(id_presentacion) FROM productos q
              WHERE q.comercio = p.comercio AND q.titulo_norm = p.titulo_norm) AS id_presentacion
     FROM v_ultimo_precio u JOIN productos p USING (id_obs)
     ORDER BY p.comercio, p.subcategoria, p.titulo_norm")
  d$excluido <- as.integer(fuera_de_categoria(d$titulo))
  d$texto_limpio <- limpiar_texto(d$titulo)
  d$tokens <- vapply(tokenizar(d$titulo), paste, "", collapse = " ")

  DBI::dbExecute(con, "INSERT OR IGNORE INTO anuncios (comercio, titulo_norm, titulo) VALUES (?, ?, ?)",
                 params = list(d$comercio, d$titulo_norm, d$titulo))
  DBI::dbExecute(con,
    "UPDATE anuncios SET marca_sitio = ?, subcategoria = ?, subcategorias = ?, enlace = ?,
            codigo_sitio = ?, ean = ?, id_presentacion = ?, n_ejecuciones = ?, excluido = ?,
            texto_limpio = ?, tokens = ?
     WHERE comercio = ? AND titulo_norm = ?",
    params = list(d$marca_sitio, d$subcategoria, d$subcategorias, d$enlace, d$codigo_sitio,
                  d$ean, d$id_presentacion, d$n_ejecuciones, d$excluido, d$texto_limpio,
                  d$tokens, d$comercio, d$titulo_norm))
  invisible(nrow(d))
}

# ---- 2. Referencia para validar y evaluar ---------------------------------

# Pares que se conocen por fuera del método. NUNCA entran a emparejar().
#   comparables: los 8 productos que el estudiante emparejó a mano (Taller 1)
#   codigo:      Carulla y Éxito comparten el código interno del producto
pares_referencia <- function(con) {
  comp <- consultar(con,
    "SELECT a.id_anuncio AS id_a, b.id_anuncio AS id_b, a.id_presentacion
     FROM anuncios a JOIN anuncios b
       ON a.id_presentacion = b.id_presentacion AND a.comercio <> b.comercio
      AND a.id_anuncio < b.id_anuncio
     WHERE a.excluido = 0 AND b.excluido = 0")
  cod <- consultar(con,
    "SELECT a.id_anuncio AS id_a, b.id_anuncio AS id_b, NULL AS id_presentacion
     FROM anuncios a JOIN anuncios b
       ON a.codigo_sitio = b.codigo_sitio AND a.comercio <> b.comercio
      AND a.id_anuncio < b.id_anuncio
     WHERE a.excluido = 0 AND b.excluido = 0")
  comp$origen <- rep("comparables", nrow(comp))
  cod$origen <- rep("codigo", nrow(cod))
  list(comparables = comp, codigo = cod)
}

# Los pares que coinciden con la referencia quedan validados; el resto queda
# como propuesta hasta que el estudiante lo revise. No pisa decisiones manuales.
sembrar_validaciones <- function(con) {
  ref <- pares_referencia(con)
  for (r in list(list(ref$comparables, "correspondencia manual del Taller 1"),
                 list(ref$codigo, "mismo código interno del sitio"))) {
    if (nrow(r[[1]]) == 0) next
    DBI::dbExecute(con,
      "INSERT OR IGNORE INTO validaciones_pares (id_a, id_b, decision, origen, fecha)
       VALUES (?, ?, 'validada', ?, ?)",
      params = list(r[[1]]$id_a, r[[1]]$id_b, rep(r[[2]], nrow(r[[1]])), rep(fecha_hoy(), nrow(r[[1]]))))
  }
}

# ---- 3. Productos que forman los pares ------------------------------------

# Une los pares en productos: si A~B y B~C, los tres son el mismo producto.
# Devuelve id_anuncio y producto (el menor id del conjunto).
componentes <- function(pares) {
  ids <- sort(unique(c(pares$id_a, pares$id_b)))
  raiz <- setNames(ids, ids)
  repeat {
    m <- pmin(raiz[as.character(pares$id_a)], raiz[as.character(pares$id_b)])
    nueva <- raiz
    for (k in seq_along(m)) {
      a <- as.character(pares$id_a[k]); b <- as.character(pares$id_b[k])
      nueva[a] <- min(nueva[a], m[k]); nueva[b] <- min(nueva[b], m[k])
    }
    if (identical(nueva, raiz)) break
    raiz <- nueva
  }
  data.frame(id_anuncio = ids, producto = as.integer(unname(raiz)))
}

# Cuántos productos hay en cada número de comercios según los estados pedidos.
cobertura_productos <- function(con, estados = c("propuesta", "validada")) {
  p <- consultar(con, sprintf("SELECT id_a, id_b FROM emparejamientos_auto WHERE estado IN (%s)",
                              marcadores(length(estados))), as.list(estados))
  if (nrow(p) == 0) return(data.frame(producto = integer(), n_comercios = integer(), comparable = logical()))
  x <- merge(componentes(p), consultar(con, "SELECT id_anuncio, comercio, id_presentacion FROM anuncios"))
  do.call(rbind, lapply(split(x, x$producto), function(g) data.frame(
    producto = g$producto[1], n_comercios = length(unique(g$comercio)),
    n_anuncios = nrow(g), comparable = any(!is.na(g$id_presentacion)))))
}

# Productos nuevos (no eran comparables) con emparejamiento validado en los tres
# comercios: son los que se pueden agregar a la canasta.
actualizar_productos_auto <- function(con) {
  DBI::dbExecute(con, "DELETE FROM productos_auto")
  p <- consultar(con, "SELECT id_a, id_b FROM emparejamientos_auto WHERE estado = 'validada'")
  if (nrow(p) == 0) return(0L)
  rech <- consultar(con, "SELECT id_a, id_b FROM validaciones_pares WHERE decision = 'rechazada'")
  x <- merge(componentes(p), consultar(con,
    "SELECT a.id_anuncio, a.comercio, a.titulo, a.id_presentacion, t.marca, t.contenido_total, t.unidad_medida
     FROM anuncios a JOIN atributos_texto t USING (id_anuncio)"))
  n <- 0L
  for (g in split(x, x$producto)) {
    if (length(unique(g$comercio)) < 3 || anyDuplicated(g$comercio) || any(!is.na(g$id_presentacion))) next
    if (any(rech$id_a %in% g$id_anuncio & rech$id_b %in% g$id_anuncio)) next
    # Nombre: el de Carulla, que siempre trae marca y contenido.
    nombre <- str_squish(g$titulo[g$comercio == "Carulla"][1])
    DBI::dbExecute(con, "INSERT INTO productos_auto (id_producto, producto, id_anuncio) VALUES (?, ?, ?)",
                   params = list(rep(paste0("A", g$producto[1]), nrow(g)), rep(nombre, nrow(g)), g$id_anuncio))
    n <- n + 1L
  }
  n
}

# Decisión del revisor en la app: guarda, propaga y recalcula la canasta.
decidir_par <- function(con, id_a, id_b, decision) {
  DBI::dbWithTransaction(con, {
    db_decidir_par(con, id_a, id_b, decision)
    actualizar_productos_auto(con)
  })
}

# ---- 4. Reconstrucción completa -------------------------------------------

# A partir de la base: corpus, atributos, emparejamientos, grupos y modelo.
# Las tablas derivadas se borran y se vuelven a llenar dentro de una
# transacción; validaciones_pares (las decisiones) se conserva.
reconstruir_texto <- function(ruta = ruta_base(), ruta_modelo = RUTA_MODELO,
                              archivo_nombres = "nombres_grupos.csv", k = K_GRUPOS) {
  t0 <- Sys.time()
  con <- abrir_con(ruta)
  on.exit(cerrar_con(con))
  crear_esquema(con)

  DBI::dbWithTransaction(con, {
    sincronizar_anuncios(con)
    corpus <- db_corpus(con)
    m <- construir_modelo(corpus, archivo_nombres, k)
    pares <- emparejar(m$atributos, m$car$X)

    for (t in c("productos_auto", "anuncios_grupo", "grupos_texto", "emparejamientos_auto", "atributos_texto")) {
      DBI::dbExecute(con, paste("DELETE FROM", t))
    }
    atr <- m$atributos
    atr$marca <- nombre_marca(atr$marca); atr$comercio <- NULL
    DBI::dbAppendTable(con, "atributos_texto", atr[, c("id_anuncio", "marca", "tipo", "contenido_total",
      "unidad_medida", "unidades_paquete", "unidades_declaradas", "es_combo", "variante")])
    if (nrow(pares) > 0) {
      pares$metodo <- METODO_PARES; pares$estado <- "propuesta"
      DBI::dbAppendTable(con, "emparejamientos_auto", pares)
    }
    DBI::dbAppendTable(con, "grupos_texto", m$grupos[, c("grupo", "nombre", "terminos", "n")])
    DBI::dbAppendTable(con, "anuncios_grupo",
                       data.frame(id_anuncio = m$anuncios$id_anuncio, grupo = unname(m$grupo)))
    sembrar_validaciones(con)
    aplicar_validaciones(con)
    n_auto <- actualizar_productos_auto(con)
  })

  dir.create(dirname(ruta_modelo), showWarnings = FALSE, recursive = TRUE)
  saveRDS(m, ruta_modelo)
  list(anuncios = nrow(corpus),
       excluidos = consultar(con, "SELECT COUNT(*) AS n FROM anuncios WHERE excluido = 1")$n,
       pares = nrow(pares), productos_canasta_ampliada = n_auto, grupos = nrow(m$grupos),
       segundos = round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 1))
}
