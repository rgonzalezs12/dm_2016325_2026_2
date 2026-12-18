# Comparador de precios de confitería — Taller 4

**Curso:** Minería de Datos (2016325) — Universidad Nacional de Colombia, sede Bogotá  
**Estudiante:** Carlos Ernesto Araujo Romero  
**Lenguaje:** R 4.3.3  
**Categoría:** confitería (chocolates, chocolate de mesa, caramelos, gomitas, chicles y mentas)  
**Comercios activos:** Carulla, Jumbo y Olímpica  
**Aplicación publicada:** <https://01a1d0a7-6ccf-190d-8d9e-288697a8dfdc.share.connect.posit.cloud/>  
**Base:** `comparador_precios.sqlite`  
**Documento:** [`taller_4.html`](taller_4.html)

Este taller amplía la aplicación del Taller 2 con un buscador en lenguaje natural, un emparejamiento automático de productos entre comercios y una agrupación de la categoría por temas. Conserva el dashboard, los filtros, la canasta, la actualización de precios y las pruebas del Taller 2.

---

## 1. Qué hace la aplicación

* **Buscador.** Recibe una consulta libre, corrige errores de digitación contra el vocabulario del corpus y ordena los anuncios de los tres comercios con tres estrategias: TF-IDF de palabras (coseno), BM25 y TF-IDF de caracteres (3-5 gramas). Muestra posición, puntaje, comercio, nombre original, marca, presentación, último precio con su fecha, precio por unidad y enlace. Señala la opción más barata por unidad sin mezclar unidades.
* **Emparejamiento automático.** Para un anuncio seleccionado propone sus equivalentes en los otros comercios con el puntaje y el estado. Combina similitud textual y reglas de marca, contenido, unidad, número de unidades y variante. No usa EAN, SKU, INVIMA ni la correspondencia manual como entrada. Los grupos de tres comercios validados a mano se pueden agregar a la canasta.
* **Temas.** Agrupa los anuncios con k-means esférico sobre TF-IDF sin marca ni tamaño, muestra la composición por comercio, los términos representativos, el precio medio y una tabla cruzada con las subcategorías de los sitios.
* **Taller 2 conservado.** Dashboard con indicadores y cuatro gráficos, tabla de productos, cambios de precio entre ejecuciones, canasta, actualización en línea y reprocesamiento sin conexión.

---

## 2. Inicio rápido

### 2.1. Dependencias

```r
renv::restore()          # versiones exactas de renv.lock
```

Si prefiere instalarlas a mano:

```r
source("dependencias.R")
```

La auditoría del corpus usa `pointblank` si está instalado; es opcional y el proceso continúa sin ella. Las dependencias obligatorias de la aplicación están en `renv.lock`.

### 2.2. Ejecutar la aplicación

Desde `taller_4/`:

```r
shiny::runApp(".")
```

La base, las copias crudas y el índice de texto ya están incluidos. La aplicación abre con la última ejecución completa y funciona sin internet.

### 2.3. Reconstruir los objetos precalculados

Un solo comando:

```bash
Rscript construir_objetos.R
```

El script lee `comparador_precios.sqlite`, construye el corpus de anuncios, guarda `documentos_texto`, `atributos_texto`, `emparejamientos_auto`, `grupos_auto` y `documentos_temas`, y escribe `data/indice_texto.rds` con las matrices TF-IDF, BM25, caracteres y el gazetteer. También actualiza los estados de los pares revisados a mano en `evaluacion/pares_revisados.csv`.

Para recalcular las tablas y figuras del informe:

```bash
Rscript analisis_resultados.R
Rscript -e 'rmarkdown::render("taller_4.Rmd")'
```

Si `pandoc` no está en el `PATH`, puede usar el que trae Quarto:

```bash
RSTUDIO_PANDOC=/opt/quarto/bin/tools Rscript -e 'rmarkdown::render("taller_4.Rmd")'
```

### 2.4. Pruebas

```r
Rscript -e 'testthat::test_dir("tests")'
```

