library(microdatasus)

ufs <- c("AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG",
         "PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO")

dir.create("data/raw", recursive = TRUE, showWarnings = FALSE)

for (uf in ufs) {
  f <- file.path("data/raw", paste0("sih_", uf, ".rds"))
  if (file.exists(f)) next
  d <- fetch_datasus(year_start = 2024, year_end = 2025,
                     month_start = 1, month_end = 12,
                     uf = uf, information_system = "SIH-RD",
                     timeout = 1000)
  saveRDS(d, f)
  message("Listo: ", uf, " (", nrow(d), " filas)")
}