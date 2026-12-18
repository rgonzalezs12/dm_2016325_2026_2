# Taller 4 — Minería de texto y comparador de precios

Minería de Datos (2016325) · Samuel Alejandro Cárdenas · R, Shiny y SQLite

**Aplicación:** https://samuelcardenas.shinyapps.io/comparador-salud-sexual/

> El enlace corresponde al despliegue del Taller 2. Debe actualizarse con esta versión del Taller 4 y comprobarse que aparezcan las tres pestañas nuevas.

## Proyecto

Se amplió el comparador de Cafam, Cruz Verde y Locatel con búsqueda textual, equivalencias entre anuncios y agrupación de productos. Se mantuvieron el dashboard, las comparaciones históricas, la canasta y la actualización de datos.

El corpus tiene **190 anuncios**. Los precios corresponden a capturas históricas, no a precios en tiempo real. La aplicación utiliza TF-IDF de palabras y trigramas de caracteres; los índices se cargan desde archivos RDS.

## Ejecución

Abrir el proyecto `taller_4.Rproj` en RStudio e instalar las dependencias del archivo `renv.lock`:

```r
if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")
renv::restore(prompt = FALSE)
shiny::runApp()
```

Para reconstruir el corpus, los índices, el agrupamiento, las métricas y las tablas SQLite desde los anuncios guardados:

```r
source("13_reconstruir_t4.R")
```

Las evaluaciones asistidas (`datos_procesados/pares_revisados_t4.csv`, `evaluacion_consultas.csv` y `evaluacion_atributos_t4.csv`) se conservan como referencias; el comando no inventa nuevas etiquetas de relevancia.

Para las pruebas y el informe:

```r
testthat::test_dir("tests", reporter = "summary")
```

Abrir `taller_4.qmd` y pulsar **Render** para generar `taller_4.html` con los resultados actuales. El HTML incluido debe regenerarse después de incorporar los últimos ajustes.

## Archivos principales

- `app.R`, `modulo_shiny_t4.R` y `db.R`: interfaz, filtros, consultas y canasta ampliada.
- `texto.R`: normalización, atributos, corrección de consultas, TF-IDF y emparejamiento.
- `01_*.R` a `17_*.R`: análisis, evaluación, reconstrucción y escritura de resultados.
- `comparador_precios_taller2.sqlite`: base de datos con las tablas nuevas del Taller 4.
- `datos_procesados/`: índices RDS, resultados y referencias evaluadas.
- `raw/`, `scraper.R`, `validacion.R`, `actualizacion_taller2.R`: origen y actualización de los datos.
- `taller_4.qmd`, `taller_4.html`, `tests/` y `renv.lock`: informe, pruebas y dependencias.

## Hallazgos

1. En ocho consultas, TF-IDF de palabras obtuvo **Precision@5 = 57,5 %** y el de caracteres **52,5 %**. Ambos tuvieron **MRR@5 = 0,667**. La búsqueda por caracteres recuperó también coincidencias parciales poco relevantes.
2. El emparejamiento propuso **81 pares** y recuperó **24 de 24** conocidos. En una revisión asistida de 30 propuestas, 29 parecían equivalentes. La precisión de esa muestra y el recall de referencia no forman una evaluación global única. Con el umbral operativo de 0,40 se identificaron **tres presentaciones nuevas** presentes en los tres comercios: Today Lubricado x6, Durex Cereza 50 mL y Piel Sensitivo x3.
3. Se formaron **ocho grupos** que reúnen los 190 anuncios. El grupo Today concentra 52 anuncios y algunos grupos reflejan vocabulario promocional, además del tipo de producto. En una referencia asistida de 54 títulos, la identificación de variantes acertó en **42 de 54** casos.

La canasta permite mezclar los ocho comparables originales con las tres equivalencias ampliadas. En las capturas utilizadas, Cruz Verde no confirmó el inventario de estas últimas, por lo que su importe no figura como compra disponible.

## Consideraciones

Las clasificaciones de equivalencias, relevancia y atributos fueron **revisiones asistidas**, no una validación manual independiente de todas las fichas comerciales. Las etiquetas pueden auditarse en los CSV entregados. Se conservaron las respuestas `raw/` disponibles de octubre; no están en esta carpeta todas las copias crudas de noviembre. La cobertura total de las categorías tampoco está certificada.

Las actualizaciones del scraper se intentan continuar con la reconstrucción de los índices. Si la reconstrucción falla, la aplicación informa que el índice queda pendiente de actualizar. En shinyapps.io, los cambios en SQLite pueden perderse al reiniciarse la instancia. No se incluyen credenciales ni tokens.

## Uso de IA

Se utilizó ChatGPT como apoyo en el código, el análisis, las pruebas y la documentación. Los resultados se contrastaron con los archivos del proyecto y las ejecuciones realizadas en RStudio.
