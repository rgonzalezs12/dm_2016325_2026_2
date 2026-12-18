# Taller 4 · Minería de texto en el comparador de precios de cuidado bucal

Minería de Datos (2016325) · Universidad Nacional de Colombia · **David Esteban Márquez Bayona**

- **Aplicación publicada:** https://9foq8d-david-esteban.shinyapps.io/Parcial_4/
- **Base:** la del Taller 2 (`comparador_precios.sqlite`), sin nuevas ejecuciones del scraper. La
  retroalimentación del Taller 2 no pidió cambios.
- **Informe:** `taller_4.qmd` (y su versión `taller_4.html`).
- **Nombre de la carpeta:** el enunciado pide una subcarpeta `taller_4/`, pero en mi carpeta del repositorio
  los nombres `Taller_01` a `Taller_22` ya están ocupados por las actividades y talleres de clase (incluido
  `Taller_04`). Para no mezclar las entregas, los talleres evaluables van en `Parcial_1` a `Parcial_4`, igual
  que en las tres entregas anteriores. Esta carpeta, `Parcial_4`, es la entrega del Taller 4.

La aplicación conserva todo el Taller 2 (resumen, comparación, cambios de precio, canasta, actualización y
calidad de datos) y agrega tres pestañas construidas con el texto de los anuncios:

| Pestaña | Qué hace |
|---|---|
| **Buscador** | Consulta en lenguaje natural con dos estrategias (BM25 sobre palabras y TF-IDF de n-gramas de caracteres), o las dos lado a lado. Corrige la digitación y muestra «Se buscó: …». Cada resultado trae el último precio observado y el precio por unidad, y se marca la opción más barata. Se combina con los filtros del panel lateral. |
| **Equivalentes** | Emparejamiento automático entre comercios (similitud de nombres + reglas de marca, contenido, unidades y variante), con botones para validar o rechazar. Lo validado en los tres comercios entra a la **Canasta**. |
| **Temas** | 10 temas encontrados con NMF; composición de cada comercio y precio típico por tema. |

## 1. Reconstruir los objetos, ejecutar la aplicación y correr las pruebas

```bash
# desde la carpeta Parcial_4/, con las dependencias de renv.lock instaladas (renv::restore())
Rscript construir_objetos.R          # reconstruye TODO lo precalculado (≈ 30 s)
Rscript -e 'shiny::runApp()'          # aplicación
Rscript -e 'testthat::test_dir("tests")'
quarto render taller_4.qmd            # informe HTML
```

`construir_objetos.R` lee la base y escribe las tablas nuevas y `objetos_texto.rds`. Si la aplicación arranca
sin esos objetos, los construye una vez. Después de cargar datos nuevos, el botón «Actualizar precios» los
reconstruye y conserva los emparejamientos validados o rechazados.

`preparar_revisiones.R` genera las plantillas de revisión manual (no sobrescribe las que ya existan):
`evaluacion_consultas.csv`, `pares_revisados.csv` y `atributos_referencia.csv`.

## 2. Archivos

| Archivo | Contenido |
|---|---|
| `texto.R` | **Nuevo.** Corpus, normalización, extracción de atributos, corrección de consultas, vectorización, ranking, emparejamiento, temas, métricas y construcción de los objetos. Lo usan la aplicación, el informe y las pruebas. |
| `construir_objetos.R` | **Nuevo.** Reconstrucción con un solo comando. |
| `preparar_revisiones.R` | **Nuevo.** Plantillas de revisión manual y criterio de relevancia. |
| `validar_lote.R` | **Nuevo.** Valida en la base los pares de 5 presentaciones con nombres idénticos en los tres comercios (para la canasta). |
| `taller_4.qmd` / `taller_4.html` | **Nuevo.** Documento reproducible. |
| `evaluacion_consultas.csv` | Marcas de relevancia (consulta, estrategia, posición, anuncio_id, relevante). |
| `pares_revisados.csv` | Pares propuestos revisados a mano (`revision`: 1 = mismo producto, 0 = no). |
| `atributos_referencia.csv` | Referencia revisada a mano para evaluar la extracción de atributos. |
| `criterio_relevancia.md` | Criterio de relevancia y consultas, escritos antes de revisar los resultados. |
| `objetos_texto.rds` | Modelos del buscador (matrices dispersas BM25 y TF-IDF, vocabularios). |
| `app.R`, `db.R`, `graficos.R` | Aplicación del Taller 2 ampliada (pestañas, consultas y gráficos nuevos). |
| `scraper.R`, `validacion.R`, `limpieza.R`, `esquema.sql`, `vistas.sql`, `configurar.R`, `migrar_taller1.R` | Módulos del Taller 2, sin cambios. Única excepción: `scraper.R` usa `../Parcial_2/raw` cuando esta carpeta no tiene `raw/`. |
| `comparador_precios.sqlite` | Base del Taller 2 con las tablas nuevas del Taller 4. |
| `tests/` | Pruebas del Taller 2 y `test_texto.R` (7 pruebas nuevas, datos de juguete). |
| `renv.lock` | Dependencias con versiones fijas. |

### Tablas y vistas nuevas (los campos de los talleres anteriores no se modifican)

