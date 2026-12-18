"""Pruebas del módulo de texto del Taller 4. Usan textos pequeños de ejemplo, nunca la base de la entrega."""

import sys
from pathlib import Path

import pandas as pd
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))

import texto as tx  # noqa: E402


def test_normalizacion_html_tildes_mayusculas():
    texto = "<p><b>PROTECTOR Solar</b> Facial con Protección &ntilde; &amp; SPF 50+ x 1.000 ML</p>"
    n = tx.normalizar(texto)
    assert n == "protector solar facial con proteccion n fps50 1000ml"
    assert "<" not in n and n == n.lower()


def test_contenido_en_paquete_multiple():
    v, u, n, _ = tx.extraer_contenido(tx.normalizar("Pack x 3 de 200 g"))
    assert (v, u, n) == (200.0, "g", 3)
    gaz = tx.construir_gazetteer(["Marca"])
    at = tx.extraer_atributos(tx.normalizar("Protector Marca Pack x 3 de 200 g"), "", "", "Marca", gaz)
    assert at["contenido_total"] == 600.0 and at["n_unidades"] == 3 and at["contenido_unidad"] == "g"


def test_correccion_de_palabra_sin_tocar_marca_ni_numero():
    corpus = ["protector solar nivea 50ml", "protector solar umbrella 50g", "protector infantil nivea",
              "protector solar facial 40ml", "solar nivea"]
    corrector = tx.construir_corrector(corpus, protegidas={"nivea", "umbrela"})
    corregida, cambios = corrector.corregir("protetor solr nivea umbrela 50 ml")
    assert corregida == "protector solar nivea umbrela 50ml"
    assert ("protetor", "protector") in cambios and ("solr", "solar") in cambios
    assert all(original not in ("nivea", "umbrela", "50ml") for original, _ in cambios)


def test_documento_con_los_terminos_queda_primero():
    docs = ["Protector solar facial gel 50 ml", "Protector solar infantil spray 200 ml",
            "Bronceador aceite 120 ml", "Protector solar corporal crema 200 ml"]
    bm25 = tx.construir_bm25([tx.tokenizar(d) for d in docs])
    puntajes = bm25.puntajes(tx.tokenizar("spray niños"))
    assert puntajes.argmax() == 1
    vec = tx.vectorizador_caracteres(min_df=1)
    m = vec.fit_transform(docs)
    sim = (m @ vec.transform(["infantil spray"]).T).toarray().ravel()
    assert sim.argmax() == 1


def test_emparejamiento_rechaza_presentaciones_distintas():
    gaz = tx.construir_gazetteer(["Pantene", "PANTENE"])
    nombres = [("A", "Shampoo Pantene Restauración x 400 ml"), ("B", "SHAMPOO PANTENE PRO-V RESTAURACION 400ML"),
               ("B", "Shampoo Pantene Restauración 700 ml")]
    filas = []
    for comercio, nombre in nombres:
        a = tx.extraer_atributos(tx.normalizar(nombre), "", "", "Pantene", gaz)
        a["comercio"] = comercio
        filas.append(a)
    atributos = pd.DataFrame(filas)
    ok, motivo = tx.compatibles(filas[0], filas[2])
    assert not ok and motivo == "contenido distinto"
    vec = tx.vectorizador_caracteres(min_df=1)
    m = vec.fit_transform([n for _, n in nombres])
    cand = tx.candidatos_emparejamiento(atributos, m)
    prop = tx.proponer_emparejamientos(atributos, cand, umbral=0.1)
    assert set(zip(prop["i"], prop["j"])) == {(0, 1)}


@pytest.mark.parametrize("escrituras", [["L'Oréal Paris", "LOREAL", "loreal paris"], ["Sun Pro", "SUNPRO", "Sun-pro"]])
def test_variantes_de_marca_se_unifican(escrituras):
    gaz = tx.construir_gazetteer(escrituras)
    assert len({gaz.canonica[tx.clave_marca(m)] for m in escrituras}) == 1


def test_distancia_de_levenshtein():
    assert tx.levenshtein("protetor", "protector") == 1
    assert tx.levenshtein("solr", "solar") == 1
    assert tx.levenshtein("kitten", "sitting") == 3
