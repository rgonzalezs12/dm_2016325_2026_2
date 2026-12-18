# =============================================================================
# 06_shap.R
# Taller 3 - Minería de Datos (2016325)
#
# Interpretación del modelo final (XGBoost "al alta") con valores SHAP
# (sección 4.6):
#   - importancia global y beeswarm;
#   - gráficos de dependencia;
#   - explicación de una internación de costo alto y una de costo bajo.
# Los SHAP se calculan con TreeSHAP de xgboost (predcontrib = TRUE) sobre una
# muestra del conjunto de prueba. Las columnas indicadoras de una misma
# variable se suman, lo que conserva la aditividad de SHAP.
#
# Escala: el modelo predice log(VAL_TOT). Un SHAP de +0,5 multiplica el costo
# predicho por exp(0,5) ≈ 1,65 frente a la base.
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/06_shap.R")
# =============================================================================

library(dplyr)
library(Matrix)
library(xgboost)
library(shapviz)
library(ggplot2)
source(file.path("R", "funciones.R"))
source(file.path("R", "estilo.R"))

N_SHAP <- 5000    # tamaño de la muestra de prueba para los gráficos
guardar <- function(g, nombre, ancho = 8, alto = 5) guardar_fig(g, nombre, ancho, alto)
FUENTE_SHAP <- "Fuente: elaboración propia; SHAP del XGBoost al alta en 5.000 internaciones de prueba."

# --- Modelo y datos -----------------------------------------------------------
f <- readRDS(file.path("data", "features.rds"))
X <- f$X; y <- f$y; en_train <- f$en_train
vars <- vars_validas(X, VARS_ALTA, en_train)
M <- matriz_xgb(X, vars)
asig <- attr(M, "assign")                      # columna -> variable
stopifnot(identical(colnames(M),
                    readRDS(file.path("data", "modelos", "xgb_alta_columnas.rds"))))
modelo <- xgb.load(file.path("data", "modelos", "xgb_alta.json"))

# --- Muestra del conjunto de prueba -------------------------------------------
set.seed(2026)
idx_test <- which(!en_train)
muestra  <- sort(sample(idx_test, min(N_SHAP, length(idx_test))))
d_m <- xgb.DMatrix(M[muestra, ])

# --- SHAP ---------------------------------------------------------------------
t0 <- Sys.time()
S <- predict(modelo, d_m, predcontrib = TRUE)
base <- unname(S[1, ncol(S)])                   # última columna: sesgo (BIAS)
S <- S[, -ncol(S), drop = FALSE]
S_var <- sapply(seq_along(vars), function(k) rowSums(S[, asig == k, drop = FALSE]))
colnames(S_var) <- vars
cat("SHAP calculados en", round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 1),
    "min para", length(muestra), "internaciones\n")

# Verificación de aditividad: base + suma de SHAP = predicción en log
pred_log <- predict(modelo, d_m)
cat("Máx. diferencia |base + ΣSHAP − predicción|:",
    signif(max(abs(base + rowSums(S_var) - pred_log)), 3), "\n")
cat("Costo base (exp de la base):", round(exp(base), 1), "R$\n")

# Objeto shapviz con nombres legibles (para beeswarm y cascadas)
S_lab <- S_var; colnames(S_lab) <- etiqueta(vars)
X_lab <- X[muestra, vars]; names(X_lab) <- etiqueta(vars)
sv <- shapviz(S_lab, X = X_lab, baseline = base)

# --- Importancia global -------------------------------------------------------
imp <- data.frame(variable = vars,
                  media_abs_shap = colMeans(abs(S_var))) |>
  arrange(desc(media_abs_shap)) |>
  mutate(factor_multiplicativo = round(exp(media_abs_shap), 3),
         pct = round(100 * media_abs_shap / sum(media_abs_shap), 1))
write.csv(imp, file.path("data", "shap_importancia.csv"), row.names = FALSE)
cat("\n== Importancia global (media de |SHAP|, escala log) ==\n")
print(imp, row.names = FALSE)

