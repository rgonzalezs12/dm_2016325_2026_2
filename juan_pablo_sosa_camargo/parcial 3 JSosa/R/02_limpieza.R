# =============================================================================
# 02_limpieza.R — Calidad de datos, limpieza y construcción de variables
# -----------------------------------------------------------------------------
# Entrada : data/dengue_sih_rd_2024_2025.rds   (01_descarga.R)
#           data/log_descarga.csv
#           data/aux/*.rds                      (01b_fuentes_adicionales.R)
# Salida  : data/dengue_limpio.rds
#           output/tablas/*.csv  (completitud, perfil de columnas, decisiones)
# =============================================================================

source("R/00_utils.R")
dir.create("output/tablas", recursive = TRUE, showWarnings = FALSE)
tab <- function(x, nombre) fwrite(x, file.path("output/tablas", paste0(nombre, ".csv")))
calidad <- list()   # registro de decisiones con número de filas afectadas

raw <- readRDS("data/dengue_sih_rd_2024_2025.rds")
setDT(raw)
# Los campos de texto libre (AUD_JUST, SIS_JUST) vienen en latin-1
for (v in names(raw)) if (is.character(raw[[v]]) && !all(validUTF8(raw[[v]])))
  set(raw, j = v, value = iconv(raw[[v]], from = "latin1", to = "UTF-8"))
calidad$filas_descargadas <- nrow(raw)

# -----------------------------------------------------------------------------
# 1. Completitud: 27 UF x 24 meses
# -----------------------------------------------------------------------------
lg <- unique(fread("data/log_descarga.csv")[estado == "ok"], by = "archivo")
compl <- dcast(lg, uf ~ sprintf("%d-%02d", ano, mes), value.var = "n_dengue")
tab(lg[, .(archivo, uf, ano, mes, n_total, n_dengue)], "completitud_archivos")
tab(compl, "completitud_dengue_uf_mes")
calidad$archivos_ok <- nrow(lg)
calidad$internaciones_sih_total <- sum(lg$n_total)

# -----------------------------------------------------------------------------
# 2. Perfil de columnas: vacías, constantes, identificadores
# -----------------------------------------------------------------------------
dicc <- fread("diccionario_sih_rd.csv", encoding = "UTF-8")
perfil <- rbindlist(lapply(setdiff(names(raw), "ARCHIVO"), function(v) {
  x <- raw[[v]]
  data.table(variable = v,
             pct_vacio = round(100 * mean(es_vacio(x)), 2),
             n_distintos = uniqueN(x[!es_vacio(x)]),
             n_valores = uniqueN(x),          # incluye el 0 (p. ej. MORTE 0/1)
             valor_mas_frecuente = names(sort(table(x, useNA = "ifany"),
                                              decreasing = TRUE))[1])
}))
perfil <- merge(perfil, dicc[, .(variable, grupo, descripcion)], by = "variable",
                all.x = TRUE, sort = FALSE)
IDENTIFICADORES <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
                     "CEP", "SEQUENCIA", "REMESSA", "NUM_PROC", "INSC_PN",
                     "SEQ_AIH5", "AUD_JUST", "SIS_JUST")
perfil[, clasificacion := fcase(
  variable %in% IDENTIFICADORES, "Identificador / gestión",
  pct_vacio >= 99, "Vacía (>= 99 % vacío o cero)",
  n_valores <= 1, "Constante",
  default = "Informativa")]
tab(perfil[order(clasificacion, -pct_vacio)], "perfil_columnas")

# -----------------------------------------------------------------------------
# 3. Población de estudio: DIAG_PRINC en A90-A91
# -----------------------------------------------------------------------------
calidad$cid_descargados <- raw[, .N, by = .(cid = substr(DIAG_PRINC, 1, 3))]
d <- raw[substr(DIAG_PRINC, 1, 3) %in% c("A90", "A91")]
calidad$filas_poblacion <- nrow(d)
rm(raw); invisible(gc())

num_vars <- c("IDADE","DIAS_PERM","QT_DIARIAS","UTI_MES_TO","UTI_INT_TO",
              "DIAR_ACOM","VAL_TOT","VAL_SH","VAL_SP","VAL_SADT","VAL_RN",
              "VAL_ACOMP","VAL_ORTP","VAL_SANGUE","VAL_SADTSR","VAL_TRANSP",
              "VAL_OBSANG","VAL_PED1AC","VAL_UTI","US_TOT","VAL_SH_FED",
              "VAL_SP_FED","VAL_SH_GES","VAL_SP_GES","VAL_UCI","ANO_CMPT","MES_CMPT")
num_vars <- intersect(num_vars, names(d))
d[, (num_vars) := lapply(.SD, as.numeric), .SDcols = num_vars]

# -----------------------------------------------------------------------------
# 4. Registros repetidos de N_AIH
# -----------------------------------------------------------------------------
cols_contenido <- setdiff(names(d), "ARCHIVO")
calidad$duplicados_exactos <- sum(duplicated(d, by = cols_contenido))
d <- unique(d, by = cols_contenido)

