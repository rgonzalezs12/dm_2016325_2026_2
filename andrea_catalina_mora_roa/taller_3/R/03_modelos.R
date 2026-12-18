# =============================================================================
# Taller 3 - Minería de Datos (2016325)
# 03_modelos.R: variables proxy, modelos, evaluación e interpretación SHAP
#
# Entrada:  datos/base_limpia.parquet   (02_limpieza.R)
# Salidas:  salidas/proxy_*.csv, salidas/metricas_modelos.csv,
#           salidas/wape_*.csv, salidas/predicciones_test.csv,
#           salidas/shap.rds, salidas/shap_casos.csv, salidas/modelo_xgb.ubj
#
# Métrica objetivo: WAPE = 100 * sum(|y - yhat|) / sum(y) < 15 % en prueba.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr)
  library(readr)
  library(ranger)
  library(xgboost)
  library(shapviz)
})

SEMILLA <- 2016325
set.seed(SEMILLA)
dir.create("salidas", showWarnings = FALSE)

base <- read_parquet("datos/base_limpia.parquet")
y <- base$VAL_TOT

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
metricas <- function(modelo, y, yhat) tibble(
  modelo = modelo, WAPE = wape(y, yhat), MAE = mean(abs(y - yhat)),
  RMSE = sqrt(mean((y - yhat)^2)),
  R2 = 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)
)
cero <- function(nombre) if (nombre %in% names(base)) coalesce(base[[nombre]], 0) else rep(0, nrow(base))

# =============================================================================
# 1. Variables proxy: evidencia de que contienen o reconstruyen el costo
# =============================================================================
# 1a. Relaciones exactas (|diferencia| < 1 centavo)
sh <- cero("VAL_SH"); sp <- cero("VAL_SP"); uti <- cero("VAL_UTI"); uci <- cero("VAL_UCI")
comp <- cero("VAL_SH_FED") + cero("VAL_SP_FED") + cero("VAL_SH_GES") + cero("VAL_SP_GES")
candidatas <- list(
  "VAL_SH + VAL_SP"                          = sh + sp,
  "VAL_SH + VAL_SP + VAL_UTI"                = sh + sp + uti,
  "VAL_SH + VAL_SP + complementos (FED, GES)" = sh + sp + comp,
  "VAL_SH + VAL_SP + VAL_UCI + complementos" = sh + sp + uci + comp
)
proxy_relaciones <- bind_rows(lapply(names(candidatas), function(n) tibble(
  relacion = n,
  pct_exacta = mean(abs(y - candidatas[[n]]) < 0.01) * 100,
  correlacion = cor(y, candidatas[[n]])
)))
# US_TOT es VAL_TOT en dólares: la razón VAL_TOT / US_TOT es la tasa de cambio
if ("US_TOT" %in% names(base)) {
  tasa <- base |> filter(US_TOT > 0) |>
    mutate(tasa = VAL_TOT / US_TOT) |>
    group_by(COMPETENCIA) |>
    summarise(tasa_media = mean(tasa), cv_tasa = sd(tasa) / mean(tasa), .groups = "drop")
  write_csv(tasa, "salidas/proxy_us_tot_tasa.csv")
  proxy_relaciones <- bind_rows(proxy_relaciones, tibble(
    relacion = "US_TOT x tasa de cambio del mes",
    pct_exacta = NA_real_, correlacion = cor(y, base$US_TOT, use = "complete.obs")))
}
write_csv(proxy_relaciones, "salidas/proxy_relaciones.csv")

# 1b. Correlación (Spearman) con VAL_TOT de las candidatas numéricas
candidatas_num <- intersect(
  c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "VAL_SH_FED", "VAL_SP_FED",
    "VAL_SH_GES", "VAL_SP_GES", "QT_DIARIAS", "DIAR_ACOM", "DIAS_PERM", "DIAS_UCI"),
  names(base))
