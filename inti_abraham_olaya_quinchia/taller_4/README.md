# Taller 4 – Minería de texto en el comparador de precios (Afeitado y depilación)

**Estudiante:** Inti Abraham Olaya Quinchia · **Documento:** 1000240392
**Asignatura:** Minería de Datos (2016325), Universidad Nacional de Colombia
**Comercios:** Locatel, Jumbo y Carulla (los mismos del Taller 2) · **Lenguaje:** Python 3.12 + Streamlit

Este taller amplía la aplicación del Taller 2 con tres funcionalidades construidas a partir del texto de los
anuncios:

1. **Buscador** en lenguaje natural, con corrección de la consulta y precio por unidad de contenido.
2. **Emparejamiento automático** de productos entre comercios, sin usar EAN, SKU ni la correspondencia manual.
3. **Agrupación por temas** (NMF), comparada con las categorías de los sitios.

Las funcionalidades del Taller 2 se conservan: dashboard, cambios de precio, canasta y botón de actualización.

- Informe completo: [`taller_4.qmd`](taller_4.qmd)
- Versión renderizada: [`taller_4.html`](taller_4.html) (autocontenida)

## Aplicación publicada

**Enlace:** https://intiparte4.streamlit.app/

Está publicada en Streamlit Community Cloud, el mismo servicio del Taller 2
(https://inti-comparador-precios.streamlit.app/), con esta configuración:

- archivo principal: `inti_abraham_olaya_quinchia/taller_4/app.py`
- dependencias: el `requirements.txt` de esta carpeta
- Python 3.12

La base y los objetos precalculados están en el repositorio, así que la aplicación arranca sin pasos previos.
Si faltan los objetos de `objetos/`, la aplicación los reconstruye en el primer arranque.

## Cómo ejecutar

Desde `inti_abraham_olaya_quinchia/taller_4/`:

```bash
python -m venv .venv
# Windows: .venv\Scripts\activate    | Linux/Mac: source .venv/bin/activate
pip install -r requirements.txt

# 1. Reconstruir con UN comando todos los objetos de texto (tablas nuevas + objetos/), unos 35 s
python construir_objetos.py

# 2. Ejecutar la aplicación
streamlit run app.py

# 3. Correr las pruebas: 6 nuevas (tests/test_texto.py) + las 14 del Taller 2 (tests/test_app.py)
pytest tests/

# 4. Renderizar el informe (requiere Quarto >= 1.4)
pip install -r requirements-informe.txt
quarto render taller_4.qmd
```

Notas:

- El botón **«Actualizar precios»** del Taller 2 sigue funcionando. Al terminar, reconstruye las
  representaciones de texto (`construir_objetos.reconstruir`) y limpia los cachés, así los anuncios nuevos
  entran al buscador, al emparejamiento y a los temas.
- El modo sin conexión lee las copias crudas de `../taller_2/raw/`. No se duplican en esta carpeta; se puede
  indicar otra carpeta con la variable `COMPARADOR_RAW`.
- No se hicieron nuevas ejecuciones del scraper: el corpus sale de la base del Taller 2.
- No hay credenciales en el repositorio. El buscador no usa ninguna API de pago ni servicio externo.

## Estructura

```text
taller_4/
├── app.py                     # entrada: páginas del Taller 2 + Buscador, Emparejamiento y Temas
├── paginas/
│   ├── resumen.py, cambios.py, canasta.py      # Taller 2 (la canasta acepta productos emparejados)
│   ├── buscador.py                              # búsqueda, estrategias, filtros, precio unitario
│   ├── emparejamiento.py                        # equivalentes de un anuncio en otros comercios
│   └── temas.py                                 # composición por comercio, precio típico, tabla cruzada
├── texto.py                   # normalización, extracción de atributos, corrección, vectorización,
│                              # ranking (BM25 / TF-IDF / híbrida), emparejamiento y temas
├── construir_objetos.py       # reconstruye todo con un comando (tablas nuevas + objetos/)
├── recursos.py, filtros.py    # caché de objetos (st.cache_resource) y panel lateral compartido
├── db.py                      # capa de datos del Taller 2 + consultas del Taller 4
├── scraper.py, actualizacion.py, validacion.py, analisis.py, migrar_db.py   # módulos del Taller 2
├── comparador_precios.sqlite  # base del Taller 2 + tablas corpus_texto, gazetteer_marcas,
│                              # atributos_texto, emparejamientos_auto, temas, anuncio_tema
├── objetos/                   # buscador.joblib, X_palabras.npz, W_bm25.npz, X_char.npz, W_temas.npz,
│                              # curva_umbral.csv, metadatos.json
├── evaluacion_consultas.csv   # marcas de relevancia (consulta, estrategia, posicion, anuncio_id, relevante)
├── referencia/                # revisiones manuales y criterio de relevancia (ver abajo)
├── taller_4.qmd / taller_4.html
├── tests/test_texto.py, tests/test_app.py
├── diccionario_datos.md       # tablas del Taller 2 y del Taller 4
├── requirements.txt, requirements-informe.txt
└── README.md
```

Archivos de `referencia/`:

| Archivo | Contenido |
|---|---|
| `criterio_relevancia.md` | Criterio de relevancia y las 8 consultas, escritos antes de ver los resultados |
| `relevancia_revisada.csv` | 83 juicios (consulta, anuncio), hechos a ciegas respecto a la estrategia y la posición |
| `atributos_referencia.csv` | Atributos revisados a mano de 149 anuncios (109 comparables + 40 aleatorios) |
| `revision_referencia.csv` | Revisión de los 253 pares de referencia (comparables del Taller 2 + EAN compartido) |
| `pares_revisados.csv` | Revisión de 42 pares propuestos que no estaban en la referencia |
| `nombres_temas.csv` | Nombres de los temas |
| `*_decisiones.py` | Las decisiones de cada revisión, una por fila; regeneran los CSV |

## Métodos (resumen)

**Texto**

- Se eliminan HTML y emojis; se aplica NFKC, se quitan las tildes y se pasa a minúsculas.
- Las presentaciones se convierten en tokens canónicos: «1.000 ml» → `1000ml`, «1,5 L» → `1500ml`, «pack x 3» → `x3`.
- Se usa una lista propia de palabras vacías que conserva «sin», stemming Snowball (sin tocar números ni
  códigos) y bigramas.

**Atributos**

- Se extraen con reglas y un gazetteer de marcas construido con el corpus. Las variantes de escritura se unen
  con Levenshtein (umbral 88/100) y con alias revisados.
- Exactitud frente a la referencia manual: contenido, unidad y unidades 100 %; marca 93 % (100 % en los
  comparables); variante 84 %.

**Corrección de la consulta**

- Usa la distancia de Damerau-Levenshtein frente al vocabulario del corpus.
- No corrige palabras válidas, marcas, números ni palabras cortas, y exige una primera letra fonéticamente
  equivalente. Además expande la consulta con sinónimos de la categoría.

**Buscador:** tres estrategias sobre representaciones dispersas precalculadas.

| Estrategia | P@5 | MRR@5 | nDCG@5 |
|---|---|---|---|
| BM25 | 0,500 | 0,667 | 0,673 |
| TF-IDF de palabras + coseno | 0,600 | 0,833 | 0,843 |
| Híbrida (TF-IDF de n-gramas de caracteres + atributos) | **0,625** | 0,719 | 0,770 |

Cada consulta tarda pocos milisegundos.

**Emparejamiento**

- Se calcula el coseno de n-gramas de caracteres del nombre y se exigen reglas de misma presentación: marca,
  contenido, unidades, variante, línea y repuesto frente a máquina.
- Solo se proponen pares **mutuos** con puntaje ≥ 0,65.
- Resultado sobre la referencia revisada (207 pares): precisión 0,75, exhaustividad 0,57 y F1 0,65.

**Temas:** NMF sobre el TF-IDF de los nombres, con k = 8, elegido por coherencia NPMI e interpretabilidad.

## Decisiones ante ambigüedades del enunciado

- **Corpus.** Son los anuncios no excluidos de los tres comercios del análisis del Taller 2 (tabla `seleccion`):
  4.607 anuncios. Los 10 anuncios excluidos y los de los otros comercios se reportan, pero no entran.
- **Referencia del emparejamiento.** Los pares de comparables del Taller 2 y los pares con el mismo EAN se
  revisaron a mano, y solo los confirmados (207) son la referencia. La revisión encontró 26 errores, por
  ejemplo bandas Veet x16 frente a 19 unidades con el mismo EAN.
- **Umbral del emparejamiento.** Se eligió con la curva de la referencia y con la revisión manual de pares
  nuevos: entre 0,55 y 0,65 solo 1 de 15 era correcto. Por eso se usa 0,65 y no el F1 máximo de la
  referencia (0,55).
- **Presentación sin cantidad explícita.** En una máquina sin cantidad en el nombre, contenido y unidad quedan
  vacíos y no se calcula el precio por unidad. No se inventa «1 unidad».
- **«Validada».** Un par es validado si está en la referencia revisada o se revisó a mano como correcto. La
  canasta solo agrega productos con pares validados en los tres comercios.
- **Revisiones manuales.** Las revisiones se hicieron leyendo cada anuncio con criterios escritos. Las
  decisiones fila por fila están en los scripts `referencia/*_decisiones.py`.

## Hallazgos

1. **La comparación de precios ya no depende de la revisión manual.** El emparejamiento automático encuentra
   **118 productos nuevos en al menos dos comercios y 30 en los tres**, además de los 36 comparables del
   Taller 2.
   - 11 productos nuevos tienen sus pares validados en los tres comercios y se pueden agregar a la canasta.
   - Con la canasta ampliada de la ejecución del 13-nov (38 productos con precio en los tres comercios),
     **Locatel sigue siendo el más barato**: $1.183.613, frente a $1.351.545 en Carulla y $1.417.170 en Jumbo.
   - _Dónde verlo:_ en la página «Canasta», con el interruptor de productos emparejados, y en «Emparejamiento».
2. **El EAN y los comparables del Taller 2 tenían errores.** De 253 pares de referencia, 26 no son la misma
   presentación. Ejemplos: bandas Veet x16 frente a 19 unidades, espuma Gillette de 150 g frente a 155 mL, y
   «pague 4 lleve 6» frente a 4 unidades.
   - El emparejamiento automático acierta en el 75 % de los pares de la referencia, pero solo en el 43 % de los
     pares nuevos revisados. Su error típico es la variante que un comercio no escribe: «Venus Suave» frente a
     «Venus Suave Sensitive».
   - _Dónde verlo:_ en «Emparejamiento», buscando «venus suave» o «prestobarba3», con el estado de cada par.
3. **El buscador falla con frases genéricas y con productos ajenos a la categoría.**
   - Con «maquina para cortar el pelo de mascotas», BM25 devuelve solo cortapelos para personas; la híbrida
     pone las tres máquinas para mascotas primero.
   - Con «protector solar spf 50», BM25 y la híbrida devuelven «protector de cuchilla» y bálsamos labiales.
   - Con errores de digitación («cuchiyas gilete prestobarva»), la híbrida acierta 5 de 5.
   - _Dónde verlo:_ en «Buscador», con la opción «Comparar las tres lado a lado».
4. **Cada comercio organiza la categoría a su manera.**
   - Jumbo pone en «Depilación» 22 de sus 81 anuncios de cuchillas Gillette (sobre todo Venus); Carulla, solo 7
     de 283.
   - Las máquinas de peluquería y los cortapelos con nombre en inglés del marketplace de Carulla forman temas
     propios que no tienen subcategoría en ningún sitio.
   - _Dónde verlo:_ en la página «Temas», con la tabla cruzada por comercio.
