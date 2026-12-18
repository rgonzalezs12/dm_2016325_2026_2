"""
Prepara las planillas que se llenan a mano para evaluar el texto:

- revision/referencia_atributos.csv: los anuncios de los productos comparables
  y una muestra aleatoria (semilla fija) de anuncios no comparables. Para cada
  uno se muestra el texto y el enlace, y quedan vacías las columnas con el
  valor correcto de cada atributo. No se muestran los valores extraídos, para
  que la revisión no se deje llevar por ellos.
- revision/pares_referencia.csv: pares de anuncios de comercios distintos que
  son el mismo producto según los comparables del Taller 2 o según el EAN, con
  una columna para confirmar cada par.

El EAN y el producto comparable solo se usan aquí, para armar la referencia;
ningún método de texto.py los lee.

    python preparar_referencias.py            # no sobrescribe planillas existentes
    python preparar_referencias.py --forzar   # las vuelve a crear vacías

Requiere haber corrido antes construir_indices.py (lee la tabla corpus).
"""

import itertools
import sqlite3
import sys
from contextlib import closing
from pathlib import Path

import pandas as pd

import texto
from db import RUTA_BASE

CARPETA_REVISION = Path(__file__).resolve().parent / "revision"
SEMILLA = 42
TAMANO_MUESTRA = 30
OPCIONES_CSV = {"index": False, "sep": ";", "encoding": "utf-8-sig"}

COLUMNAS_REFERENCIA = ["marca_ref", "tipo_ref", "talla_ref", "linea_ref", "absorcion_ref",
                       "contenido_total_ref", "unidad_ref", "paquetes_ref", "observacion"]


def leer(con):
    return pd.read_sql_query(
        """
        SELECT c.anuncio_id, c.comercio, c.nombre_texto, c.presentacion_texto,
               c.descripcion_texto, c.usa_descripcion,
               a.url, a.ean, a.producto_id
        FROM corpus AS c
        JOIN anuncios AS a USING (anuncio_id)
        ORDER BY c.anuncio_id
        """,
        con,
    )


def referencia_atributos(datos):
    comparables = datos[datos["producto_id"].notna()].assign(grupo="comparable")
    otros = datos[datos["producto_id"].isna()]
    muestra = otros.sample(n=TAMANO_MUESTRA, random_state=SEMILLA).assign(grupo="aleatorio")
    tabla = pd.concat([comparables, muestra]).sort_values(["grupo", "comercio", "anuncio_id"],
                                                          ascending=[False, True, True])
    tabla["inicio_descripcion"] = [texto.encabezado_descripcion(d) if u else ""
                                   for d, u in zip(tabla["descripcion_texto"],
                                                   tabla["usa_descripcion"])]
    tabla = tabla[["anuncio_id", "grupo", "comercio", "nombre_texto", "presentacion_texto",
                   "inicio_descripcion", "url"]]
    for columna in COLUMNAS_REFERENCIA:
        tabla[columna] = ""
    return tabla.reset_index(drop=True)


def ean_de_fabricante(ean):
    """Los EAN que empiezan por 22 o IZ son códigos internos de Éxito, no del fabricante."""
    return isinstance(ean, str) and ean[:2] not in ("22", "IZ") and ean.strip() != ""


def pares_referencia(datos):
    filas = []
    columnas = ["anuncio_id", "comercio", "nombre_texto", "presentacion_texto", "url"]
    vistos = set()
    for origen, clave in [("comparable", "producto_id"), ("ean", "ean")]:
        grupo = datos[datos[clave].notna()]
        if clave == "ean":
            grupo = grupo[grupo["ean"].apply(ean_de_fabricante)]
        for valor, anuncios in grupo.groupby(clave):
            for a, b in itertools.combinations(anuncios.sort_values("comercio")[columnas].itertuples(index=False), 2):
                if a.comercio == b.comercio:
                    continue
                par = (min(a.anuncio_id, b.anuncio_id), max(a.anuncio_id, b.anuncio_id))
                if par in vistos:
                    continue
                vistos.add(par)
                filas.append({
                    "origen": origen, "clave": valor,
                    "anuncio_a": a.anuncio_id, "comercio_a": a.comercio, "nombre_a": a.nombre_texto,
                    "presentacion_a": a.presentacion_texto, "url_a": a.url,
                    "anuncio_b": b.anuncio_id, "comercio_b": b.comercio, "nombre_b": b.nombre_texto,
                    "presentacion_b": b.presentacion_texto, "url_b": b.url,
                    "mismo_producto": "", "observacion": "",
                })
    return pd.DataFrame(filas)


def guardar(tabla, ruta, forzar):
    if ruta.exists() and not forzar:
        print(f"{ruta.name} ya existe; no se sobrescribe (use --forzar para crearla de nuevo).")
        return
    tabla.to_csv(ruta, **OPCIONES_CSV)
    print(f"{ruta.name}: {len(tabla)} filas.")


def main(ruta=RUTA_BASE, forzar=False):
    with closing(sqlite3.connect(ruta)) as con:
        datos = leer(con)
    CARPETA_REVISION.mkdir(exist_ok=True)

    atributos = referencia_atributos(datos)
    pares = pares_referencia(datos)
    guardar(atributos, CARPETA_REVISION / "referencia_atributos.csv", forzar)
    guardar(pares, CARPETA_REVISION / "pares_referencia.csv", forzar)

    print()
    print(atributos.groupby(["grupo", "comercio"]).size().rename("anuncios").to_string())
    print()
    print(pares.groupby("origen").size().rename("pares").to_string())


if __name__ == "__main__":
    main(forzar="--forzar" in sys.argv)
