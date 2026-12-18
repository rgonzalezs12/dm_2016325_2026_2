---
editor_options: 
  markdown: 
    wrap: 72
---

# Documentación Técnica · Taller 3

**Predicción del costo de internaciones por infarto agudo de miocardio
en el SUS** Laura Katherine Martínez Castiblanco · Minería de Datos
(2016325) · Universidad Nacional de Colombia

------------------------------------------------------------------------

## 1. Resumen ejecutivo

| Aspecto | Resultado |
|------------------------------------|------------------------------------|
| Enfermedad | Infarto agudo de miocardio (CID-10 I21–I22) |
| Fuente | SIH-RD + CNES (DATASUS) |
| Cobertura | 27 UF × 24 meses (2024-2025) |
| Internaciones (finales) | **355.329** |
| Hospitales únicos | **2.916** |
| Variable objetivo | `VAL_TOT` (R\$) |
| Variables del modelo (Escenario A) | **55** (`es_hosp_general` excluida) |
| **Modelo de protocolo (semilla 2026)** | **ensamble `(mae+q055)/2 + scale`** |
| **WAPE_test (semilla 2026, protocolo)** | **13,37 %** |
| Modelo más estable entre semillas | `gamma + scale` (media 14,72 %, mediana 14,74 %) |
| Meta del taller | \< 15 % en test no usado para entrenar |
| **¿Cumple?** | **Sí, con la semilla de protocolo** (13,37 %); **`gamma` cumple 2/3 semillas** |

### 1.1 Nota de versionado

Resultados de la **corrida final v14 con 55 variables** (sin
`es_hosp_general`). Sustituyen a los del borrador de 56 variables, que
diferían en \< 0,1 pp en los modelos comparables.

**Honestidad de la validación**: el `WAPE_valid` se calcula con el
modelo de fase-1 (entrenado solo con `train`, sin ver `valid`); la
calibración se aprende en `valid` con fase-1 y se aplica a `test` con
fase-2 (refit `train+valid`). Versiones previas del pipeline reportaban
`WAPE_valid` con el modelo refit (in-sample) y la calibración resultante
empeoraba `test`. Corrección documentada en `04_modelamiento.R`.

------------------------------------------------------------------------

## 2. Fuentes de datos y descarga

### 2.1 SIH-RD (Sistema de Informações Hospitalares — AIH reduzida)

-   **Acceso**: `microdatasus::fetch_datasus()`, sistema `"SIH-RD"`.
-   **Archivos**: 648 (27 UF × 24 meses).
-   **Filtro al vuelo**:
    `substr(DIAG_PRINC, 1, 3) %in% c("I21", "I22")`.
-   **Reproducibilidad**: `00_descarga.R::descargar_sih()`, idempotente
    y reanudable.
-   **Log de completitud**: `datos/log_descarga.csv` — 648/648
    completos.

### 2.2 CNES

-   **Acceso**: FTP directo
    `ftp://ftp.datasus.gov.br/cnes/BASE_DE_DADOS_CNES_202501.ZIP` (\~620
    MB).
-   **Archivos usados**: `tbEstabelecimento202501.csv` +
    `rlEstabComplementar202501.csv`.
-   **Problemas resueltos**:
    1.  ZIP \> timeout de `download.file()` →
        `options(timeout = 3600)` + `method = "libcurl"` +
        `extra = "-C -"`.
    2.  CSV en Latin-1 → `data.table::fread(encoding = "Latin-1")`.
    3.  `tbLeito*.csv` vacío (2 KB) → el archivo real es
        `rlEstabComplementar*.csv` (59.848 filas).
    4.  `CO_UNIDADE` con 13 dígitos vs `CNES` con 7 →
        `normalizar_cnes()` toma los últimos 7 caracteres.

------------------------------------------------------------------------

## 3. Decisiones de calidad

### 3.1 Pipeline de construcción (`construir_base()`)

