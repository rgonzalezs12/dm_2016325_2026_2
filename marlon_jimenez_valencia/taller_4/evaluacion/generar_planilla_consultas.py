"""
Genera la planilla de relevancia del buscador: los 5 primeros resultados de cada consulta de
consultas.csv con cada estrategia. Las marcas de relevancia NO se generan aquí: las pone una
persona en revision_relevancia.csv (una fila por par consulta-anuncio, así un anuncio que sale
con varias estrategias se marca una sola vez).

    python evaluacion/generar_planilla_consultas.py
"""
from pathlib import Path
import sqlite3
import sys

import pandas as pd

CARPETA = Path(__file__).resolve().parent
sys.path.insert(0, str(CARPETA.parent))
import texto  # noqa: E402

K = 5


def generar() -> pd.DataFrame:
    con = sqlite3.connect(CARPETA.parent / "comparador_precios.sqlite")
    docs = pd.read_sql("SELECT id_anuncio, texto_emparejamiento FROM documentos_texto", con)
    con.close()
    texto_de = dict(zip(docs["id_anuncio"], docs["texto_emparejamiento"]))
    buscador = texto.Buscador()
    consultas = pd.read_csv(CARPETA / "consultas.csv")
    filas = []
    for q in consultas.itertuples():
        for estrategia in texto.ESTRATEGIAS:
            res, info = buscador.buscar(q.consulta, estrategia, k=K, corregir=True)
            if res.empty:      # la consulta no devolvió nada: queda registrado
                filas.append({"id_consulta": q.id_consulta, "consulta": q.consulta,
                              "consulta_usada": info["consulta_usada"], "estrategia": estrategia,
                              "posicion": None, "id_anuncio": None, "anuncio": "(sin resultados)",
                              "puntaje": None})
            for r in res.itertuples():
                filas.append({"id_consulta": q.id_consulta, "consulta": q.consulta,
                              "consulta_usada": info["consulta_usada"], "estrategia": estrategia,
                              "posicion": r.posicion, "id_anuncio": r.id_anuncio,
                              "anuncio": texto_de[r.id_anuncio], "puntaje": round(r.puntaje, 4)})
    return pd.DataFrame(filas)


if __name__ == "__main__":
    resultados = generar()
    resultados.to_csv(CARPETA / "resultados_consultas.csv", index=False, encoding="utf-8")
    unicos = (resultados.dropna(subset=["id_anuncio"])
              .drop_duplicates(["id_consulta", "id_anuncio"])
              [["id_consulta", "consulta", "id_anuncio", "anuncio"]])
    ruta = CARPETA / "revision_relevancia.csv"
    if ruta.exists():      # se conservan las marcas que ya se pusieron
        previas = pd.read_csv(ruta, dtype=str)
        unicos = unicos.merge(previas[["id_consulta", "id_anuncio", "relevante", "revisor", "nota"]],
                              on=["id_consulta", "id_anuncio"], how="left")
    else:
        unicos = unicos.assign(relevante="", revisor="", nota="")
    unicos.to_csv(ruta, index=False, encoding="utf-8")
    # Tabla que pide el enunciado: consulta, estrategia, posición, id del anuncio y relevante
    evaluacion = (resultados.merge(unicos[["id_consulta", "id_anuncio", "relevante"]],
                                   on=["id_consulta", "id_anuncio"], how="left")
                  [["id_consulta", "consulta", "estrategia", "posicion", "id_anuncio", "relevante"]])
    evaluacion["posicion"] = evaluacion["posicion"].astype("Int64")
    evaluacion.to_csv(CARPETA / "evaluacion_consultas.csv", index=False, encoding="utf-8")
    print(f"{len(resultados)} filas en resultados_consultas.csv; {len(unicos)} pares por revisar "
          f"({unicos['relevante'].isna().sum() + (unicos['relevante'] == '').sum()} sin marca)")
