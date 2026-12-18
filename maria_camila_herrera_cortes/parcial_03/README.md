# Taller 3 — Predicción del costo de internaciones por EPOC (J44) en el SUS

**Asignatura:** Minería de Datos (2016325), Universidad Nacional de Colombia
**Autora:** María Camila Herrera Cortés

Predicción de `VAL_TOT` (costo total pagado por el SUS) de las internaciones con
diagnóstico principal CID-10 `J44` (EPOC) en Brasil, 2024-2025, con datos del
SIH-RD / DATASUS. Modelo final: XGBoost (WAPE de 10,3 % en el conjunto de prueba
temporal, oct-dic 2025), interpretado con SHAP.

## Requisitos

- R 4.6.x y RStudio (o Quarto CLI para renderizar el informe)
- Conexión a internet estable (la descarga son 648 archivos del FTP de DATASUS)
- ~13 GB de RAM recomendados; ~ varias horas para la descarga completa
- Dependencias con versiones fijas en `renv.lock`

## Cómo reproducir

Desde la carpeta `taller_3/` (raíz del proyecto de RStudio):

```r
install.packages("renv")
renv::restore()          # instala las versiones exactas de los paquetes
```

Ejecuta los scripts **en este orden**:

| Paso | Script | Qué hace | Salida principal |
|---|---|---|---|
| 1 | `R/01_descarga_sih.R` | Descarga SIH-RD (27 UF × 24 meses), filtra J44 y guarda un Parquet por archivo; se puede relanzar y retoma lo que falta | `data/raw_parquet/`, `data/conteo_j44_uf_mes.csv` |
| 2 | `R/02_auditoria_calidad.R` | Auditoría de calidad con SQL (DuckDB) | `outputs/auditoria/*.csv` |
| 3 | `R/02b_limpieza_sih.R` | Limpieza y deduplicación | `data/processed/sih_j44_limpio.parquet` |
| 4 | `R/03_ingenieria_variables.R` | Variables derivadas; integra IBGE (población) y CNES (hospitales) | `data/processed/sih_j44_features.parquet` |
| 5 | `R/04_auditoria_proxies.R` | Identificación de variables proxy del costo | `outputs/proxies/*.csv` |
| 6 | `R/05_analisis_descriptivo.R` | Análisis descriptivo | `outputs/descriptivo/`, `outputs/figures/` |
| 7 | `R/06_modelamiento.R` | Partición temporal, entrenamiento y comparación de modelos | `outputs/modelos/` |
| 8 | `R/07_shap.R` | Interpretación con SHAP (`shapviz`) | `outputs/shap/`, `outputs/figures/07_*.png` |

Finalmente, renderiza el informe:

```bash
quarto render taller_3.qmd
```

El informe (`taller_3.html`) lee los resultados guardados en `outputs/`.

## Datos

Los datos descargados **no se incluyen** en el repositorio (`data/` está en
`.gitignore`). Se obtienen con el script del paso 1 desde
<https://datasus.saude.gov.br/transferencia-de-arquivos/>. Las fuentes
externas (IBGE/SIDRA y CNES) se descargan por los scripts del paso 4.

## Estructura

```
taller_3/
├── R/                # scripts numerados (pasos 1 a 8)
├── outputs/          # tablas y figuras generadas
├── taller_3.qmd      # informe
├── taller_3.html     # informe renderizado
├── renv.lock         # versiones fijas de los paquetes
└── README.md
```

## Notas

- `DIAS_PERM` y `UTI_MES_TO` se conservan como predictores (no monetarios), pero
  solo se conocen al egreso: el modelo es *ex post* (ver el informe, sección de proxies).
- Los componentes monetarios (`VAL_SH`, `VAL_SP`, `VAL_UTI`, `US_TOT`, etc.) se
  eliminan por reconstruir `VAL_TOT`.
