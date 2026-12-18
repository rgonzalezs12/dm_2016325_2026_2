"""
Reconstruye, a partir de la base, las tablas de texto y los objetos que usan
el buscador, el emparejamiento y los temas:

    python construir_indices.py

Se puede correr cuantas veces se quiera: cada tabla se reemplaza completa y
el texto original de la tabla anuncios no se toca. La página "Actualizar" de
la app llama a construir() después de cada recolección.

Tablas: corpus, marcas_gazetteer, atributos_texto, emparejamientos_auto,
temas y temas_terminos. Objetos: indices/buscador.joblib.
"""

import sqlite3
import time
from contextlib import closing
from pathlib import Path

import joblib
import pandas as pd

import texto
from db import RUTA_BASE

CARPETA = Path(__file__).resolve().parent
CARPETA_INDICES = CARPETA / "indices"
ARCHIVO_BUSCADOR = CARPETA_INDICES / "buscador.joblib"
CARPETA_REVISION = CARPETA / "revision"
ARCHIVOS_REVISION = ["pares_referencia.csv", "pares_revisados.csv", "pares_propuestos_revisados.csv"]


def leer_anuncios(con):
    return pd.read_sql_query(
        """
        SELECT a.anuncio_id, c.nombre AS comercio, a.en_categoria, a.marca,
               a.nombre_original, a.presentacion_original, a.descripcion_original
        FROM anuncios AS a
        JOIN comercios AS c USING (comercio_id)
        ORDER BY a.anuncio_id
        """,
        con,
    )


def leer_revisiones(carpeta=CARPETA_REVISION):
    """
    Pares revisados a mano: {(anuncio menor, anuncio mayor): True si es el
    mismo producto}. Solo marcan el estado de un par propuesto; el método no
    los usa para proponer.
    """
    revisiones = {}
    for nombre in ARCHIVOS_REVISION:
        ruta = carpeta / nombre
        if not ruta.exists():
            continue
        tabla = pd.read_csv(ruta, sep=";", encoding="utf-8-sig", dtype=str)
        tabla = tabla[tabla["mismo_producto"].fillna("").str.strip() != ""]
        for fila in tabla.itertuples():
            revisiones[texto.clave_par(fila.anuncio_a, fila.anuncio_b)] = (
                fila.mismo_producto.strip().lower() == "si")
    return revisiones


def construir(con, guardar_buscador=True):
    """Construye todas las tablas y objetos de texto y devuelve lo necesario para describirlos."""
    anuncios = leer_anuncios(con)

    corpus = texto.construir_corpus(anuncios)
    gazetteer = texto.construir_gazetteer_marcas(anuncios)
    protegidas = texto.palabras_de_marcas(gazetteer)
    corpus["texto_normalizado"] = [" ".join(texto.normalizar(d, protegidas))
                                   for d in corpus["documento"]]
    atributos = texto.extraer_atributos(corpus, anuncios, gazetteer)

    buscador = texto.construir_buscador(corpus, protegidas)
    candidatos = texto.pares_candidatos(corpus, atributos, buscador["matriz"])
    emparejamientos = texto.tabla_emparejamientos(candidatos, leer_revisiones())
    temas, temas_terminos, _, _ = texto.construir_temas(corpus, atributos)

    corpus.to_sql("corpus", con, if_exists="replace", index=False)
    gazetteer.to_sql("marcas_gazetteer", con, if_exists="replace", index=False)
    atributos.to_sql("atributos_texto", con, if_exists="replace", index=False)
    emparejamientos.to_sql("emparejamientos_auto", con, if_exists="replace", index=False)
    temas.to_sql("temas", con, if_exists="replace", index=False)
    temas_terminos.to_sql("temas_terminos", con, if_exists="replace", index=False)
    con.commit()
    if guardar_buscador:
        CARPETA_INDICES.mkdir(exist_ok=True)
        joblib.dump(buscador, ARCHIVO_BUSCADOR)
    return {"anuncios": anuncios, "corpus": corpus, "gazetteer": gazetteer,
            "protegidas": protegidas, "atributos": atributos, "buscador": buscador,
            "candidatos": candidatos, "emparejamientos": emparejamientos,
            "temas": temas, "temas_terminos": temas_terminos}


def imprimir(titulo, tabla, index=True):
    print(f"== {titulo} ==")
    print(tabla.to_string(index=index))
    print()


def main(ruta=RUTA_BASE):
    inicio = time.perf_counter()
    with closing(sqlite3.connect(ruta)) as con:
        r = construir(con)
    segundos = time.perf_counter() - inicio
    anuncios, corpus, atributos = r["anuncios"], r["corpus"], r["atributos"]

    print(f"Reconstrucción completa en {segundos:.1f} s.\n")
    print(f"Tabla corpus: {len(corpus)} documentos.\n")
    for nombre, tabla in texto.describir_corpus(anuncios, corpus).items():
        imprimir(nombre, tabla)
    repetidos = texto.documentos_repetidos(corpus)
    imprimir(f"documentos repetidos en el mismo comercio ({len(repetidos)} anuncios)",
             repetidos, index=False)
    imprimir("gazetteer de marcas", r["gazetteer"], index=False)
    imprimir("efecto de cada paso de la normalización",
             texto.efecto_normalizacion(corpus["documento"], r["protegidas"]), index=False)

    print(f"Tabla atributos_texto: {len(atributos)} anuncios.\n")
    tablas = {**texto.describir_marcas(anuncios, corpus, atributos, r["gazetteer"]),
              **texto.describir_cantidad(corpus, atributos),
              **texto.describir_variantes(corpus, atributos)}
    for nombre, tabla in tablas.items():
        es_lista = nombre.startswith(("anuncios", "marca del", "nombre y", "pañales y"))
        imprimir(f"{nombre} ({len(tabla)} filas)" if es_lista else nombre,
                 tabla, index=not es_lista)

    imprimir("representación TF-IDF del buscador",
             texto.describir_representacion(r["buscador"]), index=False)
    print(f"Objetos del buscador: {ARCHIVO_BUSCADOR.name} "
          f"({ARCHIVO_BUSCADOR.stat().st_size / 1024:.0f} KB)\n")

    emparejamientos = r["emparejamientos"]
    print(f"Pares de comercios distintos evaluados: {len(r['candidatos'])}; "
          f"cumplen las reglas: {int(r['candidatos']['cumple_reglas'].sum())}; "
          f"propuestos con coseno >= {texto.UMBRAL_EMPAREJAMIENTO}: {len(emparejamientos)}\n")
    imprimir("estado de los pares propuestos",
             emparejamientos["estado"].value_counts().rename_axis("estado").to_frame("pares"))
    imprimir("temas (K-means)", r["temas_terminos"], index=False)


if __name__ == "__main__":
    main()
