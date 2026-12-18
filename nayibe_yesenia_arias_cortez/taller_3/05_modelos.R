# =============================================================================
# 05_modelos.R · Taller 3 · Minería de Datos (2016325)
# Modelamiento predictivo (sección 4.5) del costo final (VAL_TOT) de las
# internaciones por insuficiencia cardíaca (I50) pagadas por el SUS, 2024-2025.
#
# Lee:     data/i50_modelo.parquet          (salida de 03_variables.R: una fila por
#                                            AIH, partición train/test, predictores
#                                            SIN proxies del costo)
#          data/variables/conjuntos_variables.csv  (predictores "ingreso" y "alta")
# Escribe: data/modelos/*.csv               métricas de validación y de test, error
#                                           por grupo, intervalos bootstrap
#          data/modelos/predicciones_test.parquet  costo observado y predicho (test)
#          data/modelos/lgb_final.txt       modelo final (LightGBM) para 06_shap
#          data/modelos/insumos_shap.rds    reglas de codificación, variables y
#                                           codificación del hospital (para 06_shap)
#          figuras/05_*.png                 figuras para el informe
#
# Regla de oro: el test (20 %, fijado en 03_variables con semilla 2016325) NO se usa
# para nada hasta el paso 5. Todas las decisiones (qué modelo, qué hiperparámetros,
# cuántas iteraciones, cómo retransformar) se toman con una validación DENTRO de
# train: 80 % "ajuste" y 20 % "validación". Luego se reentrena con todo train y se
# mide UNA sola vez en test.
#
# Pasos:
#   1. Datos, partición interna de validación y métrica
#   2. Codificación del hospital (target encoding fuera de pliegue, solo con train)
#   3. Selección de modelos en la validación interna
#      3a. Líneas base (mediana global y "tabla" procedimiento × UCI)
#      3b. Regresión lineal de log(VAL_TOT)
#      3c. LightGBM: log + error cuadrático vs reales + error absoluto (L1)
#      3d. Aportes: sin el hospital codificado y con el conjunto "al ingreso"
#   4. Reentrenamiento con todo train
#   5. Evaluación en test (una sola vez), intervalos bootstrap y error por grupo
#   6. Figuras y guardado para 06_shap
#
# Uso (desde la carpeta taller_3/):  Rscript 05_modelos.R
# Tarda unos 20 minutos (LightGBM corre en un solo hilo en el binario de CRAN para macOS).
# Cada decisión está explicada en DECISIONES.md.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(lightgbm)
  library(ggplot2)
})

invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "es_ES.UTF-8")))
options(scipen = 999, width = 110)

SEMILLA   <- 2016325                 # código de la asignatura: semilla fija del taller
DIR_DATOS <- "data"
DIR_TAB   <- file.path(DIR_DATOS, "modelos")
DIR_FIG   <- "figuras"
dir.create(DIR_TAB, showWarnings = FALSE, recursive = TRUE)
dir.create(DIR_FIG, showWarnings = FALSE, recursive = TRUE)

guardar <- function(df, nombre) fwrite(df, file.path(DIR_TAB, nombre))
titulo  <- function(x) cat("\n", strrep("=", 70), "\n", x, "\n", strrep("=", 70), "\n", sep = "")
t_ini   <- Sys.time()

# -----------------------------------------------------------------------------
# Métricas. La meta del taller es el WAPE:  100 · Σ|y − ŷ| / Σ y
# Como el denominador es fijo, minimizar el WAPE es lo mismo que minimizar la suma
# de errores absolutos: el mejor pronóstico puntual es la MEDIANA condicional, no
# la media. Esto guía la elección de la función de pérdida y de la retransformación.
# -----------------------------------------------------------------------------
wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)
metricas <- function(y, p, modelo, conjunto) {
  data.table(
    modelo   = modelo,
    conjunto = conjunto,
    WAPE     = round(wape(y, p), 2),
    MAE      = round(mean(abs(y - p)), 1),                 # error medio en reales
    mediana_error_abs = round(median(abs(y - p)), 1),
    RMSE     = round(sqrt(mean((y - p)^2)), 1),
    R2       = round(1 - sum((y - p)^2) / sum((y - mean(y))^2), 4),
    R2_log   = if (sd(p) > 0) round(cor(log(y), log(pmax(p, 1)))^2, 4) else NA_real_,
    # sesgo del gasto total: + = el modelo sobreestima la suma de los costos
    sesgo_gasto_total_pct = round(100 * (sum(p) / sum(y) - 1), 2))
}

