# Taller 3 — Minería de Datos (2016325)

**Predicción del costo de internaciones hospitalarias por Leiomioma del útero (CIE-10: `D25`) en el SUS de Brasil (2024–2025)**

* **Asignatura:** Minería de Datos (2016325) — Universidad Nacional de Colombia
* **Estudiante:** Miguel Ángel Barreto Zabala
* **Enfermedad seleccionada:** Leiomioma del útero — CIE-10 **`D25`** (`D25.0`, `D25.1`, `D25.2`, `D25.9` y `D25`)
* **Lenguaje y reporte:** R (`4.6.0`) + Quarto (`taller_3.qmd` → `taller_3.html`)

---

## Resumen de resultados principales

| Indicador | Resultado |
| :--- | :--- |
| Cobertura SIH-RD descargada | **648 / 648 archivos (100 %)** — 27 estados × 24 meses (2024–2025) |
| Internaciones SUS revisadas | **28.819.891** registros totales |
| Base limpia de estudio (`D25`) | **235.753** internaciones (99,60 % de 236.704 crudos) |
| Fuentes externas integradas | **CNES-ST** (99,98 %), **CNES-LT** (99,98 %) e **IBGE SIDRA** (100 %) |
| Costo total acumulado (`VAL_TOT`) | **R$ 372,35 millones** (Media: R$ 1.579,41 · Mediana: R$ 1.119,64) |
| Variables *proxy* detectadas y eliminadas | 19 variables monetarias (identidad exacta al 100 % con 6 componentes) + `QT_DIARIAS` |
| Modelo ganador (sin *proxies*) | **LightGBM (pérdida L1 / MAE)** |
| **WAPE en prueba (meta < 15 %)** | **7,20 %** ($R^2 = 0,9149$ · MAE = R$ 113,66 · MedAE = R$ 19,02 · Sesgo = -0,16 %) |
| Escenario *ex-ante* (solo ingreso) | **WAPE = 11,08 %** ($R^2 = 0,8288$) |
| Validación temporal (2024 → 2025) | WAPE = 20,98 % (sesgo -10,96 % por expansión tarifaria FAEC/PNRF de +10,6 % en 2025) |

---

## Estructura de la carpeta

```text
taller_3/
├── 01_descarga_datos.R          # Descarga paralela SIH-RD (microdatasus), CNES-ST/LT e IBGE
├── 02_limpieza_y_variables.R    # Auditoria 114 vars, limpieza, decodificacion, cruces y auditoria proxy
├── 03_analisis_descriptivo.R    # Tablas resumen y 8 figuras EDA de alta resolucion
├── 04_modelamiento.R            # 5 familias de modelos, validacion temporal 2024->2025 y ex-ante
├── 05_shap_interpretacion.R     # TreeSHAP exacto global, beeswarm, dependencia y casos individuales
├── taller_3.qmd                 # Documento fuente en Quarto
├── taller_3.html                # Informe final renderizado en HTML autocontenido
├── styles.css                   # Hoja de estilos del informe HTML
├── diccionario_sih_rd.csv       # Diccionario oficial de las 114 variables SIH-RD
├── renv.lock                    # Versiones exactas fijadas de paquetes R
├── .gitignore                   # Excluye data/ y archivos crudos/intermedios (>100 MB prohibidos)
├── README.md                    # Instrucciones completas de reproduccion
└── output/
    ├── figuras/                 # 14 figuras PNG (EDA, auditoria proxy, modelos y SHAP)
    └── tablas/                  # Tablas CSV de auditoria, EDA, metricas de modelos y SHAP
```

> **Nota sobre los datos:** Siguiendo las instrucciones del enunciado, la carpeta `data/` (archivos `.rds`, cachés `.dbc`/filtrados y tablas crudas descargadas) **no se incluye en el repositorio** y está excluida en `.gitignore`.

---

## Instrucciones para reproducir desde cero

### 1. Requisitos previos

* **R ≥ 4.1.0** (desarrollado y verificado en **R 4.6.0**).
* **Quarto ≥ 1.4** (verificado en **Quarto 1.9.36**, incluido en RStudio).
* Conexión a internet para descargar los microdatos oficiales del FTP de DATASUS y la API SIDRA del IBGE.

### 2. Restaurar dependencias con `renv`

Desde la raíz de esta carpeta (`taller_3/`), ejecutar en R:

```r
install.packages("renv")
renv::restore()
```

*(Nota: `microdatasus` v3.0.0 se instala desde `https://rfsaldanha.r-universe.dev` o desde GitHub `remotes::install_github("rfsaldanha/microdatasus")`, e incluye soporte nativo para descompresión `.dbc` sin requerir el paquete `read.dbc`.)*

### 3. Ejecutar la tubería completa de análisis

Desde una terminal (PowerShell / Bash) ubicada en esta carpeta:

```bash
Rscript --vanilla 01_descarga_datos.R
Rscript --vanilla 02_limpieza_y_variables.R
Rscript --vanilla 03_analisis_descriptivo.R
Rscript --vanilla 04_modelamiento.R
Rscript --vanilla 05_shap_interpretacion.R
quarto render taller_3.qmd
```

**Tiempos estimados de ejecución (equipo con 4 núcleos):**

1. `01_descarga_datos.R`: ~35–65 min (depende del servidor FTP de DATASUS; guarda caché por bloque en `data/cache_sih_d25/` y reanuda automáticamente si se interrumpe).
2. `02_limpieza_y_variables.R`: ~1 min.
3. `03_analisis_descriptivo.R`: ~25 s.
4. `04_modelamiento.R`: ~10–15 min (5 familias de modelos + validación temporal + *ex-ante*).
5. `05_shap_interpretacion.R`: ~3 min (TreeSHAP exacto sobre 5.000 internaciones de prueba).
6. `quarto render taller_3.qmd`: ~10 s (genera `taller_3.html` autocontenido).

---

## Fuentes consultadas

* **DATASUS / SIH-RD y CNES:** <https://datasus.saude.gov.br/transferencia-de-arquivos/>
* **OMS — CIE-10 (Bloque D25):** <https://icd.who.int/browse10/2019/en#/D25>
* **SIGTAP (Tabla de Procedimientos del SUS):** <http://sigtap.datasus.gov.br>
* **IBGE SIDRA (Tabla 6579 — Población municipal estimada):** <https://apisidra.ibge.gov.br>
* **Paquete `microdatasus` (v3.0.0):** <https://github.com/rfsaldanha/microdatasus>
