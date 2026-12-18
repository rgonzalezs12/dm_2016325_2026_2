# Entrenamiento y comparación de modelos para predecir VAL_TOT.
#
# Uso: desde taller_3/  ->  Rscript R/03_modelos.R
# Entrada: data/procesado/c50.rds
# Salida:  data/procesado/modelo_xgb.ubj, X_test.rds, test.rds, metricas.csv,
#          importancia.csv, columnas.rds

suppressPackageStartupMessages({
  library(data.table)
  library(xgboost)
  library(ranger)
})
source("R/utiles.R")
set.seed(2026)

datos <- readRDS(ruta_datos("procesado", "c50.rds"))
datos <- datos[ano_comp %in% 2024:2025 & ano >= 2024]
datos[, y := val_tot]
datos[, qt_diarias := as.numeric(as.character(QT_DIARIAS))]
datos[, `:=`(
  mesmo_municipio = as.integer(mesmo_municipio),
  mesma_uf = as.integer(mesma_uf),
  infeccao = NA_real_
)]
datos[, k_pd := paste(proc_rea, dias_perm)]
datos[, k_pu := paste(proc_rea, uti_dias)]
datos[, k_up := paste(uf, proc_rea)]

# Variables de la base que se usan como predictoras. No se incluye ninguna
# columna VAL_* ni US_TOT/TOT_PT_SP: son el costo o lo reconstruyen.
facs <- c("uf", "regiao", "mes", "dia_semana", "faixa_etaria", "sexo_lbl",
          "raca_lbl", "car_int_lbl", "espec_lbl", "complex_lbl", "NAT_JUR",
          "FINANC", "GESTAO", "REGCT", "COBRANCA", "proc_grupo",
          "proc_subgrupo", "cid_sec_cap", "MARCA_UTI", "diag_princ")
num <- c("idade_final", "dias_perm", "uti_dias", "uci_dias", "diar_acom",
         "qt_diarias", "n_diag_sec", "morte", "mesmo_municipio", "mesma_uf",
         "ano")
te_cols <- c("cnes", "proc_rea", "proc_solic", "MUNIC_MOV", "MUNIC_RES",
             "CNPJ_MANT", "k_pd", "k_pu", "k_up")

for (f in facs) {
  datos[, (f) := factor(ifelse(is.na(get(f)) | get(f) == "", "NA",
                               as.character(get(f))))]
}
facs <- facs[sapply(datos[, ..facs], function(x) uniqueN(x) > 1)]

# Partición 80/20 estratificada por año de competencia.
idx_test <- integer(0)
for (a in unique(datos$ano_comp)) {
  ids <- which(datos$ano_comp == a)
  idx_test <- c(idx_test, sample(ids, round(0.2 * length(ids))))
}
idx_train <- setdiff(seq_len(nrow(datos)), idx_test)

# Target encoding con suavizado. En entrenamiento se calcula fuera de pliegue
# para no filtrar el costo de cada fila a su propia predicción; en prueba se
# usa la media del entrenamiento completo.
suavizar <- function(d, idx, col, k = 25) {
  prior <- mean(d$y[idx])
  agg <- d[idx, .(s = sum(y), n = .N), by = col]
  agg[, te := (s + prior * k) / (n + k)]
  list(prior = prior, agg = agg)
}

agregar_te <- function(d, idx_train, cols, k = 25, pliegues = 5) {
  set.seed(11)
  fold <- sample(rep(1:pliegues, length.out = length(idx_train)))
  for (col in cols) {
    prior <- mean(d$y[idx_train])
    v <- rep(NA_real_, nrow(d))
    for (f in 1:pliegues) {
      tr <- idx_train[fold != f]
      va <- idx_train[fold == f]
      agg <- d[tr, .(s = sum(y), n = .N), by = col]
      agg[, te := (s + prior * k) / (n + k)]
      v[va] <- agg$te[match(as.character(d[[col]][va]),
                            as.character(agg[[col]]))]
    }
    agg <- d[idx_train, .(s = sum(y), n = .N), by = col]
    agg[, te := (s + prior * k) / (n + k)]
    v[-idx_train] <- agg$te[match(as.character(d[[col]][-idx_train]),
                                  as.character(agg[[col]]))]
    v[is.na(v)] <- prior
    d[, paste0(col, "_te") := v]
  }
  d
}

datos <- agregar_te(datos, idx_train, te_cols, k = 25)
datos[, cnes_freq := .N, by = cnes]
datos[, proc_freq := .N, by = proc_rea]
num <- c(num, paste0(te_cols, "_te"), "cnes_freq", "proc_freq")

X <- model.matrix(~ . - 1, data = datos[, c(facs, num), with = FALSE],
                  na.action = na.pass)
