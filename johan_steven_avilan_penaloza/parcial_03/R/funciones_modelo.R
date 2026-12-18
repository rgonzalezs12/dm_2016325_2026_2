# =============================================================================
# funciones_modelo.R
# Definiciones compartidas por 05_proxies.R, 06_modelamiento.R y 07_shap.R:
# listas de variables, partición train/valid/test, codificaciones por objetivo
# fuera de pliegue y ajuste de LightGBM.
# =============================================================================

# ---- Listas de variables --------------------------------------------------------

# Variables proxy del costo: contienen VAL_TOT, lo reconstruyen o lo expresan
# en otra moneda. Ver 05_proxies.R para la evidencia.
PROXIES <- c("VAL_SH", "VAL_SP", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES",
             "VAL_SP_GES", "VAL_UTI", "VAL_UCI", "US_TOT")

# Codificaciones por objetivo (se calculan después de la partición)
VARS_TE <- c("te_hospital", "te_proc", "te_hosp_idx")

FEAT_NUM <- c(
  # paciente
  "edad_anios", "fuera_municipio", "fuera_uf",
  # internación
  "dias_perm", "diarias_pagadas", "uci_dias", "uci_intermedia_dias", "uso_uci",
  "diarias_acomp", "cirugia", "proc_cambio", "n_diag_sec", "politrauma", "obito",
  "mes_inter", "anio_inter", "fin_semana",
  # detalle de procedimientos y materiales (SIH-SP; cantidades, no valores)
  "n_proc_sp", "n_cirugias_sp", "n_opme", "n_tipos_opme",
  # hospital y municipio
  "camas_total", "camas_sus", "camas_uci", "volumen_hosp", "pct_cirugia_hosp",
  "pob_mun_hosp", "pob_mun_res",
  # codificaciones fuera de pliegue
  VARS_TE
)

FEAT_CAT <- c(
  "subcategoria", "sexo", "raza", "caracter", "especialidad", "complejidad",
  "financiacion", "proc_rea", "proc_subgrupo_desc", "desenlace", "tipo_uci", "opme_principal",
  "diag_sec_capitulo", "mecanismo", "uf_hosp", "region", "naturaleza",
  "gestion", "tipo_estab", "dia_semana", "IDENT"
)

FEATURES <- c(FEAT_NUM, FEAT_CAT)

# Grupos usados en los escenarios de sensibilidad
VARS_ESTANCIA <- c("dias_perm", "diarias_pagadas", "uci_dias", "uci_intermedia_dias",
                   "uso_uci", "diarias_acomp", "tipo_uci")
VARS_PROC     <- c("proc_rea", "proc_subgrupo_desc", "cirugia", "complejidad",
                   "financiacion", "proc_cambio", "te_proc")

VARS_SP <- c("n_proc_sp", "n_cirugias_sp", "n_opme", "n_tipos_opme", "opme_principal")