Son 22 pruebas: las 16 del Taller 2 y 6 nuevas en `tests/test-texto.R`. Usan datos pequeños de ejemplo o bases temporales, nunca la base de la entrega ni los sitios.

### 2.5. Actualizar precios

Desde la aplicación: pestaña **Actualizar** → *Actualizar precios (en línea)*. El botón **Reconstruir índice de texto** vuelve a calcular el corpus y las matrices cuando la base recibe anuncios nuevos; mientras termina, el buscador usa el índice anterior.

---

## 3. Estructura

```text
taller_4/
├── app.R                     # interfaz y servidor Shiny (sin SQL)
├── db.R                      # capa de acceso a datos (todo el SQL)
├── texto.R                   # normalización, atributos, corrección, ranking, matching y temas
├── validacion.R              # reglas de validación y auditoría pointblank
├── scraper.R                 # módulo de scraping del Taller 2
├── construir_objetos.R       # reconstruye corpus, tablas SQLite y objetos
├── analisis_resultados.R     # tablas y figuras del informe
├── comparador_precios.sqlite # base con las tablas nuevas
├── data/
│   ├── indice_texto.rds      # objetos precalculados
│   ├── resumen_construccion.rds
│   └── resultados_taller4.rds
├── evaluacion/
│   ├── evaluacion_consultas.csv
│   ├── pares_revisados.csv
│   └── referencia_atributos.csv
├── db/schema_taller4.sql     # tablas y vistas nuevas
├── tests/                    # pruebas del Taller 2 + test-texto.R
├── output/tablas/            # tablas del informe
├── output/figuras/           # figuras y capturas de la aplicación
├── taller_4.Rmd
├── taller_4.html
├── renv.lock
└── README.md
```

El Taller 1 quedó en `../taller_1/` (antes `Taller_Parcial1`).

---

## 4. Corpus

La unidad de análisis es el **anuncio** (comercio + SKU), no la observación de precio. Se toma la última observación de cada anuncio y se conservan el nombre original, la descripción original, la marca del sitio, la subcategoría, el último precio y la fecha.

* Base del Taller 2: 24.127 observaciones y 6.279 anuncios en cuatro comercios.
* Corpus final: **3.253 anuncios** de Carulla (2.346), Jumbo (509) y Olímpica (398).
* Excluidos: **3.026 anuncios de Éxito**, comercio inactivo desde el 11 de noviembre de 2026. Sus observaciones se conservan para trazabilidad.
* Campos de texto: nombre para todos; descripción cuando aporta al menos tres términos nuevos y no es la plantilla del sitio (605 anuncios). No se completa texto faltante ni se modifica el original.
* Calidad: 2.115 anuncios con HTML en nombre o descripción, 0 emojis, 515 nombres con caracteres no ASCII, 105 con palabras en inglés dentro de nombres en español y 182 nombres duplicados entre comercios.
* Longitud: mediana de 40 caracteres en el nombre y 87 en el documento procesado. Son textos cortos, dominados por el nombre.

---

## 5. Procesamiento del texto

`texto.R` contiene las funciones que usan la aplicación y el documento, sin duplicar código:

* `limpiar_html()` y `normalizar_texto()`: eliminan etiquetas y entidades, pasan a ASCII y minúsculas, conservan números y unidades y normalizan separadores decimales.
* `tokenizar()`: unigramas y bigramas después de una lista de palabras vacías revisada. No elimina "sin", "con", "bajo" ni "para", porque cambian el producto.
* `extraer_contenido()`: interpreta "12x80g", "Pack x 3 de 200 g", "500 g x 4 uds", "2 unidades de 400 g", "caja x 30 tabletas" y "x 24 und x 456 g". Convierte kg a g y litros a mL.
* `construir_gazetteer()` y `extraer_marca()`: gazetteer construido con la columna marca; unifica variantes con Levenshtein ≤ 1 solo para cadenas de 6 o más caracteres y la misma inicial, más alias manuales. El umbral evita unir marcas distintas como SOL y GOL.
* `extraer_variantes()`: sabores, formas y atributos con sinónimos; excluye los tipos de producto ("chocolate", "caramelo", "gomita").
* `corregir_consulta()`: distancia de edición contra el vocabulario; no corrige palabras válidas, marcas, números, unidades ni palabras de menos de 4 caracteres.
* `construir_tfidf()`, `construir_tfidf_caracteres()`, `construir_bm25()`, `puntuar_*()` y `buscar()`: representaciones dispersas, ranking y búsqueda.
* `emparejar_documentos()`, `evaluar_emparejamiento()` y `construir_grupos()`: emparejamiento y evaluación.
* `kmeans_esferico()`, `silueta_coseno()` y `terminos_tema()`: agrupación temática.

