"""esquema.py - Estructura de la base SQLite: tablas, restricciones, índices, vistas y diccionario de datos.

Es la única fuente de verdad del esquema. `crear_esquema(con)` es idempotente (no borra datos) y la usan el
scraper, el procesamiento, la aplicación y las pruebas. El diccionario de datos (`diccionario_datos.md`) se
genera desde aquí con `python generar_diccionario.py`.

Herencia del Taller 1: se conservan los campos exigidos allí (comercio, producto, marca y subcategoría,
presentación, precio, promoción, URL, texto original, fecha y hora ISO 8601, comparable y ejecución) y se añaden
las tablas y columnas del Taller 2 (correcciones, rechazos, disponibilidad, contenido normalizado, vistas e índices).
"""
from __future__ import annotations

import sqlite3

VERSION_ESQUEMA = 2

COMERCIOS_INICIALES = [
    ("larebaja", "La Rebaja", "https://www.larebajavirtual.com"),
    ("cafam", "Droguerías Cafam", "https://www.drogueriascafam.com.co"),
    ("locatel", "Locatel Colombia", "https://www.locatelcolombia.com"),
]

TABLAS = """
CREATE TABLE IF NOT EXISTS comercios (
    comercio TEXT PRIMARY KEY, nombre TEXT NOT NULL, base_url TEXT);

CREATE TABLE IF NOT EXISTS ejecuciones (
    ejecucion_id TEXT NOT NULL,
    comercio TEXT NOT NULL REFERENCES comercios(comercio),
    inicio TEXT NOT NULL, fin TEXT, modo TEXT,
    n_registros INTEGER, n_productos INTEGER, total_sitio INTEGER,
    estado TEXT CHECK (estado IN ('completa','parcial','fallida')),
    notas TEXT,
    PRIMARY KEY (ejecucion_id, comercio));

CREATE TABLE IF NOT EXISTS anuncios (
    anuncio_id INTEGER PRIMARY KEY AUTOINCREMENT,
    comercio TEXT NOT NULL REFERENCES comercios(comercio),
    producto_id TEXT, sku_comercio TEXT NOT NULL, ean TEXT, referencia TEXT,
    nombre_original TEXT, marca_original TEXT, descripcion_original TEXT,
    categoria_origen TEXT, categoria_consulta TEXT, url TEXT, texto_original TEXT,
    primera_ejecucion TEXT,
    UNIQUE (comercio, sku_comercio));

CREATE TABLE IF NOT EXISTS observaciones (
    obs_id INTEGER PRIMARY KEY AUTOINCREMENT,
    ejecucion_id TEXT NOT NULL, comercio TEXT NOT NULL,
    anuncio_id INTEGER NOT NULL REFERENCES anuncios(anuncio_id),
    fecha_hora TEXT NOT NULL,
    precio REAL CHECK (precio IS NULL OR precio > 0),
    precio_lista REAL, en_promocion INTEGER CHECK (en_promocion IN (0,1)),
    disponible INTEGER CHECK (disponible IN (0,1)),
    moneda TEXT DEFAULT 'COP', url TEXT, raw_clave TEXT,
    descartada INTEGER NOT NULL DEFAULT 0 CHECK (descartada IN (0,1)), motivo_descarte TEXT,
    CHECK (precio IS NOT NULL OR descartada = 1),
    UNIQUE (comercio, anuncio_id, fecha_hora),
    UNIQUE (ejecucion_id, anuncio_id),
    FOREIGN KEY (ejecucion_id, comercio) REFERENCES ejecuciones(ejecucion_id, comercio));

CREATE TABLE IF NOT EXISTS observaciones_rechazadas (
    rechazo_id INTEGER PRIMARY KEY AUTOINCREMENT,
    ejecucion_id TEXT NOT NULL, comercio TEXT NOT NULL,
    sku_comercio TEXT, nombre_original TEXT, url TEXT, fecha_hora TEXT,
    precio REAL, disponible INTEGER, raw_clave TEXT,
    motivo TEXT NOT NULL, registrado TEXT NOT NULL,
    UNIQUE (ejecucion_id, comercio, sku_comercio, motivo));

CREATE TABLE IF NOT EXISTS correcciones (
    correccion_id INTEGER PRIMARY KEY AUTOINCREMENT,
    fecha TEXT NOT NULL, tabla TEXT NOT NULL, registro TEXT NOT NULL, campo TEXT NOT NULL,
    valor_anterior TEXT, valor_nuevo TEXT, motivo TEXT NOT NULL);

CREATE TABLE IF NOT EXISTS clasificacion (
    anuncio_id INTEGER PRIMARY KEY REFERENCES anuncios(anuncio_id),
    en_categoria INTEGER CHECK (en_categoria IN (0,1)), motivo_categoria TEXT, confianza_categoria TEXT,
    principio_activo_std TEXT, forma TEXT, venta TEXT, es_paquete_promo INTEGER, pediatrico INTEGER, ean_norm TEXT,
    marca_std TEXT, subcategoria_std TEXT, concentracion TEXT,
    contenido_valor REAL, contenido_unidad TEXT, contenido_total REAL, unidad_base TEXT,
    n_dup_en_comercio INTEGER, dup_conflicto INTEGER);

CREATE TABLE IF NOT EXISTS productos (
    producto_id TEXT PRIMARY KEY, descripcion TEXT, marca_std TEXT, subcategoria_std TEXT,
    contenido_valor REAL, contenido_unidad TEXT, contenido_total REAL, unidad_base TEXT,
    unidades_empaque INTEGER, concentracion TEXT, comparable INTEGER NOT NULL DEFAULT 0,
    principio_activo_std TEXT);

CREATE TABLE IF NOT EXISTS correspondencia (
    anuncio_id INTEGER PRIMARY KEY REFERENCES anuncios(anuncio_id),
    producto_id TEXT REFERENCES productos(producto_id),
    comparable INTEGER NOT NULL DEFAULT 0, regla TEXT);

CREATE TABLE IF NOT EXISTS obs_comparable (
    obs_id INTEGER PRIMARY KEY REFERENCES observaciones(obs_id),
    ejecucion_id TEXT NOT NULL, comparable INTEGER NOT NULL);

CREATE TABLE IF NOT EXISTS familias (
    producto_id TEXT PRIMARY KEY REFERENCES productos(producto_id),
    familia TEXT NOT NULL, n_tamanos INTEGER);
"""

