# 01_descarga.R — SIH-RD 2024-2025, todas las UF, filtrado a K80
library(microdatasus)
library(arrow)

#setwd("C:/Users/david/OneDrive/Escritorio/Mineria/david_esteban_marquez_bayona/david_esteban_marquez_bayona/Parcial_3")
dir.create("data", showWarnings = FALSE)

ufs <- c("AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG",
         "PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO")

for (uf in ufs) {
  archivo <- sprintf("data/k80_%s.parquet", uf)
  if (file.exists(archivo)) next            # si ya está, lo salta
  
  message("Descargando ", uf, " ...")
  res <- tryCatch({
    raw <- fetch_datasus(year_start = 2024, month_start = 1,
                         year_end = 2025, month_end = 12,
                         uf = uf, information_system = "SIH-RD",
                         stop_on_error = FALSE, track_source = TRUE,
                         timeout = 600)
    k80 <- raw[substr(raw$DIAG_PRINC, 1, 3) == "K80", ]
    write_parquet(k80, archivo)
    message(uf, ": ", nrow(raw), " filas totales, ", nrow(k80), " K80")
    rm(raw, k80); gc()
  }, error = function(e) message("FALLÓ ", uf, ": ", conditionMessage(e)))
}