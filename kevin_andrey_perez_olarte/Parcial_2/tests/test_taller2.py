"""Pruebas del Taller 2. Ejecutar desde taller_2/:  pytest tests/   (sin internet, con base temporal)."""
import sqlite3

import pandas as pd
import pytest

import db
import scraper
import validacion


# 1. Conversión de precios en texto a número
@pytest.mark.parametrize("texto,esperado", [("$ 12.900", 12900.0), ("12.900,50", 12900.5), ("1.234.567", 1234567.0),
                                            ("agotado", None), (None, None), (8500, 8500.0)])
def test_precio_texto_a_numero(texto, esperado):
    assert scraper.limpiar_precio(texto) == esperado


# 2. Normalización de unidades (L→mL, kg→g, multipaquete)
def test_normalizacion_de_unidades():
    import procesamiento
    assert procesamiento.normalizar_contenido(1, "L") == (1000.0, "mL")
    assert procesamiento.normalizar_contenido(0.5, "kg") == (500.0, "g")
    assert procesamiento.normalizar_contenido(100, "ml", paquetes=2) == (200.0, "mL")
    assert procesamiento.normalizar_contenido(10, "xyz") == (None, None)


# 3. Ahorro con empates
def test_ahorro_con_empates(base_dos_ejecuciones):
    b = db.brechas("E1", ruta=base_dos_ejecuciones).set_index("producto_id")
    p1 = b.loc["P1"]                       # cafam y la rebaja empatan en 1000; locatel 1200
    assert p1.precio_min == 1000 and p1.precio_max == 1200 and p1.ahorro_cop == 200
    assert p1.n_empatados == 2 and set(p1.mas_barato.split(" / ")) == {"Droguerías Cafam", "La Rebaja"}
    assert p1.ahorro_pct == pytest.approx(16.7, abs=0.05)
    assert b.loc["P2"].n_empatados == 1


# 4. Insertar dos veces la misma ejecución no duplica observaciones
def test_insertar_dos_veces_no_duplica(ruta):
    con = scraper.abrir_base(ruta)
    ctx = scraper.Contexto(ejecucion_id="E9")
    fila = {c: None for c in scraper.COLS}
    fila.update(comercio="cafam", producto_id=None, sku_comercio="s1", nombre_original="X", url="/x/p", precio=1500.0,
                en_promocion=0, disponible=1, moneda="COP", fecha_hora="2026-10-08T10:00:00-05:00", raw_clave="pag_001.html")
    datos = pd.DataFrame([fila])
    r1 = scraper.guardar_resultados(con, datos, ctx, "cafam")
    r2 = scraper.guardar_resultados(con, datos, ctx, "cafam")
    assert (r1["insertados"], r2["insertados"]) == (1, 0)
    assert con.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0] == 1
    con.close()


# 5. Detección de cambios de precio entre ejecuciones
def test_deteccion_de_cambios(base_dos_ejecuciones):
    d = db.comparar_ejecuciones("E1", "E2", umbral_pct=5, ruta=base_dos_ejecuciones)
    t = lambda com, prod: d[(d.comercio == com) & (d.producto == f"Producto {prod}")].iloc[0]
    up = t("Droguerías Cafam", "P1")
    assert up.tipo == "subio" and up.variacion_cop == 100 and up.variacion_pct == pytest.approx(10.0) and up.grande == 1
    down = t("Droguerías Cafam", "P2")
    assert down.tipo == "bajo" and down.variacion_cop == -50 and down.grande == 1
    assert t("La Rebaja", "P1").tipo == "igual"
    assert t("Droguerías Cafam", "P3").tipo == "no_observado"          # estaba en E1 y no en E2: NO es "agotado"
    assert db.comparar_ejecuciones("E1", "E2", umbral_pct=20, ruta=base_dos_ejecuciones).grande.sum() == 0


