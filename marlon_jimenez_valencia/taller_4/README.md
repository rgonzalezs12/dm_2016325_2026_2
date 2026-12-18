# Taller 4 — Buscador, emparejamiento y temas sobre el comparador de antiinfecciosos

**Lenguaje: Python** (probado con Python 3.15.2 en Windows; la app publicada usa Python 3.13).
Este taller amplía la aplicación del Taller 2 (comparador de precios de **medicamentos
antiinfecciosos de uso sistémico** en **La Rebaja Virtual, Locatel y Cafam**) con tres
funciones sobre el texto de los 972 anuncios: un **buscador**, el **emparejamiento automático**
del mismo producto entre comercios y la agrupación en **temas**. Todo lo del Taller 2 sigue
funcionando (resumen, productos, cambios de precio, canasta, actualización y calidad de los
datos); su documentación está en [`../taller_2/README.md`](../taller_2/README.md).

## Aplicación publicada

**Enlace:** https://marlonjimenezvalencia-piskqz4kz7sedqvbwfscbu.streamlit.app

## Qué hay de nuevo en la aplicación

| Página | Qué hace |
|---|---|
| **Buscador** (menú *Consultar*) | Campo de búsqueda con corrección ("Se buscó: …" y botón para buscar el texto original), tres estrategias (TF-IDF, BM25 e híbrida) o las tres lado a lado, 5, 10 o 20 resultados, los filtros de la barra lateral, el más barato **por unidad** sin mezclar unidades (por tableta, por mL, por g), enlace a cada anuncio, mensajes cuando no hay resultados, y los equivalentes del anuncio elegido en los otros comercios |
| **Equivalentes** (menú *Texto*) | Los productos que el emparejamiento encontró en 2 o 3 comercios, con el precio, el precio por unidad, el puntaje y el estado de cada par (propuesta, validada o rechazada) |
| **Temas** (menú *Texto*) | Los 20 temas con un gráfico interactivo de su composición por comercio, el precio típico por unidad, los anuncios de cada tema y el cruce con las subcategorías del Taller 2 |
| **Canasta** | Además de los 10 comparables (P01–P10) acepta los productos emparejados y validados en los tres comercios (código `G…`) |
| **Actualizar precios** | Al terminar una recolección vuelve a calcular todo lo del texto (`reconstruir_texto.py`) |

## Cómo correrla localmente

Desde la carpeta `taller_4`:

```bash
python -m venv .venv
# Windows (PowerShell): .venv\Scripts\Activate.ps1   Git Bash: source .venv/Scripts/activate
pip install -r requirements.txt
streamlit run app.py
```

La base `comparador_precios.sqlite` y los objetos precalculados de `objetos/` ya vienen en el
repositorio, así que no hay que recolectar ni reconstruir nada para usarla.

## Cómo reconstruir los objetos del texto

```bash
python reconstruir_texto.py
```

Tarda unos 10 segundos. Lee los anuncios de la base y, en un solo paso:

1. arma los documentos y los normaliza;
2. construye el gazetteer de marcas y extrae los atributos;
3. construye el vocabulario, TF-IDF y BM25 (matrices dispersas `.npz` y vectorizadores `.joblib` en `objetos/`);
4. empareja los anuncios entre comercios y arma los grupos;
5. agrupa los anuncios en temas (LSA + K-means);
6. reescribe **solo** las tablas nuevas de la base (`documentos_texto`, `gazetteer_marcas`,
   `atributos_texto`, `emparejamientos_auto`, `grupos_auto`, `temas`, `temas_anuncios`), sin
   tocar las del Taller 2;
7. mide el tiempo de respuesta de cada estrategia y lo guarda en `objetos/manifiesto.json`.

## Pruebas

```bash
pytest tests/
```

Son 42 casos: los 30 del Taller 2 y 12 nuevos en `tests/test_texto.py` (normalización con
HTML, tildes y mayúsculas; "Pack x 3 de 200 g" da 600 g y 3 unidades y "caja x 30 tabletas" da
30 unidades; corrección de una palabra sin tocar una marca ni un número; un corpus pequeño donde
el documento con los términos queda primero con cada estrategia; una consulta fuera del
catálogo no devuelve nada; el emparejamiento rechaza 400 mL frente a 700 mL; y el más barato por
unidad no mezcla unidades).

## Informe

`taller_4.qmd` (renderizado en `taller_4.html`) describe el corpus, el efecto de cada paso de
normalización, las representaciones, los atributos, el buscador y su evaluación, el
emparejamiento con su curva de precisión, recall y F1, los temas y las consideraciones
computacionales. Usa las mismas funciones (`texto.py`) y los mismos objetos que la app. Para
volver a renderizarlo:

```bash
pip install -r requirements-informe.txt
quarto render taller_4.qmd        # Quarto 1.10
```

## Evaluaciones (carpeta `evaluacion/`)

