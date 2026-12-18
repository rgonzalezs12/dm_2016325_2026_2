"""
02_filtrar_neumonia.py
======================
Recorre los 648 archivos SIH-RD descargados y extrae solo las internaciones
cuyo diagnóstico principal (DIAG_PRINC) es neumonía: CIE-10 J12 a J18.

Estrategia para no cargar ~27 millones de registros en memoria: DuckDB lee los
Parquet directamente del disco, aplica el filtro por diagnóstico en streaming
y escribe un único Parquet con la población de estudio (~1 millón de filas).

Salidas:
- data/interim/neumonia_raw.parquet         población de estudio, 113 columnas
- resultados/tablas/conteo_archivos.csv     registros totales y de neumonía por UF-mes
- resultados/tablas/perfil_columnas.csv     % vacío y nº de valores distintos por columna
"""
from __future__ import annotations

from pathlib import Path

import duckdb
import pandas as pd

BASE = Path(__file__).resolve().parents[1]
RAW = BASE / "data" / "raw"
INTERIM = BASE / "data" / "interim"
TABLAS = BASE / "resultados" / "tablas"

# CIE-10, capítulo X (J00-J99). Bloque "Influenza y neumonía" (J09-J18):
# J12 neumonía viral NCOP, J13 por S. pneumoniae, J14 por H. influenzae,
# J15 bacteriana NCOP, J16 por otros microorganismos, J17 en enfermedades
# clasificadas en otra parte, J18 neumonía de organismo no especificado.
# Se excluyen J09-J11 (influenza), que es otra enfermedad aunque esté en el bloque.
CID_REGEX = "^J1[2-8]"


def main() -> None:
    INTERIM.mkdir(parents=True, exist_ok=True)
    TABLAS.mkdir(parents=True, exist_ok=True)
    con = duckdb.connect()
    con.execute("PRAGMA threads=8")
    glob = str(RAW / "RD*.parquet").replace("\\", "/")

    src = f"read_parquet('{glob}', union_by_name=true, filename=true)"

    print("Conteo por archivo...")
    conteo = con.execute(f"""
        SELECT regexp_extract(filename, 'RD([A-Z]{{2}})(\\d{{2}})(\\d{{2}})', 1) AS uf,
               2000 + CAST(regexp_extract(filename, 'RD([A-Z]{{2}})(\\d{{2}})(\\d{{2}})', 2) AS INT) AS anio,
               CAST(regexp_extract(filename, 'RD([A-Z]{{2}})(\\d{{2}})(\\d{{2}})', 3) AS INT) AS mes,
               COUNT(*) AS registros_total,
               SUM(CASE WHEN regexp_matches(DIAG_PRINC, '{CID_REGEX}') THEN 1 ELSE 0 END) AS registros_neumonia
        FROM {src}
        GROUP BY ALL ORDER BY uf, anio, mes
    """).df()
    conteo.to_csv(TABLAS / "conteo_archivos.csv", index=False)
    print(conteo[["registros_total", "registros_neumonia"]].sum())

    print("Extrayendo población de estudio...")
    out = str(INTERIM / "neumonia_raw.parquet").replace("\\", "/")
    con.execute(f"""
        COPY (
            SELECT * EXCLUDE (filename),
                   regexp_extract(filename, '(RD[A-Z]{{2}}\\d{{4}})', 1) AS ARCHIVO
            FROM {src}
            WHERE regexp_matches(DIAG_PRINC, '{CID_REGEX}')
        ) TO '{out}' (FORMAT PARQUET, COMPRESSION ZSTD)
    """)

    print("Perfil de columnas de la población de estudio...")
    df = pd.read_parquet(out)
    filas = []
    for c in df.columns:
        s = df[c].astype("string").str.strip()
        vacio = s.isna() | (s == "")
        solo_ceros = s.fillna("").str.fullmatch(r"0*(\.0+)?")
        filas.append(dict(
            variable=c,
            pct_vacio=round(100 * vacio.mean(), 2),
            pct_vacio_o_cero=round(100 * (vacio | solo_ceros).mean(), 2),
            n_distintos=int(s.nunique(dropna=True)),
            valor_mas_frecuente=s.mode(dropna=True).iloc[0] if s.notna().any() else None,
            pct_valor_mas_frecuente=round(100 * s.value_counts(normalize=True, dropna=False).iloc[0], 2),
        ))
    pd.DataFrame(filas).to_csv(TABLAS / "perfil_columnas.csv", index=False)
    print(f"Población de estudio: {len(df):,} registros, {df.shape[1]} columnas")


if __name__ == "__main__":
    main()
