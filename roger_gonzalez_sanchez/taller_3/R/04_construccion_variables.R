# =============================================================================
# 04_construccion_variables.R
# Construcción de variables (sección 4.2) e integración de fuentes externas.
# Entrada: data/procesados/base_limpia.parquet y data/externos/*
# Salida:  data/procesados/base_modelo.parquet (una fila por internación)
# =============================================================================

source("R/00_configuracion.R")
message("== 04 Construcción de variables ==")

base <- arrow::read_parquet(file.path(DIR_PROCESADOS, "base_limpia.parquet"))

leer_si_existe <- function(ruta, lector) if (file.exists(ruta)) lector(ruta) else NULL
cnes_hosp <- leer_si_existe(file.path(DIR_EXTERNOS, "cnes_lt_hospital.parquet"), arrow::read_parquet)
pop_mun   <- leer_si_existe(file.path(DIR_EXTERNOS, "ibge_poblacion_municipios.csv"),
                            function(r) readr::read_csv(r, col_types = "ccdc"))
sigtap    <- leer_si_existe(file.path(DIR_EXTERNOS, "sigtap_procedimientos.csv"),
                            function(r) readr::read_csv(r, col_types = "cc"))

# ---- Diagnósticos secundarios -----------------------------------------------------
dx_cols <- intersect(paste0("DIAGSEC", 1:9), names(base))
mat_dx <- vapply(dx_cols, function(v) es_cid_valido(base[[v]]), logical(nrow(base)))
tiene_dx <- function(regex) {
  if (length(dx_cols) == 0) return(rep(0L, nrow(base)))
  as.integer(Reduce(`|`, lapply(dx_cols, function(v) {
    grepl(regex, toupper(trimws(coalesce(base[[v]], ""))))
  })))
}

base <- base |>
  mutate(
    n_diag_sec = if (length(dx_cols) > 0) as.integer(rowSums(mat_dx)) else 0L,
    tiene_diag_sec = as.integer(n_diag_sec > 0),
    capitulo_diagsec1 = coalesce(capitulo_cid(columna(base, "DIAGSEC1")), "Sin diagnóstico secundario"),
    dx_hta = tiene_dx("^I1[0-5]"),        # hipertensión
    dx_diabetes = tiene_dx("^E1[0-4]"),   # diabetes mellitus
    dx_renal = tiene_dx("^N1[7-9]"),      # insuficiencia renal aguda o crónica
    dx_retencion = tiene_dx("^R33"),      # retención urinaria
    dx_litiasis = tiene_dx("^N2[0-3]"),   # litiasis urinaria
    dx_itu = tiene_dx("^N390|^N30|^N10")  # infección urinaria
  )

# ---- Paciente, territorio y calendario ------------------------------------------------
base <- base |>
  mutate(
    grupo_edad = cut(edad_anios, c(-Inf, 49, 59, 69, 79, Inf),
                     labels = c("<50", "50-59", "60-69", "70-79", "80+")),
    munic_res = norm_codigo(MUNIC_RES, 6),
    munic_mov = norm_codigo(MUNIC_MOV, 6),
    uf_hosp = coalesce(uf_desde_municipio(munic_mov), ARQ_UF),
    region_hosp = region_desde_uf(uf_hosp),
    uf_res = uf_desde_municipio(munic_res),
    region_res = coalesce(region_desde_uf(uf_res), "Sin información"),
    fuera_municipio = as.integer(munic_res != munic_mov),
    fuera_uf = as.integer(substr(munic_res, 1, 2) != substr(munic_mov, 1, 2)),
    mes_inter = as.integer(format(fecha_inter, "%m")),
    dia_semana_inter = DIAS_SEMANA[as.integer(format(fecha_inter, "%u"))],
    fin_de_semana = as.integer(dia_semana_inter %in% c("Sábado", "Domingo")),
    anio_inter = as.integer(format(fecha_inter, "%Y"))
  )

