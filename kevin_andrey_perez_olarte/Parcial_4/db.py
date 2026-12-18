"""db.py - Capa de acceso a datos (Taller 2, Módulo 3). NO importa Streamlit y no contiene interfaz.

- Todas las consultas se calculan con SQL sobre SQLite (nunca se lee la tabla completa para filtrar en memoria).
- Los valores del usuario van SIEMPRE como parámetros con nombre (:p0, :p1...). En el texto SQL solo se insertan
  marcadores generados aquí, nunca texto del usuario.
- La conexión es de solo lectura, se abre y se cierra en cada función (`conexion()` es un gestor de contexto).
- Las vistas usadas directamente: v_observaciones, v_ultimo_precio, v_cambios_precio, v_comparables, v_disponibilidad.
"""
from __future__ import annotations

import os
import re
import sqlite3
import unicodedata
from contextlib import contextmanager
from dataclasses import dataclass
from pathlib import Path
from typing import Iterable, Optional

import pandas as pd

import validacion

AQUI = Path(__file__).resolve().parent
RUTA_DB = Path(os.environ.get("COMPARADOR_DB", AQUI / "comparador_precios.sqlite"))   # rutas relativas al proyecto
MAX_PALABRAS = 6


class BaseNoDisponible(RuntimeError):
    """La base no existe o no tiene el esquema esperado."""


def _sin_tildes(texto) -> str:
    if texto is None:
        return ""
    t = unicodedata.normalize("NFD", str(texto).lower())
    return "".join(c for c in t if unicodedata.category(c) != "Mn")


@contextmanager
def conexion(ruta: Optional[Path] = None):
    """Abre la base en SOLO LECTURA y la cierra siempre al salir."""
    ruta = Path(ruta or RUTA_DB)
    if not ruta.exists():
        raise BaseNoDisponible(f"No se encontró la base de datos ({ruta.name}).")
    con = sqlite3.connect(f"{ruta.resolve().as_uri()}?mode=ro", uri=True)
    con.create_function("norm", 1, _sin_tildes, deterministic=True)
    try:
        yield con
    finally:
        con.close()


def _q(sql: str, params: Optional[dict] = None, ruta=None) -> pd.DataFrame:
    with conexion(ruta) as con:
        return pd.read_sql_query(sql, con, params=params or {})


def _in(prefijo: str, valores: Iterable, params: dict) -> str:
    """Devuelve ':p0,:p1,...' y agrega los valores a `params` (solo marcadores en el SQL)."""
    marcas = []
    for i, v in enumerate(valores):
        params[f"{prefijo}{i}"] = v
        marcas.append(f":{prefijo}{i}")
    return ",".join(marcas) if marcas else "NULL"


# ---------------------------------------------------------------------------------------------
# Filtros
# ---------------------------------------------------------------------------------------------
@dataclass(frozen=True)
class Filtros:
    """Filtros combinables del panel lateral. Es hashable (se usa como clave de la caché)."""
    ejecucion: str = ""
    comercios: tuple = ()
    subcategorias: tuple = ()
    marcas: tuple = ()
    precio_min: Optional[float] = None
    precio_max: Optional[float] = None
    solo_promo: bool = False
    solo_comparables: bool = False
    texto: str = ""


def _where(f: Filtros, params: dict, alias: str = "v") -> str:
    """Condiciones adicionales (empiezan con ' AND') para la vista v_observaciones."""
    c = []
    if f.comercios:
        c.append(f"{alias}.comercio IN ({_in('com', f.comercios, params)})")
    if f.subcategorias:
        c.append(f"{alias}.subcategoria_std IN ({_in('sub', f.subcategorias, params)})")
    if f.marcas:
        c.append(f"{alias}.marca_std IN ({_in('mar', f.marcas, params)})")
    if f.precio_min is not None:
        params["pmin"] = float(f.precio_min)
        c.append(f"{alias}.precio >= :pmin")
    if f.precio_max is not None:
        params["pmax"] = float(f.precio_max)
        c.append(f"{alias}.precio <= :pmax")
    if f.solo_promo:
        c.append(f"{alias}.en_promocion = 1")
    if f.solo_comparables:
        c.append(f"{alias}.comparable = 1")
    palabras = validacion.validar_texto(f.texto).split()[:MAX_PALABRAS]
    for i, p in enumerate(palabras):
        params[f"t{i}"] = "%" + re.sub(r"([\\%_])", r"\\\1", _sin_tildes(p)) + "%"
        c.append(f"(norm({alias}.nombre_original) LIKE :t{i} ESCAPE '\\' "
                 f"OR norm({alias}.texto_original) LIKE :t{i} ESCAPE '\\')")
    return "".join(" AND " + x for x in c)


