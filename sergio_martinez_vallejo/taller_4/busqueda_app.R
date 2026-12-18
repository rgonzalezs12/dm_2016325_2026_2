# =============================================================================
# busqueda_app.R — Funciones para el buscador, temas y emparejamiento (Taller 4)
# =============================================================================
suppressPackageStartupMessages({
  library(DBI); library(RSQLite); library(dplyr); library(stringr); library(Matrix)
})

# Cargar objetos precalculados (una sola vez al arrancar la app)
cargar_objetos_t4 <- function(dir = ".") {
  objs_bus <- readRDS(file.path(dir, "objetos_busqueda.rds"))
  objs_tem <- readRDS(file.path(dir, "objetos_temas.rds"))
  list(busqueda = objs_bus, temas = objs_tem)
}

# ---- Precio por unidad de contenido ----------------------------------------
# Devuelve una tabla con el precio unitario normalizado a unidad base
# (mL, g, unidad, hoja, m, oz, etc.). No mezcla unidades distintas.
calcular_precio_unitario <- function(precio, contenido, unidad, n_unidades = NA_integer_) {
  if (is.na(precio) || precio <= 0) return(list(valor = NA_real_, etiqueta = NA_character_))
  # Si hay contenido y unidad, precio por unidad de contenido base
  if (!is.na(contenido) && contenido > 0 && !is.na(unidad) && nzchar(unidad)) {
    u <- tolower(unidad)
    # Normalizar a unidad base
    base <- dplyr::case_when(
      u == "m" ~ "m",
      u == "ml" ~ "mL",
      u == "l" ~ "L",
      u == "g" ~ "g",
      u == "kg" ~ "kg",
      u == "oz" ~ "oz",
      u == "cm" ~ "cm",
      TRUE ~ u
    )
    # Contenido total = contenido * n_unidades (si existe n_unidades)
    mult <- if (!is.na(n_unidades) && n_unidades > 0) n_unidades else 1
    total_cont <- contenido * mult
    valor <- precio / total_cont
    etiqueta <- paste0("COP por ", base)
    return(list(valor = round(valor, 2), etiqueta = etiqueta))
  }
  # Si no hay contenido pero hay n_unidades, precio por unidad
  if (!is.na(n_unidades) && n_unidades > 0) {
    return(list(valor = round(precio / n_unidades, 2), etiqueta = "COP por unidad"))
  }
  list(valor = NA_real_, etiqueta = NA_character_)
}

# ---- Buscador integrado ----------------------------------------------------
# Devuelve data.frame listo para mostrar en DT
buscar_anuncios <- function(consulta, estrategia = "palabras",
                            top_n = 10, objetos = NULL,
                            db_path = "comparador_precios.sqlite") {
  if (is.null(consulta) || trimws(consulta) == "") return(data.frame())
  
  # Corrección ortográfica
  vocab <- objetos$busqueda$vocab
  marcas <- objetos$busqueda$marcas
  corr <- corregir_consulta(consulta, vocab, marcas)
  consulta_usada <- corr$corregida
  
  # Buscar según estrategia
  if (estrategia == "palabras") {
    res <- buscar_coseno(consulta_usada, objetos$busqueda$tfidf_palabras, top_n = top_n)
  } else {
    res <- buscar_coseno_char(consulta_usada, objetos$busqueda$tfidf_char, n = 3, top_n = top_n)
  }
  
  if (nrow(res) == 0) return(data.frame())
  
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  
  # Traer info de corpus + último precio + atributos
  corpus <- dbGetQuery(con, "SELECT comercio, sku, nombre_original, url FROM t4_corpus")
  ult <- dbGetQuery(con, "SELECT comercio, sku, precio AS ultimo_precio, fecha_hora_consulta AS fecha_ultimo_precio FROM v_ultimo_precio")
  attr <- dbGetQuery(con, "SELECT comercio, sku, marca_canonica, contenido, unidad, n_unidades, variante, dimension_cm FROM t4_atributos")
  
  df <- res %>%
    mutate(idx = idx) %>%
    left_join(corpus %>% mutate(row_id = row_number()), by = c("idx" = "row_id")) %>%
    left_join(ult, by = c("comercio","sku")) %>%
    left_join(attr, by = c("comercio","sku")) %>%
    mutate(
      posicion = row_number(),
      puntaje = score
    )
  
  # Precio unitario (vectorizado por fila)
  pu <- lapply(seq_len(nrow(df)), function(i) {
    calcular_precio_unitario(df$ultimo_precio[i], df$contenido[i], df$unidad[i], df$n_unidades[i])
  })
  df$precio_unitario <- vapply(pu, function(x) x$valor, numeric(1))
  df$etiqueta_unidad <- vapply(pu, function(x) ifelse(is.na(x$etiqueta), "", x$etiqueta), character(1))
  
  # Marcar el más barato por unidad de contenido (solo dentro de la misma unidad)
  df <- df %>%
    group_by(unidad) %>%
    mutate(
      es_mas_barato = {
        if (all(is.na(precio_unitario))) {
          rep(FALSE, n())
        } else {
          m <- min(precio_unitario, na.rm = TRUE)
          !is.na(precio_unitario) & precio_unitario == m
        }
      }
    ) %>%
    ungroup()
  
  df %>%
    select(posicion, puntaje, comercio, nombre_original, marca_canonica,
           contenido, unidad, n_unidades, variante,
           ultimo_precio, fecha_ultimo_precio, precio_unitario, etiqueta_unidad,
           es_mas_barato, url) %>%
    arrange(posicion)
}

