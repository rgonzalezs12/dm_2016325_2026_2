# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 02: Calidad de datos, auditoría y limpieza del SIH-RD (Hernia Inguinal K40)
# ==============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(lubridate)
  library(moments)
})

set.seed(2026)

DIR_DATA   <- "data"
DIR_RESULT <- "resultados"
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

cat("=== [02_limpieza.R] Iniciando auditoría y limpieza ===\n")
t0 <- Sys.time()

dt <- as.data.table(arrow::read_parquet(file.path(DIR_DATA, "k40_2024_2025.parquet")))
n_raw <- nrow(dt)
p_raw <- ncol(dt)
cat(sprintf("Cargado k40_2024_2025.parquet: %s filas x %d columnas\n",
            format(n_raw, big.mark = ","), p_raw))

# ------------------------------------------------------------------------------
# 1. Saneamiento de codificación (Latin-1 -> UTF-8) y espacios en blanco
# ------------------------------------------------------------------------------
cols_char <- names(dt)[vapply(dt, is.character, logical(1))]
n_cols_invalid_utf8 <- 0L
cols_invalid_utf8 <- character()

for (col in cols_char) {
  x <- dt[[col]]
  # Detectar si existen cadenas inválidas en UTF-8 (origen DBF/Latin-1 de DATASUS)
  inval <- !is.na(x) & !validUTF8(x)
  if (any(inval)) {
    n_cols_invalid_utf8 <- n_cols_invalid_utf8 + 1L
    cols_invalid_utf8 <- c(cols_invalid_utf8, col)
    x <- iconv(x, from = "latin1", to = "UTF-8", sub = "")
  }
  x <- trimws(x)
  x[x == ""] <- NA_character_
  set(dt, j = col, value = x)
}

cat(sprintf("Codificación saneada: %d columnas tenían bytes Latin-1 no UTF-8 (%s)\n",
            n_cols_invalid_utf8,
            ifelse(length(cols_invalid_utf8) > 0, paste(cols_invalid_utf8, collapse = ", "), "ninguna")))

# ------------------------------------------------------------------------------
# 2. Auditoría sistemática de todas las columnas (vacías, constantes, IDs, proxies)
# ------------------------------------------------------------------------------
cols_proxy_valor <- c(
  "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
  "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "TOT_PT_SP"
)

cols_identificadores <- c(
  "N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "SEQUENCIA", "REMESSA",
  "GESTOR_CPF", "AUD_JUST", "SIS_JUST", "NASC"
)

cols_planif_gestacion <- c(
  "NUM_FILHOS", "INSTRU", "CID_NOTIF", "CONTRACEP1", "CONTRACEP2",
  "GESTRISCO", "INSC_PN", "IND_VDRL"
)

cols_trazabilidad <- c("UF_ARCHIVO", "ANIO_ARCHIVO", "MES_ARCHIVO")

# Clasificar cada columna con conteos exactos
auditoria_cols <- rbindlist(lapply(names(dt), function(col) {
  x <- dt[[col]]
  n_na <- sum(is.na(x))
  if (is.character(x)) {
    # Contar también códigos de relleno de cero cuando corresponde
    n_zero_pad <- sum(!is.na(x) & x %in% c("0", "00", "000", "0000", "000000", "00000000", "000000000000", "00000000000000"))
    vals_valid <- unique(x[!is.na(x)])
  } else {
    n_zero_pad <- sum(!is.na(x) & x == 0)
    vals_valid <- unique(x[!is.na(x)])
  }
  n_uniq <- length(vals_valid)

  categoria <- fcase(
    col == "VAL_TOT", "Objetivo",
    col %in% cols_trazabilidad, "Trazabilidad_descarga",
    n_na == n_raw, "Vacia_100pct",
    n_uniq <= 1L, "Constante_o_descontinuada",
    col %in% cols_proxy_valor, "Proxy_del_costo",
    col %in% cols_planif_gestacion, "No_aplica_K40_gestacion_planif",
    col %in% cols_identificadores, "Identificador_o_texto_libre",
    default = "Activa_candidata"
  )

  accion <- fcase(
    categoria == "Objetivo", "Conservar (variable objetivo)",
    categoria == "Trazabilidad_descarga", "Conservar (geografía/control)",
    categoria == "Vacia_100pct", "Eliminar (100% NA)",
    categoria == "Constante_o_descontinuada", "Eliminar (varianza nula / descontinuada)",
    categoria == "No_aplica_K40_gestacion_planif", "Eliminar (específica de obstetricia/esterilización)",
    categoria == "Identificador_o_texto_libre", "Auditar y excluir como predictor",
    categoria == "Proxy_del_costo", "Conservar hasta Script 03 para evidencia y exclusión",
    default = "Conservar y procesar"
  )

  data.table(
    variable = col,
    tipo_r = class(x)[1],
    n_na = n_na,
    pct_na = round(100 * n_na / n_raw, 3),
    n_ceros_o_relleno = n_zero_pad,
    pct_ceros_o_relleno = round(100 * n_zero_pad / n_raw, 3),
    n_unicos = n_uniq,
    categoria = categoria,
    accion = accion
  )
}))