| \# | Paso | Registros | Notas |
|------------------|------------------|------------------|------------------|
| 0 | Carga SIH-RD crudo (27 UF × 24 meses) | **380.751** | base `n0` |
| 1 | **Dedup por `N_AIH`** (conservar alta más reciente) | −`n_dup` | evita doble conteo |
| 2 | `!is.na(VAL_TOT) & VAL_TOT > 0` | −parte | verificación post-hoc = 0 |
| 3 | `!is.na(CNES)` | −parte | verificación post-hoc = 0 |
| 4 | `!is.na(edad) & edad entre 0 y 120` | −parte | verificación post-hoc = 0 |
| 5 | `!is.na(DIAG_PRINC) & nchar ≥ 3` | −parte | verificación post-hoc = 0 |
| 6 | `!is.na(DIAS_PERM) & 0 < DIAS_PERM ≤ 90` | −parte | verificación post-hoc = 0 |
|  | **Total descartado (dedup + filtros)** | **25.422 (6,68 %)** |  |
|  | **Total final** | **355.329** |  |

**Aclaración importante:** los ceros en los pasos individuales son de
**verificación post-hoc sobre la base ya limpia**. El descarte real
durante la construcción es 25.422 filas, de las cuales una fracción
sustancial viene del paso de dedup por `N_AIH` (SIH-RD puede repetir la
misma AIH entre archivos UF-mes), no de los filtros individuales.

### 3.2 Columnas eliminadas (32)

Vacías o constantes, identificadas dinámicamente en
`01_construir_base.R` y removidas en `02_calidad_proxies.R`:
`UTI_MES_IN/AN/AL`, `UTI_INT_IN/AN/AL`, `VAL_SADT`, `VAL_RN`,
`VAL_ACOMP`, `VAL_ORTP`, `VAL_SANGUE`, `VAL_SADTSR`, `VAL_TRANSP`,
`VAL_OBSANG`, `VAL_PED1AC`, `DIAG_SECUN`, `NATUREZA`, `RUBRICA`,
`NUM_PROC`, `TOT_PT_SP`, `CPF_AUT`, `NUM_FILHOS`, `INSTRU`, `CID_NOTIF`,
`CONTRACEP1/2`, `GESTRISCO`, `SEQ_AIH5`, `GESTOR_DT`, `INFEHOSP`,
`CID_ASSO`, `CID_MORTE`.

### 3.3 Proxies excluidas

| Variable | Evidencia | Decisión |
|------------------------|------------------------|------------------------|
| `VAL_SH` + `VAL_SP` | Suma reproduce `VAL_TOT` en 98,56 % | **Excluir** |
| `US_TOT` | Corr 0,997; `VAL_TOT/US_TOT` ≈ 4,95 | **Excluir** |
| `VAL_UTI` | Corr 0,616; componente del costo | **Excluir** |
| `VAL_UCI` | Defensivo (`any_of()` lo ignora si no existe) | **Excluir** |
| `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES` | Componentes por pagador | **Excluir** |

**El 1,44 % (5.124 filas) donde `VAL_SH + VAL_SP ≠ VAL_TOT`**: todas las
diferencias negativas, múltiplos de ≈ R\$ 1.986. 98 % con `FINANC = 04`
(FAEC) y `COMPLEX = 03`. Hipótesis: pago FAEC por stents.

### 3.4 Costos extremos

-   `n_nulos_o_cero = 0`, `n_extremos_log_3iqr = 0`.
-   **Decisión**: sin eliminación. Asimetría manejada con
    `reg:absoluteerror` o log-target.

------------------------------------------------------------------------

## 4. Construcción de variables

### 4.1 Variables derivadas (`03_variables_descriptivo.R`)

| Variable            | Origen                     | Tipo       |
|---------------------|----------------------------|------------|
| `edad`              | `IDADE` + `COD_IDADE`      | Numérica   |
| `grupo_edad`        | `cut(edad, ...)` 6 grupos  | Categórica |
| `sexo`              | `SEXO`                     | Categórica |
| `raza`              | `RACA_COR`                 | Categórica |
| `caracter`          | `CAR_INT`                  | Categórica |
| `usa_uti`           | `UTI_MES_TO > 0`           | Binaria    |
| `dias_uti`          | `UTI_MES_TO`               | Numérica   |
| `muerte`            | `MORTE`                    | Binaria    |
| `cid4`              | `substr(DIAG_PRINC, 1, 4)` | Categórica |
| `proc_grupo`        | Top 8 `PROC_REA` + "Otro"  | Categórica |
| `atencion_urgencia` | `PROC_REA == "0301060088"` | Binaria    |
| `fuera_mun`         | `MUNIC_RES != MUNIC_MOV`   | Binaria    |
| `res_diff_uf`       | UF res ≠ UF hosp           | Binaria    |

