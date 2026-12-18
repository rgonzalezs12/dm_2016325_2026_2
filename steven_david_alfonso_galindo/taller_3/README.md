# Taller 3 · Costo de las internaciones por diabetes mellitus en el SUS

Predicción del costo final (`VAL_TOT`) de cada internación por **diabetes mellitus (CID-10 E10-E14)** pagada por el SUS de Brasil en 2024 y 2025, con los microdatos del SIH-RD de DATASUS, e interpretación del modelo con SHAP.

- **Informe:** `taller_3.qmd` y su versión renderizada `taller_3.html` (autocontenida: se abre en cualquier navegador).
- **Resultado:** el modelo final (XGBoost con pérdida absoluta) predice el costo con un **WAPE de 13,2 %** en un conjunto de prueba que no se usó para entrenar (meta: < 15 %), sin variables proxy del costo. Entrenado solo con 2024, predice 2025 con un WAPE de 14,5 %.
- **Lenguaje:** R.
- **Datos:** SIH-RD de los 27 estados × 24 meses (2024-2025), CNES (establecimientos y camas, dic. 2024), población municipal IBGE 2024 y nombres de procedimientos SIGTAP. **Los datos no están en el repositorio**: se descargan con el script.

## Cómo reproducir el análisis

1. Abrir la carpeta `taller_3` en RStudio (o fijarla como directorio de trabajo). El análisis se corrió con R 4.6.1 en Windows y Quarto (el que trae RStudio).
2. Instalar las versiones exactas de los paquetes registradas en `renv.lock`:
   ```r
   install.packages("renv")
   renv::restore()
   ```
   `microdatasus` no está en CRAN. Si `renv::restore()` no logra instalarlo, o si `read.dbc` pide compilar (en Windows hace falta Rtools), se pueden instalar las versiones ya compiladas desde r-universe:
   ```r
   install.packages(c("read.dbc", "microdatasus"),
                    repos = c("https://rfsaldanha.r-universe.dev", "https://danicat.r-universe.dev",
                              "https://cloud.r-project.org"))
   ```
3. Correr todo, desde la descarga hasta el informe:
   ```r
   source("ejecutar_todo.R")      # o en la terminal: Rscript ejecutar_todo.R
   ```
   O paso a paso:
   ```sh
   Rscript R/01_descarga.R      # descarga (tarda horas la primera vez; es reanudable)
   Rscript R/02_limpieza.R      # calidad de datos y construcción de variables
   Rscript R/03_proxies.R       # identificación de variables proxy
   Rscript R/04_descriptivo.R   # tablas y figuras descriptivas
   Rscript R/05_modelos.R       # entrenamiento, evaluación y comparación
   Rscript R/06_shap.R          # interpretación con SHAP
   quarto render taller_3.qmd
   ```

La descarga usa 4 conexiones en paralelo; se puede cambiar con la variable de entorno `T3_WORKERS`. Si se corta, basta con volver a correr `R/01_descarga.R`: salta los archivos ya descargados. Al final verifica que estén los 648 archivos (27 UF × 24 meses) y se detiene si falta alguno.

**Tiempos de referencia** (portátil con Windows, conexión doméstica): descarga, cerca de 1 h 30 min; limpieza, 2 min; proxies, 8 min; descriptivo, 1 min; modelos, 1 h 40 min (la validación cruzada de XGBoost es lo más lento); SHAP, 5 min; informe, 2 min.

Para cambiar de enfermedad basta con editar `ENFERMEDAD`, `CID_PREFIJOS` y las variables clínicas derivadas del CID en `R/00_config.R`.

## Cómo se manejó el volumen de datos

El SIH-RD de dos años tiene más de 20 millones de internaciones. En lugar de cargar todo, `R/01_descarga.R` descarga un archivo estado-mes a la vez, guarda cuántas internaciones tenía y conserva solo las de diabetes en un `.rds` pequeño (`datos/sih_filtrado/`). La base de trabajo queda en cientos de miles de filas y cabe sin problema en un portátil.

## Estructura

| Archivo | Contenido |
|---|---|
| `R/00_config.R` | Enfermedad, códigos CID, periodo, rutas, semilla y métricas (WAPE, MAE, RMSE, R²) |
| `R/decodificacion.R` | Tablas de decodificación de las variables del SIH-RD y capítulos CIE-10 |
| `R/01_descarga.R` | Descarga reproducible con `microdatasus` (SIH-RD, CNES-ST, CNES-LT), IBGE (API SIDRA) y SIGTAP |
| `R/02_limpieza.R` | Calidad de datos (completitud, columnas vacías, edades, fechas, AIH repetidas, costos) y construcción de variables |
| `R/03_proxies.R` | Evidencia y decisión sobre las variables proxy del costo |
| `R/04_descriptivo.R` | Análisis descriptivo |
| `R/funciones_modelo.R` | Preparación de predictores y funciones de XGBoost |
| `R/05_modelos.R` | Línea base, regresión lineal, árbol, Random Forest y XGBoost; validación cruzada, prueba y validación temporal |
| `R/06_shap.R` | Valores SHAP (TreeSHAP de XGBoost): importancia, beeswarm, dependencia y casos individuales |
| `ejecutar_todo.R` | Corre todos los pasos y renderiza el informe |
| `taller_3.qmd`, `taller_3.html` | Informe |
| `resultados/` | Tablas (`.csv`) y figuras (`figuras/*.png`) generadas. Los `.rds` intermedios no se suben |
| `tests/simular_datos.R` | Datos simulados con la estructura del SIH-RD para probar el código sin descargar nada. Debe correrse en una copia aparte de la carpeta: se niega a sobrescribir una base real |
| `renv.lock` | Versiones fijas de los paquetes |

## Fuentes

- DATASUS, transferencia de archivos y documentación del SIH: https://datasus.saude.gov.br/transferencia-de-arquivos/
- OMS, CIE-10: https://icd.who.int/browse10/2019/en
- SIGTAP: http://sigtap.datasus.gov.br
- microdatasus: https://github.com/rfsaldanha/microdatasus
- IBGE, SIDRA tabla 6579: https://sidra.ibge.gov.br/tabela/6579