rep_aih <- d[, .N, by = N_AIH][N > 1]
calidad$aih_repetidas <- nrow(rep_aih)
calidad$filas_aih_repetidas <- sum(rep_aih$N)
calidad$ident_en_repetidas <- d[N_AIH %in% rep_aih$N_AIH, .N, by = IDENT]
tab(d[N_AIH %in% rep_aih$N_AIH][order(N_AIH, ANO_CMPT, MES_CMPT),
      .(N_AIH, IDENT, ANO_CMPT, MES_CMPT, DT_INTER, DT_SAIDA, DIAS_PERM,
        VAL_TOT, CNES, PROC_REA)][1:min(.N, 200)], "ejemplos_aih_repetidas")

# Decisión: una internación = un N_AIH. Si la AIH aparece en varias
# competencias (continuación / larga permanencia o reprocesamiento con montos
# complementarios), el costo final es la SUMA de los valores pagados, la fecha
# de salida es la última y las demás características se toman del registro
# principal (IDENT = 1; si no existe, el de la competencia más antigua).
val_cols <- grep("^VAL_|^US_TOT$", names(d), value = TRUE)
sum_cols <- c(val_cols, "UTI_MES_TO", "UTI_INT_TO", "DIAR_ACOM", "QT_DIARIAS")
sum_cols <- intersect(sum_cols, names(d))
setorder(d, N_AIH, IDENT, ANO_CMPT, MES_CMPT)
d[, n_registros := 1L]
if (nrow(rep_aih) > 0) {
  sumas <- d[N_AIH %in% rep_aih$N_AIH,
             c(lapply(.SD, sum, na.rm = TRUE),
               list(DT_SAIDA_MAX = max(DT_SAIDA), n_registros = .N)),
             by = N_AIH, .SDcols = sum_cols]
  d <- d[!duplicated(N_AIH)]
  d[sumas, on = "N_AIH", (c(sum_cols, "n_registros")) := mget(paste0("i.", c(sum_cols, "n_registros")))]
  d[sumas, on = "N_AIH", DT_SAIDA := i.DT_SAIDA_MAX]
}
calidad$filas_tras_dedup <- nrow(d)

# -----------------------------------------------------------------------------
# 5. Edad, fechas y estancia
# -----------------------------------------------------------------------------
d[, edad := edad_en_anios(IDADE, COD_IDADE)]
calidad$cod_idade <- d[, .N, by = COD_IDADE]
calidad$edad_na <- d[is.na(edad), .N]

d[, dt_inter := as.IDate(DT_INTER, format = "%Y%m%d")]
d[, dt_saida := as.IDate(DT_SAIDA, format = "%Y%m%d")]
d[, dias_calc := as.integer(dt_saida - dt_inter)]
calidad$fechas_na <- d[is.na(dt_inter) | is.na(dt_saida), .N]
calidad$salida_antes_ingreso <- d[dias_calc < 0, .N]
calidad$dias_perm_difiere <- d[!is.na(dias_calc) & dias_calc != DIAS_PERM, .N]
calidad$dias_dif_tabla <- d[!is.na(dias_calc), .N, by = .(dif = pmin(pmax(DIAS_PERM - dias_calc, -3), 3))]
calidad$inter_antes_2024 <- d[year(dt_inter) < 2024, .N]
# Decisión: se eliminan fechas inválidas o salida < ingreso. Para las AIH
# repetidas se recalcula la estancia con las fechas (la suma de varias AIH
# hace que DIAS_PERM del registro principal sea incompleto); en los demás
# casos se conserva DIAS_PERM, que es lo que se usa para la cobranza.
d <- d[!is.na(dt_inter) & !is.na(dt_saida) & dias_calc >= 0]
# Coherencia UCI: la diaria de UCI cuenta el día de entrada y el de salida,
# por eso UTI_MES_TO puede superar a DIAS_PERM en exactamente 1 día.
calidad$uci_n <- d[as.numeric(UTI_MES_TO) > 0 | !(MARCA_UTI %in% c("00", "", NA)), .N]
calidad$uci_dias_mas1 <- d[as.numeric(UTI_MES_TO) == DIAS_PERM + 1, .N]
calidad$uci_dias_mas2 <- d[as.numeric(UTI_MES_TO) > DIAS_PERM + 1, .N]
calidad$uci_sin_dias <- d[as.numeric(UTI_MES_TO) == 0 & !(MARCA_UTI %in% c("00", "", NA)), .N]
d[n_registros > 1, DIAS_PERM := dias_calc]

# -----------------------------------------------------------------------------
# 6. Costos nulos y extremos
# -----------------------------------------------------------------------------
calidad$val_tot_cero <- d[is.na(VAL_TOT) | VAL_TOT <= 0, .N]
d <- d[!is.na(VAL_TOT) & VAL_TOT > 0]
q <- quantile(d$VAL_TOT, c(.25, .5, .75, .99, .999))
iqr <- q[3] - q[1]
calidad$cuantiles_val_tot <- q
calidad$extremos_tukey <- d[VAL_TOT > q[3] + 3 * iqr, .N]
d[, extremo := VAL_TOT > q[3] + 3 * iqr]
# Decisión: los extremos NO se eliminan: son internaciones reales (UCI,
# estancias largas) y el modelo debe aprender de ellas. Se marcan y se
# analizan; el modelo se entrena en escala logarítmica, que reduce su
# influencia sin descartarlas.

