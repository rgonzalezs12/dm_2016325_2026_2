library(dplyr)
library(lubridate)


####################################### Limpieza ####################################### 

#Eliminar las 31 columnas vacías o constantes identificadas en el script de extraccion

df <- df %>%
  mutate(across(where(is.character), ~ iconv(., from = "", to = "UTF-8", sub = "")))

saveRDS(df, "datos_origi/sih_A08_A09_brasil_2024_2025.rds")

cols_constantes <- names(df)[sapply(df, function(x) {
  vals <- unique(na.omit(trimws(as.character(x))))
  length(vals[vals != ""]) <= 1
})]

df_limpio <- df %>%
  select(-all_of(cols_constantes))
ncol(df_limpio)
ncol(df)

# Como los años estan en difentenes unidades que lo da la variable COD_IDADE, se transorma la variable para dejar todo en años

df_limpio <- df_limpio %>%
  mutate(
    IDADE = as.numeric(IDADE),
    COD_IDADE = trimws(as.character(COD_IDADE)),
    EDAD_ANIOS = case_when(
      COD_IDADE == "2" ~ IDADE / 365.25,  # Días a años
      COD_IDADE == "3" ~ IDADE / 12,      # Meses a años
      COD_IDADE == "4" ~ IDADE,           # Años
      COD_IDADE == "5" ~ 100 + IDADE,     # Mayores de 100 años
      TRUE ~ NA_real_
    )
  )
print(summary(df_limpio$EDAD_ANIOS))

# Verificar y limpiar fechas (DT_INTER, DT_SAIDA) y días de estancia (DIAS_PERM)
df_limpio <- df_limpio %>%
  mutate(
    FECHA_INGRESO = ymd(DT_INTER),
    FECHA_SALIDA  = ymd(DT_SAIDA),
    DIAS_PERM     = as.numeric(DIAS_PERM),
    DIAS_CALC     = as.numeric(FECHA_SALIDA - FECHA_INGRESO),
    DIFF_DIAS     = DIAS_PERM - DIAS_CALC
  )

# Cantidad de NA en fechas de ingreso y salida
sum(is.na(df_limpio$FECHA_INGRESO) | is.na(df_limpio$FECHA_SALIDA))

# cantidad de registros que tienen dias de permanencia negativos
sum(df_limpio$DIAS_CALC < 0, na.rm = TRUE)

# Numero de registros que coinciden con la variable dias_perm, y la construida dias_calc
sum(df_limpio$DIFF_DIAS == 0, na.rm = TRUE)

# Cantidad de registros donde existe diferencia entre dias_perm y dias_calc  
nrow(df_limpio) - sum(df_limpio$DIFF_DIAS == 0, na.rm = TRUE)

# Verificar cantidad de NA 

vars_clave <- c(
  "SEXO", "RACA_COR", "ETNIA", "INSTRU", "NACIONAL",
  "CAR_INT", "ESPEC", "MORTE", "COBRANCA",
  "MARCA_UTI", "UTI_MES_TO", "MARCA_UCI", "UTI_INT_TO",
  "DIAG_PRINC", "DIAGSEC1", "DIAGSEC2", "DIAGSEC3",
  "PROC_SOLIC", "PROC_REA", "DIAR_ACOM", "QT_DIARIAS",
  "MUNIC_RES", "MUNIC_MOV", "NAT_JUR", "COMPLEX", "FINANC", "GESTAO"
)


for (v in vars_clave) {
  if (v %in% names(df_limpio)) {
    n_vacios <- sum(is.na(df_limpio[[v]]) | trimws(as.character(df_limpio[[v]])) == "")
    cat(sprintf(" - %-12s: %d vacíos (%.2f%%)\n", v, n_vacios, 100 * n_vacios / nrow(df_limpio)))
  }
}



####################################### Construccion de variables #######################################

limpiar_cod <- function(x) sub("^0+", "", trimws(as.character(x)))

