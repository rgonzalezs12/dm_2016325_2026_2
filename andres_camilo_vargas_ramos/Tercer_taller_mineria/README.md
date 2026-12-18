# Predicción e Interpretabilidad de Costos Hospitalarios por Gastroenteritis (CIE-10: A08–A09) en Brasil (SIH-RD 2024–2025)

Este repositorio contiene el flujo de trabajo reproducible desarrollado bajo la metodología **CRISP-DM** para estimar el valor total facturado (`VAL_TOT`, en $\text{R\$}$) de las hospitalizaciones por infecciones intestinales y gastroenteritis de presunto origen infeccioso (CIE-10: A08–A09) en el Sistema Único de Salud (**SUS**) de Brasil, utilizando modelos de aprendizaje automático y valores **SHAP** (*SHapley Additive exPlanations*).

## 1. Estructura del Proyecto

```text
.
├── descarga_de_datos.R           # Descarga reproducible de microdatos SIH-RD (DATASUS)
├── extraccion.R                  # Extracción y filtrado inicial de registros CIE-10 (A08–A09)
├── Limpieza_proxy.R              # Depuración, construcción de variables e identificación de proxies (data leakage)
├── Analisis_descriptiva.R        # Estadísticas descriptivas y exploración (EDA)
├── Entrenamiento_evaluacion.R    # Entrenamiento (OLS, GLM Gamma, Random Forest, XGBoost) y métrica WAPE
├── shape.R                       # Cálculo y exportación de valores SHAP globales, de dependencia y locales
├── informe.qmd                   # Documento fuente en Quarto con el reporte integral
├── informe.html                  # Reporte final renderizado en HTML
├── _quarto.yml                   # Configuración del proyecto Quarto
├── Mineria_taller3.Rproj         # Archivo de proyecto de RStudio
├── renv.lock                     # Archivo de dependencias con versiones fijas de paquetes en R
├── datos_origi/                  # [Excluido de Git] Datos crudos descargados de DATASUS
├── datos_procesados/             # [Excluido de Git] Base analítica limpia (sih_A08_A09_limpio.rds)
├── tablas_resultados/            # Tablas resumen de evaluación de modelos e importancia SHAP (.csv)
├── figuras/                      # Gráficos SHAP exportados (.png)
└── README.md                     # Instrucciones de reproducción
```

## 2. Requisitos del Entorno

El proyecto fue desarrollado en **R** y **Quarto**. Para garantizar la reproducibilidad exacta de las versiones de los paquetes utilizados, se incluye el archivo `renv.lock`.

### Restauración del entorno en R
1. Clona o descarga este repositorio y abre `Mineria_taller3.Rproj` en **RStudio** (o posiciona tu terminal en la raíz del proyecto).
2. Ejecuta los siguientes comandos en la consola de R para restaurar todas las dependencias con sus versiones fijas:

```r
if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")
renv::restore()
```

## 3. Instrucciones de Reproducción (Paso a Paso)

Dado que los datos descargados no se incluyen en el repositorio (y ningún archivo versionado supera los 100 MB), ejecuta los scripts en el siguiente orden desde la raíz del proyecto:

### Paso 1: Descarga y extracción de los datos (DATASUS / SIH-RD)
Ejecuta el script de descarga para obtener los microdatos hospitalarios del SIH-RD (2024–2025) y posteriormente el de extracción para consolidar los registros correspondientes a los códigos **CIE-10 A08 a A09**:

```r
source("descarga_de_datos.R")
source("extraccion.R")
```
*Salida esperada:* Archivos originales almacenados en `datos_origi/`.

### Paso 2: Limpieza, Ingeniería de Variables e Identificación de *Proxies*
Ejecuta el script de preprocesamiento para estandarizar la codificación UTF-8, calcular la edad en años (`EDAD_ANIOS`), construir indicadores clínicos (`USO_UCI`, `DIAS_UCI`, comorbilidades, grupos de procedimientos) y excluir las variables *proxy* monetarias de la factura (`VAL_SH`, `VAL_SP`, `VAL_UTI`, etc.) para evitar fuga de información (*data leakage*):

```r
source("Limpieza_proxy.R")
```
*Salida esperada:* Base analítica limpia guardada en `datos_procesados/sih_A08_A09_limpio.rds` ($N = 256.588$ registros).

### Paso 3: Análisis Descriptivo y Exploratorio (EDA)
Genera los resúmenes estadísticos demográficos, geográficos, temporales y de distribución de costos (`VAL_TOT`):

```r
source("Analisis_descriptiva.R")
```

### Paso 4: Entrenamiento y Evaluación de Modelos
Divide la base en entrenamiento ($80\%$) y prueba independiente ($20\%$), entrena las cuatro arquitecturas candidatas (**OLS**, **GLM Gamma**, **Random Forest** y **XGBoost**) y evalúa el cumplimiento del criterio de negocio ($\text{WAPE} < 15\%$):

```r
source("Entrenamiento_evaluacion.R")
```
*Salida esperada:* Tabla comparativa en `tablas_resultados/evaluacion_wape_modelos.csv` (Modelo ganador: **XGBoost** con $\text{WAPE} = 13,24\%$).

### Paso 5: Interpretabilidad con Valores SHAP
Calcula los valores SHAP sobre una muestra representativa del conjunto de prueba ($N = 3.000$) y exporta las métricas globales y visualizaciones:

```r
source("shape.R")
```
*Salida esperada:* Archivo `tablas_resultados/importancia_shap_top15.csv` y gráficos en `figuras/` (`shap_importancia_barras.png`, `shap_global_xgboost.png`, `shap_dependencia_*.png`, `shap_caso_individual*.png`).

### Paso 6: Renderizado del Informe Final (Quarto)
Una vez generados los datos procesados, tablas y figuras, compila el documento `.qmd` para obtener el reporte HTML:

```bash
quarto render informe.qmd
```
*Salida esperada:* `informe.html`.

## 4. Notas sobre Gobernanza de Datos y Repositorio
* **Control de tamaño de archivos:** Ningún archivo versionado supera los **100 MB**.
* **Exclusión de datos:** Las carpetas `datos_origi/` y `datos_procesados/` están excluidas del repositorio conforme a las buenas prácticas de control de versiones.