# =============================================================================
# 1. Datos y partición interna de validación
# =============================================================================
titulo("1. Datos y validación interna (solo train)")

d <- as.data.table(read_parquet(file.path(DIR_DATOS, "i50_modelo.parquet")))
conj <- fread(file.path(DIR_DATOS, "variables", "conjuntos_variables.csv"))
VARS_INGRESO <- conj[conjunto == "ingreso", variable]
VARS_ALTA    <- conj$variable                     # "al alta" = ingreso + internación
stopifnot(length(VARS_INGRESO) == 41, length(VARS_ALTA) == 57)

# Control: ninguna variable en dinero ni derivada del objetivo puede entrar
PROHIBIDAS <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED",
                "VAL_SH_GES", "VAL_SP_GES", "US_TOT", "QT_DIARIAS", "DIAR_ACOM", "MORTE",
                "val_tot_extremo", "VAL_TOT", "log_val_tot", "N_AIH", "CNES")
stopifnot(!any(VARS_ALTA %in% PROHIBIDAS))

train <- d[particion == "train"]
test  <- d[particion == "test"]
rm(d); invisible(gc())
cat("Train:", nrow(train), "AIH · Test:", nrow(test), "AIH (el test no se mira hasta el paso 5)\n")

# Validación interna: 20 % de train, al azar con la semilla del taller
set.seed(SEMILLA)
idx_val <- sample(nrow(train), round(0.2 * nrow(train)))
ajuste  <- train[-idx_val]
valid   <- train[idx_val]
cat("Dentro de train: ajuste", nrow(ajuste), "· validación", nrow(valid), "\n")

# =============================================================================
# 2. Codificación del hospital (target encoding)
# =============================================================================
titulo("2. Codificación del hospital con el costo (fuera de pliegue)")

# El hospital (CNES) explica el 27 % de la varianza de log(VAL_TOT) (04_descriptivo),
# pero tiene ~3.900 niveles: no cabe como categoría. Se reemplaza por el costo medio
# (en log) de sus AIH, "encogido" hacia la media general con M = 20 AIH ficticias
# para que un hospital con pocas AIH no reciba un valor extremo:
#     te_hosp = (n · media_hospital + M · media_general) / (n + M)
# Para que el modelo no vea su propio costo, en el conjunto con que se entrena el
# valor de cada AIH se calcula con los OTROS 4 pliegues (5 pliegues, fuera de
# pliegue). En el conjunto que se evalúa se usa el cálculo con todo el conjunto de
# entrenamiento; un hospital que no aparece recibe la media general.
M_SUAVIZADO <- 20
K_PLIEGUES  <- 5

resumen_hosp <- function(x, g) {
  s <- x[, .(n = .N, media = mean(log_val_tot)), by = CNES]
  s[, te_hosp := (n * media + M_SUAVIZADO * g) / (n + M_SUAVIZADO)]
  s
}
codificar_hospital <- function(entrena, evalua) {
  g <- mean(entrena$log_val_tot)
  set.seed(SEMILLA)
  pliegue <- sample(rep(seq_len(K_PLIEGUES), length.out = nrow(entrena)))
  oof <- rep(NA_real_, nrow(entrena))
  for (k in seq_len(K_PLIEGUES)) {
    s <- resumen_hosp(entrena[pliegue != k], g)
    oof[pliegue == k] <- s$te_hosp[match(entrena$CNES[pliegue == k], s$CNES)]
  }
  oof[is.na(oof)] <- g
  s <- resumen_hosp(entrena, g)
  ev <- s$te_hosp[match(evalua$CNES, s$CNES)]
  ev[is.na(ev)] <- g
  list(entrena = oof, evalua = ev, tabla = s, media_general = g)
}

te <- codificar_hospital(ajuste, valid)
ajuste[, te_hosp := te$entrena]
valid[,  te_hosp := te$evalua]
cat("Hospitales en ajuste:", nrow(te$tabla), "· AIH de validación con hospital nuevo:",
    sum(!valid$CNES %in% ajuste$CNES), "\n")
cat("Correlación te_hosp vs log(VAL_TOT) en validación:",
    round(cor(valid$te_hosp, valid$log_val_tot), 3), "\n")

# =============================================================================
# Funciones de preparación y ajuste
# =============================================================================

# --- LightGBM: lógicas a 0/1 y factores a enteros con reglas fijas (las de train) ---
preparar_lgb <- function(x, vars, reglas = NULL) {
  x <- copy(x[, ..vars])
  for (v in names(x)) if (is.logical(x[[v]])) set(x, j = v, value = as.integer(x[[v]]))
  conv <- if (is.null(reglas)) lgb.convert_with_rules(x) else lgb.convert_with_rules(x, rules = reglas)
  list(X = as.matrix(conv$data), reglas = conv$rules,
       categoricas = intersect(names(conv$rules), vars))
}

