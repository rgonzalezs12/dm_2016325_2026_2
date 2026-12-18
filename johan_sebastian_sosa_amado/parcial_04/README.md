# Taller 4: buscador, emparejamiento y temas sobre el comparador de precios (incontinencia y cuidado del adulto)

- **Estudiante:** Johan Sebastian Sosa Amado
- **Taller:** 04, Minería de Datos (2016325), Universidad Nacional de Colombia, sede Bogotá
- **Lenguaje:** Python en todo el proceso (scraping, texto, acceso a datos, aplicación y pruebas).
- **Informe:** `taller_4.qmd` y `taller_4.html`.
- **Aplicación publicada:** https://buscador-comparador-jsosaa.streamlit.app

## Descripción

Amplía la aplicación del Taller 2 con tres funciones que solo leen el texto de los anuncios de la categoría *Incontinencia y cuidado del adulto* en Éxito, La Rebaja y Olímpica:

- **Buscador** en lenguaje natural con corrección de la consulta y dos estrategias (TF-IDF con coseno y BM25), con el último precio y el precio por unidad de contenido de cada resultado, y el menor precio por unidad entre los resultados que cumplen lo que pide la consulta. Avisa cuando una palabra de la consulta no aparece en ningún anuncio o cuando ningún resultado cumple lo pedido, y permite filtrar por comercio, promoción, productos comparables y texto.
- **Emparejamiento automático** de productos entre comercios (similitud coseno más reglas sobre marca, tipo, talla, línea y contenido extraídos del texto), sin usar el EAN, el SKU ni los productos comparables.
- **Temas**: grupos de anuncios con K-means sobre TF-IDF, comparados con las subcategorías de cada tienda.

Se conservan todas las funciones del Taller 2:

- Consulta la base `comparador_precios.sqlite`, que conserva las recolecciones del Taller 1 y agrega las nuevas.
- Actualiza los precios con un botón que llama a las funciones de `scraper.py` (el mismo módulo del Taller 1, ampliado), en línea o sin conexión desde `raw/`.
- Muestra indicadores, cuatro gráficos interactivos, una tabla descargable, la comparación entre dos recolecciones, una canasta de compra (ahora también con los productos emparejados automáticamente) y un catálogo con la foto de cada producto comparable.

No se hicieron recolecciones nuevas para este taller. La base tiene cinco recolecciones completas de las tres tiendas y una parcial (hora de Colombia):

| Recolección | Fecha | Origen |
|---|---|---|
| `2026-10-09T05-01-44` | 9 oct 2026, 05:01 | Taller 1 |
| `2026-10-10T04-22-07` | 10 oct 2026, 04:22 | Taller 1 |
| `2026-11-07T19-26-16` | 7 nov 2026, 19:26 | Taller 2, `python scraper.py` en línea |
| `2026-11-07T21-24-49` | 7 nov 2026, 21:24 | Taller 2, botón "Actualizar precios" de la aplicación, en línea |
| `2026-11-10T14-02-54` | 10 nov 2026, 14:02 | Taller 2, `python scraper.py` en línea |
| `2026-11-14T04-13-42` | 14 nov 2026, 04:13 | Taller 2, botón "Actualizar precios" de la aplicación, en línea. Parcial: La Rebaja y Olímpica completas; Éxito fallida (el sitio respondió con el código 403) |

## Archivos