# Enlace absoluto al anuncio (algunos comercios entregan rutas relativas)
_ENLACE = ("CASE WHEN v.url_anuncio LIKE 'http%' THEN v.url_anuncio "
           "ELSE (SELECT base_url FROM comercios WHERE comercio = v.comercio) || v.url_anuncio END")
_BASE = "FROM v_observaciones v WHERE v.en_categoria = 1 AND v.precio IS NOT NULL AND v.ejecucion_id = :ejec"


def _p(f: Filtros) -> dict:
    return {"ejec": f.ejecucion}


# ---------------------------------------------------------------------------------------------
# Ejecuciones y opciones de filtro
# ---------------------------------------------------------------------------------------------
def ejecuciones(ruta=None) -> pd.DataFrame:
    """Una fila por ejecución (la más reciente primero): fecha de captura, comercios, observaciones y estado global."""
    df = _q("""SELECT e.ejecucion_id, MIN(substr(o.fecha_hora, 1, 10)) AS fecha, MIN(o.fecha_hora) AS inicio,
                      COUNT(DISTINCT e.comercio) AS comercios, COUNT(o.obs_id) AS observaciones,
                      MIN(CASE e.estado WHEN 'fallida' THEN 0 WHEN 'parcial' THEN 1 ELSE 2 END) AS _rango,
                      MAX(e.modo) AS modo
               FROM ejecuciones e LEFT JOIN observaciones o ON o.ejecucion_id = e.ejecucion_id AND o.comercio = e.comercio
               GROUP BY e.ejecucion_id ORDER BY e.ejecucion_id DESC""", ruta=ruta)
    df["estado"] = df["_rango"].map({0: "fallida", 1: "parcial", 2: "completa"})
    return df.drop(columns="_rango")


def ultima_ejecucion(ruta=None) -> Optional[str]:
    """Ejecución completa en los 3 comercios más reciente (o None si no hay)."""
    e = ejecuciones(ruta)
    e = e[(e.estado == "completa") & (e.observaciones > 0)]
    return None if e.empty else str(e.ejecucion_id.iloc[0])


def comercios(ruta=None) -> pd.DataFrame:
    return _q("SELECT comercio, nombre FROM comercios ORDER BY nombre", ruta=ruta)


def opciones_filtros(ejecucion: str, ruta=None) -> dict:
    p = {"ejec": ejecucion}
    sub = _q(f"SELECT DISTINCT v.subcategoria_std AS x {_BASE} AND v.subcategoria_std IS NOT NULL ORDER BY 1", p, ruta)
    mar = _q(f"SELECT DISTINCT v.marca_std AS x {_BASE} AND v.marca_std IS NOT NULL ORDER BY 1", p, ruta)
    rng = _q(f"SELECT MIN(v.precio) AS lo, MAX(v.precio) AS hi {_BASE}", p, ruta)
    lo, hi = rng.iloc[0]
    return {"subcategorias": list(sub.x), "marcas": list(mar.x),
            "precio_min": 0.0 if pd.isna(lo) else float(lo), "precio_max": 0.0 if pd.isna(hi) else float(hi)}


# ---------------------------------------------------------------------------------------------
# Indicadores (todos con SQL)
# ---------------------------------------------------------------------------------------------
def productos_por_comercio(f: Filtros, ruta=None) -> pd.DataFrame:
    p = _p(f)
    return _q(f"""SELECT v.comercio_nombre AS comercio, COUNT(DISTINCT v.anuncio_id) AS productos, COUNT(*) AS observaciones
                  {_BASE}{_where(f, p)} GROUP BY v.comercio_nombre ORDER BY v.comercio_nombre""", p, ruta)


def pct_promocion(f: Filtros, ruta=None) -> Optional[float]:
    p = _p(f)
    r = _q(f"SELECT 100.0 * AVG(COALESCE(v.en_promocion, 0)) AS x {_BASE}{_where(f, p)}", p, ruta).x.iloc[0]
    return None if pd.isna(r) else float(r)


