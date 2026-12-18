"""
Elige los pares del emparejamiento que se revisan a mano (enunciado §6): pares que NO están
en la referencia (comparables + EAN), de tres tipos:
  * puntaje alto sin EAN para comparar (la verdad no se conoce),
  * cerca del umbral,
  * desacuerdos con el EAN: propuestos con EAN distinto, y con el mismo EAN pero no propuestos.
La decisión (mismo_producto = si/no) la pone una persona en pares_revisados.csv. Con semilla
fija, así la muestra se puede repetir.

    python evaluacion/generar_planilla_pares.py
"""
from pathlib import Path
import sqlite3
import sys

import numpy as np
import pandas as pd

CARPETA = Path(__file__).resolve().parent
sys.path.insert(0, str(CARPETA.parent))
import texto  # noqa: E402

N_POR_TIPO = 10


def elegir() -> pd.DataFrame:
    con = sqlite3.connect(CARPETA.parent / "comparador_precios.sqlite")
    corpus = texto.leer_corpus(con)
    con.close()
    gazetteer = texto.construir_gazetteer(corpus)
    atributos = texto.extraer_atributos_corpus(corpus, gazetteer)
    _, matriz = texto.construir_caracteres(corpus["texto_emparejamiento"])
    candidatos = texto.candidatos_emparejamiento(atributos, matriz)
    pares = texto.elegir_pares(candidatos, texto.UMBRAL_EMPAREJAMIENTO)
    referencia = texto.pares_referencia(corpus)
    en_ref = set(zip(referencia["id_anuncio_a"], referencia["id_anuncio_b"]))
    ean = corpus.set_index("id_anuncio")["ean"].astype("string").where(
        corpus.set_index("id_anuncio")["ean_valido"] == 1)
    conocido = corpus.set_index("id_anuncio")["id_producto"].notna() | ean.notna()
    pares["en_ref"] = [(a, b) in en_ref for a, b in zip(pares["id_anuncio_a"], pares["id_anuncio_b"])]
    pares["verdad_conocida"] = [conocido[a] and conocido[b]
                                for a, b in zip(pares["id_anuncio_a"], pares["id_anuncio_b"])]
    rng = np.random.default_rng(texto.SEMILLA)

    def muestra(df, n):
        return df.iloc[sorted(rng.choice(len(df), size=min(n, len(df)), replace=False))] if len(df) else df

    alto = (pares[~pares["verdad_conocida"]].sort_values("puntaje", ascending=False)
            .head(N_POR_TIPO).assign(tipo="puntaje alto, sin EAN para comparar"))
    resto = pares[~pares["en_ref"] & ~pares.index.isin(alto.index)]
    cerca = resto.sort_values("puntaje").head(N_POR_TIPO).assign(tipo="cerca del umbral")
    distinto = muestra(resto[resto["verdad_conocida"] & ~resto.index.isin(cerca.index)], N_POR_TIPO)
    distinto = distinto.assign(tipo="desacuerdo: propuesto con EAN distinto")
    clave = ["id_anuncio_a", "id_anuncio_b"]
    no_propuestos = referencia.merge(pares[clave], on=clave, how="left", indicator=True)
    no_propuestos = no_propuestos[no_propuestos["_merge"] == "left_only"].drop(columns="_merge")
    no_propuestos = muestra(no_propuestos.merge(candidatos, on=clave, how="left"), N_POR_TIPO)
    no_propuestos = no_propuestos.assign(puntaje=no_propuestos["similitud"].round(4),
                                         tipo="desacuerdo: mismo EAN, no propuesto")
    rev = pd.concat([alto, cerca, distinto, no_propuestos], ignore_index=True)
    texto_de = dict(zip(corpus["id_anuncio"], corpus["texto_emparejamiento"]))
    rev["texto_a"] = rev["id_anuncio_a"].map(texto_de)
    rev["texto_b"] = rev["id_anuncio_b"].map(texto_de)
    rev["ean_a"] = rev["id_anuncio_a"].map(ean)
    rev["ean_b"] = rev["id_anuncio_b"].map(ean)
    rev["motivo_metodo"] = rev["motivo"].fillna("sin candidato (principio activo distinto)")
    return rev[["tipo", "id_anuncio_a", "id_anuncio_b", "texto_a", "texto_b", "puntaje",
                "motivo_metodo", "ean_a", "ean_b"]]


if __name__ == "__main__":
    rev = elegir()
    ruta = CARPETA / "pares_revisados.csv"
    if ruta.exists():      # se conservan las decisiones ya tomadas
        previas = pd.read_csv(ruta, dtype=str)
        rev = rev.merge(previas[["id_anuncio_a", "id_anuncio_b", "mismo_producto", "revisor", "nota"]],
                        on=["id_anuncio_a", "id_anuncio_b"], how="left")
    else:
        rev = rev.assign(mismo_producto="", revisor="", nota="")
    rev.to_csv(ruta, index=False, encoding="utf-8")
    print(f"{len(rev)} pares en pares_revisados.csv:", rev["tipo"].value_counts().to_dict())