| Archivo | Qué tiene |
|---|---|
| `consultas.csv` | 10 consultas de los 8 tipos del enunciado, con la necesidad de información y el criterio de relevancia (escritos antes de ver los resultados) |
| `resultados_consultas.csv` · `revision_relevancia.csv` · `evaluacion_consultas.csv` | Los 5 primeros resultados de cada consulta y estrategia, la marca de relevancia de cada par consulta–anuncio y la tabla pedida (consulta, estrategia, posición, id del anuncio, relevante) |
| `referencia_atributos.csv` | Atributos de referencia de los 30 anuncios comparables y de 30 no comparables elegidos al azar (semilla 2026) |
| `pares_revisados.csv` | 40 pares del emparejamiento revisados a mano: puntaje alto, cerca del umbral y desacuerdos con el EAN |
| `generar_planilla_consultas.py` · `generar_planilla_pares.py` | Generan las planillas (conservan las marcas ya puestas) |

## Hallazgos

1. **La estrategia híbrida es la mejor del buscador** (P@5 = 0,80, MRR@5 = 0,89 y nDCG@5 = 0,89
   frente a 0,62, 0,67 y 0,66 de TF-IDF y BM25, en 9 consultas). Las tres aciertan en las
   consultas literales, con abreviaturas o con errores de escritura, pero solo la híbrida
   responde a una necesidad que no está escrita en el anuncio. **Para comprobarlo:** en
   *Buscador*, buscar `antimicotico` con "Comparar las tres lado a lado": BM25 y TF-IDF no
   encuentran nada y la híbrida devuelve terbinafina y fluconazol. Ninguna estrategia entiende
   sinónimos: `cotrimoxazol` no encuentra el Bactrim.
2. **El corrector arregla errores sin tocar marcas ni números.** **Para comprobarlo:** buscar
   `claritromisina 500`: la app muestra "Se buscó: claritromicina 500" y los cinco resultados son
   claritromicina de 500 mg; buscar `acetaminofen 500 mg` (fuera de la categoría) no devuelve
   nada en vez de devolver cualquier anuncio de 500 mg.
3. **El emparejamiento automático encuentra 126 productos nuevos vendidos en los 3 comercios**
   (248 en al menos 2), frente a los 10 que se compararon a mano en el Taller 1, con precisión
   0,90, recall 0,92 y F1 0,91 (umbral 0,30, referencia del EAN corregida con la revisión
   manual). **Para comprobarlo:** en *Equivalentes*, el Tinidazol Genfar 1 g x 4 tabletas cuesta
   $ 4.950 en Locatel, $ 5.600 en La Rebaja y $ 6.150 en Cafam (ejecución del 8 de noviembre).
   En los 57 productos nuevos validados con precio en los tres comercios, Locatel es el más
   barato en 39 (40 contando un empate con Cafam), y la diferencia entre el más caro y el más
   barato es en mediana del 9 % (hasta 26 %).
4. **El EAN no es una verdad perfecta.** La Rebaja vende blísteres de 10 tabletas con el EAN de
   la caja de 50 o 60, y usa códigos propios para productos que en los otros comercios tienen el
   del fabricante. De los 10 pares con el mismo EAN que el método no unió, en 6 el método tenía
   razón; los 10 pares que unió con EAN distinto eran el mismo producto.
5. **Los temas siguen el principio activo, no la categoría del comercio.** Cafam y La Rebaja
   ponen todos sus antiinfecciosos en una sola categoría ("medicamentos con fórmula médica",
   "medicamentos RX"); los 20 temas separan amoxicilina, amoxicilina + clavulánico, aciclovir,
   fluconazol, etc., y el 85 % de los anuncios de cada tema son de la misma subcategoría del
   Taller 2. **Para comprobarlo:** página *Temas*. Queda un tema residual "Mixto" con los
   principios poco frecuentes.

Las cifras salen de `taller_4.html`, donde está el detalle y las limitaciones.

## Archivos nuevos o cambiados frente al Taller 2

```
taller_4/
├── texto.py                 toda la lógica del texto: normalización, atributos, gazetteer,
│                            corrección, TF-IDF, BM25, híbrida, emparejamiento, temas y evaluación
├── reconstruir_texto.py     reconstruye los objetos y las tablas nuevas con un comando
├── esquema_texto.sql        tablas y vistas nuevas (no modifica las del Taller 2)
├── objetos/                 vectorizadores (.joblib), matrices dispersas (.npz) y manifiesto
├── evaluacion/              consultas, planillas revisadas y scripts que las generan
├── paginas/buscador.py      página Buscador
├── paginas/equivalentes.py  página Equivalentes
├── paginas/temas.py         página Temas
├── paginas/canasta.py       acepta los grupos validados (G…)
├── paginas/actualizar.py    llama a reconstruir_texto.py después de actualizar
├── db.py                    consultas nuevas (buscador, grupos, temas, canasta ampliada)
├── scraper.py               aplica también esquema_texto.sql al abrir la base
├── tests/test_texto.py      12 pruebas nuevas
├── taller_4.qmd / .html     informe
├── requirements.txt         + scikit-learn, scipy, rapidfuzz y joblib
└── requirements-informe.txt lo que hace falta para renderizar el informe
```

Las tablas y columnas nuevas están descritas en `diccionario_datos.md`.

## Declaración de uso de inteligencia artificial

**Claude** (Anthropic) fue fundamental en la escritura del código de este taller y en todos los procesos de desarrollo en las funciones de cowork y code