def mediana_por_subcategoria(f: Filtros, ruta=None) -> pd.DataFrame:
    p = _p(f)
    return _q(f"""WITH t AS (SELECT v.subcategoria_std AS subcategoria, v.precio,
                                    ROW_NUMBER() OVER (PARTITION BY v.subcategoria_std ORDER BY v.precio) AS rn,
                                    COUNT(*) OVER (PARTITION BY v.subcategoria_std) AS n
                             {_BASE}{_where(f, p)} AND v.subcategoria_std IS NOT NULL)
                  SELECT subcategoria, AVG(precio) AS mediana, MAX(n) AS n FROM t
                  WHERE rn IN ((n + 1) / 2, (n + 2) / 2) GROUP BY subcategoria ORDER BY mediana DESC""", p, ruta)


def brechas(ejecucion: str, ruta=None) -> pd.DataFrame:
    """Por presentación comparable: precio mínimo y máximo, ahorro (COP y %), comercios más barato (con empates)."""
    return _q("""WITH b AS (SELECT producto_id, comercio_nombre, precio FROM v_comparables WHERE ejecucion_id = :e),
                      m AS (SELECT producto_id, MIN(precio) AS pmin, MAX(precio) AS pmax, COUNT(*) AS n FROM b GROUP BY producto_id)
                 SELECT m.producto_id, p.descripcion, m.n AS comercios, m.pmin AS precio_min, m.pmax AS precio_max,
                        m.pmax - m.pmin AS ahorro_cop, ROUND(100.0 * (m.pmax - m.pmin) / m.pmax, 1) AS ahorro_pct,
                        (SELECT GROUP_CONCAT(b.comercio_nombre, ' / ') FROM b
                          WHERE b.producto_id = m.producto_id AND b.precio = m.pmin) AS mas_barato,
                        (SELECT COUNT(*) FROM b WHERE b.producto_id = m.producto_id AND b.precio = m.pmin) AS n_empatados
                 FROM m JOIN productos p ON p.producto_id = m.producto_id
                 ORDER BY ahorro_pct DESC, ahorro_cop DESC""", {"e": ejecucion}, ruta)


def ahorro_maximo(ejecucion: str, ruta=None) -> Optional[dict]:
    b = brechas(ejecucion, ruta)
    if b.empty:
        return None
    r = b.iloc[0]
    return {"producto": r.descripcion, "ahorro_cop": float(r.ahorro_cop), "ahorro_pct": float(r.ahorro_pct),
            "mas_barato": r.mas_barato}


# ---------------------------------------------------------------------------------------------
# Tabla y gráficos
# ---------------------------------------------------------------------------------------------
def tabla_productos(f: Filtros, ruta=None) -> pd.DataFrame:
    p = _p(f)
    return _q(f"""SELECT v.comercio_nombre AS comercio, v.nombre_original AS producto, v.marca_std AS marca,
                         CASE WHEN v.contenido_valor IS NOT NULL THEN printf('%g', v.contenido_valor) || ' ' || v.contenido_unidad END
                              AS presentacion,
                         v.precio, v.precio_unitario, v.unidad_base AS unidad_precio,
                         CASE v.en_promocion WHEN 1 THEN 'Sí' ELSE 'No' END AS promocion,
                         v.disponibilidad, v.fecha_hora AS fecha_consulta, {_ENLACE} AS enlace
                  {_BASE}{_where(f, p)} ORDER BY v.comercio_nombre, v.nombre_original""", p, ruta)


def distribucion_precios(f: Filtros, ruta=None) -> pd.DataFrame:
    p = _p(f)
    return _q(f"""SELECT v.comercio_nombre AS comercio, v.precio, v.nombre_original AS producto
                  {_BASE}{_where(f, p)}""", p, ruta)


def productos_comparables(ejecucion: str, ruta=None) -> pd.DataFrame:
    return _q("""SELECT DISTINCT c.producto_id, p.descripcion, p.contenido_valor, p.contenido_unidad, p.unidad_base
                 FROM v_comparables c JOIN productos p ON p.producto_id = c.producto_id
                 WHERE c.ejecucion_id = :e ORDER BY p.descripcion""", {"e": ejecucion}, ruta)


