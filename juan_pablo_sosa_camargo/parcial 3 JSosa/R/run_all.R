# Ejecuta todo el análisis en orden (desde la carpeta parcial 3 JSosa/):
#   Rscript R/run_all.R
pasos <- c("R/01_descarga.R", "R/01b_fuentes_adicionales.R", "R/02_limpieza.R",
           "R/03_descriptivo.R", "R/04_proxies.R", "R/05_modelos.R", "R/06_shap.R")
for (p in pasos) {
  cat("\n==========", p, "==========\n")
  t0 <- Sys.time()
  local(source(p, local = TRUE, encoding = "UTF-8"))
  cat(sprintf("---------- %s: %.1f min\n", p, as.numeric(difftime(Sys.time(), t0, units = "mins"))))
  invisible(gc())
}
system("quarto render taller_3.qmd")
