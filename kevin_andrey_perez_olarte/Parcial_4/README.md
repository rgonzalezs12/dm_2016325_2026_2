# Taller 4 · Minería de texto sobre la base del Taller 2

Minería de Datos (2016325) · UNAL · Autora: Kevin Andrey Perez Olarte · Entrega: 17-12-2026  
Extiende la app del Taller 2 (misma base SQLite: analgésicos, Cafam / La Rebaja / Locatel) con normalización de texto,
extracción de atributos por reglas, corrección de consultas, buscador (TF-IDF, BM25, caracteres, híbrido),
emparejamiento entre comercios (propuesta / validada / rechazada), temas (LSA + KMeans) y canasta con equivalentes validados.

**Documento del taller:** `taller_4.html` (fuente `taller_4.qmd`). **No se usa INVIMA ni EAN como entrada de ningún método** (el EAN solo ayudó a armar la referencia de evaluación).

## Ejecutar
```bash
py -m venv .venv                      # Windows Git Bash; en Linux/Mac: python3 -m venv .venv
source .venv/Scripts/activate         # Linux/Mac: source .venv/bin/activate
pip install -r requirements.txt
python construir_objetos.py           # opcional: ya vienen construidos en la base y en objetos/
streamlit run app.py                  # páginas nuevas: Buscador, Equivalentes, Temas; Canasta con equivalentes
pytest tests/                         # 41 pruebas (Taller 2 + Taller 4)
quarto render taller_4.qmd            # regenera el HTML (requiere Quarto)
```

## Archivos nuevos
| Archivo | Función |
|---|---|
| `texto.py` | Normalización, atributos, corrección, BM25/TF-IDF, emparejamiento, temas y métricas. |
| `construir_objetos.py` | Construye tablas de texto en la base e `objetos/indice.joblib`. |
| `paginas/buscador.py`, `equivalentes.py`, `temas.py` | Páginas nuevas; `canasta.py` incluye grupos validados. |
| `referencia/` | Etiquetas manuales: atributos (189), pares de referencia (222), 108 pares revisados, 10 consultas con relevancia y el criterio escrito antes de evaluar. |
| `tests/test_taller4.py` | Pruebas del Taller 4. |

## Resultados principales
- Emparejamiento (umbral 0,30, con reglas): precisión 0,65, exhaustividad 0,89, F1 0,75 frente a 222 pares; sin reglas la precisión es 0,24.
- Revisión manual de 108 pares propuestos fuera de la referencia: 65 correctos, 18 incorrectos, 25 inciertos.
- Buscador: BM25 mejor en 10 consultas (P@5 0,60). Temas: k = 8.
- Atributos: exactitud en el conjunto holdout (no usado para ajustar) entre 0,96 y 1,00.

## Limitaciones y pendientes (leer antes de entregar)
- Las etiquetas de `referencia/` se prepararon con ayuda de un asistente de IA. Las 189 de atributos fueron revisadas una a una y confirmadas por la autora (15-12-2026). Los 108 pares revisados también fueron confirmados por la autora; la relevancia de las 10 consultas sigue señalada como propuesta con IA. Declarar el uso de IA según la política del curso.
- Aplicación **no publicada**: falta pegar el enlace (ver sección de despliegue del Taller 2).
- La base tiene una sola ejecución completa del scraping; la segunda requiere red.
- No se incorporó retroalimentación del Taller 2 (no estaba disponible).


## Declaración de uso de inteligencia artificial
Usé un asistente de IA (Claude, de Anthropic) como apoyo: (1) guías para escribir y depurar el código; (2) revisión y modificación de textos y etiquetas de referencia para comprobar que estaban bien; (3) preparación inicial de las etiquetas manuales, que yo revisé una a una (189 de atributos y 108 pares, confirmados el 15-12-2026). La relevancia de las 10 consultas la preparó el asistente. La responsabilidad del contenido entregado es mía. — Kevin Andrey Perez Olarte

---

# Taller 2 · Aplicación web del comparador de precios (Streamlit)

Minería de Datos (2016325) · Universidad Nacional de Colombia · Autora: Kevin Andrey Perez Olarte  
Categoría 29: analgésicos, antipiréticos y antiinflamatorios · Comercios: La Rebaja, Droguerías Cafam, Locatel Colombia  
**Lenguaje de todo el proyecto (scraping, acceso a datos, aplicación y pruebas): Python.**

