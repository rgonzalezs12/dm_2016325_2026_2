"""Descarga de las fuentes adicionales: CNES (hospitales) e IBGE (población municipal).

- CNES-LT: camas (leitos) de cada establecimiento, por tipo de cama.
- CNES-ST: ficha de cada establecimiento (tipo de unidad, entre otros).
- IBGE-POPT: población estimada de cada municipio.

Usamos una sola foto del CNES, la de junio de 2025 (mitad del periodo 2024-2025). Las camas
de un hospital cambian poco de un mes a otro y así evitamos bajar 27 x 24 x 2 archivos más.

Igual que descarga.py, los archivos quedan en la caché de PySUS, fuera del repositorio.
Corre en serie a propósito: si se lanzan varias descargas de PySUS a la vez, su catálogo
SQLite se bloquea.

Uso:
    python descarga_fuentes.py
"""
import time
from pathlib import Path

import pysus

from descarga import ESTADOS

ANIO_CNES, MES_CNES = 2025, 6
ANIOS_IBGE = [2024, 2025]


def bajar(funcion, *args, intentos=3, **kwargs):
    """Llama a una función de PySUS y reintenta si la descarga falla."""
    for intento in range(1, intentos + 1):
        try:
            return [str(r) for r in funcion(*args, **kwargs)]
        except Exception as error:  # la descarga del espejo de PySUS falla a ratos
            print(f"  intento {intento} falló ({error})", flush=True)
            time.sleep(10 * intento)
    return []


def main():
    pysus.disable_progress_bars()
    for grupo in ["LT", "ST"]:
        for uf in ESTADOS:
            rutas = bajar(pysus.cnes, uf, ANIO_CNES, MES_CNES, group=grupo)
            print(f"CNES-{grupo} {uf}: {[Path(r).name for r in rutas]}", flush=True)
    for anio in ANIOS_IBGE:
        rutas = bajar(pysus.ibge, anio, group="POPT")
        print(f"IBGE-POPT {anio}: {[Path(r).name for r in rutas]}", flush=True)


if __name__ == "__main__":
    main()
