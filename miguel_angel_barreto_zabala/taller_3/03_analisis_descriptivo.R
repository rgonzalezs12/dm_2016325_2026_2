# ==============================================================================
# Taller 3 - Mineria de Datos (2016325)
# Script 03: Analisis descriptivo completo (EDA) de las internaciones por
#            Leiomioma del utero (D25) en el SUS de Brasil (2024-2025)
# ==============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(dplyr)
  library(ggplot2)
  library(scales)
  library(patchwork)
  library(moments)
})

get_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/")))
  }
  return(getwd())
}

BASE_DIR    <- get_script_dir()
DATA_DIR    <- file.path(BASE_DIR, "data")
OUT_TAB_DIR <- file.path(BASE_DIR, "output", "tablas")
OUT_FIG_DIR <- file.path(BASE_DIR, "output", "figuras")
dir.create(OUT_TAB_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG_DIR, recursive = TRUE, showWarnings = FALSE)

# Paleta sobria y tema unificado para todo el informe
PAL_REGION <- c(
  "Sudeste"      = "#1B4F72",
  "Nordeste"     = "#D35400",
  "Sur"          = "#1E8449",
  "Centro-Oeste" = "#7D3C98",
  "Norte"        = "#B7950B"
)

tema_taller <- function(base_size = 11) {
  theme_minimal(base_size = base_size) +
    theme(
      plot.title       = element_text(face = "bold", size = base_size + 2, color = "#1C2833"),
      plot.subtitle    = element_text(size = base_size - 0.5, color = "#566573", margin = margin(b = 8)),
      plot.caption     = element_text(size = base_size - 2.5, color = "#7F8C8D", hjust = 0),
      panel.grid.minor = element_blank(),
      strip.text       = element_text(face = "bold", color = "#1C2833"),
      legend.position  = "bottom"
    )
}

fmt_brl <- label_number(prefix = "R$ ", big.mark = ".", decimal.mark = ",", accuracy = 1)
fmt_int <- label_number(big.mark = ".", decimal.mark = ",", accuracy = 1)

# ==============================================================================
# 1. CARGA DE DATOS LIMPIOS Y AUDITORIA DE DESCARGA
# ==============================================================================
dt <- as.data.table(readRDS(file.path(DATA_DIR, "sih_d25_limpio.rds")))
aud_desc <- fread(file.path(OUT_TAB_DIR, "auditoria_descarga_27uf_24m.csv"))

cat(sprintf("Cargados %s registros limpios para EDA.\n", format(nrow(dt), big.mark = ",")))

# ==============================================================================
# 2. TABLAS DESCRIPTIVAS (Seccion 4.4)
# ==============================================================================

# 2.1 Resumen global de VAL_TOT (tendencia central, dispersion, asimetria, extremos)
x <- dt$VAL_TOT
q <- quantile(x, probs = c(0, 0.01, 0.05, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99, 0.999, 1), na.rm = TRUE)
res_val <- data.table(
  estadistico = c(
    "N internaciones", "Costo total acumulado (R$)", "Media (R$)", "Mediana (R$)",
    "Desviacion estandar (R$)", "Rango intercuartilico IQR (R$)",
    "Coeficiente de variacion (%)", "Asimetria (skewness)", "Curtosis",
    "Minimo (R$)", "Percentil 5 (R$)", "Percentil 25 (R$)",
    "Percentil 75 (R$)", "Percentil 95 (R$)", "Percentil 99 (R$)",
    "Percentil 99.9 (R$)", "Maximo (R$)"
  ),
  valor = c(
    nrow(dt), sum(x), mean(x), median(x), sd(x), IQR(x),
    100 * sd(x) / mean(x), moments::skewness(x), moments::kurtosis(x),
    q["0%"], q["5%"], q["25%"], q["75%"], q["95%"], q["99%"], q["99.9%"], q["100%"]
  )
)
res_val[, valor := round(valor, 2)]
fwrite(res_val, file.path(OUT_TAB_DIR, "eda_distribucion_val_tot.csv"))
print(res_val)

