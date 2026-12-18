# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 03: Ingeniería de variables, fuentes externas (IBGE/CNES) y análisis de proxies
# ==============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(lubridate)
  library(brpop)
  library(microdatasus)
  library(curl)
  library(lightgbm)
})

set.seed(2026)

DIR_DATA   <- "data"
DIR_CNES   <- file.path(DIR_DATA, "cnes")
DIR_RESULT <- "resultados"
dir.create(DIR_CNES, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

cat("=== [03_variables_y_proxies.R] Iniciando ingeniería de variables y análisis de proxies ===\n")
t0 <- Sys.time()

dt <- as.data.table(arrow::read_parquet(file.path(DIR_DATA, "k40_limpio.parquet")))
n_total <- nrow(dt)
cat(sprintf("Cargado k40_limpio.parquet: %s filas x %d columnas\n",
            format(n_total, big.mark = ","), ncol(dt)))

# ------------------------------------------------------------------------------
# 1. Fuente externa 1: Población municipal IBGE (paquete brpop, años 2024 y 2025)
# ------------------------------------------------------------------------------
cat("\n--- 1. Integrando población municipal IBGE (brpop) ---\n")
ibge_pop <- as.data.table(as.data.frame(brpop::mun_pop_totals(source = "ibge")))
ibge_pop <- ibge_pop[year %in% c(2024, 2025)]
# SIH utiliza código IBGE de 6 dígitos (primeros 6 dígitos del código de 7 dígitos)
ibge_pop[, mun6 := substr(sprintf("%07d", as.integer(code_muni)), 1, 6)]
ibge_pop <- ibge_pop[, .(pop_ibge = sum(pop, na.rm = TRUE)), by = .(mun6, anio = as.integer(year))]

dt[, mun_res6 := substr(trimws(as.character(MUNIC_RES)), 1, 6)]
dt[, mun_mov6 := substr(trimws(as.character(MUNIC_MOV)), 1, 6)]
dt[, anio_cmpt_int := as.integer(ANO_CMPT)]

# Join población municipio de residencia
dt <- merge(
  dt,
  ibge_pop[, .(mun_res6 = mun6, anio_cmpt_int = anio, pop_munic_res = pop_ibge)],
  by = c("mun_res6", "anio_cmpt_int"), all.x = TRUE, sort = FALSE
)

# Join población municipio del hospital
dt <- merge(
  dt,
  ibge_pop[, .(mun_mov6 = mun6, anio_cmpt_int = anio, pop_munic_mov = pop_ibge)],
  by = c("mun_mov6", "anio_cmpt_int"), all.x = TRUE, sort = FALSE
)

pct_match_ibge_res <- round(100 * mean(!is.na(dt$pop_munic_res)), 2)
pct_match_ibge_mov <- round(100 * mean(!is.na(dt$pop_munic_mov)), 2)
cat(sprintf("Emparejamiento IBGE (brpop): MUNIC_RES=%.2f%% | MUNIC_MOV=%.2f%%\n",
            pct_match_ibge_res, pct_match_ibge_mov))

dt[, log_pop_res := log1p(pop_munic_res)]
dt[, log_pop_mov := log1p(pop_munic_mov)]
dt[, porte_munic_mov := fcase(
  is.na(pop_munic_mov), "Sin información",
  pop_munic_mov < 20000, "Pequeño (<20 mil)",
  pop_munic_mov < 100000, "Mediano-pequeño (20-100 mil)",
  pop_munic_mov < 500000, "Mediano-grande (100-500 mil)",
  default = "Metrópoli (>500 mil)"
)]

# ------------------------------------------------------------------------------
# 2. Fuente externa 2: Características de hospitales CNES (CNES-LT y CNES-ST, 2025-06)
# ------------------------------------------------------------------------------
cat("\n--- 2. Integrando características de hospitales CNES (LT + ST, ref. 2025-06) ---\n")
ruta_cnes_cache <- file.path(DIR_CNES, "cnes_hospitales_202506.parquet")

if (!file.exists(ruta_cnes_cache)) {
  UFS_BRASIL <- c(
    "AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO",
    "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
    "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"
  )
  read_dbc_fn <- getFromNamespace("read_dbc", "microdatasus")
  url_base_cnes <- "https://datasus-ftp-mirror.nyc3.cdn.digitaloceanspaces.com/CNES/200508_/Dados"

  lista_lt <- vector("list", length(UFS_BRASIL))
  lista_st <- vector("list", length(UFS_BRASIL))

  for (i in seq_along(UFS_BRASIL)) {
    uf <- UFS_BRASIL[i]
    # Descargar CNES-LT (leitos/camas)
    f_lt <- tempfile(pattern = paste0("LT", uf, "_"), fileext = ".dbc")
    ok_lt <- tryCatch({
      curl::curl_download(
        sprintf("%s/LT/LT%s2506.dbc", url_base_cnes, uf),
        destfile = f_lt, quiet = TRUE
      )
      lt <- as.data.table(read_dbc_fn(f_lt))
      lt[, cnes7 := sprintf("%07s", trimws(as.character(CNES)))]
      lt[, cnes7 := gsub(" ", "0", cnes7)]
      lt[, qt_exist := suppressWarnings(as.numeric(as.character(QT_EXIST)))]
      lt[, qt_sus   := suppressWarnings(as.numeric(as.character(QT_SUS)))]
      lt[, tp_leito := trimws(as.character(TP_LEITO))]
      agg_lt <- lt[, .(
        cnes_leitos_total      = sum(qt_exist, na.rm = TRUE),
        cnes_leitos_sus        = sum(qt_sus, na.rm = TRUE),
        cnes_leitos_cirurgicos = sum(fifelse(tp_leito == "1", qt_exist, 0), na.rm = TRUE),
        cnes_leitos_uci        = sum(fifelse(tp_leito == "3", qt_exist, 0), na.rm = TRUE),
        cnes_leitos_uci_sus    = sum(fifelse(tp_leito == "3", qt_sus, 0), na.rm = TRUE)
      ), by = cnes7]
      unlink(f_lt)
      agg_lt
    }, error = function(e) {
      if (file.exists(f_lt)) unlink(f_lt)
      NULL
    })
    lista_lt[[i]] <- ok_lt

    # Descargar CNES-ST (establecimientos)
    f_st <- tempfile(pattern = paste0("ST", uf, "_"), fileext = ".dbc")
    ok_st <- tryCatch({
      curl::curl_download(
        sprintf("%s/ST/ST%s2506.dbc", url_base_cnes, uf),
        destfile = f_st, quiet = TRUE
      )
      st <- as.data.table(read_dbc_fn(f_st))
      st[, cnes7 := sprintf("%07s", trimws(as.character(CNES)))]
      st[, cnes7 := gsub(" ", "0", cnes7)]
      sub_st <- unique(st[, .(
        cnes7,
        cnes_tp_unid  = trimws(as.character(TP_UNID)),
        cnes_atividad = trimws(as.character(ATIVIDAD)),
        cnes_urgemerg = suppressWarnings(as.integer(as.character(URGEMERG))),
        cnes_centrcir = suppressWarnings(as.integer(as.character(CENTRCIR))),
        cnes_leithosp = suppressWarnings(as.integer(as.character(LEITHOSP)))
      )], by = "cnes7")
      unlink(f_st)
      sub_st
    }, error = function(e) {
      if (file.exists(f_st)) unlink(f_st)
      NULL
    })
    lista_st[[i]] <- ok_st
  }

  cnes_lt_all <- rbindlist(lista_lt, fill = TRUE)[, .(
    cnes_leitos_total      = sum(cnes_leitos_total, na.rm = TRUE),
    cnes_leitos_sus        = sum(cnes_leitos_sus, na.rm = TRUE),
    cnes_leitos_cirurgicos = sum(cnes_leitos_cirurgicos, na.rm = TRUE),
    cnes_leitos_uci        = sum(cnes_leitos_uci, na.rm = TRUE),
    cnes_leitos_uci_sus    = sum(cnes_leitos_uci_sus, na.rm = TRUE)
  ), by = cnes7]

  cnes_st_all <- unique(rbindlist(lista_st, fill = TRUE), by = "cnes7")
  cnes_hosp <- merge(cnes_st_all, cnes_lt_all, by = "cnes7", all = TRUE)

  # Imputar 0 camas para establecimientos sin registro en LT
  for (col in c("cnes_leitos_total", "cnes_leitos_sus", "cnes_leitos_cirurgicos",
                "cnes_leitos_uci", "cnes_leitos_uci_sus")) {
    set(cnes_hosp, i = which(is.na(cnes_hosp[[col]])), j = col, value = 0)
  }

  cnes_hosp[, cnes_pct_leitos_sus := fifelse(
    cnes_leitos_total > 0, round(100 * cnes_leitos_sus / cnes_leitos_total, 2), 0
  )]
  cnes_hosp[, cnes_tiene_uci := as.integer(cnes_leitos_uci > 0)]
  cnes_hosp[, cnes_ensino := as.integer(cnes_atividad %in% c("01", "02", "03"))]
  cnes_hosp[, cnes_tp_unid_desc := fcase(
    cnes_tp_unid == "05", "Hospital General",
    cnes_tp_unid == "07", "Hospital Especializado",
    cnes_tp_unid == "62", "Hospital-Día",
    cnes_tp_unid == "15", "Unidad Mixta",
    cnes_tp_unid %in% c("20", "21"), "Pronto Socorro",
    default = "Otro establecimiento"
  )]

  arrow::write_parquet(cnes_hosp, ruta_cnes_cache, compression = "snappy")
  cat(sprintf("CNES descargado y cacheado: %s establecimientos en %s\n",
              format(nrow(cnes_hosp), big.mark = ","), ruta_cnes_cache))
} else {
  cnes_hosp <- as.data.table(arrow::read_parquet(ruta_cnes_cache))
  cat(sprintf("CNES cargado desde caché: %s establecimientos\n",
              format(nrow(cnes_hosp), big.mark = ",")))
}

dt[, cnes7 := gsub(" ", "0", sprintf("%07s", trimws(as.character(CNES))))]
dt <- merge(dt, cnes_hosp, by = "cnes7", all.x = TRUE, sort = FALSE)
pct_match_cnes <- round(100 * mean(!is.na(dt$cnes_tp_unid)), 2)
cat(sprintf("Emparejamiento CNES (2025-06): %.2f%% de las internaciones K40\n", pct_match_cnes))

# ------------------------------------------------------------------------------
# 3. Ingeniería de variables derivadas (paciente, geografía, tiempo, clínica)
# ------------------------------------------------------------------------------
cat("\n--- 3. Construyendo variables derivadas ---\n")

# Geografía: UF y macrorregión de Brasil
mapa_region <- data.table(
  UF_ARCHIVO = c(
    "AC","AM","AP","PA","RO","RR","TO",
    "AL","BA","CE","MA","PB","PE","PI","RN","SE",
    "DF","GO","MS","MT",
    "ES","MG","RJ","SP",
    "PR","RS","SC"
  ),
  region = c(
    rep("Norte", 7),
    rep("Nordeste", 9),
    rep("Centro-Oeste", 4),
    rep("Sudeste", 4),
    rep("Sur", 3)
  )
)
dt <- merge(dt, mapa_region, by = "UF_ARCHIVO", all.x = TRUE, sort = FALSE)

# Movilidad del paciente
dt[, fuera_municipio := as.integer(mun_res6 != mun_mov6)]
dt[, fuera_uf := as.integer(substr(mun_res6, 1, 2) != substr(mun_mov6, 1, 2))]

# Grupos de edad
dt[, grupo_edad := fcase(
  is.na(edad_anios), "Sin dato",
  edad_anios < 1, "<1 año (lactante)",
  edad_anios < 15, "1-14 años (pediátrico)",
  edad_anios < 40, "15-39 años (adulto joven)",
  edad_anios < 60, "40-59 años (adulto medio)",
  edad_anios < 75, "60-74 años (adulto mayor)",
  default = "75+ años (longevo)"
)]
dt[, es_extranjero := as.integer(!is.na(NACIONAL) & NACIONAL != "010")]

# Temporalidad
dt[, anio_inter := year(fecha_inter)]
dt[, mes_inter  := month(fecha_inter)]
dt[, trimestre_cmpt := paste0(ANO_CMPT, "-Q", ceiling(as.integer(MES_CMPT) / 3))]
dt[, dia_semana_num := wday(fecha_inter, week_start = 1)] # 1=Lun .. 7=Dom
dias_es <- c("Lunes", "Martes", "Miércoles", "Jueves", "Viernes", "Sábado", "Domingo")
dt[, dia_semana_inter := dias_es[dia_semana_num]]
dt[, es_fin_semana_inter := as.integer(dia_semana_num >= 6L)]
dt[, mes_cmpt_num := as.integer(MES_CMPT)]
dt[, tiempo_mes_idx := (as.integer(ANO_CMPT) - 2024L) * 12L + as.integer(MES_CMPT)]

# Subcategorías clínicas K40
dt[, k40_bilateral   := as.integer(DIAG_PRINC %in% c("K400", "K401", "K402"))]
dt[, k40_obstruccion := as.integer(DIAG_PRINC %in% c("K400", "K403"))]
dt[, k40_gangrena    := as.integer(DIAG_PRINC %in% c("K401", "K404"))]
dt[, k40_complicada  := as.integer(DIAG_PRINC %in% c("K400", "K401", "K403", "K404"))]

# Diagnósticos secundarios (DIAGSEC1 a DIAGSEC9)
cols_diagsec <- paste0("DIAGSEC", 1:9)
cols_diagsec <- intersect(cols_diagsec, names(dt))
mat_sec <- sapply(cols_diagsec, function(col) {
  x <- dt[[col]]
  as.integer(!is.na(x) & x != "" & x != "0000")
})
dt[, n_diag_sec := rowSums(mat_sec)]
dt[, tiene_diag_sec := as.integer(n_diag_sec > 0L)]

# Capítulo CID-10 del diagnóstico secundario 1
clasificar_cap_cid10 <- function(cod) {
  letra <- substr(toupper(trimws(cod)), 1, 1)
  fcase(
    is.na(cod) | cod == "" | cod == "0000", "Sin diagnóstico secundario",
    letra %in% c("A", "B"), "Cap I: Infecciosas",
    letra == "C" | (letra == "D" & substr(cod, 2, 2) %in% c("0","1","2","3","4")), "Cap II: Neoplasias",
    letra == "D", "Cap III: Sangre/Inmunidad",
    letra == "E", "Cap IV: Endocrinas/Metabólicas",
    letra == "F", "Cap V: Mentales",
    letra == "G", "Cap VI: Sistema nervioso",
    letra == "I", "Cap IX: Circulatorio",
    letra == "J", "Cap X: Respiratorio",
    letra == "K", "Cap XI: Digestivo (otra hernia/complic.)",
    letra == "L", "Cap XII: Piel",
    letra == "M", "Cap XIII: Osteomuscular",
    letra == "N", "Cap XIV: Genitourinario",
    letra == "P", "Cap XVI: Perinatal",
    letra == "Q", "Cap XVII: Malformaciones congénitas",
    letra == "R", "Cap XVIII: Síntomas y signos",
    letra %in% c("S", "T"), "Cap XIX: Traumatismos/Complic. quirúrg.",
    letra %in% c("V", "W", "X", "Y"), "Cap XX: Causas externas",
    letra == "Z", "Cap XXI: Factores de contacto",
    default = "Otros capítulos"
  )
}
dt[, cap_diagsec1 := clasificar_cap_cid10(DIAGSEC1)]

# Agrupación clínica SIGTAP de procedimientos (PROC_REA y PROC_SOLIC)
agrupar_proc_sigtap <- function(cod) {
  fcase(
    cod == "0407040102", "Hernioplastia inguinal unilateral",
    cod == "0407040099", "Hernioplastia inguinal bilateral",
    cod == "0415010012", "Cirugías múltiples",
    cod == "0407040137", "Herniorrafia inguinal videolaparoscópica",
    cod == "0407040110", "Hernioplastia recidivante",
    cod == "0407040145", "Herniorrafia estrangulada sin resección",
    cod == "0407020292", "Herniorrafia estrangulada con resección",
    cod %in% c("0407040080", "0407040129", "0407040064", "0407040226"), "Otra hernioplastia abdominal/pediátrica",
    cod == "0415020034", "Cirugías secuenciales",
    startsWith(cod, "030106") | startsWith(cod, "0303") | startsWith(cod, "0304"), "Atención clínica/urgencia sin cirugía",
    default = "Otros procedimientos"
  )
}

dt[, proc_rea_grupo   := agrupar_proc_sigtap(PROC_REA)]
dt[, proc_solic_grupo := agrupar_proc_sigtap(PROC_SOLIC)]
dt[, cambio_proc      := as.integer(PROC_REA != PROC_SOLIC)]

# Top 25 códigos exactos de PROC_REA y PROC_SOLIC (el resto -> "OTROS")
top25_proc_rea   <- dt[, .N, by = PROC_REA][order(-N)][1:25, PROC_REA]
top25_proc_solic <- dt[, .N, by = PROC_SOLIC][order(-N)][1:25, PROC_SOLIC]
dt[, proc_rea_top   := fifelse(PROC_REA %in% top25_proc_rea, PROC_REA, "OTROS")]
dt[, proc_solic_top := fifelse(PROC_SOLIC %in% top25_proc_solic, PROC_SOLIC, "OTROS")]

# Limpiar FAEC_TP y REGCT
dt[, faec_tp_clean := fifelse(is.na(FAEC_TP) | FAEC_TP == "000000", "Sin_FAEC", FAEC_TP)]
dt[, es_faec_pnrf  := as.integer(faec_tp_clean == "040080")]
dt[, regct_clean   := fifelse(is.na(REGCT) | REGCT == "0000", "Regular", REGCT)]
dt[, tiene_regct_especial := as.integer(regct_clean != "Regular")]

# Interacciones / derivadas de estancia y UCI
dt[, dias_sin_uci := pmax(0, DIAS_PERM - UTI_MES_TO)]
dt[, prop_dias_uci := fifelse(DIAS_PERM > 0, UTI_MES_TO / DIAS_PERM, 0)]
dt[, diff_diarias_perm := QT_DIARIAS - DIAS_PERM]

# ------------------------------------------------------------------------------
# 4. Definición de particiones reproducibles y volumen hospitalario SIN FUGA
# ------------------------------------------------------------------------------
cat("\n--- 4. Definiendo particiones (temporal y 80/20) y volumen hospitalario sin fuga ---\n")

# Partición principal: Temporal (Train = 2024-01 a 2025-06 [18m]; Test = 2025-07 a 2025-12 [6m])
dt[, split_temporal := fifelse(
  ANO_CMPT == 2024 | (ANO_CMPT == 2025 & MES_CMPT <= 6),
  "train", "test"
)]

# Partición de respaldo: Aleatoria 80/20
set.seed(2026)
idx_rand_train <- sample.int(nrow(dt), size = floor(0.80 * nrow(dt)))
dt[, split_aleatorio := "test"]
dt[idx_rand_train, split_aleatorio := "train"]

# Volumen de casos K40 del hospital calculado SOLO en cada conjunto de entrenamiento
vol_temp <- dt[split_temporal == "train", .(
  vol_k40_hosp_temp = .N,
  tasa_faec_hosp_temp = mean(FINANC == "04"),
  tasa_urg_hosp_temp  = mean(CAR_INT == "02"),
  tasa_uci_hosp_temp  = mean(uso_uci_bin == 1L)
), by = cnes7]

dt <- merge(dt, vol_temp, by = "cnes7", all.x = TRUE, sort = FALSE)
dt[is.na(vol_k40_hosp_temp), `:=`(
  vol_k40_hosp_temp = 0L,
  tasa_faec_hosp_temp = mean(dt[split_temporal == "train", FINANC == "04"]),
  tasa_urg_hosp_temp  = mean(dt[split_temporal == "train", CAR_INT == "02"]),
  tasa_uci_hosp_temp  = mean(dt[split_temporal == "train", uso_uci_bin == 1L])
)]
dt[, log_vol_hosp_temp := log1p(vol_k40_hosp_temp)]

vol_rand <- dt[split_aleatorio == "train", .(
  vol_k40_hosp_rand = .N,
  tasa_faec_hosp_rand = mean(FINANC == "04"),
  tasa_urg_hosp_rand  = mean(CAR_INT == "02"),
  tasa_uci_hosp_rand  = mean(uso_uci_bin == 1L)
), by = cnes7]

dt <- merge(dt, vol_rand, by = "cnes7", all.x = TRUE, sort = FALSE)
dt[is.na(vol_k40_hosp_rand), `:=`(
  vol_k40_hosp_rand = 0L,
  tasa_faec_hosp_rand = mean(dt[split_aleatorio == "train", FINANC == "04"]),
  tasa_urg_hosp_rand  = mean(dt[split_aleatorio == "train", CAR_INT == "02"]),
  tasa_uci_hosp_rand  = mean(dt[split_aleatorio == "train", uso_uci_bin == 1L])
)]
dt[, log_vol_hosp_rand := log1p(vol_k40_hosp_rand)]

cat(sprintf("Split temporal: train=%s (%.1f%%) | test=%s (%.1f%%)\n",
            format(sum(dt$split_temporal == "train"), big.mark = ","),
            100 * mean(dt$split_temporal == "train"),
            format(sum(dt$split_temporal == "test"), big.mark = ","),
            100 * mean(dt$split_temporal == "test")))

# ------------------------------------------------------------------------------
# 5. Análisis riguroso de VARIABLES PROXY del costo (Evidencia matemática y empírica)
# ------------------------------------------------------------------------------
cat("\n--- 5. Evidencia matemática y empírica de variables PROXY ---\n")

# 5a. Identidades contables exactas
diff_sh_sp <- abs((dt$VAL_SH + dt$VAL_SP) - dt$VAL_TOT)
suma_completa <- dt$VAL_SH + dt$VAL_SP + dt$VAL_SH_FED + dt$VAL_SP_FED + dt$VAL_SH_GES + dt$VAL_SP_GES
diff_suma_completa <- abs(suma_completa - dt$VAL_TOT)

pct_exact_sh_sp <- round(100 * mean(diff_sh_sp < 0.05), 4)
pct_exact_completa <- round(100 * mean(diff_suma_completa < 0.05), 4)
max_diff_completa <- round(max(diff_suma_completa, na.rm = TRUE), 4)

ratio_usd <- dt$VAL_TOT / dt$US_TOT
cat(sprintf("Identidad VAL_SH + VAL_SP == VAL_TOT (<0.05 R$): %.4f%%\n", pct_exact_sh_sp))
cat(sprintf("Identidad VAL_SH + VAL_SP + VAL_SH_FED + VAL_SP_FED + VAL_SH_GES + VAL_SP_GES == VAL_TOT (<0.05 R$): %.4f%% (max diff=%.4f)\n",
            pct_exact_completa, max_diff_completa))
cat(sprintf("Razón VAL_TOT / US_TOT (tipo de cambio implícito): mediana=%.2f, rango=[%.2f, %.2f]\n",
            median(ratio_usd, na.rm = TRUE), min(ratio_usd, na.rm = TRUE), max(ratio_usd, na.rm = TRUE)))

proxies_activas <- c(
  "US_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_SH_FED", "VAL_SP_FED",
  "VAL_UCI", "VAL_SH_GES", "VAL_SP_GES"
)

desc_proxies <- c(
  US_TOT     = "Valor total de la AIH convertido a dólares (USD)",
  VAL_SH     = "Componente de servicios hospitalarios de VAL_TOT (R$)",
  VAL_SP     = "Componente de servicios profesionales de VAL_TOT (R$)",
  VAL_UTI    = "Valor monetario facturado por diarias de UCI (R$, incluido en VAL_TOT)",
  VAL_SH_FED = "Complemento federal a servicios hospitalarios (R$, PNRF/FAEC)",
  VAL_SP_FED = "Complemento federal a servicios profesionales (R$, PNRF/FAEC)",
  VAL_UCI    = "Valor monetario facturado por unidad intermedia (R$)",
  VAL_SH_GES = "Complemento del gestor local a servicios hospitalarios (R$)",
  VAL_SP_GES = "Complemento del gestor local a servicios profesionales (R$)"
)

evidencia_proxies <- rbindlist(lapply(proxies_activas, function(v) {
  x <- dt[[v]]
  idx_nz <- which(!is.na(x) & x > 0)
  cor_p <- round(cor(x, dt$VAL_TOT, use = "complete.obs", method = "pearson"), 4)
  cor_s <- round(cor(x, dt$VAL_TOT, use = "complete.obs", method = "spearman"), 4)
  cor_nz <- if (length(idx_nz) > 20) {
    round(cor(x[idx_nz], dt$VAL_TOT[idx_nz], method = "pearson"), 4)
  } else NA_real_

  data.table(
    variable = v,
    descripcion = unname(desc_proxies[v]),
    n_no_cero = length(idx_nz),
    pct_no_cero = round(100 * length(idx_nz) / nrow(dt), 2),
    cor_pearson_global = cor_p,
    cor_spearman_global = cor_s,
    cor_pearson_en_no_cero = cor_nz,
    decision = "ELIMINAR (proxy directo/componente del costo)"
  )
}))
fwrite(evidencia_proxies, file.path(DIR_RESULT, "evidencia_proxies.csv"))
print(evidencia_proxies)

# 5b. Experimento predictivo (LightGBM con pérdida L1) comparando:
#     - Con proxies (trampa) vs Sin proxies (base limpia)
#     - Ablación de variables DISCUTIBLES: PROC_REA, DIAS_PERM, UTI_MES_TO y escenario solo ex-ante
cat("\n--- 6. Experimento LightGBM: impacto de proxies y variables discutibles ---\n")

wape_fn <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae_fn  <- function(y, yhat) mean(abs(y - yhat))
rmse_fn <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2_fn   <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)

