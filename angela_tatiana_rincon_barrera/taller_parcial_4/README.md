# Taller 4: buscador, emparejamiento y temas del comparador de protectores solares

**Asignatura:** Minería de Datos (2016325) · **Lenguaje:** Python 3.13 · **Marco:** Streamlit

**Aplicación publicada:** https://dhozimhkviw6auhmbhikgx.streamlit.app

Esta carpeta contiene la aplicación completa del Taller 2 (dashboard, canasta, actualización y páginas de calidad), ampliada con tres funciones construidas a partir del texto de los anuncios:

- **Buscador** en lenguaje natural, con dos estrategias: BM25 y TF-IDF de n-gramas de caracteres. Corrige errores de digitación y muestra el último precio y el precio por unidad de contenido.
- **Equivalentes entre comercios**: emparejamiento automático de productos sin usar EAN, INVIMA, SKU ni la correspondencia manual. Los productos validados en los tres comercios se agregan a la canasta.
- **Temas**: agrupación de la categoría por similitud de texto (K-means sobre LSA), comparada con las categorías de cada comercio.

Los comercios son los mismos del Taller 1: Bella Piel, Drogas La Rebaja y Locatel Colombia. La categoría es protectores solares, y el corpus tiene 783 anuncios. No se hicieron nuevas ejecuciones del scraper: el corpus se construye con la base y con las copias crudas de `raw/`.

## 1. Instalación y ejecución

```bash
# Desde la carpeta taller_4/
python -m venv venv
source venv/bin/activate          # Windows: .\venv\Scripts\activate
pip install -r requirements.txt

python reconstruir_objetos.py     # reconstruye todos los objetos de texto (unos 7 s)
streamlit run app.py              # abre http://localhost:8501
```

La base y los objetos ya vienen calculados en la entrega, así que `reconstruir_objetos.py` solo es necesario después de cambiar la base o las revisiones manuales.

**Reconstruir los objetos con un solo comando.** `python reconstruir_objetos.py` crea o actualiza en la base las tablas `documentos_texto`, `atributos_texto`, `marcas_gazetteer`, `emparejamientos_auto`, `productos_auto`, `temas` y `temas_anuncio`, y guarda el índice del buscador en `modelos/buscador.joblib`. Conserva las revisiones de `revision/pares_revisados.csv` y las que se hagan en la aplicación.

**Anuncios nuevos.** El botón de actualización del Taller 2 (página «Actualizar datos») llama a la misma reconstrucción cuando termina de insertar las observaciones. La página tiene además el botón «Recalcular índices de texto». Si la base tiene observaciones posteriores a la última reconstrucción, el buscador lo avisa.

**Pruebas.**

```bash
pytest tests/
```

Son 36 pruebas: las 28 del Taller 2 en `tests/test_comparador.py` y 8 nuevas en `tests/test_texto.py`. Las nuevas verifican:

- la normalización con HTML, tildes y mayúsculas;
- el paquete «Pack x 3 de 200 g» → 600 g y 3 unidades;
- la corrección de «protetor» y «solr» sin tocar marcas ni números;
- el ranking en un corpus de ejemplo;
- el rechazo de 400 mL frente a 700 mL en el emparejamiento;
- la unificación de variantes de marca;
- la distancia de Levenshtein.

Usan datos pequeños, nunca la base de la entrega.

**Documento.**

```bash
pip install -r requirements-documento.txt
quarto render taller_4.qmd        # genera taller_4.html
```

## 2. Estructura

```text
taller_4/
├── app.py                     # Entrada de Streamlit (navegación con las páginas del Taller 2 y del Taller 4)
├── paginas/
│   ├── buscador.py            # Taller 4: búsqueda, estrategia, número de resultados, precio unitario
│   ├── emparejamientos.py     # Taller 4: equivalentes de un anuncio, revisión y cobertura
│   ├── temas.py               # Taller 4: composición y precio típico por tema (gráficos interactivos)
│   ├── canasta.py             # Taller 2 + productos con emparejamientos validados
│   ├── actualizar.py          # Taller 2 + reconstrucción de los índices de texto
│   └── resumen.py, productos.py, comparables.py, cambios.py, calidad.py   # Taller 2
├── texto.py                   # Módulo de texto: normalización, atributos, corrección, BM25, TF-IDF,
│                              #   ranking, emparejamiento y temas (lo usan la app, el script y el documento)
├── corpus.py                  # Construcción del corpus desde la base y la ficha técnica de raw/
├── reconstruir_objetos.py     # Reconstruye todos los objetos precalculados con un solo comando
├── evaluacion.py              # Métricas de atributos y del buscador (usadas por el documento)
├── db.py, datos_cache.py, componentes.py      # Acceso a datos (todo el SQL), caché e interfaz
├── scraper.py, validacion.py, actualizacion.py, migracion_taller2.py   # Módulo de scraping del Taller 2
├── comparador_precios.sqlite  # Base con las tablas del Taller 2 y las nuevas del Taller 4
├── modelos/buscador.joblib    # Índice BM25, TF-IDF de caracteres y corrector (precalculados)
├── revision/
│   ├── referencia_atributos.csv     # 93 anuncios con atributos revisados a mano
│   ├── referencia_ean_revisada.csv  # 47 pares con el mismo EAN, revisados a mano
│   ├── pares_revisados.csv          # 44 pares propuestos revisados a mano
│   └── criterio_relevancia.md       # Criterio de relevancia y consultas, definidos antes de evaluar
├── evaluacion_consultas.csv   # Marcas de relevancia de los 5 primeros resultados (8 consultas × 2 estrategias)
├── taller_4.qmd, taller_4.html        # Documento reproducible
├── tests/                     # test_comparador.py (Taller 2) y test_texto.py (Taller 4)
├── raw/                       # Copias crudas .json.gz
├── diccionario_datos.md       # Tablas y vistas, incluidas las del Taller 4
├── requirements.txt, requirements-documento.txt   # Dependencias con versiones fijas
└── README.md
```