### 4.2 Comorbilidades desde `DIAGSEC1-9`

| Variable     | Patrón CID-10   | Descripción                              |
|--------------|-----------------|------------------------------------------|
| `dm`         | `^E1[0-4]$`     | Diabetes mellitus                        |
| `hta`        | `^I1[0-5]$`     | Hipertensión arterial                    |
| `icc`        | `^I50$`         | Insuficiencia cardíaca congestiva        |
| `renal`      | `^N1[789]$`     | Enfermedad renal crónica                 |
| `choque`     | `^R57$`         | Choque                                   |
| `n_dx_sec`   | Conteo          | N° de diagnósticos secundarios           |
| `dx_sec_cap` | Primer carácter | Capítulo CIE-10 del primer dx secundario |

### 4.3 Target encoding de procedimiento

Para `PROC_REA` y `PROC_SOLIC`, se calcula la media suavizada del
`log(VAL_TOT)` por código, con **OOF en train** y **map directo en
valid/test**. Suavizado `k = 20`.

``` r
proc_te = media_suavizada_por_procedimiento
procsol_te = idem para PROC_SOLIC
proc_n = log1p(frecuencia del procedimiento en train)
```

### 4.4 Variables finales del modelo (VARS, 55 variables)

| Bloque | N° | Variables |
|------------------------|------------------------|------------------------|
| `ingreso` | 10 | `edad`, `sexo`, `edad_x_sexo`, `raza`, `caracter`, `uf`, `region`, `mes_cmpt`, `res_diff_uf`, `diag4` |
| `hosp` | 8 | `nat_jur`, `gestao`, `espec`, `regct_cat`, `gestor_tp_cat`, `log_n_uti`, `tiene_uti_cap`, `log_n_camas` (sin `es_hosp_general`) |
| `post` | 14 | `DIAS_PERM`, `log1p_dias`, `dias_exceso_7`, `usa_uti`, `dias_uti`, `dias_x_uti`, `marca_uti`, `muerte`, `qt_diarias_ln`, `qt_diarias_diff`, `diar_acom_ln`, `is_longa_perm`, `is_principal`, `cobranca_cat` |
| `dxsec` | 7 | `n_dx_sec`, `dm`, `hta`, `icc`, `renal`, `choque`, `dx_sec_cap` |
| `proc` | 16 | `proc_te`, `procsol_te`, `proc_n`, `cambio_proc`, `atencion_urgencia`, `is_complex`, `is_angio`, `is_stent`, `faec_flag`, `proc_te_x_uti`, `proc_te_x_dias`, `proc_te_x_proc_n`, `is_complex_x_uti`, `is_angio_x_dias`, `proc_te_x_edad`, `is_complex_x_edad` |

------------------------------------------------------------------------

## 5. Integración CNES

### 5.1 Pipeline

1.  **Descarga**: `00_descarga.R::descargar_cnes()` o manual.
2.  **Extracción**: `procesar_cnes_zip.R`.
3.  **Normalización**: `normalizar_cnes(x)` → últimos 7 caracteres.
4.  **Agregación de leitos**: por CNES → `n_camas_tot`, `n_uti`,
    `n_uti_sus`, `log_n_uti`, `tiene_uti_cap`.
5.  **Agregación de establecimientos**:
    `es_hosp_general = (CO_TIPO_UNIDADE == "05")`.
6.  **Join**: por CNES normalizado → 100 % cobertura; NAs imputados a 0.

### 5.2 Features CNES en el modelo

| Variable | Distribución | Estado |
|------------------------|------------------------|------------------------|
| `log_n_uti` | Continuo | ✅ Usada |
| `tiene_uti_cap` | 208.018 con UTI (58,5 %) / 147.311 sin UTI (41,5 %) | ✅ Usada |
| `log_n_camas` | Continuo | ✅ Usada |
| `n_uti`, `n_camas_tot` | Conteos | En base; fuera de `VARS` (redundantes) |
| `es_hosp_general` | **0 (constante)** | ❌ **Excluida del modelo** |

