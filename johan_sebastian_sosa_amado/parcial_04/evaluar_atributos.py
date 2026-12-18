"""
Exactitud de la extracción de atributos frente a la referencia hecha a mano
(revision/referencia_atributos.csv).

- Un "-" en la referencia significa que no se pudo saber: esa celda no se evalúa.
- Una celda vacía significa que el atributo no aplica: es acierto si la
  extracción también lo deja vacío.
- La línea puede tener varios valores separados por " / "; es acierto si el
  valor extraído es uno de ellos.

    python evaluar_atributos.py

Escribe revision/errores_atributos.csv con cada desacuerdo.
"""

import sqlite3
from contextlib import closing
from pathlib import Path

import pandas as pd

from db import RUTA_BASE

CARPETA_REVISION = Path(__file__).resolve().parent / "revision"
ATRIBUTOS = ["marca", "tipo", "talla", "linea", "absorcion", "contenido_total", "unidad", "paquetes"]
NO_SE_SABE = "-"


def como_texto(valor):
    if pd.isna(valor) or str(valor).strip() == "":
        return ""
    if isinstance(valor, float) and valor.is_integer():
        return str(int(valor))
    return str(valor).strip().lower()


def coincide(referencia, extraido, atributo):
    if atributo == "linea":
        opciones = {v.strip() for v in referencia.split("/")} if referencia else {""}
        return extraido in opciones
    if atributo in ("contenido_total", "paquetes") and referencia and extraido:
        return float(referencia) == float(extraido)
    return referencia == extraido


def comparar(referencia, atributos):
    tabla = referencia.merge(atributos.drop(columns="comercio"), on="anuncio_id", how="left")
    filas = []
    for _, fila in tabla.iterrows():
        for atributo in ATRIBUTOS:
            esperado = como_texto(fila[f"{atributo}_ref"])
            if esperado == NO_SE_SABE:
                continue
            extraido = como_texto(fila[atributo])
            filas.append({
                "anuncio_id": fila["anuncio_id"], "grupo": fila["grupo"],
                "comercio": fila["comercio"], "nombre_texto": fila["nombre_texto"],
                "atributo": atributo, "referencia": esperado, "extraido": extraido,
                "acierto": coincide(esperado, extraido, atributo),
                "observacion": fila["observacion"],
            })
    return pd.DataFrame(filas)


def exactitud(comparacion):
    tabla = (comparacion.groupby("atributo", sort=False)["acierto"]
             .agg(evaluados="size", aciertos="sum"))
    tabla["exactitud_%"] = (100 * tabla["aciertos"] / tabla["evaluados"]).round(1)
    return tabla.reset_index()


def main():
    referencia = pd.read_csv(CARPETA_REVISION / "referencia_atributos.csv",
                             sep=";", encoding="utf-8-sig", dtype=str)
    with closing(sqlite3.connect(RUTA_BASE)) as con:
        atributos = pd.read_sql_query("SELECT * FROM atributos_texto", con)
    atributos["anuncio_id"] = atributos["anuncio_id"].astype(str)

    comparacion = comparar(referencia, atributos)
    pd.set_option("display.width", 250)
    pd.set_option("display.max_colwidth", 60)

    print(f"Anuncios en la referencia: {referencia['anuncio_id'].nunique()}\n")
    print("Exactitud por atributo (todos):")
    print(exactitud(comparacion).to_string(index=False))
    for grupo, datos in comparacion.groupby("grupo"):
        print(f"\nExactitud por atributo ({grupo}):")
        print(exactitud(datos).to_string(index=False))

    errores = comparacion[~comparacion["acierto"]].drop(columns="acierto")
    errores.to_csv(CARPETA_REVISION / "errores_atributos.csv", index=False, sep=";", encoding="utf-8-sig")
    print(f"\nDesacuerdos: {len(errores)} (revision/errores_atributos.csv)")
    print(errores.drop(columns=["grupo"]).to_string(index=False))


if __name__ == "__main__":
    main()