fwrite(auditoria_cols, file.path(DIR_RESULT, "auditoria_columnas.csv"))
cat("\nResumen de clasificación de columnas:\n")
print(auditoria_cols[, .N, by = categoria][order(-N)])

# ------------------------------------------------------------------------------
# 3. Análisis de N_AIH repetidas y posibles casi-duplicados
# ------------------------------------------------------------------------------
n_aih_unicos <- uniqueN(dt$N_AIH)
n_aih_duplicados <- n_raw - n_aih_unicos

# También verificar casi-duplicados (mismo hospital, paciente aproximado, fecha, proc y valor)
n_casi_dup <- n_raw - uniqueN(dt[, .(CNES, NASC, SEXO, MUNIC_RES, DT_INTER, DT_SAIDA, DIAG_PRINC, PROC_REA, VAL_TOT)])

tabla_ident <- dt[, .(n = .N, pct = round(100 * .N / n_raw, 3)), by = IDENT]

cat(sprintf("\nN_AIH únicos: %s / %s (duplicados exactos de N_AIH: %d)\n",
            format(n_aih_unicos, big.mark = ","), format(n_raw, big.mark = ","), n_aih_duplicados))
cat(sprintf("Registros con misma firma (CNES+NASC+SEXO+MUNIC_RES+fechas+DIAG+PROC+VAL): %d (%.3f%%)\n",
            n_casi_dup, 100 * n_casi_dup / n_raw))

# ------------------------------------------------------------------------------
# 4. Coherencia de fechas (DT_INTER, DT_SAIDA, DIAS_PERM, competencia)
# ------------------------------------------------------------------------------
dt[, fecha_inter := lubridate::ymd(DT_INTER, quiet = TRUE)]
dt[, fecha_saida := lubridate::ymd(DT_SAIDA, quiet = TRUE)]
dt[, fecha_nasc  := lubridate::ymd(NASC, quiet = TRUE)]
dt[, fecha_cmpt  := as.Date(sprintf("%04d-%02d-01", as.integer(ANO_CMPT), as.integer(MES_CMPT)))]

dt[, dias_calc := as.numeric(fecha_saida - fecha_inter)]
n_fechas_na <- sum(is.na(dt$fecha_inter) | is.na(dt$fecha_saida))
n_fechas_invertidas <- sum(dt$dias_calc < 0, na.rm = TRUE)
n_dias_perm_neg <- sum(dt$DIAS_PERM < 0, na.rm = TRUE)
n_coincide_dias_perm <- sum(dt$dias_calc == dt$DIAS_PERM, na.rm = TRUE)
n_inter_pre_2024 <- sum(dt$fecha_inter < as.Date("2024-01-01"), na.rm = TRUE)

# Rezago entre fecha de egreso y fin del mes de competencia
dt[, rezago_facturacion_dias := as.numeric(fecha_cmpt - fecha_saida)]

cat(sprintf(
  "Coherencia fechas: NA=%d | invertidas=%d | DIAS_PERM<0=%d | diff==DIAS_PERM: %s/%s (%.2f%%) | DT_INTER<2024: %s (%.2f%%)\n",
  n_fechas_na, n_fechas_invertidas, n_dias_perm_neg,
  format(n_coincide_dias_perm, big.mark = ","), format(n_raw, big.mark = ","),
  100 * n_coincide_dias_perm / n_raw,
  format(n_inter_pre_2024, big.mark = ","), 100 * n_inter_pre_2024 / n_raw
))