# ---- Procedimiento y UCI --------------------------------------------------------------
base <- base |>
  mutate(
    proc_rea = norm_codigo(PROC_REA, 10),
    proc_solic = norm_codigo(PROC_SOLIC, 10),
    subgrupo_proc = substr(proc_rea, 1, 4),           # grupo + subgrupo SIGTAP
    proc_quirurgico = as.integer(substr(proc_rea, 1, 2) == "04"),
    cambio_proc = as.integer(proc_rea != proc_solic),
    uso_uci = as.integer(dias_uci > 0 | (!is.na(marca_uti_cod) & marca_uti_cod > 0)),
    cnes = norm_codigo(CNES, 7)
  ) |>
  add_count(cnes, name = "volumen_hosp")   # internaciones N40 del hospital en 2 años

# ---- Fuentes externas --------------------------------------------------------------------
if (!is.null(cnes_hosp)) {
  base <- base |> left_join(cnes_hosp, by = c("cnes" = "CNES"))
} else {
  base <- base |> mutate(tipo_unidad_cod = NA_character_, camas_total = NA_real_,
                         camas_sus = NA_real_, camas_complementarias = NA_real_)
}
base <- base |> mutate(tipo_unidad = decodificar_tipo_unidad(tipo_unidad_cod))

if (!is.null(pop_mun)) {
  base <- base |>
    left_join(pop_mun |> select(cod_mun6, pop_mun_hosp = poblacion), by = c("munic_mov" = "cod_mun6")) |>
    left_join(pop_mun |> select(cod_mun6, pop_mun_res = poblacion), by = c("munic_res" = "cod_mun6"))
} else {
  base <- base |> mutate(pop_mun_hosp = NA_real_, pop_mun_res = NA_real_)
}
base <- base |>
  mutate(log_pop_mun_hosp = log10(pop_mun_hosp),
         log_pop_mun_res = log10(pop_mun_res))

etiquetar_proc <- function(cod) {
  if (is.null(sigtap)) return(cod)
  nombre <- sigtap$proc_nombre[match(cod, sigtap$proc)]
  ifelse(is.na(nombre), cod,
         paste(cod, str_trunc(str_to_sentence(nombre), 45)))
}
base <- base |>
  mutate(proc_rea_etiqueta = etiquetar_proc(proc_rea),
         proc_solic_etiqueta = etiquetar_proc(proc_solic))

# ---- Columnas numéricas de valores (solo para el análisis de proxies) ------------
for (v in c(PROXIES_COSTO, CANTIDADES_FACTURADAS)) base[[v]] <- como_num(columna(base, v))

# ---- Base de modelamiento ------------------------------------------------------------------
base_modelo <- base |>
  mutate(VAL_TOT = val_tot) |>
  select(N_AIH, VAL_TOT, ARQ_UF, anio_inter, mes_cmpt, fecha_inter,
         sexo, grupo_edad, uf_res, munic_res, munic_mov, obito, tipo_aih,
         consolidada, costo_extremo, tipo_extremo, tiene_diag_sec,
         capitulo_diagsec1, fin_de_semana, camas_sus, proc_rea_etiqueta,
         proc_solic_etiqueta,
         any_of(unique(c(FEATURES_ALTA, PROXIES_COSTO, CANTIDADES_FACTURADAS)))) |>
  arrange(N_AIH)

faltan <- setdiff(FEATURES_ALTA, names(base_modelo))
if (length(faltan) > 0) warning("Variables del modelo que no se construyeron: ",
                                paste(faltan, collapse = ", "))

arrow::write_parquet(base_modelo, file.path(DIR_PROCESADOS, "base_modelo.parquet"))