| Tabla / vista | Contenido |
|---|---|
| `texto_anuncios` | Texto plano de nombre, ficha (lista blanca de claves) y descripción; documento y tokens procesados; indicadores de HTML, emojis y descripción ausente. |
| `marcas_gazetteer` | Formas de marca, forma canónica, distancia de Levenshtein relativa y marca asignada. |
| `atributos_texto` | Marca, subcategoría, contenido unitario y total, unidad, número de unidades, regla y fuente, variantes (cerdas, sabor, etapa, alcohol, beneficio) y presentación. |
| `candidatos_pares` | Todos los pares con similitud ≥ 0,20 y el motivo de rechazo de las reglas (para la curva de umbral). |
| `emparejamientos_auto` | Par de anuncios, puntaje, método y estado (`propuesta`, `validada`, `rechazada`). |
| `temas_anuncios`, `temas_resumen` | Tema de cada anuncio y su peso; nombre, términos y coherencia de cada tema. |
| `parametros_texto` | Umbral de emparejamiento, k de temas, fecha de construcción. |
| `v_buscador` | Atributos del Taller 4 + último precio observado (con fecha) + precio por unidad + tema. |
| `v_grupos_validados`, `v_canasta_productos`, `v_canasta_precios` | Canasta ampliada con las presentaciones validadas en todos los comercios. |

**Restricción del enunciado:** el EAN, el SKU, el registro INVIMA, `producto_id`, `metodo_correspondencia`,
`comparable` y la correspondencia manual no entran a ningún método; solo se leen para evaluar.

## 3. Hallazgos

1. **El emparejamiento automático amplía la comparación de 8 a decenas de productos, y Éxito y Olímpica
   quedan empatados.** Con el umbral 0,40, el método propone 433 pares. Sin los 13 que se rechazaron en la
   revisión manual quedan 420, que dejan 84 presentaciones en los tres comercios (36 que no estaban entre los
   comparables del Taller 2) y 232 en al menos dos. Contra el EAN tiene
   precisión 83 % y exhaustividad 60 %, y recupera 21 de los 24 pares de los ocho comparables de referencia.
   En las 73 presentaciones propuestas en los tres comercios con precio en todos, Olímpica es la más barata
   en 35, Éxito en 28 y Locatel en 10. Comprando las 73, Éxito ($ 2.215.008) y Olímpica ($ 2.215.737) cuestan
   casi lo mismo, y Locatel cuesta un 5 % más. Con los 15 productos validados en los tres comercios (10 revisados uno a uno
   en la aplicación y 5 con nombres idénticos validados con `validar_lote.R`), la canasta de la ejecución
   del 9 de noviembre cuesta $ 530.205 en Olímpica y $ 542.845 en Locatel. En Éxito no se puede completar
   porque faltan 6 de los 15 productos. Comprar cada producto donde es más barato (10 en Olímpica, 3 en
   Locatel, 1 en Éxito y 1 empatado) cuesta $ 514.840, un ahorro de 2,9 % ($ 15.365) frente a Olímpica.
   *(Verificable en «Equivalentes» y en la «Canasta», grupo «Emparejamiento automático».)*
2. **El buscador falla con consultas fuera de la categoría y con variantes no pedidas.** BM25 es la mejor
   estrategia (Precision@5 0,70 y MRR@5 0,79, frente a 0,58 y 0,63 de TF-IDF de caracteres). Gana con
   presentaciones («crema dental 75 ml x 3») y sinónimos («pasta» por «crema»), pero sube variantes que no
   se pidieron («Rápido Alivio Blanqueador» cuando se busca «Rápido Alivio»). Ninguna de las dos responde
   «no hay» a «protector solar»: basta una palabra en común para mostrar un resultado. *(Verificable en
   «Buscador», con las dos estrategias lado a lado.)*
3. **Cada comercio organiza la categoría a su manera, y Éxito mezcla productos que no son de cuidado
   bucal.** Los temas encontrados con NMF muestran que Éxito pone en «Cepillos de dientes» unos 126 cepillos
   para cabello y barba, además de irrigadores, kits de ortodoncia y la línea infantil. Olímpica pone casi
   todo en una sola categoría. Locatel tiene la clasificación más fina, pero reparte sus «Cremas geles
   dentales» entre cremas, blanqueamiento y línea infantil. *(Verificable en «Temas».)*

## 4. Despliegue

Igual que en el Taller 2: con `rsconnect`, desde la carpeta `Parcial_4/`, incluyendo `objetos_texto.rds` y
la base. Las credenciales se configuran en la consola y nunca se guardan en el repositorio.

## 5. Declaración de uso de inteligencia artificial

Se usó un asistente de IA (Claude, de Anthropic) para escribir y depurar el código y redactar borradores del
informe. En los tres archivos de revisión (`evaluacion_consultas.csv`, `pares_revisados.csv`,
`atributos_referencia.csv`) el asistente propuso una marca para cada fila, en columnas aparte
(`sugerencia_ia`, `*_sug`, `motivo_ia`). El autor revisó cada fila contra el anuncio y aprobó o corrigió
la sugerencia; después se pasaron las marcas aprobadas a las columnas finales y se quitaron las columnas de
sugerencia.
