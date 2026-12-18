# Clase 7: Limpieza y transformación

Thomas Felipe Matallana Fiquitiva.

Fuente: HTML de la clase correspondiente proporcionado en la carpeta de la materia. La numeración de la carpeta corresponde a la clase, no al parcial Taller_01.

Abrir `informe.html` para revisar el resultado. Para reproducir, abrir una terminal en esta carpeta y ejecutar:

```sh
quarto render informe.qmd
```

Requiere R 4.4 o posterior, Quarto y los paquetes usados en el código. Dependencias habituales: tidyverse, knitr, rmarkdown; clases específicas: jsonlite y Matrix (6), recipes e ipred (8), highcharter, htmlwidgets y colorspace (9), kableExtra (10), shiny, bslib, DT y ggplot2 (11).

Después de renderizar, ejecutar `python equivalentes.py`. Se validan las mismas particiones y predicciones entre R y Python. Dependencias Python: pandas, numpy, scikit-learn.

Validado con R 4.4.3 en Windows. Usar codificación UTF-8. Los resultados simulados siguen las semillas y el orden de generación del enunciado.
