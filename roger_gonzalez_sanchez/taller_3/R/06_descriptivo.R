# =============================================================================
# 06_descriptivo.R
# Análisis descriptivo de la población de estudio (sección 4.4).
# Produce figuras en outputs/figuras/ y tablas en outputs/tablas/.
# =============================================================================

source("R/00_configuracion.R")
message("== 06 Análisis descriptivo ==")

base <- arrow::read_parquet(file.path(DIR_PROCESADOS, "base_modelo.parquet"))
ORDEN_REGION <- c("Norte", "Nordeste", "Sudeste", "Sur", "Centro-Oeste")

resumir_costo <- function(df) {
  df |>
    summarise(n = n(),
              media = mean(VAL_TOT),
              mediana = median(VAL_TOT),
              p90 = quantile(VAL_TOT, 0.9),
              costo_total = sum(VAL_TOT),
              .groups = "drop") |>
    mutate(pct = 100 * n / sum(n))
}

# ---- 1. Número de internaciones -------------------------------------------------
tab_anio <- base |> group_by(anio_cmpt) |> resumir_costo()
guardar_tab(tab_anio, "desc_por_anio")

serie <- base |>
  count(anio_cmpt, mes_cmpt) |>
  mutate(periodo = as.Date(sprintf("%d-%02d-01", anio_cmpt, mes_cmpt)))
p_serie <- ggplot(serie, aes(periodo, n)) +
  geom_line(color = "#1f4e79") +
  geom_point(color = "#1f4e79") +
  scale_y_continuous(labels = eje_num, limits = c(0, NA)) +
  scale_x_date(date_breaks = "2 months", date_labels = "%Y-%m") +
  labs(title = "Internaciones por hiperplasia de próstata por mes de competencia",
       x = NULL, y = "Internaciones") +
  tema_taller() +
  theme(axis.text.x = element_text(angle = 45, hjust = 1))
guardar_fig(p_serie, "desc_serie_mensual")

tab_uf <- base |>
  group_by(region_hosp, uf_hosp) |>
  resumir_costo() |>
  arrange(desc(n))
guardar_tab(tab_uf, "desc_por_uf")

tab_region <- base |> group_by(region_hosp) |> resumir_costo() |> arrange(desc(n))
guardar_tab(tab_region, "desc_por_region")

p_uf <- tab_uf |>
  mutate(uf_hosp = fct_reorder(uf_hosp, n),
         region_hosp = factor(region_hosp, levels = ORDEN_REGION)) |>
  ggplot(aes(n, uf_hosp, fill = region_hosp)) +
  geom_col() +
  scale_x_continuous(labels = eje_num) +
  labs(title = "Internaciones por estado del hospital (2024-2025)",
       x = "Internaciones", y = NULL, fill = "Región") +
  tema_taller()
guardar_fig(p_uf, "desc_por_uf", ancho = 8, alto = 7)

# ---- 2. Distribución de VAL_TOT ------------------------------------------------------
q <- quantile(base$VAL_TOT, c(0.01, 0.05, 0.25, 0.5, 0.75, 0.95, 0.99))
tab_costo <- tibble(
  estadistico = c("Internaciones", "Media", "Mediana", "Desviación estándar",
                  "Coeficiente de variación (%)", "Rango intercuartílico", "Mínimo",
                  "Percentil 1", "Percentil 5", "Percentil 25", "Percentil 75",
                  "Percentil 95", "Percentil 99", "Máximo", "Asimetría",
                  "Curtosis (exceso)", "Costo total"),
  valor = c(nrow(base), mean(base$VAL_TOT), median(base$VAL_TOT), sd(base$VAL_TOT),
            100 * sd(base$VAL_TOT) / mean(base$VAL_TOT), q[["75%"]] - q[["25%"]],
            min(base$VAL_TOT), q[["1%"]], q[["5%"]], q[["25%"]], q[["75%"]],
            q[["95%"]], q[["99%"]], max(base$VAL_TOT), asimetria(base$VAL_TOT),
            curtosis_exceso(base$VAL_TOT), sum(base$VAL_TOT))
)
guardar_tab(tab_costo, "desc_val_tot")

