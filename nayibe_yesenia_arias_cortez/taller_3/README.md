# Taller 3 · Costo de las internaciones por insuficiencia cardíaca (CID I50) en el SUS

Minería de Datos (2016325) · Nayibe Yesenia Arias Cortez

Pregunta: ¿qué tan bien se puede predecir el costo final (`VAL_TOT`) de una internación por
insuficiencia cardíaca en el SUS y qué factores explican ese costo?

## Requisitos

- R ≥ 4.3 y Quarto
- Paquetes: se instalan con `renv` desde `renv.lock` (versiones fijas)

```r
install.packages("renv")
renv::restore()          # instala las versiones de renv.lock
```

`renv.lock` fija R 4.6.2 y los 76 paquetes que usan los scripts y el informe (con sus
dependencias), entre ellos `microdatasus` 3.0.0 desde GitHub (rfsaldanha, commit `7109ec2`),
`lightgbm` 4.7.0, `arrow` 26.0.1.1 y `data.table` 1.18.6.1. Se generó leyendo las dependencias del
código, sin activar `renv` en la carpeta (`.renvignore` excluye `data/`, `figuras/` y
`referencias/` de esa lectura). Para regenerarlo:

```r
lf <- renv::lockfile_create(type = "implicit", project = ".")
renv::lockfile_write(lf, file = "renv.lock")
```

## Cómo reproducir todo

Todos los comandos se ejecutan desde la carpeta `taller_3/`.

| Paso | Script | Lee | Escribe |
|---|---|---|---|
| 1 | `01_descarga.R` | DATASUS (FTP) | `data/raw_i50/*.parquet`, `data/log_descarga.csv` |
| 2 | `02_limpieza.R` | `data/raw_i50/`, `data/log_descarga.csv` | `data/i50_limpio.parquet`, `data/i50_proxies.parquet`, `data/limpieza/*.csv` |
| 3 | `03_variables.R` | `data/i50_limpio.parquet`, `data/i50_proxies.parquet`, CNES-LT e IBGE | `data/i50_modelo.parquet`, `data/externos/`, `data/variables/*.csv` |
| 4 | `04_descriptivo.R` | `data/i50_modelo.parquet`, `data/i50_limpio.parquet`, `data/limpieza/perfil_columnas.csv`, población IBGE | `data/descriptivo/*.csv`, `figuras/04_*.png` |
| 5 | `05_modelos.R` | `data/i50_modelo.parquet`, `data/variables/conjuntos_variables.csv` | `data/modelos/*` (métricas, predicciones de test, modelo final), `figuras/05_*.png` |
| 6 | `06_shap.R` | `data/modelos/lgb_final.txt`, `insumos_shap.rds`, `te_hosp.parquet`, `data/i50_modelo.parquet` | `data/shap/*.csv`, `data/shap/shap_muestra.parquet`, `figuras/06_*.png` |
| 7 | `taller_3.qmd` | salidas anteriores | `taller_3.html` |

### Paso 1: descarga

```bash
Rscript 01_descarga.R AC 2024 1   # prueba con un solo archivo (Acre, enero 2024)
Rscript 01_descarga.R             # los 648 archivos (27 UF × 24 meses, 2024-2025)
```

- Descarga el SIH-RD de un UF-mes a la vez, filtra `DIAG_PRINC` que empieza por `I50` y guarda
  solo eso en `data/raw_i50/RD_<UF>_<año>_<mes>.parquet`. Los archivos completos no se guardan.
- Cada intento queda en `data/log_descarga.csv` (uf, año, mes, filas totales, filas I50, estado,
  fecha). Con ese registro se demuestra que están los 27 × 24 archivos.
- Si se interrumpe, basta con volver a ejecutarlo: salta los archivos ya descargados y reintenta
  los que fallaron. Al final imprime cuántos de los 648 están completos.
- Tarda varias horas, según la conexión y la carga del FTP de DATASUS.

### Paso 2: limpieza

```bash
Rscript 02_limpieza.R                     # imprime en consola cada control
mkdir -p data/limpieza && Rscript 02_limpieza.R > data/limpieza/02_limpieza.out 2>&1   # o guardando la salida
```

- Verifica que estén los 27 UF × 24 meses (último intento de cada UF-mes en el log y conteo real
  de filas de cada Parquet).
- Perfila las 114 columnas y elimina las vacías, constantes, casi constantes e identificadores
  (`data/limpieza/perfil_columnas.csv`).
- Tipa y decodifica las categóricas, calcula la edad en años, revisa la coherencia de fechas,
  consolida las AIH de larga permanencia en una fila por `N_AIH` y excluye las AIH con costo cero.
- Guarda `data/i50_limpio.parquet` (una fila por AIH, **sin** variables proxy del costo) y
  `data/i50_proxies.parquet` (solo para mostrar la evidencia de las proxies en el paso 3).
- Cada decisión, con su evidencia, está en `DECISIONES.md`.

