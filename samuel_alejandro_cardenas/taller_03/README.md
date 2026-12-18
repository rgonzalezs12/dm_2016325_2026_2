# Taller 3 de Minería de Datos

Samuel Alejandro Cárdenas Cárdenas

**Enfermedad renal crónica (N18), SIH-RD, Brasil, 2024–2025.**

Abra `taller_3.html` en el navegador para consultar las tablas, la evaluación temporal y las explicaciones SHAP. La descarga, el análisis y las figuras se reproducen en R.

## Reproducción

Ejecute desde la carpeta `taller_3`. El archivo `requirements.txt` fija las versiones usadas. Instale los paquetes desde RStudio o R. Para reproducir una versión específica cuando CRAN ofrezca una posterior, use `remotes::install_version()` con la versión indicada y, para `microdatasus`.

```r
install.packages("microdatasus", repos = c(
  "https://rfsaldanha.r-universe.dev", "https://cloud.r-project.org"
))
install.packages(c("data.table", "xgboost"))
source("descargar_rapido.R")
source("analizar.R")
source("renderizar.R")
```

El script de descarga guarda las 648 particiones filtradas y sus conteos de origen en `datos/N18`. Si ya están disponibles, pase directamente a `source("analizar.R")`. El render requiere Pandoc. Como alternativa, use `quarto render taller_3.qmd` con Quarto y knitr disponibles.

El análisis usa la competencia administrativa para definir las ventanas de entrenamiento, validación y prueba. Conserva el pago en reales y evalúa modelos al cierre y en un escenario aproximado al ingreso. Las salidas agregadas quedan en `salidas/`. Los archivos de `datos/` están excluidos de Git.
