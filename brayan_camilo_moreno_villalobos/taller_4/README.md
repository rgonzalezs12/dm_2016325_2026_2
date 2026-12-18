# Taller 4 · Comparador de Precios con Minería de Texto y Recuperación de Información (Categoría Mascotas)

Aplicación web en **R Shiny** e informe reproducible en **Quarto** que amplían el comparador de precios de supermercados en Colombia (**Éxito**, **Jumbo** y **Olímpica**) sobre la categoría **Mascotas** (`2.342` anuncios válidos) con procesamiento de lenguaje natural, búsqueda vectorial dispersa, emparejamiento automático entre comercios sin identificadores y agrupación temática no supervisada (Clases 22 y 23 · Minería de Datos `2016325`).

## Enlace de la Aplicación Publicada

- 

  ## **Aplicación en vivo (`shinyapps.io`):** <https://16h44d-bcmorenov.shinyapps.io/taller_4/>

## Instrucciones de Reproducción, Ejecución y Pruebas

Todos los comandos se ejecutan desde la subcarpeta `taller_4/`:

### 1. Restaurar dependencias fijadas (`renv.lock`)

``` r
renv::restore()
```

### 2. Reconstruir todos los objetos precalculados y tablas NLP con un solo comando

Regenera desde `comparador_precios.sqlite` las tablas `atributos_texto`, `temas_anuncios` y `emparejamientos_auto` (preservando las validaciones manuales de `pares_revisados_manual.csv`) junto con `modelo_corrector.rds`, `indice_buscador.rds`, `modelo_temas.rds` y `resumen_evaluacion_f5.rds`:

``` bash
Rscript reconstruir_objetos.R
```

### 3. Ejecutar la aplicación Shiny localmente

``` bash
Rscript -e "shiny::runApp('.', launch.browser = TRUE)"
```

### 4. Ejecutar la suite de pruebas automáticas (`testthat`)

Incluye las 12 pruebas originales del Taller 2 (`test_comparador.R`) y 61 expectativas nuevas sobre datos sintéticos pequeños (`test_texto_fase1.R`, `test_texto_fases2_3.R` y `test_texto_fases4_5.R`):

``` bash
Rscript -e "testthat::test_dir('tests', stop_on_failure = TRUE)"
```

### 5. Renderizar el documento reproducible (`taller_4.qmd` → `taller_4.html`)

``` bash
quarto render taller_4.qmd
```

------------------------------------------------------------------------

## Hallazgos Verificables en la Aplicación 

1.  **Ampliación del alcance comparable y ahorro real en la canasta de 17 productos validados:** Sin utilizar EAN, SKU ni llaves manuales previas, el emparejador híbrido (`TF-IDF + Jaccard + compatibilidad estricta de atributos`, umbral óptimo `0,45` con `F1 = 0,9877` sobre la referencia auditada y `92,86 %` de precisión manual en el estrato de puntaje alto) identificó **453 pares inter-comercio** que agrupan **211 productos en al menos 2 supermercados**, de los cuales **181 son productos nuevos** fuera de `v_comparables` (**29 nuevos presentes simultáneamente en los 3 comercios** y **152 en 2 comercios**). Al cargar en la pestaña **Canasta** los **17 productos con emparejamientos `validada` en los 3 comercios** (`VAL3C_01` a `VAL3C_17`), **Jumbo** resulta el supermercado único más económico con **\$463.686 COP** (menor precio en 12 de los 17 productos), seguido de **Éxito** (**\$546.197 COP**, `+\$82.511`) y **Olímpica** (**\$667.024 COP**, `+\$203.338`). Comprar cada producto donde es más barato (**Canasta Óptima Fragmentada: \$458.454 COP**) genera un ahorro adicional de **\$5.232** frente a Jumbo y de **\$208.570 (31,27 %)** frente a Olímpica.

