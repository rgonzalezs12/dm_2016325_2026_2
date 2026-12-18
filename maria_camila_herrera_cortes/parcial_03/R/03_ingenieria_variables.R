# ==============================================================================
# FASE 3: Ingeniería de Variables e Integración Externa (CNES + IBGE)
# Autor: María Camila Herrera Cortés
# Entrada : data/processed/sih_j44_limpio.parquet (174.918 filas)
# Salida  : data/processed/sih_j44_features.parquet
# ==============================================================================

library(arrow)
library(dplyr)
library(stringr)
library(lubridate)
library(readr)
library(microdatasus)

# Instalar jsonlite si no está disponible para consultar la API abierta del IBGE
if (!requireNamespace("jsonlite", quietly = TRUE)) install.packages("jsonlite")
library(jsonlite)

dir.create("data/external", recursive = TRUE, showWarnings = FALSE)
dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)

df <- read_parquet("data/processed/sih_j44_limpio.parquet")
cat("Registros cargados desde Fase 2:", nrow(df), "\n")

# ------------------------------------------------------------------------------
# 1. Integración Externa 1: Población Municipal oficial desde API IBGE
#    (DATASUS usa los primeros 6 dígitos del código IBGE de 7 dígitos)
# ------------------------------------------------------------------------------
archivo_ibge <- "data/external/ibge_poblacion_municipios.parquet"

if (!file.exists(archivo_ibge)) {
  message("Descargando población municipal oficial desde API abierta del IBGE...")
  ibge_df <- tryCatch({
    # API Agregados IBGE (Tabla 4714 - Censo / Estimaciones poblacionales por municipio)
    url_ibge <- "https://servicodados.ibge.gov.br/api/v3/agregados/4714/periodos/-1/variaveis/93?localidades=N6[all]"
    raw_json <- fromJSON(url_ibge, flatten = TRUE)
    res_list <- raw_json$resultados[[1]]$series[[1]]
    
    # Extraer código de 7 dígitos y valor poblacional
    cod_7 <- res_list$localidade.id
    # La columna de serie suele llamarse 'serie.2022' o similar; tomamos la primera columna de serie.*
    col_serie <- grep("^serie\\.", names(res_list), value = TRUE)[1]
    pob_val <- as.numeric(res_list[[col_serie]])
    
    tibble(
      cod_ibge_7 = as.character(cod_7),
      cod_ibge_6 = substr(as.character(cod_7), 1, 6),
      pob_municipal = pob_val
    ) %>%
      filter(!is.na(cod_ibge_6), !is.na(pob_municipal)) %>%
      distinct(cod_ibge_6, .keep_all = TRUE)
  }, error = function(e) {
    message("[Aviso] Fallo API IBGE (", conditionMessage(e), "). Se continuará sin IBGE externo.")
    tibble(cod_ibge_7 = character(), cod_ibge_6 = character(), pob_municipal = numeric())
  })
  
  if (nrow(ibge_df) > 0) {
    write_parquet(ibge_df, archivo_ibge)
    message("Municipios IBGE guardados: ", nrow(ibge_df))
  }
} else {
  ibge_df <- read_parquet(archivo_ibge)
}

# ------------------------------------------------------------------------------
# 2. Integración Externa 2: Infraestructura Hospitalaria (CNES-ST de DATASUS)
#    Descargamos junio de 2024 (punto medio del periodo) para los 27 estados
#    y extraemos: total camas (QTLEITP1+2+3 / LEITHOSP) y camas UCI (QTINST34..37 / UTI)
# ------------------------------------------------------------------------------
archivo_cnes <- "data/external/cnes_hospitales_202406.parquet"
cnes_necesarios <- unique(df$CNES)

