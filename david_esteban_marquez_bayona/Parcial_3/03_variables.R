# =============================================================================
# 03_variables.R — Construcción de variables
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data_limpia/k80_limpio.parquet (generado por 02_limpieza.R)
# Salida  : data_limpia/k80_variables.parquet
# =============================================================================

library(arrow)
library(dplyr)
library(lubridate)

d <- read_parquet("data_limpia/k80_limpio.parquet")

# -----------------------------------------------------------------------------
# Tablas auxiliares
# -----------------------------------------------------------------------------
# Código IBGE de la UF (2 primeros dígitos del municipio) → sigla y región
uf_ibge <- tibble::tribble(
  ~cod_uf, ~uf,  ~region,
  "11", "RO", "Norte",        "12", "AC", "Norte",        "13", "AM", "Norte",
  "14", "RR", "Norte",        "15", "PA", "Norte",        "16", "AP", "Norte",
  "17", "TO", "Norte",
  "21", "MA", "Nordeste",     "22", "PI", "Nordeste",     "23", "CE", "Nordeste",
  "24", "RN", "Nordeste",     "25", "PB", "Nordeste",     "26", "PE", "Nordeste",
  "27", "AL", "Nordeste",     "28", "SE", "Nordeste",     "29", "BA", "Nordeste",
  "31", "MG", "Sudeste",      "32", "ES", "Sudeste",      "33", "RJ", "Sudeste",
  "35", "SP", "Sudeste",
  "41", "PR", "Sul",          "42", "SC", "Sul",          "43", "RS", "Sul",
  "50", "MS", "Centro-Oeste", "51", "MT", "Centro-Oeste", "52", "GO", "Centro-Oeste",
  "53", "DF", "Centro-Oeste"
)

# Diccionario de códigos (documentación SIH/DATASUS)
sexo_lbl <- c("1" = "Masculino", "3" = "Femenino")
raza_lbl <- c("01" = "Blanca", "02" = "Negra", "03" = "Parda",
              "04" = "Amarilla", "05" = "Indígena", "99" = "Sin información")
car_lbl  <- c("01" = "Electiva", "02" = "Urgencia",
              "03" = "Accidente en el trabajo", "04" = "Accidente de trayecto",
              "05" = "Otro accidente de trabajo", "06" = "Otra causa externa")

diag_sec <- paste0("DIAGSEC", 1:9)
lleno <- function(x) !is.na(x) & trimws(x) != "" & !grepl("^0*$", trimws(x))

# -----------------------------------------------------------------------------
# Construcción de variables
# -----------------------------------------------------------------------------
v <- d |>
  mutate(
    # Paciente
    sexo        = unname(sexo_lbl[SEXO]),
    raza_color  = coalesce(unname(raza_lbl[RACA_COR]), "Sin información"),
    grupo_edad  = cut(edad_anios, breaks = c(-Inf, 18, 30, 45, 60, 75, Inf),
                      right = FALSE,
                      labels = c("<18", "18-29", "30-44", "45-59", "60-74", "75+")),
    
    # Lugar: hospital y residencia
    cod_uf_hosp = substr(MUNIC_MOV, 1, 2),
    cod_uf_res  = substr(MUNIC_RES, 1, 2),
    fuera_municipio = MUNIC_RES != MUNIC_MOV,
    fuera_uf        = cod_uf_res != cod_uf_hosp,
    
    # Tiempo
    anio_inter  = year(DT_INTER),
    mes_inter   = month(DT_INTER),
    dia_semana  = wday(DT_INTER, week_start = 1),          # 1 = lunes
    fin_semana  = dia_semana >= 6,
    
    # Internación
    caracter    = coalesce(unname(car_lbl[CAR_INT]), "Otro"),
    urgencia    = CAR_INT == "02",
    uso_uci     = coalesce(UTI_MES_TO, 0) > 0,
    uso_uti_int = coalesce(UTI_INT_TO, 0) > 0,
    muerte      = MORTE == "1",
    
    # Procedimiento (grupo SIGTAP: 03 = clínico, 04 = quirúrgico)
    proc_grupo        = substr(PROC_REA, 1, 2),
    proc_quirurgico   = proc_grupo == "04",
    proc_video        = PROC_REA == "0407030034",
    proc_cambio       = PROC_SOLIC != PROC_REA,
    
    # Diagnóstico
    diag_sub          = DIAG_PRINC,                         # K800 … K809
    n_diag_sec        = rowSums(across(all_of(diag_sec), lleno)),
    tiene_diag_sec    = n_diag_sec > 0,
    cap_diag_sec1     = if_else(lleno(DIAGSEC1), substr(DIAGSEC1, 1, 1), "Ninguno")
  ) |>
  left_join(uf_ibge |> rename(cod_uf_hosp = cod_uf, uf_hosp = uf, region = region),
            by = "cod_uf_hosp")

# Volumen del hospital: internaciones por K80 en el CNES en el periodo
# (característica del establecimiento; no usa VAL_TOT)
v <- v |>
  add_count(CNES, name = "vol_hosp_k80")

# -----------------------------------------------------------------------------
# Revisiones rápidas
# -----------------------------------------------------------------------------
sum(is.na(v$region))                         # municipios sin UF reconocida
table(v$region, useNA = "ifany")
mean(v$fuera_municipio, na.rm = TRUE)
table(v$caracter, useNA = "ifany")
mean(v$uso_uci)
table(v$proc_grupo)
table(v$n_diag_sec)
summary(v$vol_hosp_k80)

# -----------------------------------------------------------------------------
# Selección para modelamiento
#   - id      : N_AIH (no entra al modelo)
#   - objetivo: VAL_TOT
#   - proxies : se conservan solo para la evidencia de 04_proxies.R
# -----------------------------------------------------------------------------
proxies <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
             "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES")

v <- v |>
  select(
    N_AIH, VAL_TOT, all_of(proxies),
    # paciente
    edad_anios, edad_imputada, grupo_edad, sexo, raza_color, NACIONAL,
    # lugar y hospital
    uf_hosp, region, MUNIC_MOV, MUNIC_RES, fuera_municipio, fuera_uf,
    CNES, vol_hosp_k80, NAT_JUR, GESTAO, REGCT,
    # tiempo
    DT_INTER, anio_inter, mes_inter, dia_semana, fin_semana,
    # internación
    ESPEC, caracter, urgencia, DIAS_PERM, QT_DIARIAS, DIAR_ACOM,
    uso_uci, UTI_MES_TO, MARCA_UTI, MARCA_UCI, uso_uti_int, UTI_INT_TO,
    muerte, COBRANCA,
    # procedimiento
    PROC_SOLIC, PROC_REA, proc_grupo, proc_quirurgico, proc_video, proc_cambio,
    COMPLEX, FINANC, FAEC_TP,
    # diagnóstico
    diag_sub, n_diag_sec, tiene_diag_sec, cap_diag_sec1
  )

dim(v)
write_parquet(v, "data_limpia/k80_variables.parquet")