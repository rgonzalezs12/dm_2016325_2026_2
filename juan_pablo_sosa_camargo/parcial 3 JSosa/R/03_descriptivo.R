# =============================================================================
# 03_descriptivo.R — Análisis descriptivo de la población de estudio
# Entrada: data/dengue_limpio.rds      Salida: output/figuras, output/tablas
# =============================================================================

source("R/00_utils.R")
suppressPackageStartupMessages({ library(ggplot2); library(scales) })

dir.create("output/figuras", recursive = TRUE, showWarnings = FALSE)
tab <- function(x, nombre) fwrite(x, file.path("output/tablas", paste0(nombre, ".csv")))
fig <- function(p, nombre, w = 8, h = 4.5)
  ggsave(file.path("output/figuras", paste0(nombre, ".png")), p, width = w,
         height = h, dpi = 150, bg = "white")

AZUL <- "#257de0"; NARANJA <- "#f47230"; AQUA <- "#00b894"
theme_set(theme_minimal(base_size = 11) +
            theme(panel.grid.minor = element_blank(),
                  panel.grid.major = element_line(color = "#e6e6e6", linewidth = .3),
                  plot.title = element_text(face = "bold"),
                  plot.title.position = "plot",
                  axis.title = element_text(color = "#666666")))
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
miles  <- label_number(big.mark = ".", decimal.mark = ",")

d <- readRDS("data/dengue_limpio.rds")

# --- 1. Internaciones por año, mes, estado y región ---------------------------
por_mes <- d[, .N, by = .(periodo = as.IDate(sprintf("%d-%02d-01", anio_cmpt, mes_cmpt)))][order(periodo)]
tab(d[, .N, by = anio_cmpt], "n_por_anio")
tab(por_mes, "n_por_mes")
fig(ggplot(por_mes, aes(periodo, N)) +
      geom_col(fill = AZUL, width = 25) +
      scale_y_continuous(labels = miles) +
      scale_x_date(date_labels = "%b\n%Y", date_breaks = "3 months") +
      labs(title = "Internaciones por dengue por mes de competencia",
           subtitle = "La epidemia de 2024 concentra la mayoría de casos entre febrero y mayo",
           x = NULL, y = "Internaciones"), "n_por_mes")

por_uf <- d[, .(N = .N, costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT),
                costo_total = sum(VAL_TOT)), by = .(region_hosp, uf_hosp)][order(-N)]
tab(por_uf, "n_costo_por_uf")
fig(ggplot(por_uf, aes(N, reorder(uf_hosp, N))) +
      geom_col(fill = AZUL, width = .7) +
      facet_grid(region_hosp ~ ., scales = "free_y", space = "free_y") +
      scale_x_continuous(labels = miles) +
      labs(title = "Internaciones por dengue según estado del hospital",
           x = "Internaciones (2024–2025)", y = NULL) +
      theme(strip.text.y = element_text(angle = 0, hjust = 0)), "n_por_uf", h = 7)
tab(d[, .(N = .N, pct = round(100 * .N / nrow(d), 1), costo_medio = mean(VAL_TOT)),
      by = region_hosp][order(-N)], "n_por_region")

# --- 2. Distribución de VAL_TOT ------------------------------------------------
v <- d$VAL_TOT
asim <- function(x) mean((x - mean(x))^3) / sd(x)^3
curt <- function(x) mean((x - mean(x))^4) / sd(x)^4 - 3
resumen <- data.table(
  n = length(v), media = mean(v), mediana = median(v), desv_est = sd(v),
  cv = sd(v) / mean(v), min = min(v), p01 = quantile(v, .01), p25 = quantile(v, .25),
  p75 = quantile(v, .75), p95 = quantile(v, .95), p99 = quantile(v, .99),
  p999 = quantile(v, .999), max = max(v), asimetria = asim(v), curtosis = curt(v),
  asimetria_log = asim(log(v)), n_extremos = sum(d$extremo),
  pct_costo_extremos = 100 * sum(v[d$extremo]) / sum(v))
tab(resumen, "resumen_val_tot")

