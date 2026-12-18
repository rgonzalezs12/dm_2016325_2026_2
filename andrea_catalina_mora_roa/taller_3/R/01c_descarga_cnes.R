# =============================================================================
# Taller 3 - Minería de Datos (2016325)
# 01c_descarga_cnes.R: fuente adicional, camas de cada hospital (CNES-LT)
#
# Descarga el archivo de camas (leitos) del Catastro Nacional de
# Establecimientos de Salud para los 27 estados, en una sola competencia
# (diciembre de 2025, fin del período analizado), y resume por hospital:
#   CAMAS_TOTAL: camas existentes
#   CAMAS_SUS:   camas disponibles para el SUS
#   CAMAS_UCI:   camas complementarias (TP_LEITO = 3: UCI y cuidados intermedios)
# Salida: datos/cnes_camas.parquet (lo une 02_limpieza.R por el código CNES)
#
# Supuesto: la capacidad de un hospital cambia poco en dos años, así que una
# sola competencia la describe bien. Es una limitación que se documenta.
# =============================================================================

suppressPackageStartupMessages({
  library(microdatasus)
  library(arrow)
  library(dplyr)
})

UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
         "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
         "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO")
ANIO <- 2025; MES <- 12
dir_cnes <- file.path("datos", "cnes")
dir.create(dir_cnes, recursive = TRUE, showWarnings = FALSE)

for (uf in UFS) {
  destino <- file.path(dir_cnes, sprintf("LT%s_%d_%02d.parquet", uf, ANIO, MES))
  if (file.exists(destino)) next
  message("CNES-LT ", uf)
  for (intento in 1:3) {
    ok <- tryCatch({
      lt <- fetch_datasus(year_start = ANIO, month_start = MES,
                          year_end = ANIO, month_end = MES, uf = uf,
                          information_system = "CNES-LT", timeout = 600,
                          stop_on_error = TRUE, quiet = TRUE)
      write_parquet(lt |> mutate(across(everything(), as.character)), destino)
      TRUE
    }, error = function(e) { message("  Error: ", conditionMessage(e)); FALSE })
    if (ok) break
    Sys.sleep(10 * intento)
  }
}

archivos <- list.files(dir_cnes, pattern = "\\.parquet$", full.names = TRUE)
num <- function(x) suppressWarnings(as.numeric(x))
camas <- lapply(archivos, read_parquet) |>
  bind_rows() |>
  mutate(QT_EXIST = num(QT_EXIST), QT_SUS = num(QT_SUS)) |>
  group_by(CNES) |>
  summarise(CAMAS_TOTAL = sum(QT_EXIST, na.rm = TRUE),
            CAMAS_SUS   = sum(QT_SUS, na.rm = TRUE),
            CAMAS_UCI   = sum(QT_EXIST[TP_LEITO == "3"], na.rm = TRUE),
            .groups = "drop")
write_parquet(camas, file.path("datos", "cnes_camas.parquet"))
message("Hospitales con información de camas: ", nrow(camas),
        " (", length(archivos), " de 27 estados)")