# ---- Documentación de las variables construidas -------------------------------------------
variables_construidas <- tibble::tribble(
  ~variable, ~origen, ~descripcion, ~momento,
  "edad_anios", "IDADE + COD_IDADE (NASC como respaldo)", "Edad en años", "Ingreso",
  "grupo_edad", "edad_anios", "Grupo de edad (solo descriptivo)", "Ingreso",
  "raza_cor", "RACA_COR", "Raza o color decodificada", "Ingreso",
  "region_res", "MUNIC_RES", "Región de residencia", "Ingreso",
  "fuera_municipio", "MUNIC_RES vs MUNIC_MOV", "1 si se internó fuera de su municipio", "Ingreso",
  "fuera_uf", "MUNIC_RES vs MUNIC_MOV", "1 si se internó fuera de su estado", "Ingreso",
  "log_pop_mun_res", "IBGE", "log10 de la población del municipio de residencia", "Ingreso",
  "cnes", "CNES", "Hospital (categoría)", "Ingreso",
  "uf_hosp / region_hosp", "MUNIC_MOV", "Estado y región del hospital", "Ingreso",
  "nat_jur_grupo", "NAT_JUR", "Naturaleza jurídica agrupada (pública, privada, sin ánimo de lucro)", "Ingreso",
  "gestao, regct", "GESTAO, REGCT", "Tipo de gestión y régimen contractual del hospital", "Ingreso",
  "tipo_unidad", "CNES-LT (TP_UNID)", "Hospital general, especializado, unidad mixta...", "Ingreso",
  "camas_total, camas_complementarias", "CNES-LT", "Camas del hospital y camas complementarias (UCI y cuidados intermedios)", "Ingreso",
  "volumen_hosp", "CNES", "Internaciones N40 del hospital en 2024-2025", "Ingreso",
  "log_pop_mun_hosp", "IBGE", "log10 de la población del municipio del hospital", "Ingreso",
  "car_int", "CAR_INT", "Carácter de la internación (electiva, urgencia...)", "Ingreso",
  "espec", "ESPEC", "Especialidad de la cama", "Ingreso",
  "proc_solic", "PROC_SOLIC", "Procedimiento solicitado (SIGTAP)", "Ingreso",
  "mes_inter, dia_semana_inter", "DT_INTER", "Mes y día de la semana del ingreso", "Ingreso",
  "anio_cmpt", "ANO_CMPT", "Año de competencia (captura cambios de tarifa)", "Ingreso",
  "proc_rea", "PROC_REA", "Procedimiento realizado (SIGTAP)", "Alta",
  "subgrupo_proc, proc_quirurgico", "PROC_REA", "Subgrupo SIGTAP y si es quirúrgico (grupo 04)", "Alta",
  "cambio_proc", "PROC_REA vs PROC_SOLIC", "1 si el procedimiento realizado difiere del solicitado", "Alta",
  "complex, financ, faec_tp", "COMPLEX, FINANC, FAEC_TP", "Complejidad y fuente de financiación del procedimiento", "Alta",
  "estancia_dias", "DT_SAIDA - DT_INTER (DIAS_PERM como respaldo)", "Días de estancia", "Alta",
  "dias_uci, dias_ui, uso_uci, marca_uti", "UTI_MES_TO, UTI_INT_TO, MARCA_UTI", "Días y tipo de UCI y de unidad intermedia", "Alta",
  "n_diag_sec", "DIAGSEC1-9", "Número de diagnósticos secundarios válidos", "Alta",
  "dx_hta, dx_diabetes, dx_renal, dx_retencion, dx_litiasis, dx_itu", "DIAGSEC1-9", "Comorbilidades o complicaciones registradas", "Alta",
  "morte, cobranca_grupo", "MORTE, COBRANCA", "Desenlace y motivo de salida", "Alta",
  "infehosp", "INFEHOSP", "Indicador de infección hospitalaria (código)", "Alta"
)
guardar_tab(variables_construidas, "variables_construidas")

guardar_resumen(list(
  n = nrow(base_modelo),
  cnes_disponible = !is.null(cnes_hosp),
  pct_con_camas = 100 * mean(!is.na(base_modelo$camas_total)),
  pop_disponible = !is.null(pop_mun),
  pct_con_pop = 100 * mean(!is.na(base_modelo$log_pop_mun_hosp)),
  sigtap_disponible = !is.null(sigtap),
  pct_fuera_municipio = 100 * mean(base_modelo$fuera_municipio == 1, na.rm = TRUE),
  pct_fuera_uf = 100 * mean(base_modelo$fuera_uf == 1, na.rm = TRUE),
  pct_diag_sec = 100 * mean(base_modelo$tiene_diag_sec == 1),
  pct_cambio_proc = 100 * mean(base_modelo$cambio_proc == 1, na.rm = TRUE),
  n_hospitales = n_distinct(base_modelo$cnes),
  n_procedimientos = n_distinct(base_modelo$proc_rea),
  faltan = faltan
), "variables")

message("Base de modelamiento: ", nrow(base_modelo), " filas, ", ncol(base_modelo), " columnas.")