# 2.2 Internaciones y costos por anio y mes
eda_mes <- dt[, .(
  n = .N,
  costo_total = sum(VAL_TOT),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  p90 = round(quantile(VAL_TOT, 0.90), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2)
), by = .(ANO_CMPT, MES_CMPT)]
setorder(eda_mes, ANO_CMPT, MES_CMPT)
fwrite(eda_mes, file.path(OUT_TAB_DIR, "eda_por_anio_mes.csv"))

eda_anio <- dt[, .(
  n = .N,
  costo_total = round(sum(VAL_TOT), 2),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  sd = round(sd(VAL_TOT), 2),
  dias_perm_media = round(mean(DIAS_PERM, na.rm = TRUE), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2)
), by = ANO_CMPT]
fwrite(eda_anio, file.path(OUT_TAB_DIR, "eda_por_anio.csv"))

# 2.3 Internaciones y costos por region y por estado (UF)
eda_region <- dt[, .(
  n = .N,
  pct_n = round(100 * .N / nrow(dt), 2),
  costo_total = round(sum(VAL_TOT), 2),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  dias_perm_media = round(mean(DIAS_PERM, na.rm = TRUE), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2),
  pct_urgencia = round(100 * mean(CAR_INT_DESC == "Urgencia"), 2)
), by = REGION_HOSP]
setorder(eda_region, -n)
fwrite(eda_region, file.path(OUT_TAB_DIR, "eda_por_region.csv"))

eda_uf <- dt[, .(
  n = .N,
  pct_n = round(100 * .N / nrow(dt), 2),
  n_hospitales = uniqueN(CNES),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  p95 = round(quantile(VAL_TOT, 0.95), 2),
  dias_perm_media = round(mean(DIAS_PERM, na.rm = TRUE), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2)
), by = .(UF_HOSP, REGION_HOSP)]
setorder(eda_uf, -mediana)
fwrite(eda_uf, file.path(OUT_TAB_DIR, "eda_por_estado.csv"))

# 2.4 Distribuciones demograficas y clinicas: edad, raza, caracter, especialidad, subtipo D25, procedimiento
resumir_grupo <- function(col_name) {
  out <- dt[, .(
    n = .N,
    pct_n = round(100 * .N / nrow(dt), 2),
    media = round(mean(VAL_TOT), 2),
    mediana = round(median(VAL_TOT), 2),
    iqr = round(IQR(VAL_TOT), 2),
    dias_perm_media = round(mean(DIAS_PERM, na.rm = TRUE), 2),
    pct_uti = round(100 * mean(USO_UTI == 1), 2)
  ), by = col_name]
  setnames(out, col_name, "categoria")
  out[, variable := col_name]
  setorder(out, -n)
  out
}

eda_grupos <- rbindlist(list(
  resumir_grupo("GRUPO_EDAD"),
  resumir_grupo("RACA_COR_DESC"),
  resumir_grupo("CAR_INT_DESC"),
  resumir_grupo("ESPEC_DESC"),
  resumir_grupo("SUBTIPO_D25"),
  resumir_grupo("GRUPO_PROC_REA"),
  resumir_grupo("DESENLACE_DESC"),
  resumir_grupo("NAT_JUR_GRUPO"),
  resumir_grupo("COMPLEX_DESC"),
  resumir_grupo("FINANC_DESC"),
  resumir_grupo("FAEC_TP_DESC"),
  resumir_grupo("CNES_TIPO_UNID")
))
fwrite(eda_grupos, file.path(OUT_TAB_DIR, "eda_por_grupos_clinicos.csv"))

# 2.5 Costo segun uso de UCI y segun dias de permanencia
eda_uci <- dt[, .(
  n = .N,
  pct_n = round(100 * .N / nrow(dt), 3),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  p95 = round(quantile(VAL_TOT, 0.95), 2),
  dias_perm_media = round(mean(DIAS_PERM, na.rm = TRUE), 2),
  dias_uti_media = round(mean(UTI_MES_TO, na.rm = TRUE), 2)
), by = .(USO_UTI = fifelse(USO_UTI == 1, "Con UCI", "Sin UCI"))]
fwrite(eda_uci, file.path(OUT_TAB_DIR, "eda_por_uci.csv"))

