# =============================================================================
# 06_shap.R | Interpretación del modelo final con valores SHAP
#
# - Muestra aleatoria de 5.000 filas del test
# - Importancia global agregada por variable original (suma de las dummies)
# - Beeswarm, dos gráficos de dependencia y dos casos individuales reales
# Con objetivo gamma (enlace log) los valores SHAP están en ESCALA LOGARÍTMICA:
# un SHAP de +0,5 multiplica el costo esperado por exp(0,5), aprox. 1,65.
# =============================================================================

source("scripts/00_config.R")
source("scripts/funciones_modelado.R")
suppressPackageStartupMessages({
  library(ggplot2)
  library(shapviz)
})

datos <- preparar_datos()
te <- datos$te

modelo <- xgb.load(file.path(DIR_PROC, "modelo_final.json"))
info <- readRDS(file.path(DIR_PROC, "modelo_final_info.rds"))
rango <- c(1, info$ronda)

# -----------------------------------------------------------------------------
# 1. SHAP sobre una muestra del test
# -----------------------------------------------------------------------------
set.seed(1)
ix <- sample(nrow(te), 5000)
te_s <- te[ix, ]
Xs <- mm(te_s, vars_all)

shap <- predict(modelo, xgb.DMatrix(Xs), predcontrib = TRUE, iterationrange = rango)
p <- ncol(Xs)
S <- shap[, seq_len(p), drop = FALSE]; colnames(S) <- colnames(Xs)
base_log <- shap[, p + 1]

# Comprobación de aditividad: exp(base + suma SHAP) debe reproducir la predicción
pred_s <- predict(modelo, xgb.DMatrix(Xs), iterationrange = rango)
dif_max <- max(abs(exp(base_log + rowSums(S)) - pred_s))
cat("Diferencia máxima de aditividad (R$):", dif_max, "\n")
guardar_tabla(tibble(diferencia_maxima_reales = dif_max), "shap_aditividad")

# -----------------------------------------------------------------------------
# 2. Importancia global por variable original
# -----------------------------------------------------------------------------
termino <- vars_all[attr(Xs, "assign")]
shap_var <- sapply(split(seq_len(p), termino),
                   function(k) rowSums(S[, k, drop = FALSE]))
imp <- sort(colMeans(abs(shap_var)), decreasing = TRUE)
imp_df <- data.frame(variable = names(imp), shap_medio_abs = as.numeric(imp))
guardar_tabla(imp_df, "shap_importancia")

g1 <- ggplot(head(imp_df, 15), aes(reorder(variable, shap_medio_abs), shap_medio_abs)) +
  geom_col() + coord_flip() +
  labs(x = NULL, y = "Media del |SHAP| (escala log)", title = "Importancia global")
guardar_figura(g1, "shap_importancia", 7, 5)

# -----------------------------------------------------------------------------
# 3. Beeswarm y gráficos de dependencia (a nivel de columna del modelo)
# -----------------------------------------------------------------------------
sv <- shapviz(S, X = as.data.frame(as.matrix(Xs)), baseline = mean(base_log))
guardar_figura(sv_importance(sv, kind = "beeswarm", max_display = 15), "shap_beeswarm", 8, 6)
guardar_figura(sv_dependence(sv, "DIAS_PERM", color_var = "auto"), "shap_dep_dias", 6, 4)
guardar_figura(sv_dependence(sv, "UTI_MES_TO", color_var = "auto"), "shap_dep_uci", 6, 4)

# Efecto medio por tramos (multiplicador del costo esperado)
efecto <- function(var, cortes) {
  tibble(x = te_s[[var]], shap = S[, var]) |>
    mutate(tramo = cut(x, cortes, include.lowest = TRUE)) |>
    group_by(tramo) |>
    summarise(n = n(), shap_medio = mean(shap), multiplicador = exp(mean(shap)))
}
guardar_tabla(efecto("DIAS_PERM", c(-Inf, 2, 4, 6, 9, 14, Inf)), "shap_efecto_dias")
guardar_tabla(efecto("UTI_MES_TO", c(-Inf, 0, 2, 5, 10, 20, Inf)), "shap_efecto_uci")

# -----------------------------------------------------------------------------
# 4. Dos casos reales del test: costo alto (cerca del p99) y bajo (cerca del p10)
# -----------------------------------------------------------------------------
elige <- function(q) which.min(abs(te$VAL_TOT - quantile(te$VAL_TOT, q)))
casos <- c(alto = elige(0.99), bajo = elige(0.10))
Xc <- mm(te[casos, ], vars_all)
sh_c <- predict(modelo, xgb.DMatrix(Xc), predcontrib = TRUE, iterationrange = rango)
sv_c <- shapviz(sh_c[, seq_len(p)], X = as.data.frame(as.matrix(Xc)),
                baseline = mean(sh_c[, p + 1]))

guardar_figura(sv_waterfall(sv_c, row_id = 1, max_display = 10), "shap_caso_alto", 7, 5)
guardar_figura(sv_waterfall(sv_c, row_id = 2, max_display = 10), "shap_caso_bajo", 7, 5)

# Contribuciones agregadas por variable original (escala log)
termino_c <- vars_all[attr(Xc, "assign")]
agr <- sapply(split(seq_len(p), termino_c),
              function(k) rowSums(sh_c[, seq_len(p), drop = FALSE][, k, drop = FALSE]))
rownames(agr) <- names(casos)
contrib_casos <- as.data.frame(t(agr)) |>
  tibble::rownames_to_column("variable") |>
  arrange(desc(pmax(abs(alto), abs(bajo))))
guardar_tabla(contrib_casos, "shap_casos_contribuciones")

perfil_casos <- te[casos, c("VAL_TOT", "DIAS_PERM", "UTI_MES_TO", "MARCA_UTI", "edad_anios",
                            "DIAG_PRINC", "PROC_REA", "COBRANCA", "UF_DESCARGA")] |>
  mutate(caso = names(casos),
         pred = predict(modelo, xgb.DMatrix(Xc), iterationrange = rango)) |>
  mutate(across(where(is.factor), as.character))
guardar_tabla(perfil_casos, "shap_casos_perfil")
print(perfil_casos)
