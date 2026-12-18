# ==============================================================================
# Taller 3 - Mineria de Datos (2016325)
# Script 02: Calidad de datos, limpieza, decodificacion DATASUS/SIGTAP/CIE-10,
#            integracion externa (CNES-ST, CNES-LT, IBGE), ingenieria de
#            variables y auditoria cuantitativa de variables proxy
# ==============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(dplyr)
  library(stringr)
  library(lubridate)
  library(microdatasus)
  library(xgboost)
})

get_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/")))
  }
  return(getwd())
}

BASE_DIR    <- get_script_dir()
DATA_DIR    <- file.path(BASE_DIR, "data")
OUT_TAB_DIR <- file.path(BASE_DIR, "output", "tablas")
OUT_FIG_DIR <- file.path(BASE_DIR, "output", "figuras")
dir.create(OUT_TAB_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG_DIR, recursive = TRUE, showWarnings = FALSE)

# Helper para normalizar codigos numericos con ceros a la izquierda
norm_cod <- function(x) {
  z <- trimws(as.character(x))
  z[z == "" | z == "NA"] <- NA_character_
  sub("^0+([0-9]+)$", "\\1", z)
}

# Helper para distancia Haversine en kilometros
haversine_km <- function(lat1, lon1, lat2, lon2) {
  rad <- pi / 180
  dlat <- (lat2 - lat1) * rad
  dlon <- (lon2 - lon1) * rad
  a <- sin(dlat / 2)^2 + cos(lat1 * rad) * cos(lat2 * rad) * sin(dlon / 2)^2
  6371 * 2 * asin(pmin(1, sqrt(pmax(0, a))))
}

# Helper para capitulo CIE-10 a partir de un codigo
cid10_capitulo <- function(cod) {
  c1 <- toupper(substr(trimws(as.character(cod)), 1, 1))
  c3 <- suppressWarnings(as.integer(substr(trimws(as.character(cod)), 2, 3)))
  fifelse(is.na(c1) | c1 == "", "Sin diagnostico secundario",
  fifelse(c1 %in% c("A", "B"), "Infecciosas (A00-B99)",
  fifelse(c1 == "C" | (c1 == "D" & !is.na(c3) & c3 <= 48), "Neoplasias (C00-D48)",
  fifelse(c1 == "D" & !is.na(c3) & c3 >= 50, "Sangre y anemias (D50-D89)",
  fifelse(c1 == "E", "Endocrinas y metabolicas (E00-E90)",
  fifelse(c1 == "F", "Trastornos mentales (F00-F99)",
  fifelse(c1 == "G", "Sistema nervioso (G00-G99)",
  fifelse(c1 == "I", "Sistema circulatorio (I00-I99)",
  fifelse(c1 == "J", "Sistema respiratorio (J00-J99)",
  fifelse(c1 == "K", "Sistema digestivo (K00-K93)",
  fifelse(c1 == "N", "Sistema genitourinario (N00-N99)",
  fifelse(c1 == "O", "Embarazo y puerperio (O00-O99)",
  fifelse(c1 %in% c("R", "S", "T"), "Sintomas, lesiones y complicaciones (R00-T98)",
  fifelse(c1 == "Z", "Factores de estado de salud (Z00-Z99)",
          "Otros capitulos"))))))))))))))
}

# ==============================================================================
# 1. CARGA DE DATOS CRUDOS Y DICCIONARIO
# ==============================================================================
cat("======================================================================\n")
cat("1. CARGANDO BASE CRUDA SIH-RD D25 (2024-2025)\n")
cat("======================================================================\n")

raw <- as.data.table(readRDS(file.path(DATA_DIR, "sih_d25_raw_2024_2025.rds")))
# Sanitizar codificacion Latin-1/CP1252 proveniente de archivos DBF/DBC del DATASUS a UTF-8 valido
for (col in names(raw)) {
  if (is.character(raw[[col]])) {
    set(raw, j = col, value = stringi::stri_enc_toutf8(raw[[col]], is_unknown_8bit = TRUE, validate = TRUE))
  }
}
n_raw <- nrow(raw)
cat(sprintf("Registros crudos cargados: %s filas x %d columnas\n",
            format(n_raw, big.mark = ","), ncol(raw)))

# Cargar diccionario oficial
ruta_dic_local <- file.path(BASE_DIR, "diccionario_sih_rd.csv")
ruta_dic_padre <- file.path(dirname(BASE_DIR), "diccionario_sih_rd.csv")
ruta_dic <- if (file.exists(ruta_dic_local)) ruta_dic_local else ruta_dic_padre
dic <- if (file.exists(ruta_dic)) fread(ruta_dic, encoding = "UTF-8") else NULL

# ==============================================================================
# 2. AUDITORIA COMPLETA DE LAS 114 VARIABLES DEL SIH-RD (Seccion 4.1)
# ==============================================================================
cat("\n======================================================================\n")
cat("2. AUDITORIA DE LAS VARIABLES DEL ARCHIVO SIH-RD\n")
cat("======================================================================\n")

vars_proxy_monetarias <- c(
  "VAL_SH", "VAL_SP", "US_TOT", "VAL_UTI", "VAL_UCI",
  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
  "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "TOT_PT_SP"
)
vars_identificadores <- c(
  "N_AIH", "CGC_HOSP", "CNPJ_MANT", "SEQUENCIA", "REMESSA", "CEP",
  "AUD_JUST", "SIS_JUST", "CPF_AUT", "GESTOR_CPF", "GESTOR_DT",
  "NUM_PROC", "INSC_PN", "source", "uf_archivo", "anio_archivo", "mes_archivo"
)
vars_solo_gest_ester <- c(
  "IND_VDRL", "NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2",
  "GESTRISCO", "CID_NOTIF", "HOMONIMO"
)

aud_vars <- rbindlist(lapply(names(raw), function(v) {
  x <- trimws(as.character(raw[[v]]))
  es_vacio <- is.na(x) | x == "" | x == "NA"
  x_val <- x[!es_vacio]
  n_uniq <- length(unique(x_val))
  if (length(x_val) > 0) {
    tb <- sort(table(x_val), decreasing = TRUE)
    top_val <- names(tb)[1]
    top_pct <- 100 * as.numeric(tb[1]) / length(x)
  } else {
    top_val <- NA_character_
    top_pct <- 100.0
  }
  pct_vac <- 100 * mean(es_vacio)
  es_cero_const <- (n_uniq == 1 && !is.na(top_val) && top_val %in% c("0", "0.0", "0.00", "00", "0000", "00000000"))

  clasif <- if (v == "VAL_TOT") {
    "Variable objetivo"
  } else if (v %in% vars_proxy_monetarias) {
    if (pct_vac > 99 || es_cero_const) "Proxy monetario (descontinuada/vacia)" else "Proxy monetario (ELIMINAR)"
  } else if (pct_vac >= 99.5) {
    "Vacia (>=99.5% NA/vacio)"
  } else if (n_uniq <= 1 || es_cero_const) {
    "Constante (1 solo valor)"
  } else if (v %in% vars_identificadores) {
    "Identificador / gestion"
  } else if (v %in% vars_solo_gest_ester) {
    "Especifica gestacion/esterilizacion"
  } else {
    "Candidata valida"
  }

  data.table(
    variable = v,
    n_vacio = sum(es_vacio),
    pct_vacio = round(pct_vac, 2),
    n_unicos = n_uniq,
    valor_top = substr(ifelse(is.na(top_val), "", top_val), 1, 30),
    pct_top = round(top_pct, 2),
    clasificacion = clasif
  )
}))

if (!is.null(dic)) {
  aud_vars <- merge(aud_vars, dic, by = "variable", all.x = TRUE, sort = FALSE)
}
fwrite(aud_vars, file.path(OUT_TAB_DIR, "auditoria_variables_sih.csv"))
print(aud_vars[, .N, by = clasificacion])

