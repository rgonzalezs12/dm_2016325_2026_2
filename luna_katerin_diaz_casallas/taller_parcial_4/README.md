# Taller 4 – Minería de texto aplicada al comparador de precios

**Asignatura:** Minería de Datos (2016325) – Universidad Nacional de Colombia  
**Autora:** Luna Katerin Diaz Casallas  
**Lenguaje:** R (probado con R 4.6.1)  
**Aplicación publicada:** https://ldiazca.shinyapps.io/comparador-vitaminas/

Amplía la aplicación del Taller 2 con tres módulos construidos a partir del texto de los anuncios de la categoría **vitaminas** en los mismos tres comercios:

- **Cafam** (drogueriascafam.com.co)
- **La Rebaja Virtual** (larebajavirtual.com)
- **La Alemana** (tudrogueriavirtual.com)

Se conservan el dashboard, la canasta, el catálogo y la actualización. Se agregan un buscador con TF-IDF y BM25, una propuesta automática de emparejamientos entre comercios y una agrupación exploratoria por temas. El corpus usa los anuncios ya almacenados en `comparador_precios.sqlite`.

## Estructura de archivos

```
taller_4/
├── app.R                      # Aplicación Shiny del Taller 2 + buscador de texto
├── db.R                       # Acceso a datos, vistas y consultas
├── scraper.R                  # Extracción (Taller 1 + tolerancia a fallas)
├── validacion.R               # Validación, ahorro, cambios y canasta
├── texto.R                    # Normalización, atributos, TF-IDF, BM25 y emparejamiento
├── reconstruir_texto.R        # Reconstruye tablas y objetos precalculados
├── ejecutar_taller4.R         # Arranque portable (renv, reconstrucción, app o pruebas)
├── taller_4.qmd / taller_4.Rmd # Documento reproducible del análisis
├── taller_4.html              # HTML compilado
├── evaluacion_consultas.csv   # Top-5 por consulta y estrategia (relevancia manual)
├── pares_revisados.csv        # Pares de referencia / revisión manual
├── comparador_precios.sqlite  # Base con tablas nuevas de texto
├── diccionario_datos.md       # Tablas, vistas y columnas
├── renv.lock                  # Dependencias con versiones fijas
├── README.md                  # Este archivo
├── objetos_texto/             # modelo_tfidf.rds, corpus.rds, emparejamientos.rds
├── tests/
│   ├── test_precios.R         # Pruebas del Taller 2
│   └── test_texto.R           # Cinco pruebas del Taller 4
└── raw/                       # Copias crudas heredadas del Taller 2
```

## Requisitos

- **R 4.2 o superior** (el `renv.lock` registra R 4.6.1).
- **Quarto**, para generar el HTML del informe.
- **Google Chrome o Chromium**, solo para la actualización en línea.

Para instalar las versiones exactas de los paquetes, abre R en esta carpeta y ejecuta:

```r
install.packages("renv")
renv::restore()
```

Los paquetes principales del Taller 2 se mantienen (`shiny`, `bslib`, `highcharter`, `DT`, `DBI`, `RSQLite`, `testthat`, etc.). El módulo de texto usa además `Matrix`.

## Cómo ejecutarlo

### Aplicación

```text
Rscript ejecutar_taller4.R
```

El script restaura `renv` si hace falta, crea los objetos de `objetos_texto/` cuando faltan y abre la aplicación. Para forzar la reconstrucción:

```text
Rscript ejecutar_taller4.R --rebuild
```

Para restaurar, reconstruir si es necesario y correr las pruebas sin abrir la app:

```text
Rscript ejecutar_taller4.R --check
```

También se puede abrir solo la aplicación, como en el Taller 2:

```r
shiny::runApp()
```

### Reconstruir objetos de texto

```text
Rscript reconstruir_texto.R
```

