# Taller 3 — Costo de las internaciones por hernia umbilical (CID-10 K42) en el SUS

Minería de Datos (2016325) · Universidad Nacional de Colombia · 2026-2 · Marlon Jiménez Valencia

**Pregunta:** ¿qué tan bien se puede predecir el costo final (`VAL_TOT`) de una internación por
hernia umbilical en el SUS a partir de las características del paciente, del hospital, del
municipio y de la propia internación, y qué factores explican ese costo?

**Datos:** microdatos SIH-RD del DATASUS, 27 estados × 24 meses (competencias de 2024 y 2025),
más el CNES (camas y tipo de hospital) y el IBGE (población municipal).

El informe completo es `taller_3.html` (generado desde `taller_3.qmd`).

## Resultados principales

- **Población:** 228.840 internaciones K42 (2024-2025), R$ 173,7 millones; costo mediano
  R$ 475,39.
- **Modelo final:** LightGBM con pérdida L1 y 38 variables, sin variables proxy. WAPE de
  **8,71 %** en un 20 % de prueba (45.768 internaciones que no se usaron para entrenar; IC 95 %
  por bootstrap: 8,47–8,94 %). Cumple la meta de WAPE < 15 %.
- **Comparación (WAPE en la misma prueba):** Random Forest 9,48 %, regresión Ridge sobre
  log(VAL_TOT) 21,42 %, mediana por procedimiento 37,91 %. Con solo lo que se sabe al ingreso,
  11,71 %; sin financiación ni régimen contractual, 14,39 %. Con las variables proxy daría
  0,72 %, pero ese modelo no es válido.
- **Qué explica el costo (SHAP):** sobre todo la financiación (FAEC o MAC), luego el
  procedimiento realizado, el hospital, el estado y el mes de competencia. La UCI y los días de
  estancia pesan solo en los pocos casos complicados, y el paciente pesa poco.
- **Robustez fuera del tiempo:** entrenado hasta junio de 2025, el modelo cumple la meta en julio
  y agosto (13,5 % y 14,6 %), pero cuando cambió el complemento FAEC, en septiembre de 2025, sube a
  cerca de 23 %. Reentrenándolo cada mes baja a 13,5 % en diciembre.

## Contenido de la carpeta

| Archivo | Qué hace |
|---|---|
| `descarga.py` | Descarga con PySUS los 648 archivos SIH-RD (27 UF × 24 meses) a la caché de PySUS, fuera del repositorio. Deja `salidas/descarga_log.csv`. |
| `descarga_fuentes.py` | Descarga con PySUS el CNES (camas `LT` y establecimientos `ST`, junio de 2025, 27 UF) y la población municipal del IBGE (`POPT` 2024 y 2025). |
| `extraer.py` | Recorre los 648 archivos leyendo solo las filas con `DIAG_PRINC` en K42 (filtro de pyarrow, sin cargar los archivos completos) → `datos/k42_bruto.parquet` y `salidas/cobertura.csv`. |
| `limpieza.py` | Calidad de datos (perfil de columnas, edad, fechas, duplicados, extremos), decodificación, limpieza, construcción de variables e integración CNES/IBGE → `datos/k42_limpio.parquet` y `salidas/bitacora_limpieza.csv`. |
| `modelos.py` | Evidencia de variables proxy, entrenamiento y comparación de modelos (medianas, Ridge, Random Forest, LightGBM), intervalo del WAPE, error por grupos, robustez fuera del tiempo y SHAP → `salidas/`. |
| `taller_3.qmd` / `taller_3.html` | Informe: problema, datos, calidad, variables, proxies, descriptivo, modelos, SHAP y conclusiones. Contiene el código del análisis descriptivo. |
| `diccionario_sih_rd.csv` | Diccionario de las 114 variables del SIH-RD entregado con el enunciado. |
| `requirements.txt` | Dependencias con versiones fijas (Python 3.12). |
| `salidas/` | Tablas (`.csv`, `.json`) y figuras (`figuras/*.png`) que lee el informe. |

No se suben al repositorio (ver `.gitignore`): los archivos descargados (quedan en la caché de
PySUS), la carpeta `datos/`, el entorno virtual y el modelo entrenado
(`salidas/modelo_final_lgbm.txt`, unos 110 MB, más que el límite de 100 MB), que `modelos.py`
vuelve a generar.

## Cómo reproducir el análisis desde la descarga

Requisitos: **Python 3.12** instalado desde python.org, para que funcione `py -3.12` (PySUS 2.12
no instala en Python 3.13 o superior en Windows), [Quarto](https://quarto.org) 1.4 o superior,
conexión a internet y unos 3 GB libres en disco.
Probado en Windows 11 con 8 núcleos y 7 GB de RAM.

Desde esta carpeta (`taller_3/`), en PowerShell:

```powershell
py -3.12 -m venv .venv
Set-ExecutionPolicy -Scope Process -ExecutionPolicy Bypass   # deja correr Activate.ps1 solo en esta consola
.\.venv\Scripts\Activate.ps1
pip install -r requirements.txt
$env:PYTHONIOENCODING = "utf-8"     # para que la consola de Windows no falle con las tildes

python descarga.py            # 1. SIH-RD: 648 archivos, ~10 min (en serie, no en paralelo)
python descarga_fuentes.py    # 2. CNES e IBGE: ~2 min
python extraer.py             # 3. filtra K42 de ~28,8 millones de filas: ~1 min
python limpieza.py            # 4. limpieza y variables: ~30 s
python modelos.py             # 5. proxies, modelos, robustez y SHAP: 1 h 30 min a 2 h
$env:QUARTO_PYTHON = (Resolve-Path .\.venv\Scripts\python.exe).Path
quarto render taller_3.qmd    # 6. informe HTML: ~1 min
```

En Git Bash, la activación es `source .venv/Scripts/activate` y las variables se ponen con
`export PYTHONIOENCODING=utf-8` y `export QUARTO_PYTHON=.venv/Scripts/python.exe`.

Notas:

- Los archivos de PySUS quedan en `~/pysus/downloads/ducklake/` (`sih/`, `cnes/`, `ibge/`).
  La carpeta se llama así porque PySUS 2.12 no baja del FTP del DATASUS sino de su propio espejo
  en la nube (el catálogo DuckLake, una copia del FTP que ya viene en parquet). `extraer.py`,
  `limpieza.py` y el informe (población del IBGE para la figura por estado) los leen de ahí.
- **No lance varias descargas de PySUS a la vez:** su catálogo interno (SQLite) se bloquea y se
  pierden archivos. Si la descarga falla, los scripts reintentan; si aun así falta algún
  archivo, basta con volver a correr el script (lo ya descargado no se vuelve a bajar).
- `descarga.py AC AL` descarga solo algunos estados (útil para depurar).
- Todo usa la semilla 2026, así que los resultados se repiten al volver a correr.

## Uso de inteligencia artificial

Usé Claude Code (Anthropic) para escribir el código, ejecutar el análisis y redactar el informe y
este README. Las cifras del informe se calculan desde los datos, y el código y el HTML final se
revisaron antes de entregar.