# ==============================================================================
# 3. CONVERSION DE TIPOS, VERIFICACION DE EDAD, FECHAS, DUPLICADOS Y COSTOS
# ==============================================================================
cat("\n======================================================================\n")
cat("3. VERIFICACION DE CALIDAD Y LIMPIEZA DE REGISTROS\n")
cat("======================================================================\n")

dt <- copy(raw)

# Numericos basicos
num_cols <- c(
  "ANO_CMPT", "MES_CMPT", "IDADE", "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM",
  "UTI_MES_TO", "UTI_INT_TO", "VAL_TOT", "VAL_SH", "VAL_SP", "US_TOT",
  "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR",
  "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "TOT_PT_SP", "MORTE"
)
for (col in intersect(num_cols, names(dt))) {
  dt[, (col) := suppressWarnings(as.numeric(trimws(get(col))))]
}

# Normalizar campos clave de texto
dt[, DIAG_PRINC := toupper(trimws(DIAG_PRINC))]
dt[, PROC_REA   := sprintf("%010s", trimws(PROC_REA))]
dt[, PROC_SOLIC := sprintf("%010s", trimws(PROC_SOLIC))]
dt[, CNES       := sprintf("%07s", gsub("\\D", "", trimws(CNES)))]
dt[, MUNIC_MOV  := substr(gsub("\\D", "", trimws(MUNIC_MOV)), 1, 6)]
dt[, MUNIC_RES  := substr(gsub("\\D", "", trimws(MUNIC_RES)), 1, 6)]
dt[, N_AIH      := trimws(N_AIH)]
dt[, COD_IDADE_N := norm_cod(COD_IDADE)]
dt[, IDENT_N     := norm_cod(IDENT)]
dt[, REGCT_N     := norm_cod(REGCT)]
dt[, SEXO_N      := norm_cod(SEXO)]

# 3.1 Edad estandarizada a anios (IDADE + COD_IDADE) y cruce con NASC
dt[, DT_INTER_D := as.Date(trimws(DT_INTER), format = "%Y%m%d")]
dt[, DT_SAIDA_D := as.Date(trimws(DT_SAIDA), format = "%Y%m%d")]
dt[, NASC_D     := as.Date(trimws(NASC), format = "%Y%m%d")]

dt[, EDAD_ANIOS := fcase(
  COD_IDADE_N == "2", IDADE / 365.25,
  COD_IDADE_N == "3", IDADE / 12,
  COD_IDADE_N == "4", IDADE,
  COD_IDADE_N == "5", 100 + IDADE,
  default = NA_real_
)]
dt[, EDAD_POR_NASC := as.numeric(DT_INTER_D - NASC_D) / 365.25]
dt[, DIFF_EDAD := abs(EDAD_ANIOS - EDAD_POR_NASC)]

aud_edad <- dt[, .(
  n = .N,
  edad_min = round(min(EDAD_ANIOS, na.rm = TRUE), 2),
  edad_mediana = round(median(EDAD_ANIOS, na.rm = TRUE), 2),
  edad_max = round(max(EDAD_ANIOS, na.rm = TRUE), 2),
  n_diff_nasc_gt2 = sum(DIFF_EDAD > 2, na.rm = TRUE)
), by = .(COD_IDADE = COD_IDADE_N)]
fwrite(aud_edad, file.path(OUT_TAB_DIR, "auditoria_edad_cod_idade.csv"))
cat("\nAuditoria COD_IDADE:\n")
print(aud_edad)

# Si EDAD_ANIOS es NA o incongruente con NASC pero EDAD_POR_NASC esta en rango valido [10, 105], rescatar
n_edad_menor10 <- sum(dt$EDAD_ANIOS < 10, na.rm = TRUE)
n_edad_mayor105 <- sum(dt$EDAD_ANIOS > 105, na.rm = TRUE)
n_edad_na <- sum(is.na(dt$EDAD_ANIOS))
cat(sprintf("Edades <10 anios: %d | >105 anios: %d | NA: %d\n",
            n_edad_menor10, n_edad_mayor105, n_edad_na))

# 3.2 Auditoria de SEXO en patologia uterina (D25)
aud_sexo <- dt[, .(
  n = .N,
  pct = round(100 * .N / nrow(dt), 4),
  val_tot_mediana = round(median(VAL_TOT, na.rm = TRUE), 2)
), by = .(SEXO_COD = SEXO_N)]
fwrite(aud_sexo, file.path(OUT_TAB_DIR, "auditoria_sexo.csv"))
cat("\nAuditoria SEXO (patologia uterina D25):\n")
print(aud_sexo)

# 3.3 Coherencia DT_INTER, DT_SAIDA, DIAS_PERM y QT_DIARIAS
dt[, DIAS_CALC := as.numeric(DT_SAIDA_D - DT_INTER_D)]
dt[, DIFF_DIAS_PERM := DIAS_PERM - DIAS_CALC]

aud_fechas <- data.table(
  indicador = c(
    "Total registros crudos",
    "DT_INTER faltante o invalida",
    "DT_SAIDA faltante o invalida",
    "DT_SAIDA < DT_INTER (duracion negativa)",
    "DIAS_PERM == DIAS_CALC (coincidencia exacta)",
    "|DIAS_PERM - DIAS_CALC| == 1 dia",
    "|DIAS_PERM - DIAS_CALC| > 1 dia",
    "DIAS_PERM > 30 dias",
    "DT_INTER anterior a 2024-01-01 (ingreso 2023 procesado en 2024)",
    "QT_DIARIAS == DIAS_PERM",
    "QT_DIARIAS != DIAS_PERM"
  ),
  n = c(
    nrow(dt),
    sum(is.na(dt$DT_INTER_D)),
    sum(is.na(dt$DT_SAIDA_D)),
    sum(dt$DIAS_CALC < 0, na.rm = TRUE),
    sum(dt$DIAS_PERM == dt$DIAS_CALC, na.rm = TRUE),
    sum(abs(dt$DIFF_DIAS_PERM) == 1, na.rm = TRUE),
    sum(abs(dt$DIFF_DIAS_PERM) > 1, na.rm = TRUE),
    sum(dt$DIAS_PERM > 30, na.rm = TRUE),
    sum(dt$DT_INTER_D < as.Date("2024-01-01"), na.rm = TRUE),
    sum(dt$QT_DIARIAS == dt$DIAS_PERM, na.rm = TRUE),
    sum(dt$QT_DIARIAS != dt$DIAS_PERM, na.rm = TRUE)
  )
)
aud_fechas[, pct := round(100 * n / nrow(dt), 3)]
fwrite(aud_fechas, file.path(OUT_TAB_DIR, "auditoria_fechas_permanencia.csv"))
cat("\nAuditoria de fechas y permanencia:\n")
print(aud_fechas)

# 3.4 Auditoria de duplicados en N_AIH (IDENT 1, 3, 5)
n_aih_unicos <- uniqueN(dt$N_AIH)
n_aih_duplicados_filas <- nrow(dt) - n_aih_unicos
dup_counts <- dt[, .N, by = N_AIH]
aih_rep_ids <- dup_counts[N > 1, N_AIH]

aud_aih <- dt[N_AIH %in% aih_rep_ids, .(
  n_filas = .N,
  n_aih_distintos = uniqueN(N_AIH),
  val_tot_medio = round(mean(VAL_TOT, na.rm = TRUE), 2)
), by = .(IDENT = IDENT_N)]
fwrite(aud_aih, file.path(OUT_TAB_DIR, "auditoria_duplicados_n_aih.csv"))
cat(sprintf("\nN_AIH unicos: %s | Filas con N_AIH repetido: %s (IDs repetidos: %s)\n",
            format(n_aih_unicos, big.mark = ","),
            format(n_aih_duplicados_filas, big.mark = ","),
            format(length(aih_rep_ids), big.mark = ",")))
