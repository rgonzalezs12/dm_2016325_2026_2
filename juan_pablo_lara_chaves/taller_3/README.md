# Taller 3: Predicción del costo de hospitalización por bronquiolitis aguda (J21) en el SUS

Predicción del valor total pagado por internación (`VAL_TOT`) a partir de los archivos reducidos
SIH-RD de DATASUS (AIH), 27 estados de Brasil, enero de 2024 a diciembre de 2025.

- **Enfermedad:** bronquiolitis aguda, CIE-10 **J21** (J210, J218, J219 y J21).
- **Modelo final:** xgboost con objetivo gamma. **WAPE en test: 6,30 %** (IC 95 % bootstrap 6,07 a 6,58 %).
- **Informe:** `informe/informe.Rmd` (y su versión compilada `informe/informe.html`).

## Resultados principales

| Modelo (WAPE %) | Train | Valid |
|---|---|---|
| Constante (mediana de train) | n/d | 74,78 |
| GLM Gamma (log1p en conteos) | 25,34 | 25,78 |
| xgboost, modelo principal | 3,40 | 6,53 |
| xgboost sin variables UTI (conserva `QT_DIARIAS`) | 4,80 | 9,95 |
| xgboost sin variables UTI ni `QT_DIARIAS` | 17,18 | 30,68 |
| xgboost sin `CNES`, `PROC_REA`, `PROC_SOLIC` | 8,62 | 11,68 |

Test (solo modelo principal, una única evaluación): WAPE 6,30 %, sesgo del total −0,65 %.
La meta (WAPE < 15 %) se cumple, pero solo si el modelo conoce el uso de cuidados intensivos
(ver la sección de proxies del informe).

## Estructura del repositorio

```
taller_3/
├── README.md
├── renv.lock                  # versiones fijadas de los paquetes (ver "Dependencias")
├── .gitignore
├── data/                      # se llena al ejecutar; NO se sube (ver data/README.md)
├── scripts/
│   ├── 00_config.R            # rutas, semilla y utilidades comunes
│   ├── 01_descarga_datos.R    # descarga SIH-RD (27 UF x 24 meses) y filtra J21
│   ├── 02_limpieza_auditoria.R# cobertura, N_AIH, faltantes, constantes, proxies, cribado
│   ├── 03_variables_particion.R# variables derivadas y partición train/valid/test
│   ├── 04_analisis_descriptivo.R
│   ├── 05_modelado.R          # GLM, afinación xgboost, sensibilidad, evaluación en test
│   ├── 06_shap.R              # importancia, beeswarm, dependencias, casos individuales
│   └── funciones_modelado.R   # funciones compartidas por 05 y 06
├── outputs/
│   ├── tables/                # tablas CSV generadas por los scripts
│   └── figures/               # figuras PNG
└── informe/
    ├── informe.Rmd            # documento principal (R Markdown)
    └── informe.html           # versión compilada
```

## Cómo reproducir el flujo desde cero

Todos los comandos se ejecutan **desde la carpeta `taller_3/`**.

### 1. Dependencias

Requiere R (4.1 o superior, por el operador `|>`) y los paquetes `rmarkdown` y `knitr` (con Pandoc, incluido en RStudio) para compilar el informe.

```r
install.packages("renv")
renv::restore()        # instala las versiones fijadas en renv.lock
```

Paquetes principales: `microdatasus`, `dplyr`, `tidyr`, `purrr`, `stringr`, `lubridate`,
`tibble`, `ggplot2`, `scales`, `Matrix`, `xgboost`, `glm2`, `shapviz`, `knitr`, `rmarkdown`.
`renv.lock` registra también la fuente de `microdatasus` (CRAN o GitHub). Si `renv::restore()`
no lo encuentra, instálalo con `renv::install("rfsaldanha/microdatasus")` y repite `restore()`.

### 2. Ejecutar los scripts en orden

```bash
Rscript scripts/01_descarga_datos.R         # descarga (lento; omite los estados ya descargados)
Rscript scripts/02_limpieza_auditoria.R
Rscript scripts/03_variables_particion.R
Rscript scripts/04_analisis_descriptivo.R
Rscript scripts/05_modelado.R
Rscript scripts/06_shap.R
```

Banderas dentro de los scripts:

- `01_descarga_datos.R`: `RUN_CANDIDATAS <- TRUE` reproduce el conteo de enfermedades candidatas.
- `05_modelado.R`: `RUN_AFINACION <- TRUE` repite la rejilla de 12 configuraciones de xgboost;
  por defecto reutiliza `outputs/tables/afinacion_xgb.csv`.

### 3. Compilar el informe

```r
rmarkdown::render("informe/informe.Rmd")  # ejecutar desde R, con taller_3/ como directorio de trabajo
```

El informe solo lee las tablas y figuras de `outputs/`; no vuelve a ejecutar el análisis.

## Decisiones metodológicas clave

- **Unidad de análisis:** registro AIH. Un único `N_AIH` aparece repetido (tipos de AIH 1 y 5); se conservan ambos registros.
- **Variables excluidas:** componentes monetarios (`VAL_TOT = VAL_SH + VAL_SP`), identificadores, columnas vacías o constantes y campos descontinuados.
- **Variables de UCI:** se mantienen en el modelo principal (información clínica conocida al egreso) y se reporta un modelo de sensibilidad sin ellas.
- **Partición:** aleatoria estratificada 70/15/15 (UCI x decil de costo), semilla 2026. Hiperparámetros elegidos solo con valid; test usado una vez.
- **Interpretación:** SHAP en escala logarítmica (objetivo gamma con enlace log).

## Notas de reproducibilidad

- La semilla de la partición es `SEMILLA_PARTICION` en `scripts/00_config.R`.
- El informe se compiló con las tablas y figuras que ya están en `outputs/`; los scripts 01 a 06
  solo hacen falta para regenerarlas (los microdatos no se suben, ver `data/README.md`).
- Los resultados pueden variar en decimales según la versión de `xgboost` y la configuración regional (p. ej., orden de niveles de las categóricas).
- Ningún archivo supera los 100 MB y no se incluyen microdatos ni el archivo del modelo.
- Los microdatos provienen de DATASUS (Ministerio de Salud de Brasil), sistema SIH-RD.
