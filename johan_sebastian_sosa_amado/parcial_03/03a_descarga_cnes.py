"""
Descarga del CNES (Catastro Nacional de Establecimientos de Salud), grupo LT
(camas), de diciembre de 2025 para los 27 estados, y resumen por hospital.

Para cada establecimiento (código CNES) calcula el total de camas, las camas
del SUS y las camas de UCI. El resultado se guarda en datos/cnes_camas.csv y
lo usa 03_variables.py para describir el hospital de cada internación.

Uso: python 03a_descarga_cnes.py
"""

import time

import pandas as pd
import pysus

from comun import CARPETA_DATOS

ESTADOS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
           "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
           "RS", "SC", "SE", "SP", "TO"]
ANIO, MES = 2025, 12

# Códigos de cama de UCI en el CNES (UCI adulto, pediátrica, neonatal,
# quemados y coronaria)
CAMAS_UCI = {"74", "75", "76", "77", "78", "79", "80", "81", "82", "83", "85", "86"}


def descargar_estado(estado):
    for fuente in ("catalog", "origin"):
        try:
            rutas = pysus.ftp.cnes(state=estado, year=ANIO, month=MES, group="LT",
                                   source=fuente, show_progress=False)
            tabla = pd.concat([pd.read_parquet(ruta) for ruta in rutas], ignore_index=True)
            tabla.columns = tabla.columns.str.upper()
            return tabla
        except Exception as error:
            print(f"  {estado} ({fuente}) falló: {error}")
            time.sleep(5)
    return pd.DataFrame()


def main():
    CARPETA_DATOS.mkdir(exist_ok=True)
    partes = []
    for estado in ESTADOS:
        tabla = descargar_estado(estado)
        print(f"{estado}: {len(tabla):,} filas")
        if not tabla.empty:
            partes.append(tabla[["CNES", "CODLEITO", "QT_EXIST", "QT_SUS"]])
    camas = pd.concat(partes, ignore_index=True)
    camas["CNES"] = camas["CNES"].astype(str).str.strip()
    camas["CODLEITO"] = camas["CODLEITO"].astype(str).str.strip()
    for columna in ["QT_EXIST", "QT_SUS"]:
        camas[columna] = pd.to_numeric(camas[columna], errors="coerce").fillna(0)
    camas["QT_UCI"] = camas["QT_EXIST"].where(camas["CODLEITO"].isin(CAMAS_UCI), 0)

    resumen = camas.groupby("CNES").agg(
        camas_total=("QT_EXIST", "sum"),
        camas_sus=("QT_SUS", "sum"),
        camas_uci=("QT_UCI", "sum"),
    ).reset_index()
    resumen.to_csv(CARPETA_DATOS / "cnes_camas.csv", index=False)
    print(f"\nEstablecimientos con camas: {len(resumen):,}. Guardado en datos/cnes_camas.csv")


if __name__ == "__main__":
    main()
