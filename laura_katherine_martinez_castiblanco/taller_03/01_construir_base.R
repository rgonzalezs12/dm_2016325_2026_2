# =============================================================================
# 01_construir_base.R · Limpieza, decodificación, construcción de variables
#                          e integración CNES (leitos + estabelecimento)
# Lee los .rds filtrados (648 UF-mes), depura y guarda datos/base_modelo.rds
# =============================================================================
source("config.R")
suppressPackageStartupMessages({
  library(dplyr); library(tidyr); library(stringr)
  library(lubridate); library(data.table); library(purrr)
})

# -----------------------------------------------------------------------------
# Lectura de los 648 archivos UF-mes ya filtrados por CID
# -----------------------------------------------------------------------------
leer_filtrados <- function() {
  arch <- list.files(CFG3$dir_filtrado, pattern = "\\.rds$", full.names = TRUE)
  if (!length(arch)) stop("No hay archivos. Ejecute 00_descarga.R")
  cat(sprintf("  Leyendo %d archivos UF-mes...\n", length(arch)))
  bind_rows(lapply(arch, readRDS))
}

# -----------------------------------------------------------------------------
# Edad en años a partir de IDADE + COD_IDADE
#   COD_IDADE: 1=horas, 2=días, 3=meses, 4=años, 5=>100 años
# -----------------------------------------------------------------------------
edad_anios <- function(idade, cod) {
  i <- suppressWarnings(as.numeric(idade))
  c <- as.character(cod)
  case_when(
    c == "4" ~ i,
    c == "5" ~ 100 + i,
    c == "3" ~ i / 12,
    c == "2" ~ i / 365,
    c == "1" ~ i / 8760,
    TRUE    ~ NA_real_
  )
}

# -----------------------------------------------------------------------------
# Normaliza CNES a 7 dígitos (los últimos 7 de CO_UNIDADE de 13 dígitos)
# -----------------------------------------------------------------------------
normalizar_cnes <- function(x) {
  x <- trimws(as.character(x))
  n <- nchar(x)
  ifelse(n > 7, substr(x, n - 6, n),
         ifelse(n < 7, sprintf("%07s", x), x))
}