INDICES = """
CREATE INDEX IF NOT EXISTS ix_obs_ejecucion ON observaciones (ejecucion_id);
CREATE INDEX IF NOT EXISTS ix_obs_anuncio_fecha ON observaciones (anuncio_id, fecha_hora);
CREATE INDEX IF NOT EXISTS ix_obs_comercio ON observaciones (comercio);
CREATE INDEX IF NOT EXISTS ix_obs_precio ON observaciones (precio);
CREATE INDEX IF NOT EXISTS ix_obs_fecha ON observaciones (fecha_hora);
CREATE INDEX IF NOT EXISTS ix_anuncios_comercio ON anuncios (comercio);
CREATE INDEX IF NOT EXISTS ix_clasif_categoria ON clasificacion (en_categoria);
CREATE INDEX IF NOT EXISTS ix_clasif_marca ON clasificacion (marca_std);
CREATE INDEX IF NOT EXISTS ix_clasif_subcategoria ON clasificacion (subcategoria_std);
CREATE INDEX IF NOT EXISTS ix_corresp_producto ON correspondencia (producto_id);
CREATE INDEX IF NOT EXISTS ix_obscomp_ejecucion ON obs_comparable (ejecucion_id, comparable);
CREATE INDEX IF NOT EXISTS ix_rech_ejecucion ON observaciones_rechazadas (ejecucion_id);
"""

