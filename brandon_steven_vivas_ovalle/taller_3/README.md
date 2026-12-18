# Taller 3 – Minería de Datos (UNAL, 2016325)
Predicción del costo (`VAL_TOT`) de internaciones por **várices de miembros inferiores (CID-10 I83)** en el SUS (SIH-RD/DATASUS, 2024-2025).

## Reproducir (desde la descarga)
```bash
python -m venv .venv && source .venv/bin/activate
pip install -r requirements.txt
python 01_download.py     # 27 UF x 24 meses; filtra I83 al vuelo, guarda en data/raw (no se versiona)
python 02_prepare.py      # calidad de datos, limpieza, variables, evidencia de proxies
python 03_model.py        # comparación de modelos, ablación de proxies, robustez temporal
python 04_shap.py         # interpretación SHAP
quarto render taller_3.qmd   # informe HTML
```
Prueba rápida de la descarga: `python 01_download.py --ufs AC RR --years 2024 --months 1 2`.

## Estructura
| Archivo | Contenido |
|---|---|
| `config.py` | enfermedad, años, UF, semilla, meta WAPE |
| `01_download.py` | descarga reproducible y reanudable (PySUS) |
| `sihlib.py` | funciones de limpieza, variables, proxies, métricas y modelos |
| `02_prepare.py` … `04_shap.py` | pipeline |
| `taller_3.qmd` / `.html` | informe |
| `outputs/` | tablas, figuras y modelo final (< 100 MB) |

Los datos (`data/`) están en `.gitignore`. Semilla fija = 42.
