# Taller 3 — Costo de las internaciones por colelitiasis (CIE-10 K80) en el SUS

Minería de Datos (2016325) · Universidad Nacional de Colombia
David Esteban Márquez Bayona

Predicción del valor total pagado por el SUS (`VAL_TOT`) en cada internación por colelitiasis en Brasil (SIH-RD, competencias 2024–2025) e interpretación del modelo con SHAP. El informe está en `Parcial_3.qmd` y su versión renderizada en `Parcial_3.html`.

## Requisitos

- R ≥ 4.5 y [Quarto](https://quarto.org) ≥ 1.4.
- Paquetes con versiones fijas en `renv.lock`. Para instalarlos:

```r
install.packages("renv")
renv::restore()
```

- Unos 8 GB de RAM y conexión a internet para la descarga (el FTP de DATASUS puede tardar varias horas).

## Cómo reproducir el análisis

Abrir el proyecto `Parcial_3.Rproj` (así el directorio de trabajo es esta carpeta y `renv` se activa solo) y ejecutar los scripts en orden:

| Paso | Script | Qué hace | Salida |
|---|---|---|---|
| 1 | `01_descarga.R` | Descarga SIH-RD de las 27 UF, 24 meses, con `microdatasus`, y filtra `DIAG_PRINC` K80 | `data/k80_XX.parquet` |
| 2 | `02_limpieza.R` | Calidad de datos: columnas vacías y constantes, codificación, edad, fechas, duplicados, nulos y extremos | `data_limpia/k80_limpio.parquet` |
| 3 | `03_variables.R` | Construcción de variables (región, fuera del municipio, tiempo, UCI, procedimiento, diagnósticos, hospital) | `data_limpia/k80_variables.parquet` |
| 3b | `03b_ibge.R` | Integración con el IBGE (SIDRA, paquete `sidrar`): población (tabla 6579) y PIB municipal (tabla 5938) del municipio de residencia y del hospital; descriptivo por tamaño del municipio. No modifica `k80_variables.parquet` | `data/ibge_municipios.parquet`, `data_limpia/k80_ibge.parquet`, `resultados/descriptivo/ibge_*` |
| 4 | `04_proxies.R` | Evidencia de variables proxy del costo | `resultados/proxies_*.csv` |
| 5 | `05_modelos.R` | Partición, efecto del hospital y comparación de seis modelos (referencia, árbol de decisión, regresión lineal, Random Forest, LightGBM, XGBoost); robustez temporal | `resultados/modelos_comparacion.csv`, `resultados/wape_*.csv`, `resultados/arbol_decision.png`, `resultados/xgb_final.ubj`, `data_limpia/modelo_final.rds` |
| 5b | `05b_modelos.R` | Random Forest cuantílico (modelo final): diagnóstico frente a XGBoost, bootstrap del WAPE, subgrupos y prueba temporal (~10 min) | `resultados/rf_vs_xgb_diagnostico.csv`, `resultados/bootstrap_wape.csv`, `resultados/wape_*_rf.csv`, `data_limpia/rf_final.rds` |
| 5c | `05c_ibge.R` | Sensibilidad: el mismo Random Forest con y sin las variables del IBGE (misma partición y semilla), IC bootstrap de la diferencia y permutación. No cambia el modelo final (~10 min) | `resultados/ibge_sensibilidad.csv` |
| 6 | `06_shap.R` | SHAP exacto (TreeSHAP) del XGBoost, como verificación | `resultados/shap_*` |
| 6b | `06b_shap.R` | Kernel SHAP del Random Forest (modelo final). El parámetro `OPCION` ("A", "B", "C") fija cuántos casos se explican y el tiempo (~40 min a ~5 h) | `resultados/shap_rf_*` |
| 7 | `07_descriptivo.R` | Análisis descriptivo de la población y del costo | `resultados/descriptivo/` |
| 8 | `quarto render Parcial_3.qmd` | Informe final | `Parcial_3.html` |

```r
scripts <- c("01_descarga.R", "02_limpieza.R", "03_variables.R", "03b_ibge.R",
             "04_proxies.R", "05_modelos.R", "05b_modelos.R", "05c_ibge.R",
             "06_shap.R", "06b_shap.R", "07_descriptivo.R")
for (s in scripts) source(s, echo = TRUE)
```

```bash
quarto render Parcial_3.qmd
```

Las semillas son fijas (`set.seed(2026)`). Los tiempos aproximados son: descarga, varias horas; `05_modelos.R`, alrededor de una hora; `05b_modelos.R` y `05c_ibge.R`, 5–10 minutos cada uno; `06b_shap.R`, de 40 minutos a 5 horas según `OPCION`; el resto, pocos minutos.

## Datos

Los datos descargados (`data/`) y los intermedios (`data_limpia/`) **no se incluyen en el repositorio** (ver `.gitignore`); se regeneran con los pasos 1 a 3. El diccionario de variables es `diccionario_sih_rd.csv`, entregado con el enunciado.

## Resultados principales

- 622.220 internaciones por K80 en las 27 UF; costo total de R$ 944,7 millones.
- Modelo final: Random Forest cuantílico, sin variables proxy, con **WAPE de 8,9 % en prueba** (IC 95 %: 8,7–9,0 %; meta < 15 %). Se compara con una referencia por procedimiento, un árbol de decisión, una regresión lineal, LightGBM (12,3 %) y XGBoost (12,9 %).
- Principales determinantes del costo: hospital, tipo de cama y procedimiento, mes y UF, días de UCI y de estancia.