## 3. Métodos

| Tarea | Método | Resultado principal |
|---|---|---|
| Normalización | HTML → minúsculas → sin tildes (NFKD) → unidades y FPS unificados → sinónimos → palabras vacías revisadas (se conservan «sin», «con», «para», «no») → singular → bigramas | El vocabulario del texto corto baja de 1.020 a 643 términos |
| Atributos | Reglas con expresiones regulares y gazetteer de 93 marcas (Levenshtein ≥ 0,80); contenido en mL, g o unidad; paquetes; FPS, color y tono | Exactitud del 100 % en marca, contenido, unidades, FPS y color, y del 96,7 % en tono, en una validación independiente de 30 anuncios |
| Corrección | Levenshtein frente al vocabulario del corpus; no corrige marcas, números ni palabras de menos de 4 letras | «protetor solr» → «protector solar»; «champu» no se cambia |
| Buscador | (1) BM25 (k1 = 1,5; b = 0,75); (2) TF-IDF de n-gramas de caracteres 3-5 con coseno | Precision@5 = 0,83 y MRR@5 = 1,00 en las dos estrategias |
| Emparejamiento | Coseno TF-IDF de caracteres del nombre + reglas de marca, contenido, unidades, FPS, color y tono; elección mutua; umbral 0,35 | Precisión 0,93, exhaustividad 0,81 y F1 0,87 sobre 68 pares de referencia |
| Temas | TF-IDF sin marcas ni tamaños → LSA (30) → K-means (k = 10) | 10 temas, comparados con las categorías de los comercios |

El detalle, las justificaciones y los análisis de errores están en `taller_4.html`.

## 4. Despliegue

Se publica en Streamlit Community Cloud desde el repositorio del curso, con el archivo principal `taller_4/app.py` y Python 3.13 en *Advanced settings*. La aplicación no necesita secretos ni API externas, y todos los archivos pesan menos de 100 MB (la base pesa unos 5 MB y el índice 0,3 MB).

Las revisiones de emparejamientos hechas en la nube se pierden al reiniciar la aplicación. La referencia permanente es `revision/pares_revisados.csv`.

## 5. Hallazgos

Todos se pueden verificar en la aplicación con la última ejecución (10/11/2026).

1. **El emparejamiento automático amplía la comparación de 11 a más de 100 productos.** Sin usar EAN ni la correspondencia manual, el método propone 13 productos nuevos presentes en los tres comercios y 147 en al menos dos (página *Equivalentes entre comercios*). De ellos, 6 tienen los tres emparejamientos validados a mano y ya están en la canasta, marcados con ✓: cuatro Isdin (Fusion Gel Sport, Fusion Water Magic, Fotoultra Spot Prevent y Active Unify) y dos Sesderma Repaskin (Toque Seco y Fluido Invisible).
2. **Con la canasta ampliada, Bella Piel pasa a ser claramente el comercio más barato.** En el Taller 2, con los 11 comparables, Bella Piel y Locatel quedaban casi empatados (diferencia de $ 5.276). Con los 17 productos (11 comparables y 6 nuevos), la canasta cuesta $ 2.387.989 en Bella Piel y $ 2.504.710 en Locatel, $ 116.721 más. La razón es que Bella Piel es la más barata en cinco de los seis productos nuevos. La Rebaja sigue sin completar la canasta: tiene disponibles 8 de los 17 productos. Comprar cada producto donde es más barato cuesta $ 2.100.149 (página *Canasta*, con los 17 productos).
3. **El buscador falla en consultas muy específicas y en coincidencias con palabras de marcas.** Con «eucerin oil control tono medio 50 ml» solo 2 de los 5 primeros resultados son el producto pedido; los demás son Eucerin de 50 mL con tono medio de otras líneas. Con «gel calmante despues del sol», BM25 pone en cuarto y quinto lugar el protector Sol-Or Gel Repair, porque la palabra «sol» de la marca coincide con la de la consulta (página *Buscador*, estrategia «Ver las dos lado a lado»).
4. **Cada comercio organiza la categoría de forma distinta.** Locatel no tiene una subcategoría para niños: sus 25 anuncios del tema *Protectores infantiles* están en categorías generales. Ninguno de los tres comercios agrupa por formato, así que los sprays y las barras quedan repartidos entre facial, corporal e infantil (página *Temas*, tabla de anuncios con la categoría de cada comercio).

## 6. Declaración de uso de inteligencia artificial

Se utilizó Claude (Anthropic) como asistente de programación y redacción para el módulo de texto, la integración en la aplicación, las pruebas, el documento y el README, sobre la base y la aplicación del Taller 2. Las referencias manuales (atributos, pares con EAN, pares propuestos y relevancia de las consultas) se construyeron revisando el nombre, la ficha, el EAN y la descripción de cada anuncio. Todo el código y los textos entregados fueron revisados y pueden explicarse en su totalidad.
