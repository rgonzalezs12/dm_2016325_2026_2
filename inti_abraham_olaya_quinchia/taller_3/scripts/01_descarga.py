"""
01_descarga.py
==============
Descarga reproducible de los archivos SIH-RD (AIH reducida) del DATASUS para
los 27 estados (UF) de Brasil y los 24 meses de 2024 y 2025, usando PySUS.

- Fuente: PySUS (>= 2.12), que sirve los archivos del FTP del DATASUS
  (ftp.datasus.gov.br/dissemin/publicos/SIHSUS/200801_/Dados/RD{UF}{AA}{MM}.dbc)
  ya convertidos a Parquet desde su espejo/catálogo.
- Destino: data/raw/RD{UF}{AA}{MM}.parquet  (carpeta ignorada por git).
- Es idempotente: si un archivo ya existe y se puede leer, no se vuelve a bajar.
- Al final escribe resultados/tablas/inventario_descarga.csv con el número de
  filas y columnas de cada uno de los 648 archivos (control de completitud).

Uso:
    python scripts/01_descarga.py            # descarga todo
    python scripts/01_descarga.py --workers 4
"""
from __future__ import annotations

import argparse
import shutil
import sys
import time
from concurrent.futures import ThreadPoolExecutor, as_completed
from pathlib import Path

BASE = Path(__file__).resolve().parents[1]
RAW = BASE / "data" / "raw"
TABLAS = BASE / "resultados" / "tablas"

# PySUS guarda sus descargas en su propia caché (~/pysus por defecto); el
# script copia cada archivo a data/raw y luego lo borra de la caché.

import pyarrow.parquet as pq  # noqa: E402
import pysus  # noqa: E402

UFS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
       "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
       "SE", "SP", "TO"]
ANIOS = [2024, 2025]
MESES = list(range(1, 13))


def destino(uf: str, anio: int, mes: int) -> Path:
    return RAW / f"RD{uf}{str(anio)[2:]}{mes:02d}.parquet"


def es_valido(p: Path) -> bool:
    try:
        pq.ParquetFile(p).metadata  # noqa: B018
        return True
    except Exception:
        return False


def descargar_uno(uf: str, anio: int, mes: int, reintentos: int = 4) -> tuple[str, str]:
    out = destino(uf, anio, mes)
    if out.exists() and es_valido(out):
        return out.name, "ya existía"
    ultimo_error = ""
    for intento in range(1, reintentos + 1):
        try:
            archivos = pysus.ftp.sih(uf, anio, mes, group="RD", show_progress=False)
            if not archivos:
                raise RuntimeError("PySUS no devolvió archivos")
            src = Path(str(archivos[0].path))  # ruta local en la caché de PySUS
            shutil.copy2(src, out)
            if not es_valido(out):
                raise RuntimeError("archivo corrupto")
            src.unlink(missing_ok=True)  # liberar la caché
            return out.name, "descargado"
        except Exception as e:  # noqa: BLE001
            ultimo_error = repr(e)
            time.sleep(5 * intento)
    return out.name, f"ERROR: {ultimo_error}"


def inventario() -> None:
    import pandas as pd

    filas = []
    for uf in UFS:
        for anio in ANIOS:
            for mes in MESES:
                p = destino(uf, anio, mes)
                if p.exists():
                    md = pq.ParquetFile(p).metadata
                    filas.append(dict(uf=uf, anio=anio, mes=mes, archivo=p.name,
                                      filas=md.num_rows, columnas=md.num_columns,
                                      mb=round(p.stat().st_size / 1e6, 2)))
                else:
                    filas.append(dict(uf=uf, anio=anio, mes=mes, archivo=p.name,
                                      filas=None, columnas=None, mb=None))
    inv = pd.DataFrame(filas)
    TABLAS.mkdir(parents=True, exist_ok=True)
    inv.to_csv(TABLAS / "inventario_descarga.csv", index=False)
    faltan = inv["filas"].isna().sum()
    print(f"Inventario: {len(inv)} archivos esperados, {faltan} faltantes, "
          f"{int(inv['filas'].sum()):,} registros en total, "
          f"{inv['mb'].sum():,.0f} MB en disco")


def main() -> int:
    ap = argparse.ArgumentParser()
    ap.add_argument("--workers", type=int, default=4)
    args = ap.parse_args()
    RAW.mkdir(parents=True, exist_ok=True)

    tareas = [(uf, a, m) for a in ANIOS for m in MESES for uf in UFS]
    print(f"Descargando {len(tareas)} archivos SIH-RD con {args.workers} hilos...")
    errores = []
    with ThreadPoolExecutor(max_workers=args.workers) as ex:
        futs = {ex.submit(descargar_uno, *t): t for t in tareas}
        for i, f in enumerate(as_completed(futs), 1):
            nombre, estado = f.result()
            if estado.startswith("ERROR"):
                errores.append((nombre, estado))
            print(f"[{i:3d}/{len(tareas)}] {nombre}: {estado}", flush=True)
    inventario()
    if errores:
        print("Archivos con error (vuelva a ejecutar el script):")
        for e in errores:
            print("  ", *e)
        return 1
    return 0


if __name__ == "__main__":
    sys.exit(main())
