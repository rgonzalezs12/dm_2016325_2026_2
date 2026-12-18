# Clase 3: Web scraping de cervezas

Thomas Felipe Matallana Fiquitiva.

Fuente: HTML de la clase correspondiente proporcionado en la carpeta de la materia. La numeración de la carpeta corresponde a la clase, no al parcial Taller_01.

Abrir `informe.html` para revisar el resultado. Para reproducir, abrir una terminal en esta carpeta y ejecutar:

```sh
quarto render informe.qmd
```

Requiere R 4.4 o posterior, Quarto y los paquetes usados en el código. Dependencias habituales: tidyverse, knitr, rmarkdown; clases específicas: jsonlite y Matrix (6), recipes e ipred (8), highcharter, htmlwidgets y colorspace (9), kableExtra (10), shiny, bslib, DT y ggplot2 (11).

La extracción automatizada obtuvo 43 productos de Éxito y Carulla; Jumbo falló. El informe limita sus conclusiones a los datos observados. Recolectar: `Rscript scraping.R`.

Validado con R 4.4.3 en Windows. Usar codificación UTF-8. Los resultados simulados siguen las semillas y el orden de generación del enunciado.
