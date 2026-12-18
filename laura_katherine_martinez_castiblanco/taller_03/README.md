---
editor_options: 
  markdown: 
    wrap: 72
---

# Taller 3 · Costo de las internaciones por infarto agudo de miocardio en el SUS (Brasil)

**Asignatura:** Minería de Datos (2016325) · Universidad Nacional de
Colombia **Estudiante:** Laura Katherine Martínez Castiblanco
**Lenguaje:** R (\>= 4.4) **Fuentes:** SIH-RD (DATASUS) + CNES
**Variable objetivo:** `VAL_TOT` (R\$ pagados por la internación)
**Meta:** WAPE \< 15 % en test no usado para entrenar

------------------------------------------------------------------------

## Resultado principal (semilla 2026, protocolo)

Corrida final del pipeline v14 con **55 variables** (sin
`es_hosp_general`, constante 0). El mejor modelo es el ensamble
**`(mae+q055)/2 + scale`** con **WAPE_test = 13,37 %**.

| Semilla | Mejor modelo | WAPE_valid | **WAPE_test** | ¿Cumple \<15 %? |
|---------------|---------------|---------------|---------------|---------------|
| **2026** (protocolo) | **(mae+q055)/2 + scale** | **14,24 %** | **13,37 %** | ✅ Sí |
| 7 | gamma + scale | 16,55 % | 14,74 % | ✅ Sí |
| 42 | gamma + scale | 14,68 % | 15,16 % | ❌ Por 0,16 pp |

**Mejora vs baseline** (mediana por `PROC_REA+UCI+DIAS_PERM` = 22,7 %):
**9,3 pp**.

### Robustez entre modelos (3 semillas, 55 variables)

| Modelo               | 2026    | 7       | 42      | **Media**   | **Mediana** | Rango   |
|-----------|-----------|-----------|-----------|-----------|-----------|-----------|
| **gamma + scale**    | 14,27 % | 14,74 % | 15,16 % | **14,72 %** | **14,74 %** | 0,89 pp |
| q055 + scale         | 13,44 % | 15,01 % | 15,35 % | 14,60 %     | 15,01 %     | 1,91 pp |
| (mae+q055)/2 + scale | 13,37 % | 15,04 % | 15,60 % | 14,67 %     | 15,04 %     | 2,23 pp |
| mae + scale          | 13,43 % | 15,15 % | 15,77 % | 14,78 %     | 15,15 %     | 2,34 pp |

-   **El ganador depende de la semilla.** En 2026 gana el ensamble; en 7
    y 42 gana `gamma + scale`.
-   **`gamma + scale` es el más estable** entre particiones: media 14,72
    % y mediana 14,74 %, ambas bajo la meta; solo falla en 42 por 0,16
    pp.
-   **El ensamble** es el mejor en la semilla de protocolo (13,37 %)
    pero el más variable (rango 2,23 pp).
-   **Ningún modelo cumple `< 15 %` en las 3 semillas**; el más cercano
    es `gamma + scale` (2/3).

**Notas metodológicas:**

-   **Escenario A:** 55 variables. `es_hosp_general` **no entra al
    modelo** porque es constante 0 en toda la muestra (está en la base
    por trazabilidad, pero se excluye de `VARS$hosp`).
-   **`WAPE_valid` honesto:** se calcula con el modelo de **fase-1**
    (entrenado solo con `train`, sin haber visto `valid`), no con el
    modelo de fase-2 (refit `train+valid`). La calibración (escala
    WAPE-óptima) también se aprende en `valid` con el modelo de fase-1 y
    se aplica a `test` con el modelo de fase-2.

------------------------------------------------------------------------

## Requisitos

-   R \>= 4.4
-   `renv` (para reproducibilidad exacta)
-   \~1 GB de espacio en disco (datos descargados)

### Instalación

``` r
# Primera vez:
source("instalar_dependencias.R")
fijar_entorno()

# En otro equipo (con renv.lock en el repo):
renv::restore()
```

