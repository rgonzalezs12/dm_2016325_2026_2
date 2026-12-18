"""
Construcción del corpus del Taller 4: un documento por anuncio de la categoría.

Lee la base del Taller 2 (último registro de cada anuncio) y la ficha técnica de las
copias crudas ya almacenadas en raw/ (no hace nuevas peticiones a los sitios). No
modifica el texto original: las versiones procesadas se guardan en tablas propias.
"""

from __future__ import annotations

import gzip
import json
import re
import sqlite3
from pathlib import Path
from typing import Dict, Optional

import pandas as pd

import texto as tx

BASE_DIR = Path(__file__).resolve().parent
RAW_DIR = BASE_DIR / "raw"
CARPETAS_RAW = {"Bella Piel": "bellapiel", "La Rebaja": "larebaja", "Locatel": "locatel"}

# Campos de la ficha técnica de cada comercio que describen el producto (no se usan
# Registro Invima, EAN ni códigos internos, que identifican el producto de antemano).
CAMPOS_FICHA = {
    "Bella Piel": ["Presentación y contenido", "Tipo de presentación", "Tono (Maquillaje)", "Textura", "Línea"],
    "La Rebaja": ["Presentacionunidadmedida", "PresentacionProducto"],
    "Locatel": ["Presentación"],
}
CAMPOS_MEDIDA = {   # contenido declarado en la ficha: (valor, unidad)
    "Bella Piel": ("ContenidoPUM", "EtiquetaPUM"),
    "La Rebaja": ("Cantidadunidadesmedida", "Unidadmedida"),
    "Locatel": ("PUM - Medida", "PUM - Unidad de Medida"),
}
_RAIZ_SOLAR = re.compile(r"solar|solares|bronceador", re.IGNORECASE)


def _valor(producto: dict, campo: str) -> str:
    v = producto.get(campo)
    if isinstance(v, list):
        v = " ".join(str(x) for x in v if x not in (None, "", "N/A"))
    return "" if v in (None, "N/A") else str(v)


def _categoria_comercio(categorias) -> Optional[str]:
    """Subcategoría propia del comercio: la ruta más profunda de la rama de protección solar."""
    rutas = [c.strip("/") for c in (categorias or []) if c]
    solares = [r for r in rutas if _RAIZ_SOLAR.search(r)]
    candidatas = solares or rutas
    if not candidatas:
        return None
    ruta = max(candidatas, key=lambda r: r.count("/"))
    return " / ".join(p.strip().capitalize() for p in ruta.split("/"))


def leer_fichas_raw(raw_dir: Path = RAW_DIR) -> pd.DataFrame:
    """Ficha técnica, descripción ampliada y categoría del comercio de cada SKU, según la copia cruda más reciente."""
    filas: Dict[tuple, dict] = {}
    for comercio, carpeta in CARPETAS_RAW.items():
        for archivo in sorted((raw_dir / carpeta).glob("**/*.json.gz")):
            with gzip.open(archivo, "rt", encoding="utf-8") as f:
                datos = json.load(f)
            for pagina in datos.get("pages", []):
                for p in pagina.get("items", []):
                    ficha = " · ".join(_valor(p, c) for c in CAMPOS_FICHA[comercio] if _valor(p, c))
                    cv, cu = CAMPOS_MEDIDA[comercio]
                    medida = f"{_valor(p, cv)} {_valor(p, cu)}".strip()
                    desc_extra = _valor(p, "DescripcionContenido") if comercio == "La Rebaja" else ""
                    for sku in p.get("items", []):
                        filas[(comercio, str(sku.get("itemId")))] = {
                            "comercio": comercio, "id_producto_comercio": str(sku.get("itemId")),
                            "ficha_tecnica": ficha, "medida_ficha": medida, "descripcion_raw": desc_extra,
                            "categoria_comercio": _categoria_comercio(p.get("categories")),
                            "archivo_raw": str(archivo.relative_to(raw_dir.parent)),
                        }
    return pd.DataFrame(filas.values())