dt[, TRAMO_DIAS := cut(
  DIAS_PERM,
  breaks = c(-Inf, 1, 2, 3, 5, 10, Inf),
  labels = c("0-1 dia", "2 dias", "3 dias", "4-5 dias", "6-10 dias", "11+ dias"),
  right = TRUE
)]
eda_dias <- dt[, .(
  n = .N,
  pct_n = round(100 * .N / nrow(dt), 2),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2)
), by = TRAMO_DIAS]
setorder(eda_dias, TRAMO_DIAS)
fwrite(eda_dias, file.path(OUT_TAB_DIR, "eda_por_dias_perm.csv"))

# 2.6 Variabilidad del costo entre hospitales (CNES con >= 30 internaciones)
eda_hosp <- dt[, .(
  n = .N,
  uf = UF_HOSP[1],
  region = REGION_HOSP[1],
  tipo_cnes = CNES_TIPO_UNID[1],
  ensenanza = CNES_ES_ENSENANZA[1],
  leitos_tot = median(CNES_LEITOS_TOT, na.rm = TRUE),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  pct_uti = round(100 * mean(USO_UTI == 1), 2)
), by = CNES]
setorder(eda_hosp, -n)
fwrite(eda_hosp, file.path(OUT_TAB_DIR, "eda_por_hospital_cnes.csv"))

# Resumen de variabilidad entre hospitales con volumen >= 30
hosp_30 <- eda_hosp[n >= 30]
res_hosp <- data.table(
  indicador = c(
    "Total hospitales CNES con casos D25",
    "Hospitales con >= 30 internaciones",
    "Mediana de costo por hospital - P10 (R$)",
    "Mediana de costo por hospital - P50 (R$)",
    "Mediana de costo por hospital - P90 (R$)",
    "Media de costo por hospital - P10 (R$)",
    "Media de costo por hospital - P90 (R$)"
  ),
  valor = round(c(
    nrow(eda_hosp), nrow(hosp_30),
    quantile(hosp_30$mediana, 0.10), quantile(hosp_30$mediana, 0.50),
    quantile(hosp_30$mediana, 0.90), quantile(hosp_30$media, 0.10),
    quantile(hosp_30$media, 0.90)
  ), 2)
)
fwrite(res_hosp, file.path(OUT_TAB_DIR, "eda_resumen_hospitales.csv"))

# 2.7 Analisis de valores faltantes en variables clave (incluyendo "Sin informacion")
vars_na_check <- c(
  "VAL_TOT", "EDAD_ANIOS", "RACA_COR_DESC", "CAR_INT_DESC", "ESPEC_DESC",
  "SUBTIPO_D25", "PROC_REA", "PROC_SOLIC", "DIAS_PERM", "UTI_MES_TO",
  "DESENLACE_DESC", "NAT_JUR_GRUPO", "COMPLEX_DESC", "UF_HOSP",
  "DIST_HOSP_KM", "POB_MUNIC_HOSP", "CNES_TIPO_UNID",
  "CNES_LEITOS_TOT", "CNES_LEITOS_UTI", "TIENE_DIAGSEC"
)
vars_na_check <- intersect(vars_na_check, names(dt))
eda_na <- rbindlist(lapply(vars_na_check, function(v) {
  val <- dt[[v]]
  n_na <- sum(is.na(val))
  n_sin_info <- if (is.character(val) || is.factor(val)) {
    sum(as.character(val) %in% c("Sin informacion", "Sin registro CNES", "Otra/Sin informacion"), na.rm = TRUE)
  } else 0L
  data.table(
    variable = v,
    n_na = n_na,
    pct_na = round(100 * n_na / nrow(dt), 2),
    n_sin_info = n_sin_info,
    pct_sin_info = round(100 * n_sin_info / nrow(dt), 2),
    pct_faltante_total = round(100 * (n_na + n_sin_info) / nrow(dt), 2)
  )
}))
setorder(eda_na, -pct_faltante_total)
fwrite(eda_na, file.path(OUT_TAB_DIR, "eda_valores_faltantes.csv"))

