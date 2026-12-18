"""
Revisa las planillas llenadas a mano antes de usarlas para evaluar:

- cuántas celdas tienen valor, "-" (no se supo) o quedaron vacías (no aplica),
- qué valores distintos se usaron en cada columna,
- la planilla de atributos al lado de lo que extrajo texto.py, en
  revision/comparacion_referencia.csv,
- los pares de la referencia cuyos atributos extraídos no coinciden.

    python revisar_referencias.py

Lee revision/referencia_atributos.csv y revision/pares_referencia.csv
(separador ";") y la tabla atributos_texto (construir_indices.py).
"""

import sqlite3
from contextlib import closing
from pathlib import Path

import pandas as pd

from db import RUTA_BASE

CARPETA_REVISION = Path(__file__).resolve().parent / "revision"
OPCIONES_CSV = {"sep": ";", "encoding": "utf-8-sig", "dtype": str}

COLUMNAS_REF = ["marca_ref", "tipo_ref", "talla_ref", "linea_ref", "absorcion_ref",
                "contenido_total_ref", "unidad_ref", "paquetes_ref"]
COLUMNAS_EXTRAIDAS = ["marca", "tipo", "talla", "linea", "absorcion",
                      "contenido_total", "unidad", "paquetes"]
COLUMNAS_PAR = ["marca", "tipo", "talla_equivalente", "linea", "absorcion", "contenido_total"]


def estado_celdas(tabla, columnas):
    filas = []
    for columna in columnas:
        valores = tabla[columna].str.strip()
        filas.append({
            "columna": columna,
            "con valor": int((valores.notna() & (valores != "-")).sum()),
            "'-' (no se supo)": int((valores == "-").sum()),
            "vacía (no aplica)": int(valores.isna().sum()),
        })
    return pd.DataFrame(filas)


def valores_usados(tabla, columnas):
    return {columna: tabla[columna].fillna("(vacía)").value_counts() for columna in columnas}


def texto_extraido(valor):
    if pd.isna(valor):
        return ""
    if isinstance(valor, float) and valor.is_integer():
        return str(int(valor))
    return str(valor)


def lado_a_lado(referencia, atributos):
    tabla = referencia.merge(atributos.drop(columns="comercio"), on="anuncio_id", how="left")
    columnas = ["anuncio_id", "grupo", "comercio", "nombre_texto"]
    for ref, extraida in zip(COLUMNAS_REF, COLUMNAS_EXTRAIDAS):
        tabla[extraida] = tabla[extraida].map(texto_extraido)
        columnas += [ref, extraida]
    return tabla[columnas]


def pares_con_diferencias(pares, atributos):
    datos = atributos.set_index("anuncio_id")
    filas = []
    for par in pares.itertuples(index=False):
        a = datos.loc[par.anuncio_a]
        b = datos.loc[par.anuncio_b]
        diferencias = [
            f"{c}: {texto_extraido(a[c]) or '(vacío)'} / {texto_extraido(b[c]) or '(vacío)'}"
            for c in COLUMNAS_PAR if texto_extraido(a[c]) != texto_extraido(b[c])
        ]
        if diferencias:
            filas.append({"origen": par.origen, "clave": par.clave,
                          "anuncio_a": par.anuncio_a, "nombre_a": par.nombre_a,
                          "anuncio_b": par.anuncio_b, "nombre_b": par.nombre_b,
                          "mismo_producto": par.mismo_producto,
                          "diferencias": "; ".join(diferencias)})
    return pd.DataFrame(filas)


def main():
    referencia = pd.read_csv(CARPETA_REVISION / "referencia_atributos.csv", **OPCIONES_CSV)
    pares = pd.read_csv(CARPETA_REVISION / "pares_referencia.csv", **OPCIONES_CSV)
    with closing(sqlite3.connect(RUTA_BASE)) as con:
        atributos = pd.read_sql_query("SELECT * FROM atributos_texto", con)
    atributos["anuncio_id"] = atributos["anuncio_id"].astype(str)

    pd.set_option("display.width", 250)
    pd.set_option("display.max_colwidth", 60)
    pd.set_option("display.max_rows", 200)

    print(f"Planilla de atributos: {len(referencia)} anuncios\n")
    print(estado_celdas(referencia, COLUMNAS_REF + ["observacion"]).to_string(index=False))
    for columna, conteo in valores_usados(referencia, COLUMNAS_REF).items():
        print(f"\nValores en {columna}:")
        print(conteo.to_string())

    comparacion = lado_a_lado(referencia, atributos)
    ruta = CARPETA_REVISION / "comparacion_referencia.csv"
    comparacion.to_csv(ruta, index=False, sep=";", encoding="utf-8-sig")
    print(f"\nReferencia al lado de lo extraído: {ruta.name}")

    print(f"\nPlanilla de pares: {len(pares)} pares")
    print(estado_celdas(pares, ["mismo_producto", "observacion"]).to_string(index=False))
    print(pares.groupby("origen")["mismo_producto"].value_counts(dropna=False).to_string())
    diferencias = pares_con_diferencias(pares, atributos)
    print(f"\nPares con atributos extraídos distintos: {len(diferencias)}")
    if len(diferencias):
        print(diferencias.to_string(index=False))


if __name__ == "__main__":
    main()
