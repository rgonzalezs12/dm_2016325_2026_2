# global.R - Se ejecuta una sola vez al iniciar la app (Clase 11: global.R).
# Carga paquetes, configuración y los módulos de la aplicación.
#
# Los módulos scraper.R y sql_consult.R también se pueden ejecutar como script
# (Rscript scraper.R / Rscript sql_consult.R). Dentro de la app solo se quieren
# sus funciones, por eso se apaga la opción de ejecución automática.

options(taller2.ejecutar = FALSE)

# ---- 1. Paquetes ----------------------------------------------------------

library(shiny)
library(bslib)
library(DT)
library(highcharter)
library(DBI)
library(RSQLite)
library(dplyr)
library(tibble)
library(stringr)
library(readr)
library(promises)
library(future)

# Las actualizaciones corren en un proceso aparte para no bloquear la app
# (Anexo B: ExtendedTask + future_promise).
plan(multisession)

# ---- 2. Configuración -----------------------------------------------------

# Un color fijo por comercio en toda la aplicación (Módulo 5).
COLORES <- c(Carulla = "#7CB342", Exito = "#E0B400", Jumbo = "#1B8A3A")

# Formato colombiano en los gráficos de highcharter: 12.900,5
opciones_hc <- getOption("highcharter.lang")
opciones_hc$decimalPoint <- ","
opciones_hc$thousandsSep <- "."
options(highcharter.lang = opciones_hc)

# ---- 3. Módulos -----------------------------------------------------------

source("validacion.R", encoding = "UTF-8")
source("scraper.R", encoding = "UTF-8")
source("db.R", encoding = "UTF-8")
source("sql_consult.R", encoding = "UTF-8")
source("graficos.R", encoding = "UTF-8")
source("texto.R", encoding = "UTF-8")     # minería de texto (Taller 4)
source("indice.R", encoding = "UTF-8")    # tablas y objetos precalculados

# Si la base no existe (por ejemplo, un despliegue nuevo), la app lo avisa en
# la interfaz en lugar de fallar con un error técnico.
BASE_DISPONIBLE <- file.exists(ruta_base())

# Los objetos de texto se precalculan con Rscript reconstruir.R. Si faltan (por
# ejemplo, en un despliegue nuevo) se crean una sola vez al iniciar.
if (BASE_DISPONIBLE && !file.exists(RUTA_MODELO)) reconstruir_texto()

# Validar o rechazar emparejamientos modifica la base: solo en el equipo local.
# En shinyapps.io (que define R_CONFIG_ACTIVE) los botones no aparecen.
PERMITIR_REVISION <- getOption("taller4.revision", Sys.getenv("R_CONFIG_ACTIVE") != "shinyapps")

# ¿Hay Chrome para hacer scraping en línea? Se revisa una sola vez al iniciar.
SCRAPING_DISPONIBLE <- scraper_disponible()