La extracción se evaluó contra una referencia revisada a mano de 88 anuncios (58 comparables y 30 no comparables, 10 por comercio). Resultados:

| Atributo | Exactitud | n evaluados |
|---|---:|---:|
| Marca o laboratorio | 97,7 % | 88 |
| Contenido total | 96,6 % | 88 |
| Unidad | 100 % | 88 |
| Número de unidades | 100 % | 5 |
| Variante | 90,9 % | 55 |

Errores documentados: "KISSES" en lugar de "HERSHEYS", el sufijo "NBE MP" en Cuisine & Co, el nombre mal formado "x166 4g" y dos referencias de comparables que son multipacks.

---

## 6. Buscador

Tres representaciones dispersas construidas con `Matrix`:

| Representación | Dimensión | Densidad |
|---|---:|---:|
| TF-IDF de palabras (1-2 gramas) | 12.283 | 0,14 % |
| BM25 (palabras) | 12.283 | 0,14 % |
| TF-IDF de caracteres (3-5 gramas) | 30.738 | 0,53 % |

El TF-IDF usa TF sublineal e IDF suavizado; BM25 usa `k1 = 1,2` y `b = 0,75`. Las matrices se guardan normalizadas por filas y nunca se densifican.

Evaluación con 8 consultas y revisión manual de los primeros 5 resultados por estrategia (`evaluacion/evaluacion_consultas.csv`):

| Estrategia | Precision@5 | MRR@5 |
|---|---:|---:|
| TF-IDF de palabras | 0,725 | 0,750 |
| BM25 | **0,775** | **0,875** |
| TF-IDF de caracteres | 0,575 | 0,656 |

BM25 gana porque satura la frecuencia y normaliza por longitud, lo que favorece los nombres cortos y los números de presentación. TF-IDF de palabras falla en "chocolate lindt 70% 100 g": devuelve bombones EVOK y Lindt de 300 g porque "lindt" y "70" no pesan lo suficiente. La estrategia de caracteres falla en "caramelos de menta": confunde masmelos y caramelos duros por los n-gramas de "caramelo".

Tiempo mediano de ranking sobre todo el corpus: 5,1 ms para BM25, 7,6 ms para caracteres y 8,4 ms para TF-IDF de palabras (5 repeticiones por consulta).

La aplicación muestra "Se buscó: ..." cuando corrige, conserva el texto original y responde con un mensaje claro si la consulta está vacía o no hay resultados relevantes.

---

## 7. Emparejamiento automático

Para cada anuncio se generan candidatos de otros comercios con la misma marca canónica, la misma unidad y contenido dentro del 3 %. El puntaje final es 50 % similitud textual (coseno TF-IDF de nombres + Jaccard + contención) y 50 % atributos (marca, contenido, unidades, variante). Se rechazan los pares con marca, contenido, unidad, número de unidades o variante incompatibles, y los que no tienen marca o contenido extraídos.

La referencia tiene 50 pares positivos de 22 productos comparables. La precisión contra esa referencia es una cota inferior porque solo contiene los comparables de los talleres anteriores. Se eligió el umbral **0,75** para conservar exhaustividad y se revisaron a mano 42 pares propuestos (30 fuera de la referencia): 40 validados y 2 rechazados, una precisión manual de **95,2 %**.

