# Taller 3 - Costo de las internaciones por artrosis de cadera y rodilla en el SUS

Juan Felipe Rojas Casallas - Mineria de Datos (2016325) - 2026-2

**Enfermedad:** artrosis de cadera y rodilla, CIE-10 **M16** (coxartrosis) y **M17** (gonartrosis).

**Pregunta:** que tan bien se puede predecir el costo final (`VAL_TOT`) de una internacion por artrosis de cadera o rodilla en el SUS, y que factores explican ese costo.

El informe es `taller_3.Rmd` y su version en HTML es `taller_3.html`.

## Requisitos

- R 4.5.2 (lo corri en Windows 11).
- Los paquetes con las versiones exactas estan en `renv.lock`. Para instalarlos, abrir R en esta carpeta y correr:

```r
install.packages("renv")
renv::restore()
```

`microdatasus` no esta en CRAN; `renv.lock` lo tiene apuntando a su repositorio de r-universe. Si hay que instalarlo a mano:

```r
install.packages("microdatasus", repos = c("https://rfsaldanha.r-universe.dev", "https://cloud.r-project.org"))
```

- Pandoc para renderizar el informe (viene con RStudio).
- Unos 2 GB libres en disco para los datos y 16 GB de RAM.

## Como reproducir todo

Todos los scripts se corren desde la carpeta `taller_3/`, en este orden.

### 1. Descarga del SIH-RD (`01_descarga.R`)

Descarga los 648 archivos (27 estados x 24 meses de 2024 y 2025) con `microdatasus` y los guarda completos en `data/sih_rd/`, un `.rds` por estado y mes. Tambien deja un log por archivo en `data/log/`.

Con una sola consola se bajan los 27 estados:

```
Rscript 01_descarga.R
```

Pero eso se demora mucho porque el FTP del DATASUS es lento. Yo lo corri en 8 consolas a la vez, cada una con un grupo de estados (el script recibe los estados como argumentos):

```
Rscript 01_descarga.R SP
Rscript 01_descarga.R MG AP
Rscript 01_descarga.R PR PB PI TO
Rscript 01_descarga.R BA ES AM SE
Rscript 01_descarga.R RJ GO MS RR
Rscript 01_descarga.R RS MA RN AC
Rscript 01_descarga.R PE PA MT AL
Rscript 01_descarga.R SC CE DF RO
```

Cuando algunas consolas terminaron, abri otras sobre los estados que iban mas atrasados con la opcion `--al-reves`, que recorre los meses desde diciembre de 2025 hacia atras. Asi dos consolas bajan el mismo estado, cada una desde un extremo:

```
Rscript 01_descarga.R --al-reves AC
```

El script es reanudable: si se corta, al volver a correrlo salta los archivos que ya estan. Si algun archivo falla (sale `FALLO` en la consola), basta con volver a correr `Rscript 01_descarga.R` al final para completar lo que falte. Al final deben quedar 648 archivos con 28.819.891 internaciones en total.

### 2. Fuentes adicionales (`02_fuentes.R`)

```
Rscript 02_fuentes.R
```

Baja el CNES de diciembre de 2024 (camas y tipo de establecimiento), la poblacion 2024 de los municipios del IBGE y dos versiones de la tabla SIGTAP (nombres de procedimientos y valores de diciembre 2024 y enero 2025). Todo queda en `data/aux/`.

### 3. Limpieza, descriptivo, modelos y SHAP

```
Rscript 03_limpieza.R
Rscript 04_descriptivo.R
Rscript 05_proxies.R
Rscript 06_modelos.R
Rscript 07_shap.R
```

- `03_limpieza.R`: lee los 648 archivos en paralelo (8 nucleos), deja solo las internaciones con diagnostico principal M16 o M17, revisa la calidad, limpia y construye las variables. Deja `data/artrosis.rds`.
- `04_descriptivo.R`: tablas y graficos del analisis descriptivo.
- `05_proxies.R`: particion 70/10/20, variables del modelo y evidencia de las variables proxy.
- `06_modelos.R`: entrena y compara 5 modelos, calcula el error por grupos y la validacion en el tiempo.
- `07_shap.R`: valores SHAP del modelo final y sus graficos.

### 4. Informe

```r
rmarkdown::render("taller_3.Rmd")
```

El informe solo lee lo que queda en `resultados/`, no vuelve a correr los modelos.

## Archivos

| Archivo | Que es |
|---|---|
| `01_descarga.R` a `07_shap.R` | Scripts del analisis, en orden |
| `taller_3.Rmd`, `taller_3.html` | Informe y su version renderizada |
| `resultados/` | Tablas (`.csv`), figuras (`figuras/`), resumenes (`.rds`) y el modelo final de LightGBM (`modelo_final.txt`) |
| `diccionario_sih_rd.csv` | Diccionario de las 114 variables del SIH-RD (del enunciado); lo usa `03_limpieza.R` |
| `renv.lock` | Versiones de los paquetes |
| `data/` | Datos descargados e intermedios. **No se sube al repositorio** (esta en `.gitignore`) |

## Notas

- Use LightGBM en vez de XGBoost porque en mi computador Windows bloqueaba la libreria de XGBoost. Los graficos SHAP los hice con `ggplot2` a partir de `predict(type = "contrib")` de LightGBM.
- Las semillas estan fijas (2016325), entonces la particion y los modelos dan lo mismo cada vez.
- Ningun archivo del repositorio pasa de 100 MB.
