# =============================================================================
# 05_proxies.R
# Identificación de variables proxy del costo (VAL_TOT).
#
# Evidencia que se produce para cada candidata:
#   1. Relación contable exacta (¿VAL_TOT = suma de componentes?).
#   2. Correlación con VAL_TOT (Pearson y Spearman).
#   3. Tipo de cambio implícito VAL_TOT / US_TOT.
#   4. Comparación de un LightGBM con y sin las variables (en VALIDACIÓN;
#      el conjunto de prueba no se toca aquí).
#   5. Peso SHAP de cada variable en el modelo con proxies.
#
# Además se evalúa la sensibilidad a variables que NO son proxies pero sí
# grandes determinantes del costo (estancia, UCI, procedimiento, hospital),
# para documentar la decisión de conservarlas.
# =============================================================================

source("R/00_setup.R")
source("R/funciones_modelo.R")

dt <- readRDS(file.path(DIR_PROC, "s82_variables.rds"))
proxies <- intersect(PROXIES, names(dt))
for (v in proxies) set(dt, j = v, value = fcoalesce(as.numeric(dt[[v]]), 0))

# ---- 1. Relaciones contables -------------------------------------------------
s <- function(...) Reduce(`+`, lapply(intersect(c(...), names(dt)), function(v) dt[[v]]))
candidatas <- list(
  "VAL_SH + VAL_SP"                         = s("VAL_SH", "VAL_SP"),
  "VAL_SH + VAL_SP + VAL_UTI"               = s("VAL_SH", "VAL_SP", "VAL_UTI"),
  "VAL_SH + VAL_SP + complementos GES"      = s("VAL_SH", "VAL_SP", "VAL_SH_GES", "VAL_SP_GES"),
  "VAL_SH + VAL_SP + complementos FED y GES" = s("VAL_SH", "VAL_SP", "VAL_SH_FED", "VAL_SP_FED",
                                                 "VAL_SH_GES", "VAL_SP_GES")
)
relaciones <- rbindlist(lapply(names(candidatas), function(n) data.table(
  relacion = n,
  pct_exacta = round(100 * mean(abs(dt$VAL_TOT - candidatas[[n]]) < 0.01), 2),
  pct_1pct   = round(100 * mean(abs(dt$VAL_TOT - candidatas[[n]]) <= 0.01 * dt$VAL_TOT), 2)
)))
fwrite(relaciones, file.path(DIR_OUT, "proxies_relaciones.csv"))

# ---- 2. Correlaciones ----------------------------------------------------------
cands <- c(proxies, "dias_perm", "diarias_pagadas", "uci_dias", "diarias_acomp")
cands <- intersect(cands, names(dt))
correl <- rbindlist(lapply(cands, function(v) {
  x <- as.numeric(dt[[v]])
  data.table(variable = v,
             pct_no_cero = round(100 * mean(x != 0, na.rm = TRUE), 1),
             pearson  = round(cor(x, dt$VAL_TOT, use = "complete.obs"), 3),
             spearman = round(cor(x, dt$VAL_TOT, use = "complete.obs", method = "spearman"), 3))
}))
fwrite(correl, file.path(DIR_OUT, "proxies_correlaciones.csv"))

# ---- 3. US_TOT: el mismo valor en dólares --------------------------------------
if ("US_TOT" %in% names(dt)) {
  tc <- dt[US_TOT > 0, .(tipo_cambio_mediano = median(VAL_TOT / US_TOT),
                         cv_pct = 100 * sd(VAL_TOT / US_TOT) / mean(VAL_TOT / US_TOT)),
           by = competencia][order(competencia)]
  fwrite(tc, file.path(DIR_OUT, "proxies_us_tot.csv"))
}

# ---- 4. Modelos con y sin variables (validación) -------------------------------
sp <- obtener_split(dt)
dt <- merge(dt, sp, by = "N_AIH")
train <- dt[conjunto == "train"]
valid <- dt[conjunto == "valid"]
te <- calcular_te(train, list(valid))   # codificaciones fuera de pliegue
train[, (VARS_TE) := te$train]
valid[, (VARS_TE) := te$otros[[1]]]

# Parámetros rápidos para la comparación (el ajuste fino se hace en 06)
p_rapido <- list(learning_rate = 0.1)

escenarios <- list(
  "A. Con proxies monetarias (VAL_SH, VAL_SP, US_TOT, ...)" = c(FEATURES, proxies),
  "B. Sin proxies (especificación final)"                    = FEATURES,
  "C. B sin variables del procedimiento"                     = setdiff(FEATURES, VARS_PROC),
  "D. B sin estancia ni UCI"                                 = setdiff(FEATURES, VARS_ESTANCIA),
  "E. B sin codificaciones por objetivo (TE)"                = setdiff(FEATURES, VARS_TE),
  "F. Solo procedimiento realizado"                          = "proc_rea",
  "G. B sin detalle de procedimientos y materiales (SIH-SP)"  = setdiff(FEATURES, VARS_SP)
)

res_esc <- list(); ajustes <- list()
for (n in names(escenarios)) {
  message("Escenario ", n)
  aj <- ajustar_lgb(train, valid, escenarios[[n]], params = p_rapido, early = 100)
  ajustes[[n]] <- aj
  res_esc[[n]] <- metricas(valid$VAL_TOT, predecir_lgb(aj, valid), n)
}
res_esc <- rbindlist(res_esc)
fwrite(res_esc, file.path(DIR_OUT, "proxies_escenarios.csv"))

# ---- 5. Peso SHAP en el modelo con proxies -------------------------------------
set.seed(SEMILLA)
muestra <- valid[sample(.N, min(.N, 5000))]
ajA  <- ajustes[[1]]
Xm   <- matriz_lgb(muestra, ajA$vars, ajA$niveles)
contrib <- predict(ajA$modelo, Xm, type = "contrib")
contrib <- contrib[, seq_len(ncol(Xm)), drop = FALSE]   # última columna = sesgo
shapA <- data.table(variable = colnames(Xm),
                    mean_abs_shap = colMeans(abs(contrib)))[order(-mean_abs_shap)]
shapA[, pct := round(100 * mean_abs_shap / sum(mean_abs_shap), 1)]
shapA[, es_proxy := variable %in% proxies]
fwrite(shapA, file.path(DIR_OUT, "proxies_shap_modeloA.csv"))

p <- ggplot(head(shapA, 15),
            aes(reorder(etiqueta(variable), mean_abs_shap), mean_abs_shap, fill = es_proxy)) +
  geom_col() + coord_flip() +
  scale_fill_manual(values = c(`TRUE` = "#c0392b", `FALSE` = "grey60"),
                    labels = c(`TRUE` = "Proxy del costo", `FALSE` = "Otra variable"),
                    name = NULL) +
  labs(x = NULL, y = "Media de |SHAP| (escala log del costo)",
       title = "Modelo con proxies: las variables monetarias acaparan la predicción")
guardar_fig(p, "proxies_shap_modeloA", h = 5)

message("Proxies: listo.")
print(relaciones); print(res_esc)