**Verificación**: cobertura del join = 100 % (0 NA en `tiene_uti_cap`).

**Observación sobre `es_hosp_general`**: `CO_TIPO_UNIDADE == "05"` nunca
toma valor 1 en la muestra. Hipótesis: el código `05` no corresponde a
"hospital general" en el layout vigente. Verificar mapeo en trabajo
futuro.

------------------------------------------------------------------------

## 6. Modelamiento

### 6.1 Partición

-   **Por hospital (CNES)**, no por fila → evita fuga.
-   **60 % train / 20 % valid / 20 % test**.
-   **Semilla de protocolo**: `CFG3$semilla = 2026`.
-   **Tamaños por semilla**:

| Semilla | train | valid | test |
|---------|-------|-------|------|
| 2026    | 1.756 | 572   | 588  |
| 7       | 1.762 | 597   | 557  |
| 42      | 1.756 | 589   | 571  |

### 6.2 Fases del entrenamiento

1.  **Fase-1**: early stopping sobre `valid` (entrenado **solo con
    `train`**) → `best_iter` por modelo. Predice `valid` **honesto**.
2.  **Fase-2**: refit sobre `train + valid` con
    `nrounds = best_iter × 1.30` y `n_bags = 2`. Predice `test`.
3.  **Calibración**: escala WAPE-óptima y piecewise aprendidas en
    `valid` con fase-1 → aplicadas a `test` con fase-2.

**`best_iter` por semilla**:

| Semilla | gamma | mae  | q055 | log  |
|---------|-------|------|------|------|
| 2026    | 265   | 1282 | 1192 | 782  |
| 7       | 382   | 690  | 864  | 420  |
| 42      | 201   | 200  | 204  | 1672 |

**`scale` óptimo por semilla**:

| Semilla | mae  | q055 | ens  |
|---------|------|------|------|
| 2026    | 0,99 | 0,98 | 0,98 |
| 7       | 1,01 | 0,99 | 1,00 |
| 42      | 0,98 | 0,97 | 0,97 |

**Nota importante**: en semilla 42 los `best_iter` de `gamma`, `mae` y
`q055` son \~200, mientras que en 2026 `mae` y `q055` llegan a \~1200.
Esto indica que **la partición de seed 42 hace que el early stopping
corte antes** (curva de validación más ruidosa). Es parte de la
variabilidad que se documenta en §7.

### 6.3 Escenarios

| Escenario | Variables | Uso |
|------------------------|------------------------|------------------------|
| **A** | `PROC_REA` + demográficas + clínicas + post-ingreso + CNES (55 vars) | "Dado el procedimiento, ¿cuánto?" |
| **B** | Sin `PROC_REA` | "Según paciente y hospital" |
| **C** | Solo ingreso | Referencia sin info post-ingreso |

### 6.4 Objetivos XGBoost

-   `reg:gamma` — costos positivos asimétricos.
-   `reg:absoluteerror` — MAE, proporcional a WAPE.
-   `reg:quantileerror` q=0.55 — robusto a colas.
-   log-target + MAE — transformación log.

### 6.5 Modelos descartados

| Iteración | Cambio | Resultado | Decisión |
|------------------|------------------|------------------|------------------|
| v8 | Hurdle (is_complex × 2 regresores) | 16,18 % test | Revertido |
| v9 | Stacking Ridge con intercepto | 17,21 % test | Revertido |
| v10 | Stacking Ridge sin intercepto | 16,41 % test | Revertido |
| v11 | 7 features adicionales (munic_te, uf_te) | 18,00 % test | Revertido |
| v13 | Piecewise calibration con métrica in-sample | Peor que scale | Revertido |
| v14 (56 vars) | VARS con `es_hosp_general` | 13,38 % test (`mae+scale`) | Descartado (var const.) |
| **v14 (55 vars)** | **VARS sin `es_hosp_general`** | **13,37 % test (ensamble)** | ✅ **Final** |

------------------------------------------------------------------------

## 7. Resultados finales (tabla maestra)

### 7.1 Semilla 2026 (protocolo, fase-1 honesta, 55 vars)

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

