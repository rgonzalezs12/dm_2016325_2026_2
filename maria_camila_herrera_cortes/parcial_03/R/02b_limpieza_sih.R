# ==============================================================================
# FASE 2 (Parte B): Limpieza definitiva y estandarización SIH-RD (EPOC J44)
# Autor: María Camila Herrera Cortés
# Entrada : data/interim/sih_j44_utf8.parquet (175.732 registros)
# Salida  : data/processed/sih_j44_limpio.parquet (174.918 internaciones)
# ==============================================================================

library(duckdb)
library(DBI)
library(dplyr)
library(readr)
library(arrow)

dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)
dir.create("outputs/auditoria", recursive = TRUE, showWarnings = FALSE)

con <- dbConnect(duckdb::duckdb(), bigint = "numeric")
on.exit(dbDisconnect(con, shutdown = TRUE), add = TRUE)

# 1. Cargar vista base UTF-8
dbExecute(con, "
  CREATE OR REPLACE VIEW sih_utf8 AS
  SELECT * FROM read_parquet('data/interim/sih_j44_utf8.parquet')
")

# 2. Deduplicación por N_AIH usando CTE y ROW_NUMBER()
#    Regla: se conserva el registro de competencia más reciente (ANO_CMPT, MES_CMPT)
#    y fecha de salida más reciente, priorizando IDENT = '1' en caso de empate.
#    Además se excluye el único registro con VAL_TOT <= 0 (costo cero).
sql_limpieza <- r"---(
  WITH base_tipada AS (
    SELECT
      TRIM(N_AIH::VARCHAR) AS N_AIH,
      TRIM(IDENT::VARCHAR) AS IDENT,
      TRY_CAST(TRIM(ANO_CMPT::VARCHAR) AS INTEGER) AS ANO_CMPT,
      TRY_CAST(TRIM(MES_CMPT::VARCHAR) AS INTEGER) AS MES_CMPT,
      TRIM(UF_ARCHIVO::VARCHAR) AS UF_ARCHIVO,
      TRY_CAST(ANIO_ARCHIVO AS INTEGER) AS ANIO_ARCHIVO,
      TRY_CAST(MES_ARCHIVO AS INTEGER) AS MES_ARCHIVO,

      -- Llaves geográficas y hospitalarias (se conservan para cruces en Fase 3)
      TRIM(CNES::VARCHAR) AS CNES,
      TRIM(MUNIC_RES::VARCHAR) AS MUNIC_RES,
      TRIM(MUNIC_MOV::VARCHAR) AS MUNIC_MOV,
      TRIM(NAT_JUR::VARCHAR) AS NAT_JUR,
      TRIM(GESTAO::VARCHAR) AS GESTAO,

      -- Características del paciente
      TRIM(SEXO::VARCHAR) AS SEXO_COD,
      TRIM(RACA_COR::VARCHAR) AS RACA_COR_COD,
      TRIM(NACIONAL::VARCHAR) AS NACIONAL_COD,
      TRIM(COD_IDADE::VARCHAR) AS COD_IDADE,
      TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE) AS IDADE_RAW,
      CASE TRIM(COD_IDADE::VARCHAR)
        WHEN '4' THEN TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE)
        WHEN '3' THEN TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE) / 12.0
        WHEN '2' THEN TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE) / 365.25
        WHEN '1' THEN TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE) / 8766.0
        WHEN '5' THEN 100.0 + TRY_CAST(TRIM(IDADE::VARCHAR) AS DOUBLE)
        ELSE NULL
      END AS edad_anios,

      -- Características de la internación y fechas
      TRY_STRPTIME(TRIM(DT_INTER::VARCHAR), '%Y%m%d')::DATE AS dt_inter,
      TRY_STRPTIME(TRIM(DT_SAIDA::VARCHAR), '%Y%m%d')::DATE AS dt_saida,
      TRY_CAST(TRIM(DIAS_PERM::VARCHAR) AS INTEGER) AS DIAS_PERM,
      TRY_CAST(TRIM(QT_DIARIAS::VARCHAR) AS INTEGER) AS QT_DIARIAS,
      TRY_CAST(TRIM(DIAR_ACOM::VARCHAR) AS INTEGER) AS DIAR_ACOM,
      TRIM(ESPEC::VARCHAR) AS ESPEC_COD,
      TRIM(CAR_INT::VARCHAR) AS CAR_INT_COD,
      TRIM(COBRANCA::VARCHAR) AS COBRANCA_COD,
      TRY_CAST(TRIM(MORTE::VARCHAR) AS INTEGER) AS MORTE,
      TRIM(COMPLEX::VARCHAR) AS COMPLEX_COD,
      TRIM(FINANC::VARCHAR) AS FINANC_COD,

      -- Diagnósticos y procedimientos
      UPPER(TRIM(DIAG_PRINC::VARCHAR)) AS DIAG_PRINC,
      NULLIF(UPPER(TRIM(DIAGSEC1::VARCHAR)), '') AS DIAGSEC1,
      NULLIF(UPPER(TRIM(DIAGSEC2::VARCHAR)), '') AS DIAGSEC2,
      NULLIF(UPPER(TRIM(DIAGSEC3::VARCHAR)), '') AS DIAGSEC3,
      NULLIF(UPPER(TRIM(DIAGSEC4::VARCHAR)), '') AS DIAGSEC4,
      NULLIF(UPPER(TRIM(DIAGSEC5::VARCHAR)), '') AS DIAGSEC5,
      NULLIF(UPPER(TRIM(DIAGSEC6::VARCHAR)), '') AS DIAGSEC6,
      NULLIF(UPPER(TRIM(DIAGSEC7::VARCHAR)), '') AS DIAGSEC7,
      NULLIF(UPPER(TRIM(DIAGSEC8::VARCHAR)), '') AS DIAGSEC8,
      NULLIF(UPPER(TRIM(DIAGSEC9::VARCHAR)), '') AS DIAGSEC9,
      TRIM(PROC_SOLIC::VARCHAR) AS PROC_SOLIC,
      TRIM(PROC_REA::VARCHAR) AS PROC_REA,

      -- UCI (se conservan temporalmente para auditoría de proxies en Fase 4)
      TRIM(MARCA_UTI::VARCHAR) AS MARCA_UTI_COD,
      TRY_CAST(TRIM(UTI_MES_TO::VARCHAR) AS INTEGER) AS UTI_MES_TO,
      TRY_CAST(TRIM(UTI_INT_TO::VARCHAR) AS INTEGER) AS UTI_INT_TO,
      TRIM(MARCA_UCI::VARCHAR) AS MARCA_UCI_COD,

      -- Variable objetivo y componentes de valor (los componentes se auditarán como proxies en Fase 4)
      TRY_CAST(TRIM(VAL_TOT::VARCHAR) AS DOUBLE) AS VAL_TOT,
      TRY_CAST(TRIM(VAL_SH::VARCHAR) AS DOUBLE) AS VAL_SH,
      TRY_CAST(TRIM(VAL_SP::VARCHAR) AS DOUBLE) AS VAL_SP,
      TRY_CAST(TRIM(VAL_UTI::VARCHAR) AS DOUBLE) AS VAL_UTI,
      TRY_CAST(TRIM(VAL_UCI::VARCHAR) AS DOUBLE) AS VAL_UCI,
      TRY_CAST(TRIM(US_TOT::VARCHAR) AS DOUBLE) AS US_TOT,
      TRY_CAST(TRIM(VAL_SH_FED::VARCHAR) AS DOUBLE) AS VAL_SH_FED,
      TRY_CAST(TRIM(VAL_SP_FED::VARCHAR) AS DOUBLE) AS VAL_SP_FED,
      TRY_CAST(TRIM(VAL_SH_GES::VARCHAR) AS DOUBLE) AS VAL_SH_GES,
      TRY_CAST(TRIM(VAL_SP_GES::VARCHAR) AS DOUBLE) AS VAL_SP_GES
    FROM sih_utf8
  ),
  deduplicado AS (
    SELECT *,
      ROW_NUMBER() OVER (
        PARTITION BY N_AIH
        ORDER BY ANO_CMPT DESC,
                 MES_CMPT DESC,
                 dt_saida DESC NULLS LAST,
                 CASE WHEN IDENT = '1' THEN 1 ELSE 2 END ASC
      ) AS rn
    FROM base_tipada
  )
  SELECT * EXCLUDE (rn)
  FROM deduplicado
  WHERE rn = 1
    AND VAL_TOT IS NOT NULL
    AND VAL_TOT > 0
)---"

