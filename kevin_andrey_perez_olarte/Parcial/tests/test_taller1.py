"""Pruebas del Taller 1. Ejecutar: pytest -q  (no necesitan internet)."""
import shutil
import sqlite3
import sys
from pathlib import Path

import pandas as pd
import pytest

RAIZ = Path(__file__).resolve().parents[1]
sys.path.insert(0, str(RAIZ))
import esquema, procesamiento, scraper, validacion  # noqa: E402


@pytest.mark.parametrize("texto,esperado", [("$ 12.900", 12900.0), ("12.900,50", 12900.5), ("12,5", 12.5),
                                            (15000, 15000.0), (None, None), ("agotado", None), ("", None)])
def test_limpiar_precio(texto, esperado):
    assert scraper.limpiar_precio(texto) == esperado


def test_normalizar_contenido():
    assert procesamiento.normalizar_contenido(1, "L") == (1000.0, "mL")
    assert procesamiento.normalizar_contenido(2, "kg") == (2000.0, "g")
    assert procesamiento.normalizar_contenido(200, "ml", paquetes=2) == (400.0, "mL")
    assert procesamiento.normalizar_contenido(None, "ml") == (None, None)


def _fila(**kw):
    base = dict(precio=1000.0, comercio="cafam", sku_comercio="1", url="http://x", fecha_hora="2026-10-08T12:00:00-05:00")
    base.update(kw)
    return base


def test_validacion_rechaza_precios_malos_y_duplicados():
    df = pd.DataFrame([_fila(), _fila(sku_comercio="2", precio=0), _fila(sku_comercio="3", precio=None),
                       _fila(sku_comercio="4", fecha_hora="08/10/2026"), _fila()])
    ok, mal = validacion.validar_observaciones(df)
    assert list(ok.sku_comercio) == ["1"]
    assert len(mal) == 4 and mal["motivo"].str.len().min() > 0


@pytest.fixture()
def base_copia(tmp_path):
    destino = tmp_path / "db.sqlite"
    shutil.copy(RAIZ / "comparador_precios.sqlite", destino)
    return destino


def test_integridad_base_entregada():
    con = sqlite3.connect(RAIZ / "comparador_precios.sqlite")
    assert con.execute("PRAGMA integrity_check").fetchone()[0] == "ok"
    assert con.execute("PRAGMA foreign_key_check").fetchall() == []
    assert con.execute("SELECT COUNT(*) FROM observaciones WHERE descartada=0 AND (precio IS NULL OR precio<=0)").fetchone()[0] == 0
    n = con.execute("""SELECT COUNT(DISTINCT producto_id) FROM v_observaciones WHERE comparable=1""").fetchone()[0]
    assert n >= validacion.MIN_COMPARABLES
    con.close()


def test_comparables_estan_en_los_tres_comercios():
    con = sqlite3.connect(RAIZ / "comparador_precios.sqlite")
    malos = con.execute("""SELECT ejecucion_id, producto_id FROM v_observaciones WHERE comparable=1
                           GROUP BY ejecucion_id, producto_id HAVING COUNT(DISTINCT comercio) <> 3 OR COUNT(*) <> 3""").fetchall()
    assert malos == []


def test_offline_reproduce_la_base_y_no_duplica(tmp_path):
    ruta = tmp_path / "v.sqlite"
    ejec = scraper.ejecuciones_raw()[0]
    scraper.ejecutar_recoleccion(modo="offline", ejecucion_raw=ejec, ruta_db=ruta)
    con = sqlite3.connect(ruta)
    n1 = con.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0]
    con.close()
    scraper.ejecutar_recoleccion(modo="offline", ejecucion_raw=ejec, ruta_db=ruta)     # segunda vez: idempotente
    con = sqlite3.connect(ruta)
    assert con.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0] == n1
    ref = sqlite3.connect(RAIZ / "comparador_precios.sqlite")
    assert n1 == ref.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0]