**`piecewise` es sistemáticamente peor que `scale`**: sobreajusta la
distribución de `valid` y no transfiere bien. No se usa en el modelo
final.

### 7.2 Robustez — 3 semillas, 55 variables

Las tres semillas se corrieron con la **versión final de 55 variables**.
Script reproducible:

``` r
for (s in c(2026, 7, 42)) {
  CFG3$semilla <- s
  r <- correr_modelos("A_con_proc", n_bags = 2)
  fila <- r$tabla[r$tabla$modelo == "mae + scale", ]
  cat(sprintf("Semilla %d: valid=%.2f%% test=%.2f%%\n",
              s, fila$WAPE_valid, fila$WAPE_test))
}
```

**WAPE_test por modelo y semilla**:

| Modelo | 2026 | 7 | 42 | **Media** | **Mediana** | Rango | \<15 % |
|---------|---------|---------|---------|---------|---------|---------|---------|
| **gamma + scale** | 14,27 % | 14,74 % | 15,16 % | **14,72 %** | **14,74 %** | **0,89 pp** | 2/3 |
| q055 + scale | 13,44 % | 15,01 % | 15,35 % | 14,60 % | 15,01 % | 1,91 pp | 1/3 |
| (mae+q055)/2 + scale | 13,37 % | 15,04 % | 15,60 % | 14,67 % | 15,04 % | 2,23 pp | 1/3 |
| mae + scale | 13,43 % | 15,15 % | 15,77 % | 14,78 % | 15,15 % | 2,34 pp | 1/3 |

**WAPE_valid por modelo y semilla** (fase-1 honesta):

| Modelo               | 2026    | 7       | 42      |
|----------------------|---------|---------|---------|
| gamma + scale        | 15,52 % | 16,55 % | 14,68 % |
| q055 + scale         | 14,36 % | 15,66 % | 14,62 % |
| (mae+q055)/2 + scale | 14,24 % | 15,51 % | 14,61 % |
| mae + scale          | 14,25 % | 15,55 % | 14,69 % |

**Mejor modelo por semilla (test)**:

| Semilla | Mejor modelo         | WAPE_test | Segundo mejor          |
|---------|----------------------|-----------|------------------------|
| 2026    | (mae+q055)/2 + scale | 13,37 %   | mae + scale (13,43 %)  |
| 7       | gamma + scale        | 14,74 %   | q055 + scale (15,01 %) |
| 42      | gamma + scale        | 15,16 %   | q055 + scale (15,35 %) |

**Hallazgos:**

1.  **El ganador cambia con la semilla**: ensamble en 2026, `gamma` en 7
    y 42. La diferencia entre el primero y el segundo es \< 0,10 pp en
    2026, pero se amplía a \~0,30 pp en 7 y \~0,20 pp en 42.
2.  **`gamma + scale` es el más estable**: rango de solo 0,89 pp; media
    y mediana bajo 15 %; solo falla en seed 42 por 0,16 pp.
3.  **El ensamble es el más variable**: rango 2,23 pp, con un extremo
    muy bueno (13,37 %) y otro malo (15,60 %).
4.  **El `best_iter` de seed 42 es anómalamente bajo** (\~200 para
    gamma, mae, q055), lo que sugiere que en esa partición el early
    stopping corta temprano por ruido en `valid`. Es parte de la
    varianza que estamos midiendo.

### 7.3 Interpretación honesta

-   **Protocolo (semilla 2026)**: el ensamble cumple `< 15 %` con **1,63
    pp de margen** (13,37 %). `gamma + scale` en la misma semilla queda
    en 14,27 %.
-   **Semilla 7**: `gamma + scale` cumple con **0,26 pp de margen**
    (14,74 %). El ensamble queda en 15,04 % (falla por 0,04 pp).
-   **Semilla 42**: **todos los modelos fallan**. El mejor
    (`gamma +   scale`) queda en 15,16 % (falla por 0,16 pp).
-   **Media entre semillas**: `gamma + scale` = 14,72 % (cumple);
    ensamble = 14,67 % (cumple); `mae + scale` = 14,78 % (cumple).
