# esquema_taller4.R -- Taller 4, Minería de Datos
# Migración idempotente: SOLO agrega tablas e índices (no toca nada de los talleres anteriores).
# Uso:  source("esquema_taller4.R"); migrar_esquema_t4("comparador_precios.sqlite")

suppressPackageStartupMessages({ library(DBI); library(RSQLite) })

SQL_TABLAS_T4 <- c("
CREATE TABLE IF NOT EXISTS atributos_texto (
  anuncio_id          INTEGER PRIMARY KEY REFERENCES anuncios(anuncio_id),
  texto_nombre        TEXT,      -- nombre (+ nombre del SKU si aporta); el original NO se modifica
  texto_norm          TEXT,      -- normalizado, sin palabras vacías
  marca               TEXT,
  marca_clave         TEXT,
  marca_fuente        TEXT,      -- 'campo' (marca del comercio, unificada) o 'texto' (hallada en el nombre)
  tipo                TEXT,
  contenido_unitario  REAL,
  unidad              TEXT,      -- ml, g, und
  n_unidades          INTEGER,
  contenido_total     REAL,
  es_kit              INTEGER,
  promo_nxm           INTEGER,
  fuente_contenido    TEXT,      -- nombre, ficha, descripcion, inferido, pack
  contenido_inferido  INTEGER,
  medidas_multiples   INTEGER,
  tono                TEXT,
  color               TEXT,
  variante            TEXT,
  version_reglas      TEXT,
  fecha_calculo       TEXT
)", "
CREATE TABLE IF NOT EXISTS emparejamientos_auto (
  par_id        INTEGER PRIMARY KEY AUTOINCREMENT,
  anuncio_a     INTEGER NOT NULL REFERENCES anuncios(anuncio_id),
  anuncio_b     INTEGER NOT NULL REFERENCES anuncios(anuncio_id),
  puntaje       REAL NOT NULL,
  metodo        TEXT NOT NULL,
  estado        TEXT NOT NULL DEFAULT 'propuesta' CHECK (estado IN ('propuesta','validada','rechazada')),
  fecha_calculo TEXT,
  UNIQUE (anuncio_a, anuncio_b, metodo)
)")

SQL_INDICES_T4 <- c(
  "CREATE INDEX IF NOT EXISTS idx_atr_marca ON atributos_texto(marca_clave)",
  "CREATE INDEX IF NOT EXISTS idx_emp_a ON emparejamientos_auto(anuncio_a)",
  "CREATE INDEX IF NOT EXISTS idx_emp_b ON emparejamientos_auto(anuncio_b)")

aplicar_migracion_t4 <- function(con) {
  dbWithTransaction(con, {
    for (s in SQL_TABLAS_T4)  dbExecute(con, s)
    for (s in SQL_INDICES_T4) dbExecute(con, s)
  })
  invisible(TRUE)
}

migrar_esquema_t4 <- function(ruta_db = "comparador_precios.sqlite") {
  con <- dbConnect(SQLite(), ruta_db); on.exit(dbDisconnect(con))
  aplicar_migracion_t4(con)
  invisible(ruta_db)
}

# Reemplaza TODA la tabla atributos_texto (se recalcula completa; el corpus es pequeño)
guardar_atributos_texto <- function(ruta_db, atributos) {
  con <- dbConnect(SQLite(), ruta_db); on.exit(dbDisconnect(con))
  aplicar_migracion_t4(con)
  cols <- dbListFields(con, "atributos_texto")
  atributos$fecha_calculo <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z", tz = "America/Bogota")
  for (l in c("es_kit", "promo_nxm", "contenido_inferido", "medidas_multiples")) atributos[[l]] <- as.integer(atributos[[l]])
  dbWithTransaction(con, {
    dbExecute(con, "DELETE FROM atributos_texto")
    dbWriteTable(con, "atributos_texto", atributos[, cols], append = TRUE)
  })
  invisible(nrow(atributos))
}

# Guarda las propuestas del método (puntaje >= umbral). Conserva las filas ya validadas/rechazadas a mano.
guardar_emparejamientos <- function(ruta_db, pares, metodo, umbral) {
  con <- dbConnect(SQLite(), ruta_db); on.exit(dbDisconnect(con))
  aplicar_migracion_t4(con)
  p <- pares[pares$puntaje >= umbral, ]
  p$a <- pmin(p$anuncio_a, p$anuncio_b); p$b <- pmax(p$anuncio_a, p$anuncio_b)
  ahora <- format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z", tz = "America/Bogota")
  dbWithTransaction(con, {
    dbExecute(con, "DELETE FROM emparejamientos_auto WHERE metodo = ? AND estado = 'propuesta'", params = list(metodo))
    if (nrow(p)) dbExecute(con, "INSERT OR IGNORE INTO emparejamientos_auto (anuncio_a, anuncio_b, puntaje, metodo, estado, fecha_calculo)
                                 VALUES (?,?,?,?, 'propuesta', ?)",
                           params = list(p$a, p$b, p$puntaje, rep(metodo, nrow(p)), rep(ahora, nrow(p))))
  })
  invisible(nrow(p))
}

# Aplica tus revisiones manuales: CSV con anuncio_a, anuncio_b y mismo_producto (1 = validada, 0 = rechazada)
aplicar_revision_pares <- function(ruta_db, csv, metodo = "tfidf_reglas_v1") {
  r <- read.csv(csv, fileEncoding = "UTF-8", stringsAsFactors = FALSE)
  r <- r[r$mismo_producto %in% c(0, 1), ]
  con <- dbConnect(SQLite(), ruta_db); on.exit(dbDisconnect(con))
  for (k in seq_len(nrow(r)))
    dbExecute(con, "UPDATE emparejamientos_auto SET estado = ? WHERE anuncio_a = ? AND anuncio_b = ? AND metodo = ?",
              params = list(ifelse(r$mismo_producto[k] == 1, "validada", "rechazada"),
                            min(r$anuncio_a[k], r$anuncio_b[k]), max(r$anuncio_a[k], r$anuncio_b[k]), metodo))
  invisible(nrow(r))
}