# Etiquetas legibles para gráficos e informe
ETIQUETAS <- c(
  edad_anios = "Edad (años)", fuera_municipio = "Atendido fuera de su municipio",
  fuera_uf = "Atendido fuera de su estado", dias_perm = "Días de estancia",
  diarias_pagadas = "Diarias pagadas",
  uci_dias = "Días en UCI", uci_intermedia_dias = "Días en unidad intermedia",
  uso_uci = "Usó UCI", diarias_acomp = "Diarias de acompañante",
  cirugia = "Procedimiento quirúrgico", proc_cambio = "Procedimiento realizado ≠ solicitado",
  n_diag_sec = "N.º diagnósticos secundarios", politrauma = "Otro traumatismo asociado",
  obito = "Falleció", mes_inter = "Mes de ingreso", anio_inter = "Año de ingreso",
  fin_semana = "Ingreso en fin de semana", camas_total = "Camas del hospital",
  camas_sus = "Camas SUS del hospital", camas_uci = "Camas UCI del hospital",
  volumen_hosp = "Volumen S82 del hospital", pct_cirugia_hosp = "% quirúrgico del hospital",
  pob_mun_hosp = "Población municipio hospital", pob_mun_res = "Población municipio residencia",
  te_hospital = "Costo típico del hospital (TE)",
  te_proc = "Costo típico del procedimiento (TE)",
  te_hosp_idx = "Índice de precio del hospital (TE)",
  subcategoria = "Subcategoría CIE-10",
  sexo = "Sexo", raza = "Raza/color", caracter = "Carácter de la internación",
  especialidad = "Especialidad de la cama", complejidad = "Complejidad",
  financiacion = "Financiación", proc_rea = "Procedimiento realizado",
  proc_subgrupo_desc = "Subgrupo del procedimiento", desenlace = "Desenlace",
  tipo_uci = "Tipo de UCI",
  n_proc_sp = "N.º procedimientos/actos (SP)", n_cirugias_sp = "N.º cirugías distintas (SP)",
  n_opme = "Unidades de material OPME (SP)", n_tipos_opme = "Tipos de material OPME (SP)",
  opme_principal = "Material OPME principal (SP)",
  diag_sec_capitulo = "Capítulo diag. secundario", mecanismo = "Mecanismo del trauma",
  uf_hosp = "Estado del hospital", region = "Región", naturaleza = "Naturaleza jurídica",
  gestion = "Gestión", tipo_estab = "Tipo de establecimiento", dia_semana = "Día de ingreso",
  IDENT = "Tipo de AIH"
)
etiqueta <- function(v) unname(ifelse(v %in% names(ETIQUETAS), ETIQUETAS[v], v))

# ---- Partición ------------------------------------------------------------------
# 70 % entrenamiento, 10 % validación (parada temprana, hiperparámetros y
# decisiones sobre proxies) y 20 % prueba (solo se usa una vez, para el
# reporte final). Se guarda para que todos los scripts usen la misma.
obtener_split <- function(dt) {
  f <- file.path(DIR_PROC, "split.rds")
  if (file.exists(f)) {
    sp <- readRDS(f)
    if (setequal(sp$N_AIH, dt$N_AIH)) return(sp)
  }
  set.seed(SEMILLA)
  sp <- data.table(N_AIH = dt$N_AIH,
                   conjunto = sample(c("train", "valid", "test"), nrow(dt),
                                     replace = TRUE, prob = c(.7, .1, .2)))
  saveRDS(sp, f)
  sp
}

# ---- Codificación por objetivo fuera de pliegue -----------------------------------
# Resume una variable de muchos niveles (hospital, procedimiento) con la media
# suavizada de un valor (y) en OTRAS internaciones del mismo nivel:
#   * En entrenamiento: fuera de pliegue (k pliegues): ninguna internación ve
#     su propio costo.
#   * En validación y prueba: con las medias de todo el entrenamiento.
# Suavizado bayesiano hacia la media global con peso m.
te_oof <- function(clave_tr, y_tr, claves_otros, m = 20, k = 5, pliegue = NULL) {
  g <- mean(y_tr)
  if (is.null(pliegue)) { set.seed(SEMILLA); pliegue <- sample(rep_len(1:k, length(y_tr))) }
  d <- data.table(clave = clave_tr, y = y_tr)
  suav <- function(est, claves) {
    e <- est[match(claves, est$clave)]
    fifelse(is.na(e$n), g, (e$s + m * g) / (e$n + m))
  }
  te_tr <- numeric(length(y_tr))
  for (f in unique(pliegue)) {
    est <- d[pliegue != f, .(s = sum(y), n = .N), by = clave]
    idx <- which(pliegue == f)
    te_tr[idx] <- suav(est, clave_tr[idx])
  }
  est <- d[, .(s = sum(y), n = .N), by = clave]
  list(train = te_tr, otros = lapply(claves_otros, function(cl) suav(est, cl)))
}