```
parcial_04/
  app.py                     configuración, panel de filtros y navegación (st.navigation)
  paginas/                   una página por sección de la aplicación
    resumen.py               indicadores, distribución de precios y promociones
    comparar.py              evolución de un producto, precio por unidad y ahorro
    cambios.py               cambios de precio entre dos recolecciones
    canasta.py               costo de una canasta en cada comercio (comparables y productos emparejados)
    buscador.py              buscador en lenguaje natural
    equivalentes.py          equivalentes de un anuncio en los otros comercios
    temas.py                 temas: composición por comercio, precio típico y cruce con subcategorías
    datos.py                 tabla de productos filtrados y descarga CSV
    actualizar.py            botón de actualización y calidad de los datos
    catalogo.py              foto de referencia de cada producto comparable
  ui.py                      caché, colores por comercio, formato y filtros (sin SQL)
  db.py                      capa de acceso a datos: estructura de la base y todas las consultas
  scraper.py                 extracción, limpieza y carga (Taller 1, ampliado)
  validacion.py              reglas que debe cumplir una observación antes de entrar (pandera)
  correcciones.py            correcciones de la base del Taller 1
  texto.py                   corpus, normalización, atributos, corrección de consultas, vectorización, ranking, emparejamiento y temas
  construir_indices.py       reconstruye con un comando las tablas de texto y indices/buscador.joblib
  indices/buscador.joblib    objetos precalculados del buscador
  evaluar_atributos.py       exactitud de los atributos frente a la referencia hecha a mano
  evaluar_emparejamiento.py  precisión, recall y F1 según el umbral; pares para revisar a mano
  evaluar_buscador.py        Precision@5 y MRR@5 de las consultas de evaluación
  revisar_referencias.py     conteos de las planillas hechas a mano
  preparar_referencias.py    crea las planillas de referencia (atributos y pares)
  comparar_normalizacion.py  raíces de Snowball frente a lemas de spaCy (requiere spaCy, ver abajo)
  recursos/stopwords_es.txt  palabras vacías revisadas
  recursos/palabras_validas_es.txt.gz  palabras del español que la corrección de la consulta no cambia
  recursos/palabras_validas_extra.txt  palabras de la categoría que esa lista no trae (revisadas a mano)
  preparar_palabras_validas.py  crea esa lista desde el vocabulario de spaCy (requiere spaCy, ver abajo)
  revision/                  planillas revisadas a mano y resultados de la evaluación
    referencia_atributos.csv   referencia de atributos (39 comparables y 30 anuncios al azar)
    pares_referencia.csv       86 pares de referencia (comparables y EAN), revisados
    pares_revisados.csv        30 pares que cumplen las reglas fuera de la referencia (24 de ellos propuestos con el umbral), revisados
    pares_propuestos_revisados.csv  los 24 pares propuestos que no estaban en la muestra anterior, revisados
    evaluacion_consultas.csv   relevancia de los 5 primeros resultados por consulta y estrategia
    normalizacion/             tablas de la comparación Snowball frente a spaCy
  taller_4.qmd, taller_4.html  informe reproducible
  comparador_precios.sqlite  base de datos
  diccionario_datos.md       cada tabla, vista y columna de la base
  raw/                       copias crudas de cada ejecución: raw/<tienda>/<fecha-hora>/*.json.gz
  imagenes/                  fotos del catálogo, una por producto comparable (P01.jpg a P13.jpg)
  tests/                     pruebas automáticas (pytest)
  .streamlit/config.toml     tema de la aplicación (no tiene credenciales)
  requirements.txt           dependencias con versiones fijas
  .gitignore
  README.md
```

La interfaz no contiene SQL: las páginas solo llaman funciones de `db.py`, y `db.py` no importa Streamlit.

Las fotos del catálogo son de referencia: se tomaron de las páginas de los productos en las tiendas y no se actualizan con el scraper. Si falta la foto de un producto, su tarjeta dice "Sin foto".

## Ejecución local

Requisitos: Python 3.13. Todos los comandos se corren **desde la carpeta `parcial_04`**; las rutas del código son relativas a esa carpeta.

```powershell
# Windows (PowerShell)
py -3.13 -m venv .venv
.venv\Scripts\Activate.ps1
pip install -r requirements.txt
```

```bash
# macOS o Linux
python3 -m venv .venv
source .venv/bin/activate
pip install -r requirements.txt
```

**Reconstruir las tablas de texto y los objetos del buscador** (un solo comando; tarda alrededor de un segundo):

```bash
python construir_indices.py
```

Crea o reemplaza las tablas `corpus`, `marcas_gazetteer`, `atributos_texto`, `emparejamientos_auto`, `temas` y `temas_terminos` y el archivo `indices/buscador.joblib`. El texto original de la tabla `anuncios` no se toca. El botón "Actualizar precios" de la aplicación llama a la misma función después de cada recolección.

**Evaluación:**

```bash
python evaluar_atributos.py
python evaluar_emparejamiento.py
python evaluar_emparejamiento.py --propuestos   # planilla de los pares propuestos sin revisar
python evaluar_buscador.py
```

