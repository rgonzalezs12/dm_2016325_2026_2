# =============================================================================
# run_all.R
# Ejecuta el flujo completo, desde la descarga hasta el informe.
# Ejecutar desde la carpeta taller_3/:   Rscript run_all.R
# =============================================================================

pasos <- c(
  "R/01_descarga_sih.R",               # varias horas la primera vez (reanudable)
  "R/01b_descarga_sih_sp.R",           # SIH-SP: procedimientos y materiales
  "R/02_descarga_fuentes_externas.R",  # CNES e IBGE
  "R/03_calidad_limpieza.R",
  "R/04_construccion_variables.R",
  "R/05_proxies.R",
  "R/06_modelamiento.R",
  "R/07_shap.R"
)

for (p in pasos) {
  message("\n==================== ", p, " ====================")
  t0 <- Sys.time()
  source(p, echo = FALSE, local = new.env())
  message("Tiempo: ", round(difftime(Sys.time(), t0, units = "mins"), 1), " min")
}

# Informe (análisis descriptivo + resultados)
system2("quarto", c("render", "taller_3.qmd"))
