# =============================================================================
# 08_resultados.R
# Taller 3 - Minería de Datos (2016325)
#
# Prepara para el documento las tablas y figuras de la descarga, la limpieza
# y la evaluación de los modelos. Copia a tablas/ los resúmenes que quedaron
# en data/ (que no se sube al repositorio), para que taller_3.qmd pueda
# renderizarse sin los datos descargados.
#
# Ejecutar después de 01 a 07, con el directorio de trabajo en taller_3/:
#   source("R/08_resultados.R")
# =============================================================================

library(dplyr)
library(ggplot2)
source(file.path("R", "funciones.R"))
source(file.path("R", "estilo.R"))
dir.create("tablas", showWarnings = FALSE)

# --- Copias de resúmenes ------------------------------------------------------
for (f in c("log_descarga.csv", "flujo_limpieza.csv", "perfil_columnas.csv",
            "resultados_modelos.csv", "shap_importancia.csv")) {
  file.copy(file.path("data", f), file.path("tablas", f), overwrite = TRUE)
}

# --- Completitud de la descarga: internaciones por ACV por UF y mes ------------
log_desc <- read.csv(file.path("data", "log_descarga.csv")) |>
  filter(estado == "completo") |>
  mutate(fecha = as.Date(sprintf("%d-%02d-01", ano, mes)))
orden_uf <- log_desc |> group_by(uf) |> summarise(t = sum(n_acv)) |> arrange(t) |> pull(uf)
g <- ggplot(log_desc, aes(fecha, factor(uf, levels = orden_uf), fill = n_acv)) +
  geom_tile(color = "white", linewidth = 0.6) +
  scale_fill_gradientn(colors = SECUENCIAL, trans = "log10", labels = num_es,
                       name = "Internaciones por ACV en el archivo (escala log)",
                       guide = guide_colorbar(title.position = "top", barwidth = unit(160, "pt"),
                                              barheight = unit(6, "pt"))) +
  scale_x_date(date_breaks = "3 months", date_labels = "%b\n%Y", expand = c(0, 0)) +
  labs(title = "Los 648 archivos se descargaron completos",
       subtitle = "Una celda por estado y mes de competencia; estados ordenados por total de casos",
       x = NULL, y = NULL,
       caption = "Fuente: SIH-RD/DATASUS, 2024–2025. Ningún archivo vacío.") +
  tema_taller(rejilla = "ninguna")
guardar_fig(g, "descarga_completitud.png", ancho = 9, alto = 7)

# --- Evaluación de modelos en prueba -----------------------------------------
pred <- readRDS(file.path("data", "predicciones_prueba.rds"))
res  <- read.csv(file.path("data", "resultados_modelos.csv"))

nombre_modelo <- function(modelo, escenario) {
  base <- ifelse(grepl("^XGBoost", modelo), "XGBoost", "Regresión lineal")
  extra <- dplyr::case_when(
    grepl("sin proc_rea", modelo) ~ ", sin procedimiento realizado",
    grepl("sin dias_perm", modelo) ~ ", sin días de estancia",
    grepl("sin días y tipo de UCI", modelo) ~ ", sin días ni tipo de UCI",
    TRUE ~ "")
  paste0(base, " · ", tolower(escenario), extra)
}
d_wape <- res |>
  mutate(etiqueta = nombre_modelo(modelo, escenario),
         final = modelo == "XGBoost (log)" & escenario == "Al alta")
g <- ggplot(d_wape, aes(WAPE, reorder(etiqueta, -WAPE))) +
  geom_col(aes(fill = final), width = 0.6) +
  geom_vline(xintercept = 15, color = COL$tinta, linewidth = 0.45) +
  annotate("text", x = 15, y = Inf, label = "Meta: 15 %", hjust = -0.08, vjust = 1.4,
           size = 3, color = COL$tinta, family = TIPO) +
  geom_label(aes(label = pct_es(WAPE)), hjust = -0.12, size = 3, color = COL$tinta,
             family = TIPO, fill = "white", label.size = 0,
             label.padding = unit(1.5, "pt")) +
  scale_fill_manual(values = c(`TRUE` = COL$azul, `FALSE` = COL$gris_dato), guide = "none") +
  scale_x_continuous(labels = function(x) paste0(x, " %"),
                     expand = expansion(c(0, 0.12))) +
  labs(title = "Solo el XGBoost con la información al alta cumple la meta",
       subtitle = "WAPE en el conjunto de prueba (105.526 internaciones no usadas para entrenar); en azul, el modelo final",
       x = "WAPE (menor es mejor)", y = NULL, caption = "Fuente: elaboración propia con SIH-RD/DATASUS.") +
  tema_taller(rejilla = "x")