# Las vistas se recrean siempre (DROP + CREATE) para que los cambios de definición queden aplicados.
# El orden respeta las dependencias.
VISTAS = {
    "v_observaciones": """
        SELECT o.obs_id, o.ejecucion_id, o.fecha_hora, substr(o.fecha_hora, 1, 10) AS fecha,
               a.comercio, c.nombre AS comercio_nombre, a.anuncio_id, a.sku_comercio, a.ean,
               a.nombre_original, a.marca_original, a.descripcion_original, a.texto_original,
               a.url AS url_anuncio, COALESCE(o.url, a.url) AS url_extraccion, o.raw_clave,
               o.precio, o.precio_lista, o.en_promocion, o.disponible,
               CASE o.disponible WHEN 1 THEN 'disponible' WHEN 0 THEN 'agotado' ELSE 'sin_dato' END AS disponibilidad,
               o.moneda,
               cl.en_categoria, cl.motivo_categoria, cl.confianza_categoria, cl.principio_activo_std,
               cl.subcategoria_std, cl.marca_std, cl.concentracion, cl.contenido_valor, cl.contenido_unidad,
               cl.contenido_total, cl.unidad_base, cl.es_paquete_promo, cl.n_dup_en_comercio, cl.dup_conflicto,
               co.producto_id, co.regla, COALESCE(oc.comparable, 0) AS comparable,
               CASE WHEN o.precio IS NOT NULL AND cl.contenido_total > 0 THEN o.precio * 1.0 / cl.contenido_total END
                    AS precio_unitario
        FROM observaciones o
        JOIN anuncios a ON a.anuncio_id = o.anuncio_id
        JOIN comercios c ON c.comercio = a.comercio
        LEFT JOIN clasificacion cl ON cl.anuncio_id = a.anuncio_id
        LEFT JOIN correspondencia co ON co.anuncio_id = a.anuncio_id
        LEFT JOIN obs_comparable oc ON oc.obs_id = o.obs_id
        WHERE o.descartada = 0""",
    "v_ultimo_precio": """
        SELECT * FROM (
            SELECT v.*, ROW_NUMBER() OVER (PARTITION BY v.anuncio_id ORDER BY v.fecha_hora DESC) AS orden
            FROM v_observaciones v WHERE v.en_categoria = 1 AND v.precio IS NOT NULL) WHERE orden = 1""",
    "v_cambios_precio": """
        SELECT * FROM (
            SELECT v.anuncio_id, v.comercio, v.comercio_nombre, v.nombre_original, v.marca_std, v.producto_id,
                   v.url_extraccion AS url, v.ejecucion_id, v.fecha_hora, v.precio AS precio_nuevo,
                   LAG(v.precio) OVER w AS precio_anterior,
                   LAG(v.ejecucion_id) OVER w AS ejecucion_anterior,
                   LAG(v.fecha_hora) OVER w AS fecha_anterior,
                   v.precio - LAG(v.precio) OVER w AS variacion_cop,
                   100.0 * (v.precio - LAG(v.precio) OVER w) / LAG(v.precio) OVER w AS variacion_pct
            FROM v_observaciones v WHERE v.en_categoria = 1 AND v.precio IS NOT NULL
            WINDOW w AS (PARTITION BY v.anuncio_id ORDER BY v.fecha_hora)) WHERE precio_anterior IS NOT NULL""",
    "v_comparables": """
        SELECT * FROM v_observaciones WHERE comparable = 1""",
    "v_disponibilidad": """
        SELECT e.ejecucion_id, a.anuncio_id, a.comercio, a.nombre_original,
               CASE WHEN o.obs_id IS NULL THEN 'no_observado'
                    WHEN o.disponible = 1 THEN 'disponible'
                    WHEN o.disponible = 0 THEN 'agotado'
                    ELSE 'sin_dato' END AS estado
        FROM anuncios a
        JOIN clasificacion cl ON cl.anuncio_id = a.anuncio_id AND cl.en_categoria = 1
        JOIN ejecuciones e ON e.comercio = a.comercio AND e.ejecucion_id >= a.primera_ejecucion
                          AND e.estado <> 'fallida'
        LEFT JOIN observaciones o ON o.anuncio_id = a.anuncio_id AND o.ejecucion_id = e.ejecucion_id
                                 AND o.descartada = 0""",
}


