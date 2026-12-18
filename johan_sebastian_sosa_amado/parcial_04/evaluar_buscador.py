"""
Evaluación del buscador con consultas fijadas antes de ver los resultados.

Criterio de relevancia: un anuncio es relevante si es el tipo de producto que
pide la consulta y cumple todo lo que la consulta especifica (marca, talla,
línea, contenido o cantidad). Lo que la consulta no especifica puede tener
cualquier valor. Un producto de otro tipo, otra talla u otra cantidad pedida
no es relevante. Para una consulta de un producto que no está en la categoría
ningún anuncio es relevante.

    python evaluar_buscador.py

La primera vez crea revision/evaluacion_consultas.csv con los 5 primeros
resultados de cada consulta y estrategia y la columna "relevante" vacía, para
marcar 0 o 1 a mano. Cuando la columna está llena calcula Precision@5 y MRR@5.
La consulta pasa por la misma corrección que usa la app.
"""

import sqlite3
import sys
from contextlib import closing
from pathlib import Path

import joblib
import pandas as pd

import texto
from construir_indices import ARCHIVO_BUSCADOR
from db import RUTA_BASE

CARPETA_REVISION = Path(__file__).resolve().parent / "revision"
ARCHIVO = CARPETA_REVISION / "evaluacion_consultas.csv"
K = 5

CONSULTAS = [
    ("1. términos literales", "tena pants talla l"),
    ("2. sinónimo o abreviatura", "pañitos humedos"),
    ("3. errores de digitación", "tena pnts ultar"),
    ("4. con presentación", "pañal adulto x 21"),
    ("5. general (subcategoría)", "toallas higienicas"),
    ("6. específica", "tena slip comfort talla l 21 unidades"),
    ("7. fuera de la categoría", "champu anticaspa"),
    ("8. alguna estrategia falla", "protector de cama"),
]


def primeros_resultados(buscador, nombres):
    filas = []
    for tipo, consulta in CONSULTAS:
        buscada, _ = texto.corregir_consulta(consulta, buscador["vocabulario_palabras"],
                                             buscador["protegidas"])
        for estrategia in texto.ESTRATEGIAS:
            ranking = texto.buscar(buscador, buscada, estrategia, K)
            for fila in ranking.itertuples():
                filas.append({"tipo": tipo, "consulta": consulta, "consulta_buscada": buscada,
                              "estrategia": estrategia, "posicion": fila.posicion,
                              "anuncio_id": fila.anuncio_id, "puntaje": round(fila.puntaje, 4),
                              "nombre": nombres.get(fila.anuncio_id), "relevante": None})
            if ranking.empty:
                filas.append({"tipo": tipo, "consulta": consulta, "consulta_buscada": buscada,
                              "estrategia": estrategia, "posicion": None, "anuncio_id": None,
                              "puntaje": None, "nombre": "(sin resultados)", "relevante": 0})
    return pd.DataFrame(filas)


def nombre_para_revisar(corpus):
    """Comercio, nombre y presentación: en La Rebaja la cantidad solo está en la presentación."""
    presentacion = corpus["presentacion_texto"].fillna("").str.strip()
    return (corpus["comercio"] + " | " + corpus["nombre_texto"]
            + presentacion.where(presentacion == "", " | " + presentacion))


def metricas(marcas):
    """Precision@5 y MRR@5 por consulta y estrategia (una consulta sin resultados vale 0)."""
    filas = []
    for (tipo, consulta, estrategia), grupo in marcas.groupby(["tipo", "consulta", "estrategia"], sort=False):
        relevantes = grupo[(grupo["relevante"] == 1) & grupo["posicion"].notna()]
        rango = relevantes["posicion"].min() if len(relevantes) else None
        filas.append({"tipo": tipo, "consulta": consulta, "estrategia": estrategia,
                      "relevantes_top5": len(relevantes), "precision_5": len(relevantes) / K,
                      "rango_primero": rango, "rr_5": 1 / rango if rango else 0.0})
    return pd.DataFrame(filas)


def main():
    if not ARCHIVO.exists() or "--forzar" in sys.argv:
        buscador = joblib.load(ARCHIVO_BUSCADOR)
        with closing(sqlite3.connect(RUTA_BASE)) as con:
            corpus = pd.read_sql_query("SELECT anuncio_id, comercio, nombre_texto, presentacion_texto FROM corpus", con)
        nombres = dict(zip(corpus["anuncio_id"], nombre_para_revisar(corpus)))
        tabla = primeros_resultados(buscador, nombres)
        tabla = tabla.astype({"posicion": "Int64", "anuncio_id": "Int64"})
        tabla.to_csv(ARCHIVO, index=False, sep=";", encoding="utf-8-sig")
        print(f"Creado {ARCHIVO.name}: {len(tabla)} filas. Marque la columna relevante con 0 o 1.")
        return

    marcas = pd.read_csv(ARCHIVO, sep=";", encoding="utf-8-sig")
    faltan = marcas["relevante"].isna().sum()
    if faltan:
        print(f"Faltan {faltan} marcas de relevancia en {ARCHIVO.name}.")
        return
    tabla = metricas(marcas)
    pd.set_option("display.width", 200)
    print("Por consulta y estrategia:")
    print(tabla.pivot_table(index=["tipo", "consulta"], columns="estrategia",
                            values=["precision_5", "rr_5"], sort=False).round(2).to_string())
    print("\nPromedio sobre las consultas (Precision@5 y MRR@5):")
    print(tabla.groupby("estrategia")[["precision_5", "rr_5"]].mean().round(3)
          .rename(columns={"precision_5": "Precision@5", "rr_5": "MRR@5"}).to_string())
    print("\nSin la consulta fuera de la categoría:")
    dentro = tabla[~tabla["tipo"].str.startswith("7.")]
    print(dentro.groupby("estrategia")[["precision_5", "rr_5"]].mean().round(3)
          .rename(columns={"precision_5": "Precision@5", "rr_5": "MRR@5"}).to_string())


if __name__ == "__main__":
    main()
