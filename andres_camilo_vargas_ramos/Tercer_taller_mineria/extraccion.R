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

# 1. Unir 27 estados 
archivos <- list.files("datos_origi", pattern = "^sih_[A-Z]{2}_2024_2025\\.rds$", full.names = TRUE)
df <- bind_rows(lapply(archivos, function(f) {
  d <- readRDS(f)
  d$UF_ARCHIVO <- sub("^sih_([A-Z]{2})_2024_2025\\.rds$", "\\1", f)
  return(d)
}))

# 2. Guardad bd
saveRDS(df, "datos_origi/sih_A08_A09_brasil_2024_2025.rds")

# n
cat("Total de internaciones:", nrow(df), "\n")

#p
cat("Total de columnas:", ncol(df), "\n")

# Estados brasilenos
cat("Estados distintos:", length(unique(df$UF_ARCHIVO)), "\n")

# meses descargados
cat("Meses distintos (2024-2025):", nrow(distinct(df, ANO_CMPT, MES_CMPT)), "\n")

# Columnas vacías o constantes

cols_vacias <- names(df)[sapply(df, function(x) all(is.na(x) | trimws(as.character(x)) == ""))]
cols_constantes <- names(df)[sapply(df, function(x) length(unique(na.omit(x))) <= 1)]


# Duplicados en N_AIH: numero de la AIH 
cat("\nRegistros con N_AIH repetido:", sum(duplicated(df$N_AIH)), "\n")



# Variable objetivo VAL_TOT

df$VAL_TOT <- as.numeric(df$VAL_TOT)
summary(df$VAL_TOT)

# Unidades de edad: Unidad de la edad (2: días; 3: meses; 4: años; 5: más de 100 años)
print(table(df$COD_IDADE, useNA = "ifany"))