df_proc <- df_limpio %>%
  mutate(
    SEXO_DESC = case_when(
      trimws(as.character(SEXO)) == "1" ~ "Masculino",
      trimws(as.character(SEXO)) %in% c("2", "3") ~ "Femenino",
      trimws(as.character(SEXO)) %in% c("0", "9") ~ NA_character_, ##Segun View(microdatasus::process_sih)
      TRUE ~ NA_character_
    ),
    RACA_COR_DESC = case_when(
      trimws(as.character(RACA_COR)) == "01" ~ "Blanca",
      trimws(as.character(RACA_COR)) == "02" ~ "Negra",
      trimws(as.character(RACA_COR)) == "03" ~ "Parda",
      trimws(as.character(RACA_COR)) == "04" ~ "Amarilla",
      trimws(as.character(RACA_COR)) == "05" ~ "Indigena",
      trimws(as.character(RACA_COR)) %in% c("00", "99") ~ NA_character_,
      TRUE ~ NA_character_
    ),
    INSTRU_DESC = case_when(
      trimws(as.character(INSTRU)) == "1" ~ "Analfabeto",
      trimws(as.character(INSTRU)) == "2" ~ "1er_grado_basica",
      trimws(as.character(INSTRU)) == "3" ~ "2do_grado_media",
      trimws(as.character(INSTRU)) == "4" ~ "3do_grado",
      trimws(as.character(INSTRU)) %in% c("0", "9") ~ NA_character_,
      TRUE ~ NA_character_
    ),
    CAR_INT_DESC = case_when(
      trimws(as.character(CAR_INT)) == "01" ~ "Electiva",
      trimws(as.character(CAR_INT)) == "02" ~ "Urgencia",
      trimws(as.character(CAR_INT)) %in% c("03", "04", "05", "06") ~ "Otras_causas_externas",
      TRUE ~ NA_character_
    ),
    ESPEC_DESC = case_when(
      limpiar_cod(ESPEC) == "1" ~ "Cirugia",
      limpiar_cod(ESPEC) == "2" ~ "Obstetricia",
      limpiar_cod(ESPEC) == "3" ~ "Clinica_Medica",
      limpiar_cod(ESPEC) == "7" ~ "Pediatria",
      limpiar_cod(ESPEC) %in% c("", "99") ~ NA_character_,
      TRUE ~ "Otras_especialidades"
    )
  )
# cantidad real de NA 
print(colSums(is.na(df_proc[c("SEXO_DESC", "RACA_COR_DESC", "INSTRU_DESC", "CAR_INT_DESC", "ESPEC_DESC")])))    


cols_diagsec <- paste0("DIAGSEC", 1:8)

tiene_cie_sec <- function(data, cols, prefijos) {
  patron <- paste0("^(", paste(prefijos, collapse = "|"), ")")
  mat <- sapply(data[cols], function(x) grepl(patron, trimws(as.character(x))))
  as.integer(rowSums(mat, na.rm = TRUE) > 0)
}

