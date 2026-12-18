# Interpretación del modelo final con valores SHAP.
#
# Uso: desde taller_3/  ->  Rscript R/04_shap.R
# Entrada: data/procesado/modelo_xgb.ubj, X_test.rds, prueba.rds, artefactos.rds
# Salida:  output/figuras/shap_*.png y output/tablas/shap_*.csv

suppressPackageStartupMessages({
  library(data.table)
  library(xgboost)
  library(ggplot2)
})
source("R/utiles.R")
set.seed(2026)

modelo <- xgb.load(ruta_datos("procesado", "modelo_xgb.ubj"))
X_test <- readRDS(ruta_datos("procesado", "X_test.rds"))
prueba <- readRDS(ruta_datos("procesado", "prueba.rds"))
artefactos <- readRDS(ruta_datos("procesado", "artefactos.rds"))

# SHAP se calcula sobre una muestra del conjunto de prueba: 10.000 filas son
# suficientes para las curvas globales y mantienen el tiempo de cómputo bajo.
set.seed(99)
idx_shap <- sample(nrow(X_test), min(10000, nrow(X_test)))
X_test <- X_test[idx_shap, , drop = FALSE]
prueba <- prueba[idx_shap]

vars <- unique(c(artefactos$facs, artefactos$num,
                 paste0(c("cnes", "proc_rea", "proc_solic", "MUNIC_MOV",
                          "MUNIC_RES", "CNPJ_MANT", "k_pd", "k_pu"), "_te"),
                 "cnes_freq", "proc_freq"))

var_de_columna <- function(cn) {
  candidatas <- vars[startsWith(cn, vars)]
  if (length(candidatas) == 0) return(NA_character_)
  candidatas[which.max(nchar(candidatas))]
}

columnas <- colnames(X_test)
mapa <- data.table(columna = columnas,
                   variable = vapply(columnas, var_de_columna, character(1)))
grupos <- split(seq_along(columnas), mapa$variable)

shap <- predict(modelo, xgb.DMatrix(X_test), predcontrib = TRUE)
bias <- shap[, ncol(shap)]
shap <- shap[, -ncol(shap), drop = FALSE]
colnames(shap) <- columnas

shap_var <- sapply(grupos, function(ii) rowSums(shap[, ii, drop = FALSE]))
shap_var <- as.data.table(shap_var)

importancia <- data.table(
  variable = colnames(shap_var),
  shap_medio_abs = colMeans(abs(shap_var)),
  shap_medio = colMeans(shap_var)
)[order(-shap_medio_abs)]
guardar_tabla(importancia, "shap_importancia.csv")

# ---------------------------------------------------------------------------
# Importancia global
# ---------------------------------------------------------------------------
top <- head(importancia, 18)
g_imp <- ggplot(top, aes(reorder(variable, shap_medio_abs), shap_medio_abs / 1000)) +
  geom_col(fill = paleta[1]) +
  coord_flip() +
  labs(title = "Importancia global de las variables (SHAP)",
       subtitle = "Media del valor absoluto de SHAP sobre el conjunto de prueba",
       x = NULL, y = "Impacto medio sobre VAL_TOT (miles de R$)") +
  tema_taller()
guardar_fig(g_imp, "shap_importancia.png", ancho = 8, alto = 6)

# ---------------------------------------------------------------------------
# Beeswarm: una fila por variable, color según el valor de la variable
# ---------------------------------------------------------------------------
elegidas <- head(importancia$variable, 12)
largo <- rbindlist(lapply(elegidas, function(v) {
  if (v %in% colnames(X_test)) {
    valor <- X_test[, v]
  } else {
    valor <- rep(NA_real_, nrow(X_test))
  }
  data.table(variable = v, shap = shap_var[[v]], valor = valor)
}))
largo[, variable := factor(variable, levels = rev(elegidas))]
largo[, valor_escala := if (all(is.na(valor))) 0 else
        as.numeric(scale(valor, center = TRUE, scale = TRUE))]
largo[is.na(valor_escala), valor_escala := 0]

g_bee <- ggplot(largo, aes(shap / 1000, variable, colour = valor_escala)) +
  geom_jitter(height = 0.18, size = 0.5, alpha = 0.55) +
  geom_vline(xintercept = 0, colour = "grey30", linewidth = 0.4) +
  scale_colour_gradient2(low = paleta[2], mid = "grey85", high = paleta[6],
                         midpoint = 0, name = "Valor\n(estandarizado)") +
  labs(title = "Distribución de los valores SHAP",
       subtitle = "Cada punto es una internación; el color indica el valor de la variable",
       x = "Contribución al costo (miles de R$)", y = NULL) +
  tema_taller()
guardar_fig(g_bee, "shap_beeswarm.png", ancho = 9, alto = 6)

# ---------------------------------------------------------------------------
# Dependencia de dos variables relevantes
# ---------------------------------------------------------------------------
dependencia <- function(v, archivo, xlab, subtitulo) {
  if (!v %in% colnames(shap_var)) return(invisible(NULL))
  d <- data.table(shap = shap_var[[v]], valor = if (v %in% colnames(X_test)) X_test[, v] else NA)
  if (all(is.na(d$valor))) return(invisible(NULL))
  g <- ggplot(d, aes(valor, shap / 1000)) +
    geom_point(colour = paleta[2], alpha = 0.35, size = 0.6) +
    geom_smooth(method = "loess", se = FALSE, colour = paleta[6], linewidth = 0.9) +
    geom_hline(yintercept = 0, linetype = "dashed", colour = "grey50") +
    labs(title = paste("Dependencia de", v), subtitle = subtitulo,
         x = xlab, y = "SHAP (miles de R$)") +
    tema_taller()
  guardar_fig(g, archivo, ancho = 7, alto = 5)
}
dependencia("dias_perm", "shap_dependencia_dias.png", "Días de permanencia",
            "El efecto crece con la estancia, con saltos por tipo de procedimiento")
dependencia("proc_rea_te", "shap_dependencia_proc.png",
            "Costo medio del procedimiento (codificación objetivo)",
            "Los procedimientos más costosos empujan la predicción hacia arriba")

# ---------------------------------------------------------------------------
# Explicación individual: una internación cara y una barata
# ---------------------------------------------------------------------------
casos <- c(which.max(prueba$y), which.min(prueba$y))
for (i in seq_along(casos)) {
  fila <- casos[i]
  contrib <- data.table(variable = colnames(shap_var),
                        shap = as.numeric(shap_var[fila, ]))
  contrib <- contrib[order(-abs(shap))][1:10]
  contrib[, variable := factor(variable, levels = rev(variable))]
  g <- ggplot(contrib, aes(shap / 1000, variable, fill = shap > 0)) +
    geom_col() +
    scale_fill_manual(values = c(`TRUE` = paleta[6], `FALSE` = paleta[2]),
                      labels = c(`TRUE` = "Aumenta", `FALSE` = "Reduce"),
                      name = NULL) +
    geom_vline(xintercept = 0, colour = "grey30", linewidth = 0.4) +
    labs(title = sprintf("Caso %s: costo observado %s R$",
                         if (fila == casos[1]) "alto" else "bajo",
                         format(round(prueba$y[fila]), big.mark = ".", decimal.mark = ",")),
         subtitle = sprintf("Predicción: %s R$; valor base: %s R$",
                            format(round(prueba$pred_final[fila]), big.mark = ".", decimal.mark = ","),
                            format(round(bias[fila]), big.mark = ".", decimal.mark = ",")),
         x = "Contribución al costo (miles de R$)", y = NULL) +
    tema_taller()
  guardar_fig(g, sprintf("shap_caso_%s.png", if (i == 1) "alto" else "bajo"),
              ancho = 8, alto = 5)
}

casos_tabla <- prueba[casos, .(N_AIH, uf, ano, dias_perm, uti_dias, proc_rea,
                               y, pred_final)]
casos_tabla[, tipo := c("alto", "bajo")]
guardar_tabla(casos_tabla, "shap_casos.csv")

message("SHAP listo.")