def serie_precio(producto_id: str, comercios: tuple = (), ruta=None) -> pd.DataFrame:
    """Evolución del precio de una presentación comparable: una fila por comercio y ejecución."""
    p = {"pid": producto_id}
    extra = f" AND c.comercio IN ({_in('com', comercios, p)})" if comercios else ""
    return _q(f"""SELECT c.fecha_hora, c.ejecucion_id, c.comercio_nombre AS comercio, c.precio
                  FROM v_observaciones c WHERE c.producto_id = :pid AND c.comparable = 1{extra}
                  ORDER BY c.fecha_hora""", p, ruta)


def unidades_comparables(ejecucion: str, ruta=None) -> list:
    return list(_q("""SELECT DISTINCT unidad_base AS u FROM v_comparables WHERE ejecucion_id = :e
                      AND unidad_base IS NOT NULL ORDER BY 1""", {"e": ejecucion}, ruta).u)


def precio_unitario_comparables(ejecucion: str, unidad: str, comercios: tuple = (), ruta=None) -> pd.DataFrame:
    """Precio por mL, g o unidad de las presentaciones comparables. Se pide UNA unidad: nunca se mezclan."""
    p = {"e": ejecucion, "u": unidad}
    extra = f" AND c.comercio IN ({_in('com', comercios, p)})" if comercios else ""
    return _q(f"""SELECT c.producto_id, p.descripcion AS producto, c.comercio_nombre AS comercio, c.precio,
                         c.precio_unitario, c.unidad_base
                  FROM v_comparables c JOIN productos p ON p.producto_id = c.producto_id
                  WHERE c.ejecucion_id = :e AND c.unidad_base = :u AND c.precio_unitario IS NOT NULL{extra}
                  ORDER BY p.descripcion, c.comercio_nombre""", p, ruta)


# ---------------------------------------------------------------------------------------------
# Cambios de precio entre dos ejecuciones (mismo anuncio, mismo comercio)
# ---------------------------------------------------------------------------------------------
def comparar_ejecuciones(ej_anterior: str, ej_nueva: str, umbral_pct: float = 10.0, comercios: tuple = (),
                         ruta=None) -> pd.DataFrame:
    """Una fila por anuncio con `tipo`: subio | bajo | igual | nuevo | no_observado.
    `grande` = 1 si |variación %| >= umbral. 'no_observado' NO significa agotado ni retirado."""
    p = {"a": ej_anterior, "b": ej_nueva, "umbral": float(umbral_pct)}
    extra = f" AND v.comercio IN ({_in('com', comercios, p)})" if comercios else ""
    base = (f"SELECT v.anuncio_id, v.comercio_nombre, v.nombre_original, v.marca_std, v.precio, {_ENLACE} AS url_anuncio "
            "FROM v_observaciones v WHERE v.en_categoria = 1 AND v.precio IS NOT NULL AND v.ejecucion_id = :{x}" + extra)
    return _q(f"""WITH a AS ({base.format(x='a')}), b AS ({base.format(x='b')})
        SELECT CASE WHEN b.precio > a.precio THEN 'subio' WHEN b.precio < a.precio THEN 'bajo' ELSE 'igual' END AS tipo,
               b.comercio_nombre AS comercio, b.nombre_original AS producto, b.marca_std AS marca,
               a.precio AS precio_anterior, b.precio AS precio_nuevo, b.precio - a.precio AS variacion_cop,
               100.0 * (b.precio - a.precio) / a.precio AS variacion_pct,
               CASE WHEN ABS(100.0 * (b.precio - a.precio) / a.precio) >= :umbral THEN 1 ELSE 0 END AS grande,
               b.url_anuncio AS enlace
        FROM a JOIN b ON a.anuncio_id = b.anuncio_id
        UNION ALL
        SELECT 'nuevo', b.comercio_nombre, b.nombre_original, b.marca_std, NULL, b.precio, NULL, NULL, 0, b.url_anuncio
        FROM b WHERE b.anuncio_id NOT IN (SELECT anuncio_id FROM a)
        UNION ALL
        SELECT 'no_observado', a.comercio_nombre, a.nombre_original, a.marca_std, a.precio, NULL, NULL, NULL, 0, a.url_anuncio
        FROM a WHERE a.anuncio_id NOT IN (SELECT anuncio_id FROM b)""", p, ruta)


def resumen_cambios(ej_anterior: str, ej_nueva: str, ruta=None) -> dict:
    d = comparar_ejecuciones(ej_anterior, ej_nueva, ruta=ruta)
    c = d.tipo.value_counts().to_dict()
    return {k: int(c.get(k, 0)) for k in ("subio", "bajo", "igual", "nuevo", "no_observado")}