if (nrow(aud_aih) > 0) print(aud_aih)

# 3.5 Auditoria de costos nulos (VAL_TOT <= 0) y regla contractual REGCT
dt[, ES_COSTO_CERO := is.na(VAL_TOT) | VAL_TOT <= 0]
aud_cero <- dt[, .(
  n_total = .N,
  n_costo_cero = sum(ES_COSTO_CERO),
  pct_costo_cero = round(100 * mean(ES_COSTO_CERO), 2),
  val_tot_mediana = round(median(VAL_TOT, na.rm = TRUE), 2)
), by = .(REGCT = ifelse(is.na(REGCT_N) | REGCT_N == "0", "0 - Sin regla contractual", REGCT_N))]
setorder(aud_cero, -n_costo_cero)
fwrite(aud_cero, file.path(OUT_TAB_DIR, "auditoria_costos_cero_regct.csv"))
cat("\nAuditoria VAL_TOT == 0 vs REGCT (top 10):\n")
print(head(aud_cero, 10))

# ==============================================================================
# 4. APLICACION DE REGLAS DE LIMPIEZA DOCUMENTADAS
# ==============================================================================
cat("\n======================================================================\n")
cat("4. APLICANDO REGLAS DE LIMPIEZA Y DEDUPLICACION\n")
cat("======================================================================\n")

flujo <- list()
flujo[[1]] <- data.table(paso = "1. Registros crudos SIH-RD D25 (2024-2025)", n = nrow(dt), eliminados = 0L)

# Paso 2: Eliminar duplicados exactos de fila (si hubiera)
n_prev <- nrow(dt)
dt <- unique(dt)
flujo[[2]] <- data.table(paso = "2. Tras eliminar filas exactamente duplicadas", n = nrow(dt), eliminados = n_prev - nrow(dt))

# Paso 3: Consolidar N_AIH repetidos (continuaciones / larga permanencia IDENT 5 o refacturaciones)
# Si un mismo N_AIH aparece en multiples registros, se consolida al episodio de internacion
# sumando costos y dias de permanencia/UCI, y conservando atributos de la AIH principal (menor DT_INTER / IDENT=1)
n_prev <- nrow(dt)
if (uniqueN(dt$N_AIH) < nrow(dt)) {
  dt[, ord_ident := fifelse(IDENT_N == "1", 1L, fifelse(IDENT_N == "3", 2L, 3L))]
  setorder(dt, N_AIH, ord_ident, DT_INTER_D, ANO_CMPT, MES_CMPT)

  # Separar N_AIH unicos vs repetidos para velocidad
  rep_set <- dt[, .N, by = N_AIH][N > 1, N_AIH]
  dt_unq <- dt[!N_AIH %in% rep_set]
  dt_rep <- dt[N_AIH %in% rep_set]

  # Para repetidos: mantener primera fila como base y sumar variables aditivas de costo/estancia
  dt_rep_sum <- dt_rep[, .(
    VAL_TOT_SUM    = sum(VAL_TOT, na.rm = TRUE),
    VAL_SH_SUM     = sum(VAL_SH, na.rm = TRUE),
    VAL_SP_SUM     = sum(VAL_SP, na.rm = TRUE),
    US_TOT_SUM     = sum(US_TOT, na.rm = TRUE),
    VAL_UTI_SUM    = sum(VAL_UTI, na.rm = TRUE),
    VAL_UCI_SUM    = sum(VAL_UCI, na.rm = TRUE),
    DIAS_PERM_SUM  = sum(DIAS_PERM, na.rm = TRUE),
    QT_DIARIAS_SUM = sum(QT_DIARIAS, na.rm = TRUE),
    UTI_MES_TO_SUM = sum(UTI_MES_TO, na.rm = TRUE),
    DIAR_ACOM_SUM  = sum(DIAR_ACOM, na.rm = TRUE),
    DT_INTER_MIN   = min(DT_INTER_D, na.rm = TRUE),
    DT_SAIDA_MAX   = max(DT_SAIDA_D, na.rm = TRUE),
    MORTE_MAX      = max(MORTE, na.rm = TRUE),
    N_REG_AIH      = .N
  ), by = N_AIH]

  dt_rep_first <- dt_rep[, .SD[1], by = N_AIH]
  dt_rep_cons <- merge(dt_rep_first, dt_rep_sum, by = "N_AIH")
  dt_rep_cons[, `:=`(
    VAL_TOT    = VAL_TOT_SUM,
    VAL_SH     = VAL_SH_SUM,
    VAL_SP     = VAL_SP_SUM,
    US_TOT     = US_TOT_SUM,
    VAL_UTI    = VAL_UTI_SUM,
    VAL_UCI    = VAL_UCI_SUM,
    DIAS_PERM  = DIAS_PERM_SUM,
    QT_DIARIAS = QT_DIARIAS_SUM,
    UTI_MES_TO = UTI_MES_TO_SUM,
    DIAR_ACOM  = DIAR_ACOM_SUM,
    DT_INTER_D = DT_INTER_MIN,
    DT_SAIDA_D = DT_SAIDA_MAX,
    MORTE      = MORTE_MAX
  )]
  dt_rep_cons[, grep("_SUM$|_MIN$|_MAX$", names(dt_rep_cons), value = TRUE) := NULL]

  dt_unq[, N_REG_AIH := 1L]
  dt <- rbindlist(list(dt_unq, dt_rep_cons), use.names = TRUE, fill = TRUE)
  dt[, ord_ident := NULL]
} else {
  dt[, N_REG_AIH := 1L]
}
flujo[[3]] <- data.table(paso = "3. Tras consolidar N_AIH repetidos por episodio", n = nrow(dt), eliminados = n_prev - nrow(dt))

# Paso 4: Excluir registros con fechas invertidas (DT_SAIDA < DT_INTER) o DIAS_PERM negativo
n_prev <- nrow(dt)
dt[, DIAS_CALC := as.numeric(DT_SAIDA_D - DT_INTER_D)]
dt <- dt[!(DIAS_CALC < 0 & !is.na(DIAS_CALC)) & !(DIAS_PERM < 0 & !is.na(DIAS_PERM))]
# Si DIAS_PERM es NA pero DIAS_CALC es valido, imputar con DIAS_CALC
dt[is.na(DIAS_PERM) & !is.na(DIAS_CALC) & DIAS_CALC >= 0, DIAS_PERM := DIAS_CALC]
flujo[[4]] <- data.table(paso = "4. Tras excluir fechas inconsistentes (DT_SAIDA < DT_INTER)", n = nrow(dt), eliminados = n_prev - nrow(dt))

# Paso 5: Tratar errores de registro en SEXO (Masculino en patologia uterina D25) y edad imposible (<10 o >105)
n_prev <- nrow(dt)
# Corregir edad faltante/extrema con NASC si NASC da un valor biologico valido [10, 105]
dt[(is.na(EDAD_ANIOS) | EDAD_ANIOS < 10 | EDAD_ANIOS > 105) &
     !is.na(EDAD_POR_NASC) & EDAD_POR_NASC >= 10 & EDAD_POR_NASC <= 105,
   EDAD_ANIOS := EDAD_POR_NASC]
dt <- dt[!is.na(EDAD_ANIOS) & EDAD_ANIOS >= 10 & EDAD_ANIOS <= 105]
flujo[[5]] <- data.table(paso = "5. Tras excluir edades biologicamente implausibles (<10 o >105 anios)", n = nrow(dt), eliminados = n_prev - nrow(dt))

