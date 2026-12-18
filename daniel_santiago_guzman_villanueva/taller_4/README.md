# Taller 4 — Comparador de precios de Salud visual con búsqueda, emparejamiento y temas

Minería de Datos (2016325), Universidad Nacional de Colombia · Daniel Santiago Guzmán Villanueva

Amplía la aplicación del Taller 2 (Shiny + SQLite; categoría Salud visual y lentes de contacto; comercios Locatel, Farmatodo y Droguerías Colsubsidio) con un **buscador**, el **emparejamiento automático** de productos entre comercios y la **agrupación de la categoría por temas**, construidos a partir del texto de los anuncios. Se conservan el dashboard, la canasta y la actualización del Taller 2.

**Aplicación publicada:** <https://j1mh8v-daniel0santiago-guzman0villanueva.shinyapps.io/comparador-salud-visual-t4/>

## Archivos

| Archivo | Contenido |
|---|---|
| `app.R` | Interfaz y servidor (pestañas nuevas: Buscar, Equivalentes, Temas; canasta ampliada) |
| `db.R` | Todas las consultas SQL, parametrizadas (nuevas al final, sección «Taller 4») |
| `texto.R` | Módulo de texto: normalización, atributos, corrección, TF-IDF, BM25, n-gramas, ranking, emparejamiento, métricas |
| `precalcular_texto.R` | Reconstruye con un comando todos los objetos de texto |
| `scraper.R`, `validacion.R` | Recolección y validación (Talleres 1 y 2) |
| `comparador_precios.sqlite` | Base con las tablas nuevas `corpus_texto`, `atributos_texto`, `temas_texto` y `emparejamientos_auto` |
| `modelo_texto.rds` | Objetos precalculados (matrices dispersas, vocabulario, gazetteer, LSA) |
| `taller_4.qmd`, `taller_4.html` | Documento reproducible con todo el proceso |
| `referencia_atributos.csv` | Referencia de atributos revisada a mano (60 anuncios) |
| `pares_revisados.csv` | Pares de emparejamiento revisados a mano (40 pares) |
| `evaluacion_consultas.csv` | Marcas de relevancia del buscador (8 consultas × 3 estrategias × 5 resultados) |
| `preparar_revisiones.R` | Genera las plantillas de revisión (no las llena) |
| `dependencias.R` | Declara los paquetes de las pruebas y el documento para que `renv` los registre (no lo usa la app) |
| `tests/` | Pruebas del Taller 2 y `test_texto.R` (6 pruebas nuevas) |
| `renv.lock` | Versiones fijas de los paquetes |

## Cómo ejecutar

Desde la carpeta `taller_4/`:

```r
renv::restore()                                   # instala las versiones de renv.lock
source("precalcular_texto.R"); precalcular()      # reconstruye los objetos de texto (~5 s)
testthat::test_dir("tests")                       # pruebas
shiny::runApp()                                   # aplicación
```

o desde una terminal: `Rscript precalcular_texto.R`.

La aplicación no reconstruye nada en cada búsqueda: lee `modelo_texto.rds` al iniciar y lo vuelve a leer si el archivo cambia. El botón **Actualizar precios** del Taller 2, después de recolectar, ejecuta `precalcular()` en segundo plano para que los anuncios nuevos entren al buscador, al emparejamiento y a los temas. Las revisiones manuales de pares se conservan.

Para el documento: abrir `taller_4.qmd` en RStudio y presionar **Render** (requiere Quarto, `knitr` y `rmarkdown`).

## Hallazgos

1. **El emparejamiento automático agrega 87 productos comparables en al menos dos comercios, pero ninguno nuevo en los tres.** Con el umbral de 0,30 tiene precisión 0,94 y exhaustividad 0,77 frente a los pares que comparten código de barras (`pestaña Equivalentes`). Las presentaciones que están en los tres comercios ya eran los 10 comparables manuales. Locatel tiene pocos anuncios en la categoría (63), así que la canasta ampliada casi nunca se completa en los tres comercios.

2. **En los productos emparejados, Droguerías Colsubsidio es el comercio más barato en 64 de 85, y Farmatodo no es el más barato en ninguno.** Entre Farmatodo y Locatel, 19 de 20 productos tienen exactamente el mismo precio. La diferencia mediana entre el precio más alto y el más bajo es 5,5 %, con un máximo de 25 % (ejecución del 15 de noviembre; `pestaña Canasta` con productos emparejados y `pestaña Equivalentes`).

3. **El buscador falla en la consulta más general de una subcategoría, "lentes de contacto".** Farmatodo publica 52 anuncios cuyo nombre es solo "Lentes de Contacto", sin marca, modelo ni graduación, y las tres estrategias los ponen en los primeros puestos porque son documentos cortísimos que coinciden exactamente con la consulta. En consultas con marca y graduación ("acuvue -3.50"), BM25 y la estrategia híbrida sí encuentran el producto, y la híbrida pone la graduación exacta en el primer lugar (`pestaña Buscar`, tabla «Comparar estrategias»).

4. **Los comercios organizan la categoría de forma distinta y los temas del texto siguen la marca, no la subcategoría.** Locatel ubica las soluciones para lentes de contacto en «Medicamentos OTC / órganos sensoriales», mientras que Farmatodo y Colsubsidio tienen una sección propia. Los 14 temas que se encuentran en el texto separan las gafas de lectura por marca (Foster Grant, Magnivision, Zoom To Go, Euro Vision…), una división que ningún comercio usa en su menú (`pestaña Temas`).

## Uso de inteligencia artificial

Usé Claude (Anthropic) como asistente para escribir el código de `texto.R`, `precalcular_texto.R` y la integración en `app.R` y `db.R`, y para redactar el documento y este README. Las revisiones manuales (la referencia de atributos, los pares revisados, el criterio de relevancia y las marcas de relevancia) y los nombres de los temas son míos. También revisé y ejecuté todos los resultados.
