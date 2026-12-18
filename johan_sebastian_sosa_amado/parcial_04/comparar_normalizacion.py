"""
Compara dos formas de llevar las palabras del corpus a una forma base:
lematización con spaCy (es_core_news_sm) y stemming con Snowball (nltk).

Las dos se aplican a los mismos tokens: el documento de cada anuncio se
limpia (minúsculas, sin tildes, solo letras), spaCy lo analiza como frase
completa y se conservan los tokens alfabéticos que no son palabras vacías.
A cada token se le asigna su lema de spaCy (que depende de la frase) y su
raíz de Snowball (que solo depende de la palabra).

    python comparar_normalizacion.py

Requiere haber corrido antes construir_indices.py (lee la tabla corpus).
Imprime un resumen y guarda las tablas completas en revision/normalizacion/.
"""

import re
import sqlite3
import unicodedata
from collections import Counter, defaultdict
from contextlib import closing
from pathlib import Path

import pandas as pd
import spacy
from nltk.stem.snowball import SnowballStemmer

from db import RUTA_BASE

CARPETA_SALIDA = Path(__file__).resolve().parent / "revision" / "normalizacion"

# Palabras que se muestran siempre en el resumen.
PALABRAS_DE_INTERES = ["talla", "tallas", "paquete", "tena", "orina", "desechables",
                       "desechable", "panal", "panales", "toalla", "toallas",
                       "clasicos", "clasico", "tela", "caja", "higiene"]


def limpiar_texto(texto):
    texto = texto.lower()
    texto = unicodedata.normalize("NFKD", texto).encode("ascii", "ignore").decode()
    texto = re.sub(r"http\S+", "", texto)
    texto = re.sub(r"[^a-z\s]", " ", texto)
    return re.sub(r"\s+", " ", texto).strip()


def contexto(tokens, i, ancho=4):
    """Las palabras alrededor del token i, para ver la frase en la que apareció."""
    inicio = max(0, i - ancho)
    return " ".join(t.text for t in tokens[inicio:i + ancho + 1])


def analizar(corpus, nlp, stemmer):
    """Una fila por aparición de cada token: palabra, lema de spaCy, raíz de Snowball."""
    filas = []
    for anuncio_id, documento in zip(corpus["anuncio_id"], corpus["documento"]):
        doc = nlp(limpiar_texto(documento))
        tokens = list(doc)
        for i, tok in enumerate(tokens):
            if tok.is_stop or not tok.is_alpha:
                continue
            filas.append({
                "anuncio_id": anuncio_id,
                "palabra": tok.text,
                "categoria_spacy": tok.pos_,
                "lema_spacy": tok.lemma_,
                "raiz_snowball": stemmer.stem(tok.text),
                "contexto": contexto(tokens, i),
            })
    return pd.DataFrame(filas)


def resumen_vocabulario(apariciones):
    return pd.DataFrame({
        "medida": ["apariciones de tokens", "palabras distintas",
                   "lemas distintos (spaCy)", "raíces distintas (Snowball)"],
        "valor": [len(apariciones), apariciones["palabra"].nunique(),
                  apariciones["lema_spacy"].nunique(),
                  apariciones["raiz_snowball"].nunique()],
    })


def formas_por_palabra(apariciones, columna):
    """
    Para cada palabra, en cuántas formas distintas la dejó el método y con qué
    frecuencia cada una. Una palabra con más de una forma quedó distinta según
    el anuncio.
    """
    filas = []
    for palabra, grupo in apariciones.groupby("palabra"):
        conteo = grupo[columna].value_counts()
        ejemplos = []
        for forma in conteo.index:
            fila = grupo[grupo[columna] == forma].iloc[0]
            ejemplos.append(f"{forma}: anuncio {fila['anuncio_id']} «{fila['contexto']}»")
        filas.append({
            "palabra": palabra,
            "apariciones": len(grupo),
            "formas_distintas": len(conteo),
            "formas": "; ".join(f"{f} ({n})" for f, n in conteo.items()),
            "ejemplos": " | ".join(ejemplos),
        })
    return (pd.DataFrame(filas)
            .sort_values(["formas_distintas", "apariciones"], ascending=False)
            .reset_index(drop=True))


