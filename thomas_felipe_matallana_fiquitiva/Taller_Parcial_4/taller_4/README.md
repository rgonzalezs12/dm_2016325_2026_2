# Taller 4 · Comparador de higiene corporal

**Thomas Felipe Matallana Fiquitiva** · Minería de Datos 2016325 · Universidad Nacional de Colombia · 2026-2

**Aplicación en Streamlit** · Pendiente de publicación.

[Informe en HTML](taller_4.html) · [Cuaderno ejecutado](taller_4.ipynb) · [Pruebas](tests/)

El comparador permite buscar jabones, geles de ducha, desodorantes y talcos en Cafam, Colsubsidio y La Rebaja. A las funciones del Taller 2 se suman la recuperación de texto con TF-IDF y BM25, el emparejamiento entre tiendas y la agrupación por temas. Los precios en COP corresponden a capturas del 10 de octubre al 9 de noviembre de 2026.

## Ejecución local

Desde la carpeta que contiene `app.py`, utiliza Python 3.12 de 64 bits. En PowerShell puedes crear el entorno y abrir la aplicación con los modelos incluidos.

```powershell
py -3.12 -m venv .venv
.\.venv\Scripts\python.exe -m pip install -r requirements.txt
.\.venv\Scripts\python.exe -m streamlit run app.py
```

Si el navegador no se abre, copia la dirección local que indica Streamlit. Detén el servidor con Ctrl+C. En macOS o Linux, crea el entorno con `python3.12 -m venv .venv` y usa `.venv/bin/python` en los demás comandos.

## Reconstrucción y pruebas

Con la aplicación cerrada, reconstruye los modelos y las tablas de texto desde SQLite con un solo comando. La reconstrucción mantiene las anotaciones de los registros que siguen en la muestra y genera los CSV de diagnóstico en `artifacts/`. No consulta las tiendas.

```powershell
.\.venv\Scripts\python.exe build_artifacts.py
```

Para ejecutar las pruebas, validar las tres muestras, auditar el histórico y regenerar el cuaderno y el HTML, ejecuta en ese orden los siguientes comandos.

```powershell
.\.venv\Scripts\python.exe -m pytest -q tests
.\.venv\Scripts\python.exe comprobar_revision.py
.\.venv\Scripts\python.exe verificar.py
.\.venv\Scripts\python.exe render_informe.py
```

El archivo de entrada en Streamlit Community Cloud es `thomas_felipe_matallana_fiquitiva/taller_4/app.py`. Usa Python 3.12. El almacenamiento del servidor puede reiniciarse. Descarga las revisiones que quieras conservar antes de volver a desplegar.

## Hallazgos

1. **BM25 recupera mejor los paquetes.** En «Buscador de texto», restablece los filtros y busca `jabon x 3 110 g` con cinco resultados. BM25 encuentra cinco paquetes de la presentación solicitada y TF-IDF encuentra tres. En las ocho consultas, la precisión media en los primeros cinco puestos es 0,70 y 0,60, respectivamente.
2. **La búsqueda puede confundir un ingrediente con su ausencia.** En `desodorante sin aluminio`, ambos métodos ubican en segundo lugar un producto cuya ficha incluye clorhidróxido de aluminio. En «Revisión manual» se puede consultar el criterio aplicado a este resultado.
3. **Una presentación adicional amplía la canasta a nueve productos.** En «Mi carrito», elige el 9 de noviembre y añade todas las presentaciones validadas. Con una unidad por producto, el total es 179.500 COP en Colsubsidio, 182.300 COP en La Rebaja y 189.050 COP en Cafam. Dividir la compra ahorra 1.150 COP frente a Colsubsidio antes de transporte.
4. **Los temas reúnen artículos de secciones diferentes.** En «Temas descubiertos», sin filtros, el grupo de jabones reúne 110 anuncios. La Rebaja aporta 53, de los cuales 11 están en jabón líquido corporal y 42 en la sección general de jabones.

## Evaluación y datos

El estudiante realizó la revisión inicial, contrastó las correcciones asistidas con las fichas y confirmó las decisiones finales. Los [criterios de relevancia](criterios_consultas.csv) y los [resultados por posición](resultados_consultas.csv) permiten contrastar las decisiones con los textos originales.

| Muestra | Decisiones confirmadas |
|---|---|
| [Consultas](evaluacion_consultas.csv) | Ocho consultas, dos estrategias y cinco posiciones. De 70 resultados se aceptaron 52 y se rechazaron 18. Las diez posiciones vacías cuentan como cero. |
| [Atributos](evaluacion_atributos.csv) | Cinco atributos en 24 anuncios comparables y 30 adicionales. `__AUSENTE__` indica ausencia confirmada en la ficha. |
| [Pares](evaluacion_pares.csv) | De 30 pares adicionales se validaron 27 y se rechazaron 3. La decisión se registra en SQLite. |

La aplicación y el cuaderno comparten las funciones de `texto.py`. Los modelos precalculados están en `artifacts/modelos.joblib` y los resultados de la construcción en `artifacts/informe_datos.json`. La base `comparador_precios.sqlite` conserva las 4.721 observaciones del histórico.

Para repetir una captura sin conexión, abre «Actualizar datos» y selecciona «Reprocesar respuestas archivadas». La aplicación lee directamente `legado/capturas.zip`, que reúne las páginas de productos, sus metadatos y los manifiestos de siete ejecuciones. Las rutas `raw/…` de SQLite corresponden a rutas internas del archivo. Las respuestas se distribuyen sin los valores firmados de `PriceToken`. Las huellas SHA-256 permiten verificar su integridad. Las capturas en línea posteriores se guardan localmente en `raw/`.
