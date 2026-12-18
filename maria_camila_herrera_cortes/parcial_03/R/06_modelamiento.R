# ==============================================================================
# FASE 6: Modelamiento Predictivo sin Proxies Monetarios (Meta: WAPE < 15%)
# Autor: María Camila Herrera Cortés
# Modelos: (1) Regresión Log-Lineal Base, (2) Random Forest, (3) XGBoost
# Partición: Temporal estricta (Train: 2024-01..2025-06 | Val: 2025-07..09 | Test: 2025-10..12)
# ==============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(forcats)
library(readr)
library(tibble)
library(splines)

paquetes_mod <- c("ranger", "xgboost", "Matrix")
instalar <- paquetes_mod[!paquetes_mod %in% installed.packages()[, "Package"]]
if (length(instalar) > 0) install.packages(instalar)

library(ranger)
library(xgboost)
library(Matrix)

dir.create("outputs/modelos", recursive = TRUE, showWarnings = FALSE)
dir.create("outputs/figures", recursive = TRUE, showWarnings = FALSE)

df <- read_parquet("data/processed/sih_j44_features.parquet")

# ------------------------------------------------------------------------------
# 1. Métricas oficiales de evaluación
# ------------------------------------------------------------------------------
calc_wape <- function(y_real, y_pred) {
  100 * sum(abs(y_real - y_pred), na.rm = TRUE) / sum(y_real, na.rm = TRUE)
}
calc_mae <- function(y_real, y_pred) mean(abs(y_real - y_pred), na.rm = TRUE)
calc_rmse <- function(y_real, y_pred) sqrt(mean((y_real - y_pred)^2, na.rm = TRUE))
calc_r2 <- function(y_real, y_pred) {
  1 - sum((y_real - y_pred)^2, na.rm = TRUE) / sum((y_real - mean(y_real, na.rm = TRUE))^2, na.rm = TRUE)
}

evaluar_modelo <- function(nombre, y_real, y_pred) {
  tibble(
    modelo = nombre,
    WAPE_pct = round(calc_wape(y_real, y_pred), 3),
    MAE_reales = round(calc_mae(y_real, y_pred), 2),
    RMSE_reales = round(calc_rmse(y_real, y_pred), 2),
    R2 = round(calc_r2(y_real, y_pred), 4),
    cumple_meta_15pct = ifelse(calc_wape(y_real, y_pred) < 15, "SÍ (< 15%)", "NO (>= 15%)")
  )
}

# ------------------------------------------------------------------------------
# 2. Partición Temporal Única (Train / Validation / Test) sin fuga de datos
# ------------------------------------------------------------------------------
df <- df %>%
  mutate(periodo_num = ANIO_ARCHIVO * 100L + MES_ARCHIVO)

idx_train <- df$periodo_num <= 202506L
idx_val   <- df$periodo_num >= 202507L & df$periodo_num <= 202509L
idx_test  <- df$periodo_num >= 202510L

cat(sprintf("Partición temporal -> Train: %d (%.1f%%) | Val: %d (%.1f%%) | Test: %d (%.1f%%)\n",
            sum(idx_train), 100 * mean(idx_train),
            sum(idx_val),   100 * mean(idx_val),
            sum(idx_test),  100 * mean(idx_test)))

# ------------------------------------------------------------------------------
# 3. Preprocesamiento ajustado SOLO en Train y proyectado a Val y Test
#    (Sin VAL_*, US_TOT, MORTE, COBRANCA_COD ni identificadores)
# ------------------------------------------------------------------------------
# Calcular medianas de imputación y top niveles de PROC_SOLIC exclusivamente en Train
med_camas_tot <- median(df$cnes_camas_tot[idx_train], na.rm = TRUE)
med_camas_uci <- median(df$cnes_camas_uci[idx_train], na.rm = TRUE)
med_pob_hosp  <- median(df$pob_mun_hosp[idx_train], na.rm = TRUE)
med_pob_res   <- median(df$pob_mun_res[idx_train], na.rm = TRUE)

