# Taller 3 - Modelamiento (4.5): GLM Gamma vs XGBoost en tres escenarios de variables
# Entrada : datos/modelo_base.rds (salida de 05_variables_proxies.R)
# Salida  : salidas/resultados_modelos.csv (o resultados_glm.csv si CORRER_XGB = FALSE)
#           salidas/xgb_<escenario>.json

library(dplyr)
library(Matrix)
library(xgboost)

set.seed(4027)
dir.create("salidas", showWarnings = FALSE)

# ---- Parámetros -------------------------------------------------------------
MUESTRA     <- NULL    # 5k para probar, se deja en null para tomar todo
MIN_N_NIVEL <- 200     # niveles con menos filas se agrupan en "otro"
USAR_PROC   <- FALSE

PROP_TRAIN  <- 0.8
CORRER_XGB  <- TRUE
nth <- max(1, parallel::detectCores() - 1)

d <- readRDS(file.path("datos", "modelo_base.rds"))
if (!is.null(MUESTRA)) {
  d <- slice_sample(d, n = MUESTRA)
  MIN_N_NIVEL <- 10        # con pocas filas, un umbral de 200 deja factores de 1 nivel
}
cat("Filas para modelar:", nrow(d), "\n")

# Peso de las internaciones con UCI en el costo total (raras pero caras)
cat("Internaciones con UCI:", sum(d$uso_uci), " | % del costo total:",
    round(100 * sum(d$val_tot[d$uso_uci]) / sum(d$val_tot), 1), "%\n")

# ---- Variables --------------------------------------------------------------
lump <- function(x, min_n) {
  x <- as.character(x); x[is.na(x) | x == ""] <- "NA"
  tb <- table(x); keep <- names(tb)[tb >= min_n]
  factor(ifelse(x %in% keep, x, "otro"))
}

cat_vars <- c("uf_hosp", "sexo", "raza", "diag3", "letra_dx_sec", "CAR_INT",
              "ESPEC", "NAT_JUR", "GESTAO", "CNES")
if (USAR_PROC) cat_vars <- c(cat_vars, "PROC_REA")

f <- d %>%
  transmute(
    val_tot,
    across(all_of(cat_vars), ~ lump(.x, MIN_N_NIVEL)),
    mes_ingreso = factor(mes_ingreso),
    dia_semana  = factor(dia_semana),
    edad_anios  = coalesce(edad_anios, median(edad_anios, na.rm = TRUE)),
    n_dx_sec    = as.numeric(n_dx_sec),
    fuera_municipio = as.numeric(coalesce(fuera_municipio, FALSE)),
    fuera_uf        = as.numeric(coalesce(fuera_uf, FALSE)),
    dias_total  = as.numeric(dias_total),
    uti_dias    = as.numeric(uti_dias),
    uso_uci     = as.numeric(uso_uci)
  ) %>%
  mutate(
    log_dias = log1p(dias_total),
    log_uti  = log1p(uti_dias)
  )
stopifnot(!anyNA(f))

base_vars <- c(cat_vars, "mes_ingreso", "dia_semana", "edad_anios", "n_dx_sec",
               "fuera_municipio", "fuera_uf")
escenarios <- list(
  S1_con_dias        = c(base_vars, "dias_total", "uti_dias", "uso_uci"),
  S2_sin_dias_uci_si = c(base_vars, "uso_uci"),
  S3_sin_dias_ni_uci = base_vars
)

# ---- Partición entrenamiento / prueba ---------------------------------------
n   <- nrow(f)
idx <- sample.int(n, round(PROP_TRAIN * n))
tr  <- droplevels(f[idx, ])
te  <- f[-idx, ]
for (v in names(tr)[sapply(tr, is.factor)]) {            # niveles de prueba no vistos
  lv <- levels(tr[[v]])
  te[[v]] <- factor(ifelse(as.character(te[[v]]) %in% lv, as.character(te[[v]]), lv[1]),
                    levels = lv)
}
cat("Entrenamiento:", nrow(tr), " Prueba:", nrow(te), "\n")
# Un factor con un solo nivel en entrenamiento no aporta información y hace
# fallar al GLM
ok_vars <- names(tr)[sapply(tr, function(x) !is.factor(x) || nlevels(x) >= 2)]