def crear_esquema(con: sqlite3.Connection) -> None:
    """Crea (si no existen) tablas e índices y recrea las vistas. No borra datos."""
    con.execute("PRAGMA foreign_keys = ON")
    con.executescript(TABLAS)
    con.executescript(INDICES)
    for nombre in reversed(list(VISTAS)):
        con.execute(f"DROP VIEW IF EXISTS {nombre}")
    for nombre, sql in VISTAS.items():
        con.execute(f"CREATE VIEW {nombre} AS {sql}")
    con.executemany("INSERT OR IGNORE INTO comercios (comercio, nombre, base_url) VALUES (?,?,?)", COMERCIOS_INICIALES)
    con.execute(f"PRAGMA user_version = {VERSION_ESQUEMA}")
    con.commit()


# ---------------------------------------------------------------------------------------------
# Diccionario de datos: "tabla.columna" -> (significado, tipo / unidad / valores posibles)
# ---------------------------------------------------------------------------------------------
DESCRIPCION_OBJETOS = {
    "comercios": "Catálogo de comercios (farmacias) de los que se extraen precios.",
    "ejecuciones": "Una fila por comercio y corrida de recolección: registros recibidos, total que declara el sitio y estado.",
    "anuncios": "Cada producto tal como aparece publicado en un comercio (SKU del comercio); guarda el texto original sin limpiar.",
    "observaciones": "Precio de un anuncio en un momento dado (hecho). Solo entran observaciones que superan la validación; las del Taller 1 sin precio quedan marcadas como descartadas, no se borran.",
    "observaciones_rechazadas": "Registros que no superaron la validación antes de insertar, con el motivo del rechazo.",
    "correcciones": "Bitácora de correcciones a datos del Taller 1: fecha, registro afectado, valor anterior, valor nuevo y motivo.",
    "clasificacion": "Campos estandarizados derivados del texto original: pertenencia a la categoría, marca, subcategoría, contenido normalizado.",
    "productos": "Producto/presentación común entre comercios (mismo EAN y mismo contenido).",
    "correspondencia": "Enlaza cada anuncio con su producto común y marca si fue comparable.",
    "obs_comparable": "Si cada observación fue comparable DENTRO de su ejecución (producto presente con precio en todos los comercios).",
    "familias": "Agrupa presentaciones del mismo producto en distintos tamaños (para comparar precio por unidad).",
    "v_observaciones": "Vista base: observación válida + anuncio + clasificación + correspondencia + precio unitario.",
    "v_ultimo_precio": "Última observación de cada anuncio de la categoría (por fecha y hora).",
    "v_cambios_precio": "Pares de observaciones consecutivas del mismo anuncio (precio anterior vs. nuevo) en la categoría.",
    "v_comparables": "Observaciones de los productos comparables en su ejecución (presentes en todos los comercios).",
    "v_disponibilidad": "Estado de cada anuncio de la categoría en cada ejecución: disponible, agotado según el sitio, no observado o sin dato.",
}

