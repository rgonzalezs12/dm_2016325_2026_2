"""
Lista de palabras válidas en español para que la corrección de la consulta no
cambie una palabra bien escrita que no está en los anuncios ("dental",
"papel", "silla"). Sale del vocabulario del modelo es_core_news_sm de spaCy:
las cadenas que son solo letras, en minúsculas y sin tildes, de 3 letras o más.

    python preparar_palabras_validas.py

Escribe recursos/palabras_validas_es.txt.gz. Solo hace falta correrlo una vez;
la aplicación lee el archivo y no necesita spaCy.
"""

import gzip
import re
from pathlib import Path

import spacy

import texto

ARCHIVO = Path(__file__).resolve().parent / "recursos" / "palabras_validas_es.txt.gz"


def main():
    nlp = spacy.load("es_core_news_sm")
    palabras = set()
    for cadena in nlp.vocab.strings:
        limpia = texto.quitar_tildes(cadena.lower())
        if len(limpia) >= 3 and re.fullmatch(r"[a-z]+", limpia):
            palabras.add(limpia)
    with gzip.open(ARCHIVO, "wt", encoding="utf-8") as archivo:
        archivo.write("\n".join(sorted(palabras)) + "\n")
    print(f"spaCy {spacy.__version__}, es_core_news_sm {nlp.meta['version']}: "
          f"{len(palabras)} palabras en {ARCHIVO.name}")


if __name__ == "__main__":
    main()
