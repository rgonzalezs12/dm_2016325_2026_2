# ==============================================================================
# FASE 7: Interpretación con SHAP (shapviz) del modelo campeón XGBoost
# Autor: María Camila Herrera Cortés
# Entradas : outputs/modelos/modelo_campeon_xgb.ubj
#            outputs/modelos/metadatos_campeon.rds   (alpha, fml_xgb, predictores, pred_test)
#            outputs/modelos/test_df.parquet
# Salidas  : outputs/figures/07_*.png  y  outputs/shap/*.csv
#
# IMPORTANTE: el modelo predice log(VAL_TOT), así que los valores SHAP están en
# escala logarítmica: exp(SHAP) es un factor multiplicativo sobre el costo.
# ==============================================================================

library(xgboost)
library(shapviz)
library(arrow)
library(dplyr)
library(ggplot2)
library(readr)
library(tibble)

set.seed(2026)
dir.create("outputs/shap", recursive = TRUE, showWarnings = FALSE)
dir.create("outputs/figures", recursive = TRUE, showWarnings = FALSE)

# ------------------------------------------------------------------------------
# 1. Cargar modelo, metadatos y test
# ------------------------------------------------------------------------------
meta <- readRDS("outputs/modelos/metadatos_campeon.rds")
stopifnot(all(c("alpha", "fml_xgb", "predictores", "pred_test") %in% names(meta)))

bst  <- xgb.load("outputs/modelos/modelo_campeon_xgb.ubj")
test <- as.data.frame(read_parquet("outputs/modelos/test_df.parquet"))
stopifnot("VAL_TOT" %in% names(test), nrow(test) == length(meta$pred_test))

# ------------------------------------------------------------------------------
# 2. Reconstruir la matriz de diseño EXACTA del entrenamiento (sparse.model.matrix)
# ------------------------------------------------------------------------------
library(Matrix)
X_sparse <- sparse.model.matrix(meta$fml_xgb, data = test)
X <- as.matrix(X_sparse)

# Verificación: las predicciones reconstruidas deben coincidir al decimal
pred_log <- predict(bst, X_sparse)
pred_rec <- meta$alpha * exp(pred_log)
dif_rel  <- max(abs(pred_rec - meta$pred_test) / pmax(meta$pred_test, 1))
cat(sprintf("Máx. diferencia relativa vs. pred_test guardado: %.2e\n", dif_rel))
stopifnot(dif_rel < 1e-4)

# ------------------------------------------------------------------------------
# 3. Valores SHAP (TreeSHAP exacto desde X_sparse) y verificación de aditividad
# ------------------------------------------------------------------------------
contrib <- predict(bst, X_sparse, predcontrib = TRUE)
p <- ncol(X_sparse)
stopifnot(ncol(contrib) == p + 1L)

S_raw <- contrib[, seq_len(p), drop = FALSE]
colnames(S_raw) <- colnames(X_sparse)
base_val <- contrib[, p + 1L]

adit <- max(abs(rowSums(S_raw) + base_val - pred_log))
cat(sprintf("Aditividad SHAP (máx. error): %.2e\n", adit))
stopifnot(adit < 1e-4)

sv_raw <- shapviz(S_raw, X = as.data.frame(X), baseline = mean(base_val))

# ------------------------------------------------------------------------------
# 4. Colapsar variables dummy (UF, procedimiento, etc.) en su variable original
#    para que la importancia sea por variable y no por categoría
# ------------------------------------------------------------------------------
preds <- meta$predictores
es_cat <- vapply(preds, function(v) {
  v %in% names(test) && (is.factor(test[[v]]) || is.character(test[[v]]) || is.logical(test[[v]]))
}, logical(1))
cat_vars <- preds[es_cat]

grupo_de <- function(col) {
  m <- cat_vars[startsWith(col, cat_vars)]
  if (length(m) > 0) m[which.max(nchar(m))] else col
}
grupos <- vapply(colnames(X), grupo_de, character(1))
S_new <- sapply(unique(grupos), function(g) rowSums(S_raw[, grupos == g, drop = FALSE]))

X_disp <- as.data.frame(lapply(setNames(nm = colnames(S_new)), function(g) {
  if (g %in% cat_vars) test[[g]] else X[, g]
}), check.names = FALSE)

sv <- shapviz(S_new, X = X_disp, baseline = get_baseline(sv_raw))

# ------------------------------------------------------------------------------
# 5. Importancia global (tabla + gráfico de barras + beeswarm)
# ------------------------------------------------------------------------------
imp <- tibble(variable = colnames(S_new),
              shap_abs_media = colMeans(abs(S_new))) %>%
  arrange(desc(shap_abs_media)) %>%
  mutate(pct_importancia = round(100 * shap_abs_media / sum(shap_abs_media), 2),
         factor_multiplicativo_tipico = round(exp(shap_abs_media), 3))
write_csv(imp, "outputs/shap/importancia_global.csv")
print(head(imp, 15))

g_bar <- sv_importance(sv, kind = "bar", max_display = 15) +
  labs(title = "Importancia global (|SHAP| medio, escala log del costo)",
       x = "Media de |SHAP|")
ggsave("outputs/figures/07_shap_importancia_global.png", g_bar, width = 8, height = 6, dpi = 200)

sv_muestra <- sv[sample(nrow(sv), min(5000, nrow(sv))), ]
g_bee <- sv_importance(sv_muestra, kind = "beeswarm", max_display = 15) +
  labs(title = "Beeswarm SHAP (muestra de 5.000 internaciones de test)")
ggsave("outputs/figures/07_shap_beeswarm.png", g_bee, width = 9, height = 6.5, dpi = 200)

# ------------------------------------------------------------------------------
# 6. Dependencia: las 4 variables numéricas más importantes
# ------------------------------------------------------------------------------
num_vars <- setdiff(imp$variable, cat_vars)
for (v in head(num_vars, 4)) {
  g_dep <- sv_dependence(sv, v = v, color_var = "auto", alpha = 0.4) +
    labs(title = paste("Dependencia SHAP:", v))
  ggsave(sprintf("outputs/figures/07_shap_dependencia_%s.png", v), g_dep,
         width = 7.5, height = 5, dpi = 200)
}

# ------------------------------------------------------------------------------
# 7. Explicación individual: una internación de costo alto y una de costo bajo
#    (cercanas al percentil 99 y al percentil 10, para evitar atípicos extremos)
# ------------------------------------------------------------------------------
y <- test$VAL_TOT
i_alto <- which.min(abs(y - quantile(y, 0.99)))
i_bajo <- which.min(abs(y - quantile(y, 0.10)))

casos <- tibble(caso = c("alto (~p99)", "bajo (~p10)"),
                fila_test = c(i_alto, i_bajo),
                costo_real = y[c(i_alto, i_bajo)],
                costo_predicho = meta$pred_test[c(i_alto, i_bajo)])
write_csv(casos, "outputs/shap/casos_individuales.csv")
print(casos)

for (k in seq_len(nrow(casos))) {
  g_w <- sv_waterfall(sv, row_id = casos$fila_test[k], max_display = 12) +
    labs(title = sprintf("Internación de costo %s: real R$ %.0f | predicho R$ %.0f",
                         casos$caso[k], casos$costo_real[k], casos$costo_predicho[k]))
  ggsave(sprintf("outputs/figures/07_shap_waterfall_%s.png",
                 if (k == 1) "alto" else "bajo"), g_w, width = 9, height = 5.5, dpi = 200)
}

cat("\nFase 7 finalizada. Figuras en outputs/figures/07_*.png, tablas en outputs/shap/\n")