def palabras_unidas(apariciones, columna):
    """Formas a las que llegaron dos o más palabras distintas (qué se unió con qué)."""
    grupos = defaultdict(Counter)
    for palabra, forma in zip(apariciones["palabra"], apariciones[columna]):
        grupos[forma][palabra] += 1
    filas = [{"forma": forma,
              "palabras_distintas": len(palabras),
              "apariciones": sum(palabras.values()),
              "palabras": ", ".join(f"{p} ({n})" for p, n in palabras.most_common())}
             for forma, palabras in grupos.items() if len(palabras) > 1]
    return (pd.DataFrame(filas)
            .sort_values(["palabras_distintas", "apariciones"], ascending=False)
            .reset_index(drop=True))


def main(ruta=RUTA_BASE):
    with closing(sqlite3.connect(ruta)) as con:
        corpus = pd.read_sql_query("SELECT anuncio_id, documento FROM corpus ORDER BY anuncio_id", con)

    nlp = spacy.load("es_core_news_sm")
    stemmer = SnowballStemmer("spanish")
    apariciones = analizar(corpus, nlp, stemmer)

    por_palabra_spacy = formas_por_palabra(apariciones, "lema_spacy")
    por_palabra_snowball = formas_por_palabra(apariciones, "raiz_snowball")
    unidas_spacy = palabras_unidas(apariciones, "lema_spacy")
    unidas_snowball = palabras_unidas(apariciones, "raiz_snowball")

    CARPETA_SALIDA.mkdir(parents=True, exist_ok=True)
    opciones = {"index": False, "sep": ";", "encoding": "utf-8-sig"}
    apariciones.to_csv(CARPETA_SALIDA / "apariciones.csv", **opciones)
    por_palabra_spacy.to_csv(CARPETA_SALIDA / "formas_por_palabra_spacy.csv", **opciones)
    por_palabra_snowball.to_csv(CARPETA_SALIDA / "formas_por_palabra_snowball.csv", **opciones)
    unidas_spacy.to_csv(CARPETA_SALIDA / "palabras_unidas_spacy.csv", **opciones)
    unidas_snowball.to_csv(CARPETA_SALIDA / "palabras_unidas_snowball.csv", **opciones)

    pd.set_option("display.width", 200)
    pd.set_option("display.max_colwidth", 90)
    print(f"spaCy {spacy.__version__}, modelo es_core_news_sm {nlp.meta['version']}")
    print(f"Documentos: {len(corpus)}\n")
    print("== Vocabulario ==")
    print(resumen_vocabulario(apariciones).to_string(index=False), "\n")

    for nombre, tabla in [("spaCy", por_palabra_spacy), ("Snowball", por_palabra_snowball)]:
        varias = tabla[tabla["formas_distintas"] > 1]
        print(f"== {nombre}: palabras que quedaron distintas según el anuncio: "
              f"{len(varias)} de {len(tabla)} ==")
        if len(varias):
            print(varias[["palabra", "apariciones", "formas"]].head(25).to_string(index=False))
        print()

    print("== Palabras de interés (spaCy: forma y número de apariciones) ==")
    interes = por_palabra_spacy[por_palabra_spacy["palabra"].isin(PALABRAS_DE_INTERES)]
    raices = apariciones.groupby("palabra")["raiz_snowball"].first()
    interes = interes.assign(raiz_snowball=interes["palabra"].map(raices))
    print(interes[["palabra", "apariciones", "formas", "raiz_snowball"]].to_string(index=False), "\n")

    for nombre, tabla in [("spaCy", unidas_spacy), ("Snowball", unidas_snowball)]:
        print(f"== {nombre}: formas a las que llegaron varias palabras ({len(tabla)}), las 20 más grandes ==")
        print(tabla.head(20).to_string(index=False), "\n")

    print(f"Tablas completas en {CARPETA_SALIDA}")


if __name__ == "__main__":
    main()
