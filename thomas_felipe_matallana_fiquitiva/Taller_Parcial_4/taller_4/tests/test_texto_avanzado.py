"""Pruebas con anuncios inventados: no consultan la base entregada ni la red."""
import pytest

from texto import (
    proponer_pares, referencia_emparejamiento, evaluar_emparejamiento,
    metricas_busqueda, evaluar_atributos_manual, evaluar_pares_manual,
    temas_corpus,
)


def anuncios_ejemplo():
    rows = [
        {"id_anuncio": "a", "comercio": "tienda_a", "nombre_original": "Jabón marca Azul floral 400 ml", "producto_comun": "p1", "ean": "", "precio": 10000},
        {"id_anuncio": "b", "comercio": "tienda_b", "nombre_original": "Jabón marca Azul floral 400 ml", "producto_comun": "p1", "ean": "", "precio": 12000},
        {"id_anuncio": "c", "comercio": "tienda_c", "nombre_original": "Jabón marca Azul floral 700 ml", "producto_comun": "p2", "ean": "", "precio": 15000},
    ]
    docs = [r["nombre_original"] for r in rows]
    attrs = [{"id_anuncio": r["id_anuncio"], "marca": "Azul", "variante": "floral", "contenido_total": 700 if r["id_anuncio"] == "c" else 400,
              "unidad": "mL", "unidades_empaque": 1} for r in rows]
    return rows, docs, attrs


def test_emparejamiento_rechaza_presentaciones_distintas():
    rows, docs, attrs = anuncios_ejemplo()
    pares = proponer_pares(rows, docs, attrs, umbral=0)
    assert {(p["id_anuncio_a"], p["id_anuncio_b"]) for p in pares} == {("a", "b")}
    assert pares[0]["puntaje"] == pytest.approx(1, abs=1e-6)


def test_emparejamiento_no_depende_de_identificadores_de_referencia():
    rows, docs, attrs = anuncios_ejemplo()
    antes = proponer_pares(rows, docs, attrs, umbral=0)
    for i, row in enumerate(rows):
        row.update(ean=f"EAN DISTINTO {i}", sku=f"SKU {100 + i}", producto_comun=f"p{i}")
    assert proponer_pares(rows, docs, attrs, umbral=0) == antes


def test_emparejamiento_se_abstiene_con_atributos_faltantes():
    rows, docs, attrs = anuncios_ejemplo()
    attrs[0]["variante"] = None
    assert proponer_pares(rows, docs, attrs, umbral=0) == []


def test_evaluacion_no_convierte_pares_desconocidos_en_negativos():
    rows, docs, attrs = anuncios_ejemplo()
    rows[2]["producto_comun"] = None
    pares = proponer_pares(rows, docs, attrs, umbral=0)
    pares.append({"id_anuncio_a": "b", "id_anuncio_b": "c", "puntaje": 0.9})
    metrica = evaluar_emparejamiento(pares, rows, [0.5])[0]
    assert metrica["precision"] == 1
    assert metrica["recall"] == 1
    assert metrica["fp"] == 0
    assert metrica["propuestas_sin_etiqueta"] == 1


def test_busqueda_no_fabrica_metricas_ante_etiquetas_vacias():
    filas = [{"consulta": "jabón", "estrategia": "tfidf", "posicion": 1, "id_anuncio": "a", "relevante": ""}]
    salida = metricas_busqueda(filas)
    assert salida["estado"] == "pendiente_revision"
    assert salida["resumen"][0]["precision_at_5"] is None
    assert salida["resumen"][0]["mrr_at_5"] is None


def test_metricas_busqueda_denominador_cinco_y_primer_relevante():
    filas = [{"consulta": "jabón", "estrategia": "tfidf", "posicion": i, "id_anuncio": str(i), "relevante": v}
             for i, v in enumerate([0, 1, 1], 1)]
    salida = metricas_busqueda(filas)
    assert salida["resumen"][0]["precision_at_5"] == pytest.approx(0.4)
    assert salida["resumen"][0]["mrr_at_5"] == pytest.approx(0.5)


def test_evaluaciones_manuales_no_inventan_referencia():
    assert evaluar_pares_manual([{"equivalente": ""}])["precision"] is None
    salida = evaluar_atributos_manual([{"marca": "Azul", "marca_manual": ""}], atributos=["marca"])
    assert salida["por_atributo"][0]["exactitud"] is None
    assert salida["por_atributo"][0]["pendientes"] == 1


def test_referencia_detecta_ean_contradictorio():
    rows, _, _ = anuncios_ejemplo()
    rows[0]["ean"] = "4006381333931"
    rows[1]["ean"] = "5901234123457"
    referencia = referencia_emparejamiento(rows)
    assert len(referencia["positivos"]) == 1
    assert len(referencia["inconsistencias"]) == 1


def test_temas_no_usan_subcategorias_como_entrada():
    docs = ["jabon floral piel suave", "jabon floral espuma piel", "jabon manos espuma",
            "crema hidratante rostro seco", "crema rostro hidratante", "crema hidratante humectante"]
    rows = [{"id_anuncio": str(i), "comercio": f"tienda_{i % 2}", "subcategoria": "A", "precio": 1000 + i}
            for i in range(len(docs))]
    antes = temas_corpus(rows, docs, (2,))["asignaciones"]
    for i, row in enumerate(rows):
        row["subcategoria"] = f"categoria_inventada_{i}"
    despues = temas_corpus(rows, docs, (2,))["asignaciones"]
    assert antes == despues