def resumen_ejecucion(ejecucion: str, ruta=None) -> pd.DataFrame:
    """Resumen por comercio de una ejecución: recolectados, nuevos, cambios de precio y no observados
    (frente a la ejecución anterior de ese comercio; sin ejecución anterior esas columnas quedan vacías)."""
    filas = []
    with conexion(ruta) as con:
        for com, nombre, estado in con.execute(
                """SELECT e.comercio, c.nombre, e.estado FROM ejecuciones e JOIN comercios c USING (comercio)
                   WHERE e.ejecucion_id = ? ORDER BY c.nombre""", (ejecucion,)).fetchall():
            rec = con.execute("SELECT COUNT(DISTINCT anuncio_id) FROM observaciones WHERE ejecucion_id = ? AND comercio = ?",
                              (ejecucion, com)).fetchone()[0]
            nuevos = con.execute("SELECT COUNT(*) FROM anuncios WHERE comercio = ? AND primera_ejecucion = ?",
                                 (com, ejecucion)).fetchone()[0]
            prev = con.execute("""SELECT MAX(ejecucion_id) FROM ejecuciones WHERE comercio = ? AND ejecucion_id < ?
                                  AND estado <> 'fallida'""", (com, ejecucion)).fetchone()[0]
            cambios = no_obs = None
            if prev:
                cambios = con.execute("""SELECT COUNT(*) FROM observaciones n JOIN observaciones a
                      ON a.anuncio_id = n.anuncio_id AND a.ejecucion_id = ? AND a.descartada = 0
                      WHERE n.ejecucion_id = ? AND n.comercio = ? AND n.descartada = 0 AND n.precio <> a.precio""",
                                      (prev, ejecucion, com)).fetchone()[0]
                no_obs = con.execute("""SELECT COUNT(*) FROM observaciones a WHERE a.ejecucion_id = ? AND a.comercio = ?
                      AND a.descartada = 0 AND a.anuncio_id NOT IN
                      (SELECT anuncio_id FROM observaciones WHERE ejecucion_id = ?)""",
                                       (prev, com, ejecucion)).fetchone()[0]
            filas.append({"comercio": nombre, "estado": estado, "productos_recolectados": rec, "productos_nuevos": nuevos,
                          "cambios_de_precio": cambios, "no_observados": no_obs, "comparada_con": prev})
    return pd.DataFrame(filas)


# ---------------------------------------------------------------------------------------------
# Canasta
# ---------------------------------------------------------------------------------------------
def precios_canasta(ejecucion: str, producto_ids: Iterable, ruta=None) -> pd.DataFrame:
    p = {"e": ejecucion}
    ids = list(producto_ids)
    marcas = _in("pid", ids, p)
    return _q(f"""SELECT c.producto_id, p.descripcion, c.comercio, c.comercio_nombre, c.precio
                  FROM v_comparables c JOIN productos p ON p.producto_id = c.producto_id
                  WHERE c.ejecucion_id = :e AND c.producto_id IN ({marcas})""", p, ruta)


