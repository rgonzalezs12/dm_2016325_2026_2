# =============================================================================
# 05_modelos.R — Entrenamiento, evaluación y comparación de modelos (sección 4.5)
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data_limpia/k80_variables.parquet
# Salida  : resultados/modelos_comparacion.csv, resultados/arbol_decision.png
#           data_limpia/modelo_final.rds  (modelo + datos de prueba para SHAP)
# =============================================================================

library(arrow)
library(dplyr)
library(xgboost)
library(Matrix)
library(rpart)        # árbol de decisión
library(rpart.plot)   # install.packages("rpart.plot")
library(ranger)       # install.packages("ranger")
library(lightgbm)     # install.packages("lightgbm")

set.seed(2026)
dir.create("resultados", showWarnings = FALSE)

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

# -----------------------------------------------------------------------------
# 1. Datos y variables del modelo final (sin proxies; ver 04_proxies.R)
# -----------------------------------------------------------------------------
v <- read_parquet("data_limpia/k80_variables.parquet")

predictores <- c(
  # paciente
  "edad_anios", "sexo", "raza_color",
  # lugar y hospital
  "region", "uf_hosp", "fuera_municipio", "fuera_uf",
  "vol_hosp_k80", "NAT_JUR", "GESTAO", "REGCT",
  # tiempo
  "anio_inter", "mes_inter", "dia_semana",
  # internación
  "ESPEC", "caracter", "DIAS_PERM", "uso_uci", "UTI_MES_TO", "MARCA_UTI",
  "UTI_INT_TO", "muerte", "COBRANCA",
  # procedimiento
  # FINANC y FAEC_TP se excluyen: indican la fuente de pago (FAEC / complemento
  # federal del Programa Nacional de Reducción de Filas), parte de VAL_TOT.
  # Evidencia: con ellas WAPE = 6,99 %; sin ellas WAPE = 12,86 % (ver sección 7b).
  "PROC_SOLIC", "PROC_REA", "proc_cambio", "COMPLEX",
  # diagnóstico
  "diag_sub", "n_diag_sec", "cap_diag_sec1"
)

# -----------------------------------------------------------------------------
# 2. Partición entrenamiento / prueba (80 / 20, aleatoria)
# -----------------------------------------------------------------------------
v <- v |> mutate(conjunto = if_else(runif(n()) < 0.8, "train", "test"))
table(v$conjunto)

# Categorías raras (< 30 casos en entrenamiento) → "OTRO", fijado con train
agrupar_raras <- function(x, conjunto, min_n = 30) {
  frec <- table(x[conjunto == "train"])
  comunes <- names(frec)[frec >= min_n]
  if_else(x %in% comunes, x, "OTRO")
}
v <- v |>
  mutate(across(c(PROC_REA, PROC_SOLIC, COBRANCA, ESPEC, NAT_JUR, MARCA_UTI,
                  FINANC, FAEC_TP, REGCT, diag_sub, cap_diag_sec1),
                ~ agrupar_raras(coalesce(as.character(.x), "NA"), conjunto)))

# -----------------------------------------------------------------------------
# 3. Efecto del hospital: codificación de CNES por la media del costo
#    - En train: fuera de fold (5 folds) para no filtrar el propio valor.
#    - En test : media de todo train.
#    - Suavizado hacia la media global con k = 20 internaciones.
# -----------------------------------------------------------------------------
k_suav <- 20
media_global <- mean(v$VAL_TOT[v$conjunto == "train"])

codif <- function(cnes_fit, y_fit, cnes_apl) {
  tab <- tibble(CNES = cnes_fit, y = y_fit) |>
    group_by(CNES) |>
    summarise(n = n(), m = mean(y), .groups = "drop") |>
    mutate(te = (n * m + k_suav * media_global) / (n + k_suav))
  out <- tab$te[match(cnes_apl, tab$CNES)]
  coalesce(out, media_global)
}

tr <- which(v$conjunto == "train")
te <- which(v$conjunto == "test")
fold <- sample(rep(1:5, length.out = length(tr)))

v$cnes_te <- NA_real_
for (f in 1:5) {
  dentro <- tr[fold != f]; fuera <- tr[fold == f]
  v$cnes_te[fuera] <- codif(v$CNES[dentro], v$VAL_TOT[dentro], v$CNES[fuera])
}
v$cnes_te[te] <- codif(v$CNES[tr], v$VAL_TOT[tr], v$CNES[te])

predictores <- c(predictores, "cnes_te")

# -----------------------------------------------------------------------------
# 4. Matriz de diseño (one-hot dispersa)
# -----------------------------------------------------------------------------
df <- v |>
  select(all_of(predictores)) |>
  mutate(across(where(is.character), factor),
         across(where(is.logical), as.numeric))

