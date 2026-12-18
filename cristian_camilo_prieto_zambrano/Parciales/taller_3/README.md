# Taller 3 — Costo de las internaciones por ACV en el SUS (Brasil, 2024–2025)

**Asignatura:** Minería de Datos (2016325), Universidad Nacional de Colombia.
**Autor:** Cristian Camilo Prieto Zambrano.
**Lenguaje:** R.

**Pregunta:** ¿Qué tan bien se puede predecir el costo final (`VAL\_TOT`) de una internación por accidente cerebrovascular (ACV) agudo en el SUS, a partir de las características del paciente, del hospital, del municipio y de la propia internación, y qué factores explican ese costo?

**Enfermedad:** ACV agudo, diagnóstico principal CIE-10 **I60–I64** (hemorragia subaracnoidea, hemorragia intraencefálica, otras hemorragias intracraneales no traumáticas, infarto cerebral y ACV no especificado).

**Datos:** SIH-RD (AIH reducida) del DATASUS, 27 estados × 24 meses de competencia (2024 y 2025). Población de estudio: 527.628 internaciones.

**Resultado principal:** con la información al alta, un XGBoost predice el costo con un **WAPE de 12,85 %** en un conjunto de prueba no usado para entrenar (meta: < 15 %). Con la información al ingreso, el WAPE es de 56,1 %.

\---

## 1\. Contenido de la carpeta

|Archivo o carpeta|Contenido|
|-|-|
|`taller\_3.qmd`|Documento principal: problema, datos, calidad, variables, proxies, descriptivo, modelos, SHAP y conclusiones.|
|`taller\_3.html`|Documento renderizado (autocontenido).|
|`decisiones.md`|Bitácora de todas las decisiones de calidad, variables, proxies y modelamiento, con su evidencia.|
|`R/01\_descarga.R`|Descarga reproducible del SIH-RD con `microdatasus` y filtro I60–I64.|
|`R/02\_union\_diagnostico.R`|Unión de los 648 archivos y diagnóstico de calidad.|
|`R/03\_limpieza.R`|Limpieza, decodificación y construcción de variables.|
|`R/04\_proxies.R`|Evidencia de variables proxy y partición entrenamiento/prueba.|
|`R/05\_modelos.R`|Regresión lineal y XGBoost en dos escenarios, y ablación.|
|`R/06\_shap.R`|Interpretación del modelo final con SHAP.|
|`R/07\_descriptivo.R`|Análisis descriptivo.|
|`R/08\_resultados.R`|Tablas y figuras de descarga y evaluación para el documento.|
|`R/funciones.R`|Funciones compartidas (métricas, variables del modelo, entrenamiento).|
|`tablas/`|Resúmenes en CSV que lee el documento.|
|`figuras/`|Figuras que usa el documento.|
|`renv.lock`|Versiones fijas de los paquetes.|

**No incluidos en el repositorio** (están en `.gitignore`): la carpeta `data/`, con los datos descargados, las bases intermedias y los modelos entrenados. Se regeneran con los scripts.

## 2\. Requisitos

* R 4.4 o superior y RStudio (con Quarto, que viene incluido) para renderizar el documento.
* Conexión a internet para la descarga (servidor FTP del DATASUS).
* Unos 8 GB de RAM.

Instalar las dependencias con las versiones fijadas:

```r
install.packages("renv")
renv::restore()
```

Paquetes principales: `microdatasus`, `dplyr`, `Matrix`, `xgboost` (3.2), `shapviz`, `ggplot2`, `scales`, `knitr`.

## 3\. Cómo reproducir el análisis

El directorio de trabajo debe ser esta carpeta (`taller\_3/`); con el proyecto `taller\_3.Rproj` abierto ya lo es. Ejecutar los scripts en orden:

```r
source("R/01\_descarga.R")            # \~3,5 horas (648 archivos del FTP del DATASUS)
source("R/02\_union\_diagnostico.R")   # \~3 min
source("R/03\_limpieza.R")            # \~2 min
source("R/04\_proxies.R")             # \~2 min
source("R/05\_modelos.R")             # \~15 min (incluye la ablación)
source("R/06\_shap.R")                # \~2 min
source("R/07\_descriptivo.R")         # \~2 min
source("R/08\_resultados.R")          # < 1 min
```

Luego renderizar el documento (botón **Render** de RStudio o en la terminal):

```
quarto render taller\_3.qmd
```

Tiempos medidos en un portátil con Windows 11.

**Notas:**

* `01\_descarga.R` se puede interrumpir y reanudar: omite los archivos que ya existen y reintenta los que fallaron (hasta 3 intentos por archivo). Registra cada archivo en `data/log\_descarga.csv`.
* El documento lee solo `tablas/` y `figuras/`, así que se puede renderizar sin volver a descargar los datos.
* Las semillas están fijas (`2026`). XGBoost entrena con varios hilos, por lo que los resultados pueden variar en la última cifra decimal entre equipos.

## 4\. Decisiones principales

El detalle y la evidencia están en `decisiones.md` y en el documento.

* **Población:** internaciones con `DIAG\_PRINC` I60–I64 **pagadas** en 2024–2025 (los archivos están por mes de competencia).
* **Exclusiones:** 681 AIH de larga permanencia (`IDENT = 5`, estancias crónicas facturadas por tramos), 7 con `VAL\_TOT` = 0 y 37 con edad no plausible.
* **Variables proxy eliminadas:** `VAL\_SH`, `VAL\_SP`, `VAL\_UTI`, `VAL\_UCI` y complementos (su suma reconstruye `VAL\_TOT` exactamente), `US\_TOT` (el costo en dólares), `QT\_DIARIAS` y `DIAR\_ACOM` (conteos de facturación).
* **Modelos:** regresión lineal y XGBoost sobre log(`VAL\_TOT`), en dos escenarios (información al ingreso y al alta), con partición 80/20 fija.

## 5\. Declaración de uso de inteligencia artificial

En este taller se usó **Claude** (Anthropic), un asistente de inteligencia artificial.

* **Código:** optimización y ajuste de los scripts en R/ (descarga, unión, limpieza, proxies, modelos, SHAP, análisis descriptivo y resultados), tomando como base código del autor, basado principalmente en los fragmentos de código vistos en las notas de clase.
* **Análisis:** apoyo para corroborar la toma de decisiones metodológicas (calidad de datos, selección de variables proxy, interpretación de resultados de los modelos y gráficos SHAP) y para estructurar la bitácora, siendo todas las decisiones planteadas y definidas por el autor.
* **Redacción:** apoyo en la redacción y organización estructural de los archivos de texto (taller\_3.qmd y este README).
* **Depuración:** errores de instalación de paquetes, de codificación de texto y de Git.

**Verificación:** cada script fue ejecutado con los datos reales y sus salidas fueron revisadas por el autor antes de avanzar al siguiente paso. Las decisiones de limpieza y de variables proxy se tomaron tras revisar la evidencia correspondiente (registrada en decisiones.md), y todas las cifras reportadas en el documento provienen directamente de las tablas generadas por los scripts.

## 6\. Limitaciones

* La AIH es un documento de cobro: registra lo que se paga, no el estado clínico; las comorbilidades están subregistradas y el 76 % de los ACV no especifica su tipo.
* `VAL\_TOT` es lo que paga el SUS según su tabla, no el costo real del hospital.
* El modelo con mejor desempeño usa información que solo se conoce al alta (UCI, días, procedimiento).
* No se integraron fuentes externas (CNES, IBGE); quedan como trabajo futuro.

