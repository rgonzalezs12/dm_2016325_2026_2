# =============================================================================
# 00_configuracion.R
# Configuración común a todos los scripts: paquetes, rutas, constantes y listas
# de variables. Cada script empieza con source("R/00_configuracion.R").
# Supone que el directorio de trabajo es la carpeta taller_3/ (abra
# taller_3.Rproj en RStudio y esto queda así automáticamente).
# =============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(readr)
  library(stringr)
  library(purrr)
  library(forcats)
  library(ggplot2)
  library(scales)
  library(arrow)
})

options(dplyr.summarise.inform = FALSE, scipen = 999)

# ---- Enfermedad seleccionada ------------------------------------------------
ENFERMEDAD  <- "Hiperplasia de la próstata"
CID_CODIGOS <- "N40"
# DIAG_PRINC viene con 3 o 4 caracteres (N40, N400, N409...). Se toma todo lo
# que empiece por N40.
CID_REGEX   <- "^N40"

# ---- Periodo y cobertura ------------------------------------------------------
ANIOS <- 2024:2025
MESES <- 1:12
UFS <- c("AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO", "MA", "MT", "MS",
         "MG", "PA", "PB", "PR", "PE", "PI", "RJ", "RN", "RS", "RO", "RR", "SC",
         "SP", "SE", "TO")

# ---- Rutas -------------------------------------------------------------------
# Todo lo que está en data/ queda fuera del repositorio (.gitignore).
DIR_DATOS      <- "data"
DIR_CRUDOS     <- file.path(DIR_DATOS, "crudos_n40")   # un parquet por UF-mes
DIR_EXTERNOS   <- file.path(DIR_DATOS, "externos")     # CNES, IBGE, SIGTAP
DIR_PROCESADOS <- file.path(DIR_DATOS, "procesados")   # bases limpias
DIR_MODELOS    <- file.path(DIR_DATOS, "modelos")      # modelos y predicciones
# outputs/ sí va al repositorio: solo contiene agregados, figuras y tablas.
DIR_FIG <- file.path("outputs", "figuras")
DIR_TAB <- file.path("outputs", "tablas")
DIR_RES <- file.path("outputs", "resumenes")

for (d in c(DIR_DATOS, DIR_CRUDOS, DIR_EXTERNOS, DIR_PROCESADOS, DIR_MODELOS,
            DIR_FIG, DIR_TAB, DIR_RES)) {
  dir.create(d, recursive = TRUE, showWarnings = FALSE)
}

# ---- Semilla y paralelismo ----------------------------------------------------
SEMILLA <- 2026
N_HILOS <- parallel::detectCores()
N_HILOS <- if (is.na(N_HILOS)) 2L else max(1L, N_HILOS - 1L)

# ---- Clasificación de las variables originales del SIH-RD ---------------------

# Proxies monetarios del costo: contienen el valor pagado, una parte de él o el
# mismo valor en otra moneda. Nunca entran al modelo final.
PROXIES_COSTO <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                   "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                   "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
                   "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
                   "TOT_PT_SP")

# Cantidades cobradas (diarias pagadas). Registran lo facturado, no lo clínico.
CANTIDADES_FACTURADAS <- c("QT_DIARIAS", "DIAR_ACOM")

# Identificadores, documentos y texto libre.
IDENTIFICADORES <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
                     "SEQUENCIA", "REMESSA", "CEP", "INSC_PN", "SEQ_AIH5",
                     "NUM_PROC", "AUD_JUST", "SIS_JUST")

# Campos que solo se diligencian en esterilización o gestación (no aplican a
# una enfermedad masculina).
SOLO_PLANIF_GESTACION <- c("NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2",
                           "GESTRISCO", "CID_NOTIF", "IND_VDRL")

# Campos administrativos del flujo de facturación.
ADMINISTRATIVAS <- c("UF_ZI", "RUBRICA", "GESTOR_COD", "GESTOR_TP", "GESTOR_DT",
                     "FONTE_ORC", "HOMONIMO", "NATUREZA")

# Campos de uso muy específico o que describen el desenlace de forma redundante.
CAMPOS_ESPECIFICOS <- c("CBOR", "CNAER", "VINCPREV", "ETNIA", "NACIONAL",
                        "CID_ASSO", "CID_MORTE", "DIAG_SECUN",
                        paste0("TPDISEC", 1:9),
                        "UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL",
                        "UTI_INT_IN", "UTI_INT_AN", "UTI_INT_AL")

# Variables originales que se usan para construir otras.
INSUMOS <- c("DIAG_PRINC", "IDADE", "COD_IDADE", "NASC", "DT_INTER", "DT_SAIDA",
             "DIAS_PERM", "MUNIC_RES", "MUNIC_MOV", paste0("DIAGSEC", 1:9),
             "SEXO", "IDENT", "ANO_CMPT", "MES_CMPT", "PROC_SOLIC", "PROC_REA",
             "UTI_MES_TO", "UTI_INT_TO", "MARCA_UTI", "MARCA_UCI", "CNES",
             "COBRANCA", "MORTE")

# ---- Variables del modelo ------------------------------------------------------

# Información disponible al momento del ingreso.
FEATURES_INGRESO <- c(
  # paciente
  "edad_anios", "raza_cor", "region_res", "fuera_municipio", "fuera_uf",
  "log_pop_mun_res",
  # hospital y municipio del hospital
  "cnes", "uf_hosp", "region_hosp", "nat_jur_grupo", "gestao", "regct",
  "tipo_unidad", "camas_total", "camas_complementarias", "volumen_hosp",
  "log_pop_mun_hosp",
  # internación al ingreso
  "car_int", "espec", "proc_solic", "mes_inter", "dia_semana_inter",
  "anio_cmpt"
)

# Información disponible al alta (modelo final): lo anterior + lo que ocurrió
# durante la internación. Ninguna de estas variables contiene dinero.
FEATURES_ALTA <- c(
  FEATURES_INGRESO,
  "proc_rea", "subgrupo_proc", "proc_quirurgico", "cambio_proc", "complex",
  "financ", "faec_tp", "estancia_dias", "dias_uci", "dias_ui", "uso_uci",
  "marca_uti", "n_diag_sec", "dx_hta", "dx_diabetes", "dx_renal",
  "dx_retencion", "dx_litiasis", "dx_itu", "morte", "cobranca_grupo",
  "infehosp"
)

# Variables derivadas del procedimiento realizado (para el análisis de proxies).
VARS_PROCEDIMIENTO <- c("proc_rea", "subgrupo_proc", "proc_quirurgico",
                        "cambio_proc", "complex", "financ", "faec_tp")

CATEGORICAS <- c("raza_cor", "region_res", "cnes", "uf_hosp", "region_hosp",
                 "nat_jur_grupo", "gestao", "regct", "tipo_unidad", "car_int",
                 "espec", "proc_solic", "dia_semana_inter", "proc_rea",
                 "subgrupo_proc", "complex", "financ", "faec_tp", "marca_uti",
                 "cobranca_grupo", "infehosp")

# Variables del modelo lineal (versión reducida para evitar colinealidad).
FEATURES_LM <- c("edad_anios", "raza_cor", "fuera_municipio", "uf_hosp",
                 "nat_jur_grupo", "tipo_unidad", "volumen_hosp", "car_int",
                 "espec", "proc_rea", "financ", "estancia_dias", "dias_uci",
                 "uso_uci", "n_diag_sec", "morte", "cobranca_grupo",
                 "anio_cmpt")

source(file.path("R", "funciones.R"))