COLUMNAS = {
    "comercios.comercio": ("Identificador corto del comercio (clave de carpeta en raw/).", "texto: larebaja | cafam | locatel"),
    "comercios.nombre": ("Nombre que se muestra en la aplicación.", "texto"),
    "comercios.base_url": ("Dirección base del sitio.", "URL"),
    "ejecuciones.ejecucion_id": ("Identificador de la corrida (hora de inicio en Colombia).", "texto AAAAMMDDTHHMMSS"),
    "ejecuciones.comercio": ("Comercio recolectado.", "texto, FK a comercios"),
    "ejecuciones.inicio": ("Inicio de la recolección del comercio.", "ISO 8601 con -05:00"),
    "ejecuciones.fin": ("Fin de la recolección del comercio.", "ISO 8601 con -05:00"),
    "ejecuciones.modo": ("Origen de los datos de la corrida.", "online | offline"),
    "ejecuciones.n_registros": ("Registros (SKU) recibidos del sitio, antes de validar.", "entero"),
    "ejecuciones.n_productos": ("Productos distintos recibidos.", "entero"),
    "ejecuciones.total_sitio": ("Total de resultados que declara el propio sitio, cuando lo informa.", "entero o NULL"),
    "ejecuciones.estado": ("Resultado de la corrida del comercio.", "completa | parcial | fallida"),
    "ejecuciones.notas": ("Detalle: insertados, rechazados, categorías, motivo del fallo.", "texto"),
    "anuncios.anuncio_id": ("Identificador interno del anuncio.", "entero"),
    "anuncios.comercio": ("Comercio donde se publica.", "texto, FK a comercios"),
    "anuncios.producto_id": ("Identificador del producto dentro del sitio (productId de VTEX).", "texto o NULL"),
    "anuncios.sku_comercio": ("SKU del anuncio en el comercio; con el comercio es único.", "texto"),
    "anuncios.ean": ("Código de barras, si el sitio lo publica.", "texto o NULL"),
    "anuncios.referencia": ("Referencia del producto en el sitio.", "texto o NULL"),
    "anuncios.nombre_original": ("Nombre del producto tal como lo publica el comercio (sin limpiar).", "texto"),
    "anuncios.marca_original": ("Marca tal como la publica el comercio.", "texto o NULL"),
    "anuncios.descripcion_original": ("Descripción publicada, sin limpiar.", "texto o NULL"),
    "anuncios.categoria_origen": ("Rutas de categoría del sitio a las que pertenece el producto.", "texto o NULL"),
    "anuncios.categoria_consulta": ("Categoría o sección consultada para llegar al producto.", "texto"),
    "anuncios.url": ("Dirección del anuncio.", "URL"),
    "anuncios.texto_original": ("Nombre, descripción y ficha técnica como se vieron en el sitio.", "texto"),
    "anuncios.primera_ejecucion": ("Primera ejecución en que se observó el anuncio.", "ejecucion_id"),
    "observaciones.obs_id": ("Identificador de la observación.", "entero"),
    "observaciones.ejecucion_id": ("Ejecución a la que pertenece.", "ejecucion_id"),
    "observaciones.comercio": ("Comercio de la observación.", "texto"),
    "observaciones.anuncio_id": ("Anuncio observado.", "entero, FK a anuncios"),
    "observaciones.fecha_hora": ("Momento en que se consultó el precio (hora de Colombia).", "ISO 8601 con -05:00"),
    "observaciones.precio": ("Precio vigente al momento de la consulta.", "COP, > 0 (NULL solo si está descartada)"),
    "observaciones.precio_lista": ("Precio antes del descuento, si el sitio lo muestra; si no, NULL.", "COP o NULL"),
    "observaciones.en_promocion": ("1 si el precio de lista es mayor que el precio vigente.", "1 | 0 | NULL"),
    "observaciones.disponible": ("Disponibilidad indicada por el sitio.", "1 disponible | 0 agotado | NULL sin dato"),
    "observaciones.moneda": ("Moneda.", "COP"),
    "observaciones.url": ("Página de la que se extrajo el precio.", "URL"),
    "observaciones.raw_clave": ("Archivo de la copia cruda en raw/<comercio>/<ejecucion>/ (sin .gz) que originó la observación.", "texto"),
    "observaciones.descartada": ("1 si la observación se marcó como descartada (no se borra).", "1 | 0"),
    "observaciones.motivo_descarte": ("Por qué se descartó.", "texto o NULL"),
    "observaciones_rechazadas.rechazo_id": ("Identificador del rechazo.", "entero"),
    "observaciones_rechazadas.ejecucion_id": ("Ejecución en que se rechazó.", "ejecucion_id"),
    "observaciones_rechazadas.comercio": ("Comercio del registro.", "texto"),
    "observaciones_rechazadas.sku_comercio": ("SKU del registro rechazado.", "texto o NULL"),
    "observaciones_rechazadas.nombre_original": ("Nombre del registro rechazado.", "texto o NULL"),
    "observaciones_rechazadas.url": ("URL del registro rechazado.", "URL o NULL"),
    "observaciones_rechazadas.fecha_hora": ("Fecha y hora de consulta, si existía.", "ISO 8601 o NULL"),
    "observaciones_rechazadas.precio": ("Precio recibido (puede faltar o ser inválido).", "COP o NULL"),
    "observaciones_rechazadas.disponible": ("Disponibilidad indicada (un agotado sin precio se registra aquí).", "1 | 0 | NULL"),
    "observaciones_rechazadas.raw_clave": ("Copia cruda de origen.", "texto"),
    "observaciones_rechazadas.motivo": ("Regla de validación que falló.", "texto"),
    "observaciones_rechazadas.registrado": ("Momento del rechazo.", "ISO 8601 con -05:00"),
    "correcciones.correccion_id": ("Identificador de la corrección.", "entero"),
    "correcciones.fecha": ("Fecha y hora en que se aplicó la corrección.", "ISO 8601 con -05:00"),
    "correcciones.tabla": ("Tabla afectada.", "texto"),
    "correcciones.registro": ("Registro afectado (llave legible).", "texto"),
    "correcciones.campo": ("Campo corregido.", "texto"),
    "correcciones.valor_anterior": ("Valor antes de corregir (tal como lo guardó el Taller 1).", "texto"),
    "correcciones.valor_nuevo": ("Valor después de corregir.", "texto"),
    "correcciones.motivo": ("Por qué se corrigió.", "texto"),
    "clasificacion.anuncio_id": ("Anuncio clasificado.", "entero, FK a anuncios"),
    "clasificacion.en_categoria": ("1 si pertenece a la categoría 29, 0 si queda excluido, NULL si hay que revisarlo.", "1 | 0 | NULL"),
    "clasificacion.motivo_categoria": ("Regla que decidió la pertenencia o la exclusión.", "texto"),
    "clasificacion.confianza_categoria": ("Cómo se obtuvo la clasificación.", "declarado | heredado por EAN"),
    "clasificacion.principio_activo_std": ("Principios activos detectados, estandarizados y unidos con '+'.", "texto o NULL"),
    "clasificacion.forma": ("Forma farmacéutica deducida del nombre.", "solido oral | liquido oral | topico (gel/crema/spray) | parche | NULL"),
    "clasificacion.venta": ("Condición de venta informada por el sitio.", "OTC | Con formula medica | No informado"),
    "clasificacion.es_paquete_promo": ("1 si el nombre indica oferta o paquete promocional (no es una presentación única).", "1 | 0"),
    "clasificacion.pediatrico": ("1 si el nombre indica uso pediátrico.", "1 | 0"),
    "clasificacion.ean_norm": ("EAN normalizado: solo dígitos, sin ceros a la izquierda, mínimo 8.", "texto o NULL"),
    "clasificacion.marca_std": ("Marca estandarizada (mayúsculas, sin tildes).", "texto o NULL"),
    "clasificacion.subcategoria_std": ("Subcategoría estandarizada por uso y vía de administración.", "texto o NULL"),
    "clasificacion.concentracion": ("Concentración estandarizada extraída del nombre ('500 mg', '1 %', '160 mg/5ml').", "texto o NULL"),
    "clasificacion.contenido_valor": ("Contenido declarado del empaque tal como se extrajo.", "número o NULL"),
    "clasificacion.contenido_unidad": ("Unidad del contenido extraído.", "ml | g | un | NULL"),
    "clasificacion.contenido_total": ("Contenido total normalizado (1 L = 1000 mL, 1 kg = 1000 g).", "mL, g o unidades"),
    "clasificacion.unidad_base": ("Unidad normalizada de contenido_total.", "mL | g | unidad"),
    "clasificacion.n_dup_en_comercio": ("Anuncios del mismo producto en el mismo comercio y ejecución.", "entero"),
    "clasificacion.dup_conflicto": ("1 si esos duplicados traen precios distintos.", "1 | 0"),
    "productos.producto_id": ("Identificador común: 'EAN' + código + '-' + contenido con formato fijo (p. ej. EAN7702132004330-16.0un).", "texto"),
    "productos.descripcion": ("Nombre más largo entre los anuncios del producto.", "texto"),
    "productos.marca_std": ("Marca más frecuente entre los anuncios.", "texto o NULL"),
    "productos.subcategoria_std": ("Subcategoría más frecuente entre los anuncios.", "texto o NULL"),
    "productos.contenido_valor": ("Contenido del empaque.", "número"),
    "productos.contenido_unidad": ("Unidad del contenido.", "ml | g | un"),
    "productos.contenido_total": ("Contenido total normalizado.", "mL, g o unidades"),
    "productos.unidad_base": ("Unidad normalizada de contenido_total.", "mL | g | unidad"),
    "productos.unidades_empaque": ("Número de unidades del empaque (1 si el contenido es ml o g).", "entero"),
    "productos.concentracion": ("Concentración estandarizada.", "texto o NULL"),
    "productos.comparable": ("1 si fue comparable (en los tres comercios con precio) en al menos una ejecución.", "1 | 0"),
    "productos.principio_activo_std": ("Unión de los principios activos que declare algún comercio.", "texto o NULL"),
    "correspondencia.anuncio_id": ("Anuncio.", "entero, FK a anuncios"),
    "correspondencia.producto_id": ("Producto común al que pertenece.", "texto, FK a productos"),
    "correspondencia.comparable": ("Si fue comparable en la última ejecución procesada.", "1 | 0"),
    "correspondencia.regla": ("Regla de correspondencia aplicada (R1 por EAN y contenido, R2 por marca, activos, concentración y contenido).", "texto"),
    "obs_comparable.obs_id": ("Observación.", "entero, FK a observaciones"),
    "obs_comparable.ejecucion_id": ("Ejecución de la observación.", "ejecucion_id"),
    "obs_comparable.comparable": ("1 si la observación fue comparable dentro de su ejecución.", "1 | 0"),
    "familias.producto_id": ("Presentación comparable.", "texto, FK a productos"),
    "familias.familia": ("Marca + principio activo + concentración + línea + unidad: presentaciones del mismo producto.", "texto"),
    "familias.n_tamanos": ("Cuántos tamaños distintos tiene la familia.", "entero"),
}