# Helper para entrenar LightGBM rápido en split temporal
evaluar_escenario_lgb <- function(dt_in, vars_num, vars_cat, nombre) {
  vars_use <- c(vars_num, vars_cat)
  d_sub <- copy(dt_in[, c("VAL_TOT", "split_temporal", vars_use), with = FALSE])

  # Convertir categóricas a enteros (códigos consistentes entre train y test)
  for (vc in vars_cat) {
    vals <- as.character(d_sub[[vc]])
    vals[is.na(vals)] <- "DESCONOCIDO"
    fac <- factor(vals)
    set(d_sub, j = vc, value = as.integer(fac))
  }

  tr <- d_sub[split_temporal == "train"]
  te <- d_sub[split_temporal == "test"]

  X_tr <- as.matrix(tr[, ..vars_use])
  y_tr <- tr$VAL_TOT
  X_te <- as.matrix(te[, ..vars_use])
  y_te <- te$VAL_TOT

  dtrain <- lgb.Dataset(
    data = X_tr, label = y_tr,
    categorical_feature = vars_cat
  )

  params <- list(
    objective = "regression_l1",
    metric = "l1",
    learning_rate = 0.08,
    num_leaves = 63L,
    min_data_in_leaf = 40L,
    feature_fraction = 0.85,
    bagging_fraction = 0.85,
    bagging_freq = 1L,
    seed = 2026L,
    num_threads = 4L,
    verbose = -1L
  )

  mod <- lgb.train(params = params, data = dtrain, nrounds = 300L, verbose = -1L)
  pred <- pmax(0, predict(mod, X_te))

  imp <- lgb.importance(mod, percentage = TRUE)
  top3 <- paste(sprintf("%s (%.1f%%)", head(imp$Feature, 3), 100 * head(imp$Gain, 3)), collapse = "; ")

  data.table(
    escenario = nombre,
    n_features = length(vars_use),
    wape_test_pct = round(wape_fn(y_te, pred), 3),
    mae_test_rs   = round(mae_fn(y_te, pred), 2),
    rmse_test_rs  = round(rmse_fn(y_te, pred), 2),
    r2_test       = round(r2_fn(y_te, pred), 4),
    top3_variables_gain = top3
  )
}