if (!file.exists(archivo_cnes)) {
  message("Descargando catálogo CNES-ST (2024-06) para caracterizar hospitales...")
  ufs <- c("AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG",
           "PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO")
  
  lista_cnes <- lapply(ufs, function(uf) {
    tryCatch({
      c_raw <- fetch_datasus(
        year_start = 2024, month_start = 6,
        year_end = 2024, month_end = 6,
        uf = uf,
        information_system = "CNES-ST"
      )
      if (is.null(c_raw) || nrow(c_raw) == 0) return(NULL)
      
      c_raw %>%
        mutate(CNES = str_trim(as.character(CNES))) %>%
        filter(CNES %in% cnes_necesarios) %>%
        transmute(
          CNES,
          cnes_esfera = if ("ESFERA_A" %in% names(.)) as.character(ESFERA_A) else NA_character_,
          cnes_tp_unid = if ("TP_UNID" %in% names(.)) as.character(TP_UNID) else NA_character_,
          cnes_vinculo_sus = if ("VINC_SUS" %in% names(.)) as.character(VINC_SUS) else NA_character_,
          cnes_camas_tot = rowSums(across(any_of(c("QTLEITP1", "QTLEITP2", "QTLEITP3")),
                                          ~ suppressWarnings(as.numeric(as.character(.x)))),
                                   na.rm = TRUE),
          cnes_camas_uci = rowSums(across(any_of(c("QTINST34", "QTINST35", "QTINST36", "QTINST37",
                                                   "LEITHOSP")), # respaldo si cambia esquema
                                          ~ suppressWarnings(as.numeric(as.character(.x)))),
                                   na.rm = TRUE),
          cnes_tiene_urgencia = if ("URGEMERG" %in% names(.)) as.character(URGEMERG) else NA_character_
        ) %>%
        distinct(CNES, .keep_all = TRUE)
    }, error = function(e) {
      message("  [Aviso CNES] ", uf, ": ", conditionMessage(e))
      NULL
    })
  })
  
  cnes_df <- bind_rows(lista_cnes) %>%
    distinct(CNES, .keep_all = TRUE)
  
  if (nrow(cnes_df) > 0) {
    write_parquet(cnes_df, archivo_cnes)
    message("Hospitales CNES emparejados: ", nrow(cnes_df), " de ", length(cnes_necesarios))
  }
} else {
  cnes_df <- read_parquet(archivo_cnes)
}

# ------------------------------------------------------------------------------
# 3. Construcción de Variables Clínicas, Demográficas y Espacio-Temporales
# ------------------------------------------------------------------------------
# Función auxiliar para mapear código CID-10 secundario a Capítulo CIE-10
mapear_capitulo_cie10 <- function(cid) {
  letra <- str_sub(str_trim(cid), 1, 1)
  case_when(
    is.na(cid) | cid == "" ~ "Sin diag. secundario",
    letra %in% c("A", "B") ~ "I. Infecciosas y parasitarias",
    letra == "C" | str_detect(cid, "^D[0-4]") ~ "II. Neoplasias",
    letra == "D" ~ "III. Sangre e inmunidad",
    letra == "E" ~ "IV. Endocrinas y metabólicas",
    letra == "F" ~ "V. Trastornos mentales",
    letra == "G" ~ "VI. Sistema nervioso",
    letra == "I" ~ "IX. Sistema circulatorio",
    letra == "J" ~ "X. Sistema respiratorio",
    letra == "K" ~ "XI. Sistema digestivo",
    letra == "N" ~ "XIV. Sistema genitourinario",
    letra == "R" ~ "XVIII. Síntomas y hallazgos",
    letra %in% c("S", "T") ~ "XIX. Traumatismos y envenen.",
    letra %in% c("U", "Z") ~ "XXI-XXII. Factores salud / COVID",
    TRUE ~ "Otros capítulos CIE-10"
  )
}

df_features <- df %>%
  mutate(
    # A. Demográficas y clínicas del paciente
    grupo_edad = factor(case_when(
      edad_anios < 40 ~ "< 40 años",
      edad_anios < 60 ~ "40-59 años",
      edad_anios < 70 ~ "60-69 años",
      edad_anios < 80 ~ "70-79 años",
      TRUE ~ "80+ años"
    ), levels = c("< 40 años", "40-59 años", "60-69 años", "70-79 años", "80+ años")),
    
    subtipo_j44 = case_when(
      str_starts(DIAG_PRINC, "J440") ~ "J44.0 (Con infección resp. aguda)",
      str_starts(DIAG_PRINC, "J441") ~ "J44.1 (Con exacerbación aguda)",
      str_starts(DIAG_PRINC, "J448") ~ "J44.8 (Otras especificadas)",
      str_starts(DIAG_PRINC, "J449") ~ "J44.9 (No especificada)",
      TRUE ~ "Otro J44"
    ),
    
    # Conteo de diagnósticos secundarios (DIAGSEC1..DIAGSEC9)
    n_diag_sec = rowSums(!is.na(across(starts_with("DIAGSEC")))),
    tiene_diag_sec = ifelse(n_diag_sec > 0, "Sí", "No"),
    cap_diagsec1 = mapear_capitulo_cie10(DIAGSEC1),
    
    # B. Espacio-temporales y movilidad
    region = case_when(
      UF_ARCHIVO %in% c("AC", "AP", "AM", "PA", "RO", "RR", "TO") ~ "Norte",
      UF_ARCHIVO %in% c("AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE") ~ "Nordeste",
      UF_ARCHIVO %in% c("DF", "GO", "MT", "MS") ~ "Centro-Oeste",
      UF_ARCHIVO %in% c("ES", "MG", "RJ", "SP") ~ "Sudeste",
      UF_ARCHIVO %in% c("PR", "RS", "SC") ~ "Sul",
      TRUE ~ "Desconocida"
    ),
    
    anio_inter = year(dt_inter),
    mes_inter = month(dt_inter),
    trimestre_inter = paste0("T", quarter(dt_inter)),
    dia_semana_num = wday(dt_inter, week_start = 1), # 1 = Lunes ... 7 = Domingo
    dia_semana_inter = factor(dia_semana_num, levels = 1:7,
                              labels = c("Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom")),
    ingreso_fin_semana = ifelse(dia_semana_num %in% c(6, 7), "Fin de semana", "Día hábil"),
    
    # Movilidad: atención fuera del municipio de residencia (6 dígitos IBGE)
    mun_res_6 = str_sub(MUNIC_RES, 1, 6),
    mun_mov_6 = str_sub(MUNIC_MOV, 1, 6),
    fuera_municipio_res = case_when(
      is.na(mun_res_6) | is.na(mun_mov_6) | mun_res_6 == "" | mun_mov_6 == "" ~ "No informado",
      mun_res_6 != mun_mov_6 ~ "Sí (remitido/otro mun.)",
      TRUE ~ "No (mismo municipio)"
    ),
    
    # Naturaleza jurídica del hospital agrupada
    nat_jur_grupo = case_when(
      str_starts(NAT_JUR, "1") ~ "Público (Admin. Directa/Autarquía)",
      str_starts(NAT_JUR, "2") ~ "Entidad Empresarial (Privado)",
      str_starts(NAT_JUR, "3") ~ "Sin Fines de Lucro / Filantrópico",
      TRUE ~ "Otra / No especificada"
    )
  )

