# Taller 3 · Costo de las internaciones por asma en el SUS de Brasil

Predicción del costo final (`VAL_TOT`) de las internaciones por asma (CIE-10 J45 y J46) del SUS de Brasil, con los microdatos del SIH-RD de DATASUS de 2024 y 2025, e interpretación del modelo con SHAP.

- Documento principal: `taller_3.qmd` y su versión renderizada `taller_3.html`.
- Resultado: el modelo final (LightGBM) tiene un WAPE de 4,9 % en el conjunto de prueba (meta: menos de 15 %).

## Contenido de la carpeta

| Archivo | Qué hace | Qué produce |
|---|---|---|
| `comun.py` | Rutas, semilla, función WAPE y listas de variables de cada escenario, compartidas por los scripts | |
| `01_descarga.py` | Descarga con PySUS los 648 archivos SIH-RD (27 estados × 24 meses), filtra el asma y la guarda en SQLite | `datos/sih_asma.sqlite` (tablas `internaciones_asma` y `control_descarga`) |
| `03a_descarga_cnes.py` | Descarga las camas del CNES (diciembre de 2025) y las resume por hospital | `datos/cnes_camas.csv` |
| `02_calidad_limpieza.py` | Completitud, perfil de las 114 variables, decodificación, edad, fechas, AIH repetidas y costos extremos | Tabla `asma_limpia`; `resultados/revision_calidad.csv`, `perfil_variables.csv` y otras |
| `03_variables.py` | Variables derivadas y unión con el CNES | Tabla `asma_modelo`; `resultados/resumen_variables_derivadas.csv` |
| `04_proxies.py` | Evidencia sobre las variables proxy del costo | `resultados/proxies_*.csv` |
| `05_descriptivo.py` | Análisis descriptivo | `resultados/descriptivo_*.csv`, `figuras/descriptivo_*.png` |
| `06_modelos.py` | Partición, entrenamiento y comparación de modelos; escenarios y partición temporal | `resultados/metricas_*.csv`, `wape_subgrupos.csv`; `datos/modelo_final.txt` |
| `07_shap.py` | Valores SHAP del modelo final | `resultados/shap_*.csv`, `figuras/shap_*.png` |
| `diccionario_sih_rd.csv` | Diccionario de las 114 variables del SIH-RD | |
| `taller_3.qmd` | Informe. Lee las tablas de `resultados/` y los gráficos de `figuras/`; no vuelve a entrenar | `taller_3.html` |

Los datos descargados (`datos/`) no se incluyen en el repositorio.

## Requisitos

- Python 3.11 a 3.14 (PySUS 2.12.3 no funciona con versiones más nuevas). Se usó Python 3.13 en Windows.
- Quarto 1.10 o superior para renderizar el informe.
- Espacio en disco para los archivos que descarga PySUS (varios GB; `01_descarga.py --borrar-descargas` los borra después de filtrarlos).

## Cómo reproducir el análisis desde la descarga

En PowerShell, dentro de esta carpeta:

```powershell
py -3.13 -m venv .venv
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

Luego se ejecutan los scripts en este orden:

```powershell
python 01_descarga.py           # unos 70 minutos; si se interrumpe, retoma donde quedó
python 03a_descarga_cnes.py     # unos minutos
python 02_calidad_limpieza.py
python 03_variables.py
python 04_proxies.py
python 05_descriptivo.py
python 06_modelos.py            # unos 4 minutos
python 07_shap.py
quarto render taller_3.qmd
```

Todas las particiones y modelos usan la semilla 42, así que los resultados se repiten al volver a ejecutar los scripts.
