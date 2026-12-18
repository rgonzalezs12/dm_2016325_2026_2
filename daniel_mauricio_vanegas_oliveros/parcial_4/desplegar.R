# desplegar.R - Publica la aplicación en shinyapps.io.
#
#   Rscript desplegar.R
#
# Antes, una sola vez y SIN guardarlo en ningún archivo del repositorio:
#   rsconnect::setAccountInfo(name = "...", token = "...", secret = "...")

stopifnot(file.exists("productos.sqlite"), file.exists("objetos/modelo_texto.rds"))

# Solo lo que la aplicación necesita. renv.lock no se sube: rsconnect publica con
# las versiones instaladas en este equipo, que son las que se probaron.
archivos <- c(
  "app.R", "global.R", "app_ui.R", "app_server.R", "graficos.R", "db.R", "sql_consult.R",
  "scraper.R", "validacion.R", "texto.R", "indice.R", "nombres_grupos.csv",
  "productos.sqlite", "objetos/modelo_texto.rds",
  file.path("raw", list.files("raw"))
)
faltan <- archivos[!file.exists(archivos)]
if (length(faltan) > 0) stop("Faltan archivos: ", paste(faltan, collapse = ", "))

rsconnect::deployApp(appDir = ".", appFiles = archivos, appName = "taller_4",
                     appTitle = "Comparador de precios - Taller 4", forceUpdate = TRUE)
