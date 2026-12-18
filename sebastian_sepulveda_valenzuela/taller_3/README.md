# Taller 3 — Minería de Datos (Universidad Nacional de Colombia)

**Predicción y explicación del costo hospitalario de internaciones por Hernia Inguinal (CID-10 `K40`) en el SUS de Brasil (2024–2025)**

Este directorio contiene el flujo de trabajo completo y reproducible en **R (`4.6.1`)** y **Quarto (`1.11.9`)** para descargar, depurar, enriquecer (IBGE `brpop` + `CNES-LT/ST`), analizar, modelar e interpretar con TreeSHAP los costos (`VAL_TOT`, en reales brasileños R$) de todas las internaciones hospitalarias del Sistema de Información Hospitalaria (**SIH-RD / DATASUS**) con diagnóstico principal de hernia inguinal (`DIAG_PRINC` inicia con `K40`) en los **27 estados (UF)** de Brasil durante los **24 meses** de enero de 2024 a diciembre de 2025 (**`418,056` internaciones** filtradas desde `28,819,891` registros nacionales).

### Resumen de resultados principales

- **Completitud de descarga:** `648 / 648` archivos (`27 UF × 24 meses`, `100 %`, `0` errores).
- **Fuentes externas integradas:** Población municipal IBGE 2024–2025 (`brpop`, `100.0 %` match) e infraestructura hospitalaria CNES junio 2025 (`CNES-LT` + `CNES-ST`, `99.98 %` match).
- **Proxies eliminadas:** Todas las 19 variables monetarias (`VAL_SH`, `VAL_SP`, `VAL_UTI`, `VAL_UCI`, `US_TOT`, `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES` y 10 descontinuadas en cero; se comprobó la identidad exacta `VAL_SH + VAL_SP + VAL_*_FED + VAL_*_GES == VAL_TOT` en el `100.0000 %` de los casos).
- **Modelo final (`LightGBM` con pérdida L1/MAE, afinado por CV temporal interna):**
  - **Conjunto de prueba temporal futuro (`Q4-2025`, oct–dic 2025, `n = 51,929`):** **`WAPE = 14.06 %`** (margen de `0.94` pp bajo la meta del 15 %; diciembre en `15.72 %` y régimen `FAEC` en `19.54 %`), `MAE = R$ 159.26`, `RMSE = R$ 488.39`, `R² = 0.787` (vs. `39.89 %` de la línea base). En régimen `MAC`: **`WAPE = 8.05 %`**.
  - **Validación aleatoria de respaldo `80/20` (`n = 83,612`):** **`WAPE = 8.49 %`**, `MAE = R$ 88.94`, `RMSE = R$ 312.90`, `R² = 0.878`, sesgo agregado `-1.44 %`.
  - **Partición temporal inicial (`S2-2025`, jul–dic 2025):** **`WAPE = 16.37 %`** global (`7.70 %` en julio, `9.00 %` en agosto y `18.39–21.47 %` entre septiembre y diciembre tras el cambio regulatorio de septiembre de 2025).

---

## Estructura del proyecto

```text
taller_3/
├── README.md                    # Instrucciones de reproducción paso a paso en Windows
├── renv.lock                    # Versiones fijadas de todos los paquetes de R (renv)
├── .gitignore                   # Excluye data/ y cualquier archivo grande (>100 MB)
├── R/
│   ├── 00_setup_renv.R          # Inicialización y snapshot del entorno renv
│   ├── 01_descarga.R            # Descarga reanudable SIH-RD (27 UF × 24 meses) y consolidación Parquet
│   ├── 02_limpieza.R            # Auditoría de calidad, decodificación, edades, fechas, duplicados y costos
│   ├── 03_variables_y_proxies.R # Variables derivadas, IBGE (brpop), CNES y análisis de proxies
│   ├── 04_descriptivo.R         # Análisis descriptivo y 7 figuras exploratorias (incl. FAEC vs. MAC mensual)
│   ├── 05_modelos.R             # CV temporal, 7 modelos, test Q4-2025, respaldo 80/20, estrés S2-2025 y ablaciones
│   ├── 06_shap.R                # Interpretabilidad global, dependencia y casos individuales (TreeSHAP)
│   └── exploratorio/            # Scripts exploratorios de diagnóstico y diseño de validación
├── figuras/                     # 12 gráficos PNG (300 DPI)
├── resultados/                  # Tablas CSV y resúmenes RDS livianos usados por el informe
├── taller_3.qmd                 # Informe técnico en Quarto
├── taller_3.html                # Informe renderizado autocontenido
└── data/                        # (Ignorado por Git — NO se sube al repositorio)
```