n_prev <- nrow(dt)
# Excluir registros codificados como Masculino (error administrativo en patologia uterina D25)
dt <- dt[SEXO_N %in% c("2", "3")]
flujo[[6]] <- data.table(paso = "6. Tras excluir registros con SEXO != Femenino (error de codificacion en D25)", n = nrow(dt), eliminados = n_prev - nrow(dt))

# Paso 7: Excluir costos nulos (VAL_TOT <= 0: hospitales con REGCT sin generacion de credito / presupuesto global)
n_prev <- nrow(dt)
dt <- dt[!is.na(VAL_TOT) & VAL_TOT > 0]
flujo[[7]] <- data.table(paso = "7. Base final modelable (VAL_TOT > 0; pago por produccion SUS)", n = nrow(dt), eliminados = n_prev - nrow(dt))

flujo_dt <- rbindlist(flujo)
flujo_dt[, pct_conservado := round(100 * n / flujo_dt$n[1], 2)]
fwrite(flujo_dt, file.path(OUT_TAB_DIR, "flujo_limpieza_registros.csv"))
print(flujo_dt)

# ==============================================================================
# 5. DECODIFICACION OFICIAL DATASUS / SIGTAP / CIE-10 E INGENIERIA DE VARIABLES
# ==============================================================================
cat("\n======================================================================\n")
cat("5. DECODIFICACION Y CONSTRUCCION DE VARIABLES + CRUCE CNES E IBGE\n")
cat("======================================================================\n")

# 5.1 Subtipo clinico CIE-10 D25
dt[, SUBTIPO_D25 := fcase(
  DIAG_PRINC == "D250", "D25.0 Submucoso",
  DIAG_PRINC == "D251", "D25.1 Intramural",
  DIAG_PRINC == "D252", "D25.2 Subseroso",
  DIAG_PRINC == "D259", "D25.9 No especificado",
  DIAG_PRINC == "D25",  "D25 (sin 4o digito)",
  default = "D25 Otros"
)]

# 5.2 Decodificacion de variables categoricas DATASUS (normalizando ceros)
dt[, SEXO_DESC := "Femenino"]

raca_n <- norm_cod(dt$RACA_COR)
dt[, RACA_COR_DESC := fcase(
  raca_n == "1", "Blanca",
  raca_n == "2", "Negra",
  raca_n == "3", "Parda",
  raca_n == "4", "Amarilla",
  raca_n == "5", "Indigena",
  default = "Sin informacion"
)]

car_n <- norm_cod(dt$CAR_INT)
dt[, CAR_INT_DESC := fcase(
  car_n == "1", "Electiva",
  car_n == "2", "Urgencia",
  car_n %in% c("3", "4", "5", "6"), "Accidentes/Otras causas",
  default = "Otra/Sin informacion"
)]

espec_n <- norm_cod(dt$ESPEC)
dt[, ESPEC_DESC := fcase(
  espec_n == "1", "Quirurgica",
  espec_n == "2", "Obstetrica",
  espec_n == "3", "Clinica",
  espec_n == "7", "Pediatrica",
  espec_n == "9", "Hospital-dia quirurgico",
  default = "Otras especialidades"
)]

ident_n <- norm_cod(dt$IDENT)
dt[, IDENT_DESC := fcase(
  ident_n == "1", "Principal",
  ident_n == "3", "Continuacion",
  ident_n == "5", "Larga permanencia",
  default = "Otro"
)]

complex_n <- norm_cod(dt$COMPLEX)
dt[, COMPLEX_DESC := fcase(
  complex_n == "1", "Atencion Basica",
  complex_n == "2", "Media complejidad",
  complex_n == "3", "Alta complejidad",
  default = "Sin informacion"
)]

financ_n <- norm_cod(dt$FINANC)
dt[, FINANC_DESC := fcase(
  financ_n == "4", "FAEC (Fondo Estrategico)",
  financ_n == "5", "Incentivo MAC",
  financ_n == "6", "Media y Alta Complejidad (MAC)",
  default = "Otro financiamiento"
)]

faec_n <- norm_cod(dt$FAEC_TP)
dt[, FAEC_TP_DESC := fcase(
  is.na(faec_n) | faec_n == "", "No aplica (MAC)",
  faec_n == "40080", "FAEC 040080 - PNRF Cirugias Electivas",
  faec_n == "40066", "FAEC 040066 - Cirugias Electivas Comp. Unico",
  faec_n == "40043", "FAEC 040043 - Politica Nac. Cirugias Electivas",
  default = paste0("FAEC ", faec_n)
)]

dt[, REGCT_COD    := ifelse(is.na(REGCT_N) | REGCT_N == "0", "0000_Sin_regla", paste0("REGCT_", REGCT_N))]
dt[, UF_ZI_COD    := trimws(as.character(UF_ZI))]
dt[, GESTOR_TP_C  := ifelse(is.na(norm_cod(GESTOR_TP)), "0", norm_cod(GESTOR_TP))]
dt[, GESTOR_COD_C := ifelse(is.na(norm_cod(GESTOR_COD)), "0", norm_cod(GESTOR_COD))]
dt[, NAT_JUR_COD  := ifelse(is.na(trimws(as.character(NAT_JUR))) | trimws(as.character(NAT_JUR)) == "", "NA", trimws(as.character(NAT_JUR)))]
dt[, COBRANCA_COD := ifelse(is.na(norm_cod(COBRANCA)), "NA", norm_cod(COBRANCA))]
dt[, FONTE_ORC_C  := if ("FONTE_ORC" %in% names(dt)) ifelse(is.na(norm_cod(FONTE_ORC)), "NA_2024", paste0("FO_", norm_cod(FONTE_ORC))) else "NA_2024"]

gestao_n <- norm_cod(dt$GESTAO)
dt[, GESTAO_DESC := fcase(
  gestao_n %in% c("0", "2"), "Gestion estatal",
  gestao_n == "1", "Gestion municipal",
  default = "Otra/Sin informacion"
)]

cob_n <- norm_cod(dt$COBRANCA)
dt[, DESENLACE_DESC := fcase(
  MORTE == 1 | cob_n %in% c("41", "42", "43", "65", "66", "67"), "Obito",
  cob_n %in% c("11", "12", "15", "17", "61"), "Alta clinica",
  cob_n %in% c("14", "16", "18"), "Alta a pedido/evasion/otros",
  cob_n %in% c("21", "22", "23", "26", "27", "28"), "Permanencia/reoperacion",
  cob_n %in% c("29", "31", "32"), "Transferencia",
  cob_n == "51", "Cierre administrativo",
  default = "Otro desenlace"
)]

nat_n <- trimws(as.character(dt$NAT_JUR))
dt[, NAT_JUR_GRUPO := fcase(
  nat_n %in% c("1015", "1104", "1139", "1163"), "Publico Federal",
  nat_n %in% c("1023", "1112", "1147", "1171", "1180"), "Publico Estatal/DF",
  nat_n %in% c("1031", "1120", "1155"), "Publico Municipal",
  startsWith(nat_n, "1"), "Publico Otros",
  nat_n %in% c("3069", "3999", "3220", "3077"), "Filantropico / Sin fines de lucro",
  startsWith(nat_n, "3"), "Entidad sin fines de lucro (otros)",
  startsWith(nat_n, "2"), "Privado / Empresarial",
  default = "Sin informacion"
)]

marca_uti_n <- norm_cod(dt$MARCA_UTI)
dt[, USO_UTI := as.integer(!is.na(UTI_MES_TO) & UTI_MES_TO > 0)]
dt[, MARCA_UTI_DESC := fcase(
  marca_uti_n == "0" | is.na(marca_uti_n), "No utilizo UCI",
  marca_uti_n == "74", "UCI Adulto Tipo I",
  marca_uti_n == "75", "UCI Adulto Tipo II",
  marca_uti_n == "76", "UCI Adulto Tipo III",
  marca_uti_n == "1",  "Mas de un tipo de UCI",
  default = "Otro tipo de UCI"
)]

