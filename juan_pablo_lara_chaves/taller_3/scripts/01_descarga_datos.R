# =============================================================================
# 01_descarga_datos.R | Descarga reproducible de SIH-RD (DATASUS)
#
# - Descarga los 24 meses (ene 2024 a dic 2025) de los 27 estados, un estado a la vez
# - Filtra el diagnóstico principal J21 (bronquiolitis aguda) y conserva TODAS las columnas
# - Guarda un RDS por UF en data/raw/ y una base nacional consolidada
# Los microdatos NO se suben al repositorio (ver .gitignore).
# =============================================================================

source("scripts/00_config.R")
suppressPackageStartupMessages({
  library(microdatasus)
  library(purrr)
  library(stringr)
  library(tidyr)
})

# -----------------------------------------------------------------------------
# A. (Opcional) Conteo de enfermedades candidatas, para la definición del problema
#    Descarga solo 3 columnas de todo el país. Cambiar a TRUE para reproducirlo.
# -----------------------------------------------------------------------------
RUN_CANDIDATAS <- FALSE

if (RUN_CANDIDATAS) {
  datos_nacionales <- fetch_datasus(
    year_start = PERIODO$anio_ini, month_start = PERIODO$mes_ini,
    year_end = PERIODO$anio_fin, month_end = PERIODO$mes_fin,
    uf = "all",
    information_system = "SIH-RD",
    vars = c("DIAG_PRINC", "ANO_CMPT", "MES_CMPT"),
    stop_on_error = TRUE
  ) |>
    mutate(
      COD_CIE = gsub("\\.", "", toupper(trimws(as.character(DIAG_PRINC)))),
      CATEGORIA = substr(COD_CIE, 1, 3),
      enfermedad = case_when(
        grepl("^J1[2-8]$", CATEGORIA) ~ "Neumonía",
        grepl("^A4[0-1]$", CATEGORIA) ~ "Sepsis",
        CATEGORIA == "I21" ~ "Infarto agudo de miocardio",
        CATEGORIA == "J21" ~ "Bronquiolitis aguda",
        CATEGORIA == "K80" ~ "Colelitiasis",
        grepl("^G0[0-3]$", CATEGORIA) ~ "Meningitis",
        CATEGORIA %in% c("A90", "A91") ~ "Dengue",
        TRUE ~ NA_character_
      )
    ) |>
    filter(!is.na(enfermedad))

  guardar_tabla(count(datos_nacionales, enfermedad, name = "internaciones", sort = TRUE),
                "candidatas_total")
  guardar_tabla(
    count(datos_nacionales, ANO_CMPT, enfermedad, name = "internaciones") |>
      pivot_wider(names_from = ANO_CMPT, values_from = internaciones, values_fill = 0),
    "candidatas_por_anio")
  rm(datos_nacionales); gc()
}

# -----------------------------------------------------------------------------
# B. Descarga por estado (omite los estados ya descargados)
# -----------------------------------------------------------------------------
resultados_descarga <- data.frame(
  UF = character(), registros_descargados = integer(),
  registros_J21 = integer(), estado = character(), stringsAsFactors = FALSE
)

for (uf_actual in UFS) {

  cat("\n----------------------------------\n")
  cat("Descargando estado:", uf_actual, "\n")

  archivo_salida <- file.path(DIR_RAW, paste0("J21_", uf_actual, ".rds"))

  if (file.exists(archivo_salida)) {
    cat("Archivo existente. Se omite:", uf_actual, "\n")
    resultados_descarga <- bind_rows(
      resultados_descarga,
      data.frame(UF = uf_actual, registros_descargados = NA_integer_,
                 registros_J21 = nrow(readRDS(archivo_salida)),
                 estado = "Ya descargado", stringsAsFactors = FALSE)
    )
    next
  }

  tryCatch({
    datos_uf <- fetch_datasus(
      year_start = PERIODO$anio_ini, month_start = PERIODO$mes_ini,
      year_end = PERIODO$anio_fin, month_end = PERIODO$mes_fin,
      uf = uf_actual,
      information_system = "SIH-RD",
      stop_on_error = TRUE,
      timeout = 600
    )
    if (is.null(datos_uf)) stop("La descarga no devolvió datos.")

    n_descargados <- nrow(datos_uf)

    datos_uf <- datos_uf |>
      mutate(
        DIAG_PRINC = toupper(trimws(as.character(DIAG_PRINC))),
        COD_CIE = str_remove_all(DIAG_PRINC, "\\.")
      )

    datos_j21_uf <- datos_uf |>
      filter(!is.na(COD_CIE), substr(COD_CIE, 1, 3) == GRUPO_CIE) |>
      select(-COD_CIE)

    # Guardar primero en un archivo temporal y renombrar al terminar
    archivo_temporal <- paste0(archivo_salida, ".tmp")
    saveRDS(datos_j21_uf, archivo_temporal, compress = "gzip")
    if (!file.rename(archivo_temporal, archivo_salida)) {
      stop("No fue posible guardar el archivo definitivo.")
    }

    cat("Registros descargados:", n_descargados, "| Registros J21:", nrow(datos_j21_uf), "\n")

    resultados_descarga <- bind_rows(
      resultados_descarga,
      data.frame(UF = uf_actual, registros_descargados = n_descargados,
                 registros_J21 = nrow(datos_j21_uf), estado = "Correcto",
                 stringsAsFactors = FALSE)
    )
    rm(datos_uf, datos_j21_uf); gc()

  }, error = function(e) {
    cat("ERROR en", uf_actual, ":", conditionMessage(e), "\n")
    resultados_descarga <<- bind_rows(
      resultados_descarga,
      data.frame(UF = uf_actual, registros_descargados = NA_integer_,
                 registros_J21 = NA_integer_,
                 estado = paste("Error:", conditionMessage(e)),
                 stringsAsFactors = FALSE)
    )
  })

  guardar_tabla(resultados_descarga, "registro_descargas")
}

# -----------------------------------------------------------------------------
# C. Verificación y consolidación nacional
# -----------------------------------------------------------------------------
archivos <- file.path(DIR_RAW, paste0("J21_", UFS, ".rds"))
faltan <- UFS[!file.exists(archivos)]
if (length(faltan) > 0) {
  stop("Faltan archivos de estos estados: ", paste(faltan, collapse = ", "),
       ". Vuelve a ejecutar este script.")
}

datos_j21_nacional <- map2_dfr(
  archivos, UFS,
  function(archivo, uf) readRDS(archivo) |> mutate(UF_DESCARGA = uf)
)

saveRDS(datos_j21_nacional, file.path(DIR_RAW, "J21_nacional_2024_2025.rds"), compress = "gzip")

cat("\nBase nacional consolidada:", nrow(datos_j21_nacional), "filas x",
    ncol(datos_j21_nacional), "columnas\n")
