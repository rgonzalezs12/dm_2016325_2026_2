# ---- PEGAR AL FINAL DE db.R (Taller 4: corpus de texto) ---------------------------------------
# El SQL de la aplicación vive solo en db.R. Estas funciones leen el corpus a nivel de anuncio.

# Corpus: un anuncio = una fila (sin duplicar por ejecución); solo anuncios de la categoría.
db_corpus_anuncios <- function(ruta = DB_RUTA) {
  db_consultar("SELECT a.anuncio_id, c.nombre AS comercio, a.nombre_original AS nom,
                       a.nombre_sku_original AS sku_nom, a.marca_original AS marca,
                       a.descripcion_original AS des, a.ficha_tecnica_original AS ficha,
                       a.categoria_api AS cat, a.url
                FROM anuncios a JOIN comercios c USING (comercio_id)
                WHERE a.incluido = 1 ORDER BY a.anuncio_id", ruta = ruta)
}

# Anuncios que quedan por fuera (se reportan en el documento)
db_corpus_excluidos <- function(ruta = DB_RUTA) {
  db_consultar("SELECT c.nombre AS comercio, COALESCE(a.motivo_exclusion, '(sin motivo)') AS motivo,
                       COUNT(*) AS anuncios
                FROM anuncios a JOIN comercios c USING (comercio_id)
                WHERE a.incluido = 0 GROUP BY c.nombre, motivo ORDER BY anuncios DESC", ruta = ruta)
}

# REFERENCIA, nunca entrada de un método: EAN y producto comparable de cada anuncio.
db_referencia_anuncios <- function(ruta = DB_RUTA) {
  db_consultar("SELECT anuncio_id, ean, producto_id FROM anuncios WHERE incluido = 1", ruta = ruta)
}

# Último precio observado (no nulo) de cada anuncio, con su fecha y disponibilidad
db_precio_reciente_anuncio <- function(ruta = DB_RUTA) {
  db_consultar("WITH x AS (
                  SELECT o.anuncio_id, o.precio_cop, o.fecha_hora_consulta, o.ejecucion_id, o.estado_disponibilidad,
                         ROW_NUMBER() OVER (PARTITION BY o.anuncio_id ORDER BY o.fecha_hora_consulta DESC) AS rn
                  FROM observaciones o
                  WHERE o.descartada = 0 AND o.precio_cop IS NOT NULL)
                SELECT anuncio_id, precio_cop, fecha_hora_consulta, ejecucion_id, estado_disponibilidad
                FROM x WHERE rn = 1", ruta = ruta)
}

# Atributos extraídos + comercio, categoría del comercio y enlace (para fases 3 a 5 y la app)
db_atributos_texto <- function(ruta = DB_RUTA) {
  db_consultar("SELECT t.*, c.nombre AS comercio, a.nombre_original AS nom, a.categoria_api AS cat, a.url
                FROM atributos_texto t JOIN anuncios a USING (anuncio_id) JOIN comercios c USING (comercio_id)", ruta = ruta)
}
db_pares_auto <- function(ruta = DB_RUTA, estados = c("propuesta", "validada")) {
  db_consultar(sprintf("SELECT par_id, anuncio_a, anuncio_b, puntaje, metodo, estado FROM emparejamientos_auto
                        WHERE estado IN (%s)", marcadores(length(estados))), as.list(estados), ruta)
}