dt[, REGCT_SIN_CREDITO := as.integer(!is.na(REGCT_N) & REGCT_N != "0")]

# 5.3 Procedimientos SIGTAP (microdatasus::sigtab)
sig_dt <- as.data.table(microdatasus::sigtab)
sig_dt[, COD := sprintf("%010s", trimws(as.character(COD)))]
sig_dt[, nome_proced := stringi::stri_enc_toutf8(as.character(nome_proced), is_unknown_8bit = TRUE, validate = TRUE)]
sig_dt <- unique(sig_dt, by = "COD")

dt <- merge(dt, sig_dt[, .(PROC_REA = COD, PROC_REA_NOMBRE = nome_proced)],
            by = "PROC_REA", all.x = TRUE, sort = FALSE)
dt <- merge(dt, sig_dt[, .(PROC_SOLIC = COD, PROC_SOLIC_NOMBRE = nome_proced)],
            by = "PROC_SOLIC", all.x = TRUE, sort = FALSE)

dt[is.na(PROC_REA_NOMBRE), PROC_REA_NOMBRE := paste0("PROC ", PROC_REA)]
dt[is.na(PROC_SOLIC_NOMBRE), PROC_SOLIC_NOMBRE := paste0("PROC ", PROC_SOLIC)]

# Agrupacion clinica fiel a SIGTAP del procedimiento realizado (para EDA e interpretacion)
pn <- toupper(dt$PROC_REA_NOMBRE)
dt[, GRUPO_PROC_REA := fcase(
  grepl("CIRURGIAS MULTIPLAS", pn), "Cirugias multiples",
  grepl("CIRURGIAS SEQUENCIAIS", pn), "Cirugias secuenciales",
  grepl("VIDEOLAPAROSC", pn) & grepl("HISTERECTOM", pn), "Histerectomia videolaparoscopica",
  grepl("VAGINAL", pn) & grepl("HISTERECTOM", pn), "Histerectomia vaginal",
  grepl("ANEXECTOM", pn) & grepl("HISTERECTOM", pn), "Histerectomia c/ anexectomia",
  grepl("SUBTOTAL", pn) & grepl("HISTERECTOM", pn), "Histerectomia subtotal",
  grepl("TOTAL", pn) & grepl("HISTERECTOM", pn), "Histerectomia total abdominal",
  grepl("HISTERECTOM", pn), "Otra histerectomia",
  grepl("MIOMECTOM", pn), "Miomectomia",
  grepl("HISTEROSCOPIA|CURETAGEM|POLIPECTOM", pn), "Histeroscopia / legrado",
  grepl("ATENDIMENTO DE URGENCIA", pn), "Atencion de urgencia",
  grepl("TRATAMENTO", pn), "Tratamiento clinico/conservador",
  default = "Otros procedimientos"
)]

dt[, CAMBIO_PROCEDIMIENTO := as.integer(PROC_REA != PROC_SOLIC)]

# 5.4 Variables demograficas y temporales
dt[, GRUPO_EDAD := cut(
  EDAD_ANIOS,
  breaks = c(10, 30, 40, 45, 50, 55, 65, 106),
  labels = c("<30", "30-39", "40-44", "45-49", "50-54", "55-64", "65+"),
  right = FALSE
)]

dt[, `:=`(
  MES_INTER        = month(DT_INTER_D),
  TRIMESTRE_CMPT   = paste0("T", ceiling(MES_CMPT / 3)),
  DIA_SEMANA_INTER = wday(DT_INTER_D, week_start = 1),
  FIN_SEMANA_INTER = as.integer(wday(DT_INTER_D, week_start = 1) %in% c(6L, 7L)),
  ES_2025          = as.integer(ANO_CMPT == 2025),
  TIENE_ACOMP      = as.integer(!is.na(DIAR_ACOM) & DIAR_ACOM > 0),
  PROP_UTI_ESTANCIA = fifelse(DIAS_PERM > 0, pmin(1, UTI_MES_TO / DIAS_PERM), 0),
  TIENE_INFEHOSP   = as.integer(norm_cod(INFEHOSP) == "1")
)]

# 5.5 Diagnosticos secundarios (DIAGSEC1 a DIAGSEC9 y TPDISEC1 a TPDISEC9)
diagsec_cols <- paste0("DIAGSEC", 1:9)
tpdisec_cols <- paste0("TPDISEC", 1:9)
diagsec_cols <- intersect(diagsec_cols, names(dt))
tpdisec_cols <- intersect(tpdisec_cols, names(dt))

# Contar diagnosticos secundarios no vacios, anemia asociada (D50-D64) y condicion adquirida (TPDISEC == 2)
n_diagsec <- integer(nrow(dt))
tiene_anemia <- integer(nrow(dt))
tiene_adquirido <- integer(nrow(dt))

for (col in diagsec_cols) {
  v <- toupper(trimws(as.character(dt[[col]])))
  valido <- !is.na(v) & v != "" & v != "0000"
  n_diagsec <- n_diagsec + as.integer(valido)
  es_anem <- valido & grepl("^D(5[0-9]|6[0-4])", v)
  tiene_anemia <- pmax(tiene_anemia, as.integer(es_anem))
}
for (col in tpdisec_cols) {
  v <- norm_cod(dt[[col]])
  tiene_adquirido <- pmax(tiene_adquirido, as.integer(!is.na(v) & v == "2"))
}

dt[, `:=`(
  N_DIAGSEC         = n_diagsec,
  TIENE_DIAGSEC     = as.integer(n_diagsec > 0L),
  DIAGSEC1_CAPITULO = cid10_capitulo(DIAGSEC1),
  TIENE_ANEMIA_SEC  = tiene_anemia,
  TIENE_COMPL_ADQ   = tiene_adquirido
)]

# 5.6 Geografia: UF, Macro-region, desplazamiento paciente-hospital y poblacion IBGE
cod_uf_map <- data.table(
  COD_UF = c("11","12","13","14","15","16","17",
             "21","22","23","24","25","26","27","28","29",
             "31","32","33","35",
             "41","42","43",
             "50","51","52","53"),
  UF_HOSP = c("RO","AC","AM","RR","PA","AP","TO",
              "MA","PI","CE","RN","PB","PE","AL","SE","BA",
              "MG","ES","RJ","SP",
              "PR","SC","RS",
              "MS","MT","GO","DF"),
  REGION_HOSP = c(rep("Norte", 7),
                  rep("Nordeste", 9),
                  rep("Sudeste", 4),
                  rep("Sur", 3),
                  rep("Centro-Oeste", 4))
)

dt[, COD_UF_MOV := substr(MUNIC_MOV, 1, 2)]
dt[, COD_UF_RES := substr(MUNIC_RES, 1, 2)]
dt <- merge(dt, cod_uf_map, by.x = "COD_UF_MOV", by.y = "COD_UF", all.x = TRUE, sort = FALSE)
# Fallback si COD_UF_MOV faltara: usar uf_archivo
if ("uf_archivo" %in% names(dt)) {
  dt[is.na(UF_HOSP), UF_HOSP := uf_archivo]
  dt[is.na(REGION_HOSP), REGION_HOSP := cod_uf_map$REGION_HOSP[match(UF_HOSP, cod_uf_map$UF_HOSP)]]
}

dt[, FUERA_MUNICIPIO := as.integer(!is.na(MUNIC_RES) & !is.na(MUNIC_MOV) & MUNIC_RES != MUNIC_MOV)]
dt[, FUERA_UF        := as.integer(!is.na(COD_UF_RES) & !is.na(COD_UF_MOV) & COD_UF_RES != COD_UF_MOV)]