PARAM_BASE <- list(learning_rate = 0.1, feature_fraction = 0.8, bagging_fraction = 0.8,
                   bagging_freq = 1, lambda_l2 = 1, cat_smooth = 10, verbosity = -1,
                   num_threads = 0, seed = SEMILLA, deterministic = TRUE)

# Ajusta en `entrena`, detiene en `evalua` (early stopping) o con `n_iter` fijo.
# objetivo "log_l2": error cuadrático sobre log(VAL_TOT) y predicción exp(ŷ)
# objetivo "l1":     error absoluto sobre VAL_TOT en reales (mediana condicional)
ajustar_lgb <- function(entrena, vars, objetivo, hojas = 127, min_hoja = 50,
                        evalua = NULL, n_iter = NULL, max_iter = 5000) {
  pe <- preparar_lgb(entrena, vars)
  y  <- if (objetivo == "log_l2") entrena$log_val_tot else entrena$VAL_TOT
  par <- c(PARAM_BASE, list(objective = if (objetivo == "log_l2") "regression" else "l1",
                            metric = if (objetivo == "log_l2") "l2" else "l1",
                            num_leaves = hojas, min_data_in_leaf = min_hoja))
  dtr <- lgb.Dataset(pe$X, label = y, categorical_feature = pe$categoricas, free_raw_data = FALSE)
  if (is.null(n_iter)) {
    pv <- preparar_lgb(evalua, vars, pe$reglas)
    yv <- if (objetivo == "log_l2") evalua$log_val_tot else evalua$VAL_TOT
    dva <- lgb.Dataset.create.valid(dtr, pv$X, label = yv)
    m <- lgb.train(par, dtr, nrounds = max_iter, valids = list(valid = dva),
                   early_stopping_rounds = 100, verbose = -1)
  } else {
    m <- lgb.train(par, dtr, nrounds = n_iter, verbose = -1)
  }
  list(modelo = m, reglas = pe$reglas, vars = vars, objetivo = objetivo,
       categoricas = pe$categoricas,
       n_iter = if (is.null(n_iter)) m$best_iter else n_iter)
}
predecir_lgb <- function(aj, x) {
  p <- predict(aj$modelo, preparar_lgb(x, aj$vars, aj$reglas)$X)
  if (aj$objetivo == "log_l2") exp(p) else pmax(p, 1)   # un costo no puede ser ≤ 0
}

# --- Regresión lineal de log(VAL_TOT) ---
# Variables de conteo en log1p (relación más lineal con el log del costo); las
# camas que faltan (0,04 %) se imputan con la mediana de train y se marca el hueco.
# Se agrega la interacción días × UCI (en 04 la UCI cambia la pendiente del costo
# con los días); el boosting encuentra estas interacciones solo, la lineal no.
CONTEO <- c("DIAS_PERM", "UTI_MES_TO", "pob_mun_res", "pob_mun_hosp", "hosp_aih_anio",
            "camas_sus", "camas_uti_sus", "n_diag_sec")
preparar_lm <- function(x, vars, medianas) {
  x <- copy(x[, c(vars, "log_val_tot", "VAL_TOT"), with = FALSE])
  x[, sin_cnes := as.integer(is.na(camas_sus))]
  for (v in names(medianas)) set(x, i = which(is.na(x[[v]])), j = v, value = medianas[[v]])
  if ("hosp_tiene_uti" %in% vars) x[is.na(hosp_tiene_uti), hosp_tiene_uti := FALSE]
  for (v in intersect(CONTEO, vars)) set(x, j = v, value = log1p(x[[v]]))
  x
}
ajustar_lm <- function(entrena, vars) {
  medianas <- lapply(entrena[, .(camas_sus, camas_uti_sus)], median, na.rm = TRUE)
  x <- preparar_lm(entrena, vars, medianas)
  # grupo_edad y region son redundantes con edad_anos y uf: se dejan fuera de la
  # lineal para no tener coeficientes no identificables
  vl <- setdiff(vars, c("grupo_edad", "region"))
  inter <- if (all(c("DIAS_PERM", "uso_uti") %in% vl)) "DIAS_PERM:uso_uti" else NULL
  f <- reformulate(c(vl, "sin_cnes", inter), response = "log_val_tot")
  m <- lm(f, data = x, model = FALSE, x = FALSE, y = FALSE)
  # "smearing" de Duan: factor para pasar de la mediana a la media en reales
  smear <- mean(exp(residuals(m)))
  moda <- lapply(x[, names(m$xlevels), with = FALSE], function(z) names(which.max(table(z))))
  list(modelo = m, vars = vars, medianas = medianas, smearing = smear, moda = moda)
}
predecir_lm <- function(aj, x, media = FALSE) {
  nx <- preparar_lm(x, aj$vars, aj$medianas)
  # Un nivel que no existía al ajustar (no debería pasar: 03 agrupó los niveles
  # raros) se asigna al nivel más frecuente, para que lm pueda predecir
  for (v in names(aj$modelo$xlevels)) if (is.factor(nx[[v]])) {
    nv <- as.character(nx[[v]]); conocidos <- aj$modelo$xlevels[[v]]
    nv[!nv %in% conocidos] <- aj$moda[[v]]
    set(nx, j = v, value = factor(nv, levels = conocidos))
  }
  p <- exp(suppressWarnings(predict(aj$modelo, newdata = nx)))
  if (media) p * aj$smearing else p
}

