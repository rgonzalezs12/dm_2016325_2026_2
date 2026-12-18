# Taller 3: Costo de internaciones por infecciones de piel (L00-L08)

Predicción del costo final (VAL_TOT) de las internaciones por infecciones de la piel y del tejido subcutáneo (CIE-10 L00-L08) en el SUS, a partir de microdatos del SIH-RD de 2024 y 2025.

## Requisitos

- R 4.6.1 o superior
- RStudio
- Quarto (para renderizar el informe)
- Conexión a internet (para la descarga desde DATASUS)

## Reproducción

1. Abrir el proyecto `taller_3.Rproj` en RStudio.
2. Restaurar las dependencias con versiones fijas:
   ```r
   renv::restore()
   ```
3. Descargar los datos SIH-RD de los 27 estados, 2024 y 2025:
   ```r
   source("descarga.R")
   ```
4. Filtrar L00-L08 y unificar las internaciones:
   ```r
   source("01_limpieza.R")
   ```
5. Entrenar y evaluar los modelos:
   ```r
   source("02_modelos.R")
   ```
6. Interpretar el modelo con SHAP (genera los gráficos en `output/`):
   ```r
   source("03_shap.R")
   ```
7. Renderizar el informe `taller_3.qmd` a HTML desde RStudio (botón **Render**).

## Estructura

- `descarga.R`: descarga de los archivos SIH-RD desde DATASUS.
- `01_limpieza.R`: filtro por diagnóstico, limpieza y unificación de internaciones.
- `02_modelos.R`: baseline y modelos XGBoost, evaluación con WAPE.
- `03_shap.R`: interpretación con valores SHAP.
- `taller_3.qmd`: informe final.
- `renv.lock`: versiones fijas de los paquetes.
- `output/`: gráficos SHAP generados.

## Notas

- Los datos descargados (`data/`) no se incluyen en el repositorio por su tamaño.
- Los tiempos de descarga son de varias horas, ya que son 648 archivos mensuales.