#' Calcula las tres codificaciones. Devuelve listas de vectores (en el orden
#' de VARS_TE) para train y para cada data.table de `otros`; se asignan con
#'   train[, (VARS_TE) := te$train]; valid[, (VARS_TE) := te$otros[[1]]]
#'   te_hospital : costo medio (R$) de otras internaciones del hospital
#'   te_proc     : log-costo medio de otras internaciones con el mismo
#'                 procedimiento SIGTAP (código completo, sin agrupar)
#'   te_hosp_idx : cuánto paga el hospital por encima o por debajo de lo típico
#'                 para el MISMO procedimiento (media del residuo log-costo
#'                 menos te_proc). Captura los incrementos y complementos
#'                 propios de cada hospital.
calcular_te <- function(train, otros) {
  set.seed(SEMILLA)
  pliegue <- sample(rep_len(1:5, nrow(train)))
  ly <- log(train$VAL_TOT)
  cl_h <- lapply(otros, function(d) d$CNES)
  cl_p <- lapply(otros, function(d) d$PROC_REA)

  a <- te_oof(train$CNES, train$VAL_TOT, cl_h, pliegue = pliegue)
  b <- te_oof(train$PROC_REA, ly, cl_p, m = 10, pliegue = pliegue)
  h <- te_oof(train$CNES, ly - b$train, cl_h, pliegue = pliegue)

  list(train = list(a$train, b$train, h$train),
       otros = lapply(seq_along(otros), function(i)
         list(a$otros[[i]], b$otros[[i]], h$otros[[i]])))
}

# ---- Matriz para LightGBM ---------------------------------------------------------
# Las categóricas se codifican como enteros 0..k-1 con los niveles del
# entrenamiento; un nivel nuevo queda como NA (LightGBM lo trata como faltante).
niveles_cat <- function(train, vars) {
  lapply(setNames(vars, vars), function(v) sort(unique(na.omit(as.character(train[[v]])))))
}

matriz_lgb <- function(d, vars, niveles) {
  X <- lapply(vars, function(v) {
    if (v %in% names(niveles)) {
      as.integer(match(as.character(d[[v]]), niveles[[v]]) - 1L)
    } else as.numeric(d[[v]])
  })
  X <- do.call(cbind, X)
  colnames(X) <- vars
  X
}

#' Ajusta LightGBM con parada temprana sobre validación.
#' log_y = TRUE: se modela log(VAL_TOT) con pérdida L1, es decir, la MEDIANA
#' condicional del log-costo; al volver con exp() se obtiene la mediana del
#' costo (la mediana es invariante a transformaciones monótonas), que es lo
#' que minimiza el WAPE. Además, en escala log los efectos multiplicativos
#' (tarifa del procedimiento x incremento del hospital) se vuelven aditivos.
ajustar_lgb <- function(train, valid, vars, params = list(), log_y = TRUE,
                        nrounds = 5000, early = 200) {
  cats <- intersect(vars, FEAT_CAT)
  niv  <- niveles_cat(train, cats)
  Xtr  <- matriz_lgb(train, vars, niv)
  Xva  <- matriz_lgb(valid, vars, niv)
  f    <- if (log_y) log else identity
  p <- modifyList(list(
    objective = "regression_l1", metric = "l1", learning_rate = 0.05,
    num_leaves = 127, min_data_in_leaf = 30, feature_fraction = 0.8,
    bagging_fraction = 0.8, bagging_freq = 1, lambda_l2 = 1,
    cat_smooth = 10, max_cat_to_onehot = 8, seed = SEMILLA,
    num_threads = max(1, parallel::detectCores() - 1), verbose = -1
  ), params)
  dtr <- lightgbm::lgb.Dataset(Xtr, label = f(train$VAL_TOT),
                               categorical_feature = cats, free_raw_data = FALSE)
  dva <- lightgbm::lgb.Dataset.create.valid(dtr, Xva, label = f(valid$VAL_TOT))
  m <- lightgbm::lgb.train(params = p, data = dtr, nrounds = nrounds,
                           valids = list(valid = dva),
                           early_stopping_rounds = early, verbose = -1)
  list(modelo = m, niveles = niv, vars = vars, params = p, log_y = log_y)
}

predecir_lgb <- function(ajuste, d) {
  X <- matriz_lgb(d, ajuste$vars, ajuste$niveles)
  p <- predict(ajuste$modelo, X)
  if (isTRUE(ajuste$log_y)) exp(p) else pmax(p, 0)
}