X <- sparse.model.matrix(~ . - 1, data = df)
y <- v$VAL_TOT
dim(X)

resultados <- list()

# -----------------------------------------------------------------------------
# 5. Modelo 0 — Referencia: mediana del costo por procedimiento realizado
# -----------------------------------------------------------------------------
med_proc <- v[tr, ] |> group_by(PROC_REA) |> summarise(p = median(VAL_TOT))
pred0 <- med_proc$p[match(v$PROC_REA[te], med_proc$PROC_REA)]
pred0 <- coalesce(pred0, median(y[tr]))
resultados$`0. Mediana por procedimiento` <- wape(y[te], pred0)

# -----------------------------------------------------------------------------
# 6. Modelo 2 — Regresión lineal sobre log(VAL_TOT)
#    (muestra de 150.000 de train por memoria; mismas variables)
# -----------------------------------------------------------------------------
tr_lm <- sample(tr, min(150000, length(tr)))
fit_lm <- lm(log(VAL_TOT) ~ ., data = cbind(VAL_TOT = y[tr_lm], df[tr_lm, ]))
pred1 <- exp(predict(fit_lm, newdata = df[te, ]))
resultados$`2. Regresión lineal (log)` <- wape(y[te], pred1)

# -----------------------------------------------------------------------------
# 7. Modelo 5 — XGBoost (modelo final) con pérdida absoluta (alineada con el WAPE)
#    Validación interna (10 % de train) para parada temprana.
# -----------------------------------------------------------------------------
val   <- sample(tr, 0.1 * length(tr))
tr_xg <- setdiff(tr, val)

dtr  <- xgb.DMatrix(X[tr_xg, ], label = y[tr_xg])
dval <- xgb.DMatrix(X[val, ],   label = y[val])

params <- list(objective = "reg:absoluteerror", eval_metric = "mae",
               eta = 0.05, max_depth = 8, subsample = 0.8,
               colsample_bytree = 0.8, min_child_weight = 5)

fit_xgb <- xgb.train(params = params, data = dtr, nrounds = 3000,
                     evals = list(val = dval),
                     early_stopping_rounds = 100, verbose = 0)

pred2 <- predict(fit_xgb, X[te, ])
resultados$`5. XGBoost (MAE)` <- wape(y[te], pred2)

# -----------------------------------------------------------------------------
# 7b. Evidencia de proxy: mismo XGBoost agregando FINANC y FAEC_TP
#     (no es el modelo final; solo cuantifica cuánto "aportan")
# -----------------------------------------------------------------------------
X_fin <- cbind(X, sparse.model.matrix(~ FINANC + FAEC_TP - 1,
                                      data = v |> mutate(across(c(FINANC, FAEC_TP), factor))))
fit_fin <- xgb.train(params = params,
                     data = xgb.DMatrix(X_fin[tr_xg, ], label = y[tr_xg]),
                     nrounds = 3000,
                     evals = list(val = xgb.DMatrix(X_fin[val, ], label = y[val])),
                     early_stopping_rounds = 100, verbose = 0)
resultados$`5b. XGBoost + FINANC/FAEC_TP (proxy, no válido)` <-
  wape(y[te], predict(fit_fin, X_fin[te, ]))
rm(X_fin, fit_fin); gc()

# -----------------------------------------------------------------------------
# 7c. Modelos adicionales (se entrenan después del XGBoost para no alterar
#     su partición de validación; cada uno fija su propia semilla)
# -----------------------------------------------------------------------------
datos_tr <- function(idx) cbind(VAL_TOT = y[idx], df[idx, ])

# Modelo 1 — Árbol de decisión (CART, rpart). Interpretable; 150.000 casos de train.
set.seed(2026)
tr_arbol <- sample(tr, min(150000, length(tr)))
fit_arbol <- rpart(VAL_TOT ~ ., data = datos_tr(tr_arbol), method = "anova",
                   control = rpart.control(cp = 0.001, minbucket = 100, maxdepth = 10,
                                           xval = 5))
# Poda con la regla de 1 error estándar sobre la validación cruzada interna
cpt <- fit_arbol$cptable
cp_1se <- cpt[which(cpt[, "xerror"] <= min(cpt[, "xerror"]) +
                      cpt[which.min(cpt[, "xerror"]), "xstd"])[1], "CP"]
fit_arbol <- prune(fit_arbol, cp = cp_1se)
pred_arbol <- predict(fit_arbol, newdata = df[te, ])
resultados$`1. Árbol de decisión (rpart)` <- wape(y[te], pred_arbol)