guardar_fig(g, "modelos_wape.png", ancho = 9, alto = 4.6)

# Observado vs. predicho (muestra para que el gráfico sea legible)
set.seed(2026)
m <- pred[sample(nrow(pred), min(10000, nrow(pred))), ]
obs_pred <- bind_rows(
  data.frame(modelo = "Regresión lineal - al alta", y = m$y, yhat = m$lm_alta),
  data.frame(modelo = "XGBoost - al ingreso",       y = m$y, yhat = m$xgb_ingreso),
  data.frame(modelo = "XGBoost - al alta",          y = m$y, yhat = m$xgb_alta)
)
niveles <- c("XGBoost - al alta", "Regresión lineal - al alta", "XGBoost - al ingreso")
w_de <- c(`XGBoost - al alta` = wape(pred$y, pred$xgb_alta),
          `Regresión lineal - al alta` = wape(pred$y, pred$lm_alta),
          `XGBoost - al ingreso` = wape(pred$y, pred$xgb_ingreso))
obs_pred$panel <- factor(paste0(obs_pred$modelo, " (WAPE ", pct_es(w_de[obs_pred$modelo]), ")"),
                         levels = paste0(niveles, " (WAPE ", pct_es(w_de[niveles]), ")"))
g <- ggplot(obs_pred, aes(y, yhat)) +
  geom_point(color = COL$azul, alpha = 0.12, size = 0.7, stroke = 0) +
  geom_abline(color = COL$tinta, linewidth = 0.4) +
  scale_x_log10(labels = num_es, breaks = c(100, 1000, 10000, 100000)) +
  scale_y_log10(labels = num_es, breaks = c(100, 1000, 10000, 100000)) +
  coord_equal() +
  facet_wrap(~ panel) +
  labs(title = "Costo observado frente a costo predicho",
       subtitle = "Muestra de 10.000 internaciones del conjunto de prueba; sobre la diagonal, predicción perfecta",
       x = "Costo observado (R$, escala log)", y = "Costo predicho (R$, escala log)",
       caption = "Fuente: elaboración propia con SIH-RD/DATASUS.") +
  tema_taller(base = 10, rejilla = "ambas")
guardar_fig(g, "modelos_obs_pred.png", ancho = 10, alto = 4.4)

# WAPE del modelo final por tramo de costo observado
tramos <- pred |>
  mutate(tramo = cut(y, quantile(y, seq(0, 1, 0.1)), include.lowest = TRUE,
                     labels = paste0("D", 1:10))) |>
  group_by(tramo) |>
  summarise(n = n(), costo_mediano = round(median(y), 1),
            pct_gasto = round(100 * sum(y) / sum(pred$y), 2),
            WAPE = round(wape(y, xgb_alta), 2),
            sesgo_pct = round(100 * (sum(xgb_alta) - sum(y)) / sum(y), 2),
            .groups = "drop")
write.csv(tramos, file.path("tablas", "modelo_final_por_decil.csv"), row.names = FALSE)
cat("== Modelo final: error por decil de costo observado ==\n"); print(tramos)

# Error agregado: suma predicha vs. suma observada (útil para presupuestar)
total <- data.frame(
  modelo = c("XGBoost al alta", "XGBoost al ingreso", "Regresión lineal al alta"),
  gasto_observado = sum(pred$y),
  gasto_predicho  = c(sum(pred$xgb_alta), sum(pred$xgb_ingreso), sum(pred$lm_alta))
) |> mutate(diferencia_pct = round(100 * (gasto_predicho - gasto_observado) /
                                     gasto_observado, 2))
write.csv(total, file.path("tablas", "modelos_gasto_agregado.csv"), row.names = FALSE)
cat("\n== Gasto agregado en prueba ==\n"); print(total)