# Coordenadas municipales desde microdatasus::tabMun para distancia paciente-hospital
mun_coords <- as.data.table(microdatasus::tabMun)[, .(
  COD_MUN6 = sprintf("%06d", as.integer(munResCod)),
  LAT = as.numeric(munResLat),
  LON = as.numeric(munResLon)
)]
mun_coords <- unique(mun_coords, by = "COD_MUN6")

dt <- merge(dt, mun_coords[, .(MUNIC_MOV = COD_MUN6, LAT_MOV = LAT, LON_MOV = LON)],
            by = "MUNIC_MOV", all.x = TRUE, sort = FALSE)
dt <- merge(dt, mun_coords[, .(MUNIC_RES = COD_MUN6, LAT_RES = LAT, LON_RES = LON)],
            by = "MUNIC_RES", all.x = TRUE, sort = FALSE)

dt[, DIST_HOSP_KM := fifelse(
  MUNIC_RES == MUNIC_MOV, 0,
  haversine_km(LAT_RES, LON_RES, LAT_MOV, LON_MOV)
)]
dt[is.na(DIST_HOSP_KM) | DIST_HOSP_KM > 4500, DIST_HOSP_KM := NA_real_]
dt[, c("LAT_MOV", "LON_MOV", "LAT_RES", "LON_RES") := NULL]

# Integracion externa 1: Poblacion municipal IBGE (Tabla 6579)
ruta_ibge <- file.path(DATA_DIR, "ibge_poblacion_2024_2025.csv")
if (file.exists(ruta_ibge)) {
  ibge <- fread(ruta_ibge, colClasses = list(character = c("COD_MUN6", "COD_MUN7")))
  ibge[, COD_MUN6 := sprintf("%06s", trimws(COD_MUN6))]
  # Emparejar por anio exacto, con fallback al promedio/ultimo anio disponible
  ibge_yr <- unique(ibge[, .(MUNIC_MOV = COD_MUN6, ANO_CMPT = ANO_REF, POB_MUNIC_HOSP = POBLACION)],
                    by = c("MUNIC_MOV", "ANO_CMPT"))
  ibge_fb <- ibge[, .(POB_MUNIC_FB = mean(POBLACION, na.rm = TRUE)), by = .(MUNIC_MOV = COD_MUN6)]

  dt <- merge(dt, ibge_yr, by = c("MUNIC_MOV", "ANO_CMPT"), all.x = TRUE, sort = FALSE)
  dt <- merge(dt, ibge_fb, by = "MUNIC_MOV", all.x = TRUE, sort = FALSE)
  dt[is.na(POB_MUNIC_HOSP), POB_MUNIC_HOSP := POB_MUNIC_FB]
  dt[, POB_MUNIC_FB := NULL]

  ibge_res <- ibge[, .(POB_MUNIC_RES = mean(POBLACION, na.rm = TRUE)), by = .(MUNIC_RES = COD_MUN6)]
  dt <- merge(dt, ibge_res, by = "MUNIC_RES", all.x = TRUE, sort = FALSE)

  dt[, LOG_POB_MUNIC_HOSP := log10(pmax(1, POB_MUNIC_HOSP))]
  dt[, TAMANO_MUNIC_HOSP := cut(
    POB_MUNIC_HOSP,
    breaks = c(0, 50000, 200000, 1000000, Inf),
    labels = c("Pequeno (<50k)", "Mediano (50k-200k)", "Grande (200k-1M)", "Metropoli (>1M)"),
    right = FALSE
  )]
  cat(sprintf("Cruce IBGE poblacion municipal: %.2f%% emparejado\n",
              100 * mean(!is.na(dt$POB_MUNIC_HOSP))))
}

# Integracion externa 2: CNES-ST (tipo de hospital, ensenanza, centro quirurgico)
ruta_cnes_st <- file.path(DATA_DIR, "cnes_st_2024_2025.rds")
if (file.exists(ruta_cnes_st)) {
  cnes_st <- as.data.table(readRDS(ruta_cnes_st))
  cnes_st[, CNES := sprintf("%07s", gsub("\\D", "", trimws(as.character(CNES))))]
  cnes_st[, ANO_REF := as.integer(ANO_REF)]

  tp_n <- norm_cod(cnes_st$TP_UNID)
  cnes_st[, CNES_TIPO_UNID := fcase(
    tp_n == "5",  "Hospital General",
    tp_n == "7",  "Hospital Especializado",
    tp_n == "15", "Unidad Mixta",
    tp_n == "62", "Hospital-Dia Aislado",
    default = "Otro establecimiento"
  )]
  ativ_n <- norm_cod(cnes_st$ATIVIDAD)
  cnes_st[, CNES_ES_ENSENANZA := as.integer(ativ_n %in% c("1", "2", "3", "5"))]
  esf_n <- norm_cod(cnes_st$ESFERA_A)
  cnes_st[, CNES_ESFERA := fcase(
    esf_n == "1", "Federal",
    esf_n == "2", "Estatal",
    esf_n == "3", "Municipal",
    esf_n == "4", "Privada",
    default = "Sin informacion"
  )]
  cnes_st[, CNES_TIENE_URGEMERG := as.integer(norm_cod(URGEMERG) == "1")]
  cnes_st[, CNES_TIENE_CENTRCIR := as.integer(norm_cod(CENTRCIR) == "1")]
  cnes_st[, CNES_TIENE_CENTROBS := as.integer(norm_cod(CENTROBS) == "1")]

  st_clean <- unique(cnes_st[, .(
    CNES, ANO_CMPT = ANO_REF, CNES_TIPO_UNID, CNES_ES_ENSENANZA,
    CNES_ESFERA, CNES_TIENE_URGEMERG, CNES_TIENE_CENTRCIR, CNES_TIENE_CENTROBS
  )], by = c("CNES", "ANO_CMPT"))
  st_fb <- st_clean[order(-ANO_CMPT), .SD[1], by = CNES][, ANO_CMPT := NULL]
  setnames(st_fb, setdiff(names(st_fb), "CNES"), paste0(setdiff(names(st_fb), "CNES"), "_FB"))

  dt <- merge(dt, st_clean, by = c("CNES", "ANO_CMPT"), all.x = TRUE, sort = FALSE)
  dt <- merge(dt, st_fb, by = "CNES", all.x = TRUE, sort = FALSE)
  for (col in c("CNES_TIPO_UNID", "CNES_ES_ENSENANZA", "CNES_ESFERA",
                "CNES_TIENE_URGEMERG", "CNES_TIENE_CENTRCIR", "CNES_TIENE_CENTROBS")) {
    fb_col <- paste0(col, "_FB")
    dt[is.na(get(col)), (col) := get(fb_col)]
    dt[, (fb_col) := NULL]
  }
  dt[is.na(CNES_TIPO_UNID), CNES_TIPO_UNID := "Sin registro CNES"]
  dt[is.na(CNES_ESFERA), CNES_ESFERA := "Sin informacion"]
  cat(sprintf("Cruce CNES-ST (establecimientos): %.2f%% emparejado\n",
              100 * mean(dt$CNES_TIPO_UNID != "Sin registro CNES")))
}