**La comparación Snowball frente a spaCy** (`comparar_normalizacion.py`) y la lista de palabras válidas (`preparar_palabras_validas.py`) necesitan spaCy, que la aplicación no usa y por eso no está en `requirements.txt`:

```bash
pip install spacy==3.8.21
python -m spacy download es_core_news_sm
python comparar_normalizacion.py
python preparar_palabras_validas.py
```

**El informe:** `quarto render taller_4.qmd` con el entorno activado (requiere Quarto y `pip install jupyter`).

**La aplicación:**

```bash
streamlit run app.py
```

Se abre en `http://localhost:8501`. En la página **Actualizar y calidad**, el botón "Actualizar precios" tiene dos modos:

- **En línea:** descarga las tres tiendas, guarda las copias en `raw/` y agrega una recolección nueva. Muestra el avance por comercio (`st.status`) y al final un resumen por comercio con los productos de la categoría, los nuevos, los cambios de precio y los no observados. Si una tienda no responde, ese comercio queda `fallida` con el motivo (por ejemplo, "no hubo conexión con el sitio") y los demás siguen.
- **Sin conexión:** reprocesa la copia completa más reciente de `raw/` de cada tienda. Se salta las carpetas de un intento en línea que falló (sin páginas, con la respuesta de un bloqueo o con páginas faltantes). Si esa copia ya está en la base, no se duplica nada (la columna "Filas guardadas" queda en 0).

**El scraper desde la terminal** (como en el Taller 1):

```bash
python scraper.py                  # en línea, las tres tiendas
python scraper.py --sin-conexion   # reprocesa la última copia completa de raw/
python scraper.py --limpiar        # solo limpieza y emparejamiento
python correcciones.py             # registra y aplica las correcciones del Taller 1 (se puede repetir)
```

## Pruebas

```bash
python -m pytest
```

Hay 25 pruebas. Las 12 de `tests/test_texto.py` son nuevas y usan textos de ejemplo, no la base:

1. normalización de un texto con HTML, tildes y mayúsculas;
2. "Pack x 3 de 200 g" da 600 g en 3 paquetes;
3. la corrección cambia una palabra mal escrita y no cambia una marca ni un número;
4. en un corpus pequeño, el documento con los términos de la consulta queda primero en las dos estrategias;
5. el emparejamiento rechaza dos anuncios casi idénticos de 400 mL y 700 mL;
6. `texto.py` no lee el EAN, el SKU ni el producto comparable;
7. el menor precio por unidad solo se busca entre los resultados que cumplen la consulta (una talla M más barata no cuenta si se pidió L);
8. la fecha de un anuncio que nunca tuvo precio se muestra como "sin dato" en vez de detener la página;
9. la corrección no cambia palabras válidas del español ("crema dental", "papel"), tallas ("xxl") ni marcas que no están en el corpus ("pantene");
10. "1.000 ml" se lee como mil mililitros y "2 unidades de 400 g" como 800 g en 2 paquetes;
11. "toalla nocturna" pide absorción de noche: la toalla Medium y el protector masculino no la cumplen;
12. dos paquetes de 800 mL en total no se emparejan con un solo envase de 800 mL.

Las 13 de `tests/test_comparador.py` son las del Taller 2. Usan datos pequeños y una base temporal creada en cada prueba; nunca tocan `comparador_precios.sqlite` ni los sitios de las tiendas. Verifican:

1. conversión de precios en texto a número (`limpiar_precio("$ 12.900") == 12900`);
2. normalización de unidades (`21 und` y `X9 Unds` quedan en unidad, `100 ml` en mL);
3. lectura de la variante de TENA Pants (clásico frente a comfort);
4. ahorro entre comercios con empates (dos tiendas con el mismo precio mínimo);
5. insertar dos veces la misma ejecución no duplica observaciones ni rechazos;
6. detección de cambios de precio entre dos recolecciones (subió, bajó, nuevo, dejó de observarse), con los conteos en SQL y el indicador del resumen;
7. el modo sin conexión toma la última copia completa de `raw/` y se salta las de un intento fallido;
8. una tienda sin conexión queda `fallida`, con un motivo claro y sin insertar nada;
9. la carpeta de `raw/` se guarda como ruta relativa, no con la ruta del equipo;
10. la canasta no da total en un comercio al que le falta un producto;
11. validación: precio no positivo y duplicados se rechazan;
12. validación: URL o fecha vacías se rechazan, y un producto agotado sin precio se acepta;
13. la búsqueda del usuario rechaza texto demasiado largo o con caracteres no permitidos.