def calcular_canasta(precios: pd.DataFrame, cantidades: dict, comercios: list) -> dict:
    """Costo de la canasta por comercio (solo si tiene TODOS los productos), costo mínimo comprando cada producto donde
    es más barato y ahorro frente a comprar todo en un solo comercio.

    precios: columnas producto_id, descripcion, comercio_nombre, precio.  cantidades: {producto_id: unidades > 0}.
    comercios: nombres de los comercios que se comparan. Si falta un producto en un comercio, su total es None y se
    listan los faltantes (nunca se muestra un total incompleto)."""
    cantidades = {k: int(v) for k, v in cantidades.items() if int(v) > 0}
    if not cantidades:
        raise ValueError("La canasta está vacía.")
    pr = precios[precios.producto_id.isin(cantidades)].copy()
    pr["cantidad"] = pr.producto_id.map(cantidades)
    pr["subtotal"] = pr.precio * pr.cantidad
    nombres = dict(zip(pr.producto_id, pr.descripcion))
    filas = []
    for c in comercios:
        tiene = set(pr.loc[pr.comercio_nombre == c, "producto_id"])
        falta = [k for k in cantidades if k not in tiene]
        total = None if falta else float(pr.loc[pr.comercio_nombre == c, "subtotal"].sum())
        filas.append({"comercio": c, "costo": total, "completo": not falta,
                      "faltantes": [nombres.get(k, k) for k in falta]})
    por_comercio = pd.DataFrame(filas)
    sin_precio = [k for k in cantidades if k not in set(pr.producto_id)]
    minimo, detalle, ahorro = None, pd.DataFrame(), pd.DataFrame()
    if not sin_precio:
        orden = pr.sort_values(["producto_id", "precio", "comercio_nombre"])
        detalle = orden.groupby("producto_id").head(1)[["producto_id", "descripcion", "comercio_nombre", "precio",
                                                       "cantidad", "subtotal"]]
        pmin = pr.groupby("producto_id").precio.min()
        detalle = detalle.assign(empate=detalle.producto_id.map(
            pr[pr.precio == pr.producto_id.map(pmin)].groupby("producto_id").size() > 1))
        minimo = float(detalle.subtotal.sum())
        comp = por_comercio[por_comercio.completo].copy()
        if not comp.empty:
            comp["ahorro_cop"] = comp.costo - minimo
            comp["ahorro_pct"] = 100.0 * comp.ahorro_cop / comp.costo
            ahorro = comp[["comercio", "costo", "ahorro_cop", "ahorro_pct"]]
    return {"por_comercio": por_comercio, "minimo": minimo, "detalle_minimo": detalle, "ahorro": ahorro,
            "sin_precio": [nombres.get(k, k) for k in sin_precio]}


# ---------------------------------------------------------------------------------------------
# Calidad y trazabilidad de los datos
# ---------------------------------------------------------------------------------------------
def disponibilidad_resumen(ejecucion: str, ruta=None) -> pd.DataFrame:
    return _q("""SELECT d.comercio, d.estado, COUNT(*) AS anuncios FROM v_disponibilidad d
                 WHERE d.ejecucion_id = :e GROUP BY d.comercio, d.estado ORDER BY d.comercio, d.estado""", {"e": ejecucion}, ruta)


def rechazadas(ruta=None) -> pd.DataFrame:
    return _q("""SELECT ejecucion_id, comercio, sku_comercio, nombre_original, motivo, raw_clave
                 FROM observaciones_rechazadas ORDER BY ejecucion_id, comercio""", ruta=ruta)


def correcciones(ruta=None) -> pd.DataFrame:
    return _q("""SELECT fecha, tabla, registro, campo, valor_anterior, valor_nuevo, motivo
                 FROM correcciones ORDER BY correccion_id""", ruta=ruta)


def raw_claves(ruta=None) -> pd.DataFrame:
    return _q("""SELECT ejecucion_id, comercio, raw_clave, COUNT(*) AS observaciones FROM observaciones
                 WHERE raw_clave IS NOT NULL GROUP BY ejecucion_id, comercio, raw_clave""", ruta=ruta)


def ejecuciones_detalle(ruta=None) -> pd.DataFrame:
    """Tabla `ejecuciones` tal como está registrada (una fila por comercio y ejecución)."""
    return _q("""SELECT e.ejecucion_id, c.nombre AS comercio, e.modo, e.estado, e.n_registros, e.n_productos,
                        e.total_sitio, e.inicio, e.fin, e.notas
                 FROM ejecuciones e JOIN comercios c USING (comercio) ORDER BY e.ejecucion_id DESC, c.nombre""", ruta=ruta)


# ---------------------------------------------------------------------------------------------
# Taller 4: texto, atributos, emparejamientos y temas (las tablas las crea construir_objetos.py)
# ---------------------------------------------------------------------------------------------
def corpus_anuncios(ruta=None) -> pd.DataFrame:
    """Anuncios de la categoría con los textos originales (entrada de texto.construir_corpus)."""
    return _q("""SELECT a.anuncio_id, a.comercio, a.nombre_original, a.marca_original, a.descripcion_original,
                        a.texto_original, a.categoria_origen
                 FROM anuncios a JOIN clasificacion k USING (anuncio_id) WHERE k.en_categoria = 1
                 ORDER BY a.anuncio_id""", ruta=ruta)


def tablas_texto_existen(ruta=None) -> bool:
    with conexion(ruta) as con:
        return con.execute("SELECT COUNT(*) FROM sqlite_master WHERE name = 'atributos_texto'").fetchone()[0] > 0


def atributos_texto(ruta=None) -> pd.DataFrame:
    return _q("SELECT * FROM atributos_texto", ruta=ruta)


def info_objetos(ruta=None) -> dict:
    d = _q("SELECT clave, valor FROM objetos_info", ruta=ruta)
    return dict(zip(d.clave, d.valor))


def anuncios_permitidos(f: Filtros, ruta=None) -> list:
    """anuncio_id que cumplen los filtros del panel lateral en la ejecución elegida (para restringir el buscador)."""
    p = _p(f)
    return _q(f"SELECT DISTINCT v.anuncio_id {_BASE}{_where(f, p)}", p, ruta).anuncio_id.tolist()


def anuncios_con_precio(ids: Iterable, ejecucion: str, ruta=None) -> pd.DataFrame:
    """Precio de la ejecución, nombre, comercio, enlace y atributos de los anuncios dados."""
    p = {"ejec": ejecucion}
    marcas = _in("a", list(ids), p)
    return _q(f"""SELECT v.anuncio_id, v.comercio, v.comercio_nombre, v.nombre_original, v.marca_std, v.precio, v.precio_lista,
                         v.en_promocion, {_ENLACE} AS enlace, t.marca AS marca_texto, t.principio_activo, t.forma,
                         t.concentracion, t.contenido_total, t.contenido_unidad, t.n_paquete, t.fuente_contenido
                  FROM v_observaciones v LEFT JOIN atributos_texto t ON t.anuncio_id = v.anuncio_id
                  WHERE v.en_categoria = 1 AND v.precio IS NOT NULL AND v.ejecucion_id = :ejec
                    AND v.anuncio_id IN ({marcas})""", p, ruta)


def pares_de_anuncio(anuncio_id: int, ruta=None) -> pd.DataFrame:
    """Emparejamientos propuestos para un anuncio (el otro anuncio, puntaje, estado y motivo)."""
    return _q("""SELECT CASE WHEN anuncio_a = :a THEN anuncio_b ELSE anuncio_a END AS otro, puntaje, estado, metodo,
                        contenido_verificado, nota
                 FROM emparejamientos_auto WHERE anuncio_a = :a OR anuncio_b = :a ORDER BY puntaje DESC""",
              {"a": int(anuncio_id)}, ruta)


def grupos_canasta(ejecucion: str, incluir_propuestas: bool = False, ruta=None) -> pd.DataFrame:
    """Grupos equivalentes presentes en los 3 comercios, sin conflictos, con su precio por comercio en la ejecución.
    Excluye los que ya son «comparables» del Taller 2 (esos se ofrecen por la vía original).
    Por defecto solo los validados a mano; `incluir_propuestas` agrega los de emparejamiento automático sin revisar."""
    estados = ("validado",) if not incluir_propuestas else ("validado", "propuesto")
    p = {"ejec": ejecucion}
    marcas = _in("est", estados, p)
    return _q(f"""SELECT g.grupo_id AS producto_id, g.estado_grupo, v.comercio, v.comercio_nombre, v.precio, v.nombre_original,
                         t.marca AS marca_texto, t.contenido_total, t.contenido_unidad
                  FROM grupos_equivalentes g
                  JOIN v_observaciones v ON v.anuncio_id = g.anuncio_id AND v.ejecucion_id = :ejec AND v.precio IS NOT NULL
                  JOIN atributos_texto t ON t.anuncio_id = g.anuncio_id
                  WHERE g.n_comercios = 3 AND g.conflicto = 0 AND g.estado_grupo IN ({marcas})
                    AND g.grupo_id NOT IN (SELECT g2.grupo_id FROM grupos_equivalentes g2
                                           JOIN correspondencia c ON c.anuncio_id = g2.anuncio_id WHERE c.comparable = 1)
                  ORDER BY g.grupo_id, v.comercio""", p, ruta)


def temas(ruta=None) -> pd.DataFrame:
    return _q("SELECT * FROM temas ORDER BY tema", ruta=ruta)


def temas_de_anuncios(ejecucion: str, ruta=None) -> pd.DataFrame:
    return _q("""SELECT ta.anuncio_id, ta.tema, tm.nombre AS tema_nombre, v.comercio_nombre, v.nombre_original, v.precio
                 FROM temas_anuncio ta JOIN temas tm USING (tema)
                 JOIN v_observaciones v ON v.anuncio_id = ta.anuncio_id AND v.ejecucion_id = :e AND v.precio IS NOT NULL""",
              {"e": ejecucion}, ruta)
