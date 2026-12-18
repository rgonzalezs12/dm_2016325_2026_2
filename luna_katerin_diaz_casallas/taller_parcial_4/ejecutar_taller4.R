# Punto de entrada portable para instalar dependencias, preparar la base y
# ejecutar la aplicación del Taller 4.
#
# Uso:
#   Rscript ejecutar_taller4.R
#   Rscript ejecutar_taller4.R --rebuild
#   Rscript ejecutar_taller4.R --check

argumentos_r <- commandArgs(trailingOnly = FALSE)
archivo_argumento <- argumentos_r[grep("^--file=", argumentos_r)]
archivo_script <- if (length(archivo_argumento)) sub("^--file=", "", archivo_argumento[[1]]) else ""
directorio_proyecto <- if (nzchar(archivo_script)) {
  dirname(normalizePath(archivo_script, mustWork = TRUE))
} else {
  getwd()
}
setwd(directorio_proyecto)

if (!requireNamespace("renv", quietly = TRUE)) {
  install.packages("renv", repos = "https://cloud.r-project.org")
}
renv::restore(project = directorio_proyecto, prompt = FALSE)

objetos <- file.exists(file.path(directorio_proyecto, "objetos_texto", "modelo_tfidf.rds")) &&
  file.exists(file.path(directorio_proyecto, "objetos_texto", "corpus.rds"))
reconstruir <- "--rebuild" %in% commandArgs(trailingOnly = TRUE) || !objetos

if (reconstruir) {
  source(file.path(directorio_proyecto, "reconstruir_texto.R"))
}

if ("--check" %in% commandArgs(trailingOnly = TRUE)) {
  testthat::test_dir(file.path(directorio_proyecto, "tests"), reporter = "summary")
  quit(save = "no", status = 0)
}

shiny::runApp(directorio_proyecto, launch.browser = TRUE)