dbExecute(con, sprintf("CREATE OR REPLACE TABLE sih_limpio AS %s", sql_limpieza))

# 3. Decodificación de variables categóricas según documentación DATASUS (SIH-RD)
df_limpio <- dbGetQuery(con, "SELECT * FROM sih_limpio") %>%
  mutate(
    sexo = case_when(
      SEXO_COD == "1" ~ "Masculino",
      SEXO_COD %in% c("2", "3") ~ "Femenino", # DATASUS usa '3' (y ocasionalmente '2') para femenino
      TRUE ~ "Ignorado"
    ),
    raca_cor = case_when(
      RACA_COR_COD == "01" ~ "Branca",
      RACA_COR_COD == "02" ~ "Preta",
      RACA_COR_COD == "03" ~ "Parda",
      RACA_COR_COD == "04" ~ "Amarela",
      RACA_COR_COD == "05" ~ "Indígena",
      TRUE ~ "Ignorado/Sin información"
    ),
    car_int = case_when(
      CAR_INT_COD == "01" ~ "Electivo",
      CAR_INT_COD == "02" ~ "Urgencia",
      CAR_INT_COD == "03" ~ "Accidente lugar trabajo",
      CAR_INT_COD == "04" ~ "Accidente trayecto",
      CAR_INT_COD == "05" ~ "Otros accidentes tránsito",
      CAR_INT_COD == "06" ~ "Otros tipos lesiones/envenen.",
      TRUE ~ "Otros/No especificado"
    ),
    espec_cama = case_when(
      ESPEC_COD == "01" ~ "Quirúrgica",
      ESPEC_COD == "02" ~ "Obstétrica",
      ESPEC_COD == "03" ~ "Clínica",
      ESPEC_COD == "04" ~ "Crónicos",
      ESPEC_COD == "05" ~ "Psiquiatría",
      ESPEC_COD == "06" ~ "Neumología sanitaria (Tisiología)",
      ESPEC_COD == "07" ~ "Pediátrica",
      ESPEC_COD == "08" ~ "Rehabilitación",
      ESPEC_COD == "09" ~ "Hospital Día / Quirúrgico",
      TRUE ~ "Otras especialidades"
    ),
    tipo_aih = case_when(
      IDENT == "1" ~ "Principal",
      IDENT == "3" ~ "Continuación",
      IDENT == "5" ~ "Larga permanencia",
      TRUE ~ "Otro"
    ),
    uso_uci_marca = ifelse(MARCA_UTI_COD %in% c("00", "", NA), "No", "Sí"),
    uso_uci_interm = ifelse(MARCA_UCI_COD %in% c("00", "", NA), "No", "Sí"),
    gestao_desc = case_when(
      GESTAO == "0" ~ "Estatal",
      GESTAO == "1" ~ "Municipal plena",
      GESTAO == "2" ~ "Estatal plena",
      TRUE ~ "Otra/No inf."
    ),
    complex_desc = case_when(
      COMPLEX_COD == "02" ~ "Mediana complejidad",
      COMPLEX_COD == "03" ~ "Alta complejidad",
      TRUE ~ "Otra"
    ),
    financ_desc = case_when(
      FINANC_COD == "06" ~ "Media y Alta Complejidad (MAC)",
      FINANC_COD == "04" ~ "FAEC",
      TRUE ~ "Otro financiamiento"
    )
  )

write_parquet(df_limpio, "data/processed/sih_j44_limpio.parquet")

# 4. Resumen de verificación post-limpieza
cat("================ RESUMEN POST-LIMPIEZA FASE 2 ================\n")
cat("Filas limpias guardadas :", nrow(df_limpio), "\n")
cat("Columnas conservadas    :", ncol(df_limpio), "\n")
cat("NAs en edad_anios       :", sum(is.na(df_limpio$edad_anios)), "\n")
cat("Rango edad_anios        :", round(min(df_limpio$edad_anios), 2), "a", round(max(df_limpio$edad_anios), 2), "\n")
cat("Rango VAL_TOT (reales)  :", min(df_limpio$VAL_TOT), "a", max(df_limpio$VAL_TOT), "\n")
cat("\nDistribución sexo:\n"); print(table(df_limpio$sexo))
cat("\nDistribución carácter internación:\n"); print(table(df_limpio$car_int))
cat("\nDistribución especialidad cama:\n"); print(table(df_limpio$espec_cama))
cat("==============================================================\n")
