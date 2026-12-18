"""Pruebas del módulo de texto con datos pequeños de ejemplo (no la base de
la entrega). Desde la carpeta parcial_04:

    python -m pytest
"""

import sys
from pathlib import Path

import pandas as pd

sys.path.insert(0, str(Path(__file__).resolve().parent.parent))

import texto  # noqa: E402


def test_normalizacion_de_html_tildes_y_mayusculas():
    limpio = texto.html_a_texto("<p>PAÑAL <b>Adulto</b> Talla&nbsp;M x 30 und</p>")
    assert "<" not in limpio
    tokens = texto.normalizar(limpio, usar_raices=False)
    assert tokens == ["panal", "adulto", "talla", "m", "30und"]


def test_contenido_de_un_paquete_multiple():
    cantidad = texto.cantidad_del_anuncio("Pack x 3 de 200 g")
    assert cantidad["contenido_total"] == 600
    assert cantidad["unidad"] == "g"
    assert cantidad["paquetes"] == 3
    assert cantidad["contenido"] == 200


def test_corrige_una_palabra_pero_no_marcas_ni_numeros():
    vocabulario = {"pants": 40, "ultra": 30, "tena": 50, "talla": 60}
    protegidas = frozenset({"tena", "plenitud"})
    corregida, cambios = texto.corregir_consulta("tena pnts plenitud 21", vocabulario, protegidas)
    assert corregida == "tena pants plenitud 21"
    assert cambios == [("pnts", "pants")]


def corpus_de_ejemplo():
    documentos = ["Pañal Tena Slip Comfort talla L x 21 und",
                  "Toallas húmedas Tena 60 und",
                  "Crema de zinc Tena 100 ml"]
    corpus = pd.DataFrame({"anuncio_id": [1, 2, 3], "documento": documentos})
    corpus["texto_normalizado"] = [" ".join(texto.normalizar(d)) for d in documentos]
    return corpus


def test_el_documento_con_los_terminos_queda_primero():
    buscador = texto.construir_buscador(corpus_de_ejemplo(), protegidas=frozenset({"tena"}))
    for estrategia in texto.ESTRATEGIAS:
        ranking = texto.buscar(buscador, "toallas humedas", estrategia, n=3)
        assert ranking.iloc[0]["anuncio_id"] == 2


def atributos(anuncio_id, contenido):
    return {"anuncio_id": anuncio_id, "marca": "tena", "tipo": "Cuidado de la piel",
            "talla_equivalente": None, "linea": None, "absorcion": None,
            "contenido_total": contenido, "unidad": "mL", "paquetes": 1}


def test_rechaza_anuncios_casi_identicos_con_presentacion_distinta():
    corpus = pd.DataFrame({"anuncio_id": [1, 2, 3], "comercio": ["Exito", "La Rebaja", "Olimpica"],
                           "texto_normalizado": ["crem zinc tena 400ml", "crem zinc tena 700ml",
                                                 "crem zinc tena 400ml"]})
    tabla = pd.DataFrame([atributos(1, 400), atributos(2, 700), atributos(3, 400)])
    buscador = texto.construir_buscador(corpus.assign(documento=corpus["texto_normalizado"]), frozenset())
    candidatos = texto.pares_candidatos(corpus, tabla, buscador["matriz"])
    propuestos = texto.proponer_pares(candidatos, umbral=0.0)
    pares = set(zip(propuestos["anuncio_a"], propuestos["anuncio_b"]))
    assert pares == {(1, 3)}
    rechazo = candidatos.set_index(["anuncio_a", "anuncio_b"]).loc[(1, 2), "motivo_rechazo"]
    assert rechazo == "contenido distinto o sin contenido"


def test_el_emparejamiento_no_lee_ean_sku_ni_producto():
    fuente = Path(texto.__file__).read_text(encoding="utf-8")
    codigo = "\n".join(linea for linea in fuente.splitlines() if not linea.strip().startswith("#"))
    for campo in ['"ean"', '"sku"', '"producto_id"', "'ean'", "'sku'", "'producto_id'"]:
        assert campo not in codigo


def test_menor_por_unidad_solo_entre_los_que_cumplen_la_consulta():
    variantes = {"tena": "tena"}
    pedidos = texto.atributos_de_consulta("tena pants ultra talla l", variantes)
    assert pedidos == {"marca": "tena", "tipo": "Ropa interior absorbente",
                       "talla_equivalente": "L", "linea": "ultra"}
    resultados = pd.DataFrame({
        "marca": ["tena", "tena"], "tipo": ["Ropa interior absorbente"] * 2,
        "talla": ["L", "M"], "linea": ["ultra", "ultra"]})
    # La talla M es más barata por unidad, pero no es lo que se pidió.
    assert texto.cumple_consulta(resultados, pedidos).tolist() == [True, False]


def test_fecha_de_un_anuncio_que_nunca_tuvo_precio():
    import ui
    assert ui.fecha_corta(float("nan")) == "sin dato"
    assert ui.fecha_corta(None) == "sin dato"
    assert ui.fecha_corta("2026-11-07T19:26:19-05:00") == "7 nov 2026, 19:26"


def test_no_corrige_palabras_validas_tallas_ni_otras_marcas():
    vocabulario = {"central": 3, "panal": 50, "talla": 40, "xl": 5, "mantener": 2, "pants": 30}
    for consulta in ["crema dental", "papel", "panal xxl", "shampoo pantene"]:
        _, cambios = texto.corregir_consulta(consulta, vocabulario)
        assert cambios == [], consulta
    assert texto.corregir_consulta("pnts", vocabulario)[0] == "pants"


def test_punto_de_miles_y_unidades_de_un_peso():
    assert texto.cantidad_del_anuncio("Crema 1.000 ml")["contenido_total"] == 1000
    cantidad = texto.cantidad_del_anuncio("2 unidades de 400 g")
    assert (cantidad["paquetes"], cantidad["contenido"], cantidad["contenido_total"]) == (2, 400, 800)


def test_la_consulta_pide_absorcion_y_forma_de_toalla():
    pedidos = texto.atributos_de_consulta("toalla nocturna", {"tena": "tena"})
    assert pedidos == {"tipo": "Toalla o protector", "forma": "toalla", "absorcion": "noche"}
    resultados = pd.DataFrame({
        "nombre": ["TOALLA TENA DISCREET MAXI NOCTURNA", "Toalla Tena Mujer Medium X30",
                   "Protector Tena Men Noche X20"],
        "tipo": ["Toalla o protector"] * 3, "talla": [None] * 3,
        "linea": ["discreet", None, "men"], "absorcion": ["maxi noche", "medium", "noche"]})
    # La Medium no es nocturna y el protector masculino no es una toalla.
    assert texto.cumple_consulta(resultados, pedidos).tolist() == [True, False, False]


def test_dos_paquetes_no_son_la_misma_presentacion_que_uno():
    a = atributos(1, 800)
    b = dict(atributos(2, 800), paquetes=2)
    assert texto.cumple_reglas(a, b) == (False, "número de paquetes distinto")
    assert texto.cumple_reglas(a, dict(atributos(3, 800)))[0]