# Integracion externa 3: CNES-LT (camas totales, SUS, quirurgicas y UCI)
ruta_cnes_lt <- file.path(DATA_DIR, "cnes_lt_2024_2025.rds")
if (file.exists(ruta_cnes_lt)) {
  cnes_lt <- as.data.table(readRDS(ruta_cnes_lt))
  cnes_lt[, CNES := sprintf("%07s", gsub("\\D", "", trimws(as.character(CNES))))]
  cnes_lt[, ANO_CMPT := as.integer(ANO_REF)]
  cnes_lt[, ANO_REF := NULL]
  lt_clean <- unique(cnes_lt, by = c("CNES", "ANO_CMPT"))
  lt_fb <- lt_clean[order(-ANO_CMPT), .SD[1], by = CNES][, ANO_CMPT := NULL]
  cols_lt <- setdiff(names(lt_fb), "CNES")
  setnames(lt_fb, cols_lt, paste0(cols_lt, "_FB"))

  dt <- merge(dt, lt_clean, by = c("CNES", "ANO_CMPT"), all.x = TRUE, sort = FALSE)
  dt <- merge(dt, lt_fb, by = "CNES", all.x = TRUE, sort = FALSE)
  for (col in cols_lt) {
    fb_col <- paste0(col, "_FB")
    dt[is.na(get(col)), (col) := get(fb_col)]
    dt[, (fb_col) := NULL]
  }
  dt[, CNES_PROP_SUS := fifelse(!is.na(CNES_LEITOS_TOT) & CNES_LEITOS_TOT > 0,
                                pmin(1, CNES_LEITOS_SUS / CNES_LEITOS_TOT), NA_real_)]
  dt[, CNES_TIENE_UTI := as.integer(!is.na(CNES_LEITOS_UTI) & CNES_LEITOS_UTI > 0)]
  cat(sprintf("Cruce CNES-LT (camas y UCI): %.2f%% emparejado\n",
              100 * mean(!is.na(dt$CNES_LEITOS_TOT))))
}

# ==============================================================================
# 6. AUDITORIA CUANTITATIVA DE VARIABLES PROXY (Seccion 4.3)
# ==============================================================================
cat("\n======================================================================\n")
cat("6. AUDITORIA DE VARIABLES PROXY DEL COSTO (VAL_TOT)\n")
cat("======================================================================\n")

# 6.1 Identidad contable exacta de VAL_TOT (base + complementos federales y del gestor)
diff_sh_sp <- abs(dt$VAL_TOT - (dt$VAL_SH + dt$VAL_SP))
pct_ident_base <- 100 * mean(diff_sh_sp < 0.02, na.rm = TRUE)
suma_6 <- dt$VAL_SH + dt$VAL_SP +
  fifelse(is.na(dt$VAL_SH_FED), 0, dt$VAL_SH_FED) +
  fifelse(is.na(dt$VAL_SP_FED), 0, dt$VAL_SP_FED) +
  fifelse(is.na(dt$VAL_SH_GES), 0, dt$VAL_SH_GES) +
  fifelse(is.na(dt$VAL_SP_GES), 0, dt$VAL_SP_GES)
diff_6 <- abs(dt$VAL_TOT - suma_6)
pct_ident_6 <- 100 * mean(diff_6 < 0.02, na.rm = TRUE)
cat(sprintf("Identidad base |VAL_TOT - (VAL_SH + VAL_SP)| < R$0.02: %.4f%% (max diff = R$%.2f)\n",
            pct_ident_base, max(diff_sh_sp, na.rm = TRUE)))
cat(sprintf("Identidad exacta 6 componentes |VAL_TOT - (SH+SP+SH_FED+SP_FED+SH_GES+SP_GES)| < R$0.02: %.4f%% (max diff = R$%.4f)\n",
            pct_ident_6, max(diff_6, na.rm = TRUE)))

ident_dt <- data.table(
  formula = c(
    "VAL_SH + VAL_SP",
    "VAL_SH + VAL_SP + VAL_SH_FED + VAL_SP_FED + VAL_SH_GES + VAL_SP_GES"
  ),
  pct_exacto_2cent = round(c(pct_ident_base, pct_ident_6), 4),
  diff_media_BRL = round(c(mean(diff_sh_sp, na.rm = TRUE), mean(diff_6, na.rm = TRUE)), 4),
  diff_max_BRL = round(c(max(diff_sh_sp, na.rm = TRUE), max(diff_6, na.rm = TRUE)), 4)
)
fwrite(ident_dt, file.path(OUT_TAB_DIR, "auditoria_proxies_identidad_contable.csv"))

# 6.2 Tabla de correlaciones y relacion de cada variable proxy candidata con VAL_TOT
candidatas_proxy <- c(
  "VAL_SH", "VAL_SP", "US_TOT", "VAL_UTI", "VAL_UCI",
  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "QT_DIARIAS", "DIAS_PERM", "UTI_MES_TO"
)
candidatas_proxy <- intersect(candidatas_proxy, names(dt))

aud_proxy <- rbindlist(lapply(candidatas_proxy, function(v) {
  x <- dt[[v]]
  y <- dt$VAL_TOT
  ok <- !is.na(x) & !is.na(y)
  sd_x <- sd(x[ok])
  r_p <- if (!is.na(sd_x) && sd_x > 0) cor(x[ok], y[ok], method = "pearson") else NA_real_
  r_s <- if (!is.na(sd_x) && sd_x > 0) cor(x[ok], y[ok], method = "spearman") else NA_real_

  decision <- fcase(
    v %in% c("VAL_SH", "VAL_SP"), "ELIMINAR - Componente aditivo exacto (VAL_SH + VAL_SP = VAL_TOT)",
    v == "US_TOT", "ELIMINAR - Reexpresion exacta de VAL_TOT en dolares (USD)",
    v %in% c("VAL_UTI", "VAL_UCI"), "ELIMINAR - Subcomponente monetario directo del costo de UCI (R$)",
    v %in% c("VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"), "ELIMINAR - Complemento monetario directo del pago (R$)",
    v == "QT_DIARIAS", "ELIMINAR - Diarias facturadas (redundante con DIAS_PERM y ligado a cobro)",
    v %in% c("DIAS_PERM", "UTI_MES_TO"), "CONSERVAR - Variable clinico-operativa (no monetaria; parte de la internacion)"
  )

  data.table(
    variable = v,
    pct_mayor_cero = round(100 * mean(x > 0, na.rm = TRUE), 2),
    media = round(mean(x, na.rm = TRUE), 2),
    mediana = round(median(x, na.rm = TRUE), 2),
    cor_pearson = round(r_p, 4),
    cor_spearman = round(r_s, 4),
    decision = decision
  )
}))
fwrite(aud_proxy, file.path(OUT_TAB_DIR, "auditoria_proxies_correlaciones.csv"))
print(aud_proxy)

# 6.3 Experimento demostrativo: XGBoost CON proxies vs SIN proxies (evidencia SHAP y WAPE)
set.seed(2026)
idx_tr <- sample.int(nrow(dt), size = floor(0.8 * nrow(dt)))
idx_te <- setdiff(seq_len(nrow(dt)), idx_tr)

calc_wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
calc_rmse <- function(y, yhat) sqrt(mean((y - yhat)^2))
calc_mae  <- function(y, yhat) mean(abs(y - yhat))
calc_r2   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

# Matriz rapida para comparacion de evidencia proxy
vars_base_num <- c("EDAD_ANIOS", "DIAS_PERM", "UTI_MES_TO", "DIAR_ACOM",
                   "N_DIAGSEC", "USO_UTI", "CAMBIO_PROCEDIMIENTO",
                   "FUERA_MUNICIPIO", "CNES_LEITOS_TOT", "CNES_LEITOS_UTI", "POB_MUNIC_HOSP")