| Cobertura | Grupos | Validados a mano |
|---|---:|---:|
| Tres comercios | 30 | 12 |
| Dos comercios | 142 | 0 |
| Total | 172 | 12 |

Frente a los 22 productos comparables manuales, el método amplía la cobertura y deja 12 grupos validados disponibles en la canasta. Los grupos no validados quedan como propuesta y no entran a la canasta.

---

## 8. Temas

Se aplicó k-means esférico sobre TF-IDF sin marca ni tamaño. Se probaron `k = 4` a `8`; la silueta aumenta y se estabiliza en 0,066 con `k = 8`. Se eligieron **8 temas** por silueta e interpretabilidad:

1. Gomitas y masmelos (835 anuncios)
2. Chocolate de mesa y bebidas (727)
3. Chicles y mentas (279)
4. Bombones y estuches (296)
5. Chocolates surtidos y regalo (266)
6. Chocolates en barra y cacao (290)
7. Caramelos y confites (337)
8. Gomitas frutales y ácidas (223)

La tabla cruzada muestra que la subcategoría "Chocolates" de los comercios mezcla chocolate de mesa, barras, bombones y huevos de temporada; el clustering separa esos grupos. "Gomitas y masmelos" se divide en dos temas con precios medios distintos.

---

## 9. Hallazgos verificables

1. **Cobertura.** El emparejamiento pasó de 22 productos comparables manuales a 30 grupos con los tres comercios y 172 con al menos dos. La canasta ampliada permite comparar, por ejemplo, las gomitas Grissly huellitas de 40 g en Carulla, Jumbo y Olímpica; en la revisión, Olímpica tiene el precio unitario más bajo de ese grupo.
2. **Buscador.** BM25 es la mejor estrategia global (P@5 = 0,775; MRR@5 = 0,875). Ninguna estrategia resuelve bien una consulta específica con marca, porcentaje y presentación si el nombre no contiene todos los términos: "chocolate lindt 70% 100 g" devuelve EVOK y Lindt de 300 g en TF-IDF de palabras. La combinación con atributos extraídos es la mejora natural.
3. **Subcategorías.** "Chocolates" mezcla chocolate de mesa, barras, bombones y temporada. El tema "Chocolate de mesa y bebidas" concentra 714 anuncios de esa subcategoría, y "Gomitas y masmelos" se divide en dos temas con precios medios de \$12.176 y \$8.729. Es verificable en la pestaña Temas y en `output/tablas/temas_cruce.csv`.
4. **Corrección de la retroalimentación del Taller 2.** Toda la consulta SQL vive en `db.R`; la interfaz no ejecuta SQL. La validación del corpus se audita con `pointblank` cuando está instalado (`data/auditoria_documentos.csv`) y las reglas manuales siguen siendo la puerta de entrada.

---

## 10. Limitaciones

* Los precios son una fotografía del momento de la consulta; la disponibilidad cambia.
* Muchos anuncios de Carulla no tienen precio en la última ejecución (agotados). El buscador aplica el rango de precio del panel y excluye los que no tienen precio; la tabla de Productos del Taller 2 conserva el comportamiento anterior.
* Los emparejamientos son propuestas. Solo los grupos validados a mano entran a la canasta; los demás requieren revisión.
* Los textos son cortos y las descripciones pueden ser plantillas o contener texto de otro producto. El procesamiento no inventa texto ni corrige la fuente.
* La búsqueda no usa embeddings preentrenados ni modelos de lenguaje; se limita a los métodos de las clases 22 y 23.
* El despliegue puede tardar en iniciar la primera vez porque carga la base y el índice.

---

## 11. Declaración de uso de inteligencia artificial

El desarrollo contó con asistencia de modelos de lenguaje para el andamiaje del código, la redacción de consultas SQL, las pruebas y la documentación. El estudiante ejecutó, revisó y validó cada módulo, revisó a mano las consultas y los pares, y conserva el historial de Git con los cambios.