# Definir bloques de variables limpias (SIN ningún proxy VAL_* ni US_TOT)
vars_num_base <- c(
  "edad_anios", "flag_edad_implausible", "es_extranjero",
  "fuera_municipio", "fuera_uf", "log_pop_res", "log_pop_mov",
  "cnes_leitos_total", "cnes_leitos_sus", "cnes_leitos_cirurgicos",
  "cnes_leitos_uci", "cnes_pct_leitos_sus", "cnes_tiene_uci",
  "cnes_ensino", "cnes_urgemerg", "cnes_centrcir",
  "log_vol_hosp_temp", "tasa_faec_hosp_temp", "tasa_urg_hosp_temp", "tasa_uci_hosp_temp",
  "mes_cmpt_num", "mes_inter", "dia_semana_num", "es_fin_semana_inter",
  "k40_bilateral", "k40_obstruccion", "k40_gangrena", "k40_complicada",
  "n_diag_sec", "tiene_diag_sec", "es_faec_pnrf", "tiene_regct_especial"
)

vars_cat_base <- c(
  "UF_ARCHIVO", "region", "sexo_desc", "raca_cor_desc",
  "DIAG_PRINC", "cap_diagsec1", "car_int_desc", "espec_desc",
  "complex_desc", "financ_desc", "faec_tp_clean",
  "gestao_desc", "nat_jur_grupo", "regct_clean",
  "cnes_tp_unid_desc", "porte_munic_mov", "proc_solic_top", "proc_solic_grupo"
)