# ------------------------------------------------------------------------------
# 5. Conversión de edad a años (COD_IDADE + IDADE) y validación contra NASC
# ------------------------------------------------------------------------------
dt[, edad_anios := fcase(
  COD_IDADE == "2", IDADE / 365.25,
  COD_IDADE == "3", IDADE / 12,
  COD_IDADE == "4", as.numeric(IDADE),
  COD_IDADE == "5", 100 + as.numeric(IDADE),
  default = NA_real_
)]

dt[, edad_desde_nasc := as.numeric(fecha_inter - fecha_nasc) / 365.25]
dt[, diff_edad_nasc  := abs(edad_anios - edad_desde_nasc)]

# Detectar edades implausibles (> 110 años o negativas)
dt[, flag_edad_implausible := as.integer(is.na(edad_anios) | edad_anios < 0 | edad_anios > 110)]
n_edad_implausible <- sum(dt$flag_edad_implausible == 1L)

tabla_cod_idade <- dt[, .(
  n = .N,
  pct = round(100 * .N / n_raw, 3),
  min_idade_bruta = min(IDADE, na.rm = TRUE),
  med_idade_bruta = median(IDADE, na.rm = TRUE),
  max_idade_bruta = max(IDADE, na.rm = TRUE),
  med_edad_anios = round(median(edad_anios, na.rm = TRUE), 2),
  n_implausible_gt110 = sum(edad_anios > 110, na.rm = TRUE)
), by = COD_IDADE][order(COD_IDADE)]
fwrite(tabla_cod_idade, file.path(DIR_RESULT, "auditoria_edad.csv"))

# Reemplazar edades > 110 años por NA (6 registros con NASC 1895-1910: probables errores de digitación)
dt[flag_edad_implausible == 1L, edad_anios := NA_real_]
cat(sprintf("Edades convertidas a años: rango limpio [%.3f, %.1f] | implausibles (>110 años) pasadas a NA: %d\n",
            min(dt$edad_anios, na.rm = TRUE), max(dt$edad_anios, na.rm = TRUE), n_edad_implausible))

# ------------------------------------------------------------------------------
# 6. Decodificación de variables categóricas al español (documentación DATASUS)
# ------------------------------------------------------------------------------
dt[, DIAG_PRINC := toupper(DIAG_PRINC)]

dt[, diag_princ_desc := fcase(
  DIAG_PRINC == "K400", "K40.0 Bilateral con obstrucción, sin gangrena",
  DIAG_PRINC == "K401", "K40.1 Bilateral con gangrena",
  DIAG_PRINC == "K402", "K40.2 Bilateral sin obstrucción ni gangrena",
  DIAG_PRINC == "K403", "K40.3 Unilateral/NE con obstrucción, sin gangrena",
  DIAG_PRINC == "K404", "K40.4 Unilateral/NE con gangrena",
  DIAG_PRINC == "K409", "K40.9 Unilateral/NE sin obstrucción ni gangrena",
  DIAG_PRINC == "K40",  "K40 Sin subcategoría (3 caracteres)",
  default = paste0("Otra (", DIAG_PRINC, ")")
)]

dt[, sexo_desc := fcase(
  SEXO == "1", "Masculino",
  SEXO == "3", "Femenino",
  default = "Ignorado"
)]

dt[, raca_cor_desc := fcase(
  RACA_COR == "01", "Blanca",
  RACA_COR == "02", "Negra",
  RACA_COR == "03", "Parda",
  RACA_COR == "04", "Amarilla",
  RACA_COR == "05", "Indígena",
  default = "Sin información"
)]

dt[, car_int_desc := fcase(
  CAR_INT == "01", "Electiva",
  CAR_INT == "02", "Urgencia",
  CAR_INT %in% c("03", "04", "05", "06"), "Accidente/Lesión externa",
  default = "Otro"
)]

dt[, espec_desc := fcase(
  ESPEC == "01", "Cirugía",
  ESPEC == "02", "Obstetricia",
  ESPEC == "03", "Clínica médica",
  ESPEC == "04", "Crónicos",
  ESPEC == "05", "Psiquiatría",
  ESPEC == "07", "Pediatría",
  ESPEC == "08", "Rehabilitación",
  ESPEC == "09", "Hospital-Día",
  default = "Otra especialidad"
)]