`instalar_dependencias.R` define `PAQUETES` (dplyr, tidyr, stringr,
lubridate, ggplot2, scales, DT, htmltools, jsonlite, knitr, rmarkdown,
plotly, xgboost, ranger, glmnet, shapviz, renv, remotes) y crea
`renv.lock` reproducible vía `renv::snapshot()`. También instala
`microdatasus` desde GitHub.

**Paquetes principales usados por el pipeline:** `microdatasus`,
`dplyr`, `tidyr`, `lubridate`, `stringr`, `xgboost`, `shapviz`,
`ggplot2`, `rmarkdown`, `knitr`, `data.table`, `glmnet`, `DT`, `plotly`.

------------------------------------------------------------------------

## Inicio rápido

Este repositorio contiene todo el código fuente, el informe en RMarkdown
y **la base de datos limpia lista para usar** (ubicada en
`datos/taller_3_data.rds`; copia empaquetada de
`datos/base_modelo_final.rds` para quien no quiera correr el pipeline
completo). No es necesario descargar los microdatos crudos del DATASUS.

``` r
# 1. Descargar SIH-RD (648 archivos, ~30 min la primera vez)
source("00_descarga.R")
descargar_sih()
verificar_descarga()   # Esperado: "Esperados: 648 | presentes: 648"

# 2. (Opcional) Descargar CNES para features de hospital
#    Ver "Descarga de CNES" más abajo
options(timeout = 3600)
download.file(
  url = "ftp://ftp.datasus.gov.br/cnes/BASE_DE_DADOS_CNES_202501.ZIP",
  destfile = "datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP",
  mode = "wb", method = "libcurl", extra = "-C -"
)
source("procesar_cnes_zip.R")
procesar_cnes_zip("datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP")

# 3. Construir la base (incluye dedup por N_AIH + filtros + join CNES)
source("01_construir_base.R")
base <- construir_base()
# Esperado: 355.329 filas, 2.916 hospitales, 100 % cobertura CNES

# 4. Calidad y proxies
source("02_calidad_proxies.R")
res <- correr_calidad()

# 5. Variables derivadas
source("03_variables_descriptivo.R")
b <- construir_variables()
d <- descriptivo(b)

# 6. Modelamiento (55 variables, sin es_hosp_general)
source("04_modelamiento.R")
r <- correr_modelos("A_con_proc", n_bags = 2)
print(r$tabla)

# 7. SHAP
source("05_shap.R")
s <- correr_shap("A_con_proc")

# 8. Render del informe
rmarkdown::render("taller_3.Rmd")
```

**Si es la segunda vez**, salta al paso 3 (los datos ya están
descargados). Si **no** quieres correr los pasos 1–5, salta directo al
paso 6: `04_modelamiento.R::preparar()` detecta
`datos/base_modelo_final.rds` y, si no existe, cae a
`datos/taller_3_data.rds`.

------------------------------------------------------------------------

## Estructura del proyecto

```         
taller_3/
├── README.md                          # este archivo
├── DOCUMENTACION_TECNICA.md           # decisiones y procedimientos detallados
├── config.R                           # parámetros globales
├── instalar_dependencias.R            # PAQUETES + fijar_entorno()
├── 00_descarga.R                      # SIH-RD (648 archivos) + CNES
├── procesar_cnes_zip.R                # procesa ZIP de CNES
├── 01_construir_base.R                # limpieza + dedup N_AIH + join CNES
├── 02_calidad_proxies.R               # auditoría + evidencia de proxies
├── 03_variables_descriptivo.R         # features + descriptivos
├── 04_modelamiento.R                  # XGBoost + ensamble (v14)
├── 05_shap.R                          # interpretación SHAP
├── helpers.R, helpers_t3.R            # utilidades
├── taller_3.Rmd / .html               # informe reproducible
├── style.css, scripts.js, header.html # diseño
├── UNAL_logo.png                      # logo
├── renv.lock                          # snapshot del entorno
├── diccionario_sih_rd.csv             # diccionario de variables
└── datos/                             # NO versionado en Git
    ├── filtrado/                      # 648 .rds UF-mes
    ├── cnes/                          # ZIP + 2 .rds procesados
    ├── base_modelo.rds                # 355.329 × 122 (salida 01)
    ├── base_limpia.rds                # sin vacías, sin proxies (salida 02)
    ├── base_modelo_final.rds          # con features derivadas (salida 03)
    ├── taller_3_data.rds              # copia empaquetada de base_modelo_final.rds
    ├── calidad_proxies.rds            # auditoría
    └── modelos.rds                    # modelos + predicciones
```

