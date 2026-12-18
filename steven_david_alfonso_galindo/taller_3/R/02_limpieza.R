# =============================================================================
# Taller 3 · 02 Calidad de datos, limpieza y construcción de variables
# -----------------------------------------------------------------------------
# Entrada : datos/sih_crudo.rds (de 01_descarga.R) y datos/auxiliares/*.rds
# Salidas : datos/sih_limpio.rds              base para el análisis y el modelo
#           resultados/calidad_*.csv/.rds       evidencia de cada decisión
#
# Cada bloque deja en `calidad` la evidencia que se muestra en taller_3.Rmd.
# Uso:  Rscript R/02_limpieza.R
# =============================================================================

source("R/00_config.R")
source("R/decodificacion.R")

base <- readRDS(ARCHIVO_BASE_CRUDA)
setDT(base)
calidad <- list()
calidad$n_inicial <- nrow(base)
msg("Base cruda: ", nrow(base), " filas, ", ncol(base), " columnas")

# Los campos vienen como texto; los vacíos se pasan a NA
for (col in names(base)) {
  v <- base[[col]]
  if (!is.character(v)) next
  malo <- !validUTF8(v); v[malo] <- iconv(v[malo], "latin1", "UTF-8")   # texto en latin1
  v <- trimws(v)
  v[v == ""] <- NA_character_
  set(base, j = col, value = v)
}

# ---- 1. Completitud: 27 UF x 24 meses -----------------------------------------
log_desc <- fread(ARCHIVO_LOG_DESCARGA)
calidad$completitud <- log_desc
calidad$archivos_ok <- sum(log_desc$descargado)
# Competencia (mes de pago) vs. archivo: el archivo UF-mes corresponde a la
# competencia ANO_CMPT/MES_CMPT. Se verifica que coincidan.
calidad$competencia_distinta <- base[as.integer(ANO_CMPT) != ARQ_ANO |
                                       as.integer(MES_CMPT) != ARQ_MES, .N]

# ---- 2. Columnas vacías, constantes e identificadores -------------------------
perfil <- rbindlist(lapply(setdiff(names(base), c("ARQ_UF", "ARQ_ANO", "ARQ_MES")), function(col) {
  v <- base[[col]]
  # "0" o "00..." también cuentan como vacío en muchos campos de DATASUS
  v0 <- v[!is.na(v)]
  data.table(variable = col,
             pct_na = 100 * mean(is.na(v)),
             pct_cero = if (length(v0)) 100 * mean(grepl("^0+$", v0)) else NA_real_,
             n_distintos = uniqueN(v0),
             ejemplo = if (length(v0)) names(sort(table(v0), decreasing = TRUE))[1] else NA_character_)
}))
perfil[, tipo := fcase(
  pct_na == 100, "vacía",
  n_distintos <= 1, "constante",
  pct_na + pct_cero >= 99.5, "casi vacía (>=99,5 % NA o cero)",
  variable %in% VARIABLES_ID, "identificador o dato personal",
  default = "informativa")]
perfil <- merge(perfil, DICCIONARIO_USO, by = "variable", all.x = TRUE)
setorder(perfil, tipo, variable)
calidad$perfil_columnas <- perfil
fwrite(perfil, file.path(DIR_RES, "calidad_columnas.csv"))
msg("Columnas: ", paste(perfil[, .N, by = tipo][, paste(tipo, N)], collapse = " | "))

# ---- 3. Tipos -----------------------------------------------------------------
num_cols <- intersect(names(base), c(grep("^VAL_", names(base), value = TRUE), "US_TOT",
                      "DIAS_PERM", "QT_DIARIAS", "UTI_MES_TO", "UTI_INT_TO", "DIAR_ACOM",
                      "IDADE", "TOT_PT_SP", "NUM_FILHOS"))
for (col in num_cols) set(base, j = col, value = suppressWarnings(as.numeric(base[[col]])))
base[, `:=`(DT_INTER = as.IDate(DT_INTER, format = "%Y%m%d"),
            DT_SAIDA = as.IDate(DT_SAIDA, format = "%Y%m%d"),
            NASC     = as.IDate(NASC, format = "%Y%m%d"))]

