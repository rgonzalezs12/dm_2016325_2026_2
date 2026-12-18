# Taller 3 — Predicción del costo de hospitalización por tripanosomiasis

Entrega reproducible del Taller 3 de Minería de Datos. La enfermedad seleccionada es **tripanosomiasis**, códigos CIE-10 **B56–B57**: tripanosomiasis africana y americana.

## Entregables

- `descargar_datos.R`: descarga SIH-RD de los 27 estados para 2024–2025 y filtra tripanosomiasis.
- `analisis.R`: limpieza, variables, descriptivo, modelos, WAPE y SHAP.
- `taller_3.Rmd`: informe reproducible.
- `taller_3.html`: versión HTML del informe (se genera al compilar).
- `diccionario_sih_rd.csv`: diccionario entregado por el curso.
- `renv.lock`: dependencias fijadas cuando se ejecute `renv::snapshot()`.

## Ejecución

Desde esta carpeta, en R:

```r
install.packages(c("microdatasus", "dplyr", "readr", "lubridate",
  "ggplot2", "ranger", "xgboost", "kernelshap", "knitr", "rmarkdown"))
source("descargar_datos.R")
descargar_sih()
rmarkdown::render("taller_3.Rmd")
```

La descarga puede tardar y requiere espacio en disco. Para probar el flujo con una muestra:

```r
descargar_sih(estados = "SP", meses = list(c(2024, 1)))
```

La descarga completa usa todos los estados y los 24 meses solicitados. El informe lee `datos/tripanosomiasis_sih_2024_2025.rds`, creado por el script.

## Criterios

- Se conserva la AIH principal por `N_AIH` para evitar duplicados.
- La edad se convierte a años con `COD_IDADE`: días/365.25, meses/12, años directamente y 101 para el código de mayores de 100 años.
- Se excluyen los componentes monetarios, identificadores y variables posteriores al ingreso.
- También se excluyen identificadores, fechas posteriores al ingreso y códigos administrativos de alta cardinalidad.
- La partición de prueba es temporal: 2025 queda fuera del entrenamiento. La métrica principal es WAPE.

El informe produce las tablas, figuras SHAP y explicaciones individuales al compilarse.