top_procs <- df$PROC_SOLIC[idx_train] %>%
  table() %>%
  sort(decreasing = TRUE) %>%
  head(25) %>%
  names()

preparar_features <- function(datos) {
  datos %>%
    transmute(
      VAL_TOT = VAL_TOT,
      log_val_tot = log(VAL_TOT),
      
      # Clínicas y demográficas del paciente
      edad_anios = edad_anios,
      sexo = factor(sexo),
      raca_cor = factor(raca_cor),
      subtipo_j44 = factor(subtipo_j44),
      n_diag_sec = n_diag_sec,
      cap_diagsec1 = factor(cap_diagsec1),
      
      # Complejidad clínica e intensidad de atención (sin valores monetarios)
      DIAS_PERM = DIAS_PERM,
      log_dias_perm = log1p(pmax(DIAS_PERM, 0)),
      UTI_MES_TO = UTI_MES_TO,
      uso_uci_marca = factor(uso_uci_marca),
      ratio_uci_estancia = ifelse(DIAS_PERM > 0, pmin(UTI_MES_TO / DIAS_PERM, 1), 0),
      car_int = factor(car_int),
      espec_cama = factor(espec_cama),
      proc_solic_grp = factor(ifelse(PROC_SOLIC %in% top_procs, PROC_SOLIC, "OTROS_PROC")),
      
      # Hospital y entorno geográfico (CNES + IBGE)
      region = factor(region),
      UF_ARCHIVO = factor(UF_ARCHIVO),
      mes_inter = mes_inter,
      dia_semana_inter = factor(dia_semana_inter),
      ingreso_fin_semana = factor(ingreso_fin_semana),
      fuera_municipio_res = factor(fuera_municipio_res),
      nat_jur_grupo = factor(nat_jur_grupo),
      gestao_desc = factor(gestao_desc),
      complex_desc = factor(complex_desc),
      financ_desc = factor(financ_desc),
      cnes_camas_tot = coalesce(cnes_camas_tot, med_camas_tot),
      cnes_camas_uci = coalesce(cnes_camas_uci, med_camas_uci),
      cnes_tiene_uci = factor(coalesce(cnes_tiene_uci, "No informado")),
      log_pob_mun_hosp = log1p(coalesce(pob_mun_hosp, med_pob_hosp)),
      log_pob_mun_res  = log1p(coalesce(pob_mun_res, med_pob_res)),
      tamano_ciudad_hosp = factor(coalesce(tamano_ciudad_hosp, "No informado"))
    )
}

df_model <- preparar_features(df)
train_df <- df_model[idx_train, ]
val_df   <- df_model[idx_val, ]
test_df  <- df_model[idx_test, ]

# Guardamos particiones limpias para Fase 7 (SHAP)
write_parquet(train_df, "outputs/modelos/train_df.parquet")
write_parquet(val_df,   "outputs/modelos/val_df.parquet")
write_parquet(test_df,  "outputs/modelos/test_df.parquet")

predictores <- setdiff(names(train_df), c("VAL_TOT", "log_val_tot"))
cat("Total predictores limpios (sin proxies monetarios):", length(predictores), "\n\n")

# Función auxiliar: calibra factor multiplicativo en Validation para minimizar WAPE
calibrar_escala_wape <- function(y_val_real, log_pred_val) {
  base_pred <- exp(log_pred_val)
  opt <- optimize(
    f = function(alpha) calc_wape(y_val_real, alpha * base_pred),
    interval = c(0.7, 1.5)
  )
  opt$minimum
}

