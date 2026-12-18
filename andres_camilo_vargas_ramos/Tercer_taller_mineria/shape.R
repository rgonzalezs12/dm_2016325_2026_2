library(Matrix)
library(xgboost)
library(dplyr)
library(tidyr)
library(ggplot2)
library(scales)

# Verificación rápida de que los objetos de entrenamiento están en memoria
stopifnot(exists("mod_xgb"), exists("X_all"), exists("idx_train"), exists("test"))

dir.create("figuras", showWarnings = FALSE)
dir.create("tablas_resultados", showWarnings = FALSE)

# 1. Tomar muestra representativa de 3.000 internaciones del conjunto Test
set.seed(2025)
X_test_all <- X_all[-idx_train, ]
n_muestra  <- min(3000, nrow(X_test_all))
idx_shap   <- sample(seq_len(nrow(X_test_all)), size = n_muestra)
X_shap     <- X_test_all[idx_shap, , drop = FALSE]

# 2. Calcular matriz de valores SHAP (en Reales R$) de forma segura
shap_raw <- predict(mod_xgb, newdata = X_shap, predcontrib = TRUE)
if (is.list(shap_raw)) shap_raw <- shap_raw[[1]]
shap_mat <- as.matrix(shap_raw)
storage.mode(shap_mat) <- "numeric"

# Extraer BIAS por posición (siempre es la última columna)
col_bias   <- ncol(shap_mat)
costo_base <- round(shap_mat[1, col_bias], 2)
cat("Costo base promedio del modelo (BIAS): R$", costo_base, "\n")

# Separar únicamente las columnas de las variables predictoras
shap_vars <- as.data.frame(shap_mat[, -col_bias, drop = FALSE])
colnames(shap_vars) <- colnames(X_shap)

# ==============================================================================
# SALIDA 1: TABLA TOP 15 VARIABLES POR IMPACTO SHAP MEDIO (EN R$)
# ==============================================================================
importancia_shap <- data.frame(
  Variable         = colnames(shap_vars),
  SHAP_Abs_Medio   = round(colMeans(abs(shap_vars)), 2),
  SHAP_Min         = round(apply(shap_vars, 2, min), 2),
  SHAP_Max         = round(apply(shap_vars, 2, max), 2),
  stringsAsFactors = FALSE
) %>%
  arrange(desc(SHAP_Abs_Medio)) %>%
  head(15)

cat("\n=== TOP 15 VARIABLES POR IMPACTO SHAP MEDIO (EN R$) ===\n")
print(importancia_shap, row.names = FALSE)
write.csv(importancia_shap, "tablas_resultados/importancia_shap_top15.csv", row.names = FALSE)

# ==============================================================================
# SALIDA 2: GRÁFICO GLOBAL SHAP (BEESWARM / IMPACTO Y DIRECCIÓN)
# ==============================================================================
top12_vars <- importancia_shap$Variable[1:12]

X_shap_dense <- as.data.frame(as.matrix(X_shap[, top12_vars, drop = FALSE]))

# Normalizar cada variable entre 0 y 1 para el color
X_norm <- as.data.frame(lapply(X_shap_dense, function(col) {
  rango <- max(col, na.rm = TRUE) - min(col, na.rm = TRUE)
  if (rango == 0) rep(0.5, length(col)) else (col - min(col, na.rm = TRUE)) / rango
}))
colnames(X_norm) <- top12_vars

shap_long <- shap_vars[, top12_vars, drop = FALSE] %>%
  mutate(id = row_number()) %>%
  pivot_longer(-id, names_to = "Variable", values_to = "SHAP_R")

val_long <- X_norm %>%
  mutate(id = row_number()) %>%
  pivot_longer(-id, names_to = "Variable", values_to = "Valor_Norm")

plot_shap_df <- left_join(shap_long, val_long, by = c("id", "Variable")) %>%
  mutate(Variable = factor(Variable, levels = rev(top12_vars)))