# ---- 4. Registros repetidos (N_AIH) -------------------------------------------
dup <- base[, .N, by = N_AIH][N > 1]
calidad$n_aih_repetidos <- nrow(dup)
calidad$n_filas_en_repetidos <- sum(dup$N)
# a) copias exactas (todas las columnas iguales salvo las del archivo)
cols_cmp <- setdiff(names(base), c("ARQ_UF", "ARQ_ANO", "ARQ_MES", "ANO_CMPT", "MES_CMPT",
                                   "SEQUENCIA", "REMESSA"))
calidad$copias_exactas <- sum(duplicated(base, by = cols_cmp))
base <- unique(base, by = cols_cmp)
# b) misma AIH en varios registros (p. ej. AIH de continuación o reapresentada
#    en otra competencia). Ejemplos para el informe:
dup <- base[N_AIH %in% base[, .N, by = N_AIH][N > 1, N_AIH]]
calidad$ejemplos_repetidos <- head(dup[order(N_AIH), .(N_AIH, IDENT, ANO_CMPT, MES_CMPT, DT_INTER,
                                                        DT_SAIDA, PROC_REA, VAL_TOT, DIAS_PERM)], 12)
calidad$ident_repetidos <- dup[, .N, by = .(IDENT = decod(IDENT, MAP_IDENT))]
# Decisión: la unidad de análisis es la internación. Los registros de una misma
# AIH se consolidan en uno: el costo es la suma de lo pagado (es lo que el SUS
# gastó por esa internación), la fecha de ingreso es la mínima, la de salida la
# máxima, y el resto de los atributos se toma del registro con la salida más
# reciente (el que tiene el desenlace).
if (nrow(dup) > 0) {
  val_cols <- c(grep("^VAL_", names(base), value = TRUE), "US_TOT", "UTI_MES_TO",
                "QT_DIARIAS", "DIAR_ACOM", "TOT_PT_SP")
  val_cols <- intersect(val_cols, names(base))
  setorder(dup, N_AIH, DT_SAIDA, ANO_CMPT, MES_CMPT)
  sumas <- dup[, lapply(.SD, sum, na.rm = TRUE), by = N_AIH, .SDcols = val_cols]
  fechas <- dup[, .(DT_INTER = min(DT_INTER, na.rm = TRUE), n_registros_aih = .N), by = N_AIH]
  ultimo <- dup[, .SD[.N], by = N_AIH]
  ultimo[, (val_cols) := NULL][, DT_INTER := NULL]
  cons <- Reduce(function(a, b) merge(a, b, by = "N_AIH"), list(ultimo, sumas, fechas))
  base <- rbind(base[!N_AIH %in% dup$N_AIH][, n_registros_aih := 1L], cons,
                use.names = TRUE, fill = TRUE)
} else {
  base[, n_registros_aih := 1L]
}
calidad$n_tras_duplicados <- nrow(base)
msg("Tras consolidar AIH repetidas: ", nrow(base))

# ---- 5. Edad en años -----------------------------------------------------------
# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = años a partir de 100 (IDADE + 100)
base[, edad := fcase(COD_IDADE == "2", IDADE / 365.25,
                     COD_IDADE == "3", IDADE / 12,
                     COD_IDADE == "4", IDADE,
                     COD_IDADE == "5", IDADE + 100,
                     default = NA_real_)]
# Comparación con la edad calculada a partir de la fecha de nacimiento
base[, edad_nasc := as.numeric(DT_INTER - NASC) / 365.25]
calidad$edad_cod <- base[, .(n = .N, idade_min = min(IDADE, na.rm = TRUE),
                             idade_max = max(IDADE, na.rm = TRUE)), by = COD_IDADE][order(COD_IDADE)]