# --- Línea base "tabla de tarifas": mediana de train por procedimiento × UCI ---
ajustar_tabla <- function(entrena) {
  list(tabla = entrena[, .(pred = median(VAL_TOT), n = .N), by = .(proc_rea_g, uso_uti)],
       global = median(entrena$VAL_TOT))
}
predecir_tabla <- function(aj, x) {
  p <- aj$tabla$pred[match(paste(x$proc_rea_g, x$uso_uti),
                           paste(aj$tabla$proc_rea_g, aj$tabla$uso_uti))]
  p[is.na(p)] <- aj$global
  p
}

# =============================================================================
# 3. Selección de modelos en la validación interna
# =============================================================================
titulo("3. Comparación de modelos en la validación interna (dentro de train)")
yv <- valid$VAL_TOT
res_val <- list()
tiempos <- list()
cronometro <- function(nombre, expr) {
  t0 <- Sys.time(); r <- force(expr)
  tiempos[[nombre]] <<- round(as.numeric(difftime(Sys.time(), t0, units = "secs")))
  cat(sprintf("  %-55s %5d s\n", nombre, tiempos[[nombre]])); r
}
ALTA_TE    <- c(VARS_ALTA, "te_hosp")
INGRESO_TE <- c(VARS_INGRESO, "te_hosp")

# 3a. Líneas base
res_val$base_med <- metricas(yv, rep(median(ajuste$VAL_TOT), length(yv)),
                             "Línea base: mediana global", "—")
tabla_v <- ajustar_tabla(ajuste)
res_val$base_tab <- metricas(yv, predecir_tabla(tabla_v, valid),
                             "Línea base: mediana por procedimiento × UCI", "alta")

# 3b. Regresión lineal. Se comparan dos retransformaciones: exp(ŷ) (mediana) y
# exp(ŷ) · smearing (media). Para el WAPE debería ganar la mediana.
lm_v <- cronometro("Regresión lineal log (alta + hospital)", ajustar_lm(ajuste, ALTA_TE))
res_val$lm_med   <- metricas(yv, predecir_lm(lm_v, valid), "Regresión lineal log · exp(ŷ)", "alta")
res_val$lm_media <- metricas(yv, predecir_lm(lm_v, valid, media = TRUE),
                             "Regresión lineal log · exp(ŷ)·smearing", "alta")
cat("  Factor de smearing:", round(lm_v$smearing, 3), "\n")

# 3c. LightGBM. Dos maneras de atacar la asimetría:
#   (i)  log_l2: error cuadrático en log y exp(ŷ) ≈ mediana condicional;
#   (ii) l1: error absoluto directamente en reales, que es exactamente lo que
#        mide el WAPE (el denominador es constante).
# Para (ii) se prueban tres tamaños de árbol (rejilla pequeña: cada ajuste tarda
# 1-3 minutos en un solo hilo). Las iteraciones se fijan con early stopping en la
# validación interna.
lgb_v <- list()
lgb_v$log_l2 <- cronometro("LightGBM log · L2 (alta + hospital)",
                           ajustar_lgb(ajuste, ALTA_TE, "log_l2", evalua = valid))
res_val$lgb_log <- metricas(yv, predecir_lgb(lgb_v$log_l2, valid), "LightGBM log · L2", "alta")

