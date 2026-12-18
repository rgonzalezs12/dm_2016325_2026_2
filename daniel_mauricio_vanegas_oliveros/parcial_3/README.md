## Introducción

Esta carpeta contiene el Taller 3 de Minería de Datos (2016325).
El taller predice el costo final de las internaciones por epilepsia pagadas por el Sistema Único de Salud (SUS) de Brasil.
El costo es el valor total pagado por la internación (`VAL_TOT`), en reales.
Los datos son los microdatos del Sistema de Información Hospitalaria (SIH-RD) de DATASUS, de enero de 2024 a diciembre de 2025.

La carpeta **no incluye las bases de datos**.
Las bases se descargan con los scripts de descarga y quedan en la carpeta `data/`, que está en el `.gitignore`.

## Estructura de la carpeta

```text
taller_3/
├── data/                                   (no se sube al repositorio)
│   ├── partes/
│   │   └── RD_[UF]_[AAAA]_[MM].csv         una parte por estado y mes, ya filtrada por CID
│   ├── partes_lazy/
│   │   └── RD_BR_[AAAA]_[MM].csv           una parte por mes (descarga alternativa)
│   ├── sih_epilepsia_G40_G41_2024_2025.csv base consolidada
│   ├── registro_descarga.csv
│   ├── procedencia_descarga.csv
│   └── procesados/
│       └── malla_estados_brasil_2024.rds   malla de estados del IBGE (geobr)
├── salidas/
│   ├── pred_tabpfn.csv
│   ├── tabpfn_info.csv
│   └── resultados_resumen.rds
├── 01_descarga_datos.R
├── 01b_descarga_filtrada_lazy.R
├── 02_configurar_tabpfn.R
├── parcial_3.R
├── parcial_3_informe.qmd
├── parcial_3_informe.html
├── Modelo JSU Homocedastico.RData
├── diccionario_sih_rd.csv
├── renv.lock
├── .gitignore
└── README.md
```

## Scripts

### Construcción de datos

Ejecute los scripts en este orden:

1. **`01_descarga_datos.R`**: descarga los archivos SIH-RD de los 27 estados y los 24 meses con el paquete `healthbR`. Descarga un estado y un mes a la vez, filtra por los códigos CID G40 y G41 y guarda cada parte en un `.csv`. Si se interrumpe, al correrlo de nuevo solo descarga las partes faltantes.
   **`01b_descarga_filtrada_lazy.R`** es la alternativa. Usa la réplica en Parquet de `healthbR` con `lazy = TRUE`, pide un mes a la vez y filtra por CID mientras lee. A la memoria solo llegan las internaciones G40 y G41. Produce la misma base consolidada.
2. **`02_configurar_tabpfn.R`**: configura TabPFN una sola vez. Guarda el token de Prior Labs, crea el entorno `r-tabpfn` e instala PyTorch con CUDA para la RTX 5060. Se corre por pasos en RStudio, ya que uno de los pasos reinicia R.

### Análisis y modelamiento

**`parcial_3.R`** contiene todo el código del análisis.
El código está dividido en bloques que empiezan con `## ---- nombre ----`.
El documento `parcial_3_informe.qmd` lee esos bloques con `knitr::read_chunk()`, de modo que el script y el informe no se desincronizan.
Los bloques siguen este orden:

1. **Descarga de datos**: lectura con corrección de codificación, completitud en mapas de Brasil, calidad de columnas, limpieza y construcción de variables.
2. **Estadística descriptiva**: gráficos de `plotly` por tiempo, territorio, paciente, internación y costo. Incluye el mapa del costo medio por estado.
3. **SHAP para modelos simples**: regresión normal sobre log(costo), SHAP exacto e identificación de variables proxy.
4. **Modelamiento bajo selección de variables**: GAMLSS con distribución Johnson SU, XGBoost, Random Forest y TabPFN en GPU. Incluye la comparación por WAPE, la confiabilidad por *bootstrap* y SHAP del modelo final.

Al inicio de `parcial_3.R` están los parámetros que se pueden cambiar:

- **`RUTA_DATOS`**: ruta de la base consolidada.
- **`CORRER_TABPFN`**: usa TabPFN. La primera vez ajusta el modelo en la GPU y guarda las predicciones; las siguientes las lee.
- **`REHACER_TABPFN`**: fuerza un nuevo ajuste de TabPFN.
- **`N_CONTEXTO_TABPFN`** y **`LOTE_TABPFN`**: tamaño del contexto y de los lotes de predicción. Bájelos si aparece `CUDA out of memory`.
- **`USAR_GPU`**: usa CUDA en XGBoost, solo si `xgboost` fue compilado con CUDA.

