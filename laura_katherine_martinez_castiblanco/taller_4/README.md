# Taller 4 · Comparador de precios con texto (buscador, emparejamiento y temas)

| | |
|---|---|
| **Asignatura** | Minería de Datos (2016325) · Universidad Nacional de Colombia |
| **Estudiante** | Laura Katherine Martínez Castiblanco |
| **Lenguaje** | R |
| **Base** | Taller 2: categoría de bebidas no alcohólicas; Éxito, Carulla, Supermercado Comunal y PriceSmart |
| **Aplicación publicada** | <https://c2d31m-laura-mart0nez.shinyapps.io/comparador-precios-bebidas-t4/> |

Se conserva la aplicación del Taller 2 y se agregan tres funciones construidas con el **texto** de los anuncios (clases 22 y 23): un **buscador** en lenguaje natural, un **emparejamiento automático** de productos entre comercios y una **agrupación por temas**.

## Entregables

Informe reproducible (`taller_4.qmd` y `taller_4.html`), aplicación publicada, tablas y objetos precalculados, `evaluacion_consultas.csv`, `revision_pares.csv`, `revision_atributos.csv`, pruebas y dependencias fijas (`renv.lock`).

## 1. Cómo reproducir

```r
renv::restore()                          # versiones fijadas en renv.lock
```

**Desde el código** (la base `comparador_precios.sqlite` ya trae los anuncios; no se vuelve a hacer scraping):

```bash
Rscript construir_objetos.R              # un solo comando: reconstruye todas las tablas y objetos
Rscript evaluar_buscador.R               # 1.ª vez: genera evaluacion_consultas.csv; con relevante marcado: calcula P@5 y MRR@5
Rscript -e "testthat::test_dir('tests')"
quarto render taller_4.qmd              # informe: lee los objetos, no los reconstruye
```

En Windows (`cmd`) las comillas externas deben ser dobles. Desde la consola de R basta `testthat::test_dir("tests")`.

**Desde la aplicación:**

```r
shiny::runApp()                          # desde la carpeta taller_4/
```

La app solo **lee** las tablas y los objetos de `objetos/`; no reconstruye vocabulario ni matrices en cada búsqueda. Cuando la base reciba anuncios nuevos (botón *Actualizar*), se vuelve a ejecutar `construir_objetos.R`.

**Revisiones manuales** (no se sobrescriben; para regenerarlas, borre el archivo):

| Archivo | Qué se marca |
|---|---|
| `revision_atributos.csv` | `marca_ok`, `contenido_ok`, `unidades_ok`, `variante_ok` (1 correcto, 0 error) |
| `revision_pares.csv` | `correcto` (1/0) por par; al reconstruir, define el estado: validada o rechazada |
| `evaluacion_consultas.csv` | `relevante` (1/0) para los 5 primeros resultados |

## 2. Estructura

```text
taller_4/
├── app.R, db.R, validacion.R, actualizacion.R, scraper.R, config.R   Taller 2 (se conservan)
├── texto.R                  Normalización, atributos, corrección, índices, ranking y emparejamiento
├── construir_objetos.R      Construye tablas y objetos con un solo comando
├── emparejamiento.R         Emparejamiento, evaluación y muestra de revisión (lo llama construir_objetos.R)
├── db_texto.R               Consultas SQL de las pestañas nuevas
├── modulos/                 mod_buscador.R, mod_equivalentes.R, mod_temas.R (se suman a los del Taller 2)
├── temas.R                  Temas: LSA (irlba) + K-means, K por silueta
├── taller_4.qmd / .html     Informe reproducible
├── evaluar_buscador.R       Evaluación del buscador; consultas.csv define las 8 consultas
├── objetos/                 indice.rds, efecto_vocabulario.csv, curva_emparejamiento.csv, falsos_negativos.csv
├── tests/                   Pruebas del Taller 2 y test_texto.R
└── comparador_precios.sqlite   Con tablas nuevas: corpus_anuncios, atributos_texto,
                                referencia_emparejamiento, emparejamientos_auto
```

## 3. Decisiones de diseño

**Corpus.** Un documento por anuncio (último precio observado), 1.164 anuncios: Éxito 510, Carulla 474, Comunal 110, PriceSmart 70. Se excluyen 7 anuncios que no son bebidas (cosméticos y un lácteo), identificados por la sección del sitio en la copia cruda. El texto original no se modifica: las versiones procesadas viven en tablas propias.

**Fuga de la respuesta.** Los textos traían códigos ("Referencia: …") que se eliminan antes de vectorizar. El EAN real y el comparable manual están en `referencia_emparejamiento` y **solo evalúan** el método. El comercio sale del prefijo de `id_anuncio`; la URL no es entrada.

