# =============================================================================
# 00_instalar_paquetes.R
# Ejecutar UNA vez, en la consola de RStudio, con taller_3.Rproj abierto.
#
# - Si ya existe renv.lock: instala exactamente las versiones registradas.
# - Si no existe: crea la librería del proyecto con renv, instala los paquetes
#   y escribe renv.lock con las versiones fijas (archivo que se entrega).
# =============================================================================

PAQUETES <- c("microdatasus", "dplyr", "tidyr", "readr", "stringr", "purrr",
              "forcats", "tibble", "ggplot2", "scales", "arrow", "jsonlite",
              "curl", "ranger", "lightgbm", "shapviz", "knitr", "rmarkdown",
              "quarto")

if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")

if (file.exists("renv.lock")) {
  renv::restore(prompt = FALSE)
} else {
  renv::init(bare = TRUE, restart = FALSE)
  renv::load()            # activa la librería del proyecto en esta sesión
  renv::install(PAQUETES, prompt = FALSE)
  renv::snapshot(packages = PAQUETES, prompt = FALSE)
}

# Comprobación rápida.
faltan <- PAQUETES[!vapply(PAQUETES, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltan) > 0) {
  stop("No se instalaron: ", paste(faltan, collapse = ", "))
} else {
  message("Paquetes listos. microdatasus ", packageVersion("microdatasus"),
          " | lightgbm ", packageVersion("lightgbm"),
          " | shapviz ", packageVersion("shapviz"))
}
