# =============================================================================
# 03_calidad_limpieza.R
# Calidad de datos y limpieza de la base S82.
#
#  1. Unión de los 648 archivos UF-mes y verificación de completitud 27 x 24.
#  2. Perfil de columnas: vacías, constantes, identificadores.
#  3. Tipos de datos.
#  4. Edad en años a partir de IDADE + COD_IDADE (contrastada con NASC).
#  5. Coherencia de DT_INTER, DT_SAIDA y DIAS_PERM.
#  6. Registros repetidos de una misma AIH (N_AIH).
#  7. Costos nulos y extremos de VAL_TOT.
#
# Salidas:
#   data/procesados/s82_limpio.rds      base limpia (1 fila = 1 internación)
#   output/completitud.csv              filas por UF x mes
#   output/perfil_columnas.csv          diagnóstico de las 114+ columnas
#   output/resumen_limpieza.rds         conteos de cada decisión (para el .qmd)
# =============================================================================

source("R/00_setup.R")

resumen <- list()   # aquí se guardan todas las cifras que cita el informe

# ---- 1. Unión y completitud --------------------------------------------------
archivos <- list.files(DIR_RAW, pattern = "^RD_.*\\.rds$", full.names = TRUE)
stopifnot("No hay archivos descargados; ejecute 01_descarga_sih.R" = length(archivos) > 0)

dt <- rbindlist(lapply(archivos, readRDS), fill = TRUE, use.names = TRUE)
resumen$n_archivos   <- length(archivos)
resumen$n_crudo      <- nrow(dt)
resumen$n_col_crudo  <- ncol(dt)

log_desc <- fread(file.path(DIR_OUT, "log_descarga.csv"))
log_desc <- log_desc[estado == "OK"][order(fecha)][, .SD[.N], by = .(uf, anio, mes)]
completitud <- log_desc[, .(uf, anio, mes, n_total, n_s82)]
fwrite(completitud, file.path(DIR_OUT, "completitud.csv"))

resumen$ufs_presentes      <- uniqueN(completitud$uf)
resumen$meses_presentes    <- uniqueN(completitud[, paste(anio, mes)])
resumen$archivos_esperados <- length(UFS) * length(ANIOS) * length(MESES)
resumen$archivos_ok        <- nrow(completitud)
resumen$n_sih_total        <- sum(completitud$n_total, na.rm = TRUE)
resumen$uf_mes_sin_s82     <- completitud[n_s82 == 0, .(uf, anio, mes)]

# ---- 2. Perfil de columnas ---------------------------------------------------
dicc <- fread("diccionario_sih_rd.csv", encoding = "UTF-8")

for (v in names(dt)) set(dt, j = v, value = vacio_a_na(dt[[v]]))
dt[, `:=`(ANO_ARQ = as.integer(ANO_ARQ), MES_ARQ = as.integer(MES_ARQ))]

perfil <- rbindlist(lapply(names(dt), function(v) {
  x <- dt[[v]]
  data.table(
    variable    = v,
    pct_na      = round(100 * mean(is.na(x)), 2),
    n_distintos = uniqueN(x, na.rm = TRUE),
    ejemplo     = paste(head(unique(na.omit(x)), 3), collapse = " | ")
  )
}))
perfil <- merge(perfil, dicc, by = "variable", all.x = TRUE, sort = FALSE)

# Valores que equivalen a "vacío" en columnas numéricas del SIH (todo ceros)
solo_ceros <- vapply(names(dt), function(v) {
  x <- dt[[v]][!is.na(dt[[v]])]
  length(x) > 0 && all(suppressWarnings(as.numeric(x)) %in% 0)
}, logical(1))

IDENTIFICADORES <- c("N_AIH", "CNES", "CGC_HOSP", "CNPJ_MANT", "CEP", "NASC",
                     "SEQUENCIA", "REMESSA", "GESTOR_CPF", "CPF_AUT", "INSC_PN",
                     "SEQ_AIH5", "AUD_JUST", "SIS_JUST", "NUM_PROC")

