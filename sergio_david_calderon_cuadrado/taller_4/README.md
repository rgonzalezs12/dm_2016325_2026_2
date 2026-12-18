# Taller 4: texto de los anuncios de cremas corporales

Ampliación de la aplicación Shiny del Taller 2 (comparador de precios de cremas corporales en Éxito, Farmatodo y La Rebaja) con procesamiento del texto de los anuncios: un **buscador** en lenguaje natural, el **emparejamiento automático** de anuncios entre comercios y una **agrupación por temas**. Se conservan todas las funciones del Taller 2 (resumen, gráficos, cambios, canasta, actualización y tabla).

**Aplicación publicada:** <https://n9qpo3-dave.shinyapps.io/comparador-cremas-nlp-taller4/>

**Documento con todo el proceso:** `taller_4.qmd` y `taller_4.html`.

## Estructura

| Archivo o carpeta | Contenido |
|---|---|
| `global.R`, `ui.R`, `server.R` | Aplicación (Taller 2 ampliada con las pestañas *Buscar* y *Temas*, equivalentes y canasta ampliada) |
| `db.R`, `validacion.R`, `scraper.R` | Capa de datos, validación y recolección del Taller 2 (`db.R` suma `ultimo_precio_anuncios()` y `canasta_ampliada()`) |
| `texto.R` | Normalización, extracción de atributos, corrección de consultas, representación vectorial, búsqueda, emparejamiento y temas. La aplicación, el documento y los scripts lo usan sin duplicar código |
| `scripts/construir_objetos.R` | Reconstruye con un solo comando todos los objetos precalculados |
| `scripts/f1_*.R` a `scripts/f5_*.R` | Diagnósticos y evaluaciones de cada fase |
| `comparador_precios.sqlite` | Base del Taller 2 con las tablas nuevas `textos_proc`, `atributos_texto`, `emparejamientos_auto` y `grupos_tema` (los campos originales no se modifican) |
| `objetos/indice_busqueda.rds` | Índice del buscador, emparejamientos y temas (lo carga la aplicación) |
| `evaluacion_consultas.csv` | Evaluación del buscador: consulta, estrategia, posición, anuncio y relevancia |
| `revision/` | Revisiones manuales: referencia de atributos, pares revisados, criterio de relevancia, consultas, marcas de relevancia, nombres de los temas y marcas agregadas al gazetteer |
| `informe/` | Salidas auxiliares de los scripts (errores de atributos, curva de umbral, métricas por consulta) |
| `tests/testthat/` | Pruebas del Taller 2 y del Taller 4 (`test-texto.R`, `test-buscador.R`, `test-emparejamiento.R`) |
| `renv.lock` | Versiones de los paquetes |

## Cómo reproducir

Desde la carpeta `taller_4`, con R y `renv`:

```r
renv::restore()
```

```bash
# 1. Objetos precalculados (índice, emparejamientos, temas y tablas nuevas de la base)
Rscript scripts/construir_objetos.R

# 2. Pruebas (Taller 2 y Taller 4)
Rscript -e 'testthat::test_dir("tests/testthat")'

# 3. Aplicación
Rscript -e 'shiny::runApp()'

# 4. Documento
quarto render taller_4.qmd
```

Cuando el botón **Actualizar** de la aplicación agrega anuncios, la aplicación vuelve a llamar a `construir_objetos()` y recarga el índice: los anuncios nuevos quedan en el buscador, el emparejamiento y los temas sin reiniciar.

## Hallazgos

Con los datos recolectados hasta el 6 de noviembre de 2026 (239 anuncios):

1. **El emparejamiento automático encontró un producto que no estaba en el conjunto comparable del Taller 2.** Lubriderm Prevención FPS 30 de 400 ml está en los tres comercios, con todos sus pares validados. *Verificar:* en *Buscar*, consultar `lubriderm prevencion 400 ml`, seleccionar el primer resultado y ver sus equivalentes; en *Canasta*, aparece como producto "(emparejamiento automático)".
2. **Las reglas de atributos son las que hacen funcionar el emparejamiento.** Frente a la correspondencia manual del Taller 1, la similitud textual sola llega como máximo a un F1 de 69,8 %, porque dos tamaños del mismo producto tienen textos casi iguales. Con las reglas de marca, contenido y unidades el F1 es 98 %. Fuera de la referencia, la precisión estimada con revisión manual es 100 % (7 de 7), pero el método deja sin proponer pares reales de Bio-Oil y Nivea que cada comercio describe con palabras distintas. *Verificar:* en *Buscar*, un anuncio de Nivea no muestra equivalentes.
3. **BM25 es la estrategia de búsqueda más precisa y los n-gramas de caracteres la menos segura.** En 7 consultas de la categoría, BM25 tiene Precision@5 de 85,7 % y MRR@5 de 0,905, frente a 82,9 % de TF-IDF de palabras y 77,1 % de n-gramas. Ante una consulta fuera de la categoría, las dos estrategias de palabras no devuelven nada y la de n-gramas devuelve anuncios por coincidencias de letras. *Verificar:* en *Buscar*, consultar `cepillo dental` con cada estrategia.
4. **Los temas encontrados en el texto cruzan las subcategorías de los comercios.** Aceites y exfoliantes coinciden con sus subcategorías, pero las cremas se dividen por uso (hidratación diaria, reparación intensiva, mantequillas) y aparece un tema de estrías y embarazo que reúne cremas, aceites y bálsamos. El precio mediano de los aceites es de 114.900 COP en Farmatodo frente a 17.850 COP en La Rebaja, por los aceites de marketplace que vende Farmatodo. *Verificar:* pestaña *Temas*.

## Declaración de uso de inteligencia artificial

Usé Claude (Anthropic) como asistente durante el taller. Claude escribió parte del codigo, hizo ajuste de las pruebas y propuso partes nuevas de la aplicación.