vars_base_num <- intersect(vars_base_num, names(dt))
vars_proxy_activas <- intersect(c("VAL_SH", "VAL_SP", "US_TOT", "VAL_UTI",
                                  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"), names(dt))

# Incluir frecuencia de PROC_REA, UF_HOSP, FINANC y FAEC_TP como enteros para prueba diagnostica
dt_diag <- copy(dt[, c("VAL_TOT", "PROC_REA", "UF_HOSP", "CAR_INT_DESC", "COMPLEX_DESC",
                       "FINANC_DESC", "FAEC_TP_DESC", "REGCT_COD",
                       vars_base_num, vars_proxy_activas), with = FALSE])
dt_diag[, PROC_REA_ID := as.integer(as.factor(PROC_REA))]
dt_diag[, UF_ID       := as.integer(as.factor(UF_HOSP))]
dt_diag[, CAR_INT_ID  := as.integer(as.factor(CAR_INT_DESC))]
dt_diag[, COMPLEX_ID  := as.integer(as.factor(COMPLEX_DESC))]
dt_diag[, FINANC_ID   := as.integer(as.factor(FINANC_DESC))]
dt_diag[, FAEC_ID     := as.integer(as.factor(FAEC_TP_DESC))]
dt_diag[, REGCT_ID    := as.integer(as.factor(REGCT_COD))]

feats_sin_proxy <- c(vars_base_num, "PROC_REA_ID", "UF_ID", "CAR_INT_ID", "COMPLEX_ID",
                     "FINANC_ID", "FAEC_ID", "REGCT_ID")
feats_con_proxy <- c(feats_sin_proxy, vars_proxy_activas)

entrenar_diag_xgb <- function(feats, label) {
  X_tr <- as.matrix(dt_diag[idx_tr, ..feats])
  X_te <- as.matrix(dt_diag[idx_te, ..feats])
  y_tr <- dt_diag$VAL_TOT[idx_tr]
  y_te <- dt_diag$VAL_TOT[idx_te]

  dtr <- xgb.DMatrix(data = X_tr, label = y_tr)
  dte <- xgb.DMatrix(data = X_te, label = y_te)

  mod <- xgb.train(
    params = list(objective = "reg:squarederror", eta = 0.1, max_depth = 6,
                  subsample = 0.8, colsample_bytree = 0.8, nthread = 4),
    data = dtr, nrounds = 150, verbose = 0
  )
  pred <- pmax(0, predict(mod, dte))

  # SHAP promedio absoluto en muestra de 3000 filas del test (excluyendo columna de sesgo BIAS/(Intercept))
  set.seed(42)
  sub_idx <- sample.int(nrow(X_te), min(3000L, nrow(X_te)))
  sh <- predict(mod, xgb.DMatrix(X_te[sub_idx, , drop = FALSE]), predcontrib = TRUE)
  sh <- sh[, setdiff(colnames(sh), c("BIAS", "(Intercept)")), drop = FALSE]
  imp_sh <- sort(colMeans(abs(sh)), decreasing = TRUE)
  imp_dt <- data.table(
    escenario = label,
    variable = names(imp_sh),
    shap_medio_abs = round(as.numeric(imp_sh), 2),
    pct_peso_shap = round(100 * as.numeric(imp_sh) / sum(imp_sh), 2)
  )

  list(
    metricas = data.table(
      escenario = label,
      n_variables = length(feats),
      WAPE_pct = round(calc_wape(y_te, pred), 3),
      MAE_BRL  = round(calc_mae(y_te, pred), 2),
      RMSE_BRL = round(calc_rmse(y_te, pred), 2),
      R2       = round(calc_r2(y_te, pred), 5)
    ),
    shap = imp_dt
  )
}

ev_con <- entrenar_diag_xgb(feats_con_proxy, "Con variables proxy (fuga de informacion)")
ev_sin <- entrenar_diag_xgb(feats_sin_proxy, "Sin variables proxy (modelo valido)")

comp_proxy <- rbindlist(list(ev_con$metricas, ev_sin$metricas))
shap_proxy <- rbindlist(list(head(ev_con$shap, 10), head(ev_sin$shap, 10)))

fwrite(comp_proxy, file.path(OUT_TAB_DIR, "auditoria_proxies_comparacion_modelos.csv"))
fwrite(shap_proxy, file.path(OUT_TAB_DIR, "auditoria_proxies_shap.csv"))

cat("\nComparacion diagnostica CON vs SIN variables proxy:\n")
print(comp_proxy)
cat("\nTop 5 peso SHAP CON proxies:\n")
print(head(ev_con$shap, 5))

# ==============================================================================
# 7. SELECCION FINAL DE COLUMNAS LIMPIAS (SIN PROXIES NI IDENTIFICADORES)
# ==============================================================================
cols_conservar <- c(
  # Identificacion minima de control (NO entran como predictores del modelo)
  "N_AIH", "CNES", "MUNIC_MOV", "MUNIC_RES", "N_REG_AIH",
  # Variable objetivo
  "VAL_TOT",
  # Tiempo y geografia
  "ANO_CMPT", "MES_CMPT", "TRIMESTRE_CMPT", "ES_2025",
  "DT_INTER_D", "DT_SAIDA_D", "MES_INTER", "DIA_SEMANA_INTER", "FIN_SEMANA_INTER",
  "UF_HOSP", "REGION_HOSP", "FUERA_MUNICIPIO", "FUERA_UF", "DIST_HOSP_KM",
  "POB_MUNIC_HOSP", "POB_MUNIC_RES", "LOG_POB_MUNIC_HOSP", "TAMANO_MUNIC_HOSP",
  # Paciente
  "SEXO_DESC", "EDAD_ANIOS", "GRUPO_EDAD", "RACA_COR_DESC",
  # Clinica y procedimientos
  "DIAG_PRINC", "SUBTIPO_D25",
  "PROC_REA", "PROC_REA_NOMBRE", "GRUPO_PROC_REA",
  "PROC_SOLIC", "PROC_SOLIC_NOMBRE", "CAMBIO_PROCEDIMIENTO",
  "N_DIAGSEC", "TIENE_DIAGSEC", "DIAGSEC1_CAPITULO", "TIENE_ANEMIA_SEC", "TIENE_COMPL_ADQ",
  # Internacion, estancia, UCI y desenlace
  "CAR_INT_DESC", "ESPEC_DESC", "IDENT_DESC", "COMPLEX_DESC",
  "FINANC_DESC", "FAEC_TP_DESC", "REGCT_COD", "REGCT_SIN_CREDITO",
  "GESTAO_DESC", "UF_ZI_COD", "GESTOR_TP_C", "GESTOR_COD_C",
  "NAT_JUR_GRUPO", "NAT_JUR_COD", "COBRANCA_COD", "FONTE_ORC_C",
  "DIAS_PERM", "DIAS_CALC", "DIAR_ACOM", "TIENE_ACOMP",
  "USO_UTI", "UTI_MES_TO", "PROP_UTI_ESTANCIA", "MARCA_UTI_DESC",
  "TIENE_INFEHOSP", "MORTE", "DESENLACE_DESC",
  # Hospital (fuentes externas CNES-ST y CNES-LT)
  "CNES_TIPO_UNID", "CNES_ES_ENSENANZA", "CNES_ESFERA",
  "CNES_TIENE_URGEMERG", "CNES_TIENE_CENTRCIR", "CNES_TIENE_CENTROBS",
  "CNES_LEITOS_TOT", "CNES_LEITOS_SUS", "CNES_LEITOS_QUIR",
  "CNES_LEITOS_UTI", "CNES_LEITOS_UTI_SUS", "CNES_PROP_SUS", "CNES_TIENE_UTI"
)
cols_conservar <- intersect(cols_conservar, names(dt))
dt_limpio <- dt[, ..cols_conservar]

# Verificacion final de seguridad: ninguna variable proxy en el dataset limpio
proxies_presentes <- intersect(c(vars_proxy_monetarias, "QT_DIARIAS"), names(dt_limpio))
stopifnot(length(proxies_presentes) == 0)

saveRDS(dt_limpio, file.path(DATA_DIR, "sih_d25_limpio.rds"))
cat(sprintf("\nBase limpia guardada en data/sih_d25_limpio.rds: %s filas x %d columnas (0 proxies monetarias).\n",
            format(nrow(dt_limpio), big.mark = ","), ncol(dt_limpio)))