> **Aplicación publicada:** `PENDIENTE: pegar aquí el enlace de Streamlit Community Cloud` (ver «Despliegue»).

## Cómo ejecutarla localmente
```bash
cd taller_2
python -m venv .venv && source .venv/bin/activate        # Windows: .venv\Scripts\activate
pip install -r requirements.txt
streamlit run app.py
```
## Cómo correr las pruebas (un solo comando)
```bash
pytest tests/        # ver arriba, sin internet, con una base temporal
```

## Estructura
| Archivo | Función |
|---|---|
| `app.py` | Punto de entrada: navegación multipágina (`st.navigation`). |
| `paginas/resumen.py` | Filtros, 6 indicadores en tarjetas, 4 gráficos interactivos (plotly), tabla descargable en CSV. |
| `paginas/cambios.py` | Comparación de dos ejecuciones (subieron, bajaron, nuevos, no observados; umbral ajustable). |
| `paginas/canasta.py` | Canasta por comercio, costo mínimo y ahorro. |
| `paginas/actualizar.py` | Botón de actualización (en línea o sin conexión) con avance por comercio (`st.status`). |
| `paginas/datos.py` | Origen y calidad: ejecuciones, trazabilidad a `raw/`, disponibilidad, rechazos, correcciones. |
| `db.py` | Capa de acceso a datos: **todo el SQL**, consultas parametrizadas, conexión de solo lectura. La interfaz no tiene SQL. |
| `cache.py` | `st.cache_data` sobre `db.py`; se invalida al terminar una actualización. |
| `ui.py` | Colores fijos por comercio, formato COP/fechas, panel de filtros. |
| `scraper.py` | Extracción del Taller 1 (el botón lo **llama**, no lo copia): `ejecutar_recoleccion()`. |
| `procesamiento.py`, `esquema.py` | Limpieza/correspondencia de productos y esquema SQLite. |
| `validacion.py` | Reglas con pandera antes de insertar y validación de texto del usuario. |
| `comparador_precios.sqlite`, `raw/` | Base y copias crudas de cada captura. |
| `diccionario_datos.md` | Diccionario de cada tabla, vista y columna (`python generar_diccionario.py` lo regenera). |
| `tests/` | Pruebas con pytest. |

## Vistas SQL que usa la aplicación
- `v_observaciones`: una fila por observación válida con datos del anuncio, clasificación, correspondencia, `precio_unitario` y `disponibilidad`.
- `v_ultimo_precio`: último precio de cada anuncio de la categoría.
- `v_cambios_precio`: cambio entre observaciones consecutivas del mismo anuncio (`LAG`).
- `v_comparables`: observaciones de presentaciones presentes en los 3 comercios en la misma ejecución.
- `v_disponibilidad`: por ejecución, cada anuncio conocido como `disponible`, `agotado` o `no_observado` (un anuncio no observado **no** se interpreta como agotado ni retirado).

## Origen de los datos y reglas del Taller 2
- Todos los datos provienen de `scraper.py`; cada observación conserva su ejecución, fecha-hora y el archivo de `raw/` (`raw_clave`). La página **Origen y calidad de los datos** verifica que cada archivo exista.
- El botón de actualización llama a `scraper.ejecutar_recoleccion()`: registra una ejecución nueva, valida (pandera), inserta por comercio en una transacción con `INSERT OR IGNORE` y tolera fallas (el comercio queda `parcial`/`fallida` con su motivo y se continúa con los demás). Resumen por comercio: recolectados, nuevos, cambios de precio y no observados. El modo sin conexión reprocesa `raw/`.
- Seguridad: consultas con parámetros con nombre, texto del usuario validado (`validar_texto`, máx. 60 caracteres), sin credenciales en el repositorio (`.streamlit/secrets.toml` está en `.gitignore`; la aplicación no necesita credenciales), scraping con pausa de 3 s, *User-Agent* identificable, tope de peticiones y `robots.txt`.
- Correcciones al Taller 1 (tabla `correcciones`, 25 registros): Apronax «líquido gel» ya no se clasifica como tópico; subcategoría del producto = la más frecuente; formato fijo del `producto_id`; 2 registros sin precio van a `observaciones_rechazadas`.

