-- esquema_texto.sql — Tablas y vistas nuevas del Taller 4 (procesamiento del texto).
--
-- Las crea reconstruir_texto.py. No modifican ninguna tabla de los talleres 1 y 2: el texto
-- original sigue en anuncios y observaciones, y aquí solo se guardan versiones procesadas.
-- Cada reconstrucción borra y vuelve a llenar SOLO estas tablas.

CREATE TABLE IF NOT EXISTS documentos_texto (
    id_anuncio            TEXT PRIMARY KEY,          -- id_comercio:sku_comercio
    id_comercio           TEXT NOT NULL,
    sku_comercio          TEXT NOT NULL,
    documento             TEXT NOT NULL,             -- nombre | presentación | marca | laboratorio | principio activo
    documento_normalizado TEXT NOT NULL,             -- sin HTML, minúsculas, sin tildes, números arreglados
    tokens                TEXT NOT NULL,             -- tokens finales (los que usan TF-IDF y BM25), separados por espacio
    n_tokens              INTEGER NOT NULL,
    texto_emparejamiento  TEXT NOT NULL,             -- nombre | presentación (lo que usa el emparejamiento)
    descripcion_limpia    TEXT,                      -- descripción sin HTML, plantillas ni registro INVIMA (no entra a los modelos)
    largo_descripcion     INTEGER
);

CREATE TABLE IF NOT EXISTS gazetteer_marcas (
    variante   TEXT PRIMARY KEY,                     -- escritura de la marca o laboratorio (limpia)
    marca      TEXT NOT NULL,                        -- marca canónica a la que se une
    frecuencia INTEGER,                              -- veces que aparece en los campos marca y laboratorio
    similitud  REAL                                  -- similitud de Levenshtein normalizada con la canónica
);

CREATE TABLE IF NOT EXISTS atributos_texto (
    id_anuncio         TEXT PRIMARY KEY,
    id_comercio        TEXT NOT NULL,
    sku_comercio       TEXT NOT NULL,
    principio_activo   TEXT,
    subcategoria_texto TEXT,
    marca              TEXT,                         -- marca comercial o, en genéricos, el laboratorio
    concentracion      TEXT,                         -- '500 mg', '875/125 mg', '250 mg/5 ml'
    forma              TEXT,
    forma_grupo        TEXT,                         -- SOLIDO ORAL, LIQUIDO ORAL, INYECTABLE...
    variante           TEXT,                         -- concentración + forma
    unidades           INTEGER,                      -- unidades del empaque (tabletas, frascos...)
    contenido_unitario REAL,
    contenido_total    REAL,
    unidad             TEXT CHECK (unidad IN ('mL', 'g', 'unidad') OR unidad IS NULL),
    fecha              TEXT NOT NULL
);

CREATE TABLE IF NOT EXISTS emparejamientos_auto (
    id_anuncio_a  TEXT NOT NULL,
    id_anuncio_b  TEXT NOT NULL,
    comercio_a    TEXT NOT NULL,
    comercio_b    TEXT NOT NULL,
    puntaje       REAL NOT NULL,                     -- similitud coseno de n-gramas de caracteres
    metodo        TEXT NOT NULL,
    umbral        REAL NOT NULL,
    estado        TEXT NOT NULL CHECK (estado IN ('propuesta', 'validada', 'rechazada')),
    fuente_estado TEXT,                              -- revisión manual, EAN coincide o NULL
    fecha         TEXT NOT NULL,
    PRIMARY KEY (id_anuncio_a, id_anuncio_b)
);

CREATE TABLE IF NOT EXISTS grupos_auto (
    id_grupo     TEXT NOT NULL,                      -- G001, G002...
    id_anuncio   TEXT PRIMARY KEY,
    id_comercio  TEXT NOT NULL,
    sku_comercio TEXT NOT NULL,
    n_comercios  INTEGER NOT NULL,
    consistente  INTEGER NOT NULL,                   -- 1 si tiene a lo sumo un anuncio por comercio
    validado     INTEGER NOT NULL,                   -- 1 si todos sus pares están validados y está en los 3 comercios
    es_comparable INTEGER NOT NULL,                  -- 1 si coincide con uno de los comparables P01-P10
    descripcion  TEXT
);

CREATE TABLE IF NOT EXISTS temas (
    id_tema    INTEGER PRIMARY KEY,
    nombre     TEXT NOT NULL,
    terminos   TEXT NOT NULL,
    n_anuncios INTEGER NOT NULL
);

CREATE TABLE IF NOT EXISTS temas_anuncios (
    id_anuncio TEXT PRIMARY KEY,
    id_tema    INTEGER NOT NULL REFERENCES temas (id_tema)
);

-- Productos de la canasta: los comparables del Taller 2 (P01-P10) y los grupos del
-- emparejamiento automático validados en los tres comercios (sin repetir un comparable).
DROP VIEW IF EXISTS v_productos_canasta;
CREATE VIEW v_productos_canasta AS
SELECT id_producto, descripcion, 'comparable (Taller 2)' AS origen FROM productos
UNION ALL
SELECT id_grupo, MIN(descripcion), 'emparejamiento automático'
FROM grupos_auto
WHERE validado = 1 AND es_comparable = 0
GROUP BY id_grupo;

DROP VIEW IF EXISTS v_canasta;
CREATE VIEW v_canasta AS
SELECT id_ejecucion, id_comercio, id_producto, precio, disponibilidad
FROM v_comparables
UNION ALL
SELECT v.id_ejecucion, v.id_comercio, g.id_grupo, v.precio, v.disponibilidad
FROM v_observaciones v
JOIN grupos_auto g ON g.id_comercio = v.id_comercio AND g.sku_comercio = v.sku_comercio
WHERE g.validado = 1 AND g.es_comparable = 0 AND v.descartada = 0;