# Columnas que solo existen en las vistas.
COLUMNAS_VISTAS = {
    "fecha": ("Fecha (día) de la consulta.", "AAAA-MM-DD"),
    "comercio_nombre": ("Nombre del comercio para mostrar.", "texto"),
    "url_anuncio": ("Dirección del anuncio en el comercio.", "URL"),
    "url_extraccion": ("Página de la que se extrajo el precio.", "URL"),
    "disponibilidad": ("Estado de disponibilidad de la observación.", "disponible | agotado | sin_dato"),
    "precio_unitario": ("Precio por unidad de contenido = precio / contenido_total.", "COP por mL, g o unidad (según unidad_base)"),
    "orden": ("Posición de la observación por anuncio (1 = la más reciente).", "entero"),
    "precio_nuevo": ("Precio de la observación actual.", "COP"),
    "precio_anterior": ("Precio de la observación inmediatamente anterior del mismo anuncio.", "COP"),
    "ejecucion_anterior": ("Ejecución de la observación anterior.", "ejecucion_id"),
    "fecha_anterior": ("Fecha y hora de la observación anterior.", "ISO 8601"),
    "variacion_cop": ("precio_nuevo - precio_anterior.", "COP"),
    "variacion_pct": ("100 x variación / precio_anterior.", "%"),
    "estado": ("Estado del anuncio en la ejecución.", "disponible | agotado | no_observado | sin_dato"),
}


def descripcion_columna(objeto: str, columna: str) -> tuple[str, str]:
    """(significado, tipo/valores) de una columna de tabla o vista; busca en la tabla de origen."""
    if f"{objeto}.{columna}" in COLUMNAS:
        return COLUMNAS[f"{objeto}.{columna}"]
    if columna in COLUMNAS_VISTAS:
        return COLUMNAS_VISTAS[columna]
    for clave, v in COLUMNAS.items():
        if clave.split(".", 1)[1] == columna:
            return v
    return ("(sin descripción)", "")