dt[, complex_desc := fcase(
  COMPLEX == "02", "Media complejidad",
  COMPLEX == "03", "Alta complejidad",
  COMPLEX == "01", "Atención básica",
  default = "No aplicable/Otro"
)]

dt[, gestao_desc := fcase(
  GESTAO == "1", "Municipal plena",
  GESTAO == "2", "Estatal plena",
  GESTAO == "0", "Estatal",
  default = "Otra gestión"
)]

dt[, financ_desc := fcase(
  FINANC == "04", "FAEC (Estratégico / PNRF)",
  FINANC == "06", "MAC (Media y Alta Complejidad)",
  default = paste0("Otro (", FINANC, ")")
)]

# Agrupación oficial de Naturaleza Jurídica (CONCLA / IBGE / CNES)
dt[, nat_jur_grupo := fcase(
  NAT_JUR %in% c("1015", "1104", "1139", "1163", "1252"), "Pública Federal",
  NAT_JUR %in% c("1023", "1112", "1147", "1171", "1236", "1260"), "Pública Estatal",
  NAT_JUR %in% c("1031", "1120", "1155", "1180", "1244", "1279"), "Pública Municipal",
  startsWith(NAT_JUR, "1"), "Pública (Otras)",
  startsWith(NAT_JUR, "2"), "Privada con fines de lucro",
  startsWith(NAT_JUR, "3"), "Sin fines de lucro / Filantrópica",
  default = "Otra / Sin información"
)]

# Motivo de salida / cobranza (COBRANCA - tabla oficial DATASUS)
dt[, cobranca_grupo := fcase(
  COBRANCA %in% c("11", "12"), "Alta curado/mejorado",
  COBRANCA %in% c("15", "18", "19"), "Alta con seguimiento/otros",
  COBRANCA %in% c("14", "16"), "Alta a pedido / evasión",
  startsWith(COBRANCA, "2"), "Permanencia",
  startsWith(COBRANCA, "3"), "Transferencia a otro establecimiento",
  startsWith(COBRANCA, "4"), "Óbito",
  startsWith(COBRANCA, "5"), "Cierre administrativo",
  default = "Otro motivo"
)]

dt[, desenlace_desc := fifelse(MORTE == 1, "Óbito", "Alta / Vivo")]

# Tipo de UCI (MARCA_UTI - tabla oficial SIH)
dt[, marca_uti_grupo := fcase(
  is.na(MARCA_UTI) | MARCA_UTI == "00", "Sin UCI",
  MARCA_UTI %in% c("74", "75", "76"), "UCI Adulto",
  MARCA_UTI %in% c("77", "78", "79"), "UCI Pediátrica",
  MARCA_UTI %in% c("80", "81", "82"), "UCI Neonatal",
  MARCA_UTI %in% c("85", "86"), "UCI Coronaria / Quemados",
  default = "Otra UCI"
)]

dt[, uso_uci_bin := as.integer(UTI_MES_TO > 0 | (!is.na(MARCA_UTI) & MARCA_UTI != "00"))]
dt[, uso_ucint_bin := as.integer(UTI_INT_TO > 0 | (!is.na(MARCA_UCI) & MARCA_UCI != "00"))]

# ------------------------------------------------------------------------------
# 7. Auditoría profunda de VAL_TOT (nulos, ceros, bajos y extremos altos)
# ------------------------------------------------------------------------------
n_val_na   <- sum(is.na(dt$VAL_TOT))
n_val_cero <- sum(dt$VAL_TOT <= 0, na.rm = TRUE)
n_val_lt100 <- sum(dt$VAL_TOT < 100, na.rm = TRUE)
p99_val    <- as.numeric(quantile(dt$VAL_TOT, 0.99, na.rm = TRUE))
p995_val   <- as.numeric(quantile(dt$VAL_TOT, 0.995, na.rm = TRUE))
n_val_gt_p99 <- sum(dt$VAL_TOT > p99_val, na.rm = TRUE)
n_val_gt_20k <- sum(dt$VAL_TOT > 20000, na.rm = TRUE)