calidad$edad_dif_nasc <- base[!is.na(edad) & !is.na(edad_nasc),
                              .(pct_dif_mayor_1 = 100 * mean(abs(edad - edad_nasc) > 1.01))]
calidad$edad_fuera_rango <- base[is.na(edad) | edad < 0 | edad > 120, .N]
base[(is.na(edad) | edad < 0 | edad > 120) & !is.na(edad_nasc) & edad_nasc %between% c(0, 120),
     edad := edad_nasc]
base[edad < 0 | edad > 120, edad := NA_real_]
base[, edad_nasc := NULL]

# ---- 6. Fechas y días de permanencia ------------------------------------------
base[, dias_calc := as.integer(DT_SAIDA - DT_INTER)]
calidad$fechas <- base[, .(
  n = .N,
  dt_inter_na = sum(is.na(DT_INTER)),
  dt_saida_na = sum(is.na(DT_SAIDA)),
  saida_antes_inter = sum(DT_SAIDA < DT_INTER, na.rm = TRUE),
  inter_antes_2023 = sum(DT_INTER < as.IDate("2023-01-01"), na.rm = TRUE),
  saida_fuera_periodo = sum(DT_SAIDA < as.IDate("2024-01-01") | DT_SAIDA > as.IDate("2025-12-31"), na.rm = TRUE),
  dias_igual = sum(dias_calc == DIAS_PERM, na.rm = TRUE),
  dias_dif_1 = sum(abs(dias_calc - DIAS_PERM) == 1, na.rm = TRUE),
  dias_dif_mas_1 = sum(abs(dias_calc - DIAS_PERM) > 1, na.rm = TRUE)
)]
calidad$fechas_tabla_dif <- base[, .N, by = .(dif = pmin(pmax(dias_calc - DIAS_PERM, -5L), 5L))][order(dif)]
# Decisión: DIAS_PERM es el campo oficial; cuando no coincide con las fechas se
# usa la diferencia de fechas si es válida (>= 0). Se eliminan los registros con
# salida anterior al ingreso, porque no se puede saber cuál fecha está mal.
calidad$elim_fechas <- base[is.na(DT_INTER) | is.na(DT_SAIDA) | DT_SAIDA < DT_INTER, .N]
base <- base[!is.na(DT_INTER) & !is.na(DT_SAIDA) & DT_SAIDA >= DT_INTER]
base[is.na(DIAS_PERM) | abs(dias_calc - DIAS_PERM) > 1, DIAS_PERM := dias_calc]
base[, dias_calc := NULL]

# ---- 7. Costo: nulos, ceros y extremos ------------------------------------------
calidad$costo_resumen_inicial <- base[, .(
  n = .N, na = sum(is.na(VAL_TOT)), cero = sum(VAL_TOT == 0, na.rm = TRUE),
  negativo = sum(VAL_TOT < 0, na.rm = TRUE), min = min(VAL_TOT, na.rm = TRUE),
  p01 = quantile(VAL_TOT, .01, na.rm = TRUE), mediana = median(VAL_TOT, na.rm = TRUE),
  p99 = quantile(VAL_TOT, .99, na.rm = TRUE), max = max(VAL_TOT, na.rm = TRUE))]
# Se verifica la composición del costo: VAL_TOT = VAL_SH + VAL_SP (+ otros)
base[, suma_sh_sp := VAL_SH + VAL_SP]
calidad$composicion <- base[, .(
  pct_tot_igual_sh_sp = 100 * mean(abs(VAL_TOT - suma_sh_sp) < 0.01, na.rm = TRUE),
  pct_tot_mayor = 100 * mean(VAL_TOT - suma_sh_sp > 0.01, na.rm = TRUE),
  cor_us_tot = cor(VAL_TOT, US_TOT, use = "complete.obs"))]