------------------------------------------------------------------------

## Fuentes de datos

### SIH-RD

-   **Sistema**: Sistema de Informações Hospitalares — AIH reduzida
-   **Acceso**: `microdatasus::fetch_datasus()`
-   **Cobertura**: 27 UF × 24 meses = 648 archivos
-   **Filtro**: `DIAG_PRINC` inicia con `I21` o `I22`
-   **Cifras finales**: 355.329 internaciones (380.751 antes de
    deduplicación y filtros)

### CNES (opcional, para features de hospital)

-   **Sistema**: Cadastro Nacional de Estabelecimentos de Saúde
-   **Acceso**: FTP directo
    `ftp://ftp.datasus.gov.br/cnes/BASE_DE_DADOS_CNES_202501.ZIP`
-   **Tamaño**: 620 MB (comprimido)
-   **Archivos usados**: `tbEstabelecimento*.csv` +
    `rlEstabComplementar*.csv`
-   **Features generadas**: `log_n_uti`, `tiene_uti_cap`, `log_n_camas`,
    `n_uti`, `n_camas_tot` (usadas en el modelo) y `es_hosp_general`
    (presente en la base pero **excluida del modelo** por ser constante
    0)  

------------------------------------------------------------------------

## Descarga de CNES (instrucciones especiales)

### Opción A: Manual (recomendada)

1.  Abre en el navegador:

    ```         
    https://ftp.datasus.gov.br/cnes/BASE_DE_DADOS_CNES_202501.ZIP
    ```

2.  Guárdalo como `datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP` (\~591 MB).

3.  Procesa:

    ``` r
    source("procesar_cnes_zip.R")
    procesar_cnes_zip("datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP")
    ```

    Esperado: `estabelecimento_202501.rds` (44 MB) + `leito_202501.rds`
    (0,5 MB).

### Opción B: Programática con `libcurl`

``` r
options(timeout = 3600)
download.file(
  url = "ftp://ftp.datasus.gov.br/cnes/BASE_DE_DADOS_CNES_202501.ZIP",
  destfile = "datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP",
  mode = "wb", method = "libcurl", extra = "-C -"
)
source("procesar_cnes_zip.R")
procesar_cnes_zip("datos/cnes/BASE_DE_DADOS_CNES_202501.ZIP")
```

**Si falla**: el pipeline funciona **sin CNES**. `01_construir_base.R`
emite warning y pone `NA`→`0` en las columnas CNES. El modelo entrena
igual (pero pierde \~2,5 pp de capacidad según se documenta en
`DOCUMENTACION_TECNICA.md` §7.4).

------------------------------------------------------------------------

## Modelo final

-   **Modelo de protocolo (semilla 2026)**: **ensamble
    `(mae+q055)/2 + scale`** (promedio de XGBoost `reg:absoluteerror` y
    XGBoost `reg:quantileerror` q=0.55, ambos con escala WAPE-óptima).
    **WAPE_test = 13,37 %**.
-   **Modelo robusto (recomendado si se prioriza estabilidad entre
    particiones)**: **`gamma + scale`**. Media entre 3 semillas = 14,72
    %, mediana = 14,74 %, rango = 0,89 pp.
-   **Fase-1**: early stopping sobre `valid` (entrenado **solo con
    `train`**) → `best_iter` por modelo. En la corrida de protocolo:
    `gamma=265`, `mae=1282`, `q055=1192`, `log=782`.
