# Taller 1 · Comparador de precios de analgésicos, antipiréticos y antiinflamatorios

Minería de Datos (2016325) · Universidad Nacional de Colombia · Autora: Kevin Andrey Perez Olarte
Categoría 29 · Comercios: La Rebaja, Droguerías Cafam, Locatel Colombia.

## Estructura
| Archivo | Para qué sirve |
|---|---|
| `taller_1.qmd` | Documento (Quarto + Python): fuentes, limpieza, SQLite, 8 consultas SQL, 10 figuras, conclusiones. |
| `taller_1.html` | El mismo documento ya compilado (autocontenido, figuras interactivas). |
| `scraper.py` | Extracción: `ejecutar_recoleccion(modo="online"/"offline")`. Respeta robots.txt, pausa de 3 s, reintentos, copia cruda en `raw/`. |
| `procesamiento.py` | Limpieza, clasificación por principio activo, correspondencia entre comercios (`producto_id`), comparables. |
| `validacion.py` | Validación con pandera antes de insertar; lo rechazado va a `observaciones_rechazadas`. |
| `esquema.py` | Tablas, índices, vistas y descripciones de columnas. |
| `comparador_precios.sqlite` | Base de datos (1.197 observaciones; 43 presentaciones comparables). |
| `raw/` | Respuestas originales comprimidas de cada comercio (permite verificar sin conexión). |
| `preparar_base.py` | Reconstruye la base desde `raw/` y registra correcciones frente a la base original en R. |
| `generar_diccionario.py` → `diccionario_datos.md` | Diccionario de datos tomado de la base real. |
| `tests/` | Pruebas con pytest (no necesitan internet). |

## Cómo ejecutarlo
```bash
python -m venv .venv && source .venv/bin/activate      # Windows: .venv\Scripts\activate
pip install -r requirements.txt
pytest -q                                               # 12 pruebas
python -c "import scraper; print(scraper.ejecutar_recoleccion(modo='offline'))"   # reprocesa raw/ sin red
quarto render taller_1.qmd                              # requiere Quarto y Jupyter (python3)
```
- En `taller_1.qmd`, la variable `MODO_SCRAPING` vale `"offline"` (verifica que `raw/` reproduce la base entregada), `"online"` (captura NUEVA: añade una ejecución sin borrar las anteriores; tarda por las pausas de 3 s) o `"ninguno"`.
- Para tener el cambio de precios en el tiempo, ejecute `scraper.ejecutar_recoleccion()` en otra fecha y vuelva a compilar.

## Limitaciones (importante)
- Solo existe **una ejecución** (08-10-2026). La sección de cambios de precio queda con aviso hasta que haga una segunda captura en otra fecha.
- La extracción en línea (`modo="online"`) **no pudo probarse** en el entorno donde se preparó este paquete (sin acceso a los sitios); sí se verificó el procesamiento completo desde `raw/` (precios, nombres y horas idénticos para los 1.197 registros). Pruébela una vez antes de entregar.
- Los precios son los del sitio sin dirección de entrega ni envío. Nada aquí es recomendación terapéutica.
- Cambios frente al código en R (registrados en la tabla `correcciones`): Apronax «líquido gel» ya no se clasifica como tópico; subcategoría del producto = la más frecuente; `producto_id` con formato fijo; 2 registros sin precio van a `observaciones_rechazadas`.

## Declaración de uso de IA (borrador: revíselo y ajústelo a lo que usted hizo)
Se usó un asistente de IA (Claude) para portar el proyecto de R a Python, estructurar los módulos y redactar este paquete. Los datos provienen de los comercios (copias en `raw/`); no se inventó ningún valor. La autora debe revisar el código, ejecutar las pruebas y verificar los resultados antes de entregar.
