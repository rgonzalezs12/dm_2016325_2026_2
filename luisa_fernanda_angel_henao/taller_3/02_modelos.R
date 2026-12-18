library(data.table)
library(xgboost)

int <- readRDS("data/processed/internaciones.rds")
gc()

# Objetivo
int[, y := VAL_TOTAL]

# Variables derivadas
int[, mes_ingreso := month(fecha_ingreso)]
int[is.na(edad_anos), edad_anos := median(edad_anos, na.rm = TRUE)]

# Estado (2 primeros dígitos del código IBGE) en vez de municipio:
# reduce de miles de categorías a 27 y evita el error de memoria
int[, estado := substr(UF_ZI, 1, 2)]

vars <- c("edad_anos", "SEXO", "RACA_COR", "estado", "ESPEC", "CAR_INT",
          "NAT_JUR", "GESTAO", "DIAG_PRINC", "DIAS_PERM", "mes_ingreso")

idx_tr <- which(int$ANO_CMPT == "2024")
idx_te <- which(int$ANO_CMPT == "2025")

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

# Baseline: mediana por especialidad y carácter
train <- int[idx_tr]
test  <- int[idx_te]
base  <- train[, .(pred = median(y)), by = .(ESPEC, CAR_INT)]
test_b <- merge(test, base, by = c("ESPEC", "CAR_INT"), all.x = TRUE)
test_b[is.na(pred), pred := median(train$y)]
cat("WAPE baseline:", round(wape(test_b$y, test_b$pred), 2), "%\n\n")
rm(train, test, base, test_b); gc()

# Matriz numérica única
x_all <- as.data.frame(int[, ..vars])
x_all[] <- lapply(x_all, function(col) if (is.character(col)) as.factor(col) else col)
X_all <- model.matrix(~ . - 1, data = x_all)
rm(x_all); gc()
cat("Columnas de la matriz:", ncol(X_all), "\n")

X_tr <- X_all[idx_tr, ]
X_te <- X_all[idx_te, ]
y_tr <- int$y[idx_tr]
y_te <- int$y[idx_te]
rm(X_all); gc()

# Validación interna dentro de 2024
set.seed(123)
idx_val <- sample(seq_along(y_tr), size = floor(0.2 * length(y_tr)))
yv <- y_tr[idx_val]

dfit <- xgb.DMatrix(X_tr[-idx_val, ], label = y_tr[-idx_val])
dval <- xgb.DMatrix(X_tr[idx_val, ], label = yv)
dte  <- xgb.DMatrix(X_te, label = y_te)

# Modelo A: error absoluto (más cercano al WAPE)
fit_mae <- xgb.train(
  params = list(objective = "reg:absoluteerror", eta = 0.05,
                max_depth = 6, subsample = 0.8),
  data = dfit, nrounds = 1000,
  evals = list(val = dval), early_stopping_rounds = 50,
  verbose = 0)

# Modelo B: log(costo)
dfit_log <- xgb.DMatrix(X_tr[-idx_val, ], label = log1p(y_tr[-idx_val]))
dval_log <- xgb.DMatrix(X_tr[idx_val, ], label = log1p(yv))
fit_log <- xgb.train(
  params = list(objective = "reg:squarederror", eta = 0.05,
                max_depth = 6, subsample = 0.8),
  data = dfit_log, nrounds = 1000,
  evals = list(val = dval_log), early_stopping_rounds = 50,
  verbose = 0)
rm(dfit_log, dval_log); gc()

# Elegir modelo con VALIDACIÓN de 2024
pv_mae <- predict(fit_mae, dval)
pv_log <- expm1(predict(fit_log, dval))
cat("WAPE validación (MAE):", round(wape(yv, pv_mae), 2), "%\n")
cat("WAPE validación (log):", round(wape(yv, pv_log), 2), "%\n")

mejor <- if (wape(yv, pv_mae) <= wape(yv, pv_log)) "mae" else "log"
cat("Modelo elegido:", mejor, "\n\n")

# Evaluación final sobre 2025 (una sola vez)
pred_te <- if (mejor == "mae") predict(fit_mae, dte) else expm1(predict(fit_log, dte))
wape_final <- wape(y_te, pred_te)
cat("WAPE test 2025:", round(wape_final, 2), "%\n")
cat("Cumple meta (< 15 %):", wape_final < 15, "\n\n")

# Diagnóstico: ¿dónde está el error?
err   <- abs(y_te - pred_te)
corte <- quantile(y_te, 0.99)
cat("Aporte del 1 % más caro al error:",
    round(100 * sum(err[y_te >= corte]) / sum(err), 1), "%\n")
cat("WAPE sin el 1 % más caro:",
    round(100 * sum(err[y_te < corte]) / sum(y_te[y_te < corte]), 2), "%\n")

dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)
saveRDS(if (mejor == "mae") fit_mae else fit_log, "data/processed/modelo_xgb.rds")