---

## Requisitos previos (Windows / PowerShell)

1. **R (`>= 4.4`; verificado en `R 4.6.1`)** en el `PATH` del sistema (`Rscript --version`).
2. **Quarto CLI (`>= 1.5`; verificado en `Quarto 1.11.9`)** en el `PATH` (`quarto --version`).
3. Conexión a internet para restaurar dependencias (`CRAN` + `https://rfsaldanha.r-universe.dev`) y descargar microdatos SIH-RD y CNES.

---

## Reproducción paso a paso en Windows (PowerShell)

Abrir PowerShell dentro de la carpeta `taller_3/`:

### 1. Restaurar el entorno reproducible (`renv`)
```powershell
Rscript -e "if (!requireNamespace('renv', quietly=TRUE)) install.packages('renv'); renv::restore(prompt = FALSE)"
```

### 2. Descarga de microdatos SIH-RD (27 UF × 24 meses = 648 archivos)
Prueba piloto opcional (1 UF, 1 mes):
```powershell
Rscript R/01_descarga.R --piloto --uf SC --anio 2024 --mes 1
```
Descarga completa (reanudable; detecta que el FTP de DATASUS solo es accesible desde Brasil y conmuta automáticamente al espejo S3 mantenido por Raphael Saldanha, autor de `microdatasus`, fuente: https://rfsaldanha.github.io/data-projects/s3-datasus-ftp-mirror.html, leyendo los `.dbc` mediante `microdatasus:::read_dbc()`):
```powershell
Rscript R/01_descarga.R --completo --workers 6
```
Genera `data/raw_k40/UF_AAAAMM.parquet`, `data/k40_2024_2025.parquet` y `resultados/completitud_descarga.csv`.

### 3. Limpieza y control de calidad
```powershell
Rscript R/02_limpieza.R
```

### 4. Ingeniería de variables, fuentes externas (IBGE / CNES) y auditoría de proxies
```powershell
Rscript R/03_variables_y_proxies.R
```

### 5. Análisis descriptivo
```powershell
Rscript R/04_descriptivo.R
```

### 6. Modelamiento predictivo y validación fuera de muestra
```powershell
Rscript R/05_modelos.R --recalcular-cv
```
*(Omitir `--recalcular-cv` reutiliza el caché de la validación cruzada interna si ya existe en `resultados/cv_hiperparametros_lgb.csv`).*

### 7. Interpretación con valores SHAP
```powershell
Rscript R/06_shap.R
```

### 8. Renderizar el informe autocontenido (`taller_3.html`)
```powershell
quarto render taller_3.qmd
```

---

## Control de tamaño y buenas prácticas del repositorio

- Todos los microdatos (`data/`, archivos `.parquet`, `.dbc`, modelos binarios) están excluidos en `.gitignore`.
- Ningún archivo versionable en `taller_3/` supera los 100 MB.
- Todas las semillas aleatorias están fijadas (`set.seed(2026)`).
- El documento `taller_3.qmd` consume exclusivamente los archivos livianos en `resultados/` y `figuras/`, permitiendo renderizar el informe en pocos segundos sin repetir descargas.
