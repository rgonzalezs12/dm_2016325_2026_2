"""Interacciones de revisión sobre CSV y SQLite temporales, sin datos de entrega."""
import csv
from pathlib import Path
import sqlite3

from streamlit.testing.v1 import AppTest

import db


PAGINA = Path(__file__).resolve().parents[1] / "paginas" / "evaluacion.py"


def escribir(archivo, filas):
    with archivo.open("w", encoding="utf-8-sig", newline="") as f:
        out = csv.DictWriter(f, fieldnames=list(filas[0]))
        out.writeheader()
        out.writerows(filas)


def leer(archivo):
    with archivo.open(encoding="utf-8-sig", newline="") as f:
        return list(csv.DictReader(f))


def test_revision_solo_con_decision_explicita(tmp_path, monkeypatch):
    path = tmp_path / "prueba.sqlite"
    monkeypatch.setattr(db, "DB", path)
    consultas = tmp_path / "evaluacion_consultas.csv"
    muestra = [dict(consulta="jabón", estrategia="tfidf", posicion=str(i), id_anuncio=str(i), relevante="")
               for i in (1, 2)]
    escribir(consultas, muestra)
    escribir(tmp_path / "resultados_consultas.csv",
             [dict(**f, criterio_relevancia="Jabón de tocador", consulta_ejecutada="jabon",
                   nombre_original="Jabón azul", comercio="Local", texto_evidencia="Jabón azul de 100 g") for f in muestra])
    app = AppTest.from_file(str(PAGINA), default_timeout=40).run()
    assert not app.exception
    assert leer(consultas) == muestra
    app.radio(key="q_0_1_1").set_value("1")
    app.button[0].click().run()
    assert not app.exception
    assert [r["relevante"] for r in leer(consultas)] == ["1", ""]


def test_confirmar_par_actualiza_csv_y_sqlite(tmp_path, monkeypatch):
    path = tmp_path / "prueba.sqlite"
    monkeypatch.setattr(db, "DB", path)
    with sqlite3.connect(path) as db_test:
        db_test.execute("CREATE TABLE emparejamientos_auto(id_anuncio_a,id_anuncio_b,puntaje,metodo,estado)")
        db_test.execute("INSERT INTO emparejamientos_auto VALUES('a','b',0.8,'texto','propuesta')")
    archivo = tmp_path / "evaluacion_pares.csv"
    registro = dict(id_anuncio_a="a", id_anuncio_b="b", comercio_a="Local", comercio_b="Otro",
                    nombre_a="Jabón azul", nombre_b="Jabón azul", texto_a="100 g", texto_b="100 g",
                    puntaje="0.8", estrato="alto", ean_a="", ean_b="", equivalente="", observaciones="")
    escribir(archivo, [registro])
    app = AppTest.from_file(str(PAGINA), default_timeout=40).run()
    app.radio(key="muestra_revision").set_value("Pares de anuncios").run()
    assert not app.exception
    assert leer(archivo) == [registro]
    app.radio(key="p_a_b").set_value("0")
    app.button[0].click().run()
    assert not app.exception
    with sqlite3.connect(path) as db_test:
        assert db_test.execute("SELECT estado FROM emparejamientos_auto").fetchone()[0] == "rechazada"
    assert leer(archivo)[0]["equivalente"] == "0"


def test_atributo_ausente_requiere_confirmacion(tmp_path, monkeypatch):
    monkeypatch.setattr(db, "DB", tmp_path / "prueba.sqlite")
    ruta = tmp_path / "evaluacion_atributos.csv"
    fila = dict(id_anuncio="x", comercio="Local", nombre_original="Jabón Azul",
                presentacion_original="Barra 100 g", texto_evidencia="Jabón Azul 100 g",
                es_comparable="0", revisado="0", observaciones="")
    referencia = dict(marca="Azul", contenido_total="100", unidad="g", unidades_empaque="1", variante="__AUSENTE__")
    for campo in referencia:
        fila[campo + "_real"] = ""
        fila[campo + "_predicho"] = ""
    escribir(ruta, [fila])
    app = AppTest.from_file(str(PAGINA), default_timeout=40).run()
    app.radio(key="muestra_revision").set_value("Atributos").run()
    assert not app.exception
    app.button[0].click().run()
    assert app.error and leer(ruta) == [fila]
    for campo, valor in referencia.items():
        app.text_input(key="a_x" + campo).set_value(valor)
    app.button[0].click().run()
    assert not app.exception and not app.error
    assert leer(ruta)[0]["variante_real"] == "__AUSENTE__"
    assert leer(ruta)[0]["revisado"] == "1"
