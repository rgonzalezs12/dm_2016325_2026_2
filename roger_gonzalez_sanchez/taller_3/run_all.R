# =============================================================================
# run_all.R
# Corre todo el análisis en orden y renderiza el informe.
# Abra taller_3.Rproj en RStudio y ejecute: source("run_all.R")
# Cada paso se puede correr también por separado (en el mismo orden).
# =============================================================================

pasos <- c(
  "R/01_descarga_sih.R",          # horas: descarga 648 archivos (reanudable)
  "R/02_fuentes_externas.R",      # minutos: CNES, IBGE, SIGTAP
  "R/03_calidad_limpieza.R",
  "R/04_construccion_variables.R",
  "R/05_proxies.R",
  "R/06_descriptivo.R",
  "R/07_modelos.R",               # el más pesado después de la descarga
  "R/08_shap.R"
)

for (p in pasos) {
  message("\n==================== ", p, " ====================")
  t0 <- Sys.time()
  source(p, local = new.env(), echo = FALSE)
  message("Terminó en ", format(round(difftime(Sys.time(), t0, units = "mins"), 1)))
}

# Render del informe (requiere Quarto, que viene con RStudio).
if (requireNamespace("quarto", quietly = TRUE)) {
  quarto::quarto_render("taller_3.qmd")
} else {
  system2("quarto", c("render", "taller_3.qmd"))
}
