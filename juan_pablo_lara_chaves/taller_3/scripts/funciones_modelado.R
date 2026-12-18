# =============================================================================
# funciones_modelado.R | Funciones y definiciones compartidas por 05 y 06
# (se cargan con source(); requiere haber ejecutado antes 00_config.R)
# =============================================================================

suppressPackageStartupMessages({
  library(Matrix)
  library(xgboost)
})

options(na.action = "na.pass")

# Métrica oficial: WAPE (%) --------------------------------------------------
wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)

# Conjuntos de variables -------------------------------------------------------
cat_vars <- c("SEXO", "RACA_COR", "DIAG_PRINC", "ESPEC", "NAT_JUR", "GESTAO", "REGCT",
              "CNES", "UF_DESCARGA", "region", "CAR_INT", "COBRANCA", "MARCA_UTI",
              "PROC_REA", "PROC_SOLIC", "dia_semana")
num_vars <- c("edad_anios", "edad_100mas", "n_diag_sec", "tiene_diag_sec",
              "fuera_municipio", "MORTE", "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM",
              "UTI_MES_TO", "UTI_INT_TO", "proc_distinto", "mes_ingreso")
vars_uci <- c("UTI_MES_TO", "MARCA_UTI", "UTI_INT_TO")
vars_all <- c(cat_vars, num_vars)

# Modelo principal y modelos de sensibilidad (ablación)
conjuntos_variables <- list(
  principal     = vars_all,
  sin_UTI       = setdiff(vars_all, vars_uci),
  sin_UTI_ni_QT = setdiff(vars_all, c(vars_uci, "QT_DIARIAS")),
  sin_admin     = setdiff(vars_all, c("CNES", "PROC_REA", "PROC_SOLIC"))
)

UMBRAL_NIVEL <- 100   # niveles con menos casos en train pasan a "otros"

# Carga la base y prepara train / valid / test --------------------------------
# Los niveles de las categóricas y la mediana de edad se definen SOLO con train.
preparar_datos <- function(ruta = file.path(DIR_PROC, "base_analitica.rds")) {
  base <- readRDS(ruta) |> mutate(dia_semana = as.character(dia_semana))
  tr0 <- filter(base, particion == "train")

  niveles <- lapply(setNames(cat_vars, cat_vars), function(v) {
    t <- table(tr0[[v]]); names(t)[t >= UMBRAL_NIVEL]
  })
  mediana_edad <- median(tr0$edad_anios, na.rm = TRUE)

  prep <- function(d) {
    for (v in cat_vars) {
      x <- as.character(d[[v]])
      d[[v]] <- factor(ifelse(x %in% niveles[[v]], x, "otros"),
                       levels = c(niveles[[v]], "otros"))
    }
    d |> mutate(edad_anios = coalesce(edad_anios, mediana_edad),
                across(c(edad_100mas, tiene_diag_sec, fuera_municipio, proc_distinto),
                       as.numeric))
  }

  list(tr = prep(tr0),
       va = prep(filter(base, particion == "valid")),
       te = prep(filter(base, particion == "test")),
       niveles = niveles, mediana_edad = mediana_edad)
}

# Matriz dispersa con codificación one-hot completa ----------------------------
mm <- function(d, vars) {
  cv <- intersect(vars, cat_vars)
  sparse.model.matrix(~ . - 1, data = d[, vars],
                      contrasts.arg = lapply(d[, cv, drop = FALSE], contrasts,
                                             contrasts = FALSE))
}

# xgboost con parada temprana en valid ----------------------------------------
ajustar_xgb <- function(vars, tr, va, params, nrounds = 4000, early = 50) {
  dtr <- xgb.DMatrix(mm(tr, vars), label = tr$VAL_TOT)
  dva <- xgb.DMatrix(mm(va, vars), label = va$VAL_TOT)
  m <- xgb.train(params = params, data = dtr, nrounds = nrounds,
                 evals = list(valid = dva), early_stopping_rounds = early, verbose = 0)
  ri <- as.integer(xgb.attr(m, "best_iteration")) + 1L
  list(modelo = m, ronda = ri,
       wape = c(train = wape(tr$VAL_TOT, predict(m, dtr, iterationrange = c(1, ri))),
                valid = wape(va$VAL_TOT, predict(m, dva, iterationrange = c(1, ri))),
                rondas = ri))
}

# GLM Gamma con enlace log (conteos de días en log1p para evitar extrapolación) --
ajustar_glm <- function(vars, tr, va) {
  vars <- setdiff(vars, c("CNES", "PROC_SOLIC"))   # alta cardinalidad: inmanejable en un GLM
  conteos <- c("DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO", "UTI_INT_TO")
  tr_l <- tr |> mutate(across(all_of(conteos), log1p))
  va_l <- va |> mutate(across(all_of(conteos), log1p))
  m <- glm2::glm2(reformulate(vars, "VAL_TOT"), data = tr_l,
                  family = Gamma(link = "log"), control = glm.control(maxit = 100))
  list(modelo = m, convergio = m$converged,
       wape = c(train = wape(tr_l$VAL_TOT, fitted(m)),
                valid = wape(va_l$VAL_TOT, predict(m, va_l, type = "response"))))
}
