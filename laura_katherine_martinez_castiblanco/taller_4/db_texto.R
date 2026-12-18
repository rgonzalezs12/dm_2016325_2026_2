# db_texto.R · Consultas del Taller 4 (tablas de texto). Todo valor del usuario va como parámetro (?).
FROM_ANUNCIO <- "FROM corpus_anuncios c
  JOIN atributos_texto a ON a.id_anuncio = c.id_anuncio
  JOIN v_ultimo_precio u ON u.comercio || '|' || u.sku_comercio = c.id_anuncio
  LEFT JOIN temas_anuncios t ON t.id_anuncio = c.id_anuncio"
db_buscador_datos <- function(path = DB_PATH) db_q(paste("SELECT c.id_anuncio, c.comercio, c.producto_raw, a.marca,
  a.contenido, a.unidad, a.unidades, u.precio_cop, u.fecha_hora_consulta, u.url_producto, u.es_promocion,
  u.subcategoria, u.marca_estandarizada, t.nombre_tema", FROM_ANUNCIO), path = path)
db_anuncios_lista <- function(path = DB_PATH)
  db_q("SELECT id_anuncio, comercio, producto_raw FROM corpus_anuncios ORDER BY producto_raw, comercio", path = path)
db_anuncio <- function(id_anuncio, path = DB_PATH)
  db_q(paste("SELECT c.id_anuncio, c.comercio, c.producto_raw, a.contenido, a.unidad, u.precio_cop,
    u.fecha_hora_consulta, u.url_producto", FROM_ANUNCIO, "WHERE c.id_anuncio = ?"), list(id_anuncio), path)
# Equivalentes propuestos de un anuncio en los otros comercios (en cualquiera de los dos sentidos del par)
db_equivalentes <- function(id_anuncio, path = DB_PATH)
  db_q("SELECT e.puntaje, e.estado, c.id_anuncio, c.comercio, c.producto_raw, a.contenido, a.unidad,
          u.precio_cop, u.fecha_hora_consulta, u.url_producto
        FROM (SELECT anuncio_b AS otro, puntaje, estado FROM emparejamientos_auto WHERE anuncio_a = ?
              UNION ALL SELECT anuncio_a, puntaje, estado FROM emparejamientos_auto WHERE anuncio_b = ?) e
        JOIN corpus_anuncios c ON c.id_anuncio = e.otro
        JOIN atributos_texto a ON a.id_anuncio = e.otro
        JOIN v_ultimo_precio u ON u.comercio || '|' || u.sku_comercio = e.otro
        ORDER BY e.puntaje DESC", list(id_anuncio, id_anuncio), path)
# Productos con emparejamientos validados en 3 o más comercios, con la forma que usa la canasta
db_grupos_auto <- function(id_corrida, comercios = NULL, path = DB_PATH) {
  sql <- "SELECT 'AUTO|' || g.id_grupo AS clave_producto, g.etiqueta || ' (auto)' AS etiqueta, v.comercio, v.precio_cop
          FROM grupos_emparejados g JOIN v_obs_validas v ON v.comercio || '|' || v.sku_comercio = g.id_anuncio
          WHERE v.id_corrida = ?"
  p <- list(id_corrida)
  if (length(comercios)) { sql <- paste0(sql, " AND v.comercio IN (", marcadores(comercios), ")"); p <- c(p, as.list(comercios)) }
  tryCatch(db_q(sql, p, path), error = function(e)
    data.frame(clave_producto = character(), etiqueta = character(), comercio = character(), precio_cop = numeric()))
}
db_grupos_lista <- function(path = DB_PATH)
  db_q("SELECT id_grupo, etiqueta, n_comercios, COUNT(*) AS anuncios,
          GROUP_CONCAT(DISTINCT SUBSTR(id_anuncio, 1, INSTR(id_anuncio, '|') - 1)) AS comercios
        FROM grupos_emparejados GROUP BY id_grupo, etiqueta, n_comercios ORDER BY etiqueta", path = path)
db_temas_composicion <- function(path = DB_PATH)
  db_q("SELECT COALESCE(t.nombre_tema, 'Sin texto útil') AS tema, c.comercio, COUNT(*) AS n
        FROM corpus_anuncios c LEFT JOIN temas_anuncios t ON t.id_anuncio = c.id_anuncio GROUP BY 1, 2", path = path)
db_temas_cruce <- function(path = DB_PATH)
  db_q("SELECT c.comercio, COALESCE(c.categoria_sitio, '(sin categoría)') AS categoria_sitio,
          COALESCE(t.nombre_tema, 'Sin texto útil') AS tema, COUNT(*) AS n
        FROM corpus_anuncios c LEFT JOIN temas_anuncios t ON t.id_anuncio = c.id_anuncio GROUP BY 1, 2, 3", path = path)
db_temas_precio <- function(path = DB_PATH)   # mediana de COP/L por tema y comercio (solo anuncios en mL)
  db_q("WITH r AS (SELECT t.nombre_tema AS tema, u.comercio, u.precio_por_l AS x,
          ROW_NUMBER() OVER (PARTITION BY t.nombre_tema, u.comercio ORDER BY u.precio_por_l) AS rn,
          COUNT(*) OVER (PARTITION BY t.nombre_tema, u.comercio) AS n
        FROM temas_anuncios t JOIN v_ultimo_precio u ON u.comercio || '|' || u.sku_comercio = t.id_anuncio
        WHERE u.precio_por_l IS NOT NULL AND t.nombre_tema IS NOT NULL)
        SELECT tema, comercio, MAX(n) AS n, ROUND(AVG(x), 0) AS mediana_cop_l FROM r
        WHERE rn IN ((n + 1) / 2, (n + 2) / 2) GROUP BY tema, comercio", path = path)