X[!is.finite(X)] <- NA
colnames(X) <- make.names(colnames(X))
cat("Matriz:", nrow(X), "filas x", ncol(X), "columnas\n")

X_train <- X[idx_train, , drop = FALSE]
X_test <- X[idx_test, , drop = FALSE]
y_train <- datos$y[idx_train]
y_test <- datos$y[idx_test]

# ---------------------------------------------------------------------------
# XGBoost
# ---------------------------------------------------------------------------
params <- list(
  objective = "reg:absoluteerror", eval_metric = "mae",
  eta = 0.02, max_depth = 10, min_child_weight = 5,
  subsample = 0.8, colsample_bytree = 0.7, nthread = 8
)

dtrain <- xgb.DMatrix(X_train, label = y_train)
dtest <- xgb.DMatrix(X_test, label = y_test)

cat("Validación cruzada de XGBoost...\n")
cv <- xgb.cv(params, dtrain, nrounds = 1800, nfold = 3,
             early_stopping_rounds = 50, verbose = 0)
mejor_iter <- cv$early_stop$best_iteration
cat("Iteraciones:", mejor_iter, "\n")

modelo_xgb <- xgb.train(params, dtrain, nrounds = mejor_iter, verbose = 0)
pred_xgb <- predict(modelo_xgb, dtest)

metricas <- data.table(
  modelo = c("XGBoost", "Mediana del entrenamiento"),
  wape = c(wape(y_test, pred_xgb), wape(y_test, rep(median(y_train), length(y_test)))),
  mae = c(mae(y_test, pred_xgb), mae(y_test, rep(median(y_train), length(y_test)))),
  r2 = c(r2(y_test, pred_xgb), r2(y_test, rep(median(y_train), length(y_test)))),
  n_test = length(y_test)
)
print(metricas)

# ---------------------------------------------------------------------------
# Random Forest
# ---------------------------------------------------------------------------
cat("Entrenando Random Forest...\n")
rf <- ranger(x = X_train, y = y_train, num.trees = 300,
             mtry = max(1, floor(ncol(X_train) / 3)),
             min.node.size = 20, sample.fraction = 0.8,
             num.threads = 8, seed = 2026, write.forest = TRUE)
pred_rf <- predict(rf, data = X_test)$predictions

metricas <- rbind(metricas[1], data.table(
  modelo = "Random Forest",
  wape = wape(y_test, pred_rf), mae = mae(y_test, pred_rf),
  r2 = r2(y_test, pred_rf), n_test = length(y_test)
), metricas[2])
print(metricas)

# ---------------------------------------------------------------------------
# Selección del modelo final y artefactos
# ---------------------------------------------------------------------------
final <- metricas[which.min(wape)]
cat("Modelo final:", final$modelo, " WAPE:", round(final$wape, 2), "%\n")

pred_final <- if (final$modelo == "XGBoost") pred_xgb else pred_rf
guardar_tabla(metricas, "metricas_modelos.csv")

importancia <- xgb.importance(model = modelo_xgb)
guardar_tabla(importancia, "importancia_xgb.csv")

prueba <- datos[idx_test, .(N_AIH, uf, ano, mes, dias_perm, uti_dias, proc_rea,
                            y = val_tot)]
prueba[, `:=`(pred_xgb = pred_xgb, pred_rf = pred_rf, pred_final = pred_final)]
guardar_tabla(prueba, "predicciones_test.csv")

saveRDS(list(columnas = colnames(X), facs = facs, num = num,
             metricas = metricas, final = final$modelo,
             mejor_iter = mejor_iter, params = params,
             y_test = y_test, pred_final = pred_final,
             idx_test = idx_test), ruta_datos("procesado", "artefactos.rds"))
saveRDS(X_test, ruta_datos("procesado", "X_test.rds"))
saveRDS(prueba, ruta_datos("procesado", "prueba.rds"))
xgb.save(modelo_xgb, ruta_datos("procesado", "modelo_xgb.ubj"))

# WAPE por año y por tramo de costo, para el informe.
prueba[, error := abs(y - pred_final)]
por_ano <- prueba[, .(n = .N, wape = 100 * sum(error) / sum(y)), by = ano]
guardar_tabla(por_ano, "wape_por_ano.csv")
prueba[, tramo := cut(y, quantile(y, 0:5/5), include.lowest = TRUE,
                       labels = c("Q1 (más barato)", "Q2", "Q3", "Q4", "Q5 (más caro)"))]
por_tramo <- prueba[, .(n = .N, wape = 100 * sum(error) / sum(y)), by = tramo]
guardar_tabla(por_tramo, "wape_por_tramo.csv")

message("Modelos listos.")