fig(ggplot(d, aes(VAL_TOT)) +
      geom_histogram(bins = 80, fill = AZUL, color = "white", linewidth = .1) +
      scale_x_log10(labels = reales) + scale_y_continuous(labels = miles) +
      labs(title = "Distribución del costo por internación (escala log)",
           subtitle = "Concentración en el valor fijo SIGTAP del tratamiento clínico y cola larga a la derecha",
           x = "VAL_TOT", y = "Internaciones"), "hist_val_tot")

# --- 3. Distribución por sexo, edad, raza, carácter y especialidad ------------
perfil_cat <- function(var) {
  x <- d[, .(N = .N, costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT)),
         by = c(var)][order(-N)]
  x[, pct := round(100 * N / sum(N), 1)]
  setnames(x, var, "categoria"); x[, variable := var][]
}
cats <- c("sexo", "grupo_edad", "raza", "car_int", "espec", "cid3", "desenlace",
          "uso_uci", "complejidad", "nat_jur", "gestion", "proc_rea", "cap_diag_sec",
          "fuera_mun")
perfiles <- rbindlist(lapply(cats, function(v) perfil_cat(v)[, categoria := as.character(categoria)]))
tab(perfiles, "perfil_categoricas")

fig(ggplot(d, aes(edad)) +
      geom_histogram(binwidth = 2, fill = AZUL, color = "white", linewidth = .1) +
      facet_wrap(~sexo, ncol = 1) + scale_y_continuous(labels = miles) +
      labs(title = "Edad de los pacientes internados por dengue",
           x = "Edad (años)", y = "Internaciones"), "edad_sexo", h = 5)

barras <- perfiles[variable %in% c("raza", "car_int", "espec", "grupo_edad")]
barras[, variable := c(raza = "Raza o color", car_int = "Carácter de la internación",
                       espec = "Especialidad de la cama", grupo_edad = "Grupo de edad")[variable]]
barras[, orden := fifelse(variable == "Grupo de edad",
                         -match(categoria, levels(d$grupo_edad)), pct)]
fig(ggplot(barras[pct >= .1], aes(pct, reorder(paste(variable, categoria, sep = "__"), orden))) +
      scale_y_discrete(labels = function(x) sub(".*__", "", x)) +
      geom_col(fill = AZUL, width = .7) +
      geom_text(aes(label = paste0(pct, " %")), hjust = -.1, size = 3, color = "#191919") +
      facet_wrap(~variable, scales = "free") +
      scale_x_continuous(expand = expansion(mult = c(0, .3))) +
      labs(title = "Composición de la población de estudio", x = "% de internaciones", y = NULL),
    "composicion", w = 9, h = 6)

# --- 4. Costo según estado, hospital, UCI, estancia y desenlace ---------------
fig(ggplot(d, aes(VAL_TOT, reorder(uf_hosp, VAL_TOT, median))) +
      geom_boxplot(fill = "#cfe2f9", color = AZUL, outlier.size = .3,
                   outlier.alpha = .2, linewidth = .3) +
      scale_x_log10(labels = reales) +
      labs(title = "Costo por internación según estado del hospital",
           x = "VAL_TOT (escala log)", y = NULL), "costo_por_uf", h = 7)

hosp <- d[, .(N = .N, costo_medio = mean(VAL_TOT), costo_mediano = median(VAL_TOT),
              pct_uci = 100 * mean(uso_uci)), by = CNES][N >= 30]
tab(hosp[order(-N)][1:min(50, .N)], "top_hospitales")
fig(ggplot(hosp, aes(N, costo_medio)) +
      geom_point(color = AZUL, alpha = .4, size = 1.5) +
      scale_x_log10(labels = miles) + scale_y_log10(labels = reales) +
      labs(title = "Costo medio por hospital frente a su volumen de casos de dengue",
           subtitle = "Hospitales con 30 o más internaciones",
           x = "Internaciones por dengue del hospital", y = "Costo medio"), "costo_por_hospital")

