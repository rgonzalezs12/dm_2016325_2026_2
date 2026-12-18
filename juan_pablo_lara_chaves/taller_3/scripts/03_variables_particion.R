# =============================================================================
# 03_variables_particion.R | Ingeniería de variables y partición train/valid/test
#
# - Convierte tipos y construye las variables derivadas
# - Excluye componentes monetarios, identificadores y columnas vacías/constantes
#   (ver outputs/tables/clasificacion_variables.csv)
# - Partición aleatoria estratificada 70/15/15 (UCI x decil de costo), semilla fija
# Salida: data/processed/base_analitica.rds (no se sube al repositorio)
# =============================================================================

source("scripts/00_config.R")
library(lubridate)

dat <- a_utf8(readRDS(file.path(DIR_RAW, "J21_nacional_2024_2025.rds")))

norte    <- c("AC", "AP", "AM", "PA", "RO", "RR", "TO")
nordeste <- c("AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE")
centro   <- c("DF", "GO", "MT", "MS")
sudeste  <- c("ES", "MG", "RJ", "SP")

diag_sec <- dat |> select(paste0("DIAGSEC", 1:9))

base_analitica <- dat |>
  transmute(
    VAL_TOT = as.numeric(VAL_TOT),
    # COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = más de 100 años (diccionario)
    edad_anios = case_when(
      COD_IDADE == "2" ~ as.numeric(IDADE) / 365,
      COD_IDADE == "3" ~ as.numeric(IDADE) / 12,
      COD_IDADE == "4" ~ as.numeric(IDADE),
      TRUE ~ NA_real_),
    edad_100mas = COD_IDADE == "5",
    SEXO, RACA_COR, DIAG_PRINC,
    n_diag_sec = rowSums(!is.na(diag_sec) & diag_sec != ""),
    tiene_diag_sec = n_diag_sec > 0,
    ESPEC, NAT_JUR, GESTAO, REGCT, CNES, UF_DESCARGA,
    region = case_when(UF_DESCARGA %in% norte ~ "Norte",
                       UF_DESCARGA %in% nordeste ~ "Nordeste",
                       UF_DESCARGA %in% centro ~ "Centro-Oeste",
                       UF_DESCARGA %in% sudeste ~ "Sudeste",
                       TRUE ~ "Sul"),
    fuera_municipio = MUNIC_RES != MUNIC_MOV,
    CAR_INT, COBRANCA, MORTE = as.numeric(MORTE),
    DIAS_PERM = as.numeric(DIAS_PERM),
    QT_DIARIAS = as.numeric(QT_DIARIAS),
    DIAR_ACOM = as.numeric(DIAR_ACOM),
    UTI_MES_TO = as.numeric(UTI_MES_TO),
    MARCA_UTI,
    UTI_INT_TO = as.numeric(UTI_INT_TO),
    PROC_REA, PROC_SOLIC, proc_distinto = PROC_REA != PROC_SOLIC,
    mes_ingreso = month(as.Date(DT_INTER, "%Y%m%d")),
    dia_semana = wday(as.Date(DT_INTER, "%Y%m%d"), label = TRUE),
    # Solo para el análisis descriptivo y la partición, NO son predictores:
    ANO_CMPT, MES_CMPT, fecha_inter = as.Date(DT_INTER, "%Y%m%d")
  )

cat("Base analítica:", nrow(base_analitica), "filas x", ncol(base_analitica), "columnas\n")
print(colSums(is.na(base_analitica))[colSums(is.na(base_analitica)) > 0])

# -----------------------------------------------------------------------------
# Partición aleatoria estratificada 70/15/15
# Estratos: uso de UCI x decil de VAL_TOT (solo para asignar filas a cada parte)
# -----------------------------------------------------------------------------
set.seed(SEMILLA_PARTICION)

base_analitica <- base_analitica |>
  mutate(id_fila = row_number(),
         estrato = paste(UTI_MES_TO > 0, ntile(VAL_TOT, 10))) |>
  group_by(estrato) |>
  mutate(r = rank(runif(n()), ties.method = "first") / n(),
         particion = case_when(r <= 0.70 ~ "train",
                               r <= 0.85 ~ "valid",
                               TRUE ~ "test")) |>
  ungroup() |>
  select(-r, -estrato)

resumen_particion <- base_analitica |>
  group_by(particion) |>
  summarise(n = n(),
            prop = n() / nrow(base_analitica),
            costo_medio = mean(VAL_TOT),
            costo_mediano = median(VAL_TOT),
            p99 = quantile(VAL_TOT, 0.99),
            prop_uci = mean(UTI_MES_TO > 0),
            dias_medio = mean(DIAS_PERM))
print(resumen_particion)
guardar_tabla(resumen_particion, "particion_resumen")

saveRDS(base_analitica, file.path(DIR_PROC, "base_analitica.rds"), compress = "gzip")
