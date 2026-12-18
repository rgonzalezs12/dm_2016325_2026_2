"""Datos pequeños y base TEMPORAL para las pruebas (nunca la base de la entrega ni los sitios)."""
import sys
from pathlib import Path

import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
import scraper  # noqa: E402

COMERCIOS = ["cafam", "larebaja", "locatel"]


def poblar(con, ejecucion: str, fecha: str, precios: dict, estado="completa"):
    """precios: {(comercio, sku): precio}. sku 'a' -> producto P1 (500 mL), sku 'b' -> producto P2 (10 un)."""
    meta = {"a": ("P1", 500.0, "mL"), "b": ("P2", 10.0, "un"), "c": ("P3", 20.0, "un")}
    with con:
        for com in COMERCIOS:
            con.execute("INSERT OR IGNORE INTO ejecuciones (ejecucion_id, comercio, inicio, fin, modo, estado) "
                        "VALUES (?,?,?,?,?,?)", (ejecucion, com, fecha, fecha, "online", estado))
        for (com, sku), precio in precios.items():
            pid, cont, uni = meta[sku]
            con.execute("INSERT OR IGNORE INTO anuncios (comercio, sku_comercio, nombre_original, url, primera_ejecucion) "
                        "VALUES (?,?,?,?,?)", (com, sku, f"Producto {pid}", f"/{pid}/p", ejecucion))
            aid = con.execute("SELECT anuncio_id FROM anuncios WHERE comercio=? AND sku_comercio=?", (com, sku)).fetchone()[0]
            con.execute("INSERT OR IGNORE INTO productos (producto_id, descripcion, contenido_valor, contenido_unidad, "
                        "contenido_total, unidad_base, comparable) VALUES (?,?,?,?,?,?,1)",
                        (pid, f"Producto {pid}", cont, uni, cont, "mL" if uni == "mL" else "unidad"))
            con.execute("INSERT OR IGNORE INTO clasificacion (anuncio_id, en_categoria, subcategoria_std, marca_std, "
                        "contenido_valor, contenido_unidad, contenido_total, unidad_base) VALUES (?,?,?,?,?,?,?,?)",
                        (aid, 1, "Sub", "M", cont, uni, cont, "mL" if uni == "mL" else "unidad"))
            con.execute("INSERT OR IGNORE INTO correspondencia (anuncio_id, producto_id, comparable) VALUES (?,?,1)", (aid, pid))
            con.execute("INSERT INTO observaciones (ejecucion_id, comercio, anuncio_id, fecha_hora, precio, disponible) "
                        "VALUES (?,?,?,?,?,1)", (ejecucion, com, aid, f"{fecha}T10:00:00-05:00", precio))
            oid = con.execute("SELECT last_insert_rowid()").fetchone()[0]
            con.execute("INSERT INTO obs_comparable (obs_id, ejecucion_id, comparable) VALUES (?,?,1)", (oid, ejecucion))


@pytest.fixture()
def ruta(tmp_path):
    r = tmp_path / "prueba.sqlite"
    scraper.abrir_base(r).close()
    return r


@pytest.fixture()
def base_dos_ejecuciones(ruta):
    con = scraper.abrir_base(ruta)
    poblar(con, "E1", "2026-10-08", {("cafam", "a"): 1000, ("larebaja", "a"): 1000, ("locatel", "a"): 1200,
                                      ("cafam", "b"): 500, ("larebaja", "b"): 600, ("locatel", "b"): 550,
                                      ("cafam", "c"): 900})
    poblar(con, "E2", "2026-10-20", {("cafam", "a"): 1100, ("larebaja", "a"): 1000, ("locatel", "a"): 1200,
                                      ("cafam", "b"): 450, ("larebaja", "b"): 600, ("locatel", "b"): 550})
    con.close()
    return ruta