vars_proc_rea_num <- c("cambio_proc")
vars_proc_rea_cat <- c("proc_rea_top", "proc_rea_grupo")

vars_estancia_num <- c("DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "diff_diarias_perm")
vars_uci_num      <- c("UTI_MES_TO", "UTI_INT_TO", "uso_uci_bin", "uso_ucint_bin", "dias_sin_uci", "prop_dias_uci")
vars_uci_cat      <- c("marca_uti_grupo")
vars_egreso_num   <- c("MORTE")
vars_egreso_cat   <- c("cobranca_grupo")

num_limpio_completo <- c(vars_num_base, vars_proc_rea_num, vars_estancia_num, vars_uci_num, vars_egreso_num)
cat_limpio_completo <- c(vars_cat_base, vars_proc_rea_cat, vars_uci_cat, vars_egreso_cat)

res_exp <- rbindlist(list(
  evaluar_escenario_lgb(
    dt, c(num_limpio_completo, "VAL_SH", "VAL_SP", "US_TOT"), cat_limpio_completo,
    "1. TRAMPA: Con proxies directos (VAL_SH + VAL_SP + US_TOT)"
  ),
  evaluar_escenario_lgb(
    dt, c(num_limpio_completo, "VAL_SH_FED", "VAL_UTI"), cat_limpio_completo,
    "2. TRAMPA PARCIAL: Con proxies parciales (VAL_SH_FED + VAL_UTI)"
  ),
  evaluar_escenario_lgb(
    dt, num_limpio_completo, cat_limpio_completo,
    "3. LIMPIO COMPLETO: Sin proxies (con PROC_REA, DIAS_PERM, UTI_MES_TO)"
  ),
  evaluar_escenario_lgb(
    dt, setdiff(num_limpio_completo, vars_proc_rea_num),
    setdiff(cat_limpio_completo, vars_proc_rea_cat),
    "4. Ablación: Sin PROC_REA (solo PROC_SOLIC + estancia + UCI)"
  ),
  evaluar_escenario_lgb(
    dt, setdiff(num_limpio_completo, c(vars_estancia_num, "dias_sin_uci", "prop_dias_uci")),
    cat_limpio_completo,
    "5. Ablación: Sin DIAS_PERM / QT_DIARIAS / DIAR_ACOM"
  ),
  evaluar_escenario_lgb(
    dt, setdiff(num_limpio_completo, vars_uci_num),
    setdiff(cat_limpio_completo, vars_uci_cat),
    "6. Ablación: Sin UTI_MES_TO / MARCA_UTI / UCI"
  ),
  evaluar_escenario_lgb(
    dt, vars_num_base, vars_cat_base,
    "7. Solo ex-ante al ingreso (sin PROC_REA, estancia, UCI ni egreso)"
  )
))

fwrite(res_exp, file.path(DIR_RESULT, "experimento_proxies_y_discutibles.csv"))
cat("\nResultados comparativos (proxies vs variables discutibles, test temporal 2025-S2):\n")
print(res_exp[, .(escenario, n_features, wape_test_pct, mae_test_rs, r2_test)])

# ------------------------------------------------------------------------------
# 7. Eliminación definitiva de TODAS las variables proxy y guardado del dataset final
# ------------------------------------------------------------------------------
cols_proxies_eliminar <- intersect(proxies_activas, names(dt))
dt[, (cols_proxies_eliminar) := NULL]

# Verificación de seguridad: ninguna columna VAL_* (excepto VAL_TOT) ni US_TOT permanece
restantes_val <- setdiff(grep("^VAL_|US_TOT|TOT_PT_SP", names(dt), value = TRUE), "VAL_TOT")
stopifnot(length(restantes_val) == 0L)

ruta_features <- file.path(DIR_DATA, "k40_features.parquet")
arrow::write_parquet(dt, ruta_features, compression = "snappy")

resumen_fp <- list(
  n_filas = nrow(dt),
  n_cols_final = ncol(dt),
  pct_match_ibge_res = pct_match_ibge_res,
  pct_match_ibge_mov = pct_match_ibge_mov,
  pct_match_cnes = pct_match_cnes,
  n_hospitales_unicos = uniqueN(dt$cnes7),
  n_municipios_res = uniqueN(dt$mun_res6),
  n_municipios_mov = uniqueN(dt$mun_mov6),
  pct_exact_sh_sp = pct_exact_sh_sp,
  pct_exact_completa = pct_exact_completa,
  max_diff_completa = max_diff_completa,
  mediana_ratio_usd = round(median(ratio_usd, na.rm = TRUE), 3),
  proxies_eliminadas = cols_proxies_eliminar,
  vars_num_modelo = num_limpio_completo,
  vars_cat_modelo = cat_limpio_completo,
  n_train_temporal = sum(dt$split_temporal == "train"),
  n_test_temporal = sum(dt$split_temporal == "test"),
  n_train_aleatorio = sum(dt$split_aleatorio == "train"),
  n_test_aleatorio = sum(dt$split_aleatorio == "test")
)
saveRDS(resumen_fp, file.path(DIR_RESULT, "resumen_features_proxies.rds"))

dur <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)
cat(sprintf(
  "\n=== [03_variables_y_proxies.R] Finalizado en %.2f s | Guardado %s (%s filas x %d cols, %.2f MB) ===\n",
  dur, ruta_features, format(nrow(dt), big.mark = ","), ncol(dt),
  file.info(ruta_features)$size / (1024^2)
))
