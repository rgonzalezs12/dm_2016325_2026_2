# =======================================================================
# db.R - Capa de Acceso a Datos (Taller 2 corregido + soporte Taller 4)
# Propósito: Gestiona la conexión controlada a SQLite, crea tablas de
#            trazabilidad (`correcciones`, `ejecuciones`, `rechazos`),
#            índices y restricciones de unicidad, vistas SQL (`v_comparables`,
#            `v_ultimo_precio`, `v_cambios_precio`, `v_ultimo_precio_todos`)
#            y funciones parametrizadas seguras para Shiny y Quarto.
# =======================================================================

library(DBI)
library(RSQLite)
library(glue)
library(dplyr)

DB_PATH <- "comparador_precios.sqlite"

# Paleta institucional fija por comercio para todos los gráficos (Taller 2 y Taller 4)
PALETA_COMERCIOS <- c(
  "Exito"    = "#F5B700",
  "Olimpica" = "#D62828",
  "Jumbo"    = "#2A9D8F"
)

color_comercio <- function(comercios_vec) {
  cols <- unname(PALETA_COMERCIOS[as.character(comercios_vec)])
  cols[is.na(cols)] <- "#64748B"
  cols
}

# =======================================================================
# VALIDACIÓN ESTRICTA DE TEXTO DE ENTRADA (Seguridad / Anti-inyección)
# =======================================================================
validar_texto_busqueda <- function(texto, max_len = 120L) {
  if (is.null(texto) || length(texto) == 0 || is.na(texto[1])) {
    return(list(valido = TRUE, limpio = "", vacio = TRUE, mensaje = NULL))
  }
  txt <- as.character(texto[1])
  # Remover caracteres de control ASCII (0x00-0x1F y 0x7F)
  txt <- gsub("[[:cntrl:]]", " ", txt)
  txt <- trimws(gsub("\\s+", " ", txt))

  if (nchar(txt) == 0) {
    return(list(valido = TRUE, limpio = "", vacio = TRUE, mensaje = NULL))
  }
  if (nchar(txt) > max_len) {
    return(list(
      valido = FALSE,
      limpio = substr(txt, 1, max_len),
      vacio  = FALSE,
      mensaje = sprintf("La consulta excede el límite permitido de %d caracteres.", max_len)
    ))
  }
  list(valido = TRUE, limpio = txt, vacio = FALSE, mensaje = NULL)
}

# =======================================================================
# FUNCIÓN DE CONEXIÓN Y CREACIÓN DE ESTRUCTURA ADITIVA
# =======================================================================
.DB_INICIALIZADAS <- new.env(parent = emptyenv())

