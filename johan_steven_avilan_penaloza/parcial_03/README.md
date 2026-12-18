# Taller 3 · Minería de Datos — Costo de internaciones por fractura de pierna (CIE-10 S82) en el SUS

Predicción del valor total pagado por el SUS (`VAL_TOT`) por cada internación con diagnóstico principal **S82 – Fractura de la pierna, inclusive el tobillo**, en todo Brasil, competencias de enero de 2024 a diciembre de 2025 (SIH-RD / DATASUS).

* Informe: [`taller_3.qmd`](taller_3.qmd) y su versión renderizada `taller_3.html`.
* Modelo final: LightGBM con pérdida L1 sobre log(VAL_TOT), sin variables proxy del costo. Métrica: WAPE en un conjunto de prueba (20 %) que no se usó para entrenar.

## Estructura

```
taller_3/
├── README.md
├── taller_3.qmd / taller_3.html      informe (descriptivo incluido)
├── run_all.R                          ejecuta todo el flujo
├── renv.lock                          versiones fijas de los paquetes
├── diccionario_sih_rd.csv             diccionario de las 114 variables (insumo)
├── R/
│   ├── 00_setup.R                     paquetes, rutas, parámetros, funciones
│   ├── funciones_modelo.R             variables, partición, codificación, LightGBM
│   ├── 01_descarga_sih.R              descarga SIH-RD 27 UF x 24 meses (microdatasus)
│   ├── 01b_descarga_sih_sp.R          descarga SIH-SP (procedimientos y materiales de las AIH S82)
│   ├── 02_descarga_fuentes_externas.R CNES (camas, tipo) e IBGE (población)
│   ├── 03_calidad_limpieza.R          completitud, columnas, edad, fechas, duplicados, costos
│   ├── 04_construccion_variables.R    decodificación y variables derivadas
│   ├── 05_proxies.R                   evidencia y decisión sobre variables proxy
│   ├── 06_modelamiento.R              regresión lineal, Random Forest, LightGBM
│   └── 07_shap.R                      interpretación SHAP
├── output/                            tablas, figuras y modelo (sin microdatos)
└── data/                              (NO se sube: lo crea el script de descarga)
```

## Requisitos

* R ≥ 4.3 y [Quarto](https://quarto.org) ≥ 1.4.
* ~5 GB libres en disco y 8 GB de RAM.
* `microdatasus` ≥ 3.0.0 (usa `read_dbc()`).
* Conexión a internet. Por defecto los `.dbc` se bajan del espejo público del FTP de DATASUS (`datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com`), porque el FTP oficial bloquea conexiones desde fuera de Brasil. Desde Brasil puede usarse el FTP oficial con `FUENTE <- "ftp"` en `R/01_descarga_sih.R` y `R/02_descarga_fuentes_externas.R`.

## Cómo reproducir

Desde la carpeta `taller_3/`:

```r
# 1. Instalar las versiones fijas de los paquetes
install.packages("renv")
renv::restore()
```

```bash
# 2. Ejecutar todo (descarga + análisis + informe)
Rscript run_all.R
```

O paso a paso:

| Paso | Script | Tiempo aproximado |
|---|---|---|
| 1 | `Rscript R/01_descarga_sih.R` | 3-6 h (648 archivos; reanudable) |
| 1b | `Rscript R/01b_descarga_sih_sp.R` (se puede lanzar 2-3 veces en paralelo) | 3-5 h |
| 2 | `Rscript R/02_descarga_fuentes_externas.R` | 15-30 min |
| 3 | `Rscript R/03_calidad_limpieza.R` | < 5 min |
| 4 | `Rscript R/04_construccion_variables.R` | < 5 min |
| 5 | `Rscript R/05_proxies.R` | 5-15 min |
| 6 | `Rscript R/06_modelamiento.R` | 20-60 min |
| 7 | `Rscript R/07_shap.R` | < 5 min |
| 8 | `quarto render taller_3.qmd` | < 2 min |

**Si la descarga se interrumpe**, vuelva a ejecutar `R/01_descarga_sih.R`: salta los archivos ya descargados. Al final informa si falta alguna combinación UF-mes.

## Decisiones principales

* **Manejo del volumen:** se descarga un archivo UF-mes a la vez y se filtra `DIAG_PRINC` = S82 al leerlo; solo se guarda el subconjunto.
* **Unidad de análisis:** la internación (`N_AIH`). Los duplicados idénticos se eliminan y las AIH con varios registros (continuación o larga permanencia) se agregan sumando valores y días.
* **Exclusiones:** `VAL_TOT` nulo o ≤ 0 y fecha de salida anterior a la de ingreso. Los costos extremos se conservan y se marcan.
* **Proxies eliminadas:** `VAL_SH`, `VAL_SP`, `VAL_SH_FED`, `VAL_SP_FED`, `VAL_SH_GES`, `VAL_SP_GES`, `VAL_UTI`, `VAL_UCI`, `US_TOT`. Se conservan las cantidades (días, diarias, días de UCI) y el procedimiento.
* **Codificaciones fuera de pliegue:** costo típico del hospital y del procedimiento, e índice de precio del hospital (nunca usan el costo de la propia internación).
* **Modelo final:** LightGBM con pérdida L1 sobre log(VAL_TOT) (predice la mediana, que minimiza el WAPE).
* **Partición:** 70 % entrenamiento / 10 % validación / 20 % prueba, semilla 2026. Validación adicional fuera de tiempo (julio-diciembre de 2025).

## Fuentes

* DATASUS – SIH/SUS: <https://datasus.saude.gov.br/transferencia-de-arquivos/>
* microdatasus: <https://github.com/rfsaldanha/microdatasus>
* CIE-10 (OMS): <https://icd.who.int/browse10/2019/en>
* SIGTAP: <http://sigtap.datasus.gov.br>
* CNES (CNES-LT, CNES-ST) vía microdatasus; IBGE/SIDRA tabla 6579 vía `sidrar`.
