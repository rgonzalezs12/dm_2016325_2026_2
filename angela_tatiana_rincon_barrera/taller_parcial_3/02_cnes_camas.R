# 02_cnes_camas.R  (opcional, pero recomendado)
# Descarga el CNES-LT (camas por establecimiento) de diciembre de 2025 para
# los 27 estados y calcula, por establecimiento, el total de camas y las
# camas de UCI. Se une a las internaciones por el código CNES.
#
# Uso: Rscript 02_cnes_camas.R   (desde la carpeta taller_3)

library(microdatasus)
library(data.table)

options(timeout = 1200)
ufs <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
         "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
         "SE", "SP", "TO")

# códigos de cama de UCI en el CNES (UTI adulto, infantil, neonatal,
# quemados y coronaria): 74 a 86
codigos_uci <- as.character(74:86)

camas <- rbindlist(lapply(ufs, function(uf) {
  message("CNES-LT ", uf)
  d <- tryCatch(fetch_datasus(year_start = 2025, month_start = 12,
                              year_end = 2025, month_end = 12,
                              uf = uf, information_system = "CNES-LT"),
                error = function(e) NULL)
  if (is.null(d)) return(NULL)
  d <- as.data.table(d)[, .(CNES = as.character(CNES),
                            CODLEITO = as.character(CODLEITO),
                            QT_EXIST = as.numeric(QT_EXIST))]
  d
}), fill = TRUE)

resumen <- camas[, .(camas_total = sum(QT_EXIST, na.rm = TRUE),
                     camas_uci = sum(QT_EXIST[CODLEITO %in% codigos_uci], na.rm = TRUE)),
                 by = CNES]

dir.create("datos", showWarnings = FALSE)
fwrite(resumen, "datos/cnes_camas.csv")
message("Establecimientos con información de camas: ", nrow(resumen))
