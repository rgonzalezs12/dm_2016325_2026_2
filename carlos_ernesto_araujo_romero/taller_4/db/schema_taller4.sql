-- =============================================================================
-- Esquema del Taller 4: objetos de texto sobre la base del Taller 2.
-- No modifica las tablas del Taller 2. Las versiones procesadas viven en
-- tablas propias y los textos originales permanecen intactos.
-- =============================================================================

PRAGMA foreign_keys = ON;

-- Un documento por anuncio (comercio + SKU), con la última observación.
-- Se conserva el texto original y se agregan las versiones procesadas.
CREATE TABLE IF NOT EXISTS documentos_texto (
  id_documento        TEXT PRIMARY KEY,
  id_comercio         TEXT NOT NULL,
  sku_comercio        TEXT NOT NULL,
  id_ejecucion        TEXT,
  id_observacion      INTEGER,
  nombre_original     TEXT NOT NULL,
  descripcion_original TEXT,
  nombre_limpio       TEXT NOT NULL,
  descripcion_limpia  TEXT,
  texto_procesado     TEXT NOT NULL,
  texto_normalizado   TEXT NOT NULL,
  tokens              TEXT,
  n_chars_nombre      INTEGER,
  n_chars_texto       INTEGER,
  aporta_descripcion  INTEGER NOT NULL DEFAULT 0 CHECK (aporta_descripcion IN (0, 1)),
  n_observaciones     INTEGER,
  id_producto_comun   TEXT,
  es_comparable       INTEGER NOT NULL DEFAULT 0 CHECK (es_comparable IN (0, 1)),
  subcategoria        TEXT,
  categoria_sitio     TEXT,
  marca_sitio         TEXT,
  url_producto        TEXT,
  fecha_consulta      TEXT,
  estado_disponibilidad TEXT,
  precio_cop          REAL,
  precio_lista_cop    REAL,
  es_promocion        INTEGER NOT NULL DEFAULT 0 CHECK (es_promocion IN (0, 1)),
  descuento_pct       REAL,
  contenido_total     REAL,
  unidad_normalizada  TEXT,
  precio_por_unidad   REAL,
  unidad_precio       TEXT,
  UNIQUE (id_comercio, sku_comercio)
);

CREATE TABLE IF NOT EXISTS atributos_texto (
  id_documento        TEXT PRIMARY KEY,
  marca               TEXT,
  marca_evidencia     TEXT,
  marca_origen        TEXT,
  contenido_total     REAL,
  contenido_unidad    TEXT,
  contenido_unidades  INTEGER,
  contenido_origen    TEXT,
  variante            TEXT,
  fecha_extraccion    TEXT,
  FOREIGN KEY (id_documento) REFERENCES documentos_texto(id_documento)
);

-- Pares propuestos por el método. estado: propuesta, validada o rechazada.
CREATE TABLE IF NOT EXISTS emparejamientos_auto (
  id_emparejamiento   INTEGER PRIMARY KEY AUTOINCREMENT,
  id_documento_a      TEXT NOT NULL,
  id_documento_b      TEXT NOT NULL,
  id_comercio_a       TEXT NOT NULL,
  id_comercio_b       TEXT NOT NULL,
  puntaje             REAL NOT NULL,
  similitud           REAL,
  puntaje_atributos   REAL,
  metodo              TEXT NOT NULL,
  estado              TEXT NOT NULL DEFAULT 'propuesta'
                      CHECK (estado IN ('propuesta', 'validada', 'rechazada', 'baja')),
  evidencia           TEXT,
  fecha_registro      TEXT NOT NULL,
  UNIQUE (id_documento_a, id_documento_b),
  FOREIGN KEY (id_documento_a) REFERENCES documentos_texto(id_documento),
  FOREIGN KEY (id_documento_b) REFERENCES documentos_texto(id_documento)
);

-- Grupos conectados por emparejamientos de alta confianza. Un grupo puede
-- tener como máximo un anuncio por comercio.
CREATE TABLE IF NOT EXISTS grupos_auto (
  id_grupo            TEXT NOT NULL,
  id_documento        TEXT NOT NULL,
  id_comercio         TEXT NOT NULL,
  nombre_grupo        TEXT NOT NULL,
  n_comercios         INTEGER NOT NULL,
  puntaje_min         REAL,
  estado              TEXT NOT NULL DEFAULT 'propuesta'
                      CHECK (estado IN ('propuesta', 'validada', 'rechazada')),
  fecha_registro      TEXT NOT NULL,
  PRIMARY KEY (id_grupo, id_documento),
  FOREIGN KEY (id_documento) REFERENCES documentos_texto(id_documento)
);

CREATE TABLE IF NOT EXISTS documentos_temas (
  id_documento        TEXT PRIMARY KEY,
  tema                INTEGER NOT NULL,
  nombre_tema         TEXT NOT NULL,
  distancia           REAL,
  fecha_registro      TEXT NOT NULL,
  FOREIGN KEY (id_documento) REFERENCES documentos_texto(id_documento)
);

CREATE INDEX IF NOT EXISTS ix_documentos_comercio
  ON documentos_texto (id_comercio, subcategoria, marca_sitio);
CREATE INDEX IF NOT EXISTS ix_documentos_precio
  ON documentos_texto (precio_cop, unidad_normalizada);
CREATE INDEX IF NOT EXISTS ix_documentos_comparable
  ON documentos_texto (es_comparable, id_producto_comun);
CREATE INDEX IF NOT EXISTS ix_atributos_marca
  ON atributos_texto (marca, contenido_unidad, contenido_total);
CREATE INDEX IF NOT EXISTS ix_emparejamientos_a
  ON emparejamientos_auto (id_documento_a, puntaje DESC);
CREATE INDEX IF NOT EXISTS ix_emparejamientos_b
  ON emparejamientos_auto (id_documento_b, puntaje DESC);
CREATE INDEX IF NOT EXISTS ix_grupos_comercio
  ON grupos_auto (id_comercio, estado);
CREATE INDEX IF NOT EXISTS ix_temas
  ON documentos_temas (tema);

-- Vista de grupos automáticos con su cobertura y precio mínimo.
DROP VIEW IF EXISTS v_grupos_auto;
CREATE VIEW v_grupos_auto AS
SELECT
  g.id_grupo,
  g.nombre_grupo,
  g.n_comercios,
  g.puntaje_min,
  g.estado,
  COUNT(DISTINCT g.id_comercio) AS n_comercios_reales,
  GROUP_CONCAT(DISTINCT c.nombre) AS comercios,
  MIN(d.precio_cop) AS precio_min,
  MAX(d.precio_cop) AS precio_max
FROM grupos_auto g
JOIN documentos_texto d ON d.id_documento = g.id_documento
JOIN comercios c ON c.id_comercio = g.id_comercio
GROUP BY g.id_grupo;

-- Vista de documentos con sus atributos, para la interfaz.
DROP VIEW IF EXISTS v_documentos_texto;
CREATE VIEW v_documentos_texto AS
SELECT
  d.*,
  a.marca, a.marca_evidencia, a.marca_origen,
  a.contenido_unidades, a.contenido_origen,
  a.variante,
  t.tema, t.nombre_tema,
  c.nombre AS comercio
FROM documentos_texto d
LEFT JOIN atributos_texto a ON a.id_documento = d.id_documento
LEFT JOIN documentos_temas t ON t.id_documento = d.id_documento
LEFT JOIN comercios c ON c.id_comercio = d.id_comercio;
