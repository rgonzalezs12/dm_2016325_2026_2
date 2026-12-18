"""
tests/test_texto.py - Pruebas del Taller 4 (texto.py) con datos pequeños de ejemplo (no usan la base de la entrega).

Ejecutar desde taller_4/:   pytest tests/
"""

import os
import sys
from collections import Counter

import pandas as pd

sys.path.insert(0, os.path.abspath(os.path.join(os.path.dirname(__file__), "..")))

import texto  # noqa: E402


# 1. Normalización de un texto con HTML, tildes y mayúsculas
def test_normalizacion_html_tildes_mayusculas():
    t = "<p>MÁQUINA de Afeitar &amp; <b>Gel</b> Ñandú</p><script>alert(1)</script>"
    assert texto.normalizar(t) == "maquina de afeitar gel nandu"
    assert texto.quitar_html("<div>Crema&nbsp;depilatoria</div>") == "Crema depilatoria"
    # los números y las unidades se conservan como tokens canónicos
    assert texto.normalizar("Gel 1.000 ML") == "gel 1000ml"
    assert texto.normalizar("Loción 1,5 L") == "locion 1500ml"


# 2. Extracción del contenido en un paquete múltiple
def test_extraccion_paquete_multiple():
    assert texto.extraer_presentacion("Pack x 3 de 200 g") == (600.0, "g", 3)
    assert texto.extraer_presentacion("2 unidades de 400 g") == (800.0, "g", 2)
    assert texto.extraer_presentacion("Repuestos Gillette Mach3 x 4") == (4.0, "unidad", 4)
    assert texto.extraer_presentacion("Crema depilatoria Veet X 100ML") == (100.0, "mL", 1)
    assert texto.extraer_presentacion("Afeitadora Philips Norelco 6900") == (None, None, 1)


# 3. Corrección de una palabra mal escrita y NO corrección de una marca ni de un número
def test_correccion_consulta():
    vocab = Counter({"champu": 10, "anticaspa": 8, "protector": 6, "solar": 5, "gillette": 9, "sola": 3})
    corregida, cambios = texto.corregir_consulta("champu antikaspa 400", vocab, marcas={"gillette"})
    assert corregida == "champu anticaspa 400"
    assert cambios == [("antikaspa", "anticaspa")]
    # 'solr' -> 'solar' (no 'sola'); el número 50 no se toca
    assert texto.corregir_consulta("protector solr 50", vocab)[0] == "protector solar 50"
    # una marca del gazetteer que no está en el vocabulario no se corrige hacia otra palabra
    assert texto.corregir_consulta("schick", vocab, marcas={"schick"})[0] == "schick"
    # una palabra válida no se cambia aunque haya una parecida
    assert texto.corregir_consulta("sola", vocab)[0] == "sola"


# 4. En un corpus pequeño, el documento con los términos de la consulta queda primero
def test_ranking_corpus_pequeno():
    nombres = ["Gel de afeitar Nivea Men 200 ml", "Crema depilatoria Veet piel sensible 100 ml",
               "Repuestos Gillette Mach3 x 4", "Espuma de afeitar Gillette 300 ml",
               "Bandas de cera Veet x 16", "Afeitadora eléctrica Philips"]
    marcas = ["Nivea", "Veet", "Gillette", "Gillette", "Veet", "Philips"]
    docs = [texto.documento_busqueda(n, m, "") for n, m in zip(nombres, marcas)]
    tit = [texto.documento_titulo(n, m) for n, m in zip(nombres, marcas)]
    objs = texto.construir_representaciones(docs, tit, min_df=1, max_df=1.0)
    gaz = texto.construir_gazetteer(marcas)
    atr = pd.DataFrame([texto.extraer_atributos(n, m, gaz) for n, m in zip(nombres, marcas)])
    objs.update({"ids": list(range(1, 7)), "atributos": atr, "gazetteer": gaz,
                 "vocab_correccion": texto.construir_vocabulario(docs, min_frec=1)})
    b = texto.Buscador(objs)
    for estrategia in texto.ESTRATEGIAS:
        res, _ = b.buscar("crema depilatoria veet", estrategia, k=3)
        assert res.iloc[0]["anuncio_id"] == 2, estrategia
        res, _ = b.buscar("repuestos mach3", estrategia, k=3)
        assert res.iloc[0]["anuncio_id"] == 3, estrategia
    # consulta fuera de la categoría: ningún resultado relevante
    res, p = b.buscar("pañales etapa 3", "bm25", k=3)
    assert not b.hay_relevantes(res, "bm25", p)


# 5. El emparejamiento rechaza dos anuncios casi idénticos con presentaciones distintas
def test_emparejamiento_rechaza_presentacion_distinta():
    gaz = texto.construir_gazetteer(["Pantene", "PANTENE"])
    a = texto.extraer_atributos("Shampoo Pantene Restauración x 400 ml", "Pantene", gaz)
    b = texto.extraer_atributos("SHAMPOO PANTENE PRO-V RESTAURACION 400ML", "PANTENE", gaz)
    c = texto.extraer_atributos("Shampoo Pantene Restauración 700 ml", "Pantene", gaz)
    assert texto.es_misma_presentacion(a, b) == (True, "ok")
    ok, motivo = texto.es_misma_presentacion(a, c)
    assert not ok and motivo == "contenido distinto"
    # y también con el método completo (similitud + reglas)
    nombres = ["Shampoo Pantene Restauración x 400 ml", "SHAMPOO PANTENE PRO-V RESTAURACION 400ML",
               "Shampoo Pantene Restauración 700 ml"]
    at = pd.DataFrame([a, b, c]).assign(anuncio_id=[1, 2, 3], comercio=["A", "B", "B"])
    X = texto.construir_representaciones(nombres, [texto.documento_titulo(n, "") for n in nombres],
                                         min_df=1, max_df=1.0)["X_char"]
    pares = texto.proponer_pares(at, X, umbral_min=0.0)
    assert set(zip(pares["anuncio_a"], pares["anuncio_b"])) == {(1, 2)}


# 6. Unificación de variantes de escritura de una marca (Levenshtein + alias revisados)
def test_gazetteer_unifica_variantes():
    gaz = texto.construir_gazetteer(["L'Oréal", "LOREAL", "loreal paris", "Gillette", "Gilette", "GILLETTE", "Venus"])
    assert gaz["l oreal"] == gaz["loreal"] == gaz["loreal paris"]
    assert gaz["gilette"] == gaz["gillette"] == "gillette"
    assert texto.extraer_marca("Repuestos Venus Breeze x2", "VENUS", gaz) == "gillette"
    assert texto.extraer_marca("Afeitadora Kemei KM-1977", "GENERICO", {"kemei": "kemei"}) == "kemei"