-   **Mediana entre semillas**: `gamma + scale` = 14,74 % (cumple);
    ensamble = 15,04 % (falla); `mae + scale` = 15,15 % (falla).

**Conclusión**: el modelo **cumple la meta con la semilla de protocolo
pre-registrada** (13,37 %). **Si se prioriza estabilidad**,
`gamma + scale` es la opción más robusta: media y mediana bajo 15 %,
solo falla en 1 de 3 semillas, y por muy poco (0,16 pp).

### 7.4 Contribución de cada iteración

| Iteración | WAPE_test (mejor) | Δ vs anterior |
|----|----|----|
| Baseline (mediana `PROC_REA+UCI+DIAS_PERM`) | 22,70 % | — |
| v4 (XGBoost gamma inicial) | 16,32 % | −6,38 pp |
| v10 (features diccionario + `is_principal`) | 15,93 % | −0,39 pp |
| **v14 (55 vars, CNES)** | **13,37 %** | **−2,56 pp** |
| **Total vs baseline** | — | **−9,33 pp** |

------------------------------------------------------------------------

## 8. Cómo respaldar los resultados

### 8.1 Archivos de respaldo

| Archivo | Contenido | Script |
|------------------------|------------------------|------------------------|
| `datos/log_descarga.csv` | 648 registros de completitud | `00_descarga.R` |
| `datos/base_modelo.rds` | 355.329 × 122 (con CNES, `es_hosp_general` por trazabilidad) | `01_construir_base.R` |
| `datos/base_limpia.rds` | Sin vacías, sin proxies | `02_calidad_proxies.R` |
| `datos/calidad_proxies.rds` | Evidencia de proxies | `02_calidad_proxies.R` |
| `datos/base_modelo_final.rds` | Con variables derivadas | `03_variables_descriptivo.R` |
| `datos/taller_3_data.rds` | Copia empaquetada de `base_modelo_final.rds` | manual / `03` |
| `datos/modelos.rds` | Modelos, predicciones, métricas | `04_modelamiento.R` |
| `figuras/*.png` | Importancia, beeswarm, waterfall, dependencias | `05_shap.R` |

### 8.2 Comandos de verificación

``` r
# 1. Confirmar tamaño y cobertura
base <- readRDS("datos/base_modelo.rds")
cat("Filas:", nrow(base), "| Columnas:", ncol(base),
    "| Hospitales:", length(unique(base$CNES)), "\n")
# Esperado: 355329 | 122 | 2916

# 2. Confirmar cobertura CNES
cat("Cobertura UTI:", mean(base$tiene_uti_cap > 0), "\n")
# Esperado: 0.5855

# 3. Confirmar resultados de la corrida de protocolo
r <- readRDS("datos/modelos.rds")
print(r$tabla)
# Esperado: mejor WAPE_test = 13.36829 ((mae+q055)/2 + scale)

# 4. Reproducir la robustez
for (s in c(2026, 7, 42)) {
  CFG3$semilla <- s
  r <- correr_modelos("A_con_proc", n_bags = 2)
  # Ver tabla en §7.2
}

# 5. SHAP
source("05_shap.R")
s <- correr_shap("A_con_proc")
print(s$importancia[1:10])
```

### 8.3 Estructura del informe

El `taller_3.Rmd` debe incluir:

1.  **Problema**: contexto del IAM en el SUS.
2.  **Datos**: 648 archivos, 355.329 internaciones, dedup `N_AIH` +
    filtros.
3.  **Variables**: proxies excluidas + 55 vars del escenario A
    (`es_hosp_general` fuera del modelo).
4.  **Descriptivo**: histograma de `VAL_TOT`, boxplot por `PROC_REA`,
    tabla por UF.
5.  **Modelos**: tabla maestra de 14 modelos (seed 2026) + **tabla de
    robustez con 3 semillas** + **nota de cambio de ganador** entre
    semillas.
6.  **SHAP**: importancia global, beeswarm, dependencias, waterfalls.
7.  **Conclusiones**:
    -   Párrafo para la gerente financiera.
    -   **Limitación honesta**: "el 13,37 % corresponde al ensamble con
        la semilla de protocolo; en semillas alternativas (7 y 42) el
        ganador cambia a `gamma + scale` (14,74 % y 15,16 %).
        `gamma + scale` es el modelo más estable (media 14,72 %, mediana
        14,74 %). La elección entre protocolo y robustez debe
        explicitarse."
    -   Trabajo futuro: CV-5-fold, IBGE, series temporales.