p_hist <- ggplot(base, aes(VAL_TOT)) +
  geom_histogram(bins = 80, fill = "#1f4e79", color = "white", linewidth = 0.1) +
  geom_vline(xintercept = median(base$VAL_TOT), linetype = "dashed", color = "#c00000") +
  geom_vline(xintercept = mean(base$VAL_TOT), linetype = "dotted", color = "#c00000") +
  scale_x_log10(labels = eje_rs) +
  scale_y_continuous(labels = eje_num) +
  labs(title = "Distribución del costo por internación (escala logarítmica)",
       subtitle = "Línea discontinua = mediana; punteada = media",
       x = "VAL_TOT", y = "Internaciones") +
  tema_taller()
guardar_fig(p_hist, "desc_hist_val_tot")

# ---- 3. Distribución por características del paciente y de la internación ------------
dist_cat <- function(var, etiqueta) {
  base |>
    mutate(categoria = as.character(.data[[var]])) |>
    group_by(categoria) |>
    resumir_costo() |>
    mutate(variable = etiqueta) |>
    arrange(desc(n))
}
tab_dist <- bind_rows(
  dist_cat("sexo", "Sexo"),
  dist_cat("grupo_edad", "Grupo de edad"),
  dist_cat("raza_cor", "Raza o color"),
  dist_cat("car_int", "Carácter de la internación"),
  dist_cat("espec", "Especialidad de la cama"),
  dist_cat("nat_jur_grupo", "Naturaleza jurídica del hospital"),
  dist_cat("obito", "Desenlace"),
  dist_cat("cobranca_grupo", "Motivo de salida")
) |>
  select(variable, categoria, n, pct, media, mediana, p90)
guardar_tab(tab_dist, "desc_distribuciones")

p_edad <- ggplot(base, aes(edad_anios)) +
  geom_histogram(binwidth = 2, fill = "#1f4e79", color = "white") +
  scale_y_continuous(labels = eje_num) +
  labs(title = "Edad de los pacientes", x = "Edad (años)", y = "Internaciones") +
  tema_taller()
guardar_fig(p_edad, "desc_edad", ancho = 7, alto = 4)

# ---- 4. Costo según estado, hospital, UCI, estancia y desenlace ----------------------
caja_costo <- function(df, x, titulo, etiqueta_x) {
  ggplot(df, aes(.data[[x]], VAL_TOT)) +
    geom_boxplot(outlier.alpha = 0.15, outlier.size = 0.6, fill = "#9dc3e6") +
    scale_y_log10(labels = eje_rs) +
    labs(title = titulo, x = etiqueta_x, y = "VAL_TOT (escala log)") +
    tema_taller()
}

p_costo_uf <- base |>
  mutate(uf_hosp = fct_reorder(uf_hosp, VAL_TOT, .fun = median)) |>
  caja_costo("uf_hosp", "Costo por estado del hospital (ordenado por mediana)", NULL) +
  theme(axis.text.x = element_text(angle = 90, vjust = 0.5))
guardar_fig(p_costo_uf, "desc_costo_uf", ancho = 10, alto = 5)

tab_uci <- base |>
  mutate(uci = if_else(uso_uci == 1, "Con UCI", "Sin UCI")) |>
  group_by(uci) |>
  resumir_costo()
guardar_tab(tab_uci, "desc_costo_uci")
p_costo_uci <- base |>
  mutate(uci = if_else(uso_uci == 1, "Con UCI", "Sin UCI")) |>
  caja_costo("uci", "Costo según uso de UCI", NULL)
guardar_fig(p_costo_uci, "desc_costo_uci", ancho = 6, alto = 4.5)

base <- base |>
  mutate(estancia_grupo = cut(estancia_dias, c(-Inf, 0, 1, 2, 3, 5, 10, 20, Inf),
                              labels = c("0", "1", "2", "3", "4-5", "6-10", "11-20", ">20")))
tab_estancia <- base |> group_by(estancia_grupo) |> resumir_costo()
guardar_tab(tab_estancia, "desc_costo_estancia")
p_costo_est <- caja_costo(base, "estancia_grupo", "Costo según días de estancia", "Días de estancia")
guardar_fig(p_costo_est, "desc_costo_estancia", ancho = 8, alto = 4.5)

p_costo_des <- caja_costo(base, "cobranca_grupo", "Costo según motivo de salida", NULL)
guardar_fig(p_costo_des, "desc_costo_desenlace", ancho = 8, alto = 4.5)

# Procedimientos realizados más frecuentes.
tab_proc <- base |>
  group_by(proc_rea, proc_rea_etiqueta) |>
  resumir_costo() |>
  arrange(desc(n)) |>
  mutate(pct_acumulado = cumsum(pct))