REJILLA <- data.table(hojas = c(63, 127, 255), min_hoja = c(100, 50, 20))
for (i in seq_len(nrow(REJILLA))) {
  h <- REJILLA$hojas[i]; mh <- REJILLA$min_hoja[i]
  nm <- sprintf("LightGBM L1 reales · %d hojas, mín. %d", h, mh)
  a <- cronometro(nm, ajustar_lgb(ajuste, ALTA_TE, "l1", hojas = h, min_hoja = mh, evalua = valid))
  lgb_v[[nm]] <- a
  res_val[[nm]] <- metricas(yv, predecir_lgb(a, valid), nm, "alta")
}
val_l1 <- rbindlist(res_val[grep("^LightGBM L1", names(res_val))])
mejor_l1_nm <- val_l1$modelo[which.min(val_l1$WAPE)]
mejor_l1 <- lgb_v[[mejor_l1_nm]]
REJILLA[, WAPE_validacion := val_l1$WAPE]
REJILLA[, iteraciones := sapply(lgb_v[grep("^LightGBM L1", names(lgb_v))], `[[`, "n_iter")]
cat("\nRejilla LightGBM L1:\n"); print(REJILLA)
guardar(REJILLA, "rejilla_lightgbm.csv")

# Modelo final = el LightGBM con menor WAPE de validación (log·L2 o el mejor L1)
if (res_val$lgb_log$WAPE < min(val_l1$WAPE)) {
  final_v <- lgb_v$log_l2; FINAL_NM_VAL <- "LightGBM log · L2"; FINAL_OBJ <- "log_l2"
} else {
  final_v <- mejor_l1; FINAL_NM_VAL <- mejor_l1_nm; FINAL_OBJ <- "l1"
}
HOJAS    <- final_v$modelo$params$num_leaves
MIN_HOJA <- final_v$modelo$params$min_data_in_leaf
cat("Modelo final elegido en validación:", FINAL_NM_VAL, "con", final_v$n_iter, "iteraciones\n")

# 3d. Aportes: el mismo LightGBM elegido (i) sin el hospital codificado y (ii) con
# solo las variables conocidas al ingreso (la pregunta "¿se puede anticipar?").
aj_sin_te <- cronometro("LightGBM final, alta SIN hospital codificado",
                        ajustar_lgb(ajuste, VARS_ALTA, FINAL_OBJ, hojas = HOJAS,
                                    min_hoja = MIN_HOJA, evalua = valid))
res_val$sin_te <- metricas(yv, predecir_lgb(aj_sin_te, valid),
                           "LightGBM final sin hospital codificado", "alta")
aj_ing <- cronometro("LightGBM final, ingreso + hospital",
                     ajustar_lgb(ajuste, INGRESO_TE, FINAL_OBJ, hojas = HOJAS,
                                 min_hoja = MIN_HOJA, evalua = valid))
res_val$ingreso <- metricas(yv, predecir_lgb(aj_ing, valid), "LightGBM (al ingreso)", "ingreso")
lm_ing <- ajustar_lm(ajuste, INGRESO_TE)
res_val$lm_ing <- metricas(yv, predecir_lm(lm_ing, valid), "Regresión lineal log · exp(ŷ) (al ingreso)", "ingreso")

val <- rbindlist(res_val)
val[, modelo_final := modelo == FINAL_NM_VAL]
cat("\nResultados en la validación interna:\n"); print(val)
guardar(val, "metricas_validacion.csv")

# Lo que se lleva al reentrenamiento: hiperparámetros e iteraciones de la validación
ITER <- c(lgb_log = lgb_v$log_l2$n_iter, lgb_l1 = mejor_l1$n_iter, lgb_ing = aj_ing$n_iter)
guardar(data.table(modelo = c("LightGBM log · L2 (alta)", mejor_l1_nm, "LightGBM (al ingreso)"),
                   objetivo = c("log_l2", "l1", FINAL_OBJ), iteraciones = ITER,
                   hojas = c(127, mejor_l1$modelo$params$num_leaves, HOJAS),
                   min_hoja = c(50, mejor_l1$modelo$params$min_data_in_leaf, MIN_HOJA),
                   modelo_final = c(FINAL_OBJ == "log_l2", FINAL_OBJ == "l1", FALSE)),
        "hiperparametros_finales.csv")
HOJAS_L1 <- mejor_l1$modelo$params$num_leaves; MIN_HOJA_L1 <- mejor_l1$modelo$params$min_data_in_leaf
rm(lgb_v, aj_sin_te, aj_ing, lm_v, lm_ing, mejor_l1, final_v); invisible(gc())