### Archivos de datos y documento

- **`diccionario_sih_rd.csv`**: no es un script. Contiene la descripción de las 114 variables del SIH-RD.
- **`Modelo JSU Homocedastico.RData`**: no es un script. Contiene el GAMLSS con distribución JSU ya ajustado. El ajuste toma cerca de 10 minutos, por lo que el informe carga este archivo.
- **`parcial_3_informe.qmd`**: contiene el informe en Quarto. Las marcas **[Pendiente: ...]** señalan los párrafos de interpretación que dependen de los resultados.
- **`parcial_3_informe.html`**: contiene el informe renderizado y autocontenido.
- **`renv.lock`**: contiene las versiones de los paquetes de R. Se genera con `renv::snapshot()`.

## Carpetas

- **`data/`**: bases descargadas, registro de la descarga, procedencia de cada archivo y malla de estados. No se sube al repositorio.
- **`salidas/`**: predicciones de TabPFN, datos del ajuste en GPU y un resumen liviano de los resultados.

## Bases de datos

El proyecto usa estas fuentes:

- [DATASUS, transferencia de archivos del SIH](https://datasus.saude.gov.br/transferencia-de-arquivos/).
- [Paquete healthbR](https://cran.r-project.org/package=healthbR). Se usó en lugar de `microdatasus`, ya que este no permitió abrir la conexión con DATASUS. Se prefirió también sobre el paquete `datasus`, que no filtra por diagnóstico al leer los microdatos.
- [Malla de estados del IBGE, paquete geobr del IPEA](https://ipeagit.github.io/geobr/). Se descarga una vez y se guarda en `data/procesados/`.
- [CIE-10 de la OMS](https://icd.who.int/browse10/2019/en).
- [SIGTAP, tabla de procedimientos del SUS](http://sigtap.datasus.gov.br).
- [TabPFN de Prior Labs](https://platform.priorlabs.ai). Requiere aceptar la licencia de cada versión del modelo y un token.

## Enfermedad de estudio

El estudio toma estos códigos CID-10 del diagnóstico principal (`DIAG_PRINC`):

- **G40**: epilepsia.
- **G41**: estado de mal epiléptico.

Ambos pertenecen al capítulo VI de la CIE-10, bloque G40-G47.
El estado de mal epiléptico se incluyó por ser la forma más grave de la misma enfermedad.

## Limpieza de las bases

El procedimiento de extracción y limpieza es:

1. Descargar los archivos SIH-RD por estado y mes de competencia, entre enero de 2024 y diciembre de 2025.
2. Filtrar las internaciones con diagnóstico principal G40 o G41.
3. Leer la base como texto y convertir desde Latin-1 los valores que no son UTF-8 válido. Los archivos de DATASUS vienen en Latin-1.
4. Revisar la completitud de los 27 estados y los 24 meses sobre la malla de estados del IBGE.
5. Eliminar duplicados exactos y consolidar en una fila cada número de AIH (`N_AIH`). Se suman los valores y los días de UCI de sus registros.
6. Convertir la edad a años con `IDADE` y `COD_IDADE` y contrastarla con la fecha de nacimiento.
7. Calcular la duración con `DT_INTER` y `DT_SAIDA` y contrastarla con `DIAS_PERM`.
8. Excluir las internaciones con costo nulo y duración menor a un día, y las que tienen fechas faltantes o incoherentes.
9. Eliminar columnas vacías, constantes, identificadores y variables proxy del costo.

## Construcción de la variable de interés

La variable objetivo es el costo de la internación $i$.
Los modelos trabajan sobre su logaritmo:

$$
y_i = \log\left(\max(VAL\_TOT_i,\ 1)\right)
$$

El costo nulo se reemplaza por 1 para evitar la singularidad de $\log(0)$.
Las predicciones se devuelven a reales con la exponencial de la mediana predicha.

El error se mide con el WAPE en un conjunto de prueba no usado para entrenar:

$$
WAPE = 100 \times \frac{\sum_i |VAL\_TOT_i - \widehat{VAL\_TOT}_i|}{\sum_i VAL\_TOT_i}
$$

La meta del taller es un WAPE menor al 15 %, sin variables que reconstruyan el costo.

## Modelos

- **Regresión normal sobre log(costo)**: modelo simple para calcular SHAP exacto, seleccionar variables e identificar proxies.
- **GAMLSS con distribución Johnson SU**: distribución de preferencia por su flexibilidad ante asimetría y colas pesadas, como en el modelamiento de activos financieros. Se ajustó homocedástico ($\sigma$ constante), ya que el modelo con $\sigma$ dependiente de variables no convergió. Se compara con el mismo predictor bajo distribución normal.
- **XGBoost**: hiperparámetros escogidos por validación cruzada de 5 pliegues en entrenamiento.
- **Random Forest**: 500 árboles con `ranger`.
- **TabPFN**: modelo fundacional para datos tabulares, ajustado en la GPU con CUDA.

## Reproducción

Ejecute todo desde la carpeta `taller_3/`:

1. Instale los paquetes de R:

   ```r
   install.packages(c("healthbR", "arrow", "data.table", "dplyr", "tidyr",
                      "stringr", "forcats", "ggplot2", "patchwork", "plotly",
                      "sf", "geobr", "gamlss", "gamlss.dist", "xgboost",
                      "ranger", "shapviz", "knitr", "rmarkdown", "tabpfn",
                      "reticulate", "usethis", "renv"))
   ```

2. Descargue los datos: `Rscript 01_descarga_datos.R` o `Rscript 01b_descarga_filtrada_lazy.R`.
3. Configure TabPFN por pasos con `02_configurar_tabpfn.R`. El token va en el `.Renviron` del usuario (`usethis::edit_r_environ()`), nunca en el código.
4. Corra el análisis: `Rscript parcial_3.R`.
5. Renderice el informe: `quarto render parcial_3_informe.qmd`.
6. Fije las versiones de los paquetes: `renv::snapshot()`.

Antes de cada *push*, revise que el token no aparezca en ningún archivo con `git grep -n "TABPFN_TOKEN="`.
Ningún archivo de la carpeta supera 100 MB.

## Problemas encontrados y su solución

- **Codificación.** Los archivos de DATASUS vienen en Latin-1. Leerlos como UTF-8 detenía las funciones de texto con el error `invalid UTF-8`. Los valores inválidos se convierten desde Latin-1 al leer la base.
- **Memoria en la descarga.** `healthbR` carga cada archivo completo en memoria antes de filtrar por diagnóstico. Por ello la descarga se hace por estado y mes, o con `lazy = TRUE` por mes.
- **Geometría de la malla.** `geobr` mezcla polígonos simples y multipolígonos, y `ggplotly()` no dibuja la geometría genérica resultante. La malla se convierte a `MULTIPOLYGON` antes de graficar.
- **Tiempo de cómputo del GAMLSS.** El ajuste del JSU toma cerca de 10 minutos. El modelo se guarda en `Modelo JSU Homocedastico.RData` y el informe lo carga.

## Declaración de uso de inteligencia artificial

El proyecto usó inteligencia artificial en estas tareas.
El modelo usado fue **Claude Opus 5.5**, de Anthropic.

- **`01_descarga_datos.R`**: escritura del código.
- **`01b_descarga_filtrada_lazy.R`**: escritura del código.
- **`02_configurar_tabpfn.R`**: escritura del código.
- **`parcial_3.R`**: escritura del código. Corrección de la lectura en Latin-1. Incorporación de los mapas de completitud y de costo medio por estado sobre la malla del IBGE, y corrección de su geometría.
- **`parcial_3_informe.qmd`**: escritura del código y redacción del texto metodológico, a partir del estilo de redacción del autor.
- **Consulta de paquetes**: revisión de cómo `healthbR`, `microdatasus` y `datasus` descargan y filtran los microdatos.
- **`README.md`**: escritura del archivo a la fecha 06/12/2026.

También se utilizó IA para la configuración y ejecución de modelos locales de TabPFN y XGboost.

El autor definió estas decisiones del trabajo:

- La enfermedad de estudio y los códigos CID.
- La descarga con `healthbR` y el filtro por fecha y por grupo CID.
- La regla de exclusión de internaciones con costo nulo y duración menor a un día.
- La regresión normal sobre log(costo) para calcular SHAP en los modelos simples.
- El modelamiento GAMLSS con distribución Johnson SU, su versión homocedástica y sus gráficos diagnósticos.
- El uso de TabPFN con CUDA en una RTX 5060.
- Los gráficos descriptivos con `plotly`, los gráficos SHAP en bloques de 10 y los mapas de Brasil con el costo medio por estado.

El autor modificó el script y el informe: guardado y carga del modelo JSU, ajustes al texto de la introducción, de la descarga y de la justificación de la JSU.
Los párrafos marcados como **[Pendiente: ...]** en `parcial_3_informe.qmd` corresponden a la interpretación del autor.