auditoria_val_tot <- data.table(
  segmento = c(
    "Total población K40",
    "VAL_TOT < R$ 100 (atención clínica / observación sin cirugía)",
    "R$ 100 a R$ 3,449.85 (cuerpo principal <= P99)",
    "VAL_TOT > P99 (R$ 3,449.85)",
    "VAL_TOT > R$ 20,000 (extremos de muy alto costo)"
  ),
  n = c(
    nrow(dt),
    n_val_lt100,
    sum(dt$VAL_TOT >= 100 & dt$VAL_TOT <= p99_val),
    n_val_gt_p99,
    n_val_gt_20k
  ),
  pct_casos = round(100 * c(
    1,
    n_val_lt100 / nrow(dt),
    mean(dt$VAL_TOT >= 100 & dt$VAL_TOT <= p99_val),
    n_val_gt_p99 / nrow(dt),
    n_val_gt_20k / nrow(dt)
  ), 3),
  pct_gasto_total = round(100 * c(
    1,
    sum(dt[VAL_TOT < 100, VAL_TOT]) / sum(dt$VAL_TOT),
    sum(dt[VAL_TOT >= 100 & VAL_TOT <= p99_val, VAL_TOT]) / sum(dt$VAL_TOT),
    sum(dt[VAL_TOT > p99_val, VAL_TOT]) / sum(dt$VAL_TOT),
    sum(dt[VAL_TOT > 20000, VAL_TOT]) / sum(dt$VAL_TOT)
  ), 3),
  mediana_val_tot = round(c(
    median(dt$VAL_TOT),
    median(dt[VAL_TOT < 100, VAL_TOT]),
    median(dt[VAL_TOT >= 100 & VAL_TOT <= p99_val, VAL_TOT]),
    median(dt[VAL_TOT > p99_val, VAL_TOT]),
    median(dt[VAL_TOT > 20000, VAL_TOT])
  ), 2),
  pct_con_uci = round(100 * c(
    mean(dt$uso_uci_bin == 1L),
    mean(dt[VAL_TOT < 100, uso_uci_bin == 1L]),
    mean(dt[VAL_TOT >= 100 & VAL_TOT <= p99_val, uso_uci_bin == 1L]),
    mean(dt[VAL_TOT > p99_val, uso_uci_bin == 1L]),
    mean(dt[VAL_TOT > 20000, uso_uci_bin == 1L])
  ), 2),
  mediana_dias_perm = c(
    median(dt$DIAS_PERM),
    median(dt[VAL_TOT < 100, DIAS_PERM]),
    median(dt[VAL_TOT >= 100 & VAL_TOT <= p99_val, DIAS_PERM]),
    median(dt[VAL_TOT > p99_val, DIAS_PERM]),
    median(dt[VAL_TOT > 20000, DIAS_PERM])
  ),
  tasa_obito_pct = round(100 * c(
    mean(dt$MORTE == 1),
    mean(dt[VAL_TOT < 100, MORTE == 1]),
    mean(dt[VAL_TOT >= 100 & VAL_TOT <= p99_val, MORTE == 1]),
    mean(dt[VAL_TOT > p99_val, MORTE == 1]),
    mean(dt[VAL_TOT > 20000, MORTE == 1])
  ), 2)
)
fwrite(auditoria_val_tot, file.path(DIR_RESULT, "auditoria_val_tot.csv"))
cat("\nAuditoría por segmentos de VAL_TOT:\n")
print(auditoria_val_tot)

# ------------------------------------------------------------------------------
# 8. Resumen de valores faltantes (variables retenidas)
# ------------------------------------------------------------------------------
cols_eliminar <- auditoria_cols[
  categoria %in% c("Vacia_100pct", "Constante_o_descontinuada", "No_aplica_K40_gestacion_planif"),
  variable
]

# También eliminar columnas estrictamente de relleno administrativo o sin uso (pero conservar CNES, N_AIH para trazabilidad)
cols_admin_ruido <- c(
  "CGC_HOSP", "CNPJ_MANT", "CEP", "SEQUENCIA", "REMESSA",
  "GESTOR_CPF", "AUD_JUST", "SIS_JUST", "HOMONIMO",
  "CBOR", "CNAER", "VINCPREV", "ETNIA"
)