# ==============================================================================
# 3. FIGURAS DE ALTA RESOLUCION PARA EL INFORME
# ==============================================================================
cat("\nGenerando figuras EDA en output/figuras/...\n")

# --- FIG 1: Completitud 27 UFs x 24 meses ---
aud_plot <- copy(aud_desc)
aud_plot[, periodo := sprintf("%d-%02d", anio, mes)]
uf_ord <- aud_plot[, .(tot = sum(n_d25, na.rm = TRUE)), by = uf][order(tot), uf]
aud_plot[, uf := factor(uf, levels = uf_ord)]

p1 <- ggplot(aud_plot, aes(x = periodo, y = uf, fill = n_d25)) +
  geom_tile(color = "white", linewidth = 0.25) +
  scale_fill_viridis_c(option = "mako", direction = -1, trans = "sqrt",
                       breaks = c(100, 500, 1000, 1500),
                       labels = fmt_int, name = "Casos D25/mes",
                       guide = guide_colorbar(barwidth = 15, barheight = 0.7)) +
  labs(
    title = "Cobertura completa de la descarga SIH-RD: 27 estados x 24 meses (2024-2025)",
    subtitle = sprintf("648 de 648 archivos procesados (100%%) | Total casos crudos D25: %s",
                       trimws(format(sum(aud_plot$n_d25, na.rm = TRUE), big.mark = ".", decimal.mark = ","))),
    x = "Mes de competencia", y = "Estado (UF)",
    caption = "Fuente: Elaboracion propia a partir de microdatos SIH-RD / DATASUS (2024-2025)."
  ) +
  tema_taller(10) +
  theme(axis.text.x = element_text(angle = 45, hjust = 1, size = 8))

ggsave(file.path(OUT_FIG_DIR, "fig01_completitud_descarga.png"), p1,
       width = 11, height = 7, dpi = 180, bg = "white")

# --- FIG 2: Evolucion mensual por macro-region ---
mes_reg <- dt[, .(n = .N), by = .(ANO_CMPT, MES_CMPT, REGION_HOSP)]
mes_reg[, fecha := as.Date(sprintf("%d-%02d-01", ANO_CMPT, MES_CMPT))]
mes_tot <- dt[, .(n = .N, mediana = median(VAL_TOT)), by = .(ANO_CMPT, MES_CMPT)]
mes_tot[, fecha := as.Date(sprintf("%d-%02d-01", ANO_CMPT, MES_CMPT))]

p2a <- ggplot(mes_reg, aes(x = fecha, y = n, fill = REGION_HOSP)) +
  geom_col(width = 24, alpha = 0.92) +
  scale_fill_manual(values = PAL_REGION, name = "Macro-region") +
  scale_x_date(date_breaks = "2 months", date_labels = "%b\n%Y") +
  scale_y_continuous(labels = fmt_int) +
  labs(
    title = "Evolucion mensual de internaciones por Leiomioma del utero (D25)",
    subtitle = "Volumen nacional desagregado por macro-region de Brasil (2024-2025)",
    x = NULL, y = "Numero de internaciones"
  ) +
  tema_taller(10.5)

p2b <- ggplot(mes_tot, aes(x = fecha, y = mediana)) +
  geom_line(color = "#1B4F72", linewidth = 1) +
  geom_point(color = "#1B4F72", size = 2.2) +
  scale_x_date(date_breaks = "2 months", date_labels = "%b\n%Y") +
  scale_y_continuous(labels = fmt_brl, limits = c(0, NA)) +
  labs(
    title = "Estabilidad mensual del costo mediano (VAL_TOT)",
    subtitle = "Mediana nacional en reales (R$) por mes de competencia",
    x = "Mes de competencia", y = "Costo mediano (R$)",
    caption = "Fuente: SIH-RD / DATASUS (2024-2025). Base limpia con VAL_TOT > 0."
  ) +
  tema_taller(10.5)

p2 <- p2a / p2b + plot_layout(heights = c(1.35, 1))
ggsave(file.path(OUT_FIG_DIR, "fig02_evolucion_mensual_region.png"), p2,
       width = 10.5, height = 7.5, dpi = 180, bg = "white")