guardar_tab(tab_proc, "desc_costo_procedimiento")
top_proc <- head(tab_proc$proc_rea, 10)
p_costo_proc <- base |>
  filter(proc_rea %in% top_proc) |>
  mutate(proc = fct_reorder(proc_rea_etiqueta, VAL_TOT, .fun = median)) |>
  ggplot(aes(VAL_TOT, proc)) +
  geom_boxplot(outlier.alpha = 0.15, outlier.size = 0.6, fill = "#9dc3e6") +
  scale_x_log10(labels = eje_rs) +
  labs(title = "Costo de los 10 procedimientos realizados más frecuentes",
       x = "VAL_TOT (escala log)", y = NULL) +
  tema_taller()
guardar_fig(p_costo_proc, "desc_costo_procedimiento", ancho = 9, alto = 5)

# Hospitales: dispersión entre hospitales con al menos 30 internaciones.
tab_hosp <- base |>
  group_by(cnes, uf_hosp, nat_jur_grupo) |>
  resumir_costo() |>
  arrange(desc(n))
guardar_tab(head(tab_hosp, 20), "desc_top_hospitales")
hosp30 <- tab_hosp |> filter(n >= 30)
p_hosp <- ggplot(hosp30, aes(n, mediana, color = nat_jur_grupo)) +
  geom_point(alpha = 0.6) +
  scale_x_log10(labels = eje_num) +
  scale_y_log10(labels = eje_rs) +
  labs(title = "Costo mediano por hospital (hospitales con >= 30 internaciones)",
       x = "Internaciones del hospital (escala log)", y = "Costo mediano (escala log)",
       color = NULL) +
  tema_taller()
guardar_fig(p_hosp, "desc_costo_hospital", ancho = 8, alto = 5)

# ---- 5. Valores faltantes ---------------------------------------------------------------
vars_faltantes <- intersect(c(FEATURES_ALTA, "VAL_TOT"), names(base))
tab_na <- tibble(
  variable = vars_faltantes,
  pct_faltante = vapply(vars_faltantes, function(v) {
    x <- base[[v]]
    100 * mean(is.na(x) | (is.character(x) & x %in% c("Sin información", "Sin información en CNES")))
  }, numeric(1))
) |>
  arrange(desc(pct_faltante))
guardar_tab(tab_na, "desc_faltantes")
p_na <- tab_na |>
  filter(pct_faltante > 0) |>
  mutate(variable = fct_reorder(variable, pct_faltante)) |>
  ggplot(aes(pct_faltante, variable)) +
  geom_col(fill = "#c55a11") +
  labs(title = "Porcentaje de faltantes o 'sin información' por variable",
       x = "% de internaciones", y = NULL) +
  tema_taller()
guardar_fig(p_na, "desc_faltantes", ancho = 8, alto = 5)

# ---- Resumen para el informe ---------------------------------------------------------------
guardar_resumen(list(
  n = nrow(base),
  n_por_anio = tab_anio,
  media = mean(base$VAL_TOT),
  mediana = median(base$VAL_TOT),
  sd = sd(base$VAL_TOT),
  cv = 100 * sd(base$VAL_TOT) / mean(base$VAL_TOT),
  asimetria = asimetria(base$VAL_TOT),
  p95 = q[["95%"]],
  p99 = q[["99%"]],
  maximo = max(base$VAL_TOT),
  costo_total = sum(base$VAL_TOT),
  edad_mediana = median(base$edad_anios),
  pct_electiva = 100 * mean(base$car_int == "Electiva"),
  pct_uci = 100 * mean(base$uso_uci == 1),
  media_uci = mean(base$VAL_TOT[base$uso_uci == 1]),
  media_sin_uci = mean(base$VAL_TOT[base$uso_uci == 0]),
  pct_obito = 100 * mean(base$morte == 1),
  estancia_mediana = median(base$estancia_dias),
  top_uf = tab_uf$uf_hosp[1],
  pct_top_uf = tab_uf$pct[1],
  top_region = tab_region$region_hosp[1],
  pct_top_region = tab_region$pct[1],
  top_proc = tab_proc$proc_rea_etiqueta[1],
  pct_top_proc = tab_proc$pct[1],
  n_proc_80 = sum(tab_proc$pct_acumulado < 80) + 1,
  n_hosp = nrow(tab_hosp),
  n_hosp30 = nrow(hosp30),
  rango_mediana_hosp30 = range(hosp30$mediana)
), "descriptivo")

message("Descriptivo: listo.")