metricas <- function(y, p) {
  tibble(WAPE = 100 * sum(abs(y - p)) / sum(y),                       # metrica
         MAE  = mean(abs(y - p)),
         RMSE = sqrt(mean((y - p)^2)),
         R2   = 1 - sum((y - p)^2) / sum((y - mean(y))^2))
}
xmat <- function(df, vars) {
  fc <- vars[sapply(df[vars], is.factor)]
  sparse.model.matrix(as.formula(paste("~ 0 +", paste(vars, collapse = " + "))),
                      data = df,
                      contrasts.arg = lapply(df[fc], contrasts, contrasts = FALSE))
}

# ---- Ajuste y evaluación ----------------------------------------------------
res <- tibble(); pred <- list()
for (nm in names(escenarios)) {
  vars <- escenarios[[nm]]
  omitidas <- setdiff(vars, ok_vars)
  vars <- intersect(vars, ok_vars)
  cat("\n=== Escenario", nm, "(", length(vars), "variables ) ===\n")
  if (length(omitidas))
    cat("  Omitidas por tener un solo nivel en entrenamiento:",
        paste(omitidas, collapse = ", "), "\n")

  # Modelo 1: GLM Gamma con enlace log (modelo de referencia)
  vars_glm <- ifelse(vars == "dias_total", "log_dias",
                     ifelse(vars == "uti_dias", "log_uti", vars))
  fml   <- as.formula(paste("val_tot ~", paste(vars_glm, collapse = " + ")))
  m_glm <- glm(fml, data = tr, family = Gamma(link = "log"),
               control = glm.control(maxit = 50))
  na_coef <- names(which(is.na(coef(m_glm))))
  if (length(na_coef))   # colinealidad 
    cat("  GLM: coeficientes no estimables:", paste(head(na_coef, 8), collapse = ", "),
        if (length(na_coef) > 8) "..." else "", "\n")
  p_glm <- pmax(suppressWarnings(predict(m_glm, newdata = te, type = "response")), 0)
  res <- bind_rows(res, metricas(te$val_tot, p_glm) %>%
                     mutate(escenario = nm, modelo = "GLM Gamma (log)"))

  # Modelo 2: XGBoost. Objetivo = error absoluto, que es el numerador del WAPE.
  if (CORRER_XGB) {
    X    <- xmat(f, vars)
    dtr  <- xgb.DMatrix(X[idx, ], label = tr$val_tot)
    mejor <- NULL
    for (depth in c(4, 7)) {
      prm <- list(objective = "reg:absoluteerror", eval_metric = "mae", eta = 0.1,
                  max_depth = depth, subsample = 0.8, colsample_bytree = 0.8,
                  min_child_weight = 5, tree_method = "hist", nthread = nth)
      cv  <- xgb.cv(params = prm, data = dtr, nrounds = 1500, nfold = 3,
                    early_stopping_rounds = 30, verbose = 0)
      lg  <- cv$evaluation_log
      it  <- which.min(lg$test_mae_mean)
      cat("  max_depth", depth, "-> MAE (CV):", round(lg$test_mae_mean[it], 2),
          "con", it, "árboles", if (it >= 1500) "(¡alcanzó el máximo: sube nrounds!)" else "", "\n")
      if (is.null(mejor) || lg$test_mae_mean[it] < mejor$score)
        mejor <- list(params = prm, nrounds = it, score = lg$test_mae_mean[it])
    }
    m_xgb <- xgb.train(params = mejor$params, data = dtr,
                       nrounds = mejor$nrounds, verbose = 0)
    p_xgb <- pmax(predict(m_xgb, X[-idx, ]), 0)
    xgb.save(m_xgb, file.path("salidas", paste0("xgb_", nm, ".json")))
    pred[[nm]] <- p_xgb
    res <- bind_rows(res, metricas(te$val_tot, p_xgb) %>%
                       mutate(escenario = nm, modelo = "XGBoost (MAE)"))
  }
}

res <- res %>% select(escenario, modelo, WAPE, MAE, RMSE, R2)
cat("\n===== RESULTADOS EN PRUEBA =====\n")
print(res)
archivo <- if (CORRER_XGB) "resultados_modelos.csv" else "resultados_glm.csv"
write.csv(res, file.path("salidas", archivo), row.names = FALSE)

# ---- Donde se concentra el error? (internaciones con y sin UCI) ------------
for (nm in names(pred)) {
  cat("\nWAPE por uso de UCI -", nm, "\n")
  print(te %>% mutate(p = pred[[nm]]) %>% group_by(uso_uci) %>%
          summarise(n = n(), costo_total = sum(val_tot),
                    WAPE = 100 * sum(abs(val_tot - p)) / sum(val_tot),
                    .groups = "drop"))
}