# -----------------------------------------------------------------------------
# 7. Construcción de variables
# -----------------------------------------------------------------------------
d[, `:=`(
  anio_cmpt     = as.integer(ANO_CMPT),
  mes_cmpt      = as.integer(MES_CMPT),
  anio_inter    = year(dt_inter),
  mes_inter     = month(dt_inter),
  dia_semana    = factor(weekdays(dt_inter, abbreviate = FALSE)),
  fin_semana    = wday(dt_inter) %in% c(1, 7),
  sexo          = decodificar(SEXO, SEXO_MAP),
  raza          = decodificar(RACA_COR, RACA_MAP),
  car_int       = decodificar(CAR_INT, CAR_INT_MAP),
  espec         = decodificar(ESPEC, ESPEC_MAP),
  complejidad   = decodificar(COMPLEX, COMPLEX_MAP),
  financ        = decodificar(FINANC, FINANC_MAP),
  gestion       = decodificar(GESTAO, GESTAO_MAP),
  nat_jur       = decodificar(substr(NAT_JUR, 1, 1), NAT_JUR_GRUPO),
  desenlace     = decodificar(substr(COBRANCA, 1, 1), COBRANCA_GRUPO),
  muerte        = MORTE == "1",
  cid3          = substr(DIAG_PRINC, 1, 3),
  cid4          = DIAG_PRINC,
  proc_solic    = PROC_SOLIC,
  proc_rea      = PROC_REA,
  cambio_proc   = PROC_SOLIC != PROC_REA,
  uf_hosp       = unname(UF_COD[substr(MUNIC_MOV, 1, 2)]),
  uf_res        = unname(UF_COD[substr(MUNIC_RES, 1, 2)]),
  region_hosp   = unname(REGION_COD[substr(MUNIC_MOV, 1, 1)]),
  fuera_mun     = MUNIC_RES != MUNIC_MOV,
  fuera_uf      = substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2),
  uso_uci       = UTI_MES_TO > 0 | !(MARCA_UTI %in% c("00", "", NA)),
  dias_uci      = UTI_MES_TO,
  dias_perm     = DIAS_PERM,
  diarias_acomp = DIAR_ACOM
)]
d[, grupo_edad := cut(edad, c(-Inf, 1, 5, 15, 30, 45, 60, 75, Inf), right = FALSE,
                      labels = c("<1","1-4","5-14","15-29","30-44","45-59","60-74","75+"))]

# Diagnósticos secundarios (DIAGSEC1..9; DIAG_SECUN es el campo antiguo)
sec_cols <- intersect(paste0("DIAGSEC", 1:9), names(d))
d[, n_diag_sec := rowSums(!sapply(.SD, es_vacio)), .SDcols = sec_cols]
d[, diag_sec1 := fifelse(es_vacio(DIAGSEC1), DIAG_SECUN, DIAGSEC1)]
d[es_vacio(diag_sec1), diag_sec1 := NA_character_]
d[, tiene_diag_sec := !is.na(diag_sec1)]
d[, cap_diag_sec := fifelse(is.na(diag_sec1), "Sin diagnóstico secundario",
                            capitulo_cie10(diag_sec1))]

# Volumen de internaciones por dengue del hospital (experiencia/escala)
d[, vol_hosp := .N, by = CNES]
d[, vol_hosp_mes := .N, by = .(CNES, anio_cmpt, mes_cmpt)]

# --- Integración CNES (camas, UCI, tipo de unidad) ---------------------------
if (file.exists("data/aux/cnes_camas.rds")) {
  camas <- readRDS("data/aux/cnes_camas.rds")
  d <- merge(d, camas, by = "CNES", all.x = TRUE)
  d[, tiene_uci_hosp := camas_uci > 0]
}
if (file.exists("data/aux/cnes_establecimientos.rds")) {
  st <- readRDS("data/aux/cnes_establecimientos.rds")[, .(CNES, TP_UNID, ESFERA_A)]
  d <- merge(d, st, by = "CNES", all.x = TRUE)
  d[, tipo_unidad := decodificar(TP_UNID, TP_UNID_MAP)]
}
# --- Integración IBGE (población del municipio de residencia y del hospital)
if (file.exists("data/aux/ibge_poblacion_2022.rds")) {
  pop <- readRDS("data/aux/ibge_poblacion_2022.rds")
  d[pop, on = c(MUNIC_RES = "cod_mun6"), pob_mun_res := i.poblacion]
  d[pop, on = c(MUNIC_MOV = "cod_mun6"), pob_mun_hosp := i.poblacion]
}

# Variables finales -----------------------------------------------------------
saveRDS(d, "data/dengue_limpio.rds", compress = "xz")
saveRDS(calidad, "output/tablas/calidad.rds")
cat("Filas finales:", nrow(d), "\n")
str(calidad[sapply(calidad, length) == 1])