Crea o reemplaza `atributos_texto`, `emparejamientos_auto` y `temas_texto` en SQLite, además de los `.rds` en `objetos_texto/`. Tras reconstruir, las marcas de `evaluacion_consultas.csv` y la muestra de `pares_revisados.csv` deben volver a revisarse si se regeneraron.

### Informe

```r
rmarkdown::render("taller_4.Rmd")
# o, si hay Quarto instalado:
# quarto::quarto_render("taller_4.qmd")
```

### Pruebas

```text
Rscript -e "testthat::test_dir('tests')"
```

Las pruebas usan datos pequeños; no consultan los sitios ni modifican la base de la entrega. Verifican la normalización, la extracción de un paquete múltiple, la corrección de consultas, el ranking TF-IDF y el rechazo de presentaciones distintas en el emparejamiento. Las pruebas del Taller 2 siguen pasando.

## Organización del código

**`texto.R`** concentra el procesamiento de lenguaje: normalización, tokenización, extracción de atributos con reglas, distancia de edición, corrección de consultas, TF-IDF disperso, BM25, ranking y propuesta de emparejamientos. La aplicación y el documento llaman a estas funciones sin duplicar la lógica.

**`reconstruir_texto.R`** es el comando único de reconstrucción a partir de la base.

**`app.R`** conserva las pestañas del Taller 2 (dashboard, canasta, catálogo, actualización) y agrega el buscador de texto (corrección opcional, TF-IDF o BM25, precio unitario, temas, equivalentes). La actualización reutiliza el módulo `scraper.R` del Taller 1 (misma recolección por comercio).

**`db.R`**, **`scraper.R`** y **`validacion.R`** se reutilizan del Taller 2 (misma base funcional).

## Base de datos

Además de las tablas y vistas del Taller 2, el script de reconstrucción agrega:

| Objeto | Contenido |
|---|---|
| `atributos_texto` | Texto normalizado y atributos extraídos por anuncio (marca, contenido, unidad, unidades del paquete, variante) |
| `emparejamientos_auto` | Pares propuestos o rechazados entre comercios, con puntaje, método y estado |
| `temas_texto` | Asignación de cada anuncio a un grupo exploratorio |

El detalle de columnas está en `diccionario_datos.md`. Los textos originales de `anuncios` e `historico_productos` no se sobrescriben.

## Hallazgos

Se basan en el corpus reconstruido (1.404 anuncios activos; 172 descartados) y en la aplicación local. Precios en COP, sin envío. Las métricas se verifican en `taller_4.qmd` y en la pestaña **Buscador de texto**.

1. **Emparejamiento: F1 = 1 en modo referencia; precisión baja en modo abierto.** Con umbral 0,35, sobre los pares de comparables (universo restringido a esos anuncios) se obtiene P=1, R=1, F1=1, sin usar EAN/SKU/INVIMA/`id_producto` como entrada. Sobre **toda la categoría**, la precisión abierta es ~0,08 con recall 1 sobre esa referencia; una muestra de 35 pares nuevos revisados estima ~0,71 de aciertos. Hay ~153 componentes en ≥2 comercios y ~46 en los tres; la canasta admite comparables validados y grupos automáticos (`canasta_auto.rds`).
2. **BM25 supera a TF-IDF en Precision@5.** BM25: Precision@5 = 0,80 y MRR@5 = 0,875; TF-IDF: 0,725 y 0,875 (ocho consultas). Fuera de categoría (`champu anticaspa 400`) no hay relevantes en vitaminas y el promedio baja.
3. **Los temas no copian las subcategorías del sitio.** Con k∈[6,10] por silueta (penalizando monopolio) resultan k=9 grupos nombrados; el más grande ~27%. En la app hay filtro por tema y gráfico por comercio.

## Declaración uso de inteligencia artificial

Se usó un asistente de IA para:

- implementar y depurar el módulo `texto.R` y su integración en `app.R`;
- alinear la redacción con las entregas anteriores;
- revisar el cumplimiento del enunciado y separar lo automatizable de la revisión humana.