png("resultados/arbol_decision.png", width = 2400, height = 1400, res = 200)
rpart.plot(prune(fit_arbol, cp = max(cp_1se, 0.005)), type = 2, extra = 101,
           box.palette = "Blues", branch.lty = 3, under = TRUE, tweak = 1.1,
           main = "Árbol de decisión para VAL_TOT (versión simplificada para visualizar)")
dev.off()

# Modelo 3 — Random Forest (ranger) con bosque cuantílico: predice la MEDIANA,
# coherente con el WAPE. 150.000 casos de train por memoria.
set.seed(2026)
tr_rf <- sample(tr, min(150000, length(tr)))
fit_rf <- ranger(VAL_TOT ~ ., data = datos_tr(tr_rf),
                 num.trees = 300, mtry = floor(sqrt(ncol(df))) * 2,
                 min.node.size = 10, quantreg = TRUE,
                 respect.unordered.factors = "order",
                 num.threads = max(1, parallel::detectCores() - 1), seed = 2026)
pred_rf <- predict(fit_rf, data = df[te, ], type = "quantiles", quantiles = 0.5)$predictions[, 1]
resultados$`3. Random Forest (mediana, ranger)` <- wape(y[te], pred_rf)
rm(fit_rf); gc()

# Modelo 4 — LightGBM con pérdida L1 (absoluta), mismas filas de train y validación
# que el XGBoost y la misma matriz dispersa.
set.seed(2026)
dtr_lgb  <- lgb.Dataset(X[tr_xg, ], label = y[tr_xg])
dval_lgb <- lgb.Dataset.create.valid(dtr_lgb, X[val, ], label = y[val])
params_lgb <- list(objective = "regression_l1", metric = "l1",
                   learning_rate = 0.05, num_leaves = 63, min_data_in_leaf = 20,
                   feature_fraction = 0.8, bagging_fraction = 0.8, bagging_freq = 1,
                   seed = 2026, verbose = -1)
fit_lgb <- lgb.train(params = params_lgb, data = dtr_lgb, nrounds = 3000,
                     valids = list(val = dval_lgb), early_stopping_rounds = 100,
                     verbose = -1)
pred_lgb <- predict(fit_lgb, X[te, ])
resultados$`4. LightGBM (L1)` <- wape(y[te], pred_lgb)

# -----------------------------------------------------------------------------
# 8. Comparación
# -----------------------------------------------------------------------------
comparacion <- tibble(modelo = names(resultados),
                      WAPE_test = round(unlist(resultados), 2)) |>
  arrange(modelo)
comparacion
write.csv(comparacion, "resultados/modelos_comparacion.csv", row.names = FALSE)

# WAPE del modelo final por subgrupo (¿dónde se equivoca?)
wape_sub <- v[te, ] |>
  mutate(pred = pred2) |>
  group_by(caracter, uso_uci) |>
  summarise(n = n(), WAPE = round(wape(VAL_TOT, pred), 2), .groups = "drop")
wape_sub
write.csv(wape_sub, "resultados/wape_subgrupos.csv", row.names = FALSE)

# -----------------------------------------------------------------------------
# 9. Robustez temporal: entrenar hasta jun-2025 y probar en jul–dic 2025
# -----------------------------------------------------------------------------
t_tr <- which(v$DT_INTER <  as.Date("2025-07-01"))
t_te <- which(v$DT_INTER >= as.Date("2025-07-01"))
fit_t <- xgb.train(params = params, data = xgb.DMatrix(X[t_tr, ], label = y[t_tr]),
                   nrounds = xgb.attr(fit_xgb, "best_iteration") %||% 1000, verbose = 0)
wape_temporal <- wape(y[t_te], predict(fit_t, X[t_te, ]))
round(wape_temporal, 2)
write.csv(data.frame(entrenamiento = "DT_INTER < 2025-07-01",
                     prueba = "DT_INTER >= 2025-07-01",
                     WAPE = round(wape_temporal, 2)),
          "resultados/wape_temporal.csv", row.names = FALSE)
# Nota: cnes_te usa la partición aleatoria; es una aproximación de la robustez temporal.

# -----------------------------------------------------------------------------
# 10. Guardar para SHAP (fuera del repo: data_limpia/ está en .gitignore)
# -----------------------------------------------------------------------------
saveRDS(list(modelo = fit_xgb, X_test = X[te, ], datos_test = v[te, ],
             pred_test = pred2, predictores = predictores),
        "data_limpia/modelo_final.rds")
xgb.save(fit_xgb, "resultados/xgb_final.ubj")