base[, suma_sh_sp := NULL]
# Decisión: se excluyen costos nulos, cero o negativos (no son una internación
# pagada). Los valores extremos altos se CONSERVAN: son internaciones reales
# (UTI, complicaciones) y la gerencia necesita verlos. Se marcan con la regla
# de Tukey sobre log(VAL_TOT) para describirlos.
calidad$elim_costo <- base[is.na(VAL_TOT) | VAL_TOT <= 0, .N]
base <- base[!is.na(VAL_TOT) & VAL_TOT > 0]
lq <- quantile(log(base$VAL_TOT), c(.25, .75))
lim <- exp(lq + c(-3, 3) * diff(lq))
base[, extremo := fcase(VAL_TOT > lim[2], "alto", VAL_TOT < lim[1], "bajo", default = "no")]
calidad$limites_extremos <- lim
calidad$extremos <- base[, .(n = .N, pct = 100 * .N / nrow(base),
                             pct_costo = 100 * sum(VAL_TOT) / sum(base$VAL_TOT)), by = extremo]

# ---- 8. Decodificación de categóricas -------------------------------------------
base[, `:=`(
  sexo       = decod(SEXO, MAP_SEXO),
  raza       = decod(RACA_COR, MAP_RACA),
  caracter   = decod(CAR_INT, MAP_CAR_INT),
  espec_cama = decod(ESPEC, MAP_ESPEC),
  complejidad= decod(COMPLEX, MAP_COMPLEX),
  financ     = decod(FINANC, MAP_FINANC),
  ident      = decod(IDENT, MAP_IDENT),
  desenlace  = decod(substr(COBRANCA, 1, 1), MAP_COBRANCA_GRUPO),
  muerte     = as.integer(MORTE == "1"),
  nat_jur    = decod(substr(NAT_JUR, 1, 1), MAP_NAT_JUR),
  gestion    = paste0("Gestión ", fifelse(is.na(GESTAO), "sin dato", GESTAO))
)]

# ---- 9. Construcción de variables ------------------------------------------------
# Lugar
base[, `:=`(
  uf_hosp   = decod(substr(MUNIC_MOV, 1, 2), MAP_UF),
  uf_res    = decod(substr(MUNIC_RES, 1, 2), MAP_UF),
  region    = decod(substr(MUNIC_MOV, 1, 1), MAP_REGION),
  fuera_municipio = as.integer(MUNIC_RES != MUNIC_MOV),
  fuera_uf  = as.integer(substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2))
)]
# Tiempo
base[, `:=`(
  anio = year(DT_INTER), mes = month(DT_INTER),
  dia_semana = factor(wday(DT_INTER), 1:7, c("dom", "lun", "mar", "mié", "jue", "vie", "sáb")),
  fin_semana = as.integer(wday(DT_INTER) %in% c(1, 7)),
  anio_cmpt = as.integer(ANO_CMPT), mes_cmpt = as.integer(MES_CMPT)
)]
# Paciente
base[, grupo_edad := cut(edad, c(-Inf, 1, 5, 15, 30, 45, 60, 75, Inf), right = FALSE,
                         labels = c("<1", "1-4", "5-14", "15-29", "30-44", "45-59", "60-74", "75+"))]
# Diagnóstico principal: subcategoría CID y complicación
base[, diag4 := toupper(substr(gsub("[^A-Za-z0-9]", "", DIAG_PRINC), 1, 4))]
base[, cid_sub := diag4]
marcadores_cid(base)                               # definido en 00_config.R
# Diagnósticos secundarios: DIAG_SECUN y DIAGSEC1-9 (desde 2015)
sec_cols <- intersect(names(base), c("DIAG_SECUN", paste0("DIAGSEC", 1:9)))
sec <- base[, ..sec_cols]
for (col in sec_cols) {
  v <- toupper(gsub("[^A-Za-z0-9]", "", sec[[col]]))
  v[grepl("^0*$", v) | is.na(v)] <- NA_character_
  set(sec, j = col, value = v)
}
base[, n_diag_sec := rowSums(!is.na(sec))]
base[, diag_sec_1 := do.call(fcoalesce, as.list(sec))]
base[, tiene_diag_sec := as.integer(n_diag_sec > 0)]
base[, cap_diag_sec := fifelse(is.na(diag_sec_1), "Sin diagnóstico secundario", capitulo_cid(diag_sec_1))]
# Procedimiento: realizado vs. solicitado
base[, `:=`(
  proc_rea = PROC_REA, proc_sol = PROC_SOLIC,
  proc_grupo = substr(PROC_REA, 1, 4),          # grupo+subgrupo SIGTAP
  proc_cambio = as.integer(PROC_REA != PROC_SOLIC),
  proc_cirugia = as.integer(substr(PROC_REA, 1, 2) == "04")
)]
# Uso de UTI
base[, `:=`(dias_uti = fcoalesce(as.numeric(UTI_MES_TO), 0), uso_uti = as.integer(fcoalesce(as.numeric(UTI_MES_TO), 0) > 0 |
                                                       !(MARCA_UTI %in% c(NA, "00", "0"))))]