# ------------------------------------------------------------------------------
# 4. Cruce con IBGE (población) y CNES (capacidad hospitalaria)
# ------------------------------------------------------------------------------
if (exists("ibge_df") && nrow(ibge_df) > 0) {
  df_features <- df_features %>%
    left_join(ibge_df %>% select(mun_mov_6 = cod_ibge_6, pob_mun_hosp = pob_municipal),
              by = "mun_mov_6") %>%
    left_join(ibge_df %>% select(mun_res_6 = cod_ibge_6, pob_mun_res = pob_municipal),
              by = "mun_res_6") %>%
    mutate(
      log_pob_mun_hosp = log1p(pob_mun_hosp),
      log_pob_mun_res = log1p(pob_mun_res),
      tamano_ciudad_hosp = case_when(
        is.na(pob_mun_hosp) ~ "No informado",
        pob_mun_hosp < 50000 ~ "Pequeño (< 50k hab.)",
        pob_mun_hosp < 200000 ~ "Mediano (50k-200k hab.)",
        pob_mun_hosp < 1000000 ~ "Grande (200k-1M hab.)",
        TRUE ~ "Metrópoli (> 1M hab.)"
      )
    )
}

if (exists("cnes_df") && nrow(cnes_df) > 0) {
  df_features <- df_features %>%
    left_join(cnes_df, by = "CNES") %>%
    mutate(
      cnes_tiene_uci = case_when(
        is.na(cnes_camas_uci) ~ "No informado",
        cnes_camas_uci > 0 ~ "Hospital con UCI",
        TRUE ~ "Hospital sin UCI"
      )
    )
}

write_parquet(df_features, "data/processed/sih_j44_features.parquet")

# ------------------------------------------------------------------------------
# 5. Resumen de verificación Fase 3
# ------------------------------------------------------------------------------
cat("\n================ RESUMEN INGENIERÍA DE VARIABLES FASE 3 ================\n")
cat("Filas totales           :", nrow(df_features), "\n")
cat("Columnas totales        :", ncol(df_features), "\n")
cat("\nDistribución subtipo_j44:\n"); print(table(df_features$subtipo_j44))
cat("\nDistribución región:\n"); print(table(df_features$region))
cat("\nDistribución movilidad (fuera_municipio_res):\n"); print(table(df_features$fuera_municipio_res))
cat("\nDistribución número de diagnósticos secundarios:\n"); print(table(df_features$n_diag_sec))
if ("pob_mun_hosp" %in% names(df_features)) {
  cat("\nCobertura cruce IBGE (pob_mun_hosp no-NA):",
      round(100 * mean(!is.na(df_features$pob_mun_hosp)), 2), "%\n")
}
if ("cnes_camas_tot" %in% names(df_features)) {
  cat("Cobertura cruce CNES (cnes_camas_tot no-NA):",
      round(100 * mean(!is.na(df_features$cnes_camas_tot)), 2), "%\n")
}
cat("========================================================================\n")
