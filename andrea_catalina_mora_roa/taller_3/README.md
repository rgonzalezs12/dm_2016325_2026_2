# Taller 3: costo de las internaciones por desprendimiento de retina (CID-10 H33) en el SUS

**Asignatura:** Minería de Datos (2016325), Universidad Nacional de Colombia
**Estudiante:** Andrea Catalina Mora Roa
**Enfermedad:** desprendimiento y desgarro de la retina, CID-10 **H33** (H33.0 a H33.5)
**Datos:** SIH-RD (AIH reducida) del DATASUS, 27 estados, enero de 2024 a diciembre de 2025

Pregunta: ¿qué tan bien se puede predecir el costo final (`VAL_TOT`) de una internación por desprendimiento de retina en el SUS, y qué factores lo explican?

El informe completo está en `taller_3.qmd` y en su versión renderizada `taller_3.html`.

## Estructura

```
taller_3/
├── README.md
├── taller_3.qmd                 # informe (Quarto)
├── taller_3.html                # informe renderizado
├── diccionario_sih_rd.csv       # diccionario de variables entregado con el enunciado
├── renv.lock                    # versiones fijas de los paquetes
├── R/
│   ├── 01_descarga.R            # descarga SIH-RD (648 archivos) y filtra H33
│   ├── 01b_descarga_inversa.R   # opcional: segundo proceso en paralelo
│   ├── 01c_descarga_cnes.R      # fuente adicional: camas por hospital (CNES-LT)
│   ├── 02_limpieza.R            # calidad de datos, limpieza y variables
│   └── 03_modelos.R             # proxies, modelos, evaluación y SHAP
├── salidas/                     # tablas y objetos pequeños que usa el informe
└── datos/                       # NO se sube al repositorio (.gitignore)
```

## Cómo reproducir el análisis

Requisitos: R (probado con 4.6.1), RStudio con Quarto y conexión a internet para el FTP del DATASUS.

1. Abrir `taller_3.Rproj` en RStudio y restaurar los paquetes:
   ```r
   renv::restore()
   ```
2. Descargar los datos (varias horas; se puede interrumpir y reanudar):
   ```r
   source("R/01_descarga.R")
   ```
   Para hacerlo en la mitad del tiempo, lanzar `R/01_descarga.R` y `R/01b_descarga_inversa.R` al mismo tiempo como *Background Jobs* de RStudio, con la carpeta `taller_3` como directorio de trabajo. Si algún archivo falla, volver a correr `R/01_descarga.R`: solo intentará los que faltan y al final une todo en `datos/sih_h33_2024_2025.parquet`.
3. Descargar las camas de los hospitales (unos minutos):
   ```r
   source("R/01c_descarga_cnes.R")
   ```
4. Limpiar y construir variables:
   ```r
   source("R/02_limpieza.R")
   ```
5. Entrenar, evaluar e interpretar los modelos (unos 20 a 40 minutos):
   ```r
   source("R/03_modelos.R")
   ```
6. Renderizar el informe: botón **Render** de RStudio sobre `taller_3.qmd`, o en la Terminal:
   ```
   quarto render taller_3.qmd
   ```

Todos los procesos aleatorios usan la semilla `2016325`.

## Decisiones principales

- **Volumen:** se descarga un archivo (estado, mes) a la vez y se guarda solo lo que tiene H33, para no cargar decenas de millones de registros en memoria.
- **Unidad de análisis:** una fila por internación (`N_AIH`); los registros repetidos de una misma AIH se consolidan sumando valores y días.
- **Costos:** se excluyen los `VAL_TOT` nulos o iguales a cero; los extremos se conservan y se marcan.
- **Proxies eliminadas:** `VAL_SH`, `VAL_SP`, `VAL_UTI`/`VAL_UCI`, los complementos `*_FED` y `*_GES`, `US_TOT`, `QT_DIARIAS` y `DIAR_ACOM`. La evidencia está en la sección 6 del informe.
- **Métrica:** WAPE en un 20 % de prueba que no se usa para entrenar. Meta: menos de 15 %.