# Guardar tabla de faltantes de las variables activas clave antes de depurar
vars_faltantes_eval <- c(
  "VAL_TOT", "DIAG_PRINC", "PROC_REA", "PROC_SOLIC", "SEXO", "edad_anios",
  "RACA_COR", "CAR_INT", "ESPEC", "COMPLEX", "FINANC", "FAEC_TP",
  "NAT_JUR", "GESTAO", "REGCT", "CNES", "MUNIC_RES", "MUNIC_MOV",
  "DIAS_PERM", "QT_DIARIAS", "UTI_MES_TO", "MARCA_UTI", "MORTE",
  "COBRANCA", "DIAGSEC1", "DIAGSEC2", "DIAGSEC3", "FONTE_ORC"
)

resumen_faltantes <- rbindlist(lapply(vars_faltantes_eval, function(v) {
  x <- dt[[v]]
  n_na <- sum(is.na(x))
  n_sin_info <- if (v == "RACA_COR") sum(x == "99", na.rm = TRUE) else
                if (v == "REGCT") sum(x == "0000", na.rm = TRUE) else 0L
  data.table(
    variable = v,
    n_na = n_na,
    pct_na = round(100 * n_na / n_raw, 3),
    n_codigo_sin_info = n_sin_info,
    pct_total_ausente = round(100 * (n_na + n_sin_info) / n_raw, 3)
  )
}))[order(-pct_total_ausente)]

fwrite(resumen_faltantes, file.path(DIR_RESULT, "resumen_faltantes.csv"))

# ------------------------------------------------------------------------------
# 9. Eliminar columnas vacías/constantes/no aplicables/ruido administrativo
#    (se conservan las proxies activas VAL_* y US_TOT para evidencia en Script 03)
# ------------------------------------------------------------------------------
cols_a_quitar <- intersect(unique(c(cols_eliminar, cols_admin_ruido)), names(dt))
# Asegurar que NO quitamos VAL_SH, VAL_SP, VAL_UTI, VAL_UCI, US_TOT, VAL_*_FED/GES
proxies_activas <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                     "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES")
cols_a_quitar <- setdiff(cols_a_quitar, proxies_activas)

dt[, (cols_a_quitar) := NULL]

# Guardar dataset limpio
ruta_limpio <- file.path(DIR_DATA, "k40_limpio.parquet")
arrow::write_parquet(dt, ruta_limpio, compression = "snappy")

# Guardar resumen ejecutivo de limpieza en RDS para el informe Quarto
resumen_limpieza <- list(
  n_raw = n_raw,
  p_raw = p_raw,
  n_clean = nrow(dt),
  p_clean = ncol(dt),
  n_cols_eliminadas = length(cols_a_quitar),
  cols_eliminadas = cols_a_quitar,
  n_cols_vacias = sum(auditoria_cols$categoria == "Vacia_100pct"),
  n_cols_constantes = sum(auditoria_cols$categoria == "Constante_o_descontinuada"),
  n_cols_no_aplica = sum(auditoria_cols$categoria == "No_aplica_K40_gestacion_planif"),
  n_cols_invalid_utf8 = n_cols_invalid_utf8,
  cols_invalid_utf8 = cols_invalid_utf8,
  n_aih_unicos = n_aih_unicos,
  n_aih_duplicados = n_aih_duplicados,
  n_casi_dup = n_casi_dup,
  n_fechas_na = n_fechas_na,
  n_fechas_invertidas = n_fechas_invertidas,
  n_dias_perm_neg = n_dias_perm_neg,
  pct_coincide_dias_perm = round(100 * n_coincide_dias_perm / n_raw, 4),
  n_inter_pre_2024 = n_inter_pre_2024,
  pct_inter_pre_2024 = round(100 * n_inter_pre_2024 / n_raw, 3),
  n_edad_implausible = n_edad_implausible,
  n_val_na = n_val_na,
  n_val_cero = n_val_cero,
  n_val_lt100 = n_val_lt100,
  p99_val = p99_val,
  p995_val = p995_val,
  n_val_gt_p99 = n_val_gt_p99,
  n_val_gt_20k = n_val_gt_20k
)
saveRDS(resumen_limpieza, file.path(DIR_RESULT, "resumen_limpieza.rds"))

dur <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)
cat(sprintf(
  "\n=== [02_limpieza.R] Finalizado en %.2f s | Guardado %s (%s filas x %d cols, %.2f MB) ===\n",
  dur, ruta_limpio, format(nrow(dt), big.mark = ","), ncol(dt),
  file.info(ruta_limpio)$size / (1024^2)
))
