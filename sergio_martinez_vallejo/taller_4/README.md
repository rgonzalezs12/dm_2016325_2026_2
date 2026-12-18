# Taller 4 — Minería de Datos (2016325)

**Autor:** Sergio Martínez Vallejo 
**Categoría:** Papel higiénico, pañuelos, servilletas, toallas de cocina, vasos, platos y cubiertos desechables.  
**Comercios:** D1, Carulla y Olímpica.

Aplicación que amplía el comparador de precios del Taller 2 con:

1. **Buscador** en lenguaje natural (TF-IDF de palabras 1–2 gramas vs. TF-IDF de n-gramas de caracteres 3, con corrección Levenshtein y precio por unidad de contenido).
2. **Emparejamiento automático** de productos entre comercios (scoring texto + atributos extraídos).
3. **Agrupación por temas** (LSA + K-means, k=3).

## Enlace a la aplicación publicada

- **App (shinyapps.io):** <https://kw1lyb-sergio-martinez.shinyapps.io/taller_4/>

## Estructura del proyecto

taller_4/
├── app.R
├── db.R
├── scraper.R
├── texto.R
├── busqueda.R
├── busqueda_app.R
├── reconstruir_objetos.R
├── comparador_precios.sqlite
├── objetos_busqueda.rds
├── objetos_temas.rds
├── taller_4.Rmd
├── taller_4.html
├── evaluacion_consultas.csv
├── revision_manual_pares.csv
├── evaluacion_atributos_ref_final.csv
├── tests/
│ ├── testthat.R
│ └── testthat/test-taller4.R
├── raw/
├── renv.lock
└── README.md



## Instrucciones

### 1. Reconstruir todos los objetos precalculados (un solo comando)

Desde la carpeta del proyecto:

```r
source("reconstruir_objetos.R")
```

### 2. Ejecutar la aplicación

```r
shiny::runApp("app.R")
```

### 3. Correr las pruebas

```r
# Solo las pruebas nuevas del Taller 4
testthat::test_file("tests/testthat/test-taller4.R", reporter = "summary")

# Todas las pruebas (Taller 2 + Taller 4)
testthat::test_dir("tests/testthat", reporter = "summary")
```

### 4. Hallazgos (Se pueden evidenciar en la app)

- Buscador: la estrategia de n-gramas de caracteres obtiene P@5 = 0.725 frente a 0.700 de TF-IDF de palabras; 
ambas con MRR@5 = 0.75. La abreviatura ph no se expande (ph familia x4 falla en ambas) y consultas fuera de categoría
(champu anticaspa 400) devuelven 0 relevantes.

- Emparejamiento: precisión real sobre 30 pares revisados a mano = 0.40 (12/30). A umbral 0.55 se obtienen 40 grupos
en ≥2 comercios y 0 en los 3 comercios; a 0.45 aparece 1 componente transitivo de 98 anuncios (línea FAMILIA),
no un producto único. Causa principal: marcas comerciales distintas entre comercios para el mismo producto 
(RENDY vs SUAVE/FAMILIA), ~50% de n_unidades NA y D1 con solo 30 anuncios.

- Temas: con k=3 se obtienen Toallas y servilletas (430), Desechables de fiesta (924) y Papel higiénico y rollos (367).
Los comercios clasifican distinto: Carulla ubica platos/vasos en /Fiesta/Desechables/, 
Olímpica en /Supermercado/Aseo del Hogar/Desechables/ y D1 en /Hogar/Aseo y limpieza/Pilas bombillos y desechables/.

- Calidad de atributos: exactitud de extracción 93.3% marca, 100% contenido/unidad/n_unidades, 83.3% variante;
errores típicos: Onzas sin normalizar, dimensiones 15x28 Cm confundidas con contenido y marcas compuestas truncadas.


### Reproducibilidad

- Todos los objetos se reconstruyen con source("reconstruir_objetos.R").

- Las dependencias están fijadas en renv.lock.


