# Taller 3: costo de las internaciones por fractura de fémur en el SUS

Predicción del valor total pagado (`VAL_TOT`) por las internaciones con diagnóstico principal
**CIE-10 S72 (fractura del fémur)** en los 27 estados de Brasil, competencias 2024 y 2025,
a partir de los microdatos SIH-RD de DATASUS.

En la ejecución entregada, el FTP de DATASUS dejó de responder durante la descarga y solo se obtuvieron
181 de los 648 archivos (enero a junio de 2024 completos y julio de 2024 parcial, 74.165 internaciones
después de la limpieza). El informe calcula el periodo cubierto a partir de los archivos presentes, así que
basta con completar la descarga y repetir los pasos 3 a 5 para obtener el análisis con el periodo completo.

## Estructura

| Archivo | Contenido |
|---|---|
| `01_descarga.R` | Descarga reproducible del SIH-RD (27 estados × 24 meses) con `microdatasus` y filtro S72 |
| `02_cnes_camas.R` | (Opcional) Camas y camas de UCI por establecimiento, desde el CNES-LT |
| `03_limpieza.py` | Calidad de datos, limpieza, decodificación y construcción de variables |
| `04_modelos.py` | Variables proxy, modelos (Ridge, Random Forest, XGBoost, HistGradientBoosting), WAPE y SHAP |
| `funciones.py` | Tablas de decodificación y funciones compartidas |
| `taller_3.qmd` / `taller_3.html` | Informe con el análisis descriptivo, los resultados y las conclusiones |
| `diccionario_sih_rd.csv` | Diccionario de variables entregado con el enunciado |
| `requirements.txt` | Dependencias de Python con versiones fijas |
| `salidas/` | Tablas y figuras generadas por los scripts (sin datos individuales) |

Las carpetas `datos/` y `modelos/` se generan al correr los scripts y no se suben al repositorio.

## Cómo reproducir el análisis

Todos los comandos se ejecutan desde esta carpeta (`taller_3`).

1. **Descargar los datos (R).** Requiere R ≥ 4.1 y los paquetes `remotes`, `microdatasus`
   (desde GitHub) y `data.table`; el script los instala si faltan. En Windows, compilar
   `microdatasus` requiere Rtools.

   ```
   Rscript 01_descarga.R
   Rscript 02_cnes_camas.R     # opcional
   ```

   La descarga puede tardar varias horas. Si se interrumpe, al volver a correr el script
   continúa con los archivos que faltan. El resultado de cada archivo queda en
   `salidas/tablas/registro_descarga.csv`.

2. **Instalar las dependencias de Python** (Python 3.11 o superior):

   ```
   pip install -r requirements.txt
   ```

3. **Limpiar los datos y construir las variables:**

   ```
   python 03_limpieza.py
   ```

4. **Entrenar los modelos y calcular SHAP:**

   ```
   python 04_modelos.py
   ```

5. **Renderizar el informe** (requiere Quarto):

   ```
   quarto render taller_3.qmd
   ```

Las semillas están fijas (`2026`), así que los resultados se reproducen al correr los pasos en orden.
