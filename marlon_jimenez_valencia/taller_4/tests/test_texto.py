"""
Pruebas del procesamiento de texto del Taller 4 (texto.py). No usan la base de la entrega:
los corpus son pequeños y se arman aquí, así cada prueba muestra exactamente qué se espera.
"""
from collections import Counter

import pandas as pd
import pytest

import texto


# ---------------------------------------------------------------------------
# Normalización
# ---------------------------------------------------------------------------
def test_normalizacion_quita_html_tildes_y_mayusculas():
    assert texto.normalizar_basico("<p>AMOXICILINA&nbsp;Suspensión</p> 250mg") == "amoxicilina suspension 250 mg"
    # los números con separador de miles y con coma decimal quedan en una sola escritura
    assert texto.normalizar_basico("Frasco 1.000 ML") == "frasco 1000 ml"
    assert texto.normalizar_basico("1,5 Gramos") == "1.5 g"


def test_tokenizar_expande_abreviaturas_y_singulariza():
    assert texto.tokenizar("Tab Cefalexina 500 Mg Cápsulas") == ["tableta", "cefalexina", "500", "mg", "capsula"]


# ---------------------------------------------------------------------------
# Atributos
# ---------------------------------------------------------------------------
def test_contenido_de_un_paquete_de_varias_unidades():
    r = texto.extraer_contenido("Pack x 3 de 200 g")
    assert (r["unidades"], r["contenido_total"], r["unidad"]) == (3, 600.0, "g")
    r = texto.extraer_contenido("Amoxicilina 500 mg caja x 30 tabletas")
    assert (r["unidades"], r["contenido_total"], r["unidad"]) == (30, 30.0, "unidad")
    r = texto.extraer_contenido("Azitromicina 200 mg/5 ml frasco x 15 ml")
    assert (r["contenido_total"], r["unidad"]) == (15.0, "mL")


def test_concentracion_en_una_sola_escritura():
    assert texto.extraer_concentracion("Clavulin 875 mg / 125 mg") == "875/125 mg"
    assert texto.extraer_concentracion("Keflex 1 g") == "1000 mg"
    assert texto.extraer_concentracion("Penicilina 1.200.000 UI") == "1200000 ui"
    assert texto.concentraciones_compatibles("160/800 mg", "160 mg") == "igual"
    assert texto.concentraciones_compatibles("500 mg", "250 mg") == "distinto"


# ---------------------------------------------------------------------------
# Corrección de la consulta
# ---------------------------------------------------------------------------
def test_correccion_no_toca_marcas_ni_numeros():
    vocabulario = Counter({"amoxicilina": 10, "klaricid": 3, "claritromicina": 5, "tableta": 9})
    protegidas = {"klaricid", "dalacin"}
    corregida, cambios = texto.corregir_consulta("amoxisilina dalacin 500", vocabulario, protegidas)
    assert corregida == "amoxicilina dalacin 500"
    assert cambios == [("amoxisilina", "amoxicilina")]


# ---------------------------------------------------------------------------
# Ranking
# ---------------------------------------------------------------------------
@pytest.fixture
def buscador_pequeno():
    corpus = pd.DataFrame({
        "id_anuncio": ["a:1", "a:2", "b:1", "b:2"],
        "id_comercio": ["a", "a", "b", "b"],
        "documento": ["Cefalexina 500 mg caja x 10 capsulas | genfar",
                      "Amoxicilina 500 mg caja x 50 capsulas | mk",
                      "Albendazol suspension 400 mg frasco x 20 ml | genfar",
                      "Fluconazol 150 mg caja x 1 capsula | mk"],
    })
    atributos = pd.DataFrame({"id_anuncio": corpus["id_anuncio"], "id_comercio": corpus["id_comercio"],
                              "principio_activo": ["CEFALEXINA", "AMOXICILINA", "ALBENDAZOL", "FLUCONAZOL"],
                              "subcategoria_texto": ["Antibiótico", "Antibiótico", "Antiparasitario",
                                                     "Antimicótico sistémico"],
                              "marca": ["genfar", "tecnoquimicas", "genfar", "tecnoquimicas"],
                              "concentracion": ["500 mg", "500 mg", "400 mg", "150 mg"],
                              "forma": ["CAPSULA", "CAPSULA", "SUSPENSION ORAL", "CAPSULA"],
                              "contenido_total": [10.0, 50.0, 20.0, 1.0],
                              "unidad": ["unidad", "unidad", "mL", "unidad"]})
    gazetteer = pd.DataFrame({"variante": ["genfar", "mk", "tecnoquimicas"],
                              "marca": ["genfar", "tecnoquimicas", "tecnoquimicas"],
                              "frecuencia": [2, 2, 1], "similitud": [None, None, None]})
    return texto.Buscador.desde_corpus(corpus, atributos, gazetteer)


@pytest.mark.parametrize("estrategia", list(texto.ESTRATEGIAS))
def test_el_documento_con_los_terminos_queda_primero(buscador_pequeno, estrategia):
    resultados, _ = buscador_pequeno.buscar("albendazol suspension", estrategia, k=3)
    assert resultados.iloc[0]["id_anuncio"] == "b:1"


def test_consulta_fuera_del_catalogo_no_devuelve_nada(buscador_pequeno):
    resultados, info = buscador_pequeno.buscar("acetaminofen 500 mg", "bm25", k=5)
    assert resultados.empty
    assert info.get("fuera_del_catalogo")


def test_la_hibrida_entiende_la_subcategoria(buscador_pequeno):
    # "antimicotico" no aparece en ningún documento: BM25 no encuentra nada y la híbrida sí
    bm25, _ = buscador_pequeno.buscar("antimicotico", "bm25", k=3)
    hibrida, _ = buscador_pequeno.buscar("antimicotico", "hibrida", k=3)
    assert bm25.empty
    assert hibrida.iloc[0]["id_anuncio"] == "b:2"


# ---------------------------------------------------------------------------
# Emparejamiento y precio por unidad
# ---------------------------------------------------------------------------
def test_reglas_rechazan_400_ml_frente_a_700_ml():
    base = {"principio_activo": "METRONIDAZOL", "concentracion": "250 mg/5 ml", "forma_grupo": "LIQUIDO ORAL",
            "marca": "ecar", "unidades": 1, "unidad": "mL"}
    ok, motivo = texto.misma_presentacion({**base, "contenido_total": 400.0}, {**base, "contenido_total": 700.0})
    assert not ok and motivo == "distinto contenido"
    ok, _ = texto.misma_presentacion({**base, "contenido_total": 400.0}, {**base, "contenido_total": 400.0})
    assert ok


def test_mas_barato_por_unidad_no_mezcla_unidades():
    resultados = pd.DataFrame({"precio_unitario": [100.0, 80.0, 50.0, 60.0],
                               "unidad": ["unidad", "unidad", "mL", "mL"],
                               "disponibilidad": ["disponible", "disponible", "agotado", "disponible"]})
    marca = texto.mas_barato_por_unidad(resultados)
    # por tableta gana el de 80; por mL gana el de 60, porque el de 50 está agotado
    assert marca.tolist() == ["", "Más barato por unidad", "", "Más barato por mL"]
