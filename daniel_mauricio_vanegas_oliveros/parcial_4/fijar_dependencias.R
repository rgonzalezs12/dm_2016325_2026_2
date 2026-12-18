# fijar_dependencias.R - Escribe renv.lock con las versiones instaladas en ESTE
# equipo (las que se usaron para probar y desplegar la aplicación).
#
#   Rscript fijar_dependencias.R
#
# Para reinstalarlas en otro computador: renv::restore()

if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")

# Se listan a mano los paquetes que usa el proyecto; renv agrega los que estos
# necesitan.
PAQUETES <- c(
  "shiny", "bslib", "DT", "highcharter", "htmltools", "promises", "future",   # aplicación
  "DBI", "RSQLite", "dplyr", "tibble", "stringr", "readr",                    # datos
  "rvest", "xml2", "chromote",                                                # scraper
  "Matrix", "stringi", "stringdist", "irlba", "cluster",                      # texto
  "knitr", "rmarkdown", "testthat", "renv", "rsconnect"                       # informe, pruebas y despliegue
)
faltan <- PAQUETES[!vapply(PAQUETES, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltan) > 0) message("No instalados (quedan fuera del archivo): ", paste(faltan, collapse = ", "))

renv::snapshot(project = ".", library = .libPaths(), lockfile = "renv.lock",
               packages = setdiff(PAQUETES, faltan), prompt = FALSE, force = TRUE)