p_shap_global <- ggplot(plot_shap_df, aes(x = SHAP_R, y = Variable, color = Valor_Norm)) +
  geom_vline(xintercept = 0, linetype = "dashed", color = "gray40") +
  geom_jitter(height = 0.22, alpha = 0.45, size = 1.1) +
  scale_color_gradient(
    low = "#2B5C8F", high = "#D95F02",
    breaks = c(0, 1), labels = c("Bajo / No", "Alto / Sí")
  ) +
  coord_cartesian(xlim = c(quantile(plot_shap_df$SHAP_R, 0.005, na.rm = TRUE),
                           quantile(plot_shap_df$SHAP_R, 0.995, na.rm = TRUE))) +
  labs(
    title = "Explicabilidad Global SHAP — Impacto en el Costo Hospitalario (R$)",
    subtitle = paste0("Contribución en R$ respecto al costo base promedio (R$ ", costo_base, ")"),
    x = "Valor SHAP: Impacto en la Predicción del Costo (R$)",
    y = "Variable / Categoría",
    color = "Valor de la variable"
  ) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "top")

print(p_shap_global)
ggsave("figuras/shap_global_xgboost.png", p_shap_global, width = 9.5, height = 6.5, dpi = 300)

# ==============================================================================
# SALIDA 3: EXPLICACIÓN LOCAL (CASO INDIVIDUAL DE ALTO COSTO)
# ==============================================================================
idx_caso <- which.max(rowSums(shap_vars))

caso_shap <- data.frame(
  Variable         = colnames(shap_vars),
  Contribucion_R   = as.numeric(shap_vars[idx_caso, ]),
  stringsAsFactors = FALSE
) %>%
  arrange(desc(abs(Contribucion_R))) %>%
  head(10)

pred_caso <- round(costo_base + sum(shap_vars[idx_caso, ]), 2)
real_caso <- round(test$VAL_TOT[idx_shap[idx_caso]], 2)

cat("\n=== EXPLICACIÓN LOCAL (PACIENTE DE ALTO COSTO) ===\n")
cat("Costo Base: R$", costo_base, "| Costo Predicho: R$", pred_caso, "| Costo Real: R$", real_caso, "\n")
print(caso_shap, row.names = FALSE)

p_shap_local <- ggplot(caso_shap, aes(x = reorder(Variable, Contribucion_R), y = Contribucion_R,
                                      fill = Contribucion_R > 0)) +
  geom_col(width = 0.65) +
  geom_text(aes(label = paste0(ifelse(Contribucion_R > 0, "+", ""), round(Contribucion_R, 1), " R$")),
            hjust = ifelse(caso_shap$Contribucion_R > 0, -0.1, 1.1), size = 3.2) +
  coord_flip() +
  scale_fill_manual(values = c("TRUE" = "#D95F02", "FALSE" = "#2B5C8F"), guide = "none") +
  scale_y_continuous(expand = expansion(mult = c(0.22, 0.25))) +
  labs(
    title = "Explicación SHAP Individual — Desglose de Internación de Alto Costo",
    subtitle = paste0("Base: R$ ", costo_base, " → Predicho: R$ ", pred_caso, " (Real: R$ ", real_caso, ")"),
    x = "Factor Clínico / Administrativo",
    y = "Contribución al Costo (R$)"
  ) +
  theme_minimal(base_size = 11)

print(p_shap_local)
ggsave("figuras/shap_caso_individual.png", p_shap_local, width = 9.5, height = 5.5, dpi = 300)


stopifnot(exists("shap_vars"), exists("importancia_shap"), exists("X_shap_dense"),
          exists("costo_base"), exists("test"), exists("idx_shap"))

p_shap_barras <- ggplot(importancia_shap, aes(x = reorder(Variable, SHAP_Abs_Medio), y = SHAP_Abs_Medio)) +
  geom_col(fill = "#2B5C8F", width = 0.7) +
  geom_text(aes(label = paste0("R$ ", format(SHAP_Abs_Medio, nsmall = 2))),
            hjust = -0.12, size = 3.2, fontface = "bold") +
  coord_flip() +
  scale_y_continuous(expand = expansion(mult = c(0, 0.22))) +
  labs(
    title = "Importancia Global SHAP (Impacto Medio Absoluto en R$)",
    subtitle = "Top 15 variables ordenadas por magnitud media de contribución al costo",
    x = "Variable / Categoría",
    y = "Impacto Medio Absoluto |SHAP| (R$)"
  ) +
  theme_minimal(base_size = 11)

print(p_shap_barras)
ggsave("figuras/shap_importancia_barras.png", p_shap_barras, width = 9.5, height = 6, dpi = 300)