fig(ggplot(d, aes(ifelse(uso_uci, "Con UCI", "Sin UCI"), VAL_TOT)) +
      geom_boxplot(fill = "#cfe2f9", color = AZUL, outlier.alpha = .2,
                   outlier.size = .3, width = .5) +
      scale_y_log10(labels = reales) +
      labs(title = "Costo según uso de UCI", x = NULL, y = "VAL_TOT (escala log)"),
    "costo_uci", w = 5, h = 4.5)

est <- d[, .(N = .N, costo_mediano = median(VAL_TOT), p25 = quantile(VAL_TOT, .25),
             p75 = quantile(VAL_TOT, .75)), by = .(dias = pmin(dias_perm, 20))][order(dias)]
tab(est, "costo_por_dias")
fig(ggplot(est, aes(dias, costo_mediano)) +
      geom_ribbon(aes(ymin = p25, ymax = p75), fill = AZUL, alpha = .15) +
      geom_line(color = AZUL, linewidth = .7) + geom_point(color = AZUL, size = 2) +
      scale_y_continuous(labels = reales) +
      labs(title = "Costo mediano según días de permanencia",
           subtitle = "Banda: rango intercuartílico. 20 = 20 días o más",
           x = "Días de permanencia", y = "VAL_TOT"), "costo_por_dias")

fig(ggplot(d, aes(VAL_TOT, reorder(desenlace, VAL_TOT, median))) +
      geom_boxplot(fill = "#cfe2f9", color = AZUL, outlier.alpha = .2,
                   outlier.size = .3, linewidth = .3) +
      scale_x_log10(labels = reales) +
      labs(title = "Costo según desenlace de la internación",
           x = "VAL_TOT (escala log)", y = NULL), "costo_desenlace", h = 4)

# --- 5. Valores faltantes ------------------------------------------------------
vars_modelo <- c("edad","sexo","raza","car_int","espec","cid4","proc_solic","proc_rea",
                 "dias_perm","dias_uci","uso_uci","desenlace","muerte","complejidad",
                 "nat_jur","gestion","uf_hosp","region_hosp","fuera_mun","cap_diag_sec",
                 "camas_total","camas_uci","tipo_unidad","pob_mun_res","pob_mun_hosp",
                 "vol_hosp")
vars_modelo <- intersect(vars_modelo, names(d))
falt <- data.table(variable = vars_modelo,
                   pct_faltante = sapply(vars_modelo, function(v) {
                     x <- d[[v]]
                     100 * mean(is.na(x) | (is.character(x) & x %in% c("Sin información", "")))
                   }))[order(-pct_faltante)]
tab(falt, "faltantes")
fig(ggplot(falt, aes(pct_faltante, reorder(variable, pct_faltante))) +
      geom_col(fill = AZUL, width = .7) +
      geom_text(aes(label = sprintf("%.1f %%", pct_faltante)), hjust = -.1, size = 3) +
      scale_x_continuous(expand = expansion(mult = c(0, .2))) +
      labs(title = "Porcentaje de valores faltantes o 'sin información'",
           x = "%", y = NULL), "faltantes", h = 6)

# --- 6. Estadísticas resumen usadas en el texto del informe ----------------------
stats <- list(
  ds = d[, .(pct_uci = 100 * mean(uso_uci), med_uci = median(VAL_TOT[uso_uci]),
             med_no = median(VAL_TOT[!uso_uci]),
             gasto_uci = 100 * sum(VAL_TOT[uso_uci]) / sum(VAL_TOT),
             pct_obito = 100 * mean(muerte), edad_med = median(edad),
             pct_fem = 100 * mean(sexo == "Femenino"), dias_med = median(dias_perm),
             pct_fuera = 100 * mean(fuera_mun), pct_cambio = 100 * mean(cambio_proc),
             pct_2024 = 100 * mean(anio_cmpt == 2024), pct_ped = 100 * mean(edad < 15),
             gasto_total = sum(VAL_TOT), n_a91 = sum(cid3 == "A91"))],
  a91 = d[, .(media = mean(VAL_TOT), uci = 100 * mean(uso_uci)), keyby = cid3],
  ob  = d[, .(media = mean(VAL_TOT)), keyby = desenlace])
saveRDS(stats, "output/tablas/stats_descriptivas.rds")

cat("Descriptivo listo.\n")
