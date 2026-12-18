# =============================================================================
# global.R  -  Carga de dependencias, modulos y constantes de la aplicacion
# -----------------------------------------------------------------------------
# Se ejecuta una vez al arrancar la app (Shiny). Aqui NO hay SQL ni logica de
# servidor: solo fuentes y configuracion compartida.
# =============================================================================

suppressPackageStartupMessages({
  library(shiny)
  library(bslib)
  library(dplyr)
  library(tidyr)
  library(stringr)
  library(purrr)
  library(highcharter)
  library(DT)
  library(future)
  library(promises)
  library(jsonlite)
})

# Rutas relativas a la raiz del proyecto (sin setwd ni rutas absolutas)
source("validacion.R", local = FALSE)
source("scraper.R",     local = FALSE)
source("db.R",          local = FALSE)
# Taller 4: funciones de texto (normalizacion, buscador, emparejamiento, temas) y
# reconstruccion de los objetos precalculados
source("texto.R",              local = FALSE, encoding = "UTF-8")
source("construir_objetos.R",  local = FALSE, encoding = "UTF-8")

# Tareas en segundo plano para el boton de actualizacion (Modulo 2).
# 1 worker: los servidores gratuitos suelen tener un solo nucleo.
plan(multisession, workers = 1)

DB_PATH <- "comparador_precios.sqlite"

# Rango de fechas y precio maximo observados en la base (para los filtros del
# panel lateral: slider de precio y calendario de fechas).
.rango_precio <- local({
  fechas <- rep(Sys.Date(), 2)
  precio <- 300000
  con0 <- abrir_conexion(DB_PATH)
  on.exit(cerrar_conexion(con0), add = TRUE)
  f <- rango_fechas_observadas(con0)
  if (!is.na(f$mn[1])) fechas <- as.Date(c(substr(f$mn[1], 1, 10), substr(f$mx[1], 1, 10)))
  p <- precio_maximo_observado(con0)
  if (!is.na(p)) precio <- ceiling(p / 500) * 500
  list(fechas = fechas, precio = precio)
})
RANGO_FECHAS <- .rango_precio$fechas
PRECIO_MAX <- .rango_precio$precio

# Tablas DT en espanol y compactas en toda la aplicacion
options(DT.options = list(
  pageLength = 10,
  scrollX = TRUE,
  language = list(
    search = "Buscar:",
    lengthMenu = "Mostrar _MENU_",
    info = "Mostrando _START_–_END_ de _TOTAL_",
    infoEmpty = "Sin filas",
    infoFiltered = "(filtrado de _MAX_)",
    zeroRecords = "Sin coincidencias",
    emptyTable = "Sin datos para mostrar",
    paginate = list(`next` = "Siguiente", previous = "Anterior")
  )
))

# Colores fijos por comercio en TODA la aplicacion (Modulo 5)
COLORES_COMERCIO <- c(
  "Farmatodo" = "#E4002B",
  "Jumbo"     = "#0071CE",
  "Éxito"     = "#F5A623"
)

UNIDAD_LABEL <- c(ml = "COP por 100 mL", g = "COP por 100 g",
                  unidad = "COP por unidad")

# Formato de enteros con punto de miles (evita el aviso de format() con
# big.mark y decimal.mark iguales)
fmt_entero <- function(x) {
  if (length(x) == 0 || is.na(x[1])) return("—")
  formatC(as.numeric(x[1]), format = "f", digits = 0,
          big.mark = ".", decimal.mark = ",")
}

# Color de un comercio como escalar sin nombre (jsonlite avisa con named vectors)
color_comercio <- function(cm) {
  v <- unname(COLORES_COMERCIO[cm])
  if (length(v) == 0 || is.na(v[1])) "#888888" else as.character(v[1])
}

# Mensajes en espanol cuando un filtro no devuelve datos (Modulo 5)
MSG_SIN_DATOS <- "No hay productos que cumplan los filtros seleccionados. Pruebe a ampliar el rango de precio o quitar algun filtro."
MSG_ERROR <- "Ocurrio un error al consultar la base de datos. Intente de nuevo."

# Convierte el texto del input de productos extra ("pañales, toallitas") en un
# vector de terminos de busqueda para el scraper.
parsear_terminos <- function(x) {
  t <- unlist(strsplit(x %||% "", "[,;\\n]+"))
  t <- trimws(t)
  unique(t[t != ""])
}

# ---------------------------------------------------------------------------
# Taller 4: objetos precalculados del buscador
# El indice (vocabulario, matrices dispersas TF-IDF/BM25/n-gramas, gazetteer) se
# calcula FUERA de la aplicacion (construir_objetos.R) y aqui solo se lee.
# ---------------------------------------------------------------------------
RUTA_INDICE <- "objetos/indice_busqueda.rds"
cargar_indice <- function() {
  if (file.exists(RUTA_INDICE)) readRDS(RUTA_INDICE) else NULL
}
# Si la base no trae los objetos (primer despliegue), se construyen una vez.
if (!file.exists(RUTA_INDICE)) {
  try(construir_objetos(DB_PATH, verbose = FALSE), silent = TRUE)
}

ETIQUETA_UNIDAD <- c(ml = "COP/mL", g = "COP/g", unidad = "COP/unidad")

fmt_precio_unitario <- function(x, unidad) {
  una <- function(v, u) {
    if (is.na(v) || is.na(u)) return("—")
    paste0(formatC(v, format = "f", digits = if (v < 10) 2 else 1, big.mark = ".",
                   decimal.mark = ","), " ", ETIQUETA_UNIDAD[[u]])
  }
  if (!length(x)) return(character())
  unname(mapply(una, x, unidad, USE.NAMES = FALSE))
}

# Une los resultados del ranking con precio, atributos y precio unitario.
# Marca, SIN mezclar unidades, el menor precio unitario por unidad (mL, g, unidad).
armar_tabla_resultados <- function(con, ranking) {
  det <- anuncios_por_id(con, ranking$id_anuncio)
  m <- match(ranking$id_anuncio, det$id_anuncio)
  df <- cbind(ranking, det[m, setdiff(names(det), "id_anuncio"), drop = FALSE])
  df$presentacion <- ifelse(is.na(df$contenido_valor), "—",
    paste0(ifelse(!is.na(df$n_unidades) & df$n_unidades > 1 & df$contenido_unidad != "unidad",
                  paste0(df$n_unidades, " u · total "), ""),
           format(df$contenido_valor, big.mark = ".", decimal.mark = ",", trim = TRUE,
                  drop0trailing = TRUE),
           " ", ifelse(df$contenido_unidad == "unidad", "und", df$contenido_unidad)))
  df$mejor <- FALSE
  for (u in unique(stats::na.omit(df$contenido_unidad))) {
    i <- which(df$contenido_unidad == u & !is.na(df$precio_unitario))
    if (length(i) > 1 || length(i) == 1) df$mejor[i[which.min(df$precio_unitario[i])]] <- TRUE
  }
  df
}