# --- FIG 3: Distribucion de VAL_TOT (escala natural hasta p99 y escala log10) ---
p99_val <- quantile(dt$VAL_TOT, 0.99)
med_val <- median(dt$VAL_TOT)
mean_val <- mean(dt$VAL_TOT)

p3a <- ggplot(dt[VAL_TOT <= p99_val], aes(x = VAL_TOT)) +
  geom_histogram(bins = 55, fill = "#2874A6", color = "white", alpha = 0.88) +
  geom_vline(xintercept = med_val, color = "#C0392B", linetype = "dashed", linewidth = 0.9) +
  geom_vline(xintercept = mean_val, color = "#D35400", linetype = "dotted", linewidth = 0.9) +
  annotate("text", x = med_val, y = Inf, label = sprintf("Mediana: R$ %.0f", med_val),
           vjust = 1.6, hjust = -0.08, color = "#C0392B", fontface = "bold", size = 3.4) +
  annotate("text", x = mean_val, y = Inf, label = sprintf("Media: R$ %.0f", mean_val),
           vjust = 3.2, hjust = -0.08, color = "#D35400", fontface = "bold", size = 3.4) +
  scale_x_continuous(labels = fmt_brl) +
  scale_y_continuous(labels = fmt_int) +
  labs(
    title = "Distribucion de VAL_TOT (hasta el percentil 99)",
    subtitle = sprintf("Asimetria positiva: p99 = R$ %.0f | Maximo = R$ %.0f", p99_val, max(dt$VAL_TOT)),
    x = "Costo total de la internacion (R$)", y = "Frecuencia"
  ) +
  tema_taller(10)

p3b <- ggplot(dt, aes(x = VAL_TOT)) +
  geom_histogram(bins = 60, fill = "#1E8449", color = "white", alpha = 0.85) +
  scale_x_log10(labels = fmt_brl, breaks = c(50, 200, 1000, 5000, 30000)) +
  scale_y_continuous(labels = fmt_int) +
  labs(
    title = "Distribucion completa en escala logaritmica",
    subtitle = "Visibiliza la cola derecha asociada a UCI, reoperaciones y complicaciones",
    x = "VAL_TOT (R$, escala log10)", y = "Frecuencia",
    caption = "Fuente: SIH-RD / DATASUS (2024-2025)."
  ) +
  tema_taller(10)

p3 <- p3a | p3b
ggsave(file.path(OUT_FIG_DIR, "fig03_distribucion_val_tot.png"), p3,
       width = 11.5, height = 5.0, dpi = 180, bg = "white")

# --- FIG 4: Costo por estado (UF) y region ---
eda_uf_p <- copy(eda_uf)
eda_uf_p[, UF_HOSP := factor(UF_HOSP, levels = eda_uf_p[order(media), UF_HOSP])]

p4 <- ggplot(eda_uf_p, aes(y = UF_HOSP, color = REGION_HOSP)) +
  geom_segment(aes(x = mediana, xend = media, yend = UF_HOSP), linewidth = 1.1, alpha = 0.65) +
  geom_point(aes(x = mediana, shape = "Mediana"), size = 2.8) +
  geom_point(aes(x = media, shape = "Media"), size = 3.2) +
  geom_vline(xintercept = mean_val, linetype = "dashed", color = "grey40") +
  scale_color_manual(values = PAL_REGION, name = "Macro-region") +
  scale_shape_manual(values = c("Mediana" = 16, "Media" = 17), name = "Estadistico") +
  scale_x_continuous(labels = fmt_brl) +
  labs(
    title = "Costo mediano y medio de internacion por estado (UF) y macro-region",
    subtitle = "La brecha entre mediana y media refleja el peso de los casos complejos y de UCI por estado",
    x = "Costo total VAL_TOT (R$)", y = "Estado (UF)",
    caption = "Linea punteada: media nacional. Fuente: SIH-RD / DATASUS (2024-2025)."
  ) +
  tema_taller(10)

ggsave(file.path(OUT_FIG_DIR, "fig04_costo_por_estado_region.png"), p4,
       width = 10.5, height = 7.2, dpi = 180, bg = "white")

