"""Extrae de los 648 archivos SIH-RD solo las internaciones por hernia umbilical (CID-10 K42).

Los archivos completos suman decenas de millones de filas y no caben cómodos en 7 GB de RAM.
Por eso se lee archivo por archivo con un filtro de pyarrow sobre DIAG_PRINC (solo se cargan
las filas K42*) y se van juntando. El resultado (unas 229.000 filas) se guarda en
datos/k42_bruto.parquet, fuera de Git.

También deja salidas/cobertura.csv: filas totales y filas K42 por estado y mes, que sirve
para verificar que están los 27 estados x 24 meses.
"""
import re
from pathlib import Path

import pandas as pd
import pyarrow.parquet as pq

CARPETA_SIH = Path.home() / "pysus" / "downloads" / "ducklake" / "sih"
AQUI = Path(__file__).parent
SALIDA = AQUI / "datos" / "k42_bruto.parquet"
CID = "K42"


def main():
    archivos = sorted(p for p in CARPETA_SIH.glob("RD*.parquet")
                      if re.fullmatch(r"RD[A-Z]{2}2[45]\d{2}\.parquet", p.name))
    partes, cobertura = [], []
    for ruta in archivos:
        uf, aa, mm = ruta.name[2:4], ruta.name[4:6], ruta.name[6:8]
        total = pq.ParquetFile(ruta).metadata.num_rows
        tabla = pq.read_table(ruta, filters=[("DIAG_PRINC", ">=", CID), ("DIAG_PRINC", "<", "K43")])
        df = tabla.to_pandas()
        df["ARCHIVO"] = ruta.name
        partes.append(df)
        cobertura.append({"uf": uf, "anio": 2000 + int(aa), "mes": int(mm),
                          "filas_total": total, "filas_k42": len(df)})
    datos = pd.concat(partes, ignore_index=True)
    SALIDA.parent.mkdir(exist_ok=True)
    datos.to_parquet(SALIDA, index=False)
    (AQUI / "salidas").mkdir(exist_ok=True)
    pd.DataFrame(cobertura).to_csv(AQUI / "salidas" / "cobertura.csv", index=False)
    print(f"{len(archivos)} archivos, {sum(c['filas_total'] for c in cobertura):,} filas leídas, "
          f"{len(datos):,} internaciones {CID}")


if __name__ == "__main__":
    main()
