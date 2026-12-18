# Taller 3 - Costo de las internaciones por trastornos del humor (CIE-10 F30-F39) en el SUS

Predicción del costo final (`VAL_TOT`) de las internaciones por trastornos del humor en el SUS de Brasil (SIH-RD, 2024-2025) e interpretación con SHAP. Lenguaje: R.

## Estructura

```         
taller_3/
├── taller_3.qmd        # documento principal
├── taller_3.html       # versión renderizada
├── README.md
├── renv.lock           # versiones fijas de los paquetes
├── scripts/            # 01 a 08, se ejecutan en orden
├── salidas/            # tablas, figuras, resultados de modelos y SHAP (se generan)
└── datos/              # NO se sube al repositorio (se genera con el script 01)
```

## Cómo reproducir (desde la carpeta `taller_3/`)

Todos los scripts usan rutas relativas: abre R con `taller_3/` como directorio de trabajo.

1.  Restaurar paquetes: `renv::restore()`. (`microdatasus` se instala desde GitHub: `remotes::install_github("rfsaldanha/microdatasus")`.)
2.  Ejecutar los scripts en este orden:

| Script | Qué hace | Salida |
|----|----|----|
| `01_descarga.R` | Descarga SIH-RD de los 27 estados y 24 meses y filtra F30-F39. **Tarda horas** y es reanudable. | `datos/sih_f30_f39.rds` |
| `02_diagnostico_calidad.R` | Diagnóstico de calidad: cobertura, columnas vacías, edad, fechas, duplicados, costos | consola |
| `03_diagnostico_internaciones.R` | Comprueba la estructura por `N_AIH`, los ceros y los proxies | consola |
| `04_limpieza.R` | Descarta columnas y consolida las facturas mensuales por internación | `datos/internaciones.rds`, `salidas/columnas_descartadas.csv`, `salidas/flujo_datos.csv` |
| `05_variables_proxies.R` | Define la población de modelamiento, construye variables y evidencia de proxies | `datos/modelo_base.rds`, `salidas/proxies_evidencia.csv`, `salidas/flujo_modelo.csv` |
| `06_modelos.R` | Entrena y compara GLM Gamma y XGBoost en tres escenarios (`USAR_PROC <- FALSE` para el modelo final). **Tarda** | `salidas/resultados_modelos.csv`, `salidas/xgb_*.json` |
| `07_descriptivo.R` | Análisis descriptivo | `salidas/tablas/`, `salidas/figuras/` |
| `08_shap.R` | Interpretación SHAP del modelo final (`USAR_PROC <- FALSE`, escenario `S1_con_dias`) | `salidas/shap/` |

3.  Renderizar el informe: `quarto render taller_3.qmd` (solo lee las tablas y figuras de `salidas/`).

## Notas

- Semilla fija `4027` en `06_modelos.R` y `08_shap.R`: deben coincidir para reconstruir la misma partición.
- Los datos descargados no se incluyen en el repositorio (`datos/` está en `.gitignore`); ningún archivo supera 100 MB.
- Decisiones de limpieza, variables proxy y escenarios: ver las secciones correspondientes de `taller_3.qmd`.
- Los scripts `02` y `03` solo imprimen en consola; se conservan porque documentan la evidencia de calidad de datos.