## Base de datos

El detalle de cada tabla, vista y columna está en [`diccionario_datos.md`](diccionario_datos.md). Frente al Taller 1, la base agrega:

- tablas `correcciones` y `rechazos`, y `codigos_producto` para que los códigos P01 a P13 no cambien entre corridas;
- `observaciones.estado_disponibilidad` y `observaciones.descartada`; `anuncios.variante`, `anuncios.contenido_total` y `anuncios.unidad_normalizada`;
- un índice único sobre (`anuncio_id`, `ejecucion_id`): la misma observación no puede entrar dos veces en una ejecución;
- índices sobre las columnas de los filtros (comercio, subcategoría, marca, precio, promoción, recolección, producto).

El Taller 4 agrega las tablas `corpus`, `marcas_gazetteer`, `atributos_texto`, `emparejamientos_auto`, `temas` y `temas_terminos`, que crea `construir_indices.py` sin tocar las anteriores.

`db.preparar_base()` hace estos cambios sobre la base existente. Se puede correr muchas veces: solo crea lo que falta y nunca borra observaciones.

### Vistas SQL

| Vista | Qué devuelve | Dónde la usa la aplicación |
|---|---|---|
| `v_observaciones` | Una fila por observación de la categoría, no descartada, con comercio, recolección, campos limpios y `precio_unitario` (COP por unidad, mL o g) | Tabla de productos, filtros, indicadores, distribución, promociones |
| `v_ultimo_precio` | Lo mismo, solo para la ejecución más reciente (no fallida) de cada comercio | Ninguna página; sirve para consultar a mano el precio vigente en cada comercio |
| `v_cambios_precio` | Cada cambio de precio de un anuncio frente a su observación anterior (`LAG`), en COP y %, con las columnas de los filtros | Resumen: indicador "Cambios de precio" frente a la recolección anterior |
| `v_comparables` | Precio de cada producto comparable por recolección y comercio, con su puesto (`RANK`, empates incluidos) | Comparar comercios, ahorro, canasta |
| `v_disponibilidad` | Para cada anuncio y cada ejecución de su comercio: `disponible`, `agotado` (según el sitio) o `no observado` (`LEFT JOIN`) | Actualizar y calidad > Disponibilidad |

### Origen de los datos

Todos los precios salen del scraping del servicio JSON que usa la página de cada tienda (plataforma VTEX), como se documentó en el Taller 1. Cada observación lleva su `ejecucion_id`; la tabla `ejecuciones` da la carpeta de `raw/` con la copia cruda de esa ejecución (ruta relativa a la carpeta del taller, por ejemplo `raw\exito\2026-11-07T19-26-16`). Un precio que la tienda no muestra (producto agotado) queda como `NULL`: no se imputa.

## Correcciones del Taller 1

Retroalimentación: *"Algunas variantes por revisar (Tena Pants «clásicos» frente a «comfort»)"*.

**Revisión.** En La Rebaja, los pants de 8 unidades talla M y L (P07 y P06) se llaman "PANTS COMFORT", mientras Éxito y Olímpica los llaman "clásicos". Se revisaron las copias crudas de La Rebaja (`raw/larebaja/2026-10-10T04-22-21`): en la misma respuesta JSON, la URL dice `pants-clasico`, el campo `ML_Titulo` dice "PANTS CLASICO" y la foto se llama "PANTS-CLASICO". El EAN, la talla y las unidades coinciden con los de las otras dos tiendas, y la ficha del paquete de 16 explica el nombre: "TENA Pants Clásico […] con sistema Confort Care". **Es el mismo producto: el emparejamiento era correcto**, pero el nombre visible de La Rebaja confunde la variante.

En la misma revisión apareció otro error: Éxito publica los pants clásicos de 16 unidades como "(1 und)", aunque la URL y la foto del anuncio dicen "16-unidad" y La Rebaja publica el mismo EAN como "PAQUETE X 16 UND". El contenido se había extraído como 1.

**Qué se cambió.** No se modificó la carpeta del Taller 1 ni se borró ninguna observación. Cada cambio es una fila de la tabla `correcciones` (fecha, registro, valor anterior, valor nuevo y motivo con la evidencia):

