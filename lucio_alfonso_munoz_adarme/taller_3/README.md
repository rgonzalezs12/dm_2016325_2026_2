# Taller 3: costo de las internaciones por obesidad en el SUS

Lucio Alfonso Muñoz Adarme

Modelo que predice el costo final de cada internación por obesidad pagada por el Sistema Único de Salud (SUS) de Brasil en 2024 y 2025, a partir de los microdatos públicos del DATASUS, y explica qué determina ese costo.

- **Enfermedad:** obesidad, CID-10 **E66** como diagnóstico principal (`DIAG_PRINC`)
- **Datos:** SIH-RD (AIH reducida) de los 27 estados, de enero de 2024 a diciembre de 2025 (648 archivos), descargados con PySUS. Fuentes adicionales: camas de cada hospital (CNES-LT, con PySUS) y población de cada municipio (IBGE)
- **Lenguaje:** Python. El documento principal es `taller_3.qmd` (Quarto) y su versión renderizada `taller_3.html`
- **Variable objetivo:** `VAL_TOT`, valor total en reales que el SUS pagó por la internación. Se busca un WAPE menor al 15 % en un conjunto de prueba, sin variables que contengan o reconstruyan el costo.

## Reproducir el análisis

Se necesita **Python 3.13**: `pyreaddbc`, que PySUS usa para leer los archivos `.dbc` de DATASUS, todavía no tiene instalador para Python 3.14 en Windows. Para generar el documento hace falta Quarto (https://quarto.org/docs/get-started/).

### 1. Dependencias

Desde la carpeta del taller:

```
pip install -r requirements.txt
```

### 2. Scripts

```
python descarga.py
python calidad.py
python variables.py
python descriptivo.py
python modelos.py
python interpretacion.py
quarto render taller_3.qmd
```

| Script | Qué hace | Qué deja |
|---|---|---|
| `descarga.py` | Descarga los 648 archivos del SIH-RD filtrados a E66, el CNES-LT de diciembre de 2025 y la población del IBGE | `datos/` y `resultados/descarga_manifiesto.csv` |
| `calidad.py` | Limpieza: columnas, códigos, edad, fechas, AIH repetidas y costos | `datos/procesados/base_limpia.parquet` y `calidad_*.csv` |
| `variables.py` | Construye las variables e identifica las proxies del costo | `base_analitica.parquet`, `variables_*.csv`, `proxies_*.csv` y `diccionario_datos.md` |
| `descriptivo.py` | Tablas y figuras descriptivas | `desc_*.csv` y `desc_*.png` |
| `modelos.py` | Validación cruzada, afinamiento, prueba, bootstrap, subgrupos y validación temporal | modelos en `datos/modelos/` y `mod_*` |
| `interpretacion.py` | Valores SHAP y sus gráficos | `shap_*.csv` y `shap_*.png` |

Cada script lee lo que dejó el anterior. Las tablas quedan en `resultados/tablas/` y las figuras en `resultados/figuras/`; el documento las lee de ahí.

Cada archivo del SIH-RD se filtra apenas se descarga: se lee por partes, se guardan solo las internaciones con diagnóstico principal E66 en `datos/sih_e66/` y se borra el archivo completo. Cada archivo queda anotado en `resultados/descarga_manifiesto.csv` con su número de filas y las de obesidad. PySUS descarga desde su espejo de los archivos de DATASUS.

## Estructura

```
taller_3.qmd                documento principal (Quarto)
taller_3.html               documento renderizado
descarga.py                 descarga reproducible: SIH-RD con PySUS (filtro E66), CNES-LT e IBGE
calidad.py                  completitud, perfil de columnas, decodificación, edad, fechas,
                            AIH repetidas y costos nulos o extremos
variables.py                construcción de variables, diccionario de datos e
                            identificación de las variables proxy del costo
descriptivo.py              tablas y figuras del análisis descriptivo
modelos.py                  validación cruzada, afinamiento, prueba, bootstrap, subgrupos,
                            validación temporal y conjuntos de variables
interpretacion.py           valores SHAP: importancia, beeswarm, dependencia y casos
comun.py                    WAPE, partición, matriz de variables, modelos y estilo de gráficos
config.py                   rutas, periodo, estados, enfermedad, parámetros y tablas de
                            códigos de DATASUS, geografía y CID-10
diccionario_datos.md        variables de la base analítica (se genera con variables.py)
diccionario_sih_rd.csv      las 114 variables originales del SIH-RD
procedimientos_sigtap.csv   nombres de los procedimientos que aparecen en la base
resultados/                 manifiesto de la descarga, tablas (csv) y figuras (png)
requirements.txt            dependencias con versiones fijas
datos/                      datos descargados y procesados (no se sube: .gitignore)
```

## Decisiones principales

- **Población:** internaciones con diagnóstico principal E66 en los archivos de competencia de enero de 2024 a diciembre de 2025 de los 27 estados. La unidad de análisis es la internación (número de AIH)
- **Costos:** se eliminan los valores faltantes, cero o negativos
- **Proxies:** se eliminan todas las variables que son dinero o cantidades pagadas (`VAL_SH`, `VAL_SP`, `VAL_UTI`, complementos, `US_TOT`, `QT_DIARIAS`, `DIAR_ACOM`) y se conservan la estancia, los días de UCI y el procedimiento realizado, que describen la internación; el documento informa también el modelo sin ellas y el que solo usa lo que se sabe al ingreso
- **Evaluación:** 80 % entrenamiento y 20 % prueba con semilla fija (2016325); los modelos se comparan con validación cruzada de 5 pliegues dentro del entrenamiento y la prueba se usa una sola vez

## Resultados

- **Datos:** se procesaron los 648 archivos (28,8 millones de internaciones de todas las causas). Quedaron 34.303 internaciones por obesidad, que le costaron al SUS R$ 242,2 millones en los dos años. El 74 % son cirugías bariátricas y el 13 % cirugías plásticas después de la bariátrica
- **Costo:** mediana de R$ 6.170 y media de R$ 7.060. Lo que más lo separa es la financiación: las internaciones del subtipo FAEC 040080, que traen un complemento federal, cuestan en mediana R$ 12.295, el doble que el resto de las cirugías bariátricas
- **Proxies:** `VAL_SH + VAL_SP + complementos` reproduce `VAL_TOT` al centavo en el 100 % de los casos. Con las variables de pago el WAPE caería a 0,2 %; todas se eliminaron
- **Modelo final:** LightGBM afinado, elegido por validación cruzada de 5 pliegues (WAPE 2,48 %). En prueba tiene un **WAPE de 2,27 %** (intervalo bootstrap del 95 %: 2,09 % a 2,45 %), y se cumple la meta del 15 %
- **Anticipación:** con solo lo que se sabe al autorizar la internación, el WAPE en prueba es de 7,2 %
- **Advertencia:** entrenado solo con 2024, predice 2025 con un WAPE de 20,8 %, porque cambiaron las reglas de los complementos federales. Hay que reentrenarlo cuando cambie la política de pagos
- **SHAP:** el procedimiento realizado (50 % del peso) y el subtipo de financiación (28 %) explican la mayor parte; luego el hospital, la UCI y el año. Las características del paciente casi no pesan

El tiempo de ejeucioón de los scripts de `calidad.py` a `interpretacion.py` toma entre 10 y 30 minutos en total; la mayor parte es `modelos.py` y la descarga toma unos 18 minutos.