# -----------------------------------------------------------------------------
# Función principal
# -----------------------------------------------------------------------------
construir_base <- function() {
  
  # ===========================================================================
  # 1. CARGA DE SIH-RD FILTRADO
  # ===========================================================================
  cat("== Cargando SIH-RD filtrado ==\n")
  d <- leer_filtrados()
  n0 <- nrow(d)
  cat(sprintf("  Filas SIH-RD (crudas): %d | Columnas: %d\n", n0, ncol(d)))
  
  # ===========================================================================
  # 2. COLUMNAS VACÍAS / CONSTANTES
  # ===========================================================================
  vacias <- names(d)[vapply(d, function(x) {
    all(is.na(x) | x == "") || dplyr::n_distinct(x) <= 1
  }, logical(1))]
  cat(sprintf("  Columnas vacías/constantes: %d\n", length(vacias)))
  
  # ===========================================================================
  # 3. TIPOS, FECHAS Y VARIABLES DERIVADAS BÁSICAS
  # ===========================================================================
  cat("== Construyendo variables básicas ==\n")
  d <- d |> mutate(
    VAL_TOT    = suppressWarnings(as.numeric(VAL_TOT)),
    DIAS_PERM  = suppressWarnings(as.numeric(DIAS_PERM)),
    dt_inter   = ymd(DT_INTER),
    dt_saida   = ymd(DT_SAIDA),
    edad       = edad_anios(IDADE, COD_IDADE),
    mes_inter  = month(dt_inter),
    dow_inter  = wday(dt_inter),
    cid3       = substr(DIAG_PRINC, 1, 3),
    fuera_mun  = as.integer(MUNIC_RES != MUNIC_MOV),
    dias_fechas = as.numeric(dt_saida - dt_inter),
    CNES       = normalizar_cnes(CNES)
  )
  
  # ===========================================================================
  # 4. DUPLICADOS POR N_AIH (conservar el de alta más reciente)
  # ===========================================================================
  n_dup <- sum(duplicated(d$N_AIH))
  d <- d |> arrange(N_AIH, desc(dt_saida)) |> distinct(N_AIH, .keep_all = TRUE)
  cat(sprintf("  N_AIH duplicados: %d (conservado el de alta más reciente)\n", n_dup))
  
  # ===========================================================================
  # 5. FILTROS DE CALIDAD
  # ===========================================================================
  d_validos <- d |> filter(
    !is.na(VAL_TOT),
    VAL_TOT > 0,
    !is.na(CNES),
    !is.na(edad),
    edad >= 0, edad <= 120,
    !is.na(DIAG_PRINC),
    nchar(trimws(DIAG_PRINC)) >= 3,
    !is.na(DIAS_PERM),
    DIAS_PERM > 0,
    DIAS_PERM <= 90
  )
  cat(sprintf("  Filas tras filtros de calidad: %d (descartadas: %d)\n",
              nrow(d_validos), n0 - nrow(d_validos)))
  
  # ===========================================================================
  # 6. INTEGRACIÓN CNES: leitos (UTI) + tipo de establecimiento
  # ===========================================================================
  cat("== Integrando CNES ==\n")
  
  dir_cnes <- file.path(CFG3$dir_datos, "cnes")
  if (!dir.exists(dir_cnes)) {
    warning("No existe el directorio ", dir_cnes, ". Se omite el join CNES.")
  } else {
    archivos_cnes <- list.files(dir_cnes, pattern = "\\.rds$", full.names = TRUE)
    
    if (length(archivos_cnes) == 0) {
      warning("No hay archivos .rds en ", dir_cnes)
    } else {
      cat(sprintf("  Archivos CNES detectados: %d\n", length(archivos_cnes)))
      
      # --- A. LEITOS: agregar por CNES ---
      f_leito <- archivos_cnes[grepl("leito", basename(archivos_cnes),
                                     ignore.case = TRUE)][1]
      leito_agg <- NULL
      if (!is.na(f_leito) && file.exists(f_leito)) {
        cat(sprintf("  Cargando leitos: %s\n", basename(f_leito)))
        leito <- readRDS(f_leito)
        
        leito_agg <- leito |>
          mutate(
            CNES     = normalizar_cnes(CO_UNIDADE),
            QT_EXIST = suppressWarnings(as.numeric(QT_EXIST)),
            QT_SUS   = suppressWarnings(as.numeric(QT_SUS)),
            TIPO     = trimws(as.character(CO_TIPO_LEITO))
          ) |>
          group_by(CNES) |>
          summarise(
            n_camas_tot = sum(QT_EXIST, na.rm = TRUE),
            n_uti       = sum(ifelse(TIPO == "4", QT_EXIST, 0), na.rm = TRUE),
            n_uti_sus   = sum(ifelse(TIPO == "4", QT_SUS,   0), na.rm = TRUE),
            .groups = "drop"
          ) |>
          mutate(
            log_n_camas   = log1p(n_camas_tot),
            log_n_uti     = log1p(n_uti),
            tiene_uti_cap = as.integer(n_uti > 0)
          ) |>
          select(CNES, log_n_camas, log_n_uti, tiene_uti_cap,
                 n_uti, n_camas_tot)
        
        cat(sprintf("  ✓ Leitos agregados: %d CNES únicos\n", nrow(leito_agg)))
      }
      
      # --- B. ESTABELECIMENTO: tipo de unidad ---
      f_estab <- archivos_cnes[grepl("estabelecimento",
                                     basename(archivos_cnes),
                                     ignore.case = TRUE)][1]
      estab_agg <- NULL
      if (!is.na(f_estab) && file.exists(f_estab)) {
        cat(sprintf("  Cargando estabelecimento: %s\n", basename(f_estab)))
        estab <- readRDS(f_estab)
        
        estab_agg <- estab |>
          mutate(
            CNES = normalizar_cnes(CO_CNES),
            es_hosp_general = as.integer(
              trimws(as.character(CO_TIPO_UNIDADE)) == "05"
            )
          ) |>
          select(CNES, es_hosp_general) |>
          distinct(CNES, .keep_all = TRUE)
        
        cat(sprintf("  ✓ Estabelecimentos agregados: %d CNES únicos\n",
                    nrow(estab_agg)))
      }
      
      # --- C. JOIN con base SIH ---
      if (!is.null(leito_agg)) {
        d_validos <- d_validos |> left_join(leito_agg, by = "CNES")
      }
      if (!is.null(estab_agg)) {
        d_validos <- d_validos |> left_join(estab_agg, by = "CNES")
      }
      
      # --- D. Rellenar NA con 0 (hospitales sin info CNES) ---
      vars_cnes <- c("log_n_camas", "log_n_uti", "tiene_uti_cap",
                     "n_uti", "n_camas_tot", "es_hosp_general")
      vars_existentes <- intersect(vars_cnes, names(d_validos))
      if (length(vars_existentes) > 0) {
        d_validos <- d_validos |>
          mutate(across(all_of(vars_existentes),
                        ~ coalesce(.x, if (is.integer(.x)) 0L else 0)))
      }
      
      # --- E. Reporte de cobertura ---
      if ("tiene_uti_cap" %in% names(d_validos)) {
        cobertura <- mean(d_validos$tiene_uti_cap > 0, na.rm = TRUE)
        cat(sprintf("  ✓ Cobertura UTI: %.1f%% de internaciones\n",
                    100 * cobertura))
        cat(sprintf("  ✓ Hospitales con UTI en la muestra: %d\n",
                    length(unique(d_validos$CNES[d_validos$tiene_uti_cap == 1]))))
      }
    }
  }
  
  # ===========================================================================
  # 7. AUDITORÍA Y METADATOS
  # ===========================================================================
  attr(d_validos, "auditoria") <- list(
    n_inicial      = n0,
    n_dup_naih     = n_dup,
    n_final        = nrow(d_validos),
    cols_vacias    = vacias,
    fecha_construccion = Sys.time()
  )
  
  cat(sprintf("\n== Base lista: %d filas x %d columnas ==\n",
              nrow(d_validos), ncol(d_validos)))
  
  # ===========================================================================
  # 8. GUARDAR
  # ===========================================================================
  dir.create(CFG3$dir_datos, showWarnings = FALSE)
  saveRDS(d_validos, CFG3$base_modelo, compress = "xz")
  cat(sprintf("✓ Guardada en %s (%.1f MB)\n",
              CFG3$base_modelo,
              file.info(CFG3$base_modelo)$size / 1024^2))
  
  invisible(d_validos)
}

# Ejecución directa si se corre como script
if (sys.nframe() == 0) {
  base <- construir_base()
}