# --- FIG 5: Perfil demografico y clinico (edad, raza, caracter, subtipo D25) ---
p5a <- ggplot(dt, aes(x = EDAD_ANIOS)) +
  geom_histogram(binwidth = 2, fill = "#2E86C1", color = "white", alpha = 0.88) +
  geom_vline(xintercept = median(dt$EDAD_ANIOS), color = "#C0392B", linetype = "dashed", linewidth = 0.9) +
  annotate("text", x = median(dt$EDAD_ANIOS) + 1.5, y = Inf,
           label = sprintf("Mediana: %.0f anios", median(dt$EDAD_ANIOS)),
           vjust = 1.7, hjust = 0, color = "#C0392B", fontface = "bold", size = 3.3) +
  scale_y_continuous(labels = fmt_int) +
  xlim(15, 85) +
  labs(title = "A. Distribucion por edad", x = "Edad (anios)", y = "Internaciones") +
  tema_taller(9.5)

raca_p <- dt[, .N, by = RACA_COR_DESC][, pct := 100 * N / sum(N)]
p5b <- ggplot(raca_p, aes(x = reorder(RACA_COR_DESC, N), y = pct)) +
  geom_col(fill = "#16A085", alpha = 0.88) +
  geom_text(aes(label = sprintf("%.1f%%", pct)), hjust = -0.15, size = 3.1) +
  coord_flip() +
  scale_y_continuous(limits = c(0, max(raca_p$pct) * 1.18)) +
  labs(title = "B. Raza / color", x = NULL, y = "% de internaciones") +
  tema_taller(9.5)

car_p <- dt[, .(n = .N, media = mean(VAL_TOT)), by = CAR_INT_DESC][, pct := 100 * n / sum(n)]
p5c <- ggplot(car_p, aes(x = reorder(CAR_INT_DESC, n), y = pct)) +
  geom_col(fill = "#8E44AD", alpha = 0.88) +
  geom_text(aes(label = sprintf("%.1f%% (R$ %.0f)", pct, media)), hjust = -0.08, size = 3.0) +
  coord_flip() +
  scale_y_continuous(limits = c(0, max(car_p$pct) * 1.38), breaks = c(0, 25, 50, 75, 100)) +
  labs(title = "C. Caracter de internacion (y costo medio)", x = NULL, y = "% de internaciones") +
  tema_taller(9.5)

sub_p <- dt[, .(n = .N, media = mean(VAL_TOT)), by = SUBTIPO_D25][, pct := 100 * n / sum(n)]
p5d <- ggplot(sub_p, aes(x = reorder(SUBTIPO_D25, n), y = pct)) +
  geom_col(fill = "#D35400", alpha = 0.88) +
  geom_text(aes(label = sprintf("%.1f%% (R$ %.0f)", pct, media)), hjust = -0.08, size = 3.0) +
  coord_flip() +
  scale_y_continuous(limits = c(0, max(sub_p$pct) * 1.38)) +
  labs(title = "D. Subtipo CIE-10 D25 (y costo medio)", x = NULL, y = "% de internaciones") +
  tema_taller(9.5)

p5 <- (p5a | p5b) / (p5c | p5d) +
  plot_annotation(
    title = "Perfil demografico y clinico de las internaciones por Leiomioma del utero (D25)",
    caption = "Fuente: SIH-RD / DATASUS (2024-2025). Base limpia (solo sexo femenino y VAL_TOT > 0)."
  )
ggsave(file.path(OUT_FIG_DIR, "fig05_demografia_clinica.png"), p5,
       width = 11.5, height = 7.5, dpi = 180, bg = "white")

# --- FIG 6: Costo segun UCI, permanencia, procedimiento y desenlace ---
p6a <- ggplot(dt, aes(x = fifelse(USO_UTI == 1, "Con UCI", "Sin UCI"), y = VAL_TOT,
                      fill = fifelse(USO_UTI == 1, "Con UCI", "Sin UCI"))) +
  geom_boxplot(outlier.alpha = 0.15, width = 0.55, show.legend = FALSE) +
  scale_y_log10(labels = fmt_brl) +
  scale_fill_manual(values = c("Sin UCI" = "#5DADE2", "Con UCI" = "#E74C3C")) +
  labs(title = "A. Costo segun uso de UCI", x = NULL, y = "VAL_TOT (R$, log10)") +
  tema_taller(9.5)

