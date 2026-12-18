"""Comprobaciones de los métodos de las clases 22 y 23 con datos artificiales."""
import math
import numpy as np
import pytest
from scipy import sparse
from sklearn.metrics import silhouette_score
from threadpoolctl import threadpool_limits
import texto


@pytest.mark.parametrize("estrategia", ["tfidf", "bm25"])
def test_invertido_y_explicacion_sin_densificar(monkeypatch, estrategia):
    corpus = ["gel avena 30 ml", "gel sin perfume", "jabón avena"]
    indice = texto.IndiceBusqueda(corpus)
    assert sparse.isspmatrix_csr(indice.invertidos[estrategia])
    def prohibido(*args, **kwargs):
        raise AssertionError("El buscador densificó la matriz.")
    monkeypatch.setattr(sparse.csr_matrix, "toarray", prohibido)
    q = "gel gel avena exotico"
    hits = indice.buscar(q, estrategia, indices=[0, 0, 2])
    assert sorted(x["indice"] for x in hits) == [0, 2]
    for hit in hits:
        partes = indice.explicar(q, estrategia, hit["indice"])
        assert sum(r["aporte"] for r in partes) == pytest.approx(hit["puntaje"])
        desconocido = next(r for r in partes if r["término"] == "exotico")
        assert desconocido["anuncios"] == desconocido["aporte"] == 0
    assert not indice.buscar("gel", estrategia, indices=[])


def test_poda_y_pasos_del_vocabulario():
    nombres = ["<b>JABÓN</b> con avena 30g", "jabón sin perfume 90 g"]
    rows = [{"nombre_original": s} for s in nombres]
    indice = texto.IndiceBusqueda([texto.texto_documento(r) for r in rows])
    pasos = texto.impacto_vocabulario(rows)
    d1, d2 = indice.diagnostico_frecuencia([1, 2])
    assert pasos[-1]["vocabulario"] == d1["rasgos"] == indice.matriz.shape[1]
    assert d2["rasgos"] == 2
    assert sum(p["cambio"] for p in pasos) == pasos[-1]["vocabulario"] - pasos[0]["vocabulario"]


def test_validacion_deja_afuera_el_producto_no_solo_un_par():
    rows = [dict(id_anuncio=p+c, comercio=c, producto_comun=p) for p in "AB" for c in "123"]
    pares = [dict(id_anuncio_a=p+a, id_anuncio_b=p+b, puntaje=sim)
             for p,sim in [("A",.3),("B",.7)] for a,b in [("1","2"),("2","3"),("1","3")]]
    v = texto.validar_umbral_por_producto(pares, rows, [.3, .7])
    assert [(x["reservado"],x["umbral"]) for x in v["pliegues"]] == [("A",.7), ("B",.3)]
    assert v["global"]["tp"] == 3 and v["global"]["fn"] == 3
    assert v["global"]["tn"] == 6


@pytest.mark.parametrize("etiquetas", [[1,1,2,2,2], [1,1,2,2,3]])
def test_silueta_exacta_incluye_titulos_vacios_y_grupos_unitarios(etiquetas):
    x = sparse.csr_matrix([[1,0,0],[3,1,0],[0,0,2],[0,1,1],[0,0,0]])
    assert texto.silueta_coseno(x, etiquetas) == pytest.approx(silhouette_score(x,etiquetas,metric="cosine"))


def test_grupos_sin_subcategorias_ni_precios_en_el_ajuste():
    docs = ["talco suave", "talco pies", "talco suave pies", "gel ducha", "gel ducha coco", "gel neutro"]
    rows = [dict(id_anuncio=str(i), comercio="A", precio=i+1, subcategoria="XYZ") for i in range(6)]
    with threadpool_limits(limits=1):
        a = texto.temas_corpus(rows,docs,k_values=[2])
        b = texto.temas_corpus([dict(r, precio=50, subcategoria=str(i)) for i,r in enumerate(rows)],docs,k_values=[2])
    assert a["asignaciones"] == b["asignaciones"]
    assert 0 <= a["seleccion_k"][0]["jaccard_medio"] <= 1
    assert a["cruce"] != b["cruce"]


def test_ndcg_comparte_ideal_y_detecta_desacuerdos_entre_metodos():
    filas = [dict(consulta="gel", estrategia=e, posicion=i+1, id_anuncio=a, relevante=int(a!="x"))
             for e,orden in [("bm25","xa"),("tfidf","ab")] for i,a in enumerate(orden)]
    r = texto.metricas_busqueda(filas)
    assert r["resumen"][1]["ndcg_at_5"] == 1
    assert r["resumen"][0]["ndcg_at_5"] == pytest.approx(1/(1+math.log2(3)))
    filas[1]["relevante"] = ""
    assert texto.metricas_busqueda(filas)["resumen"][1]["ndcg_at_5"] is None
    filas[1]["relevante"] = 0
    r = texto.metricas_busqueda(filas)
    assert r["contradicciones"] == ["gel"]
    assert r["resumen"][0]["ndcg_at_5"] is None
