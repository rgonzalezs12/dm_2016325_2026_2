# Taller 4 — Comparador de Precios y Buscador (Cuidado y decoración de uñas)

Aplicación Shiny (R) que amplía el **Taller 2** con búsqueda textual basada en representaciones numéricas precalculadas (TF-IDF, BM25 y n-gramas de caracteres), emparejamiento automático de productos entre comercios (**Éxito**, **Jumbo** y **Olímpica**) y agrupación por temas (**LSA + k-means**).

- **Aplicación publicada:** `https://u05knv-maria0camila-herrera0cortes.shinyapps.io/parcial_02/` 
- **Informe reproducible:** `taller_4.qmd` / `taller_4.html`

## Estructura principal

- `app.R`: aplicación principal (conserva todas las pestañas y lógica del Taller 2 + pestaña **Buscador**).
- `mod_buscador.R`: módulo Shiny del buscador, tabla de equivalentes, acceso a la canasta de productos validados en los 3 comercios y gráfico de temas en `highcharter`.
- `db.R`: capa de acceso a datos (todo el SQL de la aplicación).
- `texto.R`: normalización, extracción de atributos, índice disperso, corrección de consulta, ranking, emparejamiento y temas.
- `esquema_taller4.R`: creación idempotente de las tablas `atributos_texto` y `emparejamientos_auto`.
- `precalcular_taller4.R`: script de un solo comando para reconstruir `objetos_t4/indice.rds`, `objetos_t4/temas.rds` y tablas derivadas.
- `tests/`: pruebas unitarias (`testthat`).

## Cómo reconstruir los objetos precalculados

Desde la carpeta `taller_4/`:

```bash
Rscript precalcular_taller4.R
```

Esto genera `objetos_t4/indice.rds` y `objetos_t4/temas.rds` (con `K_TEMAS = 12`) y actualiza las tablas `atributos_texto` y `emparejamientos_auto` en `comparador_precios.sqlite`.

## Cómo ejecutar la aplicación y las pruebas

Desde la consola de R en `taller_4/`:

```r
# Ejecutar todas las pruebas unitarias
testthat::test_dir("tests")

# Ejecutar la aplicación localmente
shiny::runApp()
```

Para renderizar el informe reproducible:

```bash
quarto render taller_4.qmd
```

## Hallazgos principales

1. **Desempeño del buscador (evaluación sobre consultas reales):** tanto **BM25** como **TF-IDF (palabras + coseno)** alcanzaron `Precision@5 = 1.00` y `MRR@5 = 1.00` en las consultas evaluadas que devolvieron resultados, incluyendo errores de digitación (*"esmlate vouge efecto gel"*), sinónimos (*"quitaesmalte"*, *"pintauñas vogue"*) y consultas con presentación (*"removedor 55 ml"*). La estrategia de **n-gramas de caracteres (3–4)** obtuvo `Precision@5 = 0.94` y `MRR@5 = 1.00`, al devolver coincidencias parciales irrelevantes en la consulta fuera de categoría (*"shampoo anticaspa"*).
2. **Emparejamiento automático entre comercios:** sin usar EAN, SKU ni `producto_id` como entrada, el umbral `0.35` alcanzó precisión `1.000` frente a los comparables de referencia (15/30) y `0.788` frente a pares con el mismo EAN (F1 = `0.468`), identificando **21 productos en los 3 comercios** (16 nuevos respecto a los comparables manuales) y **286 productos en al menos 2 comercios**.
3. **Estructura temática del catálogo:** el modelo LSA + k-means alcanzó su mayor silueta en **K = 12** (`0.2911`), separando con claridad familias funcionales y marcas líderes (p. ej. Masglo Gel Evolution, Vogue efecto gel, esmaltes secado rápido, kits/accesorios de manicure, semipermanentes/removedores y decoración/nail art), verificables en el gráfico interactivo de la pestaña **Buscador**.