top <- head(imp, 15) |> mutate(nombre = etiqueta(variable))
g <- ggplot(top, aes(pct, reorder(nombre, pct))) +
  geom_col(fill = COL$azul, width = 0.62) +
  geom_text(aes(label = pct_es(pct)), hjust = -0.15, size = 3, color = COL$tinta,
            family = TIPO) +
  scale_x_continuous(labels = function(x) paste0(x, " %"), expand = expansion(c(0, 0.1))) +
  labs(title = "Los días de UCI explican más de un tercio de las predicciones",
       subtitle = "Importancia global: participación de cada variable en la media de |SHAP|",
       x = "Participación en la importancia total", y = NULL, caption = FUENTE_SHAP) +
  tema_taller(rejilla = "x")
guardar(g, "shap_importancia.png", alto = 5.5)

g <- sv_importance(sv, kind = "beeswarm", max_display = 15, bee_width = 0.35,
                   color_bar_title = "Valor de la variable") +
  geom_vline(xintercept = 0, color = COL$eje, linewidth = 0.4) +
  scale_color_gradient2(low = DIVERGENTE[["bajo"]], mid = DIVERGENTE[["medio"]],
                        high = DIVERGENTE[["alto"]], midpoint = 0.5,
                        breaks = c(0, 1), labels = c("Bajo", "Alto"),
                        name = "Valor de la variable",
                        guide = guide_colorbar(title.position = "top",
                                               barwidth = unit(120, "pt"),
                                               barheight = unit(6, "pt"))) +
  scale_x_continuous(breaks = BREAKS_FACTOR, labels = eje_factor) +
  labs(title = "Cómo mueve cada variable el costo predicho",
       subtitle = paste0("Cada punto es una internación. Derecha: encarece; izquierda: abarata. ",
                         "El color solo es interpretable en variables numéricas."),
       x = "Efecto sobre el costo predicho (factor multiplicativo)", y = NULL,
       caption = FUENTE_SHAP) +
  tema_taller(rejilla = "x")
guardar(g, "shap_beeswarm.png", ancho = 9, alto = 6.5)

# --- Dependencia ----------------------------------------------------------------
dep <- data.frame(
  dias_uci  = X$dias_uci[muestra],  s_dias_uci  = S_var[, "dias_uci"],
  dias_perm = X$dias_perm[muestra], s_dias_perm = S_var[, "dias_perm"],
  vol_hosp  = X$vol_hosp[muestra],  s_vol_hosp  = S_var[, "vol_hosp"],
  edad      = X$edad[muestra],      s_edad      = S_var[, "edad"],
  uso_uci   = ifelse(X$dias_uci[muestra] > 0, "Con UCI", "Sin UCI"),
  nat_jur   = X$nat_juridica[muestra]
)
puntos <- function(...) geom_point(shape = 21, color = "white", stroke = 0.25, size = 1.9,
                                   alpha = 0.75, ...)
linea_cero <- geom_hline(yintercept = 0, color = COL$eje, linewidth = 0.4)
eje_y <- scale_y_continuous(breaks = BREAKS_FACTOR, labels = eje_factor)
y_lab <- "Efecto sobre el costo predicho (×)"

g <- ggplot(dep, aes(dias_uci, s_dias_uci)) + linea_cero +
  puntos(fill = COL$azul, position = position_jitter(width = 0.2, height = 0, seed = 1)) +
  eje_y +
  labs(title = "El primer día de UCI es el que más pesa",
       subtitle = "Sin UCI el costo predicho baja; cada día adicional suma, pero cada vez menos",
       x = "Días de UCI", y = y_lab, caption = FUENTE_SHAP) +
  tema_taller(rejilla = "ambas")
guardar(g, "shap_dependencia_dias_uci.png")

g <- ggplot(dep, aes(dias_perm, s_dias_perm, fill = uso_uci)) + linea_cero +
  puntos() +
  scale_fill_manual(values = c(`Sin UCI` = COL$azul, `Con UCI` = COL$naranja), name = NULL) +
  eje_y +
  labs(title = "Los días de estancia pesan más cuando no hubo UCI",
       subtitle = "Con UCI, buena parte del costo ya lo explican los días en cuidados intensivos",
       x = "Días de estancia", y = y_lab, caption = FUENTE_SHAP) +
  tema_taller(rejilla = "ambas")
