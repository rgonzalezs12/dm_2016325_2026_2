# =============================================================================
# Taller 3 · 04 Análisis descriptivo
# -----------------------------------------------------------------------------
# Entrada : datos/sih_limpio.rds
# Salidas : resultados/descriptivo.rds (tablas) y resultados/figuras/desc_*.png
# Uso:  Rscript R/04_descriptivo.R
# =============================================================================

source("R/00_config.R")
suppressPackageStartupMessages({ library(ggplot2); library(scales) })
theme_set(theme_minimal(base_size = 11) + theme(plot.title.position = "plot",
                                                 panel.grid.minor = element_blank()))
AZUL <- "#2b6cb0"; GRIS <- "grey55"
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
miles  <- label_number(big.mark = ".", decimal.mark = ",")
guardar <- function(p, nombre, w = 8, h = 4.5) ggsave(file.path(DIR_FIG, nombre), p, width = w, height = h, dpi = 150, bg = "white")

base <- readRDS(ARCHIVO_BASE_LIMPIA)
setDT(base)
d <- list()

# ---- Volumen --------------------------------------------------------------------
d$por_anio   <- base[, .(internaciones = .N, costo_total = sum(VAL_TOT)), by = anio_cmpt][order(anio_cmpt)]
d$por_mes    <- base[, .(internaciones = .N, costo_total = sum(VAL_TOT)), by = .(anio_cmpt, mes_cmpt)][order(anio_cmpt, mes_cmpt)]
d$por_region <- base[, .(internaciones = .N, pct = 100 * .N / nrow(base), costo_medio = mean(VAL_TOT),
                         costo_mediano = median(VAL_TOT)), by = region][order(-internaciones)]
d$por_uf     <- base[, .(internaciones = .N, costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT),
                         costo_total = sum(VAL_TOT)), by = .(uf_hosp, region)][order(-internaciones)]

p <- ggplot(d$por_mes, aes(as.IDate(sprintf("%d-%02d-01", anio_cmpt, mes_cmpt)), internaciones)) +
  geom_line(color = AZUL, linewidth = .8) + geom_point(color = AZUL, size = 1.3) +
  scale_y_continuous(labels = miles, limits = c(0, NA)) +
  scale_x_date(date_breaks = "3 months", date_labels = "%m/%Y") +
  labs(x = NULL, y = "Internaciones", title = "Internaciones por mes de competencia")
guardar(p, "desc_mes.png", h = 3.5)

p <- ggplot(d$por_uf, aes(internaciones, reorder(uf_hosp, internaciones), fill = region)) +
  geom_col() + scale_x_continuous(labels = miles) +
  labs(x = "Internaciones (2024-2025)", y = NULL, fill = "Región", title = "Internaciones por estado del hospital")
guardar(p, "desc_uf.png", h = 6)

# ---- Distribución de VAL_TOT ------------------------------------------------------
y <- base$VAL_TOT
asim <- function(x) mean((x - mean(x))^3) / sd(x)^3
d$resumen_costo <- data.table(
  n = length(y), media = mean(y), mediana = median(y), moda = as.numeric(names(which.max(table(round(y, 2))))),
  desv_est = sd(y), cv = sd(y) / mean(y), iqr = IQR(y), min = min(y),
  p05 = quantile(y, .05), p25 = quantile(y, .25), p75 = quantile(y, .75),
  p95 = quantile(y, .95), p99 = quantile(y, .99), max = max(y),
  asimetria = asim(y), asimetria_log = asim(log(y)), total = sum(y))
d$top_costos <- base[order(-VAL_TOT)][1:10, .(N_AIH, uf_hosp, proc_rea, proc_nombre, DIAS_PERM, dias_uti, desenlace, VAL_TOT)]
# Perfil de los extremos altos frente al resto
d$extremos_perfil <- base[, .(internaciones = .N, pct_uti = 100 * mean(uso_uti),
                              mediana_dias = median(DIAS_PERM), mediana_dias_uti = median(dias_uti),
                              pct_cirugia = 100 * mean(proc_cirugia), costo_medio = mean(VAL_TOT)),
                          by = .(extremo = fifelse(extremo == "alto", "Extremo alto", "Resto"))]

p1 <- ggplot(base, aes(VAL_TOT)) + geom_histogram(bins = 80, fill = AZUL) +
  scale_x_continuous(labels = reales) + scale_y_continuous(labels = miles) +
  labs(x = "VAL_TOT", y = "Internaciones", title = "Escala original")
p2 <- ggplot(base, aes(VAL_TOT)) + geom_histogram(bins = 80, fill = AZUL) +
  scale_x_log10(labels = reales) + scale_y_continuous(labels = miles) +
  labs(x = "VAL_TOT (escala log)", y = NULL, title = "Escala logarítmica")
guardar(patchwork::wrap_plots(p1, p2), "desc_costo_hist.png", w = 10, h = 4)

# ---- Perfil de la población -----------------------------------------------------
perfil <- function(var) base[, .(internaciones = .N, pct = 100 * .N / nrow(base),
                                  costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT)),
                              by = c(var)][order(-internaciones)]