2.  **Superioridad del buscador híbrido con atributos y vulnerabilidad ante brechas bilingües o consultas fuera de dominio:** En la evaluación manual sobre 8 escenarios (`120` resultados revisados en `evaluacion_consultas.csv`), la estrategia **`hibrido_bm25_atributos`** supera consistentemente a `bm25` y `tfidf_coseno`, alcanzando dentro de la categoría **`Precision@5 = 0,4286`** y **`MRR@5 = 0,8571`** (frente a `0,3143` / `0,7857` en BM25 y `0,2571` / `0,5476` en TF-IDF coseno). La ventaja es decisiva cuando el consumidor especifica presentación y especie (p. ej., en `comida humeda gato 85 g`, el método híbrido logra `P@5 = 1,00` con 5 sobres felinos de 85 g y señala la opción de menor `COP/g`, mientras TF-IDF obtiene `0,00` al mezclar cajas para perro y latas de 400 g). Por el contrario, el buscador falla en **consultas bilingües como `comida perro sin granos` (`P@5 = 0,00`)**: el catálogo etiqueta estas dietas en inglés (*"Grain Free"*), por lo que `"granos"` no existe en el vocabulario, el corrector la sustituye por `"gatos"` y el modificador `"sin"` (de alto IDF) arrastra *Bandeja Sanitaria Sin Borde* y *DON KAT sin colorantes*; asimismo, en consultas ajenas al dominio (`detergente liquido ropa aroma lavanda`) recupera arenas con aroma lavanda por coincidencia léxica parcial.

3.  **Rescate de 552 anuncios huérfanos y especialización asimétrica del surtido entre cadenas:** La auditoría de los archivos `.html.gz` confirmó que ningún comercio entrega subcategorías nativas por tarjeta de producto, y las reglas iniciales del Taller 2 habían dejado **552 anuncios válidos como `Sin categoria`** (el **45,2 % del catálogo de Olímpica** [`341/754`]) además de dividir `Alimento Humedo` (`175`) y `Alimento Húmedo` (`125`) por falta de normalización de tildes. El modelo no supervisado **LSA (18 dims) + K-means esférico (**$k = 10$, silueta coseno `0,4539`) verificable en **Exploración por Temas** reconcilia los alimentos húmedos en **`T07` (mediana \$4.516 COP)** y **`T05` (\$13.840 COP)**, y descubre una marcada segmentación comercial: **Éxito (`216`) y Jumbo (`195`)** concentran el surtido de accesorios de hogar, comederos, juguetes e higiene (**`T01`**, mediana **\$36.900**) y snacks (**`T06`**, mediana **\$11.900**), mientras que **Olímpica (`202` de `273` anuncios, `74,0 %`)** domina **`T02 · Dietas Especializadas y Razas Pequeñas`** (mediana **\$185.900 COP**, rescatando `143` fórmulas clínicas *Royal Canin*, *Virbac HPM* y *Nupec* comercializadas vía marketplace).

------------------------------------------------------------------------

## Estructura de `taller_4/`

- `ui.R`, `server.R`, `db.R`, `scraper.R`, `validacion.R`: aplicación Shiny ampliada con paleta fija por comercio, `bindCache()`, filtros completos, buscador NL, comparador de equivalentes, explorador temático `plotly` y canasta ampliada.
- `texto.R`: módulo único de normalización, extracción de atributos + *gazetteer* Levenshtein, corrector ortográfico, matrices dispersas `dgCMatrix`, ranking (`tfidf_coseno`, `bm25`, `hibrido_bm25_atributos`), emparejamiento automático y clustering LSA.
- `reconstruir_objetos.R`: script de reconstrucción integral en un solo comando.
- `comparador_precios.sqlite` y objetos precalculados `.rds` (`indice_buscador.rds`, `modelo_corrector.rds`, `modelo_temas.rds`, `referencia_comparables_auditada.rds`, `resumen_evaluacion_f2_f3.rds`, `resumen_evaluacion_f5.rds`).
- `taller_4.qmd` y `taller_4.html`: documento reproducible completo y su salida renderizada autocontenida.
- `validacion_atributos_manual.csv`, `pares_revisados_manual.csv` (`pares_revisados.csv`) y `evaluacion_consultas.csv`: revisiones manuales reales de evaluación.
- `tests/` y `renv.lock`: suite de pruebas automatizadas con `testthat` y archivo de versiones fijas de paquetes.
