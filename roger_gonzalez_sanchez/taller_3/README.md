# Taller 3: costo de las internaciones por hiperplasia de próstata (CIE-10 N40) en el SUS

Minería de Datos (2016325), Universidad Nacional de Colombia.

Pregunta: ¿qué tan bien se puede predecir el costo final (`VAL_TOT`) de una internación por
hiperplasia de la próstata en el SUS, con las características del paciente, del hospital, del
municipio y de la internación, y qué factores explican ese costo?

- Población: internaciones del SIH-RD con `DIAG_PRINC` N40, 27 estados, competencias 2024-01 a 2025-12.
- Modelos: mediana por procedimiento (línea base), regresión lineal (log), Random Forest (log) y LightGBM (L1).
- Meta: WAPE < 15 % en un conjunto de prueba, sin variables que contengan el costo.
- Interpretación: SHAP (TreeSHAP exacto con `shapviz`).

## Estructura

```
taller_3/
├── README.md
├── taller_3.qmd              # informe principal (Quarto)
├── taller_3.html             # informe renderizado
├── taller_3.Rproj            # proyecto de RStudio (fija el directorio de trabajo)
├── renv.lock                 # versiones fijas de los paquetes (lo crea 00_instalar_paquetes.R)
├── run_all.R                 # corre todo en orden y renderiza
├── insumos/
│   └── diccionario_sih_rd.csv
├── R/
│   ├── 00_configuracion.R    # paquetes, rutas, constantes, listas de variables
│   ├── 00_instalar_paquetes.R
│   ├── funciones.R           # decodificación, métricas, preparación para modelos
│   ├── 01_descarga_sih.R     # descarga reproducible (648 archivos, reanudable)
│   ├── 02_fuentes_externas.R # CNES-LT, IBGE, SIGTAP
│   ├── 03_calidad_limpieza.R
│   ├── 04_construccion_variables.R
│   ├── 05_proxies.R
│   ├── 06_descriptivo.R
│   ├── 07_modelos.R
│   └── 08_shap.R
├── outputs/                  # SÍ va al repositorio: solo agregados
│   ├── figuras/  tablas/  resumenes/
└── data/                     # NO va al repositorio (.gitignore)
    ├── crudos_n40/  externos/  procesados/  modelos/
```

## Cómo reproducir

Requisitos: R ≥ 4.3, RStudio reciente (trae Quarto) y unos 5 GB libres en disco. En Linux,
`lightgbm` y `arrow` se compilan, lo que tarda; en Windows y macOS hay binarios.

1. Abrir `taller_3.Rproj` en RStudio.
2. Instalar los paquetes (una sola vez):
   ```r
   source("R/00_instalar_paquetes.R")
   ```
   Si `renv.lock` existe, instala exactamente esas versiones; si no, lo crea.
3. Correr todo:
   ```r
   source("run_all.R")
   ```
   O, paso a paso, los scripts `R/01` a `R/08` en orden.
4. Renderizar `taller_3.qmd` con el botón **Render** (o `quarto render taller_3.qmd`).

| Paso | Qué hace | Tiempo aproximado |
|---|---|---|
| 01 | Descarga 27 UF × 24 meses y guarda solo N40 | 1 a 4 horas (depende del FTP del DATASUS) |
| 02 | CNES-LT, población IBGE, nombres SIGTAP | 5 a 15 min |
| 03-06 | Limpieza, variables, proxies, descriptivo | minutos |
| 07 | Grilla, validación cruzada, 4 modelos, validación temporal | 10 a 30 min |
| 08 | SHAP | 1 a 2 min |

## Decisiones principales

- **Memoria**: se descarga un archivo UF-mes a la vez, se filtra N40 de inmediato y se guarda en Parquet.
  El script registra cada archivo en `data/log_descarga.csv` y, si se interrumpe, continúa donde quedó.
- **Duplicados**: los reenvíos idénticos de la misma AIH se cuentan una vez; los tramos de una misma
  internación (continuación o larga permanencia) se consolidan sumando el valor.
- **Proxies eliminados**: `VAL_SH`, `VAL_SP`, `VAL_UTI`, `VAL_UCI`, `US_TOT`, complementos FED/GES,
  componentes históricos, `QT_DIARIAS` y `DIAR_ACOM`. Se conserva el procedimiento realizado (no contiene
  dinero) y no se incorpora la tarifa SIGTAP (sería el precio).
- **Extremos**: se conservan; la pérdida L1 es robusta y el error se reporta por subgrupo.

## Problemas frecuentes

- *`fetch_datasus` falla o tarda mucho*: el FTP del DATASUS es inestable. Vuelva a correr `01_descarga_sih.R`;
  retoma los archivos pendientes. Algunas redes (por ejemplo, la de la universidad) bloquean FTP: pruebe desde otra red.
- *Faltan archivos al final*: `outputs/tablas/calidad_completitud_archivos.csv` lista cuáles. Repita el paso 01.
- *CNES, IBGE o SIGTAP no descargan*: el análisis sigue sin esas variables (quedan como NA). Para SIGTAP puede
  descargar a mano la "Tabela Unificada" (zip) en <http://sigtap.datasus.gov.br> y dejarla en `data/externos/`.

## Fuentes

- DATASUS, SIH-RD: <https://datasus.saude.gov.br/transferencia-de-arquivos/>
- OMS, CIE-10 (N40): <https://icd.who.int/browse10/2019/en#/N40>
- SIGTAP: <http://sigtap.datasus.gov.br>
- microdatasus: <https://github.com/rfsaldanha/microdatasus>
- IBGE, API de agregados: <https://servicodados.ibge.gov.br/api/docs/agregados?versao=3>
