"""Corre TODO el pipeline con datos SINTÉTICOS en un directorio temporal, solo para verificar que el código funciona de punta a
punta. Los resultados NO tienen significado. Uso: python tests/ejecutar_sintetico.py <directorio_temporal> [n_filas]"""
import os
import sys
from pathlib import Path

base = Path(sys.argv[1]).resolve()
os.environ["TALLER3_DATOS"] = str(base / "datos")
os.environ["TALLER3_SALIDAS"] = str(base / "salidas")
sys.path.insert(0, str(Path(__file__).resolve().parents[1]))
sys.path.insert(0, str(Path(__file__).resolve().parent))
import pandas as pd  # noqa: E402

import config  # noqa: E402
import sintetico  # noqa: E402

n = int(sys.argv[2]) if len(sys.argv) > 2 else 40000
d = sintetico.generar(n)
config.DIR_FILTRADO.mkdir(parents=True, exist_ok=True)
filas = []
for (uf, a, m), g in d.groupby(["UF_DESCARGA", "ANO_DESCARGA", "MES_DESCARGA"]):
    g.to_parquet(config.DIR_FILTRADO / f"{uf}_{a}{int(m):02d}.parquet", index=False)
    filas.append({"uf": uf, "anio": int(a), "mes": int(m), "estado": "ok", "filas_total": len(g) * 40, "filas_enfermedad": len(g),
                  "error": "", "segundos": 0})
pd.DataFrame(filas).to_csv(config.MANIFIESTO, index=False)
(config.DIR_DATOS / "SINTETICO.txt").write_text("DATOS SINTÉTICOS DE PRUEBA: no son datos del SUS.")

import descriptivo, interpretacion, limpieza, modelos, proxies  # noqa: E402
for nombre, f in [("limpieza", limpieza.main), ("descriptivo", descriptivo.main), ("proxies", proxies.main),
                  ("modelos", modelos.main), ("shap", interpretacion.main)]:
    print(f"== {nombre}"); f()
print("\nOK:", base)