# ---- Emparejamiento --------------------------------------------------------
# Devuelve los equivalentes propuestos para un anuncio (comercio + sku)
obtener_equivalentes <- function(comercio, sku, db_path = "comparador_precios.sqlite",
                                 umbral = 0.45) {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  
  cand <- dbGetQuery(con, "
    SELECT * FROM t4_candidatos
    WHERE ((com_a = ? AND sku_a = ?) OR (com_b = ? AND sku_b = ?))
      AND puntaje >= ?
  ", params = list(comercio, sku, comercio, sku, umbral))
  
  if (nrow(cand) == 0) return(data.frame())
  
  cand <- cand %>%
    mutate(
      otro_com = ifelse(com_a == comercio & sku_a == sku, com_b, com_a),
      otro_sku = ifelse(com_a == comercio & sku_a == sku, sku_b, sku_a)
    ) %>%
    select(otro_com, otro_sku, puntaje, sim_texto, sim_attr)
  
  corpus <- dbGetQuery(con, "SELECT comercio, sku, nombre_original, url FROM t4_corpus")
  ult <- dbGetQuery(con, "SELECT comercio, sku, precio AS ultimo_precio, fecha_hora_consulta AS fecha_ultimo_precio FROM v_ultimo_precio")
  attr <- dbGetQuery(con, "SELECT comercio, sku, marca_canonica, contenido, unidad, n_unidades, variante FROM t4_atributos")
  
  res <- cand %>%
    left_join(corpus, by = c("otro_com" = "comercio", "otro_sku" = "sku")) %>%
    left_join(ult, by = c("otro_com" = "comercio", "otro_sku" = "sku")) %>%
    left_join(attr, by = c("otro_com" = "comercio", "otro_sku" = "sku")) %>%
    mutate(estado = "propuesta")
  
  pu <- lapply(seq_len(nrow(res)), function(i) {
    calcular_precio_unitario(res$ultimo_precio[i], res$contenido[i], res$unidad[i], res$n_unidades[i])
  })
  res$precio_unitario <- vapply(pu, function(x) x$valor, numeric(1))
  res$etiqueta_unidad <- vapply(pu, function(x) ifelse(is.na(x$etiqueta), "", x$etiqueta), character(1))
  
  res %>%
    select(otro_com, otro_sku, nombre_original, marca_canonica,
           contenido, unidad, n_unidades, ultimo_precio, fecha_ultimo_precio,
           precio_unitario, etiqueta_unidad, puntaje, sim_texto, sim_attr, estado, url) %>%
    arrange(desc(puntaje))
}

# ---- Temas -----------------------------------------------------------------
obtener_temas_resumen <- function(db_path = "comparador_precios.sqlite") {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  
  docs <- dbGetQuery(con, "SELECT tema_id, tema_nombre, comercio, sku FROM t4_temas_docs")
  ult <- dbGetQuery(con, "SELECT comercio, sku, precio FROM v_ultimo_precio")
  
  docs %>%
    left_join(ult, by = c("comercio","sku")) %>%
    group_by(tema_id, tema_nombre) %>%
    summarise(n_anuncios = n(),
              n_comercios = n_distinct(comercio),
              precio_mediano = median(precio, na.rm = TRUE),
              precio_promedio = mean(precio, na.rm = TRUE),
              .groups = "drop") %>%
    arrange(tema_id)
}

obtener_temas_por_comercio <- function(db_path = "comparador_precios.sqlite") {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  dbGetQuery(con, "
    SELECT tema_nombre, comercio, COUNT(*) AS n
    FROM t4_temas_docs
    GROUP BY tema_nombre, comercio
    ORDER BY tema_nombre, comercio
  ")
}