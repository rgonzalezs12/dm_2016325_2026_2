# =============================================================================
# 04_proxies.R — Partición train/test e identificación de variables proxy
# -----------------------------------------------------------------------------
# Una variable es proxy del costo si lo CONTIENE (componentes de VAL_TOT), lo
# RECONSTRUYE (suma o tarifa exacta) o lo EXPRESA EN OTRA UNIDAD (US_TOT).
# Evidencia: (1) relación exacta, (2) correlación, (3) modelo con y sin la
# variable (XGBoost, mismo conjunto de prueba).
# Entrada: data/dengue_limpio.rds
# Salida : data/dengue_modelo.rds (con partición y codificación del hospital)
#          output/tablas/proxy_*.csv
# =============================================================================

source("R/00_utils.R")
suppressPackageStartupMessages(library(xgboost))
set.seed(2026)
tab <- function(x, nombre) fwrite(x, file.path("output/tablas", paste0(nombre, ".csv")))

d <- readRDS("data/dengue_limpio.rds")

# --- Partición aleatoria: 80 % entrenamiento / 20 % prueba (semilla fija) -----
# El conjunto de prueba NO se usa para ajustar nada (ni la codificación ni los
# hiperparámetros); solo para la evaluación final.
d[, particion := ifelse(runif(.N) < 0.8, "train", "test")]
# Codificación del hospital por objetivo (target encoding): log-costo medio del
# CNES en entrenamiento, fuera de pliegue (5 folds) para no filtrar la propia
# internación, y suavizado hacia la media global (k = 20).
k_suav <- 20
d[, fold := sample(1:5, .N, replace = TRUE)]
mu <- d[particion == "train", mean(log(VAL_TOT))]
te_fun <- function(src) src[, .(s = sum(log(VAL_TOT)), n = .N), by = CNES]
d[, te_hosp := NA_real_]
for (f in 1:5) {
  st <- te_fun(d[particion == "train" & fold != f])
  idx <- d[, which(particion == "train" & fold == f)]
  m <- st[d[idx], on = "CNES"]
  d[idx, te_hosp := (fifelse(is.na(m$s), 0, m$s) + k_suav * mu) /
                     (fifelse(is.na(m$n), 0L, m$n) + k_suav)]
}
st <- te_fun(d[particion == "train"])
idx <- d[, which(particion == "test")]
m <- st[d[idx], on = "CNES"]
d[idx, te_hosp := (fifelse(is.na(m$s), 0, m$s) + k_suav * mu) /
                   (fifelse(is.na(m$n), 0L, m$n) + k_suav)]
saveRDS(d, "data/dengue_modelo.rds", compress = "xz")

# --- (1) Relaciones exactas ----------------------------------------------------
comp <- intersect(c("VAL_SH","VAL_SP","VAL_SADT","VAL_RN","VAL_ACOMP","VAL_ORTP",
                    "VAL_SANGUE","VAL_SADTSR","VAL_TRANSP","VAL_OBSANG","VAL_PED1AC"),
                  names(d))
d[, suma_comp := rowSums(.SD, na.rm = TRUE), .SDcols = comp]
d[, suma_sh_sp := VAL_SH + VAL_SP]
d[, ratio_us := VAL_TOT / US_TOT]
exactas <- data.table(
  relacion = c("VAL_TOT = VAL_SH + VAL_SP",
               "VAL_TOT = suma de los 11 componentes VAL_*",
               "VAL_TOT / US_TOT constante dentro del mes (CV medio del cociente)",
               "VAL_UTI > 0 solo si hay días de UCI",
               "QT_DIARIAS = DIAS_PERM"),
  pct_cumple = c(100 * d[, mean(abs(VAL_TOT - suma_sh_sp) < 0.01)],
                 100 * d[, mean(abs(VAL_TOT - suma_comp) < 0.01)],
                 d[US_TOT > 0, .(cv = sd(ratio_us) / mean(ratio_us)),
                   by = .(anio_cmpt, mes_cmpt)][, 100 * mean(cv)],
                 100 * d[VAL_UTI > 0, mean(dias_uci > 0)],
                 100 * d[, mean(QT_DIARIAS == DIAS_PERM)]))
tab(exactas, "proxy_relaciones_exactas")

