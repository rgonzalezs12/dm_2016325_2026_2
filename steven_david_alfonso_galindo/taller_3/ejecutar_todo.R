# =============================================================================
# Taller 3 · Ejecuta todo el análisis, desde la descarga hasta el informe.
# Uso (desde la carpeta taller_3):  Rscript ejecutar_todo.R
# La descarga (paso 1) tarda horas la primera vez; es reanudable.
# =============================================================================
pasos <- c("R/01_descarga.R", "R/02_limpieza.R", "R/03_proxies.R",
           "R/04_descriptivo.R", "R/05_modelos.R", "R/06_shap.R")
for (p in pasos) {
  message("\n==== ", p, " ====")
  t0 <- Sys.time()
  source(p, local = new.env(), encoding = "UTF-8")
  message("     ", p, " terminó en ", format(round(difftime(Sys.time(), t0, units = "mins"), 1)))
}
message("\n==== Informe ====")
quarto::quarto_render("taller_3.qmd")
