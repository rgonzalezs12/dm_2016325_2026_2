# Primera vez:  source("instalar_dependencias.R"); fijar_entorno()   | En otro equipo: renv::restore()
PAQUETES <- c("dplyr","tidyr","stringr","lubridate","ggplot2","scales","DT","htmltools","jsonlite","knitr","rmarkdown",
              "plotly","xgboost","ranger","glmnet","shapviz","renv","remotes")
fijar_entorno <- function() {
  if (!requireNamespace("renv", quietly = TRUE)) install.packages("renv")
  if (!file.exists("renv.lock")) renv::init(bare = TRUE)
  renv::install(setdiff(PAQUETES, rownames(installed.packages())))
  if (!requireNamespace("microdatasus", quietly = TRUE)) renv::install("rfsaldanha/microdatasus")
  renv::snapshot(prompt = FALSE)
}