# ------------------------------------------------------------------------------
# 4. MODELO 1: Base Interpretable (Regresión Log-Lineal con Splines)
# ------------------------------------------------------------------------------
cat("Entrenando Modelo 1: Regresión Log-Lineal con Splines...\n")
fml_lm <- log_val_tot ~ ns(log_dias_perm, df = 5) + UTI_MES_TO * uso_uci_marca +
  ratio_uci_estancia + ns(edad_anios, df = 4) + sexo + raca_cor +
  subtipo_j44 + n_diag_sec + cap_diagsec1 + car_int + espec_cama +
  proc_solic_grp + UF_ARCHIVO + mes_inter + ingreso_fin_semana +
  fuera_municipio_res + nat_jur_grupo + gestao_desc + complex_desc +
  financ_desc + log1p(cnes_camas_tot) + log1p(cnes_camas_uci) +
  log_pob_mun_hosp + log_pob_mun_res

mod_lm <- lm(fml_lm, data = train_df)
alpha_lm <- calibrar_escala_wape(val_df$VAL_TOT, predict(mod_lm, newdata = val_df))
pred_test_lm <- exp(predict(mod_lm, newdata = test_df)) * alpha_lm

res_lm <- evaluar_modelo("1. Regresión Log-Lineal (Splines)", test_df$VAL_TOT, pred_test_lm)
print(res_lm)

# ------------------------------------------------------------------------------
# 5. MODELO 2: Random Forest (ranger, 250 árboles)
# ------------------------------------------------------------------------------
cat("\nEntrenando Modelo 2: Random Forest (ranger)...\n")
fml_rf <- as.formula(paste("log_val_tot ~", paste(predictores, collapse = " + ")))
mod_rf <- ranger(
  formula = fml_rf,
  data = train_df,
  num.trees = 250,
  mtry = floor(sqrt(length(predictores))) + 2,
  min.node.size = 15,
  num.threads = parallel::detectCores() - 1,
  seed = 2026
)

alpha_rf <- calibrar_escala_wape(val_df$VAL_TOT, predict(mod_rf, data = val_df)$predictions)
pred_test_rf <- exp(predict(mod_rf, data = test_df)$predictions) * alpha_rf

res_rf <- evaluar_modelo("2. Random Forest (ranger)", test_df$VAL_TOT, pred_test_rf)
print(res_rf)

# ------------------------------------------------------------------------------
# 6. MODELO 3: XGBoost con Búsqueda de Hiperparámetros y Early Stopping
# ------------------------------------------------------------------------------
cat("\nPreparando matrices dispersas para XGBoost...\n")
fml_xgb <- as.formula(paste("~", paste(predictores, collapse = " + "), "- 1"))
X_train <- sparse.model.matrix(fml_xgb, data = train_df)
X_val   <- sparse.model.matrix(fml_xgb, data = val_df)
X_test  <- sparse.model.matrix(fml_xgb, data = test_df)

dtrain <- xgb.DMatrix(data = X_train, label = train_df$log_val_tot)
dval   <- xgb.DMatrix(data = X_val,   label = val_df$log_val_tot)
dtest  <- xgb.DMatrix(data = X_test,  label = test_df$log_val_tot)

grilla_xgb <- expand.grid(
  max_depth = c(6, 8),
  eta = c(0.04, 0.08),
  min_child_weight = c(10, 30),
  subsample = 0.8,
  colsample_bytree = 0.8,
  stringsAsFactors = FALSE
)

cat("Ejecutando búsqueda de hiperparámetros XGBoost (8 combinaciones con early stopping)...\n")
mejor_wape_val <- Inf
mejor_xgb <- NULL
mejor_alpha_xgb <- 1
mejor_params <- NULL
historial_grid <- list()