df_proc <- df_proc %>%
  mutate(
    INSTRU_DESC = NULL,
    CAR_INT_DESC = case_when(
      limpiar_cod(CAR_INT) == "1" ~ "Electiva",
      limpiar_cod(CAR_INT) == "2" ~ "Urgencia",
      limpiar_cod(CAR_INT) %in% c("3", "4", "5", "6") ~ "Otras_causas_externas",
      TRUE ~ "Sin_informacion"
    ),
    
    ES_INDIGENA = ifelse(limpiar_cod(RACA_COR) == "5" | !(limpiar_cod(ETNIA) %in% c("", "9999")), 1, 0),
    DESENLACE   = ifelse(as.numeric(MORTE) == 1, "Fallecido", "Alta_o_transferencia"),
    MOTIVO_SALIDA = case_when(
      substr(limpiar_cod(COBRANCA), 1, 1) == "1" ~ "Alta_curacion_mejorado",
      substr(limpiar_cod(COBRANCA), 1, 1) == "2" ~ "Permanencia_longa",
      substr(limpiar_cod(COBRANCA), 1, 1) == "3" ~ "Transferencia",
      substr(limpiar_cod(COBRANCA), 1, 1) == "4" ~ "Defuncion",
      substr(limpiar_cod(COBRANCA), 1, 1) == "5" ~ "Alta_administrativa",
      TRUE ~ "Otros_motivos"
    ),
    NAT_JUR_GRP = case_when(
      substr(trimws(as.character(NAT_JUR)), 1, 1) == "1" ~ "Publico",
      substr(trimws(as.character(NAT_JUR)), 1, 1) == "2" ~ "Privado_con_lucro",
      substr(trimws(as.character(NAT_JUR)), 1, 1) == "3" ~ "Sin_fines_lucro_Filantropico",
      TRUE ~ "Otro_Ignorado"
    ),
    COMPLEJIDAD_DESC = case_when(
      limpiar_cod(COMPLEX) == "2" ~ "Media_Complejidad",
      limpiar_cod(COMPLEX) == "3" ~ "Alta_Complejidad",
      TRUE ~ "Otra_Complejidad"
    ),
    FINANC_DESC = case_when(
      limpiar_cod(FINANC) == "6" ~ "MAC_Media_Alta_Complejidad",
      limpiar_cod(FINANC) == "4" ~ "FAEC",
      TRUE ~ "Otro_Financiamiento"
    ),
    GESTAO_DESC = case_when(
      limpiar_cod(GESTAO) == "1" ~ "Municipal",
      limpiar_cod(GESTAO) == "2" ~ "Estatal",
      TRUE ~ "Doble_o_otra"
    ),
    
    GRUPO_CIE10  = substr(trimws(as.character(DIAG_PRINC)), 1, 3),
    SUBCAT_CIE10 = substr(trimws(as.character(DIAG_PRINC)), 1, 4),
    
    GRUPO_EDAD = case_when(
      EDAD_ANIOS < 1  ~ "01_Lactante_menor_1",
      EDAD_ANIOS < 5  ~ "02_Preescolar_1_4",
      EDAD_ANIOS < 18 ~ "03_Escolar_Adol_5_17",
      EDAD_ANIOS < 60 ~ "04_Adulto_18_59",
      TRUE            ~ "05_Adulto_mayor_60_mas"
    ),
    
    REGION = case_when(
      UF_ARCHIVO %in% c("AC", "AP", "AM", "PA", "RO", "RR", "TO") ~ "Norte",
      UF_ARCHIVO %in% c("AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE") ~ "Nordeste",
      UF_ARCHIVO %in% c("DF", "GO", "MT", "MS") ~ "Centro_Oeste",
      UF_ARCHIVO %in% c("ES", "MG", "RJ", "SP") ~ "Sudeste",
      UF_ARCHIVO %in% c("PR", "RS", "SC") ~ "Sul",
      TRUE ~ "Desconocida"
    ),
    FUERA_MUNICIPIO = ifelse(trimws(as.character(MUNIC_MOV)) != trimws(as.character(MUNIC_RES)), 1, 0),
    
    ANIO_INTER    = year(FECHA_INGRESO),
    MES_INTER     = month(FECHA_INGRESO),
    DIA_SEMANA    = wday(FECHA_INGRESO, week_start = 1),
    ES_FIN_SEMANA = ifelse(DIA_SEMANA %in% c(6, 7), 1, 0),
    
    NUM_DIAG_SEC = rowSums(sapply(across(all_of(cols_diagsec)), function(x) {
      val <- trimws(as.character(x))
      !is.na(val) & val != "" & val != "0000"
    })),
    TIENE_DIAG_SEC        = ifelse(NUM_DIAG_SEC > 0, 1, 0),
    CAP_DIAG_SEC          = ifelse(TIENE_DIAG_SEC == 1, substr(trimws(as.character(DIAGSEC1)), 1, 1), "Sin_diag_sec"),
    COMORB_DESHIDRATACION = tiene_cie_sec(pick(all_of(cols_diagsec)), cols_diagsec, c("E86", "E87")),
    COMORB_SEPSIS         = tiene_cie_sec(pick(all_of(cols_diagsec)), cols_diagsec, c("A40", "A41")),
    
    DIAS_UCI         = ifelse(is.na(as.numeric(UTI_MES_TO)), 0, as.numeric(UTI_MES_TO)),
    USO_UCI          = ifelse(DIAS_UCI > 0 | limpiar_cod(MARCA_UTI) != "", 1, 0),
    DIAS_CUID_INTERM = ifelse(is.na(as.numeric(UTI_INT_TO)), 0, as.numeric(UTI_INT_TO)),
    USO_CUID_INTERM  = ifelse(DIAS_CUID_INTERM > 0 | limpiar_cod(MARCA_UCI) != "", 1, 0),
    DIAS_ACOMP       = ifelse(is.na(as.numeric(DIAR_ACOM)), 0, as.numeric(DIAR_ACOM)),
    QT_DIARIAS       = ifelse(is.na(as.numeric(QT_DIARIAS)), 0, as.numeric(QT_DIARIAS)),
    
    PROC_REA_LIMPIO = trimws(as.character(PROC_REA)),
    CAMBIO_PROC     = ifelse(trimws(as.character(PROC_SOLIC)) != PROC_REA_LIMPIO, 1, 0)
  )