| Registro | Campo | Antes | Después |
|---|---|---|---|
| La Rebaja SKU 9659 (P07), 9660 (P06), 14514 y 14513 | `variante` | `comfort` | `clasico` |
| Éxito SKU 1783610 y 1783475 | `contenido` | 1 | 16 |

Además, la limpieza ahora lee la variante del nombre (`clasico`, `comfort`, `ultra`, `nocturno`, `discreet`, `basic`) y no empareja dos anuncios con el mismo EAN si sus variantes no coinciden; esos casos quedan "por revisar". `db.aplicar_correcciones()` vuelve a aplicar las correcciones después de cada limpieza, para que una actualización no las deshaga. Las correcciones se ven en la aplicación, en **Actualizar y calidad > Correcciones**.

## Validación antes de insertar

`validacion.py` define las reglas con pandera. Lo que no las cumple no entra a `observaciones` y queda en la tabla `rechazos` con la regla que falló:

1. precio numérico y mayor que cero; un producto sin precio solo se acepta si el sitio lo marca agotado;
2. comercio, URL y fecha y hora de consulta presentes;
3. sin observaciones duplicadas (mismo comercio y SKU) en la misma ejecución;
4. al menos 8 productos comparables con precio en cada comercio; si no, la ejecución queda `parcial` y el motivo se registra.

Cada comercio se guarda en una transacción: si algo falla, no queda nada a medias de ese comercio y se sigue con los demás.

## Seguridad

- **Credenciales:** la aplicación no usa ninguna. `.streamlit/secrets.toml` está en `.gitignore` por si se necesitara; `.streamlit/config.toml` solo tiene el tema.
- **Consultas parametrizadas:** todo valor del usuario (comercio, marca, precios, búsqueda, cantidades de la canasta) va como parámetro `?`. En el texto de la consulta solo se insertan marcadores.
- **Entradas validadas:** la búsqueda acepta máximo 60 caracteres y solo letras, números, espacios y `. , ( ) / % + -`.
- **Lectura:** las consultas de la aplicación abren la base en modo de solo lectura y cierran la conexión al terminar.
- **Scraping:** se revisa el `robots.txt` de cada tienda, hay una pausa de 2 segundos entre páginas, un tope de 100 páginas por tienda y un agente de usuario identificable (`ComparadorPreciosUNAL/2.0 (Mineria de Datos 2016325; uso academico)`).

## Despliegue

La aplicación está publicada en Streamlit Community Cloud desde la rama `entrega-taller-04` del fork, con archivo principal `johan_sebastian_sosa_amado/parcial_04/app.py` y Python 3.13. La aplicación del Taller 2 sigue publicada aparte.

- `indices/buscador.joblib` y las tablas de texto van en el repositorio, así que la aplicación publicada no reconstruye nada al abrir. Si faltara el archivo, la aplicación lo reconstruye una vez.
- **La plataforma gratuita no conserva los cambios en la base al reiniciarse.** Una actualización hecha en la aplicación publicada dura hasta que el servidor se reinicia.
- Las tiendas suelen bloquear las direcciones de estas plataformas. Si el botón en línea no obtiene datos, la aplicación marca cada comercio como `fallida`, muestra el motivo y recomienda el modo **Sin conexión**, que reprocesa la última copia completa de `raw/`.

## Hallazgos

Con la base del repositorio (última recolección completa de las tres tiendas: 10 nov 2026, 14:02). Precios en COP.

1. **El emparejamiento agrega 9 productos a la canasta, pero solo Olímpica los tiene todos.** Sin usar el EAN, el método encuentra en los tres comercios 9 productos que no eran comparables: Content Medical M x 9, Content Pants Advanced L x 20, toallas Mujer Medium x 10, toallas Mini con alas x 30, Slip Ultra XL x 9, Slip Comfort M x 9, Slip Ultra Protect M x 21, Protector Men Día x 10 y Protector Men Noche x 20. La Rebaja no tuvo precio para cinco de ellos en ninguna recolección y Éxito para cuatro, así que con la canasta ampliada (13 comparables y estos 9, una unidad de cada uno) Olímpica es el único comercio con todos los productos: 1.081.440 el 10 nov. Comprando cada uno donde es más barato cuesta 966.320. *Verificar en: Canasta, con "Incluir los productos emparejados" activado, recolección del 10 nov; y en Equivalentes.*