perfil[, clasificacion := fcase(
  variable %in% c("UF_ARQ", "ANO_ARQ", "MES_ARQ"), "Control (agregada en la descarga)",
  pct_na == 100,                                 "Vacía",
  n_distintos <= 1,                              "Constante",
  variable %in% names(solo_ceros)[solo_ceros],   "Constante (solo ceros)",
  variable %in% IDENTIFICADORES,                 "Identificador",
  default = "Informativa"
)]
fwrite(perfil, file.path(DIR_OUT, "perfil_columnas.csv"))
resumen$perfil_conteo <- perfil[, .N, by = clasificacion]

# ---- 3. Tipos ----------------------------------------------------------------
num_dicc <- intersect(dicc[tipo == "Numérico", variable], names(dt))
for (v in num_dicc) set(dt, j = v, value = suppressWarnings(as.numeric(dt[[v]])))

dt[, DIAG_PRINC := substr(DIAG_PRINC, 1, 4)]
dt[, `:=`(DT_INTER = a_fecha(DT_INTER), DT_SAIDA = a_fecha(DT_SAIDA),
          NASC = a_fecha(NASC))]

# ---- 4. Edad en años ---------------------------------------------------------
# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = más de 100 años (IDADE + 100)
dt[, edad_anios := fcase(
  COD_IDADE == "2", IDADE / 365.25,
  COD_IDADE == "3", IDADE / 12,
  COD_IDADE == "4", IDADE,
  COD_IDADE == "5", IDADE + 100,
  default = NA_real_
)]
dt[edad_anios > 120 | edad_anios < 0, edad_anios := NA_real_]

# Contraste con la fecha de nacimiento
dt[, edad_nasc := as.numeric(DT_INTER - NASC) / 365.25]
resumen$edad_cod_tabla   <- dt[, .N, by = COD_IDADE][order(COD_IDADE)]
resumen$edad_concordante <- dt[!is.na(edad_nasc) & !is.na(edad_anios),
                               round(100 * mean(abs(edad_nasc - edad_anios) < 1.01), 2)]
resumen$edad_na          <- dt[, sum(is.na(edad_anios))]
dt[, edad_nasc := NULL]

# ---- 5. Coherencia de fechas -------------------------------------------------
dt[, dias_calc := as.integer(DT_SAIDA - DT_INTER)]
resumen$fechas <- dt[, .(
  inter_na         = sum(is.na(DT_INTER)),
  saida_na         = sum(is.na(DT_SAIDA)),
  saida_antes      = sum(dias_calc < 0, na.rm = TRUE),
  dias_igual       = sum(dias_calc == DIAS_PERM, na.rm = TRUE),
  dias_dif_1       = sum(abs(dias_calc - DIAS_PERM) == 1, na.rm = TRUE),
  dias_dif_mayor   = sum(abs(dias_calc - DIAS_PERM) > 1, na.rm = TRUE),
  inter_antes_2020 = sum(DT_INTER < as.IDate("2020-01-01"), na.rm = TRUE)
)]
# Diferencias por tipo de AIH (las de larga permanencia cubren solo un tramo)
resumen$fechas_por_ident <- dt[, .(n = .N,
  pct_coherente = round(100 * mean(abs(dias_calc - DIAS_PERM) <= 1, na.rm = TRUE), 2)),
  by = IDENT]

# ---- 6. Registros repetidos (N_AIH) ------------------------------------------
resumen$n_aih_unicos   <- uniqueN(dt$N_AIH)
resumen$n_aih_repetida <- dt[, .N, by = N_AIH][N > 1, .N]
resumen$rep_por_ident  <- dt[N_AIH %in% dt[, .N, by = N_AIH][N > 1, N_AIH], .N, by = IDENT]

# 6a. Duplicados idénticos (misma AIH, fechas, procedimiento y valor): se
#     conserva uno. Son la misma internación presentada dos veces.
clave_dup <- c("N_AIH", "DT_INTER", "DT_SAIDA", "PROC_REA", "VAL_TOT", "IDENT")
n0 <- nrow(dt)
setorder(dt, N_AIH, ANO_ARQ, MES_ARQ)
dt <- unique(dt, by = clave_dup)
resumen$dup_identicos <- n0 - nrow(dt)

