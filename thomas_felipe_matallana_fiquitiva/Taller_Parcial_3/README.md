# Taller 3 — Predicción del costo de hospitalizaciones por sepsis

Proyecto reproducible en R para analizar hospitalizaciones SIH-RD del DATASUS con diagnóstico principal CIE-10 A40–A41 y estimar `VAL_TOT` (reales brasileños).

## Alcance y reglas de inclusión

- Se seleccionan A40–A41 sobre `DIAG_PRINC` con el patrón `^A4[01]`.
- Se descargan los archivos mensuales de las 27 unidades federativas y de 2024–2025 (648 pares UF-mes).
- La cohorte final se restringe por la fecha de ingreso `DT_INTER` a 2024–2025; el periodo del archivo DATASUS corresponde a competencia/procesamiento y no siempre coincide con la fecha de ingreso.
- La unidad de análisis es la AIH/hospitalización, no una persona.
- El análisis no elimina duplicados automáticamente. Registros con `VAL_TOT` no positivo se conservan en auditoría, pero no entran en el modelado de costo positivo.

## Fuentes

- [Transferencia de archivos DATASUS](https://datasus.saude.gov.br/transferencia-de-arquivos/).
- [Producción hospitalaria SIH/SUS](https://datasus.saude.gov.br/acesso-a-informacao/producao-hospitalar-sih-sus/).
- [OMS CIE-10, A41](https://icd.who.int/browse10/2019/en/GetConcept?ConceptId=A41) y [categorías A40–A41](https://icd.who.int/browse10/Content/statichtml/ICD10Volume2_en_2010.pdf#page=60).
- [`microdatasus`](https://rfsaldanha.r-universe.dev/microdatasus), [descarga](https://rfsaldanha.github.io/microdatasus/reference/fetch_datasus.html) y [ejemplos SIH](https://rfsaldanha.github.io/microdatasus/articles/exemplos.html).
- DATASUS: [CNES establecimientos](https://datasus.saude.gov.br/cnes-estabelecimentos/) y [recursos físicos/lechos](https://datasus.saude.gov.br/cnes-recursos-fisicos/). IBGE: [estimaciones anuales de población municipal](https://www.ibge.gov.br/estatisticas/sociais/populacao/9103-estimativas-de-populacao).
- Diccionario SIH-RD adjunto al enunciado, copiado a `data/diccionario_sih_rd.csv`.

## Requisitos

- R 4.6.2 (la versión guardada en `renv.lock`) y Quarto instalado.
- Internet y acceso al FTP de DATASUS.
- Espacio temporal suficiente para los Parquet de la cohorte filtrada.

## Instalar dependencias

Abre R en la raíz de `taller_3/`. El archivo `.Rprofile` activa el entorno `renv` al iniciar y aplica un ajuste de compatibilidad para R 4.6.2; luego ejecuta:

```r
options(repos = c(
  rfsaldanha = "https://rfsaldanha.r-universe.dev",
  bgreenwell = "https://bgreenwell.r-universe.dev",
  CRAN = "https://cloud.r-project.org"
))
renv::restore(prompt = FALSE)
```

`renv.lock` fija las versiones de R y de los paquetes empleados, incluidos `microdatasus`, `tidymodels`, `ranger`, `xgboost` y `fastshap`.

## Ejecutar desde cero o reanudar

Corre todos los comandos desde la carpeta raíz `taller_3/`:

```r
Sys.setenv(TALLER3_WORKERS = "4")
source("R/01_descarga.R")
source("R/02_filtrado.R")
source("R/03_limpieza.R")
source("R/04_variables.R")
source("R/05_analisis_descriptivo.R")
source("R/06_variables_proxy.R")
source("R/07_modelamiento.R")
source("R/08_evaluacion.R")
source("R/09_shap.R")
```

La descarga procesa un DBC UF-mes por trabajador, filtra A40–A41 y guarda únicamente esa cohorte en Parquet local. El paquete elimina los DBC temporales después de leerlos. El manifiesto `data/manifest_descarga.csv` registra cobertura, filas filtradas y errores; el script valida Parquet existentes y reanuda desde los pares faltantes. El valor predeterminado es cuatro; puede aumentarse hasta seis si la conexión lo permite. Si la red limita las conexiones simultáneas, usa uno:

```r
Sys.setenv(TALLER3_WORKERS = "1")
source("R/01_descarga.R")
```

Las salidas de análisis se guardan en `outputs/tablas/` y `outputs/graficos/`. Al final, renderiza el informe:

```sh
quarto render taller_3.qmd --to html
```

## Decisiones metodológicas

- La API binaria estable de `microdatasus` disponible para este proyecto no expone `row_filter`; se descarga y lee cada archivo UF-mes y se filtran enseguida las filas con diagnóstico principal A40–A41. Esto limita la memoria al tamaño de un archivo por trabajador.
- `process_sih()` recodifica los campos categóricos compatibles. `CBOR` se conserva como código original porque falta la tabla auxiliar para decodificarlo en la instalación usada; no se pierde la fila.
- Se convierten las edades de días, meses, años y más de 100 años a años. Las fechas se validan contra la duración informada.
- `N_AIH` y la clave `UF_ORIG-N_AIH` se auditan. Se usan solo para mantener AIH duplicadas en la misma partición, nunca como predictores.
- La variable de uso de UCI se deriva de cantidades/meses de UCI, no de los importes `VAL_UTI`/`VAL_UCI`. `CNES` queda para descripción, no como predictor, para evitar memorizar hospitales.
- Montos parciales, `US_TOT`, procedimientos, puntos y claves de facturación se evalúan como candidatos a proxy y se excluyen del modelo final. El informe compara su asociación con el costo, la suma de componentes y el WAPE de modelos con/sin cada candidato.
- Random Forest y XGBoost se comparan con validación cruzada de tres pliegues agrupada por AIH; las predicciones fuera de muestra seleccionan el modelo. El bloque interno de validación se incorpora al ajuste final y la prueba permanece reservada para la evaluación única.
- WAPE, MAE, RMSE, R² y SHAP se calculan sobre resultados observados. La meta académica WAPE <15% no se fuerza ni se corrige artificialmente.
- Se usa `CNES` para describir actividad por establecimiento. No se incorporan camas/titularidad externas ni población municipal IBGE en esta versión; una unión futura debe fijar periodo y códigos compatibles antes de interpretar los resultados.

## Privacidad del repositorio y archivos

No subas DBC, microdatos ni Parquet/RDS de hospitalizaciones. `.gitignore` excluye `data/intermediate/`, `data/cache/`, `data/*.parquet`, `data/*.rds` y archivos `.dbc`. El ZIP de entrega contiene código, informe, tablas agregadas y gráficos; no contiene las hospitalizaciones descargadas.

El HTML depende de los archivos de salida generados por los scripts. Si el manifiesto queda incompleto o el conjunto no alcanza 10.000 hospitalizaciones, el informe debe indicar esa limitación en lugar de presentar una cohorte parcial como nacional.

## Estructura

- `R/`: descarga, filtrado, limpieza, variables, descriptivos, proxies, modelos, evaluación y SHAP.
- `data/diccionario_sih_rd.csv`: copia del diccionario entregado.
- `data/manifest_descarga.csv`: manifiesto de cobertura y errores; `outputs/tablas/`: resultados agregados reproducibles.
- `outputs/graficos/`: figuras descriptivas y SHAP.
- `taller_3.qmd` y `taller_3.html`: informe Quarto y versión renderizada.
- `.Rprofile`, `renv/activate.R` y `renv.lock`: activación y versiones del entorno.

## Paso externo pendiente

El enunciado exige verificar que A40–A41 no se solape con el tema de otro estudiante y registrar nombre y grupo en la planilla compartida. La carpeta no modifica esa planilla; el estudiante debe completar ese registro antes de la entrega.