# =============================================================================
# 4. Reentrenamiento con todo train
# =============================================================================
titulo("4. Reentrenamiento con todo train (hiperparámetros e iteraciones de la validación)")

# El hospital se vuelve a codificar: fuera de pliegue en train y, para test, con
# todo train. Un hospital de test que no está en train recibe la media general.
te_f <- codificar_hospital(train, test)
train[, te_hosp := te_f$entrena]
test[,  te_hosp := te_f$evalua]
cat("AIH de test cuyo hospital no tiene AIH en train:", sum(!test$CNES %in% train$CNES), "\n")

# Mismas iteraciones que en la validación: con 25 % más datos podrían convenir
# algunas más, pero no hay forma honesta de saberlo sin mirar el test.
fin <- list()
fin$tabla   <- ajustar_tabla(train)
fin$lm      <- cronometro("Regresión lineal log (alta)", ajustar_lm(train, ALTA_TE))
fin$lm_ing  <- cronometro("Regresión lineal log (ingreso)", ajustar_lm(train, INGRESO_TE))
fin$lgb_log <- cronometro("LightGBM log · L2 (alta)",
                          ajustar_lgb(train, ALTA_TE, "log_l2", n_iter = ITER[["lgb_log"]]))
fin$lgb_l1  <- cronometro("LightGBM L1 reales (alta)",
                          ajustar_lgb(train, ALTA_TE, "l1", hojas = HOJAS_L1, min_hoja = MIN_HOJA_L1,
                                      n_iter = ITER[["lgb_l1"]]))
fin$lgb_ing <- cronometro("LightGBM (ingreso)",
                          ajustar_lgb(train, INGRESO_TE, FINAL_OBJ, hojas = HOJAS, min_hoja = MIN_HOJA,
                                      n_iter = ITER[["lgb_ing"]]))
FINAL_KEY <- if (FINAL_OBJ == "log_l2") "lgb_log_alta" else "lgb_l1_alta"
modelo_final <- if (FINAL_OBJ == "log_l2") fin$lgb_log else fin$lgb_l1

# =============================================================================
# 5. Evaluación en test: una sola vez
# =============================================================================
titulo("5. Evaluación en test (una sola vez)")
y <- test$VAL_TOT
pred <- data.table(
  N_AIH = test$N_AIH, CNES = test$CNES, VAL_TOT = y,
  base_mediana = median(train$VAL_TOT),
  base_tabla   = predecir_tabla(fin$tabla, test),
  lm_alta      = predecir_lm(fin$lm, test),
  lm_ingreso   = predecir_lm(fin$lm_ing, test),
  lgb_log_alta = predecir_lgb(fin$lgb_log, test),
  lgb_l1_alta  = predecir_lgb(fin$lgb_l1, test),
  lgb_ingreso  = predecir_lgb(fin$lgb_ing, test))
stopifnot(!anyNA(pred))
pred[, pred_final := get(FINAL_KEY)]

NOMBRES <- c(base_mediana = "Línea base: mediana global",
             base_tabla   = "Línea base: mediana por procedimiento × UCI",
             lm_alta      = "Regresión lineal log · exp(ŷ)",
             lgb_log_alta = "LightGBM log · L2",
             lgb_l1_alta  = mejor_l1_nm,
             lm_ingreso   = "Regresión lineal log · exp(ŷ) (al ingreso)",
             lgb_ingreso  = "LightGBM (al ingreso)")
CONJ <- c(base_mediana = "—", base_tabla = "alta", lm_alta = "alta", lgb_log_alta = "alta",
          lgb_l1_alta = "alta", lm_ingreso = "ingreso", lgb_ingreso = "ingreso")
res_test <- rbindlist(lapply(names(NOMBRES), function(k)
  metricas(y, pred[[k]], NOMBRES[[k]], CONJ[[k]])))

# Intervalo bootstrap del WAPE de test (remuestreo de AIH, 1.000 réplicas):
# cuánto podría moverse el WAPE con otra muestra de internaciones nuevas
set.seed(SEMILLA)
B <- 1000
boot_idx <- replicate(B, sample.int(length(y), replace = TRUE), simplify = FALSE)
boot <- rbindlist(lapply(names(NOMBRES), function(k) {
  w <- vapply(boot_idx, function(i) wape(y[i], pred[[k]][i]), numeric(1))
  data.table(modelo = NOMBRES[[k]], WAPE_IC95_inf = round(quantile(w, 0.025), 2),
             WAPE_IC95_sup = round(quantile(w, 0.975), 2))
}))
rm(boot_idx); invisible(gc())
res_test <- merge(res_test, boot, by = "modelo", sort = FALSE)
res_test <- merge(res_test, val[, .(modelo, WAPE_validacion = WAPE)], by = "modelo",
                  all.x = TRUE, sort = FALSE)
res_test[, modelo_final := modelo == NOMBRES[[FINAL_KEY]]]
res_test[, cumple_meta := WAPE < 15]
setorder(res_test, conjunto, -WAPE)
cat("\nResultados en test:\n"); print(res_test)
guardar(res_test, "metricas_test.csv")

# Error del modelo final por grupo: ¿dónde se equivoca más?
test[, `:=`(pred_final = pred$pred_final,
            decil_costo_obs = cut(VAL_TOT, c(-Inf, quantile(train$VAL_TOT, 1:9 / 10), Inf),
                                  labels = sprintf("D%02d", 1:10)))]
por_grupo <- function(var) {
  test[, .(n = .N, gasto_obs = round(sum(VAL_TOT)), gasto_pred = round(sum(pred_final)),
           WAPE = round(wape(VAL_TOT, pred_final), 2),
           mediana_error_pct = round(100 * median(abs(VAL_TOT - pred_final) / VAL_TOT), 1)),
       by = .(nivel = as.character(get(var)))][, variable := var][order(nivel)]
}
GRUPOS <- c("uso_uti", "proc_quirurgico", "cobranca_g", "region", "grupo_edad",
            "larga_permanencia", "decil_costo_obs")
err_grupo <- rbindlist(lapply(GRUPOS, por_grupo))
setcolorder(err_grupo, "variable")
cat("\nWAPE del modelo final por grupo (test):\n"); print(err_grupo, nrows = 100)
guardar(err_grupo, "wape_por_grupo_test.csv")

# Calibración: por decil de la PREDICCIÓN, ¿coincide el gasto predicho con el real?
test[, decil_pred := cut(pred_final, unique(quantile(pred_final, 0:10 / 10)),
                         include.lowest = TRUE, labels = FALSE)]
calib <- test[, .(n = .N, costo_medio_obs = round(mean(VAL_TOT)), costo_medio_pred = round(mean(pred_final)),
                  mediana_obs = round(median(VAL_TOT)), mediana_pred = round(median(pred_final))),
              by = decil_pred][order(decil_pred)]
print(calib)
guardar(calib, "calibracion_deciles_test.csv")

# =============================================================================
# 6. Figuras y guardado para 06_shap
# =============================================================================
titulo("6. Figuras y archivos para 06_shap")

reales <- scales::label_number(prefix = "R$ ", big.mark = ".", decimal.mark = ",", accuracy = 1)
AZUL <- "#2a78d6"; NARANJA <- "#eb6834"; GRIS <- "#9aa0a6"
theme_set(theme_minimal(base_size = 11) +
            theme(panel.grid.minor = element_blank(), plot.title = element_text(face = "bold"),
                  plot.title.position = "plot", legend.position = "top",
                  plot.caption = element_text(color = "grey40", hjust = 0)))
guardar_fig <- function(p, nombre, ancho = 8, alto = 5)
  ggsave(file.path(DIR_FIG, nombre), p, width = ancho, height = alto, dpi = 150,
         device = ragg::agg_png, bg = "white")

# 6a. WAPE en test por modelo
g <- copy(res_test)
g[, conjunto_lab := fifelse(conjunto == "ingreso", "Al ingreso",
                            fifelse(conjunto == "alta", "Al alta", "Sin variables"))]
g[modelo_final == TRUE, modelo := paste(modelo, "★ final")]
g[, modelo := factor(modelo, levels = modelo[order(-WAPE)])]
p <- ggplot(g, aes(WAPE, modelo, fill = conjunto_lab)) +
  geom_col(width = 0.65) +
  geom_errorbar(aes(xmin = WAPE_IC95_inf, xmax = WAPE_IC95_sup), width = 0.25, color = "grey30",
                orientation = "y") +
  geom_vline(xintercept = 15, linetype = "dashed", color = "grey20") +
  geom_text(aes(x = WAPE_IC95_sup, label = sprintf("%.1f %%", WAPE)), hjust = -0.3, size = 3.3) +
  annotate("text", x = 15, y = Inf, label = "meta 15 %", hjust = -0.1, vjust = 1.2, size = 3.2) +
  scale_fill_manual(values = c("Al alta" = AZUL, "Al ingreso" = NARANJA, "Sin variables" = GRIS), name = NULL) +
  scale_x_continuous(expand = expansion(mult = c(0, 0.12))) +
  labs(title = "WAPE en test por modelo",
       subtitle = sprintf("%s AIH de test, nunca usadas para entrenar; barras: IC 95 %% bootstrap",
                          format(nrow(test), big.mark = ".", decimal.mark = ",")),
       x = "WAPE (%)", y = NULL)
