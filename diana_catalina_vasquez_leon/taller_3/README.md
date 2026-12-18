# Taller 3: costo de las internaciones por apendicitis aguda (CID-10 K35) en el SUS

Predicción de `VAL_TOT` (valor pagado por el SUS) con microdatos SIH-RD de DATASUS, 2024 y 2025,
27 estados x 24 meses. Documento principal: `taller_3.qmd` (HTML: `taller_3.html`).

## Requisitos
Python 3.12 o superior y `pip install -r requirements.txt`.

## Cómo reproducir (en este orden, desde la carpeta `taller_3/`)
Los datos descargados NO están en el repositorio. Defina dónde guardarlos (en Colab, una carpeta de Drive):

```bash
export DATA_DIR=/ruta/a/datos      # datos pesados (fuera del repo)
export OUT_DIR=salidas             # tablas y figuras pequeñas (dentro del repo)

python 01_descarga.py              # descarga 648 archivos y filtra K35  (horas; reanudable)
```
Luego unir los 648 archivos en `DATA_DIR/k35_all.parquet`:
```python
import glob, pandas as pd
files = sorted(glob.glob("DATA_DIR/k35/RD_*.parquet"))
pd.concat([pd.read_parquet(f) for f in files], ignore_index=True).to_parquet("DATA_DIR/k35_all.parquet")
```
```bash
python 02_prepara.py               # calidad de datos, proxies y variables  -> k35_model.parquet
python 03_descriptivo.py           # análisis descriptivo                   -> salidas/desc_*.csv, fig_*.png
python 04_modelos.py               # modelos, escenarios, validación        -> salidas/resultados_*.csv
python 05_shap.py                  # SHAP                                   -> salidas/shap_*.png
quarto render taller_3.qmd         # informe HTML
```

## Contenido
| Archivo | Qué hace |
|---|---|
| `01_descarga.py` | Descarga SIH-RD con PySUS y conserva K35 |
| `common.py` | Rutas, lista de columnas vacías y proxies, construcción de variables |
| `02_prepara.py` | Auditoría de calidad, limpieza, variables |
| `03_descriptivo.py` | Análisis descriptivo |
| `04_modelos.py` | LightGBM y Ridge, escenarios A/B/C, modelo final, validación |
| `05_shap.py` | Interpretación con SHAP |
| `salidas/` | Tablas y figuras generadas |