**Normalización.** Se unifican medidas (`1,5 L` → `1500ml`, `x6und` → `6un`) y se conservan palabras que cambian el producto (sin, con, para). Tras quitar stopwords y aplicar stemming (Snowball en español), el vocabulario pasa de 1.421 a 743 términos (`objetos/efecto_vocabulario.csv`).

**Atributos.** Expresiones regulares, un diccionario de marcas construido del corpus (en Éxito y Carulla la marca va en mayúsculas dentro del nombre) y Levenshtein con umbral 0,85 para unificar variantes de escritura. El contenido es el **total** del paquete; un "(N ml)" final se toma como total salvo que implique envases menores de 100 mL.

**Buscador.** Representación dispersa (`Matrix`), índices precalculados en `objetos/indice.rds`.
- *Estrategia A:* BM25 sobre palabras (k1 = 1,2; b = 0,75). El IDF es suavizado, `log(1 + (N − df + 0,5)/(df + 0,5))`, no `log(N/df)`.
- *Estrategia B (híbrida):* TF-IDF de n-gramas de caracteres (3 y 4) con coseno, más sinónimos y coincidencia de marca y contenido.
- *Corrección de la consulta:* distancia de edición contra el vocabulario; no corrige números, palabras de menos de 4 letras, palabras del corpus ni marcas, y admite 1 edición hasta 7 letras.
- Umbral de relevancia del coseno: 0,15. Se subió desde 0,08 tras ver que la consulta fuera de la categoría ("champú anticaspa") devolvía resultados. Con el ajuste devuelve 0.

**Emparejamiento.** Coseno de n-gramas del nombre + reglas sobre atributos (misma marca, mismo contenido y unidades, variante compatible). Cada anuncio propone su mejor candidato en cada otro comercio. Las variantes que difieren solo en gas o "surtido" se consideran compatibles porque los sitios los omiten. Umbral 0,45, elegido por la curva de precisión, recall y F1.

## 4. Resultados (corrida final)

**Referencia del emparejamiento:** 558 pares positivos (mismo EAN o mismo producto comparable); 420 EAN están en 2 o más comercios. PriceSmart no publica EAN y no es evaluable. Mejor F1 global: coseno con reglas, precisión 0,92, recall 0,93, F1 0,92 (umbral 0,50). Se usa 0,45 porque la muestra de revisión manual se generó con ese valor y la diferencia de F1 es menor a 0,01.

| Pareja (umbral 0,45) | Referencia | Método | Precisión | Recall | F1 |
|---|---:|---|---:|---:|---:|
| Carulla – Éxito | 412 | coseno + reglas | 0,94 | 0,99 | 0,96 |
| Éxito – Comunal | 73 | coseno + reglas | 0,84 | 0,81 | 0,83 |
| Carulla – Comunal | 73 | coseno + reglas | 0,85 | 0,78 | 0,81 |
| Éxito – Comunal | 73 | Jaccard sin reglas | 0,84 | 0,29 | 0,43 |

Éxito y Carulla comparten catálogo y casi los mismos nombres, por lo que el F1 global está inflado; la pareja difícil es Comunal. Quedan 36 falsos negativos, la mayoría por variantes que un comercio no publica (p. ej. "zero"). **Productos nuevos disponibles:** 346 en 2 comercios y 26 en 3, con pares validados a mano que alimentan la canasta (marca «auto»).

**Buscador** (8 consultas, 5 primeros resultados revisados a mano; 2 a 94 ms por consulta):

| Estrategia | Precision@5 | MRR@5 | nDCG@5 | Precision@5 sin la consulta fuera de categoría | MRR@5 sin ella | nDCG@5 sin ella |
|---|---:|---:|---:|---:|---:|---:|
| BM25 | 0,675 | 0,812 | 0,838 | 0,771 | 0,929 | 0,958 |
| Híbrida | 0,750 | 0,781 | 0,794 | 0,857 | 0,893 | 0,908 |

La consulta fuera de categoría ("champú anticaspa") no devuelve resultados, que es la respuesta correcta, pero la fórmula de las métricas le asigna 0; por eso se reporta también sin ella. La consulta más difícil fue "coca cola sin azucar 1.5 l".

**Pruebas:** todas pasan (Taller 2 y Taller 4).

### Temas de la categoría

LSA (SVD truncada de 30 dimensiones con `irlba`) y K-means (25 inicios) sobre el **nombre** del anuncio, sin marcas, envases ni palabras de relleno, para que los grupos describan el tipo de producto. 1.132 de 1.164 anuncios tienen texto útil. La silueta crece con K (0,22 en K=4; 0,39 en K=12) sin un máximo claro, por lo que se fijó **K = 7** (silueta 0,32) por interpretabilidad.

| Tema | Anuncios | Términos principales |
|---|---:|---|
| Aguas, tónicas y mezcladores | 244 | agua, gas, mineral, tónica, saborizada |
| Sodas artesanales y sabores especiales | 62 | soda, hierbabuena, sandía, frambuesa |
| Bebidas energizantes | 103 | energizante, ultra, blue, focus |
| Jugos y bebidas de frutas | 134 | jugo, arándano, tomate, mora |
| Tés líquidos y néctares | 124 | té, néctar, negro, durazno |
| Bebidas hidratantes y maltas | 227 | hidratante, malta, electrolitos |
| Gaseosas clásicas y de sabores | 238 | gaseosa, coca, original, cero |

**Frente a las categorías de los comercios** (`objetos/tabla_cruzada_temas.csv`): coinciden "Té líquido" de Carulla (29 de 29 en el tema de tés) y "Gaseosas y sodas" (la mayoría en gaseosas). Difieren: "Hidratantes y energizantes" de ambos comercios mezcla dos temas (energizantes e hidratantes); las "Bases para coctel" y "Cocteles" quedan con las aguas y tónicas; Carulla ubica jugos dentro de "Frutas" (24 anuncios); y las sodas se separan de las gaseosas, que los comercios agrupan. PriceSmart solo tiene la categoría "Bebidas", y los temas reparten sus anuncios en los siete grupos.

### Evaluación de atributos y del emparejamiento (revisión manual)

Atributos: 138 anuncios (todos los comparables y 30 al azar). Exactitud: **marca 96,4 %, contenido 100 %, unidades 100 %, variante 87,7 %**. Los errores de variante (17) vienen de sabores y colores ausentes del diccionario (kiwi, banano, albahaca, lila, rosa, açaí, frambuesa) y de palabras pegadas por el sitio ("fresakiwi"). Los de marca: "HIT naranja" tomó el sabor como marca, y "Colombiana" es línea de Postobón.

Emparejamiento: se revisaron 120 pares (los de mayor puntaje, los cercanos al umbral, los que no coincidían con el EAN y algunos al azar); **precisión estimada 93,3 %** (112 correctos). Los 8 errores son 5 casos, algunos repetidos porque Éxito y Carulla comparten nombres: variantes que el diccionario no distingue (Ocean Spray arándano-frambuesa frente a arándano; Vive100% original frente a açaí; Fevertree mediterránea frente a Premium Indian), un agua Brisa "con gas" emparejada con una sin dato de gas (efecto de tolerar la omisión de gas) y un agua de coco frente a una bebida de coco. Se dejó la lógica congelada tras la revisión para que el informe describa exactamente lo evaluado; ampliar el diccionario de sabores es la mejora más rentable.

### Análisis de errores del buscador

- **"bebida energetica" (BM25):** devolvió bebidas hidratantes que dicen "energética para deportistas" y no energizantes: BM25 solo ve palabras exactas. La estrategia híbrida, con el diccionario de sinónimos, acertó 5 de 5.
- **"agua 600 ml":** ambas estrategias subieron aguas saborizadas (H2OH limonata, Brisa maracuyá) que el criterio no considera relevantes; la híbrida además repite el mismo producto de Éxito y Carulla.
- **"refresco sin azucar para niños":** BM25 puso en primer lugar un energizante sin azúcar, porque "para niños" no aparece en ningún anuncio.
- **"coca cola sin azucar 1.5 l" (la más difícil):** la híbrida puso primero *Gaseosa Coca Cola original 1,5 L*. Casi todos sus n-gramas coinciden con la consulta ("coca cola", "1500ml") y la negación "sin azúcar" pesa poco; además el puntaje por atributos usa marca y contenido pero no la variante. BM25 acertó el primero, pero llenó el resto con aguas de coco "sin azúcar". Mejora no implementada: incluir la variante en el puntaje híbrido.

## 5. Limitaciones

- La referencia combina EAN y comparables hechos con reglas; se revisó la discrepancia entre ambas.
- Comunal no publica la subcategoría en 60 de sus 110 anuncios, y PriceSmart solo llega a "Bebidas".
- Sin descripción en Éxito y Carulla, se trabaja con textos muy cortos (el nombre).
- Los precios corresponden al momento de la captura y no incluyen envío ni condiciones de las promociones.

## 6. Declaración de uso de inteligencia artificial

Se usó **Claude (Anthropic)** para estructurar el trabajo y escribir borradores de `texto.R`, `construir_objetos.R`, `emparejamiento.R`, `evaluar_buscador.R` y las pruebas. Se verificó ejecutando el código sobre la base real, con las pruebas automáticas y con revisión manual de atributos, pares y resultados del buscador. Soy responsable de todo el código entregado.