p6b <- ggplot(eda_dias, aes(x = TRAMO_DIAS, y = mediana)) +
  geom_col(fill = "#1F618D", alpha = 0.88) +
  geom_text(aes(label = sprintf("R$ %.0f\n(n=%s)", mediana, trimws(format(n, big.mark = ".", decimal.mark = ",")))),
            vjust = -0.25, size = 2.7) +
  scale_y_continuous(labels = fmt_brl, limits = c(0, max(eda_dias$mediana) * 1.25)) +
  labs(title = "B. Costo mediano por dias de permanencia", x = "Dias de permanencia", y = "Mediana (R$)") +
  tema_taller(9.5)

proc_p <- dt[, .(n = .N, mediana = median(VAL_TOT), media = mean(VAL_TOT)), by = GRUPO_PROC_REA][n >= 50]
p6c <- ggplot(proc_p, aes(x = reorder(GRUPO_PROC_REA, mediana), y = mediana)) +
  geom_col(fill = "#117A65", alpha = 0.88) +
  geom_text(aes(label = sprintf("R$ %.0f (n=%s)", mediana, trimws(format(n, big.mark = ".", decimal.mark = ",")))),
            hjust = -0.08, size = 2.8) +
  coord_flip() +
  scale_y_continuous(labels = fmt_brl, limits = c(0, max(proc_p$mediana) * 1.48)) +
  labs(title = "C. Costo mediano por grupo de procedimiento SIGTAP", x = NULL, y = "Mediana (R$)") +
  tema_taller(9.5)

des_p <- dt[, .(n = .N, mediana = median(VAL_TOT), media = mean(VAL_TOT)), by = DESENLACE_DESC][n >= 20]
p6d <- ggplot(des_p, aes(x = reorder(DESENLACE_DESC, media), y = media)) +
  geom_col(fill = "#A93226", alpha = 0.85) +
  geom_text(aes(label = sprintf("R$ %.0f (n=%s)", media, trimws(format(n, big.mark = ".", decimal.mark = ",")))),
            hjust = -0.08, size = 2.8) +
  coord_flip() +
  scale_y_continuous(labels = fmt_brl, limits = c(0, max(des_p$media) * 1.42)) +
  labs(title = "D. Costo medio segun desenlace al egreso", x = NULL, y = "Media (R$)") +
  tema_taller(9.5)

p6 <- (p6a | p6b) / (p6c | p6d) +
  plot_annotation(
    title = "Principales gradientes clinicos y operativos del costo hospitalario (VAL_TOT)",
    caption = "Fuente: SIH-RD / DATASUS (2024-2025) y tabla SIGTAP."
  )
ggsave(file.path(OUT_FIG_DIR, "fig06_costo_uci_estancia_desenlace.png"), p6,
       width = 12, height = 8, dpi = 180, bg = "white")

# --- FIG 7: Variabilidad entre hospitales (CNES) y valores faltantes (base cruda + cruces) ---
p7a <- ggplot(hosp_30, aes(x = mediana, fill = factor(ensenanza, levels = c(0, 1),
                                                      labels = c("No ensenanza", "Hospital de ensenanza/univ.")))) +
  geom_histogram(bins = 40, color = "white", alpha = 0.82, position = "identity") +
  scale_fill_manual(values = c("#2980B9", "#E67E22"), name = "Tipo CNES") +
  scale_x_continuous(labels = fmt_brl) +
  labs(
    title = "A. Dispersion del costo mediano entre hospitales",
    subtitle = sprintf("Hospitales CNES con >= 30 internaciones D25 (n = %s establecimientos)",
                       format(nrow(hosp_30), big.mark = ".", decimal.mark = ",")),
    x = "Costo mediano del hospital (R$)", y = "Numero de hospitales"
  ) +
  tema_taller(9.5)