guardar(g, "shap_dependencia_dias_perm.png")

g <- ggplot(dep, aes(vol_hosp, s_vol_hosp, fill = nat_jur)) + linea_cero +
  puntos() +
  scale_fill_manual(values = setNames(CATEGORICA, c("Pública", "Sin fines de lucro",
                                                    "Empresarial")),
                    name = NULL, na.value = COL$gris_dato) +
  scale_x_continuous(trans = scales::pseudo_log_trans(sigma = 10, base = 10),
                     breaks = c(0, 10, 100, 1000, 5000), labels = num_es) +
  eje_y +
  labs(title = "Los hospitales pequeños abaratan la predicción",
       subtitle = "El efecto crece hasta unas 500 internaciones por ACV y luego se estabiliza",
       x = "Internaciones por ACV del hospital en entrenamiento (escala log)", y = y_lab,
       caption = FUENTE_SHAP) +
  tema_taller(rejilla = "ambas")
guardar(g, "shap_dependencia_vol_hosp.png")

g <- ggplot(dep, aes(edad, s_edad)) + linea_cero +
  puntos(fill = COL$azul) +
  eje_y +
  scale_x_continuous(breaks = seq(0, 110, 10)) +
  labs(title = "La edad casi no cambia el costo predicho",
       subtitle = "Efectos cercanos a ×1, con una leve baja después de los 80 años",
       x = "Edad (años)", y = y_lab, caption = FUENTE_SHAP) +
  tema_taller(rejilla = "ambas")
guardar(g, "shap_dependencia_edad.png")

# --- Casos individuales -------------------------------------------------------
y_m    <- y[muestra]
yhat_m <- exp(pred_log)
err_rel <- abs(yhat_m - y_m) / y_m
# Casos típicos y bien predichos (error relativo < 15 %) cerca de los
# percentiles 99 (costo alto) y 5 (costo bajo) del costo observado.
elegir <- function(p) {
  cand <- which(err_rel < 0.15)
  cand[which.min(abs(y_m[cand] - quantile(y_m, p)))]
}
casos <- c(alto = elegir(0.99), bajo = elegir(0.05))

cat("\n== Casos individuales ==\n")
for (nm in names(casos)) {
  i <- casos[[nm]]
  cat(sprintf("\n-- Costo %s: N_AIH %s | observado R$ %.2f | predicho R$ %.2f --\n",
              nm, f$N_AIH[muestra[i]], y_m[i], yhat_m[i]))
  print(X[muestra[i], vars])
  contrib <- sort(S_var[i, ], decreasing = TRUE)
  print(round(head(contrib[order(-abs(contrib))], 8), 3))
  g <- sv_waterfall(sv, row_id = i, max_display = 10,
                    fill_colors = c(DIVERGENTE[["alto"]], DIVERGENTE[["bajo"]]),
                    format_shap = function(z) paste0("×", formatC(exp(z), format = "f",
                                                                  digits = 2, decimal.mark = ",")),
                    format_fun = function(z) paste0("R$ ", num_es(round(exp(z)))),
                    annotation_size = 3.2) +
    scale_x_continuous(labels = function(z) paste0("R$ ", num_es(round(exp(z))))) +
    labs(title = sprintf("Internación de costo %s: observado R$ %s, predicho R$ %s",
                         nm, num_es(round(y_m[i])), num_es(round(yhat_m[i]))),
         subtitle = paste0("Parte del costo base y cada variable lo multiplica; ",
                           "rojo: encarece, azul: abarata"),
         x = "Costo predicho (escala log)", y = NULL, caption = FUENTE_SHAP) +
    tema_taller(rejilla = "x")
  guardar(g, paste0("shap_caso_", nm, ".png"), ancho = 9)
}

saveRDS(list(S = S_var, base = base, muestra = muestra, casos = casos),
        file.path("data", "shap.rds"))
cat("\nFiguras guardadas en figuras/\n")
