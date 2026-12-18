# Taller 4 · Comparador de precios con buscador, emparejamiento y grupos

**Daniel Mauricio Vanegas Oliveros** · Minería de Datos (2016325) · Universidad Nacional de Colombia

Aplicación en **Shiny (R)** que compara precios de **alimentos y snacks** en **Carulla, Éxito y Jumbo**. En esta entrega se amplía la del Taller 2 con tres funcionalidades construidas a partir del nombre de los anuncios: un buscador, el emparejamiento automático de productos entre comercios y un agrupamiento por temas.

- **Aplicación publicada:** https://h6zgrw-daniel0mauricio-vanegas0oliveros.shinyapps.io/taller_4/
- **Informe en el repositorio:** [`docs/taller_4.html`](docs/taller_4.html), generado a partir de `taller_4.qmd`

## 1. Cómo ejecutarla

Todos los comandos se corren desde `taller_4/`:

| Para | Comando |
|---|---|
| Instalar los paquetes con sus versiones | `Rscript -e 'renv::restore()'` |
| **Reconstruir todos los objetos** | `Rscript reconstruir.R` |
| Abrir la aplicación | `Rscript -e 'shiny::runApp()'` |
| Correr las pruebas (Talleres 2 y 4) | `Rscript -e 'testthat::test_dir("tests")'` |
| Generar el informe en `docs/` | `quarto render` |
| Revisar que no quede nada pendiente | `Rscript verificar_entrega.R` |
| Publicar en shinyapps.io | `Rscript desplegar.R` |

La base `productos.sqlite` y `objetos/modelo_texto.rds` ya se encuentran listos, por lo que la aplicación abre sin reconstruir nada.

## 2. Contenido de la carpeta

| Archivo | Contenido |
|---|---|
| `app.R`, `global.R`, `app_ui.R`, `app_server.R` | La aplicación |
| `texto.R` | **Módulo de texto**: normalización, atributos, corrección, TF-IDF, BM25, ranking, emparejamiento y grupos |
| `indice.R` | Creación de las tablas y los objetos precalculados |
| `revision.R` | Archivos de revisión a mano y métricas |
| `db.R`, `sql_consult.R` | Acceso a la base y esquema |
| `scraper.R`, `validacion.R`, `graficos.R` | Scraping, validación y graficación |
| `revision/` | Consultas, marcas de relevancia, **pares revisados** (`pares.csv`) y referencia de atributos |
| `evaluacion_consultas.csv` | Marcas de relevancia con las columnas solicitadas |
| `nombres_grupos.csv` | Nombre asignado a cada grupo |
| `docs/` | Informe en HTML, carpeta que se publica en GitHub Pages |
| `tests/` | Pruebas de los Talleres 2 y 4 |
| `diccionario_datos.md` | Tablas y campos |

## 3. Hallazgos

1. **La comparación dejó de limitarse a ocho productos.** El método halló 26 productos en los tres comercios y 96 en al menos dos; de ellos, 19 y 88 son nuevos. Frente a la referencia hecha a mano, todos los pares propuestos fueron correctos y se recuperaron 22 de 24. *(Pestaña Equivalentes.)*
2. **Éxito es el comercio más barato, también con la canasta ampliada.** Al pasar de 8 a 27 productos, el total es de $ 421.214 en Éxito, $ 430.865 en Carulla y $ 446.680 en Jumbo. Por otro lado, comprar cada producto donde es más barato reduce el total en apenas $ 6.590 (1,6 %). *(Pestaña Canasta, con «Último precio observado» y todos los productos.)*
3. **Lo que un comercio omite en el nombre dificulta la comparación.** Los dos pares que no se recuperaron son los Flips de 400 g; Jumbo menciona las avellanas, mientras que Carulla y Éxito solo hablan de chocolate. Ocurre algo parecido con las galletas Tosh *wafer* de cacao. *(Buscador: «flips 400».)*
4. **BM25 funciona mejor en general, pero no con palabras pegadas.** Obtuvo una Precision@5 de 0,76 frente a 0,75 de la estrategia híbrida; de todas formas, solo esta última responde a «chocokrispis 570». *(Buscador, con las dos estrategias lado a lado.)*
5. **«Gansito» no significa lo mismo para cada buscador.** Carulla y Éxito devuelven, además, pancitos y 19 anuncios que no son alimentos (pañitos, toallitas, vasos), los cuales se eliminaron del corpus; Jumbo devuelve solo productos Gansito. *(Pestaña Grupos, tabla cruzada.)*

![Canasta ampliada con los 27 productos](imagenes/canasta_ampliada.png)

## 4. Correcciones a la entrega del Taller 2

- **Ejecución del 14 de noviembre:** Jumbo no había bloqueado el scraper; el sitio cambió el prefijo de sus clases CSS, dando lugar a que el selector no encontrara los productos, que sí estaban en `raw/`. Se recuperaron los 79.
- **Tablero:** una condición invertida hacía que abriera en una ejecución sin datos.
- **Inserción:** `extraer_marca()` fallaba cuando a ningún producto le faltaba la marca.
- **Enlaces:** cada anuncio lleva a su propia página y no a la búsqueda.
- **Dependencias:** se incorporó `renv.lock` con versiones fijas.
- **Despliegue:** el enlace se encuentra en este archivo desde la primera versión.

Los cambios realizados en los datos se pueden revisar en la tabla `correcciones`.

## 5. Limitaciones

- Se cuenta con la primera página de ocho búsquedas y no con la categoría completa.
- Solo se maneja el nombre del anuncio, sin ficha técnica.
- En shinyapps.io los cambios a la base se pierden al reiniciar; a su vez, no hay Chrome para el scraping en línea y los botones para validar pares no aparecen.

## 6. Declaración de uso de IA

Se hizo uso de **Claude (Anthropic)** para escribir y depurar el código del Taller 4 (`texto.R`, `indice.R`, `revision.R`, las pestañas nuevas y las pruebas), encontrar los errores del Taller 2 descritos arriba y proponer una primera lectura (columna `sugerencia`) de los archivos de `revision/`. Las marcas de relevancia, las decisiones sobre los pares y las conclusiones fueron revisadas por el estudiante, quien responde por todo lo entregado.