# Tarifa SIGTAP: ¿qué fracción del costo explica el procedimiento por sí solo?
med_proc <- d[particion == "train", .(pred = median(VAL_TOT)), by = proc_rea]
te <- med_proc[d[particion == "test"], on = "proc_rea"]
te[is.na(pred), pred := median(d$VAL_TOT)]
med_sol <- d[particion == "train", .(pred = median(VAL_TOT)), by = proc_solic]
te2 <- med_sol[d[particion == "test"], on = "proc_solic"]
te2[is.na(pred), pred := median(d$VAL_TOT)]
base_unica <- data.table(
  modelo = c("Mediana global", "Mediana por PROC_REA", "Mediana por PROC_SOLIC"),
  wape_test = c(wape(d[particion == "test", VAL_TOT], median(d[particion == "train", VAL_TOT])),
                wape(te$VAL_TOT, te$pred), wape(te2$VAL_TOT, te2$pred)))
tab(base_unica, "proxy_modelos_una_variable")

# --- (2) Correlaciones con VAL_TOT ----------------------------------------------
cand_num <- intersect(c(comp, "VAL_UTI","VAL_UCI","US_TOT","VAL_SH_FED","VAL_SP_FED",
                        "VAL_SH_GES","VAL_SP_GES","QT_DIARIAS","dias_perm","dias_uci",
                        "diarias_acomp","te_hosp","edad","camas_total","vol_hosp"),
                      names(d))
cors <- rbindlist(lapply(cand_num, function(v) {
  x <- as.numeric(d[[v]]); ok <- !is.na(x)
  data.table(variable = v,
             pct_no_cero = round(100 * mean(x[ok] != 0), 2),
             pearson = if (sd(x[ok]) > 0) cor(x[ok], d$VAL_TOT[ok]) else NA_real_,
             spearman = if (sd(x[ok]) > 0) cor(x[ok], d$VAL_TOT[ok], method = "spearman") else NA_real_)
}))[order(-abs(pearson))]
tab(cors, "proxy_correlaciones")

# --- (3) Modelo con y sin cada variable candidata -------------------------------
BASE <- c("edad","sexo","raza","car_int","espec","cid4","proc_solic","dias_perm",
          "dias_uci","uso_uci","desenlace","muerte","complejidad","nat_jur","gestion",
          "uf_hosp","region_hosp","fuera_mun","fuera_uf","cap_diag_sec","n_diag_sec",
          "mes_inter","anio_cmpt","dia_semana","diarias_acomp","cambio_proc",
          "vol_hosp","vol_hosp_mes","te_hosp","camas_total","camas_uci",
          "tipo_unidad","pob_mun_res","pob_mun_hosp")
BASE <- intersect(BASE, names(d))
saveRDS(BASE, "output/tablas/variables_base.rds")

ajuste_rapido <- function(vars, nrounds = 300) {
  tr <- d[particion == "train"]; ts <- d[particion == "test"]
  cod <- ajustar_codif(tr, vars)
  dtr <- xgb.DMatrix(aplicar_codif(tr, vars, cod), label = log(tr$VAL_TOT))
  m <- xgb.train(params = list(objective = "reg:squarederror", eta = 0.1,
                               max_depth = 8, subsample = 0.8,
                               colsample_bytree = 0.8, nthread = 2),
                 data = dtr, nrounds = nrounds, verbose = 0)
  p <- exp(predict(m, aplicar_codif(ts, vars, cod)))
  imp <- xgb.importance(model = m)
  list(wape = wape(ts$VAL_TOT, p), imp = imp)
}

candidatas <- list(
  "Base (sin proxies)" = character(0),
  "+ PROC_REA (procedimiento realizado)" = "proc_rea",
  "+ QT_DIARIAS" = "QT_DIARIAS",
  "+ US_TOT (costo en dólares)" = "US_TOT",
  "+ VAL_SH (servicios hospitalarios)" = "VAL_SH",
  "+ VAL_SP (servicios profesionales)" = "VAL_SP",
  "+ VAL_UTI (valor de UCI)" = "VAL_UTI",
  "+ todos los VAL_* y US_TOT" = intersect(c(comp, "VAL_UTI", "US_TOT"), names(d)))
con_sin <- rbindlist(lapply(names(candidatas), function(n) {
  r <- ajuste_rapido(c(BASE, candidatas[[n]]))
  ganancia <- if (length(candidatas[[n]])) r$imp[Feature %in% candidatas[[n]], sum(Gain)] else NA
  cat(sprintf("%-40s WAPE = %6.2f %%\n", n, r$wape))
  data.table(conjunto = n, wape_test = r$wape, ganancia_xgb = ganancia)
}))
# Sin el target encoding del hospital, para medir su peso
r_sin_te <- ajuste_rapido(setdiff(BASE, "te_hosp"))
con_sin <- rbind(con_sin, data.table(conjunto = "Base sin te_hosp",
                                     wape_test = r_sin_te$wape, ganancia_xgb = NA))
tab(con_sin, "proxy_con_sin")
cat("Proxies listo.\n")