d$sexo     <- perfil("sexo")
d$edad     <- perfil("grupo_edad")[order(grupo_edad)]
d$raza     <- perfil("raza")
d$caracter <- perfil("caracter")
d$espec    <- perfil("espec_cama")
d$cid_sub  <- perfil("cid_sub")[order(cid_sub)]
d$tipo_dm  <- perfil("tipo_dm")
d$complic_dm <- perfil("complic_dm")
d$uti      <- perfil("uso_uti")
d$desenlace<- perfil("desenlace")
d$tipo_unidad <- perfil("tipo_unidad")
d$nat_jur  <- perfil("nat_jur")
d$procedimientos <- base[, .(internaciones = .N, pct = 100 * .N / nrow(base),
                             costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT)),
                         by = .(proc_rea, proc_nombre)][order(-internaciones)][1:min(15, .N)]
d$edad_resumen <- base[, .(media = mean(edad, na.rm = TRUE), mediana = median(edad, na.rm = TRUE),
                           p25 = quantile(edad, .25, na.rm = TRUE), p75 = quantile(edad, .75, na.rm = TRUE))]

p <- ggplot(base[!is.na(edad)], aes(edad, fill = sexo)) +
  geom_histogram(binwidth = 5, boundary = 0, position = "stack") +
  scale_y_continuous(labels = miles) + scale_fill_manual(values = c(Femenino = "#d0679d", Masculino = AZUL, Ignorado = GRIS)) +
  labs(x = "Edad (años)", y = "Internaciones", fill = NULL, title = "Edad y sexo de los pacientes")
guardar(p, "desc_edad_sexo.png", h = 3.8)

# ---- Costo según características ----------------------------------------------------
caja <- function(var, titulo, top = 12) {
  niv <- base[, .N, by = var][order(-N)][1:min(top, .N)][[var]]
  dd <- base[get(var) %in% niv]
  ggplot(dd, aes(VAL_TOT, reorder(factor(get(var)), VAL_TOT, median))) +
    geom_boxplot(outlier.alpha = .08, outlier.size = .4, fill = "#cfe0f3", color = "grey30") +
    scale_x_log10(labels = reales) + labs(x = "VAL_TOT (escala log)", y = NULL, title = titulo)
}
guardar(caja("uf_hosp", "Costo por estado del hospital", top = 27), "desc_costo_uf.png", h = 6.5)
guardar(caja("caracter", "Costo según carácter de la internación"), "desc_costo_caracter.png", h = 3)
guardar(caja("desenlace", "Costo según desenlace"), "desc_costo_desenlace.png", h = 3)
guardar(caja("tipo_unidad", "Costo según tipo de establecimiento"), "desc_costo_tipo_unidad.png", h = 3.5)
guardar(caja("complic_dm", "Costo según la complicación registrada en el CID (4.º carácter)"), "desc_costo_cid.png", h = 3.5)
guardar(caja("tipo_dm", "Costo según el tipo de diabetes"), "desc_costo_tipo_dm.png", h = 2.8)

base[, uti_lbl := fifelse(uso_uti == 1, "Con UTI", "Sin UTI")]
guardar(caja("uti_lbl", "Costo según uso de UTI"), "desc_costo_uti.png", h = 2.5)
base[, estancia := cut(DIAS_PERM, c(-Inf, 0, 1, 2, 3, 5, 10, Inf),
                       labels = c("0", "1", "2", "3", "4-5", "6-10", "11+"))]
d$estancia <- perfil("estancia")[order(estancia)]
p <- ggplot(base, aes(estancia, VAL_TOT)) +
  geom_boxplot(outlier.alpha = .08, outlier.size = .4, fill = "#cfe0f3", color = "grey30") +
  scale_y_log10(labels = reales) + labs(x = "Días de permanencia", y = "VAL_TOT (log)",
                                         title = "Costo según días de permanencia")
guardar(p, "desc_costo_estancia.png", h = 3.5)

# Hospital: costo medio por hospital vs. volumen
hosp <- base[, .(n = .N, costo_medio = mean(VAL_TOT), camas = camas_total[1]), by = CNES]
# Hospitales con el costo medio más alto (10+ internaciones). No se muestra el
# código CNES: el objetivo es describir el patrón, no señalar establecimientos.
d$hosp_top <- base[, .(n = .N, costo_medio = mean(VAL_TOT), pct_uti = 100 * mean(uso_uti),
                       proc_principal = names(which.max(table(proc_rea))),
                       uf = uf_hosp[1], nat_jur = nat_jur[1], tipo_unidad = tipo_unidad[1]),
                   by = CNES][n >= 10][order(-costo_medio)][1:5][, CNES := NULL][]
d$hospitales <- hosp[, .(n_hospitales = .N, mediana_internaciones = median(n),
                         p90_internaciones = quantile(n, .9),
                         cv_costo_medio_entre_hosp = sd(costo_medio) / mean(costo_medio))]
p <- ggplot(hosp[n >= 10], aes(n, costo_medio)) + geom_point(alpha = .3, color = AZUL) +
  scale_x_log10(labels = miles) + scale_y_log10(labels = reales) +
  labs(x = "Internaciones por la enfermedad en el hospital (log)", y = "Costo medio (log)",
       title = "Costo medio por hospital según su volumen (hospitales con 10+ internaciones)")
guardar(p, "desc_costo_hospital.png", h = 3.8)

saveRDS(d, file.path(DIR_RES, "descriptivo.rds"))
msg("Descriptivo listo.")
