# =============================================================================
# 07_shap.R
# Interpretación del modelo final (LightGBM) con valores SHAP (TreeSHAP exacto
# de LightGBM, predict(type = "contrib")) y gráficos de shapviz.
#
# Salidas en output/figuras: importancia global, beeswarm, 4 dependencias y
# 2 explicaciones individuales (costo alto y costo bajo).
# =============================================================================

source("R/00_setup.R")
source("R/funciones_modelo.R")
library(shapviz)

modelo <- lightgbm::lgb.load(file.path(DIR_OUT, "modelo_lgb_final.txt"))
meta   <- readRDS(file.path(DIR_OUT, "modelo_lgb_meta.rds"))

# Reconstruye el conjunto de prueba con la misma codificación del hospital
dt <- readRDS(file.path(DIR_PROC, "s82_variables.rds"))
dt <- merge(dt, obtener_split(dt), by = "N_AIH")
train <- dt[conjunto == "train"]
test  <- dt[conjunto == "test"]
test[, (VARS_TE) := calcular_te(train, list(test))$otros[[1]]]

# Muestra de 5.000 internaciones de prueba (suficiente para gráficos estables)
set.seed(SEMILLA)
mu <- test[sample(.N, min(.N, 5000))]
X  <- matriz_lgb(mu, meta$vars, meta$niveles)

S <- predict(modelo, X, type = "contrib")
base <- S[1, ncol(S)]
S <- S[, seq_len(ncol(X)), drop = FALSE]
colnames(S) <- etiqueta(meta$vars)

# Valores para mostrar: categóricas con su etiqueta original
X_vis <- as.data.frame(lapply(meta$vars, function(v) {
  if (v %in% names(meta$niveles)) factor(mu[[v]]) else as.numeric(mu[[v]])
}))
names(X_vis) <- etiqueta(meta$vars)

sv <- shapviz(S, X = X_vis, baseline = base)
# Si el modelo usa log(VAL_TOT), los SHAP están en escala log: la predicción
# en reales es exp(base + suma de SHAP) y cada variable MULTIPLICA el costo
# por exp(SHAP) (p. ej. SHAP = 0,5 -> x1,65).
a_reales <- if (isTRUE(meta$log_y)) exp else identity
unidad   <- if (isTRUE(meta$log_y)) "escala log del costo" else "R$"
saveRDS(list(sv = sv, N_AIH = mu$N_AIH, y = mu$VAL_TOT, pred = a_reales(rowSums(S) + base),
             log_y = isTRUE(meta$log_y)),
        file.path(DIR_OUT, "shap_objeto.rds"))

# ---- Importancia global -------------------------------------------------------------
imp <- data.table(variable = colnames(S), mean_abs_shap = colMeans(abs(S)))[order(-mean_abs_shap)]
imp[, pct := round(100 * mean_abs_shap / sum(mean_abs_shap), 1)]
fwrite(imp, file.path(DIR_OUT, "shap_importancia.csv"))

guardar_fig(sv_importance(sv, kind = "bar", max_display = 15, fill = COLOR_PRINCIPAL) +
              labs(title = paste0("Importancia global (media de |SHAP|, ", unidad, ")")),
            "shap_importancia", h = 6)
guardar_fig(sv_importance(sv, kind = "beeswarm", max_display = 15) +
              labs(title = "Beeswarm SHAP: efecto de cada variable en el costo predicho"),
            "shap_beeswarm", w = 9, h = 7)

# ---- Dependencia ------------------------------------------------------------------
top_num <- intersect(imp$variable, etiqueta(intersect(meta$vars, FEAT_NUM)))
dep_vars <- unique(c(intersect(c("Días de estancia", "Días en UCI", "Edad (años)",
                                 "Costo típico del hospital (TE)"), colnames(S)),
                     head(top_num, 4)))
dep_vars <- head(dep_vars, 4)
for (i in seq_along(dep_vars)) {
  p <- sv_dependence(sv, v = dep_vars[i], color_var = "auto", alpha = .4) +
    labs(title = paste("Dependencia SHAP:", dep_vars[i]))
  guardar_fig(p, sprintf("shap_dependencia_%d", i), w = 7, h = 5)
}
saveRDS(dep_vars, file.path(DIR_OUT, "shap_dep_vars.rds"))

# Procedimiento realizado (categórica): SHAP medio por procedimiento
proc_lab <- etiqueta("proc_rea")
if (proc_lab %in% colnames(S)) {
  dp <- data.table(proc = X_vis[[proc_lab]], shap = S[, proc_lab])[
    , .(shap_medio = mean(shap), n = .N), by = proc][n >= 20][order(-shap_medio)]
  fwrite(dp, file.path(DIR_OUT, "shap_por_procedimiento.csv"))
  p <- ggplot(rbind(head(dp, 10), tail(dp, 5)),
              aes(reorder(proc, shap_medio), shap_medio)) +
    geom_col(fill = COLOR_PRINCIPAL) + coord_flip() +
    labs(x = "Procedimiento (SIGTAP)", y = paste0("SHAP medio (", unidad, ")"),
         title = "Efecto medio del procedimiento realizado")
  guardar_fig(p, "shap_procedimiento", w = 7, h = 5)
}

# ---- Explicaciones individuales -------------------------------------------------------
pred <- a_reales(rowSums(S) + base)
i_alto <- which.min(abs(pred - quantile(pred, .99)))   # costo alto (percentil 99)
i_bajo <- which.min(abs(pred - quantile(pred, .05)))   # costo bajo (percentil 5)
casos <- data.table(caso = c("alto", "bajo"), fila = c(i_alto, i_bajo),
                    N_AIH = mu$N_AIH[c(i_alto, i_bajo)],
                    observado = mu$VAL_TOT[c(i_alto, i_bajo)],
                    predicho = pred[c(i_alto, i_bajo)])
fwrite(casos, file.path(DIR_OUT, "shap_casos.csv"))

guardar_fig(sv_waterfall(sv, row_id = i_alto, max_display = 12) +
              labs(title = "Internación de costo alto",
                   subtitle = if (isTRUE(meta$log_y)) "Escala log: exp(f(x)) = costo predicho en R$" else NULL), "shap_waterfall_alto", w = 8, h = 6)
guardar_fig(sv_waterfall(sv, row_id = i_bajo, max_display = 12) +
              labs(title = "Internación de costo bajo",
                   subtitle = if (isTRUE(meta$log_y)) "Escala log: exp(f(x)) = costo predicho en R$" else NULL), "shap_waterfall_bajo", w = 8, h = 6)

message("SHAP listo. Variables más importantes:")
print(head(imp, 10))