for (i in seq_len(nrow(grilla_xgb))) {
  p <- grilla_xgb[i, ]
  params <- list(
    objective = "reg:squarederror",
    eval_metric = "rmse",
    max_depth = p$max_depth,
    eta = p$eta,
    min_child_weight = p$min_child_weight,
    subsample = p$subsample,
    colsample_bytree = p$colsample_bytree,
    nthread = max(1, parallel::detectCores() - 1)
  )
  
  set.seed(2026)
  fit_i <- xgb.train(
    params = params,
    data = dtrain,
    nrounds = 1500,
    watchlist = list(train = dtrain, val = dval),
    early_stopping_rounds = 40,
    verbose = 0
  )
  
  pred_val_log <- predict(fit_i, dval)
  alpha_i <- calibrar_escala_wape(val_df$VAL_TOT, pred_val_log)
  wape_val_i <- calc_wape(val_df$VAL_TOT, exp(pred_val_log) * alpha_i)
  
  historial_grid[[i]] <- tibble(
    iter_grid = i,
    max_depth = p$max_depth,
    eta = p$eta,
    min_child_weight = p$min_child_weight,
    best_ntreelimit = fit_i$best_iteration,
    wape_val_pct = round(wape_val_i, 3)
  )
  
  cat(sprintf("  [Config %d/%d] depth=%d, eta=%.2f, min_child=%d -> iter=%d | WAPE Val=%.3f%%\n",
              i, nrow(grilla_xgb), p$max_depth, p$eta, p$min_child_weight,
              fit_i$best_iteration, wape_val_i))
  
  if (wape_val_i < mejor_wape_val) {
    mejor_wape_val <- wape_val_i
    mejor_xgb <- fit_i
    mejor_alpha_xgb <- alpha_i
    mejor_params <- p
  }
}

write_csv(bind_rows(historial_grid), "outputs/modelos/01_grid_search_xgboost.csv")

# Evaluación única final en Test (2025-10 a 2025-12)
pred_test_xgb <- exp(predict(mejor_xgb, dtest)) * mejor_alpha_xgb
res_xgb <- evaluar_modelo("3. XGBoost (Tuned + Early Stopping)", test_df$VAL_TOT, pred_test_xgb)

# ------------------------------------------------------------------------------
# 7. Tabla Comparativa Final en Test y Guardado del Modelo Campeón
# ------------------------------------------------------------------------------
comparativa_test <- bind_rows(res_lm, res_rf, res_xgb) %>%
  arrange(WAPE_pct)

cat("\n================ RESULTADOS FINALES EN CONJUNTO TEST (2025-10..12) ================\n")
print(comparativa_test)
cat("===================================================================================\n")

write_csv(comparativa_test, "outputs/modelos/02_comparativa_modelos_test.csv")

# Guardar modelo campeón XGBoost y metadatos para Fase 7 (SHAP)
xgb.save(mejor_xgb, "outputs/modelos/modelo_campeon_xgb.ubj")
saveRDS(list(
  alpha = mejor_alpha_xgb,
  params = mejor_params,
  fml_xgb = fml_xgb,
  predictores = predictores,
  pred_test = pred_test_xgb
), "outputs/modelos/metadatos_campeon.rds")

# Gráfico comparativo: Predicho vs Real en Test (escala log10)
library(ggplot2)
library(scales)
df_plot_test <- tibble(
  real = test_df$VAL_TOT,
  predicho = pred_test_xgb,
  uci = test_df$uso_uci_marca
)

p_eval <- ggplot(df_plot_test, aes(x = real, y = predicho, color = uci)) +
  geom_point(alpha = 0.15, size = 0.9) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed", color = "black", linewidth = 0.9) +
  scale_x_log10(labels = dollar_format(prefix = "R$ ")) +
  scale_y_log10(labels = dollar_format(prefix = "R$ ")) +
  scale_color_manual(values = c("No" = "#2E86C1", "Sí" = "#E74C3C"), name = "¿Requirió UCI?") +
  labs(
    title = sprintf("Desempeño en Test (Oct–Dic 2025): Costo Real vs. Predicho (WAPE = %.2f%%)", res_xgb$WAPE_pct),
    subtitle = "Modelo campeón XGBoost sin variables monetarias (VAL_* / US_TOT)",
    x = "Costo real VAL_TOT (R$, escala log10)",
    y = "Costo predicho (R$, escala log10)"
  ) +
  theme_minimal(base_size = 12) +
  theme(legend.position = "bottom")
ggsave("outputs/figures/06_test_real_vs_predicho.png", p_eval, width = 8.5, height = 5.5, dpi = 300)
