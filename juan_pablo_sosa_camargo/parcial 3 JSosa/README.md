# Taller 3 — Predicción del costo de las internaciones por dengue en el SUS

**Asignatura:** Minería de Datos (2016325) · **Enfermedad:** Dengue, CIE-10 **A90** (dengue clásico) y **A91** (dengue hemorrágico) · **Lenguaje:** R

Este trabajo construye, a partir de los microdatos SIH-RD del DATASUS (27 estados, competencias de enero de 2024 a diciembre de 2025), la base de internaciones por dengue en Brasil. Con ella entrena un modelo que predice el valor total pagado por el SUS (`VAL_TOT`) y lo interpreta con valores SHAP.

El informe es `taller_3.qmd`, y su versión renderizada, `taller_3.html`.

## Estructura

```
parcial 3 JSosa/
├── taller_3.qmd / taller_3.html   Informe (Quarto) y versión renderizada
├── R/
│   ├── 00_utils.R                 Diccionarios de decodificación y funciones auxiliares
│   ├── 01_descarga.R              Descarga reproducible SIH-RD (microdatasus), 27 UF x 24 meses
│   ├── 01b_fuentes_adicionales.R  CNES (camas, UCI, tipo de unidad) e IBGE (población 2022)
│   ├── 02_limpieza.R              Calidad de datos, limpieza y construcción de variables
│   ├── 03_descriptivo.R           Análisis descriptivo (tablas y figuras)
│   ├── 04_proxies.R               Partición train/test e identificación de variables proxy
│   ├── 05_modelos.R               Entrenamiento, evaluación y comparación de modelos
│   ├── 06_shap.R                  Interpretación con SHAP
│   └── run_all.R                  Ejecuta todo en orden y renderiza el informe
├── output/
│   ├── figuras/                   Gráficos (PNG) usados en el informe
│   ├── tablas/                    Tablas intermedias (CSV/RDS pequeños)
│   └── modelos/                   Métricas, predicciones de prueba y modelo final
├── diccionario_sih_rd.csv         Diccionario de variables entregado con el enunciado
├── renv.lock                      Dependencias con versiones fijas
└── data/                          (NO se versiona; lo crean los scripts)
```

## Cómo reproducir

Requisitos: R ≥ 4.4, Quarto ≥ 1.4 y conexión a internet (FTP del DATASUS y API del IBGE).

```bash
cd "parcial 3 JSosa"
# 1. Instalar las dependencias con las versiones fijadas
Rscript -e 'install.packages("renv"); renv::restore(lockfile = "renv.lock")'

# 2. Ejecutar todo el análisis, desde la descarga hasta el informe
Rscript R/run_all.R
```

También se puede correr paso a paso (`Rscript R/01_descarga.R`, luego `02_…`, etc.) y renderizar al final con `quarto render taller_3.qmd`.

### Sobre la descarga

- Son 648 archivos `.dbc` (27 UF × 24 meses), unos 29 millones de internaciones de todas las causas. No caben cómodamente en memoria ni en disco en un portátil. Por eso `01_descarga.R` baja **un archivo a la vez**, filtra de inmediato los diagnósticos de dengue y guarda solo ese subconjunto en `data/dengue_raw/`. El archivo original se descarta.
- El script **se puede reanudar**: si se interrumpe, al volver a ejecutarlo omite los archivos ya procesados. `data/log_descarga.csv` registra el total de filas de cada archivo y las de dengue, y con eso se verifica la completitud de las 27 UF × 24 meses.
- Tiempo aproximado: 5 a 7 horas, según la conexión. Memoria pico: < 1 GB.
- Los datos descargados quedan en `data/`, que está en `.gitignore` y **no se sube al repositorio**.

## Resultados principales

- **Población:** 241.121 internaciones por dengue (A90: 227.378; A91: 13.747) de 28,8 millones de internaciones del SUS en 2024–2025. Los 648 archivos (27 UF × 24 meses) están completos.
- **Costo:** mediana de R$ 304 y media de R$ 494 (asimetría de 15,5). Un 11 % de internaciones muy caras concentra el 44 % del gasto.
- **Proxies eliminados:** `VAL_SH`, `VAL_SP` y demás `VAL_*` (suman exactamente `VAL_TOT`), `US_TOT` (`VAL_TOT` en dólares), `QT_DIARIAS` y `PROC_REA`. Con ellos el WAPE caía al 1,8 %.
- **Modelos (WAPE en prueba):** mediana por procedimiento 42,4 % · regresión lineal 21,2 % · Random Forest 12,8 % · XGBoost (log) 10,7 % · **XGBoost con pérdida absoluta 10,14 %** (IC95 9,9–10,4 %), que es el modelo final. Validación temporal 2024→2025: 11,6 %.
- **SHAP:** los días y el uso de UCI explican más de la mitad de la importancia. Les siguen el hospital (nivel de costo, camas de UCI), los días de permanencia y el procedimiento solicitado.

Ver la discusión completa en el informe (`taller_3.html`).
