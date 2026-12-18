# Taller 3 – Costo de las internaciones por neumonía en el SUS (Brasil, 2024–2025)

**Estudiante:** Inti Abraham Olaya Quinchia · **Documento:** 1000240392
**Asignatura:** Minería de Datos (2016325), Universidad Nacional de Colombia
**Enfermedad:** Neumonía, CIE-10 **J12 a J18** (diagnóstico principal `DIAG_PRINC`)

> **Pregunta:** ¿Qué tan bien se puede predecir el costo final (`VAL_TOT`) de una internación por
> neumonía en el SUS a partir de las características del paciente, del hospital, del municipio y de
> la propia internación, y qué factores explican ese costo?

El informe completo está en [`taller_3.qmd`](taller_3.qmd) y su versión renderizada en
[`taller_3.html`](taller_3.html) (archivo autocontenido, se abre en cualquier navegador).

## Resultados principales

| Indicador | Valor |
|---|---|
| Archivos SIH-RD descargados | 648 (27 UF × 24 meses), 28,8 millones de AIH |
| Población de estudio (J12–J18) | 1.408.351 internaciones después de la limpieza |
| Modelo final | LightGBM con pérdida L1, sin variables proxy |
| **WAPE en prueba fuera de tiempo (oct–dic 2025)** | **7,94 %** (IC 95 % bootstrap: 7,80–8,07 %; meta < 15 %) |
| WAPE de la línea base (mediana por procedimiento × UCI) | 39,76 % |
| Validación cruzada aleatoria (3 pliegues) | 7,66 % ± 0,03 |

Los valores exactos, la comparación de modelos y la discusión están en el informe.

## Estructura de la carpeta

```
taller_3/
├── README.md                     este archivo
├── requirements.txt              dependencias con versiones fijas (Python 3.12)
├── taller_3.qmd                  informe principal (Quarto)
├── taller_3.html                 informe renderizado (autocontenido)
├── scripts/
│   ├── 01_descarga.py            descarga reproducible de los 648 archivos SIH-RD con PySUS
│   ├── 02_filtrar_neumonia.py    filtra J12–J18 con DuckDB sin cargar todo en memoria
│   ├── 03_fuentes_externas.py    IBGE (municipios, población), SIGTAP (procedimientos), CNES (camas)
│   ├── 04_limpieza_variables.py  calidad de datos, decodificación y construcción de variables
│   ├── 05_descriptivo.py         análisis descriptivo (tablas y figuras)
│   ├── 06_proxies.py             identificación de variables proxy del costo
│   ├── 07_modelos.py             entrenamiento, evaluación y comparación de modelos
│   ├── 08_shap.py                interpretación del modelo final con SHAP
│   ├── features.py               conjuntos de variables y partición (compartido)
│   └── estilo.py                 estilo gráfico común
├── resultados/
│   ├── tablas/                   todas las salidas numéricas (.csv / .json)
│   └── figuras/                  todas las figuras (.png)
└── data/                         (NO se sube: ignorada en .gitignore)
    ├── raw/                      648 Parquet SIH-RD  (~1,6 GB)
    ├── interim/                  neumonia_raw.parquet
    ├── external/                 IBGE, SIGTAP y CNES
    └── processed/                base limpia, modelo final y predicciones
```

## Cómo reproducir el análisis desde cero

Requisitos: Python 3.12, [Quarto](https://quarto.org) ≥ 1.4, ~3 GB libres en disco, 16 GB de RAM
y conexión a internet. Tiempo total aproximado: 1,5–2 horas (la mayor parte es la descarga).

```bash
# 1. Entorno
cd inti_abraham_olaya_quinchia/taller_3
python -m venv .venv
# Windows: .venv\Scripts\activate    | Linux/Mac: source .venv/bin/activate
pip install -r requirements.txt

# 2. Descarga de los datos (27 UF x 24 meses, 2024-2025) -> data/raw/
#    Es idempotente: si se interrumpe, vuelva a ejecutarlo y solo baja lo que falte.
python scripts/01_descarga.py --workers 8

# 3. Población de estudio y fuentes externas
python scripts/02_filtrar_neumonia.py
python scripts/03_fuentes_externas.py

# 4. Limpieza, descriptivo, proxies, modelos y SHAP (se ejecutan desde scripts/)
cd scripts
python 04_limpieza_variables.py
python 05_descriptivo.py
python 06_proxies.py
python 07_modelos.py
python 08_shap.py
cd ..

# 5. Informe
quarto render taller_3.qmd
```

El informe solo lee las tablas y figuras de `resultados/`, por lo que se puede volver a renderizar
sin repetir el modelamiento. Todas las semillas aleatorias están fijas (`SEMILLA = 2026`).

## Decisiones principales (resumen)

- **Datos:** PySUS descarga los archivos `RD{UF}{AA}{MM}` del FTP del DATASUS (ya convertidos de
  DBC a Parquet). DuckDB filtra los 28,8 millones de registros en disco y solo la población de
  estudio (≈1,4 millones de filas) se carga en memoria.
- **Población:** AIH con competencia entre 2024-01 y 2025-12 y diagnóstico principal J12–J18.
  Se excluyen J09–J11 (influenza), que es otra enfermedad aunque esté en el mismo bloque CIE-10.
- **Registros repetidos:** las internaciones largas se facturan en varias AIH con el mismo `N_AIH`
  (IDENT 1 y 5). Se suman en una sola fila para obtener el costo final de la internación.
- **Proxies eliminadas:** `VAL_SH`, `VAL_SP` (su suma es exactamente `VAL_TOT`), `VAL_UTI`,
  `VAL_UCI`, `US_TOT` (el costo en dólares), complementos `VAL_*_FED/GES`, la tarifa SIGTAP en
  reales y las unidades de facturación `QT_DIARIAS` y `DIAR_ACOM`.
- **Variables conservadas:** días de permanencia y días de UCI, que miden la atención recibida (no
  el dinero) y responden a la pregunta del taller sobre "características de la propia internación".
  El informe muestra además qué tan bien se predice el costo sin ellas (escenario al ingreso).
- **Validación:** partición fuera de tiempo (entrenamiento 2024-01..2025-06, validación
  2025-07..09, prueba 2025-10..12), más validación cruzada aleatoria e intervalos bootstrap.

## Fuentes

- DATASUS – SIH/SUS, AIH reducida (RD): <https://datasus.saude.gov.br/transferencia-de-arquivos/>
- PySUS: <https://github.com/AlertaDengue/PySUS>
- OMS – CIE-10: <https://icd.who.int/browse10/2019/en>
- SIGTAP – Tabla de procedimientos del SUS: <http://sigtap.datasus.gov.br>
- IBGE – API de localidades y SIDRA (tabla 6579, población estimada)
- CNES – Catastro Nacional de Establecimientos de Salud (LT: camas; ST: establecimientos)