### Paso 3: variables y proxies

```bash
Rscript 03_variables.R > data/variables/03_variables.out 2>&1
```

- Fija la partición train/test (80/20, estratificada por decil de `VAL_TOT`, semilla 2016325)
  antes de cualquier ajuste.
- Construye las variables nuevas: grupos de edad, mes y día de la semana, internación fuera del
  municipio, diagnósticos secundarios y comorbilidades, procedimiento agrupado, UCI, perfil del
  hospital (con train), camas del CNES y población del IBGE.
- Descarga una sola vez el CNES-LT de diciembre de 2024 (27 archivos pequeños, con `microdatasus`)
  y la población municipal 2024 de la API del IBGE a `data/externos/`. Si se corta, se retoma.
- Muestra la evidencia de las proxies del costo (relaciones exactas, correlaciones y modelo con y
  sin cada variable, evaluado dentro de train) y guarda la decisión en `data/variables/`.
- Guarda `data/i50_modelo.parquet` con dos conjuntos de predictores, "ingreso" y "alta",
  sin ninguna variable en dinero. Tarda unos 5 minutos la primera vez.

### Paso 4: análisis descriptivo

```bash
Rscript 04_descriptivo.R > data/descriptivo/04_descriptivo.out 2>&1
```

- Conteos por año, mes (de competencia y de internación), estado y región, con tasas por
  100.000 habitantes; perfil por sexo, edad, raza o color, carácter de la internación y
  especialidad de la cama; y faltantes. Todo esto con la población completa.
- Distribución de `VAL_TOT` (tendencia central, dispersión, asimetría, extremos y concentración
  del gasto) y costo según estado, hospital, UCI, días de permanencia y desenlace, **solo con
  train**, para no filtrar información del test.
- Tablas en `data/descriptivo/` y 12 figuras en `figuras/04_*.png`. Tarda menos de 30 segundos.

### Paso 5: modelos

```bash
Rscript 05_modelos.R > data/modelos/05_modelos.out 2>&1
```

- Requiere el paquete `lightgbm` (CRAN).
- Todas las decisiones (modelo, hiperparámetros, iteraciones, retransformación) se toman con una
  validación **dentro de train** (80 % ajuste / 20 % validación). El test se usa una sola vez, al final.
- El hospital (`CNES`) entra como *target encoding* fuera de pliegue (5 pliegues), calculado solo con train.
- Compara dos líneas base, regresión lineal de log(`VAL_TOT`) y LightGBM (log con error cuadrático
  y error absoluto en reales), con los conjuntos "al alta" (modelo final) y "al ingreso".
- Guarda métricas de validación y de test (con IC 95 % bootstrap del WAPE), error por grupo,
  calibración, predicciones de test, el modelo final (`data/modelos/lgb_final.txt`) y los insumos
  para SHAP. Tarda unos 20 minutos (el binario de `lightgbm` de CRAN para macOS usa un solo hilo).

### Paso 6: SHAP

```bash
Rscript 06_shap.R > data/shap/06_shap.out 2>&1
```

- Calcula los valores SHAP exactos del modelo final (TreeSHAP de LightGBM,
  `predict(type = "contrib")`, sin paquetes extra) para una muestra aleatoria de 5.000 AIH de
  test (semilla 2016325). Comprueba que el modelo reproduce la predicción de `05_modelos.R` y que
  base + Σ SHAP = predicción.
- Importancia global (por variable y por grupo), beeswarm, dependencia (días de UCI, días de
  permanencia, hospital, edad), pendiente de la UCI por día frente a la tarifa, y explicación de
  una AIH de costo alto y una de costo bajo.
- Tarda unos 10 minutos la primera vez; después reutiliza `data/shap/shap_muestra.parquet` y
  rehace tablas y figuras en segundos (`Rscript 06_shap.R recalcular` ignora esa caché).

### Paso 7: informe

```bash
LANG=es_ES.UTF-8 LC_ALL=es_ES.UTF-8 quarto render taller_3.qmd
```

- `taller_3.qmd` no recalcula nada: lee las tablas de `data/limpieza/`, `data/variables/`,
  `data/descriptivo/` y `data/modelos/` y las figuras de `figuras/`, así que cada número del
  informe sale de los scripts 1 a 6. Genera `taller_3.html` autocontenido (figuras incluidas).
- El locale UTF-8 hace falta si R arranca con locale "C" (los nombres de columnas llevan tildes).
  Desde RStudio basta con el botón *Render*. Si `quarto` no está en el PATH, RStudio trae uno en
  `/Applications/RStudio.app/Contents/Resources/app/quarto/bin/quarto`.

## Datos

`data/` es solo local y está en `.gitignore`: los datos descargados **no** se suben al
repositorio, y ningún archivo del repositorio pasa de 100 MB.

## Decisiones

Todas las decisiones de datos y modelado, con su evidencia, están en `DECISIONES.md`.