### 8.4 Qué NO afirmar

-   ❌ "El modelo alcanza 13,37 % en test" → **incompleto**, hay que
    añadir "con la semilla 2026 (protocolo)".
-   ❌ "El modelo generaliza con WAPE \< 15 %" → **falso**: en seed 42
    todos los modelos fallan.
-   ❌ "El ensamble es el mejor modelo" → **solo en seed 2026**; en 7 y
    42 gana `gamma`.
-   ❌ "CNES aporta 2,56 pp" → **parcialmente cierto**, parte del aporte
    es varianza de la partición.

### 8.5 Qué SÍ afirmar

-   ✅ "El ensamble `(mae+q055)/2 + scale` alcanza 13,37 % en test con
    la semilla pre-registrada (2026), cumpliendo la meta."
-   ✅ "`gamma + scale` es el modelo más estable: media 14,72 %, mediana
    14,74 %, rango 0,89 pp entre semillas, y cumple `< 15 %` en 2 de 3
    semillas."
-   ✅ "El ganador cambia con la partición: en 2026 gana el ensamble; en
    7 y 42 gana `gamma + scale`."
-   ✅ "En seed 42 todos los modelos fallan por poco (mejor = 15,16 %, a
    0,16 pp de la meta)."
-   ✅ "El modelo es considerablemente mejor que el baseline de medianas
    (22,7 %), con una mejora de \~9,3 pp."

------------------------------------------------------------------------

## 9. Limitaciones conocidas

1.  **Sensibilidad a la semilla**: `gamma + scale` varía entre 14,27 % y
    15,16 % (rango 0,89 pp); el ensamble entre 13,37 % y 15,60 % (rango
    2,23 pp).
2.  **Cambio de modelo ganador**: el ensamble gana en 2026, `gamma` en 7
    y 42. No hay un modelo que domine en las 3 particiones.
3.  **Seed 42 falla la meta para todos los modelos**: el mejor (`gamma`)
    queda en 15,16 %, a 0,16 pp.
4.  **No hay CV k-fold**: 3 particiones no equivalen a 5-fold.
5.  **`best_iter` anómalo en seed 42**: \~200 para `gamma/mae/q055`,
    indicando que el early stopping corta temprano. Parte de la
    varianza.
6.  **Sin identificación de paciente**: unidad = internación.
7.  **Filtro de `DIAS_PERM > 90`**: elimina casos extremos.
8.  **`CNES` estático** (un mes): no captura cambios.
9.  **`es_hosp_general` constante 0**: en base pero no en modelo. Mapeo
    de `CO_TIPO_UNIDADE == "05"` a verificar.

------------------------------------------------------------------------

## 10. Trabajo futuro

1.  **CV-5-fold por hospital** → mediana de WAPE más robusta que 3
    particiones sueltas.
2.  **Revisar la inestabilidad del early stopping** en seed 42
    (`best_iter` \~200): ¿es por ruido en `valid`? ¿Conviene aumentar
    `early_stopping_rounds` o cambiar `eval_metric`?
3.  **IBGE**: población de referencia, IDH, región de salud.
4.  **Modelos de dos etapas (hurdle)** — probado en v8, sin mejora.
5.  **LightGBM / CatBoost**: comparar contra XGBoost.
6.  **Series temporales**: predecir evolución año a año.
7.  **Revisar el mapeo de `CO_TIPO_UNIDADE`** en CNES: `es_hosp_general`
    siempre 0.
8.  **Decidir entre protocolo (ensamble, 13,37 %) y robustez (`gamma`,
    14,72 % medio)** para el modelo final de producción: depende de si
    se prioriza el resultado puntual o la estabilidad.

------------------------------------------------------------------------

## 11. Autoría y licencia

**Laura Katherine Martínez Castiblanco** · Minería de Datos (2016325) ·
Departamento de Estadística · Universidad Nacional de Colombia · 2026.

Código académico, datos públicos de DATASUS. Se puede reutilizar citando
la fuente.