guardar_fig(p, "05_wape_modelos.png", 9, 4.8)

# 6b. Observado vs predicho (modelo final), escala log
p <- ggplot(test, aes(pred_final, VAL_TOT)) +
  geom_bin2d(bins = 90) +
  geom_abline(slope = 1, intercept = 0, color = NARANJA, linewidth = 0.6) +
  scale_x_log10(labels = reales) + scale_y_log10(labels = reales) +
  scale_fill_gradient(low = "#cfe0f5", high = "#0b3d78", trans = "log10", name = "AIH") +
  labs(title = "Costo observado frente a costo predicho (test, modelo final)",
       subtitle = "Cada celda cuenta internaciones; la línea es la predicción perfecta",
       x = "Predicho", y = "Observado (VAL_TOT)") +
  theme(legend.position = "right")
guardar_fig(p, "05_observado_vs_predicho.png", 7.5, 6)

# 6c. Calibración por decil de la predicción
cl <- melt(calib, id.vars = "decil_pred", measure.vars = c("costo_medio_obs", "costo_medio_pred"))
cl[, variable := fifelse(variable == "costo_medio_obs", "Observado", "Predicho")]
p <- ggplot(cl, aes(factor(decil_pred), value, color = variable, group = variable)) +
  geom_line() + geom_point(size = 2) +
  scale_y_log10(labels = reales) +
  scale_color_manual(values = c("Observado" = NARANJA, "Predicho" = AZUL), name = NULL) +
  labs(title = "Costo medio observado y predicho por decil de la predicción (test)",
       x = "Decil del costo predicho", y = "Costo medio (escala log)")
guardar_fig(p, "05_calibracion_deciles.png", 8, 4.8)

# 6d. WAPE por grupo
eg <- err_grupo[variable %in% c("uso_uti", "proc_quirurgico", "cobranca_g", "region", "decil_costo_obs")]
eg[, variable := factor(variable, levels = c("uso_uti", "proc_quirurgico", "cobranca_g", "region", "decil_costo_obs"),
                        labels = c("Usó UCI", "Procedimiento quirúrgico", "Desenlace", "Región",
                                   "Decil del costo observado"))]
p <- ggplot(eg, aes(WAPE, reorder(nivel, WAPE))) +
  geom_col(fill = AZUL, width = 0.65) +
  geom_vline(xintercept = 15, linetype = "dashed") +
  geom_text(aes(label = sprintf("%.1f", WAPE)), hjust = -0.2, size = 3) +
  facet_wrap(~variable, scales = "free_y", ncol = 2) +
  scale_x_continuous(expand = expansion(mult = c(0, 0.15))) +
  labs(title = "WAPE del modelo final por grupo (test)", x = "WAPE (%)", y = NULL)
guardar_fig(p, "05_wape_por_grupo.png", 9, 8)

# 6e. Guardado para 06_shap
lgb.save(modelo_final$modelo, file.path(DIR_TAB, "lgb_final.txt"))
saveRDS(list(vars = modelo_final$vars, reglas = modelo_final$reglas,
             categoricas = modelo_final$categoricas, objetivo = modelo_final$objetivo,
             n_iter = modelo_final$n_iter, hojas = HOJAS, min_hoja = MIN_HOJA,
             te_tabla = te_f$tabla, te_media_general = te_f$media_general,
             m_suavizado = M_SUAVIZADO),
        file.path(DIR_TAB, "insumos_shap.rds"))
# te_hosp de cada AIH (fuera de pliegue en train, con todo train en test)
write_parquet(rbind(train[, .(N_AIH, particion, te_hosp)], test[, .(N_AIH, particion, te_hosp)]),
              file.path(DIR_TAB, "te_hosp.parquet"))
write_parquet(pred, file.path(DIR_TAB, "predicciones_test.parquet"))
guardar(data.table(paso = names(tiempos), segundos = unlist(tiempos)), "tiempos.csv")

cat("\nModelo final:", NOMBRES[[FINAL_KEY]], "·", modelo_final$n_iter, "iteraciones\n")
cat("WAPE en test:", res_test[modelo_final == TRUE, WAPE], "%\n")
cat("Tiempo total:", round(as.numeric(difftime(Sys.time(), t_ini, units = "mins")), 1), "min\n")