# 6. La canasta no se calcula cuando falta un producto en un comercio
def test_canasta_incompleta_no_muestra_total(base_dos_ejecuciones):
    pr = db.precios_canasta("E1", ["P1", "P3"], ruta=base_dos_ejecuciones)   # P3 solo existe en Cafam
    res = db.calcular_canasta(pr, {"P1": 1, "P3": 1}, ["Droguerías Cafam", "La Rebaja", "Locatel Colombia"])
    pc = res["por_comercio"].set_index("comercio")
    assert pc.loc["Droguerías Cafam", "costo"] == 1900
    assert pc.loc["La Rebaja", "costo"] is None or pd.isna(pc.loc["La Rebaja", "costo"])
    assert pc.loc["La Rebaja", "faltantes"] == ["Producto P3"]
    assert res["minimo"] == 1000 + 900                           # P1 en el más barato + P3 (solo existe en Cafam)
    assert res["ahorro"].comercio.tolist() == ["Droguerías Cafam"]   # solo Cafam tiene la canasta completa


# 7. Canasta: costo por comercio, mínimo y ahorro
def test_canasta_minimo_y_ahorro(base_dos_ejecuciones):
    pr = db.precios_canasta("E1", ["P1", "P2"], ruta=base_dos_ejecuciones)
    res = db.calcular_canasta(pr, {"P1": 2, "P2": 3}, ["Droguerías Cafam", "La Rebaja", "Locatel Colombia"])
    pc = res["por_comercio"].set_index("comercio").costo
    assert pc["Droguerías Cafam"] == 2 * 1000 + 3 * 500 and pc["La Rebaja"] == 2 * 1000 + 3 * 600
    assert pc["Locatel Colombia"] == 2 * 1200 + 3 * 550
    assert res["minimo"] == 2 * 1000 + 3 * 500                 # cada producto donde es más barato
    a = res["ahorro"].set_index("comercio")
    assert a.loc["Locatel Colombia", "ahorro_cop"] == pc["Locatel Colombia"] - res["minimo"]
    with pytest.raises(ValueError):
        db.calcular_canasta(pr, {}, ["La Rebaja"])


# 8. Validación antes de insertar
def test_validacion_rechaza_observaciones_malas():
    base = dict(comercio="cafam", url="/x", fecha_hora="2026-10-08T10:00:00-05:00")
    df = pd.DataFrame([dict(base, sku_comercio="1", precio=100.0), dict(base, sku_comercio="2", precio=0.0),
                       dict(base, sku_comercio="3", precio=None), dict(base, sku_comercio="1", precio=100.0),
                       dict(base, sku_comercio="4", precio=50.0, url=None)])
    ok, mal = validacion.validar_observaciones(df)
    assert list(ok.sku_comercio) == ["1"] and len(mal) == 4 and (mal.motivo.str.len() > 0).all()


# 9. Seguridad: el texto del usuario va como parámetro y se valida
def test_texto_malicioso_no_altera_la_base(base_dos_ejecuciones):
    f = db.Filtros(ejecucion="E1", texto="x'; DROP TABLE observaciones; --")
    assert db.tabla_productos(f, ruta=base_dos_ejecuciones).empty
    con = sqlite3.connect(base_dos_ejecuciones)
    assert con.execute("SELECT COUNT(*) FROM observaciones").fetchone()[0] > 0
    assert validacion.validar_texto("a" * 500, 60) == "a" * 60
    assert ";" not in validacion.validar_texto("a;b'c")


# 10. Filtros combinables y búsqueda sin tildes
def test_filtros_combinados(base_dos_ejecuciones):
    f = db.Filtros(ejecucion="E1", comercios=("cafam",), precio_min=600, texto="PRODUCTO p1")
    t = db.tabla_productos(f, ruta=base_dos_ejecuciones)
    assert list(t.producto) == ["Producto P1"] and t.precio.iloc[0] == 1000
    assert db.pct_promocion(db.Filtros(ejecucion="E1"), ruta=base_dos_ejecuciones) == 0


# 11. Resumen de la actualización por comercio
def test_resumen_de_ejecucion(base_dos_ejecuciones):
    r = db.resumen_ejecucion("E2", ruta=base_dos_ejecuciones).set_index("comercio")
    assert r.loc["Droguerías Cafam", "productos_recolectados"] == 2
    assert r.loc["Droguerías Cafam", "cambios_de_precio"] == 2           # P1 subió y P2 bajó
    assert r.loc["Droguerías Cafam", "no_observados"] == 1               # P3 no se observó
    assert r.loc["La Rebaja", "cambios_de_precio"] == 0