-   **Fase-2**: refit sobre `train+valid` con
    `nrounds = best_iter × 1.30` y `n_bags = 2`.
-   **Calibración**: escala WAPE-óptima aprendida en `valid` con el
    modelo de **fase-1** (honesto) y aplicada a `test` con el modelo de
    fase-2. En la corrida de protocolo: `mae=0,99`, `q055=0,98`,
    `ens=0,98`.
-   **Partición**: por hospital (CNES), semilla 2026.
-   **Escenario A** (con `PROC_REA`): **55 variables** (sin
    `es_hosp_general`).

**Métricas (semilla 2026, escenario A)**:

| Modelo                     | WAPE_test   |
|----------------------------|-------------|
| **`(mae+q055)/2 + scale`** | **13,37 %** |
| `mae + scale`              | 13,43 %     |
| `q055 + scale`             | 13,44 %     |

MAE_test ≈ 820 R\$ · R²_test ≈ 0,91 (aproximados; los exactos se cargan
de `datos/modelos.rds`).

------------------------------------------------------------------------

## Resultados detallados (corrida de protocolo, semilla 2026, 55 variables)

### Escenario A (con `PROC_REA`, 55 variables)

| Modelo                   | WAPE_valid  | WAPE_test           |
|--------------------------|-------------|---------------------|
| gamma raw                | 15,64 %     | 14,36 %             |
| gamma + scale            | 15,52 %     | 14,27 %             |
| gamma + piecewise        | 15,84 %     | 14,70 %             |
| mae raw                  | 14,29 %     | 13,52 %             |
| mae + scale              | 14,25 %     | 13,43 %             |
| mae + piecewise          | 15,04 %     | 14,39 %             |
| q055 raw                 | 14,51 %     | 13,71 %             |
| q055 + scale             | 14,36 %     | 13,44 %             |
| q055 + piecewise         | 15,04 %     | 14,28 %             |
| log raw                  | 14,52 %     | 13,71 %             |
| log + scale              | 14,52 %     | 13,78 %             |
| log + piecewise          | 15,50 %     | 15,06 %             |
| **(mae+q055)/2 + scale** | **14,24 %** | **13,37 %** ← mejor |
| (mae+q055)/2 + piecewise | 14,98 %     | 14,31 %             |

**Nota**: `piecewise` es sistemáticamente peor que `scale` en `valid` y
`test`. Confirma que la calibración por tramos sobreajusta `valid` y no
transfiere bien. Se reporta por completitud pero no se usa.

### Escenario B (sin `PROC_REA`)

-   Mejor modelo: XGBoost MAE + scale · WAPE_test ≈ **25,6 %** (la meta
    del 15 % es inviable sin `PROC_REA`)

### Escenario C (solo datos de ingreso)

-   Mejor modelo: XGBoost MAE + scale · WAPE_test ≈ **45,3 %**

### Interpretación

-   **`PROC_REA` domina el costo**: el SUS paga según SIGTAP.
-   **Sin `PROC_REA`, el 15 % es inalcanzable** (mejor = 25,6 %).
-   **CNES aporta \~2,5 pp** (de 15,93 % sin CNES a 13,43 % con CNES en
    semilla 2026, modelo `mae+scale`).
-   **La elección del modelo ganador no es estable entre semillas**: ver
    sección de robustez arriba.

------------------------------------------------------------------------

## Robustez — 3 semillas, 55 variables

Las semillas **7** y **42** se corrieron con la **versión final de 55
variables** (misma del protocolo). Los tres escenarios tienen la misma
base; solo cambia la partición de hospitales.

| Semilla | Hospitales (train/valid/test) | Mejor modelo         | WAPE_test |
|---------|-------------------------------|----------------------|-----------|
| 2026    | 1.756 / 572 / 588             | (mae+q055)/2 + scale | 13,37 %   |
| 7       | 1.762 / 597 / 557             | gamma + scale        | 14,74 %   |
| 42      | 1.756 / 589 / 571             | gamma + scale        | 15,16 %   |

