# =============================================================================
# Taller 3 · 03 Identificación de variables proxy del costo
# -----------------------------------------------------------------------------
# Para cada candidata se muestra evidencia (relación exacta, correlación y
# comparación del modelo con y sin la variable) y se decide si se elimina.
# Entrada : datos/sih_limpio.rds
# Salida  : resultados/proxies.rds
# Uso:  Rscript R/03_proxies.R
# =============================================================================

source("R/00_config.R")
source("R/funciones_modelo.R")

base <- readRDS(ARCHIVO_BASE_LIMPIA)
setDT(base)
res <- list()

# ---- 1. Relaciones exactas ------------------------------------------------------
comp <- intersect(c("VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP",
                    "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC"),
                  names(base))
base[, suma_comp := rowSums(.SD, na.rm = TRUE), .SDcols = comp]
base[, suma_sh_sp := VAL_SH + VAL_SP]
res$exactas <- base[, .(
  pct_tot_igual_sh_sp      = 100 * mean(abs(VAL_TOT - suma_sh_sp) < 0.01, na.rm = TRUE),
  pct_tot_igual_componentes = 100 * mean(abs(VAL_TOT - suma_comp) < 0.01, na.rm = TRUE),
  pct_sh_mas_sp_mas_uti    = 100 * mean(abs(VAL_TOT - (suma_sh_sp + fcoalesce(VAL_UTI, 0))) < 0.01, na.rm = TRUE),
  tasa_val_tot_us_tot_med  = median(VAL_TOT / US_TOT, na.rm = TRUE),
  tasa_val_tot_us_tot_iqr  = IQR(VAL_TOT / US_TOT, na.rm = TRUE)
)]

# ---- 2. Correlación de cada candidata con VAL_TOT ------------------------------
cand_num <- intersect(c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "TOT_PT_SP",
                        "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                        "QT_DIARIAS", "DIAR_ACOM", "DIAS_PERM", "dias_uti", "edad"),
                      names(base))
res$correlaciones <- rbindlist(lapply(cand_num, function(v) {
  x <- base[[v]]
  data.table(variable = v,
             pearson  = suppressWarnings(cor(x, base$VAL_TOT, use = "complete.obs")),
             spearman = suppressWarnings(cor(x, base$VAL_TOT, use = "complete.obs", method = "spearman")),
             pct_na = 100 * mean(is.na(x)))
}))[order(-abs(spearman))]

# PROC_REA: ¿cuánto del costo explica el procedimiento por sí solo?
# (R2 de un modelo que predice con el promedio de VAL_TOT por procedimiento)
base[, prom_proc := mean(VAL_TOT), by = proc_rea]
base[, mediana_proc := median(VAL_TOT), by = proc_rea]
res$r2_procedimiento <- data.table(
  R2_promedio_por_proc = r2(base$VAL_TOT, base$prom_proc),
  WAPE_mediana_por_proc = wape(base$VAL_TOT, base$mediana_proc),
  n_procedimientos = uniqueN(base$proc_rea))
# Dispersión del costo dentro de los procedimientos más frecuentes
res$costo_por_proc <- base[, .(n = .N, media = mean(VAL_TOT), mediana = median(VAL_TOT),
                               cv = sd(VAL_TOT) / mean(VAL_TOT),
                               pct_igual_a_moda = 100 * max(table(round(VAL_TOT, 2))) / .N),
                           by = .(proc_rea, proc_nombre)][order(-n)][1:min(15, .N)]
base[, c("suma_comp", "suma_sh_sp", "prom_proc", "mediana_proc") := NULL]

# ---- 2b. Días de UTI frente a lo pagado por UTI ----------------------------------
# ¿Los días de UTI son el valor de UTI expresado en otra unidad? Si el SUS paga
# una tarifa diaria fija, VAL_UTI / días de UTI sería casi constante.
u <- base[dias_uti > 0 & VAL_UTI > 0]
razon <- u$VAL_UTI / u$dias_uti
res$uti <- data.table(
  n_con_uti = nrow(u),
  pct_internaciones = 100 * nrow(u) / nrow(base),
  pct_val_uti_del_total = 100 * sum(base$VAL_UTI, na.rm = TRUE) / sum(base$VAL_TOT),
  razon_mediana = median(razon),
  razon_p10 = unname(quantile(razon, .10)),
  razon_p90 = unname(quantile(razon, .90)),
  pct_razon_a_5pct = 100 * mean(abs(razon / median(razon) - 1) < 0.05),
  n_dias_sin_valor = base[dias_uti > 0 & (is.na(VAL_UTI) | VAL_UTI == 0), .N],
  n_valor_sin_dias = base[VAL_UTI > 0 & dias_uti == 0, .N],
  r2_val_uti_dias = if (nrow(u) > 10) summary(lm(VAL_UTI ~ dias_uti, data = u))$r.squared else NA_real_,
  r2_val_tot_dias_uti = summary(lm(VAL_TOT ~ dias_uti, data = base))$r.squared,
  r2_val_tot_dias_perm = summary(lm(VAL_TOT ~ DIAS_PERM, data = base))$r.squared
)
print(res$uti)

# ---- 3. Modelo con y sin cada grupo de variables ---------------------------------
# Mismo XGBoost, misma partición y una muestra de hasta 150 mil internaciones
# para que la comparación sea rápida.
set.seed(SEMILLA)
m <- base[sample(.N, min(.N, 150000))]
idx <- sample(nrow(m), floor(0.8 * nrow(m)))
tr <- m[idx]; te <- m[-idx]

escenarios <- list(
  "Final + proxies directas (VAL_SH, VAL_SP, VAL_UTI, US_TOT, TOT_PT_SP)" =
    c(VARS_COMPLETO, intersect(VARS_PROXY_DIRECTAS, names(base))),
  "Final + cantidades facturadas (QT_DIARIAS, DIAR_ACOM)" =
    c(VARS_COMPLETO, intersect(VARS_PROXY_CANTIDAD, names(base))),
  "Final (sin proxies)" = VARS_COMPLETO,
  "Final sin procedimiento realizado" = setdiff(VARS_COMPLETO, c("proc_rea", "proc_cambio", "complejidad", "financ")),
  "Final sin días de UTI (conserva el uso de UTI)" = setdiff(VARS_COMPLETO, "dias_uti"),
  "Final sin días de permanencia" = setdiff(VARS_COMPLETO, "DIAS_PERM"),
  "Final sin días de estancia ni UTI" = setdiff(VARS_COMPLETO, c("DIAS_PERM", "dias_uti", "uso_uti")),
  "Solo información al ingreso" = VARS_INGRESO
)
res$escenarios <- rbindlist(lapply(names(escenarios), function(nm) {
  msg("Escenario: ", nm)
  a <- ajuste_rapido(tr, te, escenarios[[nm]])
  data.table(escenario = nm, n_variables = length(escenarios[[nm]]), WAPE_prueba = a$wape)
}))
print(res$escenarios)

# ---- 4. Decisión ----------------------------------------------------------------
# La decisión sobre cada variable, con su justificación, está en taller_3.qmd
# (sección "Variables proxy del costo"), junto a la evidencia de este script.

saveRDS(res, file.path(DIR_RES, "proxies.rds"))
msg("Proxies listo.")