aud_v_raw <- fread(file.path(OUT_TAB_DIR, "auditoria_variables_sih.csv"))
na_raw_p <- aud_v_raw[pct_vacio > 0 & pct_vacio < 100 &
                        !grepl("^DIAGSEC[4-9]$", variable)][order(-pct_vacio)][1:min(10, .N)]
na_cnes <- data.table(variable = "CNES_LEITOS (cruce externo)", pct_vacio = eda_na[variable == "CNES_LEITOS_TOT", pct_faltante_total])
na_plot_dt <- rbindlist(list(na_raw_p[, .(variable, pct_vacio)], na_cnes))

p7b <- ggplot(na_plot_dt, aes(x = reorder(variable, pct_vacio), y = pct_vacio)) +
  geom_col(fill = "#5D6D7E", alpha = 0.9) +
  geom_text(aes(label = sprintf("%.2f%%", pct_vacio)), hjust = -0.12, size = 3.0) +
  coord_flip() +
  scale_y_continuous(limits = c(0, max(108, max(na_plot_dt$pct_vacio) * 1.15))) +
  labs(
    title = "B. Campos con valores faltantes en SIH-RD (%)",
    subtitle = "Variables parcialmente diligenciadas (excl. 100% vacias) y cruce externo CNES",
    x = NULL, y = "% de registros vacios / NA"
  ) +
  tema_taller(9.5)

p7 <- p7a | p7b
ggsave(file.path(OUT_FIG_DIR, "fig07_variabilidad_hospitales_faltantes.png"), p7,
       width = 11.5, height = 5.2, dpi = 180, bg = "white")

# --- FIG 8: Evidencia visual de variables proxy (WAPE y peso SHAP) ---
comp_proxy <- fread(file.path(OUT_TAB_DIR, "auditoria_proxies_comparacion_modelos.csv"))
shap_proxy <- fread(file.path(OUT_TAB_DIR, "auditoria_proxies_shap.csv"))

p8a <- ggplot(comp_proxy, aes(x = escenario, y = WAPE_pct, fill = escenario)) +
  geom_col(width = 0.55, show.legend = FALSE) +
  geom_text(aes(label = sprintf("WAPE: %.2f%%\n(R2 = %.4f)", WAPE_pct, R2)),
            vjust = -0.25, fontface = "bold", size = 3.4) +
  scale_fill_manual(values = c("#C0392B", "#1E8449")) +
  scale_y_continuous(limits = c(0, max(comp_proxy$WAPE_pct) * 1.32)) +
  labs(
    title = "A. Impacto en WAPE (prueba)",
    subtitle = "Las proxies reducen artificialmente el error a casi 0%",
    x = NULL, y = "WAPE (%)"
  ) +
  tema_taller(9.5) +
  theme(axis.text.x = element_text(size = 8.5))

sh_con <- shap_proxy[grepl("Con variables proxy", escenario)][1:min(7, .N)]
p8b <- ggplot(sh_con, aes(x = reorder(variable, pct_peso_shap), y = pct_peso_shap,
                          fill = grepl("^VAL_|^US_", variable))) +
  geom_col(show.legend = TRUE) +
  geom_text(aes(label = sprintf("%.1f%%", pct_peso_shap)), hjust = -0.12, size = 3.1) +
  coord_flip() +
  scale_fill_manual(values = c("TRUE" = "#C0392B", "FALSE" = "#5D6D7E"),
                    labels = c("TRUE" = "Proxy monetaria", "FALSE" = "Variable clinica/operativa"),
                    name = NULL) +
  scale_y_continuous(limits = c(0, max(sh_con$pct_peso_shap) * 1.2)) +
  labs(
    title = "B. Peso SHAP en modelo contaminado",
    subtitle = "Las variables VAL_SH / VAL_SP / US_TOT acaparan la explicacion",
    x = NULL, y = "% del peso SHAP total"
  ) +
  tema_taller(9.5)

p8 <- p8a | p8b
ggsave(file.path(OUT_FIG_DIR, "fig08_evidencia_proxies.png"), p8,
       width = 11.5, height = 5.0, dpi = 180, bg = "white")

cat("Analisis descriptivo y 8 figuras completados con exito.\n")