conectar_db <- function(ruta_db = DB_PATH, forzar_init = FALSE) {
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  dbExecute(con, "PRAGMA foreign_keys = ON")

  clave_db <- normalizePath(ruta_db, mustWork = FALSE)
  if (!isTRUE(forzar_init) && exists(clave_db, envir = .DB_INICIALIZADAS, inherits = FALSE)) {
    return(con)
  }

  # --- 1. TABLA DE CORRECCIONES ---
  dbExecute(con, "
    CREATE TABLE IF NOT EXISTS correcciones (
      id_correccion INTEGER PRIMARY KEY AUTOINCREMENT,
      fecha TEXT NOT NULL,
      registro_afectado TEXT,
      valor_anterior TEXT,
      valor_nuevo TEXT,
      motivo TEXT NOT NULL
    )
  ")

  # --- 2. TABLA DE EJECUCIONES (Retroalimentación T1/T2) ---
  dbExecute(con, "
    CREATE TABLE IF NOT EXISTS ejecuciones (
      id_ejecucion TEXT PRIMARY KEY,
      fecha_hora_inicio TEXT NOT NULL,
      fecha_hora_fin TEXT,
      comercios_incluidos TEXT,
      n_comercios INTEGER NOT NULL DEFAULT 0,
      numero_registros INTEGER NOT NULL DEFAULT 0,
      anuncios_unicos INTEGER NOT NULL DEFAULT 0,
      modo TEXT DEFAULT 'historico',
      estado TEXT NOT NULL
    )
  ")

  # --- 3. TABLA DE RECHAZOS DE VALIDACIÓN (Retroalimentación T2) ---
  dbExecute(con, "
    CREATE TABLE IF NOT EXISTS rechazos (
      id_rechazo INTEGER PRIMARY KEY AUTOINCREMENT,
      id_ejecucion TEXT,
      fecha_rechazo TEXT NOT NULL,
      comercio TEXT,
      id_anuncio TEXT,
      texto_original TEXT,
      precio_crudo TEXT,
      pagina_origen TEXT,
      motivo_rechazo TEXT NOT NULL
    )
  ")

  # --- 4. ÍNDICES, RESTRICCIONES UNIQUE Y POBLACIÓN DE EJECUCIONES ---
  # Guardados con dbExistsTable() para soportar bases temporales vacías en tests
  if (dbExistsTable(con, "comercios")) {
    dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_comercios_id ON comercios(id_comercio)")
    dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_comercios_nombre ON comercios(Comercio)")
  }

  if (dbExistsTable(con, "productos_homologados")) {
    dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_prod_homologados_pk ON productos_homologados(id_homologado)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_prod_homologados_cat ON productos_homologados(categoria)")
  }

  if (dbExistsTable(con, "anuncios")) {
    dbExecute(con, "CREATE UNIQUE INDEX IF NOT EXISTS idx_anuncios_pk ON anuncios(id_anuncio)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_anuncios_comercio ON anuncios(id_comercio)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_anuncios_homologado ON anuncios(id_homologado)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_anuncios_marca ON anuncios(marca)")
  }

  if (dbExistsTable(con, "atributos_texto")) {
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atributos_texto_id ON atributos_texto(id_anuncio)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atributos_texto_excl ON atributos_texto(excluido_corpus, id_anuncio)")
  }

  if (dbExistsTable(con, "temas_anuncios")) {
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_temas_anuncios_id ON temas_anuncios(id_anuncio)")
  }

  if (dbExistsTable(con, "precios_historial")) {
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_precios_anuncio_fecha ON precios_historial(id_anuncio, fecha_consulta DESC)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_precios_ejecucion_anuncio ON precios_historial(id_ejecucion, id_anuncio)")
    dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_precios_x_und ON precios_historial(precio_x_und)")

    # Restricción de unicidad para inserciones futuras sin borrar filas históricas
    dbExecute(con, "
      CREATE TRIGGER IF NOT EXISTS trg_precios_no_duplicados
      BEFORE INSERT ON precios_historial
      WHEN EXISTS (
        SELECT 1 FROM precios_historial
        WHERE id_anuncio = NEW.id_anuncio AND id_ejecucion = NEW.id_ejecucion
      )
      BEGIN
        SELECT RAISE(IGNORE);
      END
    ")

    if (dbExistsTable(con, "anuncios") && dbExistsTable(con, "comercios")) {
      n_ej_actual <- dbGetQuery(con, "SELECT COUNT(*) AS n FROM ejecuciones")$n
      n_ej_hist   <- dbGetQuery(con, "SELECT COUNT(DISTINCT id_ejecucion) AS n FROM precios_historial")$n
      if (n_ej_actual < n_ej_hist) {
        dbExecute(con, "
          INSERT OR IGNORE INTO ejecuciones (
            id_ejecucion, fecha_hora_inicio, fecha_hora_fin,
            comercios_incluidos, n_comercios, numero_registros,
            anuncios_unicos, modo, estado
          )
          SELECT
            p.id_ejecucion,
            MIN(p.fecha_consulta) AS fecha_hora_inicio,
            MAX(p.fecha_consulta) AS fecha_hora_fin,
            GROUP_CONCAT(DISTINCT c.Comercio) AS comercios_incluidos,
            COUNT(DISTINCT c.id_comercio) AS n_comercios,
            COUNT(*) AS numero_registros,
            COUNT(DISTINCT p.id_anuncio) AS anuncios_unicos,
            'historico' AS modo,
            CASE
              WHEN COUNT(DISTINCT c.id_comercio) = 3 AND COUNT(DISTINCT p.id_anuncio) >= 1500 THEN 'completa'
              WHEN COUNT(*) > 0 THEN 'parcial'
              ELSE 'fallida'
            END AS estado
          FROM precios_historial p
          LEFT JOIN anuncios a ON p.id_anuncio = a.id_anuncio
          LEFT JOIN comercios c ON a.id_comercio = c.id_comercio
          GROUP BY p.id_ejecucion
        ")
      }
    }
  }

  # --- 5. VISTAS SQL ORIGINALES DEL TALLER 2 (Conservadas sin regresiones) ---

  # Vista 1: v_comparables
  dbExecute(con, "DROP VIEW IF EXISTS v_comparables")
  dbExecute(con, "
    CREATE VIEW v_comparables AS
    SELECT
      ph.id_homologado,
      ph.marca,
      ph.mascota,
      ph.etapa_vida,
      ph.sabor,
      ph.categoria,
      ph.presentacion_estandar
    FROM productos_homologados ph
    JOIN anuncios a ON ph.id_homologado = a.id_homologado
    WHERE ph.id_homologado NOT LIKE '%OTRA/SINMARCA%'
    GROUP BY
      ph.id_homologado,
      ph.marca,
      ph.mascota,
      ph.etapa_vida,
      ph.sabor,
      ph.categoria,
      ph.presentacion_estandar
    HAVING COUNT(DISTINCT a.id_comercio) = 3
  ")

  # Vista 2: v_ultimo_precio (Intacta para compatibilidad total con Taller 2)
  dbExecute(con, "DROP VIEW IF EXISTS v_ultimo_precio")
  dbExecute(con, "
    CREATE VIEW v_ultimo_precio AS
    WITH UltimaEjecucion AS (
      SELECT
        id_anuncio,
        MAX(fecha_consulta) AS fecha_reciente
      FROM precios_historial
      GROUP BY id_anuncio
    )
    SELECT
      a.id_homologado,
      a.id_anuncio,
      c.comercio,
      a.marca,
      a.texto_original AS presentacion_original,
      ph.presentacion_estandar,
      p.precio,
      p.precio_x_und,
      p.fecha_consulta,
      p.id_ejecucion
    FROM precios_historial p
    JOIN UltimaEjecucion ue
      ON p.id_anuncio = ue.id_anuncio AND p.fecha_consulta = ue.fecha_reciente
    JOIN anuncios a ON p.id_anuncio = a.id_anuncio
    JOIN comercios c ON a.id_comercio = c.id_comercio
    JOIN v_comparables ph ON a.id_homologado = ph.id_homologado
  ")

  # Vista 3: v_cambios_precio (Intacta para compatibilidad con Taller 2)
  dbExecute(con, "DROP VIEW IF EXISTS v_cambios_precio")
  dbExecute(con, "
    CREATE VIEW v_cambios_precio AS
    WITH FechasUnicas AS (
      SELECT DISTINCT id_ejecucion, date(fecha_consulta) as dia
      FROM precios_historial
      ORDER BY fecha_consulta DESC
    ),
    Ultima AS (SELECT * FROM FechasUnicas LIMIT 1 OFFSET 0),
    Penultima AS (SELECT * FROM FechasUnicas LIMIT 1 OFFSET 1),
    PreciosNuevos AS (
      SELECT p.id_anuncio, p.precio_x_und as precio_nuevo, p.id_ejecucion
      FROM precios_historial p
      JOIN Ultima u ON p.id_ejecucion = u.id_ejecucion
    ),
    PreciosViejos AS (
      SELECT p.id_anuncio, p.precio_x_und as precio_viejo, p.id_ejecucion
      FROM precios_historial p
      JOIN Penultima u ON p.id_ejecucion = u.id_ejecucion
    )
    SELECT
      a.id_homologado,
      c.comercio,
      ph.presentacion_estandar,
      v.precio_viejo,
      n.precio_nuevo,
      ROUND(((n.precio_nuevo - v.precio_viejo) / v.precio_viejo) * 100, 2) AS diferencia_pct,
      CASE
        WHEN n.precio_nuevo > v.precio_viejo THEN 'Subió'
        WHEN n.precio_nuevo < v.precio_viejo THEN 'Bajó'
        ELSE 'Sin cambio'
      END AS estado_cambio
    FROM anuncios a
    JOIN comercios c ON a.id_comercio = c.id_comercio
    JOIN v_comparables ph ON a.id_homologado = ph.id_homologado
    LEFT JOIN PreciosNuevos n ON a.id_anuncio = n.id_anuncio
    LEFT JOIN PreciosViejos v ON a.id_anuncio = v.id_anuncio
    WHERE v.precio_viejo IS NOT NULL AND n.precio_nuevo IS NOT NULL
  ")

  # Vista 4 (NUEVA - Taller 4 y corrección T2): v_ultimo_precio_todos
  # Usa LEAD() en una sola pasada de ventana (sin auto-join cuadrático de CTE)
  dbExecute(con, "DROP VIEW IF EXISTS v_ultimo_precio_todos")
  dbExecute(con, "
    CREATE VIEW v_ultimo_precio_todos AS
    WITH RankedPrecios AS (
      SELECT
        p.id_anuncio,
        p.precio,
        p.precio_x_und,
        p.fecha_consulta,
        p.id_ejecucion,
        LEAD(p.precio) OVER (
          PARTITION BY p.id_anuncio
          ORDER BY p.fecha_consulta DESC, p.rowid DESC
        ) AS precio_anterior,
        ROW_NUMBER() OVER (
          PARTITION BY p.id_anuncio
          ORDER BY p.fecha_consulta DESC, p.rowid DESC
        ) AS rn
      FROM precios_historial p
    ),
    Ultimo AS (
      SELECT * FROM RankedPrecios WHERE rn = 1
    ),
    UltimaFechaComercio AS (
      SELECT a2.id_comercio, MAX(p2.fecha_consulta) AS max_fecha
      FROM precios_historial p2
      JOIN anuncios a2 ON p2.id_anuncio = a2.id_anuncio
      GROUP BY a2.id_comercio
    ),
    UltimaEjecComercio AS (
      SELECT a2.id_comercio, MAX(p2.id_ejecucion) AS ultima_ejec_comercio
      FROM precios_historial p2
      JOIN anuncios a2 ON p2.id_anuncio = a2.id_anuncio
      JOIN UltimaFechaComercio ufc
        ON a2.id_comercio = ufc.id_comercio AND p2.fecha_consulta = ufc.max_fecha
      GROUP BY a2.id_comercio
    )
    SELECT
      a.id_anuncio,
      a.id_comercio,
      c.Comercio AS comercio,
      a.id_homologado,
      a.marca AS marca_bd,
      a.texto_original,
      a.pagina_origen,
      ph.mascota AS mascota_t2,
      ph.etapa_vida AS etapa_t2,
      ph.sabor AS sabor_t2,
      COALESCE(ph.categoria, 'Sin categoria') AS categoria_t2,
      ph.presentacion_estandar AS presentacion_t2,
      CASE WHEN vc.id_homologado IS NOT NULL THEN 1 ELSE 0 END AS es_comparable_t2,
      u.precio,
      u.precio_x_und,
      u.precio_anterior,
      u.fecha_consulta,
      u.id_ejecucion,
      CASE
        WHEN (u.precio_anterior IS NOT NULL AND u.precio < u.precio_anterior)
          OR LOWER(a.texto_original) LIKE '%pague%'
          OR LOWER(a.texto_original) LIKE '%lleve%'
          OR LOWER(a.texto_original) LIKE '%pack de oferta%'
          OR LOWER(a.texto_original) LIKE '%2x1%'
          OR LOWER(a.texto_original) LIKE '%3x2%'
          OR LOWER(a.texto_original) LIKE '%4x3%'
        THEN 1 ELSE 0
      END AS en_promocion,
      CASE
        WHEN LOWER(a.texto_original) LIKE '%agotado%' THEN 'Agotado según sitio'
        WHEN u.id_ejecucion = uec.ultima_ejec_comercio THEN 'Disponible'
        ELSE 'No observado'
      END AS estado_disponibilidad
    FROM anuncios a
    JOIN comercios c ON a.id_comercio = c.id_comercio
    LEFT JOIN productos_homologados ph ON a.id_homologado = ph.id_homologado
    LEFT JOIN v_comparables vc ON a.id_homologado = vc.id_homologado
    LEFT JOIN Ultimo u ON a.id_anuncio = u.id_anuncio
    LEFT JOIN UltimaEjecComercio uec ON a.id_comercio = uec.id_comercio
  ")

  assign(clave_db, TRUE, envir = .DB_INICIALIZADAS)
  return(con)
}

# =======================================================================
# FUNCIÓN PARA REGISTRAR LAS CORRECCIONES HISTÓRICAS (T1 y T2)
# =======================================================================
registrar_correcciones_taller_1 <- function() {
  if (!file.exists(DB_PATH)) return(invisible(NULL))
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  conteo <- dbGetQuery(con, "SELECT COUNT(*) as n FROM correcciones")$n

  if (conteo == 0) {
    correcciones <- data.frame(
      fecha = as.character(Sys.time()),
      registro_afectado = c("Estructura Promociones", "Reglas Homologación", "Esquema Base de Datos"),
      valor_anterior = c("Precio dividido erróneamente en 4x3", "IDs de 1 a 8 manuales", "Sin columna id_ejecucion"),
      valor_nuevo = c("Uso de 'cantidad_lleva' para precio efectivo", "ID concatenado (Marca_Mascota_Etapa...)", "Tabla precios_historial con id_ejecucion"),
      motivo = c("Cálculo incorrecto del precio unitario", "Cruces de categorías distintas", "Necesidad de trazabilidad temporal"),
      stringsAsFactors = FALSE
    )
    dbWriteTable(con, "correcciones", correcciones, append = TRUE)
  }

  # Registrar de forma idempotente las mejoras estructurales de retroalimentación T1/T2 en Taller 4
  ya_t4 <- dbGetQuery(con, "SELECT COUNT(*) as n FROM correcciones WHERE registro_afectado = 'Trazabilidad y Disponibilidad (T2->T4)'")$n
  if (ya_t4 == 0 && dbExistsTable(con, "anuncios")) {
    corr_t4 <- data.frame(
      fecha = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
      registro_afectado = "Trazabilidad y Disponibilidad (T2->T4)",
      valor_anterior = "Sin tablas ejecuciones/rechazos ni vista completa de anuncios",
      valor_nuevo = "Tablas ejecuciones y rechazos, indices UNIQUE, trigger anti-duplicados y vista v_ultimo_precio_todos",
      motivo = "Retroalimentacion de Talleres 1 y 2 integrada de forma aditiva sin alterar datos originales",
      stringsAsFactors = FALSE
    )
    dbWriteTable(con, "correcciones", corr_t4, append = TRUE)
  }
}

# =======================================================================
# FUNCIONES DE CONSULTA PARAMETRIZADAS
# =======================================================================

obtener_comercios <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  res <- dbGetQuery(con, "SELECT Comercio AS comercio FROM comercios ORDER BY Comercio")
  return(res$comercio)
}

obtener_opciones_filtros <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  tiene_attr <- dbExistsTable(con, "atributos_texto")
  tiene_temas <- dbExistsTable(con, "temas_anuncios")

  marcas <- if (tiene_attr) {
    dbGetQuery(con, "
      SELECT DISTINCT COALESCE(at.marca_extraida, u.marca_bd) AS marca
      FROM v_ultimo_precio_todos u
      LEFT JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
      WHERE COALESCE(at.excluido_corpus, 0) = 0
        AND COALESCE(at.marca_extraida, u.marca_bd) IS NOT NULL
        AND COALESCE(at.marca_extraida, u.marca_bd) != ''
      ORDER BY marca
    ")$marca
  } else {
    dbGetQuery(con, "SELECT DISTINCT marca FROM v_ultimo_precio WHERE marca IS NOT NULL ORDER BY marca")$marca
  }

  mascotas <- dbGetQuery(con, "SELECT DISTINCT mascota FROM v_comparables WHERE mascota IS NOT NULL ORDER BY mascota")$mascota
  subcategorias <- dbGetQuery(con, "SELECT DISTINCT categoria_t2 FROM v_ultimo_precio_todos WHERE categoria_t2 IS NOT NULL ORDER BY categoria_t2")$categoria_t2
  temas <- if (tiene_temas) {
    dbGetQuery(con, "SELECT DISTINCT id_tema, nombre_tema FROM temas_anuncios ORDER BY id_tema")$nombre_tema
  } else {
    subcategorias
  }

  list(marcas = marcas, mascotas = mascotas, subcategorias = subcategorias, temas = temas)
}

obtener_precios_filtrados <- function(
  comercios_seleccionados,
  marcas_sel = NULL,
  mascotas_sel = NULL,
  texto_busqueda = "",
  precio_min = 0,
  precio_max = 500000,
  fecha_inicio = "2000-01-01",
  fecha_fin = "2099-12-31",
  ejecucion_sel = "Todos",
  temas_sel = NULL,
  solo_comparables = FALSE,
  solo_promociones = FALSE
) {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  val_txt <- validar_texto_busqueda(texto_busqueda)
  texto_limpio <- val_txt$limpio

  tiene_attr <- dbExistsTable(con, "atributos_texto")
  tiene_temas <- dbExistsTable(con, "temas_anuncios")

  if (!tiene_attr) {
    sql_legacy <- "
      SELECT u.*
      FROM v_ultimo_precio u
      JOIN v_comparables c ON u.id_homologado = c.id_homologado
      WHERE u.comercio IN ({comercios_seleccionados*})
        AND u.precio_x_und BETWEEN {precio_min} AND {precio_max}
        AND substr(u.fecha_consulta, 1, 10) BETWEEN {fecha_inicio} AND {fecha_fin}
    "
    sql <- glue_sql(sql_legacy, .con = con)
    return(dbGetQuery(con, sql))
  }

  join_temas <- if (tiene_temas) "LEFT JOIN temas_anuncios ta ON u.id_anuncio = ta.id_anuncio" else ""
  col_tema   <- if (tiene_temas) "COALESCE(ta.nombre_tema, u.categoria_t2) AS tema_nombre," else "u.categoria_t2 AS tema_nombre,"

  expr_presentacion <- "
        CASE
          WHEN at.contenido IS NOT NULL AND at.unidad IS NOT NULL THEN
            CASE WHEN at.num_unidades > 1 AND at.unidad != 'unidad'
                 THEN CAST(ROUND(at.contenido, 0) AS TEXT) || ' ' || at.unidad || ' (' || at.num_unidades || ' und)'
                 ELSE CAST(ROUND(at.contenido, 0) AS TEXT) || ' ' || at.unidad
            END
          ELSE COALESCE(u.presentacion_t2, 'N/D')
        END AS presentacion_estandar,
  "

  if (ejecucion_sel == "Todos") {
    sql_base <- paste0("
      SELECT
        u.id_homologado,
        u.id_anuncio,
        u.comercio,
        COALESCE(at.marca_extraida, u.marca_bd) AS marca,
        u.texto_original AS presentacion_original,",
        expr_presentacion,
        col_tema, "
        u.precio,
        u.precio_x_und,
        CASE
          WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
          THEN ROUND(u.precio / at.contenido, 2)
          ELSE NULL
        END AS precio_unidad_contenido,
        CASE
          WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
          THEN 'COP/' || at.unidad
          ELSE NULL
        END AS unidad_precio_contenido,
        u.en_promocion,
        u.estado_disponibilidad,
        u.es_comparable_t2,
        u.fecha_consulta,
        u.id_ejecucion
      FROM v_ultimo_precio_todos u
      JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
      ", join_temas, "
      WHERE at.excluido_corpus = 0
        AND u.comercio IN ({comercios_seleccionados*})
        AND u.precio BETWEEN {precio_min} AND {precio_max}
        AND substr(u.fecha_consulta, 1, 10) BETWEEN {fecha_inicio} AND {fecha_fin}
    ")
  } else {
    sql_base <- paste0("
      SELECT
        u.id_homologado,
        u.id_anuncio,
        u.comercio,
        COALESCE(at.marca_extraida, u.marca_bd) AS marca,
        u.texto_original AS presentacion_original,",
        expr_presentacion,
        col_tema, "
        ph_e.precio,
        ph_e.precio_x_und,
        CASE
          WHEN ph_e.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
          THEN ROUND(ph_e.precio / at.contenido, 2)
          ELSE NULL
        END AS precio_unidad_contenido,
        CASE
          WHEN ph_e.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
          THEN 'COP/' || at.unidad
          ELSE NULL
        END AS unidad_precio_contenido,
        u.en_promocion,
        u.estado_disponibilidad,
        u.es_comparable_t2,
        ph_e.fecha_consulta,
        ph_e.id_ejecucion
      FROM precios_historial ph_e
      JOIN v_ultimo_precio_todos u ON ph_e.id_anuncio = u.id_anuncio
      JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
      ", join_temas, "
      WHERE at.excluido_corpus = 0
        AND ph_e.id_ejecucion = {ejecucion_sel}
        AND u.comercio IN ({comercios_seleccionados*})
        AND ph_e.precio BETWEEN {precio_min} AND {precio_max}
        AND substr(ph_e.fecha_consulta, 1, 10) BETWEEN {fecha_inicio} AND {fecha_fin}
    ")
  }

  if (!is.null(marcas_sel) && length(marcas_sel) > 0) {
    sql_base <- paste0(sql_base, " AND COALESCE(at.marca_extraida, u.marca_bd) IN ({marcas_sel*})")
  }

  if (!is.null(mascotas_sel) && length(mascotas_sel) > 0) {
    mascotas_up <- toupper(mascotas_sel)
    sql_base <- paste0(sql_base, " AND (UPPER(COALESCE(at.especie, u.mascota_t2, 'GENERAL')) IN ({mascotas_up*}) OR at.especie = 'Perro/Gato')")
  }

  if (!is.null(temas_sel) && length(temas_sel) > 0) {
    if (tiene_temas) {
      sql_base <- paste0(sql_base, " AND ta.nombre_tema IN ({temas_sel*})")
    } else {
      sql_base <- paste0(sql_base, " AND u.categoria_t2 IN ({temas_sel*})")
    }
  }

  if (isTRUE(solo_comparables)) {
    if (dbExistsTable(con, "emparejamientos_auto")) {
      sql_base <- paste0(sql_base, "
        AND (
          u.es_comparable_t2 = 1
          OR EXISTS (
            SELECT 1 FROM emparejamientos_auto ea
            WHERE (ea.id_anuncio_1 = u.id_anuncio OR ea.id_anuncio_2 = u.id_anuncio)
              AND ea.estado != 'rechazada'
          )
        )
      ")
    } else {
      sql_base <- paste0(sql_base, " AND u.es_comparable_t2 = 1")
    }
  }

  if (isTRUE(solo_promociones)) {
    sql_base <- paste0(sql_base, " AND u.en_promocion = 1")
  }

  if (!val_txt$vacio) {
    patron <- paste0("%", texto_limpio, "%")
    sql_base <- paste0(sql_base, " AND (u.texto_original LIKE {patron} OR COALESCE(at.marca_extraida, u.marca_bd) LIKE {patron} OR u.id_homologado LIKE {patron})")
  }

  sql <- glue_sql(sql_base, .con = con)
  dbGetQuery(con, sql)
}

obtener_indicadores <- function(productos_val3c = NULL) {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  tiene_attr <- dbExistsTable(con, "atributos_texto")

  n_comparables <- dbGetQuery(con, "SELECT COUNT(*) as n FROM v_comparables")$n
  df_com <- dbGetQuery(con, "
    SELECT comercio AS com, COUNT(DISTINCT id_anuncio) as n
    FROM v_ultimo_precio
    GROUP BY comercio
    ORDER BY comercio
  ")
  names(df_com) <- tolower(names(df_com))

  desglose_comercios <- if (nrow(df_com) > 0) {
    paste0(sum(df_com$n), " anuncios · ", paste0(df_com$com, " ", df_com$n, collapse = " · "))
  } else {
    "Presentes en los 3 comercios"
  }

  n_historial <- dbGetQuery(con, "SELECT COUNT(*) as n FROM precios_historial")$n
  n_anuncios_tot <- dbGetQuery(con, "SELECT COUNT(*) as n FROM anuncios")$n
  n_anuncios_validos <- if (tiene_attr) {
    dbGetQuery(con, "SELECT COUNT(*) as n FROM atributos_texto WHERE excluido_corpus = 0")$n
  } else {
    n_anuncios_tot
  }

  n_ejecuciones <- dbGetQuery(con, "SELECT COUNT(*) as n FROM ejecuciones")$n
  if (n_ejecuciones == 0) {
    n_ejecuciones <- dbGetQuery(con, "SELECT COUNT(DISTINCT id_ejecucion) as n FROM precios_historial")$n
  }
  primera_fecha <- dbGetQuery(con, "SELECT MIN(substr(fecha_consulta, 1, 10)) as f FROM precios_historial")$f
  if (is.na(primera_fecha) || length(primera_fecha) == 0) primera_fecha <- "N/A"

  # Comercio más económico y ahorro potencial alineados con los 17 productos validados en los 3 comercios
  usar_val3c <- !is.null(productos_val3c) &&
    !is.null(productos_val3c$anuncios_3_comercios) &&
    nrow(productos_val3c$anuncios_3_comercios) > 0

  if (usar_val3c) {
    an3 <- productos_val3c$anuncios_3_comercios
    an3 <- an3[!is.na(an3$precio) & an3$precio > 0, , drop = FALSE]

    por_prod_com <- an3 %>%
      group_by(id_grupo_validado, comercio) %>%
      summarise(p_min = min(as.numeric(precio), na.rm = TRUE), .groups = "drop")

    n_grupos <- length(unique(por_prod_com$id_grupo_validado))

    res_com <- por_prod_com %>%
      group_by(comercio) %>%
      summarise(
        total_canasta = sum(p_min, na.rm = TRUE),
        prom_prod = mean(p_min, na.rm = TRUE),
        .groups = "drop"
      ) %>%
      arrange(total_canasta)

    ganadores <- por_prod_com %>%
      group_by(id_grupo_validado) %>%
      mutate(es_min = p_min == min(p_min, na.rm = TRUE)) %>%
      ungroup() %>%
      filter(es_min) %>%
      count(comercio, name = "n_ganados")

    res_com <- res_com %>%
      left_join(ganadores, by = "comercio") %>%
      mutate(n_ganados = ifelse(is.na(n_ganados), 0L, as.integer(n_ganados)))

    comercio_economico <- as.character(res_com$comercio[1])
    prom_economico <- sprintf(
      "Más barato en %d de %d productos (prom. $%s)",
      res_com$n_ganados[1],
      n_grupos,
      format(round(res_com$prom_prod[1], 0), big.mark = ".", decimal.mark = ",")
    )

    ahorro_df <- por_prod_com %>%
      group_by(id_grupo_validado) %>%
      summarise(
        min_p = min(p_min, na.rm = TRUE),
        max_p = max(p_min, na.rm = TRUE),
        .groups = "drop"
      ) %>%
      filter(max_p > 0)

    ahorro_promedio <- round(mean((ahorro_df$max_p - ahorro_df$min_p) / ahorro_df$max_p * 100), 1)
    ahorro_pesos <- format(round(mean(ahorro_df$max_p - ahorro_df$min_p), 0), big.mark = ".", decimal.mark = ",")
  } else {
    df_eco <- dbGetQuery(con, "
      SELECT comercio AS com, ROUND(AVG(precio_x_und), 2) AS prom
      FROM v_ultimo_precio
      WHERE precio_x_und IS NOT NULL AND precio_x_und > 0
      GROUP BY comercio
      ORDER BY prom ASC
      LIMIT 1
    ")
    comercio_economico <- if (nrow(df_eco) > 0) as.character(df_eco$com[1]) else "N/A"
    prom_economico <- if (nrow(df_eco) > 0) paste0("Promedio: $", format(df_eco$prom[1], big.mark = ".", decimal.mark = ","), " / und") else "Menor precio unitario"

    df_ahorro <- dbGetQuery(con, "
      SELECT
        ROUND(AVG((max_p - min_p) / max_p * 100), 1) as pct,
        ROUND(AVG(max_p - min_p), 0) as pesos
      FROM (
        SELECT id_homologado, MIN(precio) as min_p, MAX(precio) as max_p
        FROM v_ultimo_precio
        WHERE precio > 0
        GROUP BY id_homologado
      )
    ")
    ahorro_promedio <- if (!is.na(df_ahorro$pct[1])) df_ahorro$pct[1] else 0
    ahorro_pesos <- if (!is.na(df_ahorro$pesos[1])) format(df_ahorro$pesos[1], big.mark = ".", decimal.mark = ",") else "0"
  }

  ultima_ej <- dbGetQuery(con, "
    SELECT fecha_hora_fin, estado
    FROM ejecuciones
    ORDER BY fecha_hora_inicio DESC
    LIMIT 1
  ")
  ultima_fecha <- if (nrow(ultima_ej) > 0 && !is.na(ultima_ej$fecha_hora_fin[1])) {
    ultima_ej$fecha_hora_fin[1]
  } else {
    dbGetQuery(con, "SELECT MAX(fecha_consulta) as fecha FROM precios_historial")$fecha
  }
  estado_ultima_ej <- if (nrow(ultima_ej) > 0) ultima_ej$estado[1] else "completa"
  if (is.na(ultima_fecha) || length(ultima_fecha) == 0) ultima_fecha <- "Sin datos"
  n_marcas <- dbGetQuery(con, "SELECT COUNT(DISTINCT id_homologado) as n FROM v_comparables")$n

  # Dinámica reciente de precios en una sola pasada (evita bloqueos por auto-join en SQLite)
  if (tiene_attr) {
    df_var <- dbGetQuery(con, "
      WITH ConPrevio AS (
        SELECT
          p.id_anuncio,
          p.precio AS precio_actual,
          LEAD(p.precio) OVER (
            PARTITION BY p.id_anuncio
            ORDER BY p.fecha_consulta DESC, p.rowid DESC
          ) AS precio_anterior,
          ROW_NUMBER() OVER (
            PARTITION BY p.id_anuncio
            ORDER BY p.fecha_consulta DESC, p.rowid DESC
          ) AS rn
        FROM precios_historial p
        JOIN atributos_texto at ON p.id_anuncio = at.id_anuncio
        WHERE at.excluido_corpus = 0
          AND p.precio > 0
      )
      SELECT
        SUM(CASE WHEN precio_actual > precio_anterior THEN 1 ELSE 0 END) AS subidas,
        SUM(CASE WHEN precio_actual < precio_anterior THEN 1 ELSE 0 END) AS bajadas,
        SUM(CASE WHEN precio_actual = precio_anterior THEN 1 ELSE 0 END) AS iguales
      FROM ConPrevio
      WHERE rn = 1
        AND precio_anterior IS NOT NULL
        AND precio_anterior > 0
    ")
  } else {
    df_var <- dbGetQuery(con, "
      WITH RankedPrecios AS (
        SELECT
          p.id_anuncio,
          p.precio,
          ROW_NUMBER() OVER (PARTITION BY p.id_anuncio ORDER BY p.fecha_consulta DESC) AS rn
        FROM precios_historial p
        JOIN anuncios a ON p.id_anuncio = a.id_anuncio
        JOIN v_comparables c ON a.id_homologado = c.id_homologado
        WHERE p.precio > 0
      )
      SELECT
        SUM(CASE WHEN act.precio > ant.precio THEN 1 ELSE 0 END) AS subidas,
        SUM(CASE WHEN act.precio < ant.precio THEN 1 ELSE 0 END) AS bajadas,
        SUM(CASE WHEN act.precio = ant.precio THEN 1 ELSE 0 END) AS iguales
      FROM RankedPrecios act
      JOIN RankedPrecios ant ON act.id_anuncio = ant.id_anuncio
      WHERE act.rn = 1 AND ant.rn = 2
    ")
  }
  subidas <- if (!is.na(df_var$subidas[1])) df_var$subidas[1] else 0
  bajadas <- if (!is.na(df_var$bajadas[1])) df_var$bajadas[1] else 0
  iguales <- if (!is.na(df_var$iguales[1])) df_var$iguales[1] else 0

  list(
    n_comparables = n_comparables,
    desglose_comercios = desglose_comercios,
    n_historial = n_historial,
    n_anuncios_tot = format(n_anuncios_tot, big.mark = ".", decimal.mark = ","),
    n_anuncios_validos = format(n_anuncios_validos, big.mark = ".", decimal.mark = ","),
    n_ejecuciones = n_ejecuciones,
    primera_fecha = primera_fecha,
    comercio_economico = comercio_economico,
    prom_economico = prom_economico,
    ahorro_promedio = ahorro_promedio,
    ahorro_pesos = ahorro_pesos,
    ultima_fecha = gsub("T", " ", substr(as.character(ultima_fecha), 1, 16)),
    estado_ultima_ej = estado_ultima_ej,
    n_marcas = n_marcas,
    subidas = subidas,
    bajadas = bajadas,
    iguales = iguales
  )
}

obtener_ejecuciones <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  res <- dbGetQuery(con, "
    SELECT
      id_ejecucion,
      REPLACE(substr(fecha_hora_inicio, 1, 16), 'T', ' ') AS fecha_inicio,
      estado,
      anuncios_unicos
    FROM ejecuciones
    ORDER BY fecha_hora_inicio DESC
  ")
  return(res)
}

# Compara precios entre dos ejecuciones mostrando cambios, disponibilidad, productos NUEVOS y NO OBSERVADOS
comparar_ejecuciones <- function(id_anterior, id_actual, comercios_seleccionados, solo_comparables = FALSE) {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  tiene_attr <- dbExistsTable(con, "atributos_texto")
  tiene_emp  <- dbExistsTable(con, "emparejamientos_auto")

  join_attr  <- if (tiene_attr) "JOIN atributos_texto at ON ua.id_anuncio = at.id_anuncio" else ""
  where_attr <- if (tiene_attr) "AND at.excluido_corpus = 0" else ""
  col_marca  <- if (tiene_attr) "COALESCE(at.marca_extraida, a.marca, 'Sin marca') AS marca," else "COALESCE(a.marca, 'Sin marca') AS marca,"

  filtro_comp <- ""
  where_comp  <- ""
  if (isTRUE(solo_comparables)) {
    if (tiene_emp) {
      where_comp <- "
        AND (
          EXISTS (SELECT 1 FROM v_comparables vc WHERE vc.id_homologado = a.id_homologado)
          OR EXISTS (
            SELECT 1 FROM emparejamientos_auto ea
            WHERE (ea.id_anuncio_1 = a.id_anuncio OR ea.id_anuncio_2 = a.id_anuncio)
              AND ea.estado != 'rechazada'
          )
        )
      "
    } else {
      filtro_comp <- "JOIN v_comparables vc ON a.id_homologado = vc.id_homologado"
    }
  }

  sql <- glue_sql(paste0("
    WITH PreciosAct AS (
      SELECT id_anuncio, precio AS precio_nuevo, precio_x_und AS unit_nuevo
      FROM (
        SELECT p.id_anuncio, p.precio, p.precio_x_und,
               ROW_NUMBER() OVER (PARTITION BY p.id_anuncio ORDER BY p.fecha_consulta DESC, p.rowid DESC) AS rn
        FROM precios_historial p
        WHERE p.id_ejecucion = {id_actual} AND p.precio > 0
      ) WHERE rn = 1
    ),
    PreciosAnt AS (
      SELECT id_anuncio, precio AS precio_viejo, precio_x_und AS unit_viejo
      FROM (
        SELECT p.id_anuncio, p.precio, p.precio_x_und,
               ROW_NUMBER() OVER (PARTITION BY p.id_anuncio ORDER BY p.fecha_consulta DESC, p.rowid DESC) AS rn
        FROM precios_historial p
        WHERE p.id_ejecucion = {id_anterior} AND p.precio > 0
      ) WHERE rn = 1
    ),
    UniversoAnuncios AS (
      SELECT id_anuncio FROM PreciosAct
      UNION
      SELECT id_anuncio FROM PreciosAnt
    )
    SELECT
      a.id_homologado,
      c.Comercio AS comercio,
      ", col_marca, "
      a.texto_original AS producto,
      v.precio_viejo,
      n.precio_nuevo,
      CASE
        WHEN v.precio_viejo IS NOT NULL AND n.precio_nuevo IS NOT NULL THEN (n.precio_nuevo - v.precio_viejo)
        ELSE NULL
      END AS diff_pesos,
      CASE
        WHEN v.precio_viejo > 0 AND n.precio_nuevo IS NOT NULL THEN ROUND(((n.precio_nuevo - v.precio_viejo) / v.precio_viejo) * 100, 2)
        ELSE NULL
      END AS diff_pct,
      CASE
        WHEN v.precio_viejo IS NULL AND n.precio_nuevo IS NOT NULL THEN 'Nuevo'
        WHEN n.precio_nuevo IS NULL AND v.precio_viejo IS NOT NULL THEN 'No observado'
        WHEN n.precio_nuevo > v.precio_viejo THEN 'Subió'
        WHEN n.precio_nuevo < v.precio_viejo THEN 'Bajó'
        ELSE 'Sin cambio'
      END AS estado_cambio,
      CASE
        WHEN LOWER(a.texto_original) LIKE '%agotado%' THEN 'Agotado según sitio'
        WHEN n.precio_nuevo IS NOT NULL THEN 'Disponible'
        ELSE 'No observado'
      END AS estado_disponibilidad
    FROM UniversoAnuncios ua
    JOIN anuncios a ON ua.id_anuncio = a.id_anuncio
    JOIN comercios c ON a.id_comercio = c.id_comercio
    ", join_attr, "
    ", filtro_comp, "
    LEFT JOIN PreciosAct n ON ua.id_anuncio = n.id_anuncio
    LEFT JOIN PreciosAnt v ON ua.id_anuncio = v.id_anuncio
    WHERE c.Comercio IN ({comercios_seleccionados*})
      ", where_attr, "
      ", where_comp, "
  "), .con = con)

  dbGetQuery(con, sql)
}

# =======================================================================
# GRÁFICOS, EMPAREJAMIENTOS Y CANASTA AMPLIADA (Taller 2 + Taller 4)
# =======================================================================

construir_url_anuncio <- function(comercio_vec, id_anuncio_vec) {
  com_low <- tolower(trimws(as.character(comercio_vec)))
  id_txt  <- as.character(id_anuncio_vec)
  es_abs  <- grepl("^https?://", id_txt)
  base_u  <- ifelse(com_low == "exito", "https://www.exito.com",
             ifelse(com_low == "jumbo", "https://www.tiendasjumbo.co",
             ifelse(com_low == "olimpica", "https://www.olimpica.com", "")))
  ifelse(es_abs, id_txt, ifelse(base_u != "", paste0(base_u, id_txt), ""))
}

obtener_lista_comparables <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  dbGetQuery(con, "
    SELECT id_homologado, marca || ' - ' || presentacion_estandar || ' (' || sabor || ')' AS nombre_amigable
    FROM v_comparables
  ")
}

# Lista unificada y limpia de productos presentes en los 3 comercios (prioriza los 17 validados)
obtener_opciones_canasta <- function(productos_val3c = NULL) {
  if (!is.null(productos_val3c) && !is.null(productos_val3c$grupos_3_comercios) &&
      nrow(productos_val3c$grupos_3_comercios) > 0) {
    g3 <- productos_val3c$grupos_3_comercios
    return(data.frame(
      id_homologado = as.character(g3$id_grupo_validado),
      nombre_amigable = as.character(g3$nombre_amigable),
      stringsAsFactors = FALSE
    ))
  }

  df_t2 <- obtener_lista_comparables()
  if (nrow(df_t2) > 0) {
    return(data.frame(
      id_homologado = as.character(df_t2$id_homologado),
      nombre_amigable = as.character(df_t2$nombre_amigable),
      stringsAsFactors = FALSE
    ))
  }

  data.frame(id_homologado = character(), nombre_amigable = character(), stringsAsFactors = FALSE)
}

# Evolución temporal limpia: 1 punto por supermercado y ejecución (evita saltos por duplicados o MIXTO_ND)
obtener_historico_producto <- function(id_homo, fecha_inicio = "2000-01-01", fecha_fin = "2099-12-31", productos_val3c = NULL) {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  if (grepl("^VAL3C_", id_homo) && !is.null(productos_val3c) &&
      !is.null(productos_val3c$anuncios_3_comercios) &&
      nrow(productos_val3c$anuncios_3_comercios) > 0) {
    an_sub <- productos_val3c$anuncios_3_comercios
    an_sub <- an_sub[an_sub$id_grupo_validado == id_homo, , drop = FALSE]
    col_id <- intersect(c("id_anuncio", "id"), names(an_sub))

    if (nrow(an_sub) > 0 && length(col_id) > 0) {
      ids_an <- unique(as.character(an_sub[[col_id[1]]]))
      placeholders <- paste(rep("?", length(ids_an)), collapse = ", ")
      sql <- paste0("
        SELECT
          c.Comercio AS Comercio,
          p.id_ejecucion,
          MIN(p.fecha_consulta) AS fecha_consulta,
          MIN(p.precio) AS precio
        FROM precios_historial p
        JOIN anuncios a ON p.id_anuncio = a.id_anuncio
        JOIN comercios c ON a.id_comercio = c.id_comercio
        WHERE a.id_anuncio IN (", placeholders, ")
          AND p.precio > 0
          AND substr(p.fecha_consulta, 1, 10) BETWEEN ? AND ?
        GROUP BY c.Comercio, p.id_ejecucion
        ORDER BY fecha_consulta ASC
      ")
      return(dbGetQuery(con, sql, params = c(as.list(ids_an), list(fecha_inicio, fecha_fin))))
    }
  }

  sql <- "
    SELECT
      c.Comercio AS Comercio,
      p.id_ejecucion,
      MIN(p.fecha_consulta) AS fecha_consulta,
      MIN(p.precio) AS precio
    FROM precios_historial p
    JOIN anuncios a ON p.id_anuncio = a.id_anuncio
    JOIN comercios c ON a.id_comercio = c.id_comercio
    WHERE a.id_homologado = ?
      AND p.precio > 0
      AND substr(p.fecha_consulta, 1, 10) BETWEEN ? AND ?
    GROUP BY c.Comercio, p.id_ejecucion
    ORDER BY fecha_consulta ASC
  "
  dbGetQuery(con, sql, params = list(id_homo, fecha_inicio, fecha_fin))
}

# Precio unitario real por contenido (COP/g, COP/mL o COP/unidad) para comparables validados o T2
obtener_ultimo_precio_unitario <- function(id_homo, productos_val3c = NULL) {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  tiene_attr <- dbExistsTable(con, "atributos_texto")

  if (grepl("^VAL3C_", id_homo) && tiene_attr && !is.null(productos_val3c) &&
      !is.null(productos_val3c$anuncios_3_comercios) &&
      nrow(productos_val3c$anuncios_3_comercios) > 0) {
    an_sub <- productos_val3c$anuncios_3_comercios
    an_sub <- an_sub[an_sub$id_grupo_validado == id_homo, , drop = FALSE]
    col_id <- intersect(c("id_anuncio", "id"), names(an_sub))

    if (nrow(an_sub) > 0 && length(col_id) > 0) {
      ids_an <- unique(as.character(an_sub[[col_id[1]]]))
      placeholders <- paste(rep("?", length(ids_an)), collapse = ", ")
      sql <- paste0("
        SELECT
          u.comercio AS Comercio,
          MIN(ROUND(u.precio / at.contenido, 2)) AS precio_u,
          MIN(u.precio) AS precio_etiqueta,
          MAX('COP/' || at.unidad) AS unidad_precio
        FROM v_ultimo_precio_todos u
        JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
        WHERE u.id_anuncio IN (", placeholders, ")
          AND u.precio > 0
          AND at.contenido > 0
          AND at.unidad IS NOT NULL
        GROUP BY u.comercio
        ORDER BY u.comercio ASC
      ")
      res <- dbGetQuery(con, sql, params = as.list(ids_an))
      if (nrow(res) > 0) return(res)
    }
  }

  if (tiene_attr) {
    sql <- "
      SELECT
        u.comercio AS Comercio,
        MIN(ROUND(u.precio / at.contenido, 2)) AS precio_u,
        MIN(u.precio) AS precio_etiqueta,
        MAX('COP/' || at.unidad) AS unidad_precio
      FROM v_ultimo_precio_todos u
      JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
      WHERE u.id_homologado = ?
        AND u.precio > 0
        AND at.contenido > 0
        AND at.unidad IS NOT NULL
      GROUP BY u.comercio
      ORDER BY u.comercio ASC
    "
    res <- dbGetQuery(con, sql, params = list(id_homo))
    if (nrow(res) > 0) return(res)
  }

  sql_legacy <- "
    SELECT
      comercio AS Comercio,
      MIN(precio_x_und) AS precio_u,
      MIN(precio) AS precio_etiqueta,
      'COP/unidad' AS unidad_precio
    FROM v_ultimo_precio
    WHERE id_homologado = ?
    GROUP BY comercio
    ORDER BY comercio ASC
  "
  dbGetQuery(con, sql_legacy, params = list(id_homo))
}

obtener_distribucion_precios <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  sql <- "
    SELECT comercio AS Comercio, precio
    FROM v_ultimo_precio
    WHERE precio > 0
  "
  dbGetQuery(con, sql)
}

obtener_participacion_marcas <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  sql <- "
    SELECT marca, COUNT(*) as cantidad
    FROM v_comparables
    GROUP BY marca
    ORDER BY cantidad DESC
  "
  dbGetQuery(con, sql)
}

obtener_precios_canasta <- function(ids_seleccionados, productos_val3c = NULL) {
  if (is.null(ids_seleccionados) || length(ids_seleccionados) == 0) {
    return(data.frame(
      id_homologado = character(),
      comercio = character(),
      producto = character(),
      precio = numeric(),
      stringsAsFactors = FALSE
    ))
  }

  ids_t4 <- ids_seleccionados[grepl("^VAL3C_", ids_seleccionados)]
  ids_t2 <- setdiff(ids_seleccionados, ids_t4)

  partes <- list()

  if (length(ids_t2) > 0) {
    con <- conectar_db()
    on.exit(dbDisconnect(con), add = TRUE)
    placeholders <- paste(rep("?", length(ids_t2)), collapse = ", ")
    sql <- paste0("
      SELECT
        id_homologado,
        comercio,
        marca || ' - ' || presentacion_estandar AS producto,
        precio
      FROM v_ultimo_precio
      WHERE id_homologado IN (", placeholders, ")
        AND precio > 0
    ")
    partes[[length(partes) + 1L]] <- dbGetQuery(con, sql, params = as.list(ids_t2))
  }

  if (length(ids_t4) > 0 && !is.null(productos_val3c) &&
      !is.null(productos_val3c$anuncios_3_comercios) &&
      nrow(productos_val3c$anuncios_3_comercios) > 0) {
    an_sub <- productos_val3c$anuncios_3_comercios
    an_sub <- an_sub[an_sub$id_grupo_validado %in% ids_t4 & !is.na(an_sub$precio) & an_sub$precio > 0, , drop = FALSE]
    if (nrow(an_sub) > 0) {
      partes[[length(partes) + 1L]] <- data.frame(
        id_homologado = an_sub$id_grupo_validado,
        comercio = an_sub$comercio,
        producto = an_sub$nombre_amigable,
        precio = as.numeric(an_sub$precio),
        stringsAsFactors = FALSE
      )
    }
  }

  if (length(partes) == 0) {
    return(data.frame(
      id_homologado = character(),
      comercio = character(),
      producto = character(),
      precio = numeric(),
      stringsAsFactors = FALSE
    ))
  }
  do.call(rbind, partes)
}

obtener_catalogo_anuncios_emparejables <- function() {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)
  if (!dbExistsTable(con, "emparejamientos_auto")) {
    return(data.frame(id_anuncio = character(), etiqueta = character(), stringsAsFactors = FALSE))
  }

  dbGetQuery(con, "
    WITH ConteoPares AS (
      SELECT id_anuncio, COUNT(*) AS n_equiv,
             SUM(CASE WHEN estado = 'validada' THEN 1 ELSE 0 END) AS n_val
      FROM (
        SELECT id_anuncio_1 AS id_anuncio, estado FROM emparejamientos_auto
        UNION ALL
        SELECT id_anuncio_2 AS id_anuncio, estado FROM emparejamientos_auto
      )
      GROUP BY id_anuncio
    )
    SELECT
      u.id_anuncio,
      u.comercio,
      u.texto_original,
      u.precio,
      cp.n_equiv,
      cp.n_val,
      '[' || u.comercio || '] ' || substr(u.texto_original, 1, 68) ||
        ' ($' || CAST(CAST(ROUND(u.precio, 0) AS INTEGER) AS TEXT) || ' · ' ||
        CAST(cp.n_equiv AS TEXT) || ' equiv.)' AS etiqueta
    FROM ConteoPares cp
    JOIN v_ultimo_precio_todos u ON cp.id_anuncio = u.id_anuncio
    ORDER BY cp.n_val DESC, cp.n_equiv DESC, u.comercio ASC, u.texto_original ASC
  ")
}

obtener_detalle_y_equivalentes_anuncio <- function(id_anuncio_sel, filtro_estado = "Todos") {
  con <- conectar_db()
  on.exit(dbDisconnect(con), add = TRUE)

  if (is.null(id_anuncio_sel) || length(id_anuncio_sel) == 0 || is.na(id_anuncio_sel[1]) ||
      nchar(trimws(id_anuncio_sel[1])) == 0 || !dbExistsTable(con, "emparejamientos_auto")) {
    return(list(base = data.frame(), equivalentes = data.frame()))
  }

  id_sel <- as.character(id_anuncio_sel[1])
  base_df <- dbGetQuery(con, "
    SELECT
      u.id_anuncio,
      u.comercio,
      u.texto_original,
      u.precio,
      u.fecha_consulta,
      u.estado_disponibilidad,
      at.marca_extraida,
      at.contenido,
      at.unidad,
      at.num_unidades,
      at.variante,
      CASE
        WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
        THEN ROUND(u.precio / at.contenido, 2)
        ELSE NULL
      END AS precio_unidad_contenido,
      CASE
        WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
        THEN 'COP/' || at.unidad
        ELSE NULL
      END AS unidad_precio_contenido
    FROM v_ultimo_precio_todos u
    LEFT JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
    WHERE u.id_anuncio = ?
  ", params = list(id_sel))

  eq_df <- dbGetQuery(con, "
    SELECT
      ea.id_par,
      CASE WHEN ea.id_anuncio_1 = ? THEN ea.id_anuncio_2 ELSE ea.id_anuncio_1 END AS id_anuncio_equiv,
      CASE WHEN ea.id_anuncio_1 = ? THEN ea.comercio_2 ELSE ea.comercio_1 END AS comercio_equiv,
      u.texto_original,
      COALESCE(at.marca_extraida, ea.marca) AS marca,
      at.contenido,
      at.unidad,
      at.num_unidades,
      at.variante,
      u.precio,
      u.fecha_consulta,
      u.estado_disponibilidad,
      CASE
        WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
        THEN ROUND(u.precio / at.contenido, 2)
        ELSE NULL
      END AS precio_unidad_contenido,
      CASE
        WHEN u.precio > 0 AND at.contenido > 0 AND at.unidad IS NOT NULL
        THEN 'COP/' || at.unidad
        ELSE NULL
      END AS unidad_precio_contenido,
      ea.sim_tfidf,
      ea.sim_jaccard,
      ea.puntaje,
      ea.metodo,
      ea.estado
    FROM emparejamientos_auto ea
    JOIN v_ultimo_precio_todos u
      ON u.id_anuncio = (CASE WHEN ea.id_anuncio_1 = ? THEN ea.id_anuncio_2 ELSE ea.id_anuncio_1 END)
    LEFT JOIN atributos_texto at ON u.id_anuncio = at.id_anuncio
    WHERE ea.id_anuncio_1 = ? OR ea.id_anuncio_2 = ?
    ORDER BY
      CASE ea.estado WHEN 'validada' THEN 1 WHEN 'propuesta' THEN 2 ELSE 3 END ASC,
      ea.puntaje DESC,
      u.precio ASC
  ", params = list(id_sel, id_sel, id_sel, id_sel, id_sel))

  if (!is.null(filtro_estado) && filtro_estado != "Todos" && nrow(eq_df) > 0) {
    eq_df <- eq_df[eq_df$estado == filtro_estado, , drop = FALSE]
  }

  list(base = base_df, equivalentes = eq_df)
}

registrar_correcciones_taller_1()
