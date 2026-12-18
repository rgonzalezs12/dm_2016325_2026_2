# Taller 3 — Predicción del Costo Hospitalario en Litiasis Urinaria (CIE-10 N20–N23) en el SUS (2024–2025)

**Asignatura:** Minería de Datos (2016325)  
**Autor:** Brayan Camilo Moreno Villalobos  
**Enfermedad seleccionada:** Litiasis urinaria / urolitiasis (CIE-10 `N20`–`N23` en `DIAG_PRINC`)  
**Variable objetivo:** `VAL_TOT` (valor total pagado por la AIH en reales brasileños, R$)

---

## Estructura autocontenida de `taller_3/`

- `01_descarga.R`: Descarga iterativa e incremental desde DATASUS (`SIH-RD`) para las 27 unidades federativas (UF) y los 24 meses de 2024–2025 mediante `microdatasus`, filtrando inmediatamente por `DIAG_PRINC` (`^N2[0-3]`), guardando los chunks y el consolidado en `data_filtrada/` (excluida por `.gitignore`) y copiando `verificacion_completitud.txt` en `resultados/`.
- `02_limpieza_y_proxies.R`: Audita las 114 variables con `diccionario_sih_rd.csv`, verifica coherencia de fechas (`DT_INTER`, `DT_SAIDA`, `DIAS_PERM`) y duplicados de `N_AIH`, unifica `IDADE` + `COD_IDADE`, decodifica categorías DATASUS, construye variables derivadas, genera evidencia cuantitativa y algebraica de las 19 variables proxy del costo (`evidencia_proxies_costo.csv`, `verificacion_identidad_proxies.txt`) y guarda la base limpia sin proxies en `data_filtrada/sih_rd_limpio_sin_proxies.rds` (`301,892` filas × `47` columnas).
- `03_analisis_descriptivo.R`: Calcula tablas y gráficos descriptivos requeridos en la sección 4.4 (distribución de `VAL_TOT`, faltantes, evolución por año/mes, estado, región, sexo, grupo etario, raza/color, carácter, especialidad, UCI, tramos de permanencia, desenlace/mortalidad y top 15 hospitales `CNES`).
- `04_modelamiento_y_shap.R`: Partición `80/20` (`241,513` train / `60,379` test), preprocesamiento sin fuga (*out-of-fold target encoding* en 5 pliegues), comparación de **Regresión Ridge (`glmnet`)** vs. **XGBoost Histograma + L1**, evaluación por **WAPE < 15 %** y cálculo de valores **TreeSHAP** (importancia global, *beeswarm*, 3 gráficos de dependencia y explicación individual de caso alto y bajo).
- `diccionario_sih_rd.csv`: Diccionario de las 114 variables del archivo SIH-RD.
- `resultados/`: Carpeta unificada con todas las salidas ligeras (`.csv`, `.txt`, `.rds` de resúmenes y `.png`) requeridas por `taller_3.qmd`.
- `taller_3.qmd` y `taller_3.html`: Informe técnico reproducible en Quarto y su versión autocontenida en HTML.
- `renv.lock` y `.gitignore`: Versiones exactas de paquetes de R (`R 4.5.1`) y reglas de exclusión de microdatos pesados.

---

## Instrucciones de reproducción

Ubíquese directamente dentro de la carpeta `taller_3/` (por ejemplo, `cd <carpeta_personal>/taller_3`):

### 1. Restaurar el entorno de R (`renv.lock`)
Requisitos: **R >= 4.5** y **Quarto CLI**.

```powershell
Rscript -e "if (!requireNamespace('renv', quietly = TRUE)) install.packages('renv'); renv::restore(lockfile = 'renv.lock', prompt = FALSE)"
```

### 2. Ejecutar el flujo completo de punta a punta
Desde la misma carpeta `taller_3/`:

```powershell
# 1. Descarga incremental de las 648 combinaciones UF x mes (2024-2025)
Rscript 01_descarga.R

# 2. Auditoría de 114 variables, limpieza, ingeniería de variables y eliminación de proxies
Rscript 02_limpieza_y_proxies.R

# 3. Análisis descriptivo (tablas y gráficos en resultados/)
Rscript 03_analisis_descriptivo.R

# 4. Entrenamiento, comparación de modelos (WAPE < 15%) e interpretación SHAP
Rscript 04_modelamiento_y_shap.R

# 5. Renderizado del informe final a HTML autocontenido
quarto render taller_3.qmd
```

*(Todos los scripts incluyen además `detectar_dir_taller()`, por lo que también funcionan si se invocan desde un directorio superior con `Rscript .../taller_3/02_limpieza_y_proxies.R`).*

---

## Regla de repositorio y datos

- Los microdatos descargados y filtrados (`data_filtrada/`) están excluidos en `.gitignore` y nunca se suben al repositorio; en cambio, los resúmenes ligeros en `resultados/*.rds` están permitidos explícitamente (`!resultados/*.rds`).
- Todos los archivos versionados están muy por debajo del límite de **100 MB** (`taller_3.html` < `3 MB`).
