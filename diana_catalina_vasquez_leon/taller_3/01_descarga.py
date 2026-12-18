"""
01_descarga.py: descarga SIH-RD (AIH reducida) de los 27 estados x 24 meses
(2024 y 2025) con PySUS 2.x, conserva SOLO las internaciones con DIAG_PRINC que
empieza por K35 (apendicitis aguda) y guarda un parquet pequeño por UF-año-mes.

Es reanudable: si se interrumpe, vuelva a ejecutarlo y salta lo que ya está listo.

Uso:
    pip install pysus polars pyarrow
    python 01_descarga.py            # todo
    python 01_descarga.py --test     # solo AC, enero 2024 (prueba rápida)

Salidas (NO subir al repositorio; agregue data/ al .gitignore):
    data/k35/RD_<UF>_<AAAA>_<MM>.parquet
    data/manifest.csv   (estado de cada archivo, para verificar 27 x 24 = 648)

API usada (PySUS 2.x, según la discusión #347 del repositorio):
    pysus.ftp.sih(state=, year=, month=, source="origin", as_dataframe=False)
devuelve las rutas de los parquet descargados, sin materializar un DataFrame.
"""
import argparse
import csv
import os
import time
from pathlib import Path

import polars as pl
import pysus

UFS = [
    "AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", "MA", "MT", "MS", "MG", "PA",
    "PB", "PR", "PE", "PI", "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO",
]
YEARS = [2024, 2025]
MONTHS = list(range(1, 13))
CID_PREFIX = "K35"   # <- cambie aquí si modifica la enfermedad
RETRIES = 3

DATA = Path(os.environ.get("DATA_DIR", "data"))  # en Colab: carpeta en Drive
OUT = DATA / "k35"
MANIFEST = DATA / "manifest.csv"
OUT.mkdir(parents=True, exist_ok=True)


CACHE = Path.home() / "pysus"   # caché de PySUS (ver mensaje "Data cache" al ejecutar)


def find_rd(uf: str, year: int, month: int) -> list[Path]:
    """PySUS baja varios grupos (RD, ER, SP, RJ) por mes; aquí solo queremos RD."""
    name = f"RD{uf}{year % 100:02d}{month:02d}.parquet"
    return sorted(CACHE.rglob(name))


def clean_cache(uf: str, year: int, month: int) -> None:
    """Borra del caché todos los archivos de ese UF-año-mes para no llenar el disco."""
    import shutil
    for f in CACHE.rglob(f"*{uf}{year % 100:02d}{month:02d}.parquet"):
        shutil.rmtree(f, ignore_errors=True) if f.is_dir() else f.unlink(missing_ok=True)


def parquet_files(p: Path) -> list[Path]:
    return sorted(p.rglob("*.parquet")) if p.is_dir() else [p]


def filter_k35(paths: list[Path]) -> tuple[int, pl.DataFrame]:
    n_total, parts = 0, []
    for root in paths:
        for f in parquet_files(root):
            lf = pl.scan_parquet(f)
            n_total += lf.select(pl.len()).collect().item()
            parts.append(
                lf.filter(pl.col("DIAG_PRINC").cast(pl.Utf8).str.starts_with(CID_PREFIX)).collect()
            )
    return n_total, pl.concat(parts, how="diagonal_relaxed")


def main(test: bool) -> None:
    ufs, years, months = (["AC"], [2024], [1]) if test else (UFS, YEARS, MONTHS)
    new_manifest = not MANIFEST.exists()
    with open(MANIFEST, "a", newline="") as fh:
        writer = csv.writer(fh)
        if new_manifest:
            writer.writerow(["uf", "year", "month", "status", "n_total", "n_filtrado"])
        for year in years:
            for uf in ufs:
                for month in months:
                    out_file = OUT / f"RD_{uf}_{year}_{month:02d}.parquet"
                    if out_file.exists():
                        continue
                    status, n_total, n_filt = "ok", 0, 0
                    for attempt in range(1, RETRIES + 1):
                        try:
                            pysus.ftp.sih(
                                state=uf, year=year, month=month,
                                source="origin", as_dataframe=False,
                            )
                            paths = find_rd(uf, year, month)
                            if not paths:
                                status = "no_disponible"
                                break
                            n_total, df = filter_k35(paths)
                            n_filt = df.height
                            df.write_parquet(out_file)
                            clean_cache(uf, year, month)
                            status = "ok"
                            break
                        except Exception as e:  # noqa: BLE001
                            status = f"error: {type(e).__name__}: {e}"[:200]
                            print(f"[{uf} {year}-{month:02d}] intento {attempt} falló: {e}")
                            time.sleep(5 * attempt)
                    writer.writerow([uf, year, month, status, n_total, n_filt])
                    fh.flush()
                    print(f"{uf} {year}-{month:02d}: {status} | total={n_total:,} | {CID_PREFIX}={n_filt:,}")

    done = len(list(OUT.glob("RD_*.parquet")))
    print(f"\nListo: {done} archivos en {OUT}. Revise data/manifest.csv")


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--test", action="store_true", help="solo AC, enero 2024")
    main(ap.parse_args().test)
