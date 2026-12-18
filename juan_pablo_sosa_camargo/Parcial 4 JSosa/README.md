# Comparador de precios — Cuidado del bebé (Taller 4: texto, buscador y emparejamiento)

Amplía la aplicación **Shiny (R)** del Taller 2 con tres funcionalidades construidas solo con el
**texto de los anuncios** (clases 22 y 23 de Minería de Datos, 2016325):

1. **Buscador en lenguaje natural** (pestaña *Buscador*): tolera errores de digitación, entiende
   sinónimos (champú/shampoo, perfume/colonia, aco/acondicionador) y muestra precio y **precio por
   unidad de contenido** (COP/mL, COP/g, COP/unidad), señalando el más barato sin mezclar unidades.
2. **Emparejamiento automático** del mismo producto entre comercios (pestaña *Equivalentes*), con
   estado propuesta / validada / rechazada y botón para **agregar a la canasta**.
3. **Agrupación por temas** de la categoría (pestaña *Temas*), comparada con las subcategorías.

Se conservan el dashboard, los comparables, los cambios de precio, la canasta y la actualización
del Taller 2 (su README quedó en [`README_taller_2.md`](README_taller_2.md)). El informe completo
—corpus, procesamiento, evaluación de la extracción, del buscador y del emparejamiento— está en
[`taller_4.qmd`](taller_4.qmd) y su versión [`taller_4.html`](taller_4.html).

| | |
|---|---|
| Asignatura | Minería de Datos (2016325) — Taller 4 |
| Lenguaje | **R** (Shiny + bslib + highcharter + SQLite); texto con `Matrix` y `stringi` (ya estaban en `renv.lock`) |
| Categoría y comercios | Cuidado del bebé · Farmatodo, Jumbo, Éxito (la base del Taller 2, sin nuevo scraping) |

> **Enlace de la aplicación publicada:** https://connect.posit.cloud/juan-sosa-10/content/01a28527-3c60-df00-cded-1fbcc94f1dbc
---

## 1. Requisitos e instalación

R ≥ 4.4 (probado con 4.6.2). Dependencias con versiones fijas en `renv.lock` (no se agregó ningún
paquete nuevo). Para el informe, Quarto ≥ 1.4.

```r
# una vez, con el working directory en esta carpeta
install.packages("renv")      # si hace falta
renv::restore()
```

## 2. Reconstruir los objetos precalculados (un solo comando)

```bash
Rscript construir_objetos.R        # ≈ 20 s; no hace scraping
```

Lee los anuncios de `comparador_precios.sqlite` y escribe (sin tocar las tablas de los talleres
anteriores): las tablas `documentos_texto`, `atributos_texto`, `emparejamientos_auto`,
`grupos_auto`, `temas`, `temas_anuncios` (y las vistas `v_anuncios_texto`, `v_canasta_precios`), y
los archivos de `objetos/` (índice de búsqueda en matrices dispersas, temas, gazetteer). La base
y los objetos **ya vienen reconstruidos** en esta carpeta. Los estados *validada/rechazada* de los
pares se leen de `pares_revisados.csv`, de modo que la revisión manual sobrevive a cada
reconstrucción. Diccionario de las tablas nuevas: [`diccionario_datos.md`](diccionario_datos.md).

## 3. Ejecutar la aplicación

```r
shiny::runApp(".")
```

* **Buscador**: escriba lo que busca (Enter o *Buscar*); elija la estrategia (TF-IDF, BM25 o
  híbrida) y, opcionalmente, otra para verlas lado a lado; 5, 10 o 20 resultados; combine con los
  filtros del panel lateral y con uno o más temas. Si la consulta se corrigió aparece
  «se buscó: …» y un enlace para buscar el texto original. Consulta vacía o sin relevantes →
  mensaje claro.
* **Equivalentes**: elija un anuncio y vea sus equivalentes en los otros comercios (puntaje,
  estado, precio, precio unitario). Si el producto está validado en los tres comercios, *Agregar a
  la canasta*.
* **Temas**: composición por comercio, precio típico (COP o COP/mL), términos y ejemplos de cada
  tema y tabla cruzada con las subcategorías.
* **Actualizar precios** (Taller 2): al terminar el scraping se ejecuta `construir_objetos()` en la
  misma tarea en segundo plano y la app relee el índice. La revisión manual se conserva.

## 4. Pruebas

```bash
Rscript -e "testthat::test_dir('tests')"      # 114 aserciones: 64 del Taller 2 + 50 nuevas
```

`tests/test-texto.R` verifica: normalización con HTML, tildes y mayúsculas; contenido en paquete
múltiple (`Pack x 3 de 200 g` → 600 g y 3 unidades); corrección de una palabra mal escrita sin
tocar marcas ni números; el documento con los términos de la consulta queda primero en un corpus
pequeño (las tres estrategias); y que el emparejamiento rechace 400 ml vs 700 ml casi idénticos.
Usan datos pequeños de ejemplo, no la base.

## 5. Informe y despliegue

```bash
quarto render taller_4.qmd           # genera taller_4.html (autocontenido)
```

Despliegue (cuenta propia; el token queda fuera del repositorio):

```r
renv::restore()
rsconnect::connectCloudUser()        # confirma el código en el navegador
rsconnect::deployApp(appDir = ".", appName = "comparador-precios-bebe",
                     server = "connect.posit.cloud")
```

