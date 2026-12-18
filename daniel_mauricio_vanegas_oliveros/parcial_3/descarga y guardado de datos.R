setwd(dirname(rstudioapi::getSourceEditorContext()$path))

# install.packages(c("pak"))

# pak::pak("SidneyBissoli/healthbR")

library(healthbR)
library(dplyr)

sih_ep <- sih_data(
  year = 2023:2025, month = 1:12, uf = "SP",
  source = "datasus"
)

sih_ep <- sih_ep %>%
  filter(substr(DIAG_PRINC, 1, 3) %in% c("G40", "G41"))

write.csv(sih_ep, "sih_ep")
rm(sih_ep)