top5_proc <- names(sort(table(df_proc$PROC_REA_LIMPIO), decreasing = TRUE))[1:5]
df_proc <- df_proc %>%
  mutate(PROC_PRINCIPAL_GRP = ifelse(PROC_REA_LIMPIO %in% top5_proc, PROC_REA_LIMPIO, "Otros_procedimientos"))



####################################### Identification de variables proxy ####################################### 

# Columnas monetarias 
cols_proxy <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                "VAL_SH_FED", "VAL_SH_GES", "VAL_SP_FED", "VAL_SP_GES")
cols_proxy <- intersect(cols_proxy, names(df_proc))

df_proc <- df_proc %>%
  mutate(across(all_of(c("VAL_TOT", cols_proxy)), as.numeric))

# Correlacion entre las variables monetarias con el valor total(VAL_TOT)
cors <- sapply(df_proc[cols_proxy], function(x) cor(x, df_proc$VAL_TOT, use = "complete.obs"))
print(round(cors, 6))

# Se suma todas las variables monetarias, y se ve si totas coinciden con el valor total
# Porcentaje 
round(100 * mean(abs(df_proc$VAL_TOT - suma_desglose) < 0.01), 2)

# Selección final sin variables proxy ni identificadores 
vars_finales <- c(
  "VAL_TOT",
  "EDAD_ANIOS", "GRUPO_EDAD", "SEXO_DESC", "RACA_COR_DESC", "ES_INDIGENA",
  "UF_ARCHIVO", "REGION", "MUNIC_RES", "MUNIC_MOV", "FUERA_MUNICIPIO",
  "FECHA_INGRESO", "ANIO_INTER", "MES_INTER", "DIA_SEMANA", "ES_FIN_SEMANA",
  "GRUPO_CIE10", "SUBCAT_CIE10", "NUM_DIAG_SEC", "TIENE_DIAG_SEC", "CAP_DIAG_SEC",
  "COMORB_DESHIDRATACION", "COMORB_SEPSIS", "DESENLACE", "MOTIVO_SALIDA",
  "DIAS_PERM", "QT_DIARIAS", "DIAS_ACOMP", "USO_UCI", "DIAS_UCI", "USO_CUID_INTERM", "DIAS_CUID_INTERM",
  "PROC_PRINCIPAL_GRP", "CAMBIO_PROC", "CAR_INT_DESC", "ESPEC_DESC",
  "NAT_JUR_GRP", "COMPLEJIDAD_DESC", "FINANC_DESC", "GESTAO_DESC"
)

df_final <- df_proc %>%
  select(all_of(vars_finales))

dir.create("datos_procesados", showWarnings = FALSE)
saveRDS(df_final, "datos_procesados/sih_A08_A09_limpio.rds")

