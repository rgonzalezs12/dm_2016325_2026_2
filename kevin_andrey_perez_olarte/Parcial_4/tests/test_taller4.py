"""Pruebas del Taller 4 (minería de texto). Usan textos sintéticos y, para el índice, la base de la entrega en solo lectura."""
import sys
from pathlib import Path

import pandas as pd
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import texto as T  # noqa: E402

RAIZ = Path(__file__).resolve().parents[1]


# ---------- normalización ----------
def test_normalizacion_basica():
    assert T.normalizar("ACETAMINOFÉN 500 MG") == T.normalizar("acetaminofen 500mg")
    t = T.tokens_planos("Paracetamol tabs x 10")
    assert "acetaminofen" in t and "tableta" in t


def test_normalizacion_quita_html_url_y_registro():
    t = T.normalizar("<p>Vea https://x.com/a Registro sanitario INVIMA 2019M-0001 <b>Dolex</b></p>")
    assert "http" not in t and "invima" not in t and "dolex" in t


def test_numeros_decimales_y_miles():
    assert "1000" in T.tokens_planos("1.000 ml")
    assert any("2.5" in x for x in T.tokens_planos("2,5 mg"))


def test_texto_vacio_o_none():
    assert T.normalizar("") == "" and T.normalizar(None) == ""


# ---------- atributos ----------
def gaz():
    return T.construir_gazetteer(["Dolex", "Advil", "Genfar", "MK"] * 3, [])


def test_atributos_pague_lleve():
    a = T.extraer_atributos("Advil Max Pague 16 Lleve 20 Cápsulas", None, None, "Advil", gaz())
    assert a.contenido_total == 20 and a.contenido_unidad == "unidad"


def test_atributos_pack_en_gramos():
    a = T.extraer_atributos("Crema 2 unidades de 400 g", None, None, None, gaz())
    assert a.n_paquete == 2 and a.contenido_total == 800 and a.contenido_unidad == "g"


def test_atributos_basicos():
    a = T.extraer_atributos("Dolex Niños Jarabe Frasco X 120ml", None, None, "Dolex", gaz())
    assert a.marca == "dolex" and a.principio_activo == "" or "acetaminofen" in a.principio_activo or a.marca == "dolex"
    assert a.contenido_total == 120 and a.contenido_unidad == "ml"


# ---------- corrección de consultas ----------
@pytest.fixture(scope="module")
def indice():
    import construir_objetos as C
    if not (RAIZ / "objetos" / "indice.joblib").exists():
        pytest.skip("falta objetos/indice.joblib (ejecute python construir_objetos.py)")
    return C.cargar_indice()


def test_correccion(indice):
    q, c = T.corregir_consulta("ibuprofemo 400", indice.vocab)
    assert "ibuprofeno" in q and c
    q, _ = T.corregir_consulta("acetaminofen 500", indice.vocab)
    assert q.startswith("acetaminofen") and "500" in q


def test_numeros_no_se_corrigen(indice):
    q, _ = T.corregir_consulta("500", indice.vocab)
    assert q.strip() == "500"


# ---------- búsqueda ----------
@pytest.mark.parametrize("est", list(T.ESTRATEGIAS))
def test_busqueda_vacia_o_sin_sentido(indice, est):
    assert len(T.buscar(indice, "", est)["resultados"]) == 0
    assert len(T.buscar(indice, "xyzqw", est)["resultados"]) == 0


def test_busqueda_fuera_de_categoria(indice):
    for est in ("bm25", "hibrida", "tfidf_palabras"):
        assert len(T.buscar(indice, "protector solar", est)["resultados"]) == 0


def test_sinonimo_encuentra(indice):
    r = T.buscar(indice, "paracetamol 500 tabletas", "hibrida", 5)["resultados"]
    assert len(r) > 0
    a = indice.atributos.set_index("anuncio_id").loc[r.anuncio_id]
    assert a.principio_activo.str.contains("acetaminofen").mean() >= 0.8


def test_filtros_de_permitidos(indice):
    r = T.buscar(indice, "ibuprofeno", "bm25", 5, True, [])["resultados"]
    assert r.empty


def test_bm25_monotono():
    b = T.BM25().fit(["a b", "a", "c"])
    s, _ = b.puntajes("a")
    assert s[1] >= s[2] and s[0] > s[2]


# ---------- emparejamiento ----------
def _a(**kw):
    base = dict(marca="m", principio_activo="ibuprofeno", forma="oral_solido", concentracion="400mg", conc_fuente="nombre",
                variante="", sabor_etapa="", activo_fuente="nombre", contenido_total=10.0, contenido_unidad="unidad", n_paquete=1)
    base.update(kw)
    return pd.Series(base)


def test_reglas_rechazan_distinto_contenido_y_concentracion():
    assert T.compatibles(T.reglas_par(_a(), _a()), False)
    assert not T.compatibles(T.reglas_par(_a(), _a(contenido_total=100.0)), False)
    assert not T.compatibles(T.reglas_par(_a(), _a(concentracion="200mg")), False)
    assert not T.compatibles(T.reglas_par(_a(), _a(principio_activo="naproxeno")), False)


def test_grupos_conflicto_y_rechazadas():
    pares = pd.DataFrame({"anuncio_a": [1, 2, 1], "anuncio_b": [2, 3, 4]})
    com = {1: "cafam", 2: "locatel", 3: "larebaja", 4: "locatel"}
    g = T.grupos_equivalentes(pares, com)
    assert (g.conflicto.astype(bool)).any()
    g2 = T.grupos_equivalentes(pares, com, {(1, 4): "rechazada"})
    assert not g2.conflicto.astype(bool).any()


def test_emparejamiento_real(indice):
    p = T.emparejar(indice, 0.30, True, False)
    assert len(p) > 50
    com = dict(zip(indice.anuncio_id, indice.comercio)) if hasattr(indice, "comercio") else None
    assert {"anuncio_a", "anuncio_b"} <= set(p.columns)


# ---------- métricas ----------
def test_metricas():
    assert T.precision_at_k([1, 0, 1, 0, 0]) == 0.4
    assert T.mrr_at_k([0, 0, 1]) == pytest.approx(1 / 3)
    assert T.ndcg_at_k([1, 1, 0]) == pytest.approx(1.0)
    assert T.ndcg_at_k([0, 0, 0]) == 0.0


# ---------- app ----------
@pytest.mark.parametrize("pagina", ["buscador", "equivalentes", "temas", "canasta"])
def test_paginas_nuevas_cargan(pagina):
    from streamlit.testing.v1 import AppTest
    if not (RAIZ / "objetos" / "indice.joblib").exists():
        pytest.skip("sin objetos")
    at = AppTest.from_file(str(RAIZ / "paginas" / f"{pagina}.py"), default_timeout=60).run()
    assert not at.exception
