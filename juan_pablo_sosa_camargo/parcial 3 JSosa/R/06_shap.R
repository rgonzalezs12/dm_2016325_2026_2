# =============================================================================
# 06_shap.R — Interpretación del modelo final con valores SHAP (TreeSHAP)
# -----------------------------------------------------------------------------
# Se calculan SHAP exactos (predcontrib de XGBoost) sobre una muestra de 5.000
# internaciones del conjunto de prueba. Los SHAP están en la escala del modelo
# (log-reales si el modelo final es XGBoost log; reales si es pérdida absoluta).
# =============================================================================

source("R/00_utils.R")
suppressPackageStartupMessages({ library(xgboost); library(shapviz); library(ggplot2)
  library(patchwork); library(scales) })
set.seed(2026)
dir.create("output/figuras", recursive = TRUE, showWarnings = FALSE)
fig <- function(p, nombre, w = 8, h = 5)
  ggsave(file.path("output/figuras", paste0(nombre, ".png")), p, width = w,
         height = h, dpi = 150, bg = "white")
theme_set(theme_minimal(base_size = 11) +
            theme(panel.grid.minor = element_blank(), plot.title.position = "plot",
                  plot.title = element_text(face = "bold")))
AZUL <- "#257de0"

d    <- readRDS("data/dengue_modelo.rds")
meta <- readRDS("output/modelos/modelo_final_meta.rds")
m    <- xgb.load("output/modelos/modelo_final.ubj")
ts   <- d[particion == "test"]
i    <- sample(nrow(ts), min(5000, nrow(ts)))
ts_s <- ts[i]
X    <- aplicar_codif(ts_s, meta$vars, meta$codif)
Xdf  <- aplicar_codif_df(ts_s, meta$vars, meta$codif)

sv <- shapviz(m, X_pred = X, X = Xdf)
escala <- if (meta$tipo == "xgboost_log") "log(R$)" else "R$"

# Importancia global y beeswarm --------------------------------------------------
fig(sv_importance(sv, kind = "bar", max_display = 15, fill = AZUL) +
      labs(title = "Importancia global (media |SHAP|)", x = paste("media |SHAP|,", escala)),
    "shap_importancia")
fig(sv_importance(sv, kind = "beeswarm", max_display = 15) +
      labs(title = "Beeswarm SHAP: efecto de cada variable por internación",
           x = paste("SHAP,", escala)), "shap_beeswarm", h = 6)

imp <- sort(colMeans(abs(get_shap_values(sv))), decreasing = TRUE)
fwrite(data.table(variable = names(imp), media_abs_shap = imp,
                  pct = 100 * imp / sum(imp)), "output/tablas/shap_importancia.csv")

# Dependencia de las variables más relevantes ------------------------------------
top <- names(imp)[1:5]
for (v in top) {
  p <- sv_dependence(sv, v = v, color_var = "auto", alpha = .4, size = 1) +
    labs(title = paste("Dependencia SHAP:", v), y = paste("SHAP,", escala))
  if (is.factor(Xdf[[v]])) p <- p + theme(axis.text.x = element_text(angle = 45, hjust = 1))
  fig(p, paste0("shap_dep_", v), w = 7, h = 4.5)
}
if (!"dias_perm" %in% top) fig(sv_dependence(sv, "dias_perm", alpha = .4, size = 1) +
                                 labs(title = "Dependencia SHAP: dias_perm"), "shap_dep_dias_perm", 7, 4.5)

# Explicaciones individuales: costo alto y costo bajo -------------------------------
alto <- which.max(ts_s$VAL_TOT * (ts_s$VAL_TOT < quantile(ts_s$VAL_TOT, .995)))
bajo <- which.min(ts_s$VAL_TOT)
pred_ind <- predict(m, X[c(alto, bajo), , drop = FALSE])
if (meta$tipo == "xgboost_log") pred_ind <- exp(pred_ind)
individuales <- data.table(caso = c("Costo alto", "Costo bajo"),
                           N_AIH = ts_s$N_AIH[c(alto, bajo)],
                           VAL_TOT = ts_s$VAL_TOT[c(alto, bajo)],
                           prediccion = pred_ind,
                           dias_perm = ts_s$dias_perm[c(alto, bajo)],
                           dias_uci = ts_s$dias_uci[c(alto, bajo)],
                           proc_solic = ts_s$proc_solic[c(alto, bajo)],
                           edad = round(ts_s$edad[c(alto, bajo)], 1),
                           uf = ts_s$uf_hosp[c(alto, bajo)])
fwrite(individuales, "output/tablas/shap_individuales.csv")
fig(sv_waterfall(sv, row_id = alto, max_display = 12) +
      labs(title = sprintf("Internación de costo alto: real R$ %.0f, predicho R$ %.0f",
                           individuales$VAL_TOT[1], individuales$prediccion[1])),
    "shap_waterfall_alto", h = 5.5)
fig(sv_waterfall(sv, row_id = bajo, max_display = 12) +
      labs(title = sprintf("Internación de costo bajo: real R$ %.0f, predicho R$ %.0f",
                           individuales$VAL_TOT[2], individuales$prediccion[2])),
    "shap_waterfall_bajo", h = 5.5)
saveRDS(list(imp = imp, base = sv$baseline, individuales = individuales, top = top),
        "output/modelos/shap_resumen.rds")
cat("SHAP listo.\n")
