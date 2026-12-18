# Taller 3 — Costo de las internaciones por cáncer de mama en el SUS

**Curso:** Minería de Datos (2016325) — Universidad Nacional de Colombia  
**Estudiante:** Carlos Ernesto Araujo Romero  
**Enfermedad:** cáncer de mama — CIE-10 **C50** (C50.0 a C50.9)  
**Datos:** SIH-RD del DATASUS, 27 estados × 24 meses (2024-2025)  
**Documento:** [`taller_3.html`](taller_3.html)  
**Lenguaje:** R 4.3.3

---

## 1. Qué hace el trabajo

1. Descarga los 648 archivos del SIH-RD (AIH reducida) de todos los estados de Brasil para 2024 y 2025.
2. Filtra las internaciones con diagnóstico principal C50 y construye la base de estudio.
3. Depura edades, fechas, duplicados y costos; documenta cada decisión.
4. Identifica y excluye las variables proxy del costo (`VAL_*`, `US_TOT`, `TOT_PT_SP`).
5. Describe la población y el costo por año, estado, región, edad, sexo, UCI y estancia.
6. Entrena y compara **XGBoost** y **Random Forest** para predecir `VAL_TOT`.
7. Interpreta el modelo final con **SHAP**: importancia global, beeswarm, dependencia y dos casos individuales.
8. Renderiza el informe en `taller_3.html`.

## 2. Resultados principales

| Modelo | WAPE | MAE (R$) | R² |
|---|---|---|---|
| XGBoost | 18,92 % | 535 | 0,797 |
| Random Forest | 19,18 % | 542 | 0,833 |
| Mediana del entrenamiento | 71,44 % | 2.018 | -0,028 |

- Internaciones C50 depuradas: **189.762**.
- Costo mediano: **2.302 R$**; costo medio: **2.788 R$**.
- El modelo final explica el costo sin usar ninguna variable que lo contenga o lo reconstruya.
- **Meta del taller (WAPE < 15 %): no alcanzada.** El análisis discute por qué el límite está en variables que el SIH-RD no publica.

## 3. Reproducir

### 3.1. Dependencias

```r
renv::restore()
```

Si prefiere instalarlas a mano: `data.table`, `ggplot2`, `xgboost`, `ranger`, `read.dbc`, `knitr`, `rmarkdown`, `scales`.

`read.dbc` no está en la versión actual de CRAN; si `renv::restore()` no lo encuentra, instálelo desde el archivo:

```r
install.packages("https://cran.r-project.org/src/contrib/Archive/read.dbc/read.dbc_1.2.0.tar.gz", repos = NULL)
```

### 3.2. Pipeline

Desde `taller_3/`:

```bash
Rscript R/00_descarga.R      # 648 archivos, ~2,2 GB, 27 UF × 24 meses
Rscript R/01_limpieza.R      # base C50 depurada
Rscript R/02_descriptivo.R   # tablas y figuras
Rscript R/03_modelos.R       # XGBoost, Random Forest y métricas
Rscript R/04_shap.R          # valores SHAP y explicaciones
Rscript -e 'rmarkdown::render("taller_3.Rmd")'
```

La descarga usa el FTP de DATASUS (`ftp://ftp.datasus.gov.br`), que es el canal disponible para los archivos históricos. El script reintenta cada archivo y verifica su tamaño; los datos crudos quedan en `data/raw/` y **no se versionan**.

## 4. Estructura

```text
taller_3/
├── R/
│   ├── 00_descarga.R      # descarga SIH-RD por UF y mes
│   ├── 01_limpieza.R      # filtro C50, edad, fechas, duplicados, variables
│   ├── 02_descriptivo.R   # tablas y figuras del descriptivo
│   ├── 03_modelos.R       # XGBoost, Random Forest, métricas y artefactos
│   ├── 04_shap.R          # SHAP global, beeswarm, dependencia y casos
│   └── utiles.R           # rutas, WAPE, códigos y estilo
├── data/                  # crudos y procesados (ignorados por Git)
├── output/
│   ├── figuras/           # PNG del informe
│   └── tablas/            # CSV de resultados
├── taller_3.Rmd
├── taller_3.html
├── renv.lock
└── README.md
```

## 5. Decisiones metodológicas

| Tema | Decisión |
|---|---|
| Población | `DIAG_PRINC` con prefijo `C50`; unidad = internación (AIH), no paciente. |
| Duplicados | Un registro por `N_AIH`; se conserva el de mayor valor y, en empate, el de salida más tardía. |
| Edad | Se convierte a años según `COD_IDADE` (días, meses, años, más de 100). |
| Fechas | `DIAS_PERM` se contrasta con `DT_SAIDA - DT_INTER`; las inconsistencias se documentan. |
| Costos | Se conservan los valores positivos y los extremos; el WAPE los pondera. |
| Proxies | Se excluyen `VAL_SH`, `VAL_SP`, `VAL_UTI`, `VAL_UCI`, `US_TOT` y `TOT_PT_SP`. |
| Partición | 80/20 estratificada por año de competencia, semilla 2026. |
| Codificación | Variables de alta cardinalidad por *target encoding* con suavizado, calculado fuera de pliegue. |

## 6. Limitaciones

- La base no identifica personas: no se pueden encadenar episodios de la misma paciente.
- Solo se registra el procedimiento principal; los secundarios y los materiales no se observan.
- Los diagnósticos secundarios están subregistrados.
- No hay variables clínicas de severidad (estadio, biomarcadores).
- El costo es el valor pagado por el SUS, no el costo real del hospital.
- La estancia y la UCI se conocen al alta: el modelo sirve para presupuestar y auditar, no para decidir el ingreso.

## 7. Uso de inteligencia artificial

Se usó un asistente de codificación (DeepSeek Harness) para escribir y depurar los scripts y para proponer la estructura del informe. El estudiante revisó el código, ejecutó la descarga, verificó las cifras y asume la responsabilidad por los resultados. El historial de Git conserva los cambios.
