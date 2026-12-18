"""Pruebas del Taller 3 (usan datos SINTÉTICOS pequeños solo para probar el código). Ejecutar: pytest tests/"""
import numpy as np
import pandas as pd
import pytest

import config
import descarga
import limpieza
import modelos
import proxies
import sintetico
import variables


@pytest.fixture(scope="module")
def limpio():
    return limpieza.limpiar(sintetico.generar(6000))


def test_edad_en_anios_por_unidad():
    e = variables.edad_en_anios(pd.Series(["30", "6", "73", "24", "5", "x"]), pd.Series(["4", "3", "2", "1", "5", "4"]))   # COD_IDADE 1 no existe en el diccionario
    assert e.iloc[0] == 30 and e.iloc[1] == pytest.approx(0.5) and e.iloc[2] == pytest.approx(73 / 365.25)
    assert np.isnan(e.iloc[3]) and e.iloc[4] == 105 and np.isnan(e.iloc[5])
    assert np.isnan(variables.edad_en_anios(pd.Series(["30"]), pd.Series(["9"])).iloc[0])     # unidad desconocida -> NaN


def test_fechas_y_capitulos():
    f = variables.parsear_fecha(pd.Series(["20240115", "2024-02-03", "99999999", None]))
    assert f.iloc[0] == pd.Timestamp("2024-01-15") and f.iloc[1] == pd.Timestamp("2024-02-03") and f.iloc[2:].isna().all()
    c = variables.capitulo_cid10(pd.Series(["H335", "E119", "Z000", "S720", None, "??"]))
    assert c.iloc[0].startswith("VII") and c.iloc[1].startswith("IV") and c.iloc[2].startswith("XXI") and c.iloc[3].startswith("XIX")
    assert c.iloc[4:].isna().all()


def test_decodificacion_conserva_codigos_desconocidos():
    d = variables.decodificar(pd.Series(["1", "3", "7", None, "", "9"]), variables.SEXO, ignorar=("0", "9"))
    assert d.iloc[0] == "Masculino" and d.iloc[1] == "Femenino" and d.iloc[2] == "código 7" and d.iloc[3:].isna().all()


def test_wape_formula():
    assert modelos.wape([100, 200, 300], [110, 180, 330]) == pytest.approx(100 * (10 + 20 + 30) / 600)
    assert modelos.wape([5, 5], [5, 5]) == 0


def test_filtro_cid_solo_enfermedad():
    df = pd.DataFrame({"DIAG_PRINC": ["H335", "H330", "h33", "H340", "H320", None, "H3"]})
    assert list(descarga.filtrar_enfermedad(df).index) == [0, 1, 2]


def test_completitud_648_archivos():
    esperados = [(u, a, m) for u in config.UFS for a in config.ANIOS for m in config.MESES]
    assert len(config.UFS) == 27 and len(esperados) == 648
    m = pd.DataFrame([{"uf": u, "anio": a, "mes": mm, "estado": "ok", "filas_total": 10, "filas_enfermedad": 20, "error": "", "segundos": 0}
                      for u, a, mm in esperados])
    assert descarga.verificar_completitud(m)["faltantes"] == []
    assert descarga.verificar_completitud(m.iloc[:-3])["faltantes"] != []


def test_duplicados_exactos_y_continuaciones(limpio):
    d, rep = limpio
    assert d.groupby(["UF_DESCARGA", "N_AIH"]).size().max() == 1                  # una fila por internación
    r = rep["duplicados"].set_index("concepto")["n"]
    assert r["Duplicados exactos eliminados"] == 80 and r["Internaciones únicas después"] == 6000
    cont = d[d.n_registros > 1]
    assert len(cont) == 50 and (cont.VAL_TOT >= 500).all()                         # costo consolidado = suma de tramos


def test_exclusiones_costo_cero_y_fechas(limpio):
    d, rep = limpio
    assert not d.loc[d.VAL_TOT == 0, "analizable"].any()
    assert not d.loc[d.fecha_incoherente, "analizable"].any()
    assert d.analizable.sum() < len(d)
    assert (d.loc[d.analizable, "dias_perm_corregido"] >= 0).all()


def test_auditoria_detecta_vacias_y_constantes(limpio):
    _, rep = limpio
    t = rep["auditoria_columnas"].set_index("columna")["tipo"]
    assert t["CPF_AUT"] == "vacía" and t["COMPLEX"] == "constante" and t["N_AIH"] == "identificador" and t["VAL_TOT"] == "usable"


def test_modelo_final_sin_proxies_y_sin_objetivo(limpio):
    d, _ = limpio
    r = modelos.comparar(d, rapido=True)
    usadas = set(r["final_info"]["variables"])
    assert not usadas & set(proxies.CANDIDATAS) and "VAL_TOT" not in usadas
    assert not any(c.startswith("VAL_") or c == "US_TOT" for c in usadas)
    assert r["tabla"]["test_WAPE_%"].min() < r["tabla"].loc[0, "test_WAPE_%"]        # mejor que la referencia


def test_particion_temporal_sin_solapes(limpio):
    d, _ = limpio
    d = d[d.analizable].reset_index(drop=True)
    p = modelos.particion(d)
    t = d.t_competencia
    assert t[p == "entrenamiento"].max() < config.VALIDACION_DESDE <= t[p == "validacion"].min()
    assert t[p == "validacion"].max() < config.PRUEBA_DESDE <= t[p == "prueba"].min()


def test_evidencia_de_proxy_exacto():
    n = 500
    r = np.random.default_rng(0)
    a, b = r.uniform(100, 900, n), r.uniform(50, 300, n)
    d = pd.DataFrame({"VAL_TOT": a + b, "VAL_SH": a, "VAL_SP": b, "US_TOT": (a + b) / 5.5, "t_competencia": 1})
    ev = proxies.evidencia(d).set_index("variable")
    assert ev.loc["US_TOT", "cv_cociente"] < 1e-9 and ev.loc["US_TOT", "pearson"] > 0.999
    assert proxies.sumas_exactas(d).pct_filas_exactas.iloc[-1] == 100