2. **El buscador falla cuando la tienda usa otra palabra para el producto.** El único protector de cama de la categoría se publica como "Sabanillas TENA 8 und". La consulta "protector de cama" tiene Precision@5 de 0 con las dos estrategias: no lo encuentra entre los 5 primeros (queda en la posición 23 con TF-IDF y 20 con BM25) y devuelve protectores de incontinencia, porque ninguna de las dos estrategias conoce sinónimos. *Verificar en: Buscador, consulta "protector de cama", las dos estrategias lado a lado, 20 resultados.*

3. **La Rebaja ordena por nivel de incontinencia y no por tipo de producto; Éxito y Olímpica no ordenan.** Éxito y Olímpica ponen toda la categoría en una sola subcategoría. La Rebaja usa "incontinencia fuerte, moderada y leve": en "fuerte" quedan juntos los pañales de cinta y los Content Medical, y la ropa interior pants se reparte entre "fuerte" y "moderada". Los temas encontrados con el texto separan por tipo de producto. *Verificar en: Temas, tabla "Temas frente a las subcategorías de cada tienda".*

4. **Con una consulta mal escrita el buscador encuentra el producto y su precio más bajo por unidad.** "tena pnts ultar talla l" se busca como "tena pants ultra talla l". Las dos estrategias ponen arriba los TENA Pants Ultra talla L; entre ellos, Olímpica es la más barata por unidad (3.958,5 por unidad en el paquete de 20, frente a 4.050 en La Rebaja y 5.176,5 en el paquete de 10 de Éxito). BM25 trae la talla L de los tres comercios entre los 5 primeros; TF-IDF deja fuera la de La Rebaja y pone dos de talla M. *Verificar en: Buscador, recolección del 10 nov, consulta "tena pnts ultar talla l", las dos estrategias lado a lado.*

## Herramientas

Python 3.13 con requests (descarga), pandas y numpy (limpieza), sqlite3 (base de datos), pandera (validación), BeautifulSoup (HTML a texto), nltk (stemmer Snowball), RapidFuzz (distancia de Levenshtein), scikit-learn (TF-IDF, coseno, K-means, silueta), rank-bm25 (BM25), joblib (objetos precalculados), Streamlit (aplicación), plotly (gráficos) y pytest (pruebas). Las versiones exactas están en `requirements.txt`.

## Declaración de uso de IA

- **Herramienta:** Claude (Anthropic), como asistente de programación y redacción.
- **Para qué:** plan del taller; código de `texto.py`, `construir_indices.py`, los scripts de evaluación, las páginas nuevas, las pruebas y los cambios en `db.py`, `ui.py` y la canasta; borradores del informe y de este README.
- **Cómo se verificó:** revisé a mano los atributos de 69 anuncios, 86 pares de referencia, 30 pares que cumplen las reglas fuera de la referencia y los 24 pares propuestos que no estaban entre ellos, y la relevancia de los resultados de las consultas de evaluación (Claude señaló 10 marcas de relevancia y 3 pares incoherentes entre sí o hechos sin ver la presentación del anuncio (los pares 161-239 y 133-249 contradecían otros pares revisados), y los corregí según su recomendación; las 10 marcas de la consulta "toallas higienicas", agregada al final, las hizo Claude con el mismo criterio y las revisé por el nombre del anuncio), revisando la página y la foto de los productos cuando el texto no bastaba y el enlace funcionaba (si no, el nombre y la descripción guardados en la base); comparé spaCy y Snowball sobre frases reales del corpus antes de elegir; corrí la reconstrucción, las evaluaciones y `python -m pytest` (todas pasan) en mi equipo; recorrí las páginas de la aplicación.

## Limitaciones

- Los precios son los que mostraba cada tienda en el momento de la consulta, con las promociones de ese día. La canasta no incluye envío, mínimos de compra ni condiciones de las promociones.
- Un producto "no observado" en una ejecución no se interpreta como agotado ni como retirado.
- El texto original de cada anuncio se guarda la primera vez que aparece; si la tienda lo cambia después, el texto nuevo queda en `raw/`, no en la base.