## Gráfico de libre elección
«Mayores ahorros»: responde **¿en qué presentaciones vale más la pena fijarse en el comercio?** Muestra las 15 presentaciones comparables con mayor diferencia porcentual entre el comercio más caro y el más barato (con el ahorro en COP). Sirve al consumidor para saber dónde comparar importa y dónde casi no.

## Hallazgos (ejecución `20261008T123757`, capturada el 08/10/2026)
Verificables en la aplicación (página **Resumen**, ejecución 08/10/2026, y página **Canasta**):
1. **El comercio más barato cambia según el producto.** De las 43 presentaciones comparables, Locatel fue la más barata en 21, La Rebaja en 14 y Cafam en 8. Mirar solo un comercio no basta.
2. **La diferencia típica es pequeña pero hay casos grandes.** La mediana del ahorro de elegir el comercio más barato es 8,5 %; el máximo es 28,4 % ($2.100) en Acetaminofén AG jarabe 60 mL, y otros casos superan 23 % (Crema Forz 30 g, Diclofenaco Genfar gel 50 g). Gráfico «Mayores ahorros».
3. **Repartir la compra ahorra poco.** Una unidad de cada una de las 43 presentaciones cuesta $1.249.830 en Locatel, $1.286.920 en Cafam y $1.288.280 en La Rebaja; comprando cada una donde es más barata baja a $1.214.425 (2,8 % menos que el comercio más barato). Seleccione las 43 en la página **Canasta**. No incluye envío.
4. **Precio por unidad:** en *Precio por unidad* (pestaña de gráficos) puede verse, por unidad de mL, g o unidad, cuál comercio cobra menos por cada presentación sin mezclar unidades.

*Límite:* los hallazgos se basan en **una sola ejecución**; no hay evidencia de cambios de precio en el tiempo hasta que se haga una segunda captura (ver «Estado actual»).

## Estado actual y limitaciones (léalo antes de entregar)
- **Falta la segunda ejecución.** El enunciado exige al menos dos ejecuciones completas en fechas distintas. La base solo tiene la del Taller 1 (08/10/2026). Para tenerla: `streamlit run app.py` → *Actualizar datos* → modo **En línea** (o `python -c "import scraper; scraper.ejecutar_recoleccion()"`). Las observaciones nuevas se agregan sin borrar las anteriores y las páginas *Cambios de precio* y la serie de evolución se completan solas. Ese paso requiere acceso a los sitios y **no pudo realizarse al preparar este paquete**.
- La extracción en línea no se probó contra los sitios reales en el entorno de preparación; sí se probó el flujo completo sin conexión desde `raw/` (no duplica observaciones).
- En Streamlit Community Cloud los comercios suelen bloquear el scraping; la aplicación lo informa y ofrece el modo sin conexión. Las plataformas gratuitas **no conservan los cambios de la base al reiniciarse**.
- No se recibió retroalimentación del Taller 1; solo se registraron las correcciones listadas arriba.

## Despliegue (Streamlit Community Cloud)
1. Suba la carpeta del proyecto a un repositorio de GitHub (la base y `raw/` pesan menos de 100 MB cada archivo).
2. En share.streamlit.io: *New app* → repositorio, rama, archivo principal `taller_2/app.py` (o `app.py` si la subcarpeta es la raíz).
3. No hay secretos que configurar. Si algún día los hubiera, van en *Advanced settings → Secrets*, nunca en el repositorio.
4. Pegue el enlace al inicio de este README y verifique filtros, indicadores, gráficos, tabla, canasta y comparación de ejecuciones en la versión publicada.

## Declaración de uso de IA (borrador: revíselo y ajústelo a lo que usted hizo)
- **Herramienta:** Claude (Anthropic).
- **Para qué:** portar el proyecto de R a Python, escribir `db.py`, la aplicación Streamlit, las pruebas y este README.
- **Cómo se verificó:** `pytest tests/` (16 pruebas con base temporal), ejecución de cada página con el arnés de pruebas de Streamlit, comparación de los resultados de la aplicación con consultas SQL directas sobre la base, y reprocesamiento de `raw/` sin conexión para confirmar que reproduce la base. Los datos provienen del scraper; no se digitó ni simuló ningún precio.
- La autora debe leer y poder explicar el código antes de entregarlo.