# Hospital (CNES) y volumen de la enfermedad en el hospital
hosp <- readRDS(file.path(DIR_AUX, "hospitales_cnes.rds"))
setDT(hosp)
hosp[, tipo_unidad := decod(TP_UNID, MAP_TP_UNID)]
base <- merge(base, hosp[, .(CNES, tipo_unidad, camas_total, camas_sus, camas_uti)],
              by = "CNES", all.x = TRUE)
calidad$hosp_sin_cnes <- base[is.na(camas_total), .N]
base[is.na(tipo_unidad), tipo_unidad := "Sin dato CNES"]
base[, vol_hosp := .N, by = CNES]                 # internaciones por la enfermedad
base[, hosp_tiene_uti := as.integer(fcoalesce(as.numeric(camas_uti), 0) > 0)]
# Municipio de residencia: población IBGE
arch_pob <- file.path(DIR_AUX, "poblacion_ibge_2024.rds")
if (file.exists(arch_pob)) {
  pob <- readRDS(arch_pob)
  base <- merge(base, pob[, .(MUNIC_RES = MUNIC, pob_mun_res = poblacion)], by = "MUNIC_RES", all.x = TRUE)
  pob_mov <- pob[, .(MUNIC_MOV = MUNIC, pob_mun_hosp = poblacion)]
  base <- merge(base, pob_mov, by = "MUNIC_MOV", all.x = TRUE)
} else {
  base[, `:=`(pob_mun_res = NA_real_, pob_mun_hosp = NA_real_)]
}
# Nombres de procedimientos (SIGTAP)
arch_sig <- file.path(DIR_AUX, "sigtap_procedimientos.rds")
if (file.exists(arch_sig)) {
  sig <- readRDS(arch_sig)
  base <- merge(base, sig[, .(proc_rea = PROC, proc_nombre)], by = "proc_rea", all.x = TRUE)
} else base[, proc_nombre := NA_character_]

# ---- 10. Faltantes de las variables construidas ---------------------------------
vars_modelo_candidatas <- c("edad", "sexo", "raza", "caracter", "espec_cama", "complejidad",
                            "financ", "desenlace", "nat_jur", "gestion", "uf_hosp", "region",
                            "fuera_municipio", "fuera_uf", "mes", "dia_semana", "cid_sub",
                            "n_diag_sec", "cap_diag_sec", VARS_CID, "proc_rea", "proc_sol", "DIAS_PERM",
                            "dias_uti", "tipo_unidad", "camas_total", "camas_uti", "vol_hosp",
                            "pob_mun_res", "pob_mun_hosp")
calidad$faltantes <- data.table(
  variable = vars_modelo_candidatas,
  pct_faltante = sapply(vars_modelo_candidatas, function(v) {
    x <- base[[v]]; 100 * mean(is.na(x) | (is.character(x) & grepl("[Ss]in dato|[Ii]gnorad", x)))
  }))

calidad$n_final <- nrow(base)
saveRDS(base, ARCHIVO_BASE_LIMPIA)
saveRDS(calidad, file.path(DIR_RES, "calidad.rds"))
msg("Base limpia: ", nrow(base), " internaciones, ", ncol(base), " columnas")