# 6b. Una AIH con varios registros distintos (continuación o larga
#     permanencia, IDENT 3 o 5): se agregan en una sola internación, sumando
#     valores y días y tomando las fechas extremas. Los atributos del paciente,
#     del hospital y del desenlace se toman del último registro (el del alta).
cols_suma <- intersect(c("VAL_TOT", "VAL_SH", "VAL_SP", "VAL_SH_FED", "VAL_SP_FED",
                         "VAL_SH_GES", "VAL_SP_GES", "VAL_UTI", "VAL_UCI", "US_TOT",
                         "UTI_MES_TO", "UTI_INT_TO", "DIAR_ACOM", "QT_DIARIAS",
                         "DIAS_PERM"), names(dt))
dt[, n_registros := .N, by = N_AIH]
multi <- dt[n_registros > 1]
if (nrow(multi) > 0) {
  sumas  <- multi[, lapply(.SD, sum, na.rm = TRUE), by = N_AIH, .SDcols = cols_suma]
  fechas <- multi[, .(DT_INTER = min(DT_INTER, na.rm = TRUE),
                      DT_SAIDA = max(DT_SAIDA, na.rm = TRUE)), by = N_AIH]
  ultimo <- multi[, .SD[.N], by = N_AIH]
  ultimo[, c(cols_suma, "DT_INTER", "DT_SAIDA") := NULL]
  agregado <- Reduce(function(a, b) merge(a, b, by = "N_AIH"), list(ultimo, sumas, fechas))
  dt <- rbindlist(list(dt[n_registros == 1], agregado), use.names = TRUE, fill = TRUE)
}
dt[, dias_calc := as.integer(DT_SAIDA - DT_INTER)]
resumen$n_tras_dedup <- nrow(dt)
stopifnot(!anyDuplicated(dt$N_AIH))

# ---- 7. Costos nulos y extremos ----------------------------------------------
resumen$val_tot_na   <- dt[, sum(is.na(VAL_TOT))]
resumen$val_tot_cero <- dt[, sum(VAL_TOT <= 0, na.rm = TRUE)]

# Reglas de exclusión (cada una se cuenta en el informe)
excl <- list(
  "VAL_TOT nulo o <= 0"           = dt[, is.na(VAL_TOT) | VAL_TOT <= 0],
  "Fecha de salida antes del ingreso" = dt[, !is.na(dias_calc) & dias_calc < 0],
  "Diagnóstico principal fuera de S82" = dt[, is.na(DIAG_PRINC) | !startsWith(DIAG_PRINC, CID_PREFIJO)]
)
resumen$exclusiones <- data.table(regla = names(excl),
                                  n = vapply(excl, sum, numeric(1)))
dt <- dt[!Reduce(`|`, excl)]

# Extremos: se marcan, no se eliminan (son pagos reales; el modelo debe
# aprender de ellos). Criterio: Q3 + 3*RIC en escala logarítmica.
q <- quantile(log(dt$VAL_TOT), c(.25, .75))
lim_sup <- exp(q[2] + 3 * diff(q))
lim_inf <- exp(q[1] - 3 * diff(q))
dt[, atipico_costo := VAL_TOT > lim_sup | VAL_TOT < lim_inf]
resumen$atipicos <- list(lim_inf = unname(lim_inf), lim_sup = unname(lim_sup),
                         n = dt[, sum(atipico_costo)],
                         pct_valor = dt[, 100 * sum(VAL_TOT[atipico_costo]) / sum(VAL_TOT)])
resumen$n_final <- nrow(dt)

# ---- Selección de columnas ---------------------------------------------------
# Se eliminan vacías y constantes. Los identificadores N_AIH y CNES se
# conservan solo para unir fuentes y para la división train/test; no entran
# al modelo como tales.
descartar <- perfil[clasificacion %in% c("Vacía", "Constante", "Constante (solo ceros)"), variable]
descartar <- setdiff(descartar, c("VAL_TOT", "N_AIH", "CNES"))
dt[, (intersect(descartar, names(dt))) := NULL]
resumen$columnas_descartadas <- descartar

saveRDS(dt, file.path(DIR_PROC, "s82_limpio.rds"))
saveRDS(resumen, file.path(DIR_OUT, "resumen_limpieza.rds"))
message("Base limpia: ", format(nrow(dt), big.mark = "."), " internaciones, ",
        ncol(dt), " columnas.")
