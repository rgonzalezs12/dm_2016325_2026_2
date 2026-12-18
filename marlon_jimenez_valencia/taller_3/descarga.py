"""Descarga de los archivos SIH-RD (AIH reducida) del DATASUS con PySUS.

Baja los 27 estados x 24 meses (2024 y 2025) y los deja en la caché de PySUS
(por defecto C:/Users/<usuario>/pysus/downloads), fuera del repositorio.
PySUS (2.12) baja cada archivo ya en .parquet desde su espejo en la nube (catálogo DuckLake),
que es una copia del FTP del DATASUS.

Uso:
    python descarga.py                 # todos los estados
    python descarga.py AC AL AM        # solo algunos (para depurar o repetir los que fallaron;
                                       # no correr varios a la vez)

Al final escribe salidas/descarga_log.csv con un renglón por archivo.
"""
import csv
import sys
import time
from pathlib import Path

import pysus

ESTADOS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT", "PA",
           "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"]
ANIOS = [2024, 2025]
MESES = list(range(1, 13))
CARPETA_LOG = Path(__file__).parent / "salidas"


def descargar_estado(uf, intentos=3):
    """Descarga los 24 meses de un estado. Reintenta si la descarga falla."""
    for intento in range(1, intentos + 1):
        try:
            rutas = pysus.sih(uf, ANIOS, MESES, group="RD")
            return [str(r) for r in rutas]
        except Exception as error:  # la descarga del espejo de PySUS falla a ratos
            print(f"{uf}: intento {intento} falló ({error})", flush=True)
            time.sleep(10 * intento)
    return []


def main():
    estados = [e.upper() for e in sys.argv[1:]] or ESTADOS
    pysus.disable_progress_bars()
    CARPETA_LOG.mkdir(exist_ok=True)
    nombre_log = "descarga_log.csv" if len(estados) == len(ESTADOS) else f"descarga_log_{estados[0]}.csv"
    with open(CARPETA_LOG / nombre_log, "w", newline="", encoding="utf-8") as f:
        escritor = csv.writer(f)
        escritor.writerow(["uf", "archivo", "bytes"])
        for uf in estados:
            inicio = time.time()
            rutas = descargar_estado(uf)
            for ruta in rutas:
                escritor.writerow([uf, Path(ruta).name, Path(ruta).stat().st_size])
            f.flush()
            print(f"{uf}: {len(rutas)} archivos en {time.time() - inicio:.0f} s", flush=True)


if __name__ == "__main__":
    main()