**Hallazgo clave**: el ganador **depende de la partición**. En 2026 gana
el ensamble; en 7 y 42 gana `gamma + scale`. La diferencia entre los dos
mejores modelos varía entre 0,30 pp (seed 7) y 0,90 pp (seed 2026). En
seed 42, `gamma` falla la meta por solo 0,16 pp.

**Recomendación honesta**: si se prioriza **estabilidad entre
particiones**, usar `gamma + scale` (media 14,72 %, mediana 14,74 %, 2/3
seeds bajo 15 %). Si se prioriza el **resultado de protocolo
pre-registrado** (semilla 2026), usar el ensamble `(mae+q055)/2 + scale`
(13,37 %).

------------------------------------------------------------------------

## Limitaciones

1.  **Sensibilidad a la semilla**: el WAPE_test de `gamma + scale` varía
    entre 14,27 % y 15,16 % (rango 0,89 pp); el del ensamble entre 13,37
    % y 15,60 % (rango 2,23 pp).
2.  **Cambio de modelo ganador entre semillas**: no hay un modelo que
    domine en las 3 particiones.
3.  **Sin CV k-fold**: 3 particiones no equivalen a 5-fold. Trabajo
    futuro.
4.  **Filtro `DIAS_PERM > 90`**: elimina estancias extremas.
5.  **Sin identificación de paciente**: unidad = internación.
6.  **CNES estático**: un solo mes, no captura cambios.
7.  **`es_hosp_general` constante 0**: excluida del modelo. La columna
    sigue en `base_modelo.rds` por trazabilidad.

------------------------------------------------------------------------

## Reproducibilidad

-   **Semilla de protocolo**: `CFG3$semilla = 2026` en `config.R`
-   **Entorno**: `renv.lock` generado por
    `instalar_dependencias.R::fijar_entorno()`
-   **Datos**: no versionados, regenerables con `00_descarga.R`; existe
    `datos/taller_3_data.rds` como copia empaquetada
-   **Verificación**: `verificar_descarga()` confirma 648/648 archivos
-   **Robustez**: script reproducible para las 3 semillas al final de
    `DOCUMENTACION_TECNICA.md` §7.2

Tiempo estimado en máquina moderna (4 cores, 8 GB RAM): descarga SIH-RD
30–45 min · construcción de la base 2–3 min · modelamiento 15–25 min ·
SHAP 2–3 min · render del Rmd 1–2 min · **Total primera vez: \~50–75
min**.

------------------------------------------------------------------------

## Estructura de scripts

| Script | Función | Entrada | Salida |
|------------------|------------------|------------------|------------------|
| `instalar_dependencias.R` | Instala paquetes + `renv::snapshot()` | (vacío) | `renv.lock` |
| `00_descarga.R` | Descarga SIH-RD + CNES | (vacío) | `datos/filtrado/*.rds`, `datos/cnes/*.rds`, `log_descarga.csv` |
| `procesar_cnes_zip.R` | Procesa ZIP CNES | ZIP 620 MB | `estabelecimento_*.rds`, `leito_*.rds` |
| `01_construir_base.R` | Limpieza + dedup N_AIH + join CNES | `datos/filtrado/*.rds` | `base_modelo.rds` (355K × 122) |
| `02_calidad_proxies.R` | Auditoría + proxies | `base_modelo.rds` | `calidad_proxies.rds`, `base_limpia.rds` |
| `03_variables_descriptivo.R` | Features derivadas | `base_limpia.rds` | `base_modelo_final.rds` |
| `04_modelamiento.R` | XGBoost + ensamble (55 vars) | `base_modelo_final.rds` o `taller_3_data.rds` | `modelos.rds` |
| `05_shap.R` | Interpretación SHAP | `modelos.rds` | `figuras/*.png` |

------------------------------------------------------------------------

## Autoría

**Laura Katherine Martínez Castiblanco** Minería de Datos (2016325)
Departamento de Estadística · Facultad de Ciencias Universidad Nacional
de Colombia 2026

Datos públicos del DATASUS. Código académico.