df_dep <- data.frame(
  DIAS_UCI       = as.numeric(X_shap[, "DIAS_UCI"]),
  SHAP_DIAS_UCI  = shap_vars$DIAS_UCI,
  DIAS_PERM      = as.numeric(X_shap[, "DIAS_PERM"]),
  SHAP_DIAS_PERM = shap_vars$DIAS_PERM,
  USO_UCI        = factor(as.numeric(X_shap[, "USO_UCI"]), levels = c(0, 1), labels = c("Sin UCI", "Con UCI"))
)

)
p_dep_uci <- ggplot(df_dep, aes(x = DIAS_UCI, y = SHAP_DIAS_UCI, color = DIAS_PERM)) +
  geom_hline(yintercept = 0, linetype = "dashed", color = "gray45") +
  geom_point(alpha = 0.65, size = 1.8) +
  scale_color_gradient(low = "#2B5C8F", high = "#D95F02") +
  labs(
    title = "Gráfico de Dependencia SHAP — Días en UCI (DIAS_UCI)",
    subtitle = "Relación entre días de cuidados intensivos e impacto marginal en el costo (R$)",
    x = "Días en UCI (DIAS_UCI)",
    y = "Valor SHAP de DIAS_UCI (R$)",
    color = "Días totales\n(DIAS_PERM)"
  ) +
  theme_minimal(base_size = 11)

print(p_dep_uci)
ggsave("figuras/shap_dependencia_dias_uci.png", p_dep_uci, width = 8.5, height = 5.5, dpi = 300)


p_dep_perm <- ggplot(df_dep, aes(x = DIAS_PERM, y = SHAP_DIAS_PERM, color = USO_UCI)) +
  geom_hline(yintercept = 0, linetype = "dashed", color = "gray45") +
  geom_point(alpha = 0.55, size = 1.6) +
  scale_color_manual(values = c("Sin UCI" = "#2B5C8F", "Con UCI" = "#D95F02")) +
  labs(
    title = "Gráfico de Dependencia SHAP — Días de Permanencia (DIAS_PERM)",
    subtitle = "Efecto no lineal de la estancia total e interacción con ingreso a UCI",
    x = "Días de Permanencia Hospitalaria (DIAS_PERM)",
    y = "Valor SHAP de DIAS_PERM (R$)",
    color = "Uso de UCI"
  ) +
  theme_minimal(base_size = 11)

print(p_dep_perm)
ggsave("figuras/shap_dependencia_dias_perm.png", p_dep_perm, width = 8.5, height = 5.5, dpi = 300)


idx_bajo <- which.min(rowSums(shap_vars))

caso_bajo <- data.frame(
  Variable       = colnames(shap_vars),
  Contribucion_R = as.numeric(shap_vars[idx_bajo, ]),
  stringsAsFactors = FALSE
) %>%
  arrange(desc(abs(Contribucion_R))) %>%
  head(10)

pred_bajo <- round(costo_base + sum(shap_vars[idx_bajo, ]), 2)
real_bajo <- round(test$VAL_TOT[idx_shap[idx_bajo]], 2)

cat("\n=== EXPLICACIÓN LOCAL (INTERNACIÓN DE COSTO BAJO) ===\n")
cat("Costo Base: R$", costo_base, "| Costo Predicho: R$", pred_bajo, "| Costo Real: R$", real_bajo, "\n")
print(caso_bajo, row.names = FALSE)

p_shap_bajo <- ggplot(caso_bajo, aes(x = reorder(Variable, Contribucion_R), y = Contribucion_R,
                                     fill = Contribucion_R > 0)) +
  geom_col(width = 0.65) +
  geom_text(aes(label = paste0(ifelse(Contribucion_R > 0, "+", ""), round(Contribucion_R, 1), " R$")),
            hjust = ifelse(caso_bajo$Contribucion_R > 0, -0.1, 1.1), size = 3.2) +
  coord_flip() +
  scale_fill_manual(values = c("TRUE" = "#D95F02", "FALSE" = "#2B5C8F"), guide = "none") +
  scale_y_continuous(expand = expansion(mult = c(0.25, 0.22))) +
  labs(
    title = "Explicación SHAP Individual — Internación de Costo Bajo",
    subtitle = paste0("Base: R$ ", costo_base, " → Predicho: R$ ", pred_bajo, " (Real: R$ ", real_bajo, ")"),
    x = "Factor Clínico / Administrativo",
    y = "Contribución al Costo (R$)"
  ) +
  theme_minimal(base_size = 11)

print(p_shap_bajo)
ggsave("figuras/shap_caso_individual_bajo.png", p_shap_bajo, width = 9.5, height = 5.5, dpi = 300)