`.rscignore` deja fuera `raw/` (157 MB de copias HTML), el informe y los scripts `crear_*.R` para
que el paquete sea liviano; sin `raw/` el modo *Sin conexión* de «Actualizar precios» no funciona
en el servidor (el scraping en línea tampoco suele funcionar desde servidores). Borre `raw/` de
`.rscignore` si quiere desplegarlo.

## 6. Estructura

```
├── ui.R / server.R / global.R     # app Shiny (Taller 2 + pestañas Buscador, Equivalentes, Temas)
├── texto.R                        # NORMALIZACIÓN, atributos, corrección, vectorización, ranking,
│                                  #   emparejamiento y temas (funciones puras; la app y el .qmd las llaman)
├── db.R                           # TODO el SQL (incluye tablas, vistas y consultas del Taller 4)
├── construir_objetos.R            # reconstruye tablas e índice con un comando
├── scraper.R  validacion.R        # módulo de extracción del Taller 2 (sin cambios)
├── comparador_precios.sqlite      # base con las tablas nuevas
├── objetos/                       # índice de búsqueda (.rds), temas, gazetteer
├── taller_4.qmd / taller_4.html   # informe reproducible
├── referencia_atributos.csv       # 123 anuncios con atributos revisados (evalúa la extracción)
├── pares_revisados.csv            # pares revisados a mano (referencia, propuestas, descartados)
├── consultas_evaluacion.csv       # 12 consultas + criterio de relevancia (escrito antes de ver resultados)
├── evaluacion_consultas.csv       # marcas de relevancia (consulta, estrategia, posición, id, relevante)
├── crear_*.R                      # registro de las revisiones manuales (no necesarios para reconstruir)
├── tests/                         # pruebas del Taller 2 + test-texto.R
├── renv.lock  .Rprofile  renv/    # dependencias con versiones fijas
├── raw/  www/  diccionario_datos.md  README_taller_2.md
```

## 7. Hallazgos (verificables en la aplicación)

_Datos: ejecuciones del 10 y 12 de noviembre de 2026; 267 anuncios en la categoría._

1. **El emparejamiento automático reencuentra los 31 comparables del Taller 2 sin usar `id_comun`
   y agrega dos productos presentes en los tres comercios** (champú Johnson's cabello oscuro 750 mL y
   Muss Kids manzanilla 400 mL), además de 17 productos validados en dos comercios (pestaña
   *Equivalentes*, tabla «Resumen del emparejamiento»). La canasta pasa de 31 a **33 productos**
   (lista de *Canasta*, etiquetas «Taller 4 (automático)»). De los 36 pares propuestos que no estaban
   en la referencia, 27 se validaron, 2 se rechazaron y 7 quedaron ambiguos: la precisión estimada es
   **75 %** (93 % sin contar los ambiguos). Errores típicos: un adjetivo de más («Manzanilla» en un
   baño líquido) y paquetes sin número de unidades (Dove 225 g frente a 3 × 75 g).
2. **Con la canasta ampliada, Farmatodo sigue siendo el más barato.** En la pestaña *Canasta*, con los
   33 productos y los precios del 12-nov, Farmatodo cuesta **$822.306** y Jumbo **$981.420**; Éxito sale
   «Incompleta» porque solo tiene 23 de los 33. Con los precios del 10-nov (donde los tres comercios
   tienen los 33), Farmatodo $822.306, Éxito $890.299 y Jumbo $979.020; comprar cada producto donde es
   más barato baja a $800.156 (−2,7 % frente a Farmatodo). Farmatodo es el más barato en 20 de los
   23 productos que los tres comercios tenían el 12-nov (Éxito 3, Jumbo 0). Reproducible con
   `canasta_por_comercio(con, cantidades, "ejec_20261110T095913")` (en `db.R`).
3. **El buscador falla con palabras que no existen en la categoría y con tamaños.** «champú anticaspa
   400» devuelve 5 champús de 400 mL de Johnson's/Muss, **todos irrelevantes** (la palabra desconocida se
   ignora y solo coincide «champú» + «400»; probar en *Buscador*). Y en «shampoo johnsons manzanilla 400
   ml» TF-IDF y BM25 llenan el top 5 con tamaños de 200 y 750 mL (Precision@5 = 0,2) mientras la
   estrategia **híbrida** (que refuerza marca, tipo y contenido pedidos) trae primero los de 400 mL
   (0,6). Promedio en 10 consultas: Precision@5 = 0,72 (TF-IDF), 0,72 (BM25) y 0,82 (híbrida).
4. **Las subcategorías de los talleres 1-2 y los temas del texto discrepan en lugares concretos**
   (pestaña *Temas*): el tema «baño líquido» contiene 6 anuncios que la subcategoría llama Champú
   («Shampoo y Baño» de Eucerin y Baby Soft, «baño líquido» de ARRURRU), el tema de cremas mezcla 36 cremas y 9 lociones, y **Jumbo no
   publica ninguna colonia** (0 de 23 del tema colonia; Éxito 16, Farmatodo 7). Ojo: la «subcategoría»
   es la asignada con reglas en los talleres 1-2, no el menú de categorías de cada sitio, que no se
   recolectó.

## 8. Declaración de uso de inteligencia artificial

Este taller se trabajo con **Claude Code (Anthropic)**: Ayudo en la escritura del
módulo de texto, los scripts de reconstrucción, las pruebas, la integración en Shiny. 
