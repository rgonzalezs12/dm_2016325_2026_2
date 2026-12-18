#descargar el parquete microdatasus

install.packages("microdatasus")
library(microdatasus)
# 27 estados de brasil
estados <- c("AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", 
             "MA", "MT", "MS", "MG", "PA", "PB", "PR", "PE", "PI", 
             "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO")

# Enfermedad escogida
patron_cie10 <- "^(A08|A09)"


# Descarga
dir.create("datos_origi", showWarnings = FALSE)

for (uf in estados) {
  archivo_salida <- paste0("datos_origi/sih_", uf, "_2024_2025.rds")
  
  if (file.exists(archivo_salida)) {
    message("Saltando ", uf, " (ya descargado previamente).")
    next
  }
  
  message("Descargando ", uf, " (enero 2024 - diciembre 2025)...")
  
  tryCatch({
    df_estado <- fetch_datasus(
      year_start = 2024,
      month_start = 1,
      year_end = 2025,
      month_end = 12,
      uf = uf,
      information_system = "SIH-RD"
    )
    
    df_filtrado <- df_estado %>%
      filter(grepl(patron_cie10, trimws(DIAG_PRINC)))
    
    saveRDS(df_filtrado, file = archivo_salida)
    message(" -> ", uf, " guardado con ", nrow(df_filtrado), " internaciones.")
    
    rm(df_estado, df_filtrado)
    gc()
    
  }, error = function(e) {
    message("ERROR descargando ", uf, ": ", e$message)
  })
}
