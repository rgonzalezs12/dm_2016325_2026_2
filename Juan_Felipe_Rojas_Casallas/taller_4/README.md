# Taller 4 - Buscador, emparejamiento y temas en el comparador de precios

Es la app del taller 2 (precios de repelentes e insecticidas en Exito, Jumbo y La Rebaja Virtual) con tres cosas nuevas hechas con mineria de texto:

- **Buscador** en lenguaje natural (TF-IDF + coseno, BM25 y 3-gramas de caracteres), con corrector de la consulta, ultimo precio y precio por unidad.
- **Emparejamiento automatico** del mismo producto entre tiendas usando solo el texto (sin EAN, SKU, INVIMA ni la tabla de comparables).
- **Temas** de la categoria con NMF, comparados con las subcategorias de las tiendas.

Todo lo del taller 2 sigue (resumen, comparacion, cambios de precio, canasta y boton de actualizar).

**Link de la app**: https://juanfeliperojas.shinyapps.io/comparador-precios-t4/

El informe es `taller_4.Rmd` (y `taller_4.html` ya renderizado).

## Paquetes

```r
install.packages(c("shiny", "bslib", "highcharter", "DT", "dplyr",
                   "httr2", "jsonlite", "stringr", "stringi", "purrr", "readr",
                   "DBI", "RSQLite", "pointblank", "promises", "future", "testthat",
                   "Matrix", "irlba", "cluster", "ggplot2", "tidyr", "knitr", "rmarkdown"))
```

Las versiones estan en `renv.lock`. No se usa ninguna API paga ni ninguna clave.

## Reconstruir todo (un comando)

Desde la carpeta `taller_4/`:

```
Rscript construir_objetos.R
```

Arma el corpus, extrae los atributos, construye los indices del buscador, hace el emparejamiento, asigna los temas, escribe las tablas nuevas en `comparador_precios.sqlite` y guarda `objetos/indice.rds`. Tarda alrededor de un minuto (casi todo es leer los EAN de `raw/`, que solo se usan para evaluar).

Para volver a ajustar el modelo de temas (si no, se usa el de `objetos/modelo_temas.rds`):

```
Rscript construir_objetos.R --temas
```

## Correr la app

Abrir R en la carpeta `taller_4/` y:

```r
shiny::runApp()
```

Si no existe `objetos/indice.rds` la app lo crea al arrancar. El boton "Actualizar precios" corre el scraper como en el taller 2 y al final reconstruye el indice, los pares y la asignacion de temas.

## Tests

Desde la carpeta `taller_4/`:

```r
testthat::test_dir("tests")
```

`tests/test_funciones.R` son las del taller 2 y `tests/test_texto.R` las nuevas (normalizacion, pack x 3 de 200 g, corrector, ranking en un corpus pequeno, reglas de emparejamiento). Pasan las 63 verificaciones.

## Archivos

- `app.R` - la app Shiny (pestanas nuevas: Buscador y Temas; canasta con productos emparejados)
- `texto.R` - todo el procesamiento de texto: normalizacion, atributos, corrector, indices, ranking, emparejamiento y NMF
- `construir_objetos.R` - reconstruye las tablas y objetos con un comando
- `db.R` - consultas SQL (la app no tiene SQL directo)
- `scraper.R`, `validacion.R` - del taller 2
- `comparador_precios.sqlite` - base con las tablas nuevas (`textos_proc`, `atributos_texto`, `emparejamientos_auto`, `grupos_emparejados`, `temas_anuncio`, `referencia_ean`)
- `objetos/` - `indice.rds` (lo que carga la app) y `modelo_temas.rds`
- `evaluacion_consultas.csv` - marcas de relevancia del buscador (consulta, estrategia, posicion, id del anuncio, relevante)
- `revision/criterio_relevancia.md` - criterio y consultas, escritos antes de ver resultados
- `revision/pares_revisados.csv` - los pares propuestos revisados a mano (correcto 1/0)
- `revision/referencia_atributos.csv` - referencia de atributos revisada a mano (58 anuncios)
- `revision/nombres_temas.csv` - nombres de los temas
- `diccionario_datos.md` - diccionario de datos con las tablas nuevas
- `taller_4.Rmd` / `taller_4.html` - informe
- `tests/`, `renv.lock`, `raw/`

## Hallazgos

1. **BM25 fue la mejor estrategia del buscador, pero por poco.** En las 7 consultas de la categoria BM25 tiene P@5 = 0.80 y MRR@5 = 0.93, TF-IDF 0.77 y 0.93, y los 3-gramas de caracteres 0.71 y 0.90 (`evaluacion_consultas.csv`). TF-IDF y BM25 casi siempre devuelven los mismos 5 anuncios porque los titulos son cortos y de largo parecido. La de caracteres es la unica que no devuelve nada para "champu anticaspa" (las otras traen un shampoo que Exito tiene dentro de "Repelentes"), y aguanta errores de digitacion sin corrector ("repelnte ... esprai": 4 de 5 relevantes).

2. **El emparejamiento por texto encuentra muchos mas productos comunes que los 9 comparables hechos a mano.** Con coseno de 3-gramas de caracteres + reglas de marca, tamano, unidades y variante, y umbral 0.4, salen 61 pares: P = 0.80 y R = 0.57 contra 86 pares de referencia (comparables + EAN compartido). En la revision manual de los 40 pares que no estan entre los comparables, 33 eran correctos (82.5%). Despues de la revision quedan 34 productos en al menos dos tiendas y 10 en las tres. Con TF-IDF de palabras en vez de caracteres el F1 en 0.4 cae de 0.67 a 0.38, porque "x120ml" y "120 ml" ya no coinciden.

3. **Con la canasta ampliada Exito deja de ser el mas barato.** Con los 9 comparables del taller 2, Exito era la tienda mas barata ($174.415 contra $194.857 de Jumbo y $205.600 de La Rebaja). Con los 10 productos emparejados que estan validados en las tres tiendas (pestana Canasta, cantidad 1 de cada uno), Exito no completa la canasta: en el Stay Off adultos y el Bacterion Baby el anuncio de Exito que quedo emparejado esta agotado y sin precio. Entre las otras dos, Jumbo sale en $227.380 y La Rebaja en $242.800, y comprando cada producto donde es mas barato cuesta $207.695 (Jumbo es el mas barato en 5 de los 10).

4. **La Rebaja es la tienda mas dificil de emparejar y de buscar.** No tiene descripcion en ninguno de sus 29 anuncios, y el titulo tiene unas 7 palabras y casi nunca el tamano (esta en `presentacion`). Solo 16 de los 34 grupos incluyen a La Rebaja, contra 33 que incluyen a Exito.

5. **Las subcategorias de las tiendas mezclan cosas que los temas separan.** Exito tiene unos 30 cosmeticos (serums, cremas faciales, un shampoo) dentro de "Repelentes", y NMF los junta con las cremas y los spray. Los temas tambien separan productos para ninos y repuestos/pastillas, que en las tiendas estan repartidos entre "repelentes" e "insecticidas" (pestana Temas, tabla cruzada).