candidatas_num <- candidatas_num[sapply(candidatas_num, function(v) sd(base[[v]], na.rm = TRUE) > 0)]
tibble(variable = candidatas_num) |>
  rowwise() |>
  mutate(spearman = cor(base[[variable]], y, method = "spearman", use = "complete.obs"),
         pct_distinto_de_cero = mean(base[[variable]] != 0, na.rm = TRUE) * 100) |>
  ungroup() |> arrange(desc(abs(spearman))) |>
  write_csv("salidas/proxy_correlaciones.csv")

# Proxies monetarias: contienen el costo o lo expresan en otra unidad.
# QT_DIARIAS y DIAR_ACOM son cantidades facturadas (diarias pagadas), es decir,
# insumos directos del cálculo del pago, no características clínicas.
proxies <- intersect(c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                       "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                       "QT_DIARIAS", "DIAR_ACOM"), names(base))

# =============================================================================
# 2. Preparación de variables
# =============================================================================
# Agrupa categorías: conserva las n más frecuentes con al menos min_n casos
# (las raras irían solo a prueba o solo a entrenamiento) y junta el resto en "Otros".
agrupar <- function(x, n, min_n = 30) {
  x <- if_else(is.na(x) | x == "", "Desconocido", as.character(x))
  frec <- sort(table(x), decreasing = TRUE)
  top <- names(frec)[frec >= min_n][seq_len(min(n, sum(frec >= min_n)))]
  factor(if_else(x %in% top, x, "Otros"))
}

base <- base |>
  mutate(
    PROC_REA_L   = agrupar(PROC_REA, 30),
    PROC_SOLIC_L = agrupar(PROC_SOLIC, 30),
    CAP_DIAG_SEC1 = agrupar(CAP_DIAG_SEC1, 10),
    across(c(SEXO_D, RAZA_D, CAR_INT_D, ESPEC_D, COMPLEX_D, FINANC_D, NAT_JUR_D,
             SALIDA_D, GESTAO_D, UF_HOSP, REGION_HOSP, SUBTIPO_H33),
           ~ agrupar(.x, 40)),
    DIA_SEMANA = factor(DIA_SEMANA),
    across(where(is.logical), as.integer)
  )

# Partición entrenamiento / prueba (80/20). La prueba no se toca hasta el final.
n <- nrow(base)
id_test <- sample(n, round(0.2 * n))
es_test <- seq_len(n) %in% id_test

# Efecto del hospital (target encoding suavizado de log(VAL_TOT) por CNES).
# Se calcula SOLO con entrenamiento y, dentro de entrenamiento, fuera de
# pliegue (5 pliegues), para que ninguna internación use su propio costo.
codificar_hospital <- function(cnes, logy, entrenar, k = 20) {
  media_global <- mean(logy[entrenar])
  tabla <- tibble(CNES = cnes[entrenar], ly = logy[entrenar]) |>
    group_by(CNES) |> summarise(s = sum(ly), m = n(), .groups = "drop")
  te <- rep(NA_real_, length(cnes))
  # prueba: con todo el entrenamiento
  t_full <- tabla |> mutate(te = (s + k * media_global) / (m + k))
  te[!entrenar] <- coalesce(t_full$te[match(cnes[!entrenar], t_full$CNES)], media_global)
  # entrenamiento: fuera de pliegue
  idx_tr <- which(entrenar)
  pliegue <- sample(rep(1:5, length.out = length(idx_tr)))
  for (f in 1:5) {
    dentro <- idx_tr[pliegue != f]; fuera <- idx_tr[pliegue == f]
    mg <- mean(logy[dentro])
    t_f <- tibble(CNES = cnes[dentro], ly = logy[dentro]) |>
      group_by(CNES) |> summarise(te = (sum(ly) + k * mg) / (n() + k), .groups = "drop")
    te[fuera] <- coalesce(t_f$te[match(cnes[fuera], t_f$CNES)], mg)
  }
  te
}
base$EFECTO_HOSP <- codificar_hospital(base$CNES, log(y), !es_test)

# Conjuntos de variables
v_paciente <- c("EDAD", "SEXO_D", "RAZA_D")
v_hospital <- c("UF_HOSP", "REGION_HOSP", "NAT_JUR_D", "GESTAO_D", "EFECTO_HOSP",
                "VOLUMEN_HOSP", intersect(c("CAMAS_TOTAL", "CAMAS_UCI"), names(base)))
v_municipio <- c("FUERA_MUNICIPIO", "FUERA_UF")
v_ingreso <- c("CAR_INT_D", "ESPEC_D", "PROC_SOLIC_L", "SUBTIPO_H33", "N_DIAG_SEC",
               "CAP_DIAG_SEC1", "DIABETES_SEC", "HTA_SEC", "ANIO_INTER", "MES_INTER",
               "DIA_SEMANA")
v_alta <- c("PROC_REA_L", "PROC_CAMBIO", "COMPLEX_D", "FINANC_D", "DIAS_PERM",
            "UCI", "DIAS_UCI", "MORTE", "SALIDA_D")

# Se descartan variables sin variación (p. ej., si ninguna internación usó UCI)
con_variacion <- function(v) v[sapply(v, function(x) n_distinct(base[[x]]) > 1)]
vars_ingreso <- con_variacion(c(v_paciente, v_hospital, v_municipio, v_ingreso))
vars_final   <- con_variacion(c(vars_ingreso, v_alta))

# Matriz para xgboost (one-hot), conservando a qué variable pertenece cada
# columna para luego agregar los valores SHAP por variable original.
matriz <- function(vars) {
  df <- as.data.frame(base[, vars])
  mf <- model.frame(~ . - 1, data = df, na.action = na.pass)
  X <- model.matrix(attr(mf, "terms"), mf)   # conserva los NA (xgboost los maneja)
  asignacion <- attr(X, "assign")
  terminos <- attr(terms(mf), "term.labels")
  colapsar <- split(colnames(X), terminos[asignacion])
  # se agrupan las columnas dummy de cada factor (aunque sea una sola columna)
  colapsar <- colapsar[mapply(function(cols, nom) length(cols) > 1 || cols[1] != nom,
                              colapsar, names(colapsar))]
  list(X = X, df = df, colapsar = colapsar)
}

# Versión imputada (mediana) para regresión lineal y Random Forest
imputar <- function(vars) {
  df <- as.data.frame(base[, vars])
  for (v in names(df)) if (is.numeric(df[[v]]))
    df[[v]][is.na(df[[v]])] <- median(df[[v]][!es_test], na.rm = TRUE)
  df
}

# =============================================================================
# 3. Modelos
# =============================================================================
xgb_version3 <- packageVersion("xgboost") >= "3.0.0"
parametros <- list(objective = "reg:absoluteerror", eta = 0.05, max_depth = 8,
                   subsample = 0.8, colsample_bytree = 0.8, min_child_weight = 5,
                   base_score = median(y[!es_test]), eval_metric = "mae")

# Número de árboles: parada temprana con 10 % del entrenamiento como validación
elegir_rondas <- function(X, yy, params = parametros, max_rondas = 3000) {
  val <- sample(c(TRUE, FALSE), nrow(X), replace = TRUE, prob = c(.1, .9))
  dtr <- xgb.DMatrix(X[!val, , drop = FALSE], label = yy[!val])
  dva <- xgb.DMatrix(X[val, , drop = FALSE], label = yy[val])
  args <- list(params = params, data = dtr, nrounds = max_rondas,
               early_stopping_rounds = 100, verbose = 0)
  args[[if (xgb_version3) "evals" else "watchlist"]] <- list(validacion = dva)
  m <- do.call(xgb.train, args)
  bi <- tryCatch(m$best_iteration, error = function(e) NULL)
  if (is.null(bi)) bi <- tryCatch(as.integer(xgb.attr(m, "best_iteration")) + 1L,
                                  error = function(e) NULL)
  if (is.null(bi) || length(bi) == 0 || is.na(bi)) bi <- 1000L
  as.integer(bi)
}
entrenar_xgb <- function(X, yy, rondas, params = parametros) {
  xgb.train(params = params, data = xgb.DMatrix(X, label = yy),
            nrounds = rondas, verbose = 0)
}

resultados <- list()
predicciones <- tibble(fila = which(es_test), VAL_TOT = y[es_test])

# --- Modelo 1: regresión lineal sobre log(VAL_TOT) (línea base) -------------
df_lin <- imputar(vars_final)
m_lin <- lm(log(y[!es_test]) ~ ., data = df_lin[!es_test, ])
pred_lin <- exp(predict(m_lin, newdata = df_lin[es_test, ]))
resultados$lineal <- metricas("Regresión lineal (log)", y[es_test], pred_lin)
predicciones$pred_lineal <- pred_lin
message("Lineal listo. WAPE = ", round(resultados$lineal$WAPE, 2))

# --- Modelo 2: Random Forest -------------------------------------------------
m_rf <- ranger(x = df_lin[!es_test, ], y = y[!es_test], num.trees = 300,
               min.node.size = 5, respect.unordered.factors = "order",
               seed = SEMILLA)
pred_rf <- predict(m_rf, data = df_lin[es_test, ])$predictions
resultados$rf <- metricas("Random Forest", y[es_test], pred_rf)
predicciones$pred_rf <- pred_rf
message("Random Forest listo. WAPE = ", round(resultados$rf$WAPE, 2))

# --- Modelo 3: XGBoost (pérdida absoluta, alineada con el WAPE) --------------
mx <- matriz(vars_final)
rondas <- elegir_rondas(mx$X[!es_test, ], y[!es_test])
m_xgb <- entrenar_xgb(mx$X[!es_test, ], y[!es_test], rondas)
pred_xgb <- predict(m_xgb, mx$X[es_test, ])
resultados$xgb <- metricas("XGBoost", y[es_test], pred_xgb)
predicciones$pred_xgb <- pred_xgb
message("XGBoost listo (", rondas, " árboles). WAPE = ", round(resultados$xgb$WAPE, 2))

# --- Modelo 4: XGBoost solo con información disponible al ingreso -----------
# Responde al "¿podemos anticiparlo?": sin procedimiento realizado, días,
# UCI ni desenlace.
mi <- matriz(vars_ingreso)
rondas_i <- elegir_rondas(mi$X[!es_test, ], y[!es_test])
m_ing <- entrenar_xgb(mi$X[!es_test, ], y[!es_test], rondas_i)
pred_ing <- predict(m_ing, mi$X[es_test, ])
resultados$ingreso <- metricas("XGBoost al ingreso (anticipación)", y[es_test], pred_ing)
predicciones$pred_ingreso <- pred_ing
message("XGBoost al ingreso listo. WAPE = ", round(resultados$ingreso$WAPE, 2))

# Referencia ingenua: predecir siempre la mediana del entrenamiento
resultados$ingenuo <- metricas("Referencia: mediana", y[es_test],
                               rep(median(y[!es_test]), sum(es_test)))

metricas_tabla <- bind_rows(resultados) |> arrange(WAPE)
write_csv(metricas_tabla, "salidas/metricas_modelos.csv")
print(metricas_tabla)

# Confiabilidad: intervalo bootstrap del WAPE en prueba (modelo XGBoost)
wape_boot <- replicate(1000, {
  i <- sample(sum(es_test), replace = TRUE)
  wape(y[es_test][i], pred_xgb[i])
})
write_csv(tibble(modelo = "XGBoost", wape = resultados$xgb$WAPE,
                 ic95_inf = quantile(wape_boot, .025), ic95_sup = quantile(wape_boot, .975)),
          "salidas/wape_bootstrap.csv")

# Error por subgrupos (¿dónde se equivoca más?)
prueba <- base[es_test, ] |> mutate(pred = pred_xgb)
bind_rows(
  prueba |> group_by(grupo = as.character(REGION_HOSP)) |>
    summarise(n = n(), wape = wape(VAL_TOT, pred), .groups = "drop") |> mutate(corte = "Región"),
  prueba |> group_by(grupo = as.character(PROC_REA_L)) |>
    summarise(n = n(), wape = wape(VAL_TOT, pred), .groups = "drop") |> mutate(corte = "Procedimiento"),
  prueba |> group_by(grupo = if_else(COSTO_EXTREMO == 1, "Costo extremo", "Costo no extremo")) |>
    summarise(n = n(), wape = wape(VAL_TOT, pred), .groups = "drop") |> mutate(corte = "Extremos"),
  prueba |> group_by(grupo = as.character(UCI)) |>
    summarise(n = n(), wape = wape(VAL_TOT, pred), .groups = "drop") |> mutate(corte = "UCI (1 = sí)"),
  prueba |> group_by(grupo = as.character(ANIO_INTER)) |>
    summarise(n = n(), wape = wape(VAL_TOT, pred), .groups = "drop") |> mutate(corte = "Año de internación")
) |> select(corte, grupo, n, wape) |>
  write_csv("salidas/wape_subgrupos.csv")

write_csv(predicciones, "salidas/predicciones_test.csv")

# =============================================================================
# 4. Proxy: comparación del modelo con y sin cada variable
# =============================================================================
# Evaluación rápida (eta 0.1, 500 árboles) para comparar escenarios.
param_rap <- modifyList(parametros, list(eta = 0.1))
escenario <- function(nombre, vars) {
  vars <- con_variacion(intersect(vars, names(base)))
  m <- matriz(vars)
  mod <- entrenar_xgb(m$X[!es_test, ], y[!es_test], 500, param_rap)
  tibble(escenario = nombre, n_variables = length(vars),
         WAPE = wape(y[es_test], predict(mod, m$X[es_test, ])))
}
escenarios <- bind_rows(
  escenario("Final + todas las proxy monetarias", c(vars_final, proxies)),
  escenario("Final + VAL_SH y VAL_SP", c(vars_final, "VAL_SH", "VAL_SP")),
  escenario("Final + US_TOT", c(vars_final, "US_TOT")),
  escenario("Final + QT_DIARIAS y DIAR_ACOM", c(vars_final, "QT_DIARIAS", "DIAR_ACOM")),
  escenario("Final (sin proxies)", vars_final),
  escenario("Final sin PROC_REA", setdiff(vars_final, c("PROC_REA_L", "PROC_CAMBIO", "COMPLEX_D", "FINANC_D"))),
  escenario("Final sin DIAS_PERM ni UCI", setdiff(vars_final, c("DIAS_PERM", "UCI", "DIAS_UCI"))),
  escenario("Final sin efecto hospital", setdiff(vars_final, "EFECTO_HOSP")),
  escenario("Solo información al ingreso", vars_ingreso)
)
write_csv(escenarios, "salidas/proxy_escenarios.csv")
print(escenarios)

# =============================================================================
# 5. SHAP sobre el modelo final (XGBoost)
# =============================================================================
n_shap <- min(2000, sum(es_test))
filas_shap <- sample(which(es_test), n_shap)
sv <- shapviz(m_xgb,
              X_pred = mx$X[filas_shap, , drop = FALSE],
              X = mx$df[filas_shap, , drop = FALSE],
              collapse = mx$colapsar)
saveRDS(sv, "salidas/shap.rds")

pred_shap <- predict(m_xgb, mx$X[filas_shap, , drop = FALSE])
casos <- tibble(fila_shap = seq_len(n_shap), VAL_TOT = y[filas_shap], prediccion = pred_shap) |>
  mutate(caso = case_when(VAL_TOT == max(VAL_TOT) ~ "Costo alto",
                          VAL_TOT == min(VAL_TOT) ~ "Costo bajo")) |>
  filter(!is.na(caso)) |> group_by(caso) |> slice(1) |> ungroup()
write_csv(casos, "salidas/shap_casos.csv")

tryCatch(xgb.save(m_xgb, "salidas/modelo_xgb.ubj"), error = function(e) message("No se guardó el modelo: ", conditionMessage(e)))
saveRDS(list(vars_final = vars_final, vars_ingreso = vars_ingreso, proxies = proxies,
             rondas = rondas, semilla = SEMILLA, n_train = sum(!es_test), n_test = sum(es_test)),
        "salidas/configuracion_modelo.rds")
message("Listo.")
