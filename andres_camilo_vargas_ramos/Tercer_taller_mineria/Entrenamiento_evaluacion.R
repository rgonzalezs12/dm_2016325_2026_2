library(dplyr)
library(ggplot2)
library(scales)
library(ranger)
library(xgboost)
library(Matrix)

set.seed(2025)
df <- readRDS("datos_procesados/sih_A08_A09_limpio.rds")

df_mod <- df %>%
  select(-FECHA_INGRESO, -MUNIC_RES, -MUNIC_MOV) %>%
  filter(VAL_TOT > 0) %>%
  mutate(across(where(is.character), as.factor))


# Train (80%) / Test (20%)
idx_train <- sample(seq_len(nrow(df_mod)), size = 0.80 * nrow(df_mod))
train <- df_mod[idx_train, ]
test  <- df_mod[-idx_train, ]
# numero de registros para el entrenamiento
nrow(train)
# numero de regitstros para el test
nrow(test)

# funciom para la evaluacion
evaluar_modelo <- function(real, pred, nombre_modelo) {
  pred <- pmax(pred, 0) 
  rmse  <- sqrt(mean((real - pred)^2))
  mae   <- mean(abs(real - pred))
  r2    <- 1 - sum((real - pred)^2) / sum((real - mean(real))^2)
  rmsle <- sqrt(mean((log1p(real) - log1p(pred))^2))
  
  data.frame(
    Modelo = nombre_modelo,
    RMSE   = round(rmse, 2),
    MAE    = round(mae, 2),
    R2     = round(r2, 4),
    RMSLE  = round(rmsle, 4)
  )
}

########## Modelo 1, regresion lineal multiple

mod_lm <- lm(VAL_TOT ~ ., data = train)
pred_lm <- predict(mod_lm, newdata = test)
res_lm  <- evaluar_modelo(test$VAL_TOT, pred_lm, "1. Regresión Lineal (OLS)")

######### Modelo 2 GLM con familia gamma

mod_glm <- glm(VAL_TOT ~ ., data = train, family = Gamma(link = "identity"))

pred_glm <- predict(mod_glm, newdata = test, type = "response")
res_glm  <- evaluar_modelo(test$VAL_TOT, pred_glm, "2. GLM Gamma (identity)")

######### Modelo 3 RANDOM FOREST (RANGER)

mod_rf <- ranger(
  VAL_TOT ~ .,
  data = train,
  num.trees = 150,
  min.node.size = 20,
  importance = "impurity",
  num.threads = parallel::detectCores() - 1,
  seed = 2025
)
pred_rf <- predict(mod_rf, data = test)$predictions
res_rf  <- evaluar_modelo(test$VAL_TOT, pred_rf, "3. Random Forest")


########### MODELO 4: XGBOOST (GRADIENT BOOSTING)

X_all <- sparse.model.matrix(VAL_TOT ~ . - 1, data = df_mod)
dtrain <- xgb.DMatrix(data = X_all[idx_train, ], label = train$VAL_TOT)
dtest  <- xgb.DMatrix(data = X_all[-idx_train, ], label = test$VAL_TOT)

params_xgb <- list(
  objective = "reg:squarederror",
  eta = 0.08,
  max_depth = 7,
  subsample = 0.8,
  colsample_bytree = 0.8
)

mod_xgb <- xgb.train(
  params = params_xgb,
  data = dtrain,
  nrounds = 250,
  verbose = 0
)
pred_xgb <- predict(mod_xgb, newdata = dtest)
res_xgb  <- evaluar_modelo(test$VAL_TOT, pred_xgb, "4. XGBoost")


# Comparacion de modelos 
tabla_comparacion <- bind_rows(res_lm, res_glm, res_rf, res_xgb) %>%
  arrange(RMSE)
tabla_comparacion



### Calcular WAPE


calcular_wape <- function(real, pred) {
  pred <- pmax(pred, 0) # Evitar predicciones negativas
  wape <- 100 * sum(abs(real - pred)) / sum(real)
  return(round(wape, 2))
}


resultados_wape <- data.frame(
  Modelo = c(
    "4. XGBoost",
    "3. Random Forest",
    "2. GLM Gamma (identity)",
    "1. Regresión Lineal (OLS)"
  ),
  MAE_R = c(
    round(mean(abs(test$VAL_TOT - pmax(pred_xgb, 0))), 2),
    round(mean(abs(test$VAL_TOT - pmax(pred_rf, 0))), 2),
    round(mean(abs(test$VAL_TOT - pmax(pred_glm, 0))), 2),
    round(mean(abs(test$VAL_TOT - pmax(pred_lm, 0))), 2)
  ),
  WAPE_Pct = c(
    calcular_wape(test$VAL_TOT, pred_xgb),
    calcular_wape(test$VAL_TOT, pred_rf),
    calcular_wape(test$VAL_TOT, pred_glm),
    calcular_wape(test$VAL_TOT, pred_lm)
  )
) %>%
  mutate(Cumple_Meta = ifelse(WAPE_Pct < 15, "SÍ (< 15%)", "NO (>= 15%)")) %>%
  arrange(WAPE_Pct)

cat("Costo promedio real en Test: R$", round(mean(test$VAL_TOT), 2), "\n\n")
print(resultados_wape, row.names = FALSE)

write.csv(resultados_wape, "tablas_resultados/evaluacion_wape_modelos.csv", row.names = FALSE)