SQL_ULTIMO_ANUNCIO = """
SELECT o.comercio, o.id_producto_comercio, o.nombre_original, o.presentacion_original, o.descripcion_original,
       o.marca_original, o.subcategoria_original, o.subcategoria_estandar, o.marca_estandar, o.en_categoria,
       o.motivo_exclusion, o.comparable, o.id_producto_comun, o.ean, o.url, o.precio_actual, o.fecha_hora_consulta,
       o.contenido_valor AS contenido_t2, o.contenido_unidad AS unidad_t2, o.id_corrida
FROM observaciones o
WHERE o.descartada = 0
  AND o.id_observacion = (SELECT MAX(o2.id_observacion) FROM observaciones o2
                          WHERE o2.comercio = o.comercio AND o2.id_producto_comercio = o.id_producto_comercio
                            AND o2.descartada = 0)
"""


def _presentacion_util(nombre: str, presentacion: Optional[str]) -> str:
    """La presentación solo aporta si no repite el nombre ni es un código interno (SKU157398)."""
    p = (presentacion or "").strip()
    if not p or re.fullmatch(r"(?:SKU|KIT)?\d+", p, re.IGNORECASE) or tx.normalizar(p) == tx.normalizar(nombre):
        return ""
    return p


def construir_corpus(con: sqlite3.Connection, raw_dir: Path = RAW_DIR) -> Dict[str, pd.DataFrame]:
    """Devuelve el corpus (anuncios de la categoría) y la lista de anuncios excluidos."""
    anuncios = pd.read_sql(SQL_ULTIMO_ANUNCIO, con)
    fichas = leer_fichas_raw(raw_dir)
    anuncios = anuncios.merge(fichas, on=["comercio", "id_producto_comercio"], how="left")
    excluidos = anuncios[anuncios["en_categoria"] != 1].copy()
    corpus = anuncios[anuncios["en_categoria"] == 1].copy().reset_index(drop=True)

    corpus["presentacion_util"] = [_presentacion_util(n, p) for n, p in
                                   zip(corpus["nombre_original"], corpus["presentacion_original"])]
    desc = corpus["descripcion_original"].fillna("")
    extra = corpus["descripcion_raw"].fillna("")
    # En La Rebaja la descripción guardada repite el nombre; la ficha cruda trae la descripción completa
    corpus["descripcion_texto"] = [tx.limpiar_html(e if len(tx.limpiar_html(e)) > len(tx.limpiar_html(d)) else d)
                                   for d, e in zip(desc, extra)]
    corpus.loc[[tx.normalizar(d) == tx.normalizar(n) for d, n in
                zip(corpus["descripcion_texto"], corpus["nombre_original"])], "descripcion_texto"] = ""
    corpus["ficha_texto"] = (corpus["ficha_tecnica"].fillna("") + " " + corpus["medida_ficha"].fillna("")).str.strip()

    corpus["texto_doc"] = (corpus["nombre_original"] + " " + corpus["presentacion_util"] + " " +
                           corpus["ficha_texto"]).str.strip()
    corpus["texto_largo"] = (corpus["texto_doc"] + " " + corpus["descripcion_texto"]).str.strip()
    corpus["nombre_norm"] = corpus["nombre_original"].map(tx.normalizar)
    corpus["ficha_norm"] = corpus["ficha_texto"].map(tx.normalizar)
    corpus["presentacion_norm"] = corpus["presentacion_util"].map(tx.normalizar)
    corpus["texto_doc_norm"] = corpus["texto_doc"].map(tx.normalizar)
    corpus["texto_largo_norm"] = corpus["texto_largo"].map(tx.normalizar)
    corpus["clave"] = corpus["comercio"] + "|" + corpus["id_producto_comercio"]
    return {"corpus": corpus, "excluidos": excluidos}
