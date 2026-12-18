# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 04: Análisis descriptivo de internaciones y costos por Hernia Inguinal (K40)
# ==============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(ggplot2)
  library(scales)
  library(patchwork)
  library(moments)
})

set.seed(2026)

DIR_DATA   <- "data"
DIR_FIG    <- "figuras"
DIR_RESULT <- "resultados"
dir.create(DIR_FIG, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

cat("=== [04_descriptivo.R] Iniciando análisis descriptivo ===\n")
t0 <- Sys.time()

dt <- as.data.table(arrow::read_parquet(file.path(DIR_DATA, "k40_features.parquet")))
n_tot <- nrow(dt)
gasto_tot <- sum(dt$VAL_TOT)

# Tema gráfico uniforme y limpio en español
tema_taller <- theme_minimal(base_size = 11) +
  theme(
    plot.title = element_text(face = "bold", size = 12.5, color = "#1B2631"),
    plot.subtitle = element_text(size = 9.5, color = "#4A5568", margin = margin(b = 8)),
    plot.caption = element_text(size = 8, color = "#718096", hjust = 0),
    panel.grid.minor = element_blank(),
    legend.position = "bottom",
    axis.title = element_text(face = "bold", size = 10)
  )

fmt_rs <- label_number(prefix = "R$ ", big.mark = ",", decimal.mark = ".", accuracy = 1)
fmt_int <- label_number(big.mark = ",", decimal.mark = ".", accuracy = 1)

# ------------------------------------------------------------------------------
# 1. Estadísticas globales de VAL_TOT
# ------------------------------------------------------------------------------
est_val_tot <- data.table(
  n_internaciones = n_tot,
  gasto_total_rs = round(gasto_tot, 2),
  media = round(mean(dt$VAL_TOT), 2),
  desv_est = round(sd(dt$VAL_TOT), 2),
  mediana = round(median(dt$VAL_TOT), 2),
  iqr = round(IQR(dt$VAL_TOT), 2),
  minimo = round(min(dt$VAL_TOT), 2),
  p01 = round(as.numeric(quantile(dt$VAL_TOT, 0.01)), 2),
  p05 = round(as.numeric(quantile(dt$VAL_TOT, 0.05)), 2),
  p25 = round(as.numeric(quantile(dt$VAL_TOT, 0.25)), 2),
  p75 = round(as.numeric(quantile(dt$VAL_TOT, 0.75)), 2),
  p95 = round(as.numeric(quantile(dt$VAL_TOT, 0.95)), 2),
  p99 = round(as.numeric(quantile(dt$VAL_TOT, 0.99)), 2),
  maximo = round(max(dt$VAL_TOT), 2),
  asimetria = round(moments::skewness(dt$VAL_TOT), 3),
  curtosis = round(moments::kurtosis(dt$VAL_TOT), 2),
  asimetria_log10 = round(moments::skewness(log10(dt$VAL_TOT)), 3)
)
fwrite(est_val_tot, file.path(DIR_RESULT, "desc_val_tot_global.csv"))

# ------------------------------------------------------------------------------
# 2. Tablas descriptivas requeridas
# ------------------------------------------------------------------------------
resumir_por <- function(data, col_grupo) {
  out <- data[, .(
    n = .N,
    pct_n = round(100 * .N / nrow(data), 2),
    gasto_total_rs = round(sum(VAL_TOT), 2),
    pct_gasto = round(100 * sum(VAL_TOT) / sum(data$VAL_TOT), 2),
    media = round(mean(VAL_TOT), 2),
    mediana = round(median(VAL_TOT), 2),
    iqr = round(IQR(VAL_TOT), 2),
    p95 = round(as.numeric(quantile(VAL_TOT, 0.95)), 2),
    pct_uci = round(100 * mean(uso_uci_bin == 1L), 2),
    tasa_obito_pct = round(100 * mean(MORTE == 1), 3)
  ), by = col_grupo][order(-n)]
  setnames(out, col_grupo, "categoria")
  out
}

tab_anio     <- resumir_por(dt, "ANO_CMPT")
tab_region   <- resumir_por(dt, "region")
tab_uf       <- resumir_por(dt, "UF_ARCHIVO")
tab_sexo     <- resumir_por(dt, "sexo_desc")
tab_edad     <- resumir_por(dt, "grupo_edad")
tab_raca     <- resumir_por(dt, "raca_cor_desc")
tab_car_int  <- resumir_por(dt, "car_int_desc")
tab_espec    <- resumir_por(dt, "espec_desc")
tab_diag     <- resumir_por(dt, "diag_princ_desc")
tab_proc     <- resumir_por(dt, "proc_rea_grupo")
tab_financ   <- resumir_por(dt, "financ_desc")
tab_nat_jur  <- resumir_por(dt, "nat_jur_grupo")
tab_uci      <- resumir_por(dt, "marca_uti_grupo")
tab_desenlace <- resumir_por(dt, "desenlace_desc")

# Estancia agrupada
dt[, grupo_estancia := fcase(
  DIAS_PERM == 0, "0 días (mismo día)",
  DIAS_PERM == 1, "1 día",
  DIAS_PERM == 2, "2 días",
  DIAS_PERM == 3, "3 días",
  DIAS_PERM <= 7, "4-7 días",
  DIAS_PERM <= 14, "8-14 días",
  default = "15+ días"
)]
niveles_est <- c("0 días (mismo día)", "1 día", "2 días", "3 días", "4-7 días", "8-14 días", "15+ días")
tab_estancia <- resumir_por(dt, "grupo_estancia")
tab_estancia[, categoria := factor(categoria, levels = niveles_est)]
setorder(tab_estancia, categoria)

# Serie mensual (24 meses)
tab_mes <- dt[, .(
  n = .N,
  gasto_millones = round(sum(VAL_TOT) / 1e6, 2),
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  pct_faec = round(100 * mean(FINANC == "04"), 2)
), by = .(ANO_CMPT, MES_CMPT, fecha_cmpt)][order(fecha_cmpt)]

tab_mes_financ <- dt[, .(
  n = .N,
  mediana = round(median(VAL_TOT), 2),
  media = round(mean(VAL_TOT), 2)
), by = .(fecha_cmpt, financ_desc)][order(fecha_cmpt, financ_desc)]

# Heterogeneidad por hospital (CNES)
tab_hosp <- dt[, .(
  n = .N,
  uf = UF_ARCHIVO[1],
  nat_jur = nat_jur_grupo[1],
  media = round(mean(VAL_TOT), 2),
  mediana = round(median(VAL_TOT), 2),
  iqr = round(IQR(VAL_TOT), 2),
  pct_faec = round(100 * mean(FINANC == "04"), 1),
  pct_uci = round(100 * mean(uso_uci_bin == 1L), 2)
), by = cnes7][order(-n)]

fwrite(tab_anio, file.path(DIR_RESULT, "desc_por_anio.csv"))
fwrite(tab_mes, file.path(DIR_RESULT, "desc_por_mes.csv"))
fwrite(tab_region, file.path(DIR_RESULT, "desc_por_region.csv"))
fwrite(tab_uf, file.path(DIR_RESULT, "desc_por_uf.csv"))
fwrite(tab_sexo, file.path(DIR_RESULT, "desc_por_sexo.csv"))
fwrite(tab_edad, file.path(DIR_RESULT, "desc_por_edad.csv"))
fwrite(tab_raca, file.path(DIR_RESULT, "desc_por_raca.csv"))
fwrite(tab_car_int, file.path(DIR_RESULT, "desc_por_car_int.csv"))
fwrite(tab_espec, file.path(DIR_RESULT, "desc_por_espec.csv"))
fwrite(tab_diag, file.path(DIR_RESULT, "desc_por_diag.csv"))
fwrite(tab_proc, file.path(DIR_RESULT, "desc_por_proc.csv"))
fwrite(tab_financ, file.path(DIR_RESULT, "desc_por_financ.csv"))
fwrite(tab_nat_jur, file.path(DIR_RESULT, "desc_por_nat_jur.csv"))
fwrite(tab_uci, file.path(DIR_RESULT, "desc_por_uci.csv"))
fwrite(tab_estancia, file.path(DIR_RESULT, "desc_por_estancia.csv"))
fwrite(tab_desenlace, file.path(DIR_RESULT, "desc_por_desenlace.csv"))
fwrite(tab_hosp[1:50], file.path(DIR_RESULT, "desc_top50_hospitales.csv"))

# ------------------------------------------------------------------------------
# 3. Gráficos descriptivos en español (300 DPI)
# ------------------------------------------------------------------------------

# FIG 1: Evolución mensual de internaciones por financiamiento (MAC vs FAEC) y gasto
p1a <- ggplot(tab_mes_financ, aes(x = fecha_cmpt, y = n, fill = financ_desc)) +
  geom_col(width = 24, alpha = 0.9) +
  scale_fill_manual(values = c("FAEC (Estratégico / PNRF)" = "#D97706", "MAC (Media y Alta Complejidad)" = "#1D4ED8")) +
  scale_x_date(date_breaks = "3 months", date_labels = "%Y-%m") +
  scale_y_continuous(labels = fmt_int) +
  labs(
    title = "Evolución mensual de internaciones por hernia inguinal (K40) en Brasil, 2024–2025",
    subtitle = "Desagregado por tipo de financiamiento SUS (MAC vs. FAEC / Programa Nacional de Reducción de Filas)",
    x = "Mes de competencia", y = "Número de internaciones", fill = "Financiamiento"
  ) +
  tema_taller

p1b <- ggplot(tab_mes_financ, aes(x = fecha_cmpt, y = media, color = financ_desc)) +
  geom_line(linewidth = 1.1) +
  geom_point(size = 2) +
  scale_color_manual(values = c("FAEC (Estratégico / PNRF)" = "#D97706", "MAC (Media y Alta Complejidad)" = "#1D4ED8")) +
  scale_x_date(date_breaks = "3 months", date_labels = "%Y-%m") +
  scale_y_continuous(labels = fmt_rs) +
  labs(
    title = "Costo promedio mensual (VAL_TOT) según financiamiento",
    x = "Mes de competencia", y = "Costo promedio (R$)", color = "Financiamiento",
    caption = "Fuente: Elaboración propia con microdatos SIH-RD/DATASUS (27 UF, ene 2024 – dic 2025, n = 418,056)."
  ) +
  tema_taller

fig1 <- p1a / p1b + plot_layout(heights = c(1.15, 1))
ggsave(file.path(DIR_FIG, "01_serie_mensual_k40.png"), fig1, width = 10, height = 7.2, dpi = 300)

# FIG 2: Distribución de VAL_TOT en escala log10 con medianas empíricas MAC vs FAEC
med_mac_emp  <- median(dt[FINANC == "06", VAL_TOT])
med_faec_emp <- median(dt[FINANC == "04", VAL_TOT])

p2 <- ggplot(dt, aes(x = VAL_TOT, fill = financ_desc)) +
  geom_histogram(bins = 75, alpha = 0.78, position = "identity") +
  scale_x_log10(
    breaks = c(50, 100, 300, 638, 1276, 2552, 5000, 15000, 50000),
    labels = fmt_rs
  ) +
  scale_y_continuous(labels = fmt_int) +
  scale_fill_manual(values = c("FAEC (Estratégico / PNRF)" = "#D97706", "MAC (Media y Alta Complejidad)" = "#1D4ED8")) +
  geom_vline(xintercept = med_mac_emp, linetype = "dashed", color = "#1E3A8A", linewidth = 0.7) +
  geom_vline(xintercept = med_faec_emp, linetype = "dashed", color = "#92400E", linewidth = 0.7) +
  geom_vline(xintercept = median(dt$VAL_TOT), linetype = "solid", color = "#DC2626", linewidth = 0.8) +
  annotate("text", x = med_mac_emp, y = Inf, label = sprintf("Mediana MAC\nR$ %.0f", med_mac_emp),
           vjust = 1.4, hjust = 1.08, size = 3, color = "#1E3A8A") +
  annotate("text", x = med_faec_emp, y = Inf, label = sprintf("Mediana FAEC\nR$ %.0f", med_faec_emp),
           vjust = 1.4, hjust = -0.05, size = 3, color = "#92400E") +
  labs(
    title = "Distribución del costo de internación (VAL_TOT, escala logarítmica)",
    subtitle = sprintf(
      "Mediana = R$ %.2f | Media = R$ %.2f | IQR = R$ %.2f | Asimetría = %.2f (en log10 = %.2f)",
      est_val_tot$mediana, est_val_tot$media, est_val_tot$iqr, est_val_tot$asimetria, est_val_tot$asimetria_log10
    ),
    x = "Costo total pagado por el SUS — VAL_TOT (R$, escala log10)",
    y = "Frecuencia (internaciones)",
    fill = "Financiamiento",
    caption = "Línea roja continua: mediana global (R$ 747.97). Se distinguen los casos clínicos sin cirugía (<R$ 100) y la cola de UCI (>R$ 5,000)."
  ) +
  tema_taller +
  theme(axis.text.x = element_text(angle = 25, hjust = 1))

ggsave(file.path(DIR_FIG, "02_distribucion_val_tot_log.png"), p2, width = 10, height = 5.6, dpi = 300)

# Tabla y figura dedicada: Media FAEC vs MAC mensual y razón calculada directamente de los datos
tab_fm <- dcast(
  dt[, .(n = .N, media = mean(VAL_TOT), mediana = median(VAL_TOT)),
     by = .(ANO_CMPT, MES_CMPT, fecha_cmpt, FINANC)],
  ANO_CMPT + MES_CMPT + fecha_cmpt ~ FINANC,
  value.var = c("n", "media", "mediana")
)[order(fecha_cmpt)]

setnames(tab_fm,
         old = c("n_04", "n_06", "media_04", "media_06", "mediana_04", "mediana_06"),
         new = c("n_faec", "n_mac", "media_faec", "media_mac", "mediana_faec", "mediana_mac"))

tab_fm[, `:=`(
  media_faec = round(media_faec, 2),
  media_mac = round(media_mac, 2),
  mediana_faec = round(mediana_faec, 2),
  mediana_mac = round(mediana_mac, 2),
  razon_media_faec_mac = round(media_faec / media_mac, 3),
  razon_mediana_faec_mac = round(mediana_faec / mediana_mac, 3)
)]
fwrite(tab_fm, file.path(DIR_RESULT, "desc_faec_vs_mac_mensual.csv"))

# Resumen por periodos clave (tanto población total K40 como hernioplastia unilateral 0407040102 sin UCI)
dt[, periodo_faec := fcase(
  ANO_CMPT == 2024 & MES_CMPT <= 6, "2024-S1 (ene-jun 2024)",
  ANO_CMPT == 2024 & MES_CMPT >= 7, "2024-S2 (jul-dic 2024)",
  ANO_CMPT == 2025 & MES_CMPT == 1, "2025-01 (transición ene 2025)",
  ANO_CMPT == 2025 & MES_CMPT >= 2 & MES_CMPT <= 8, "2025 feb-ago",
  default = "2025 sep-dic"
)]
tab_periodos_all <- dt[, .(
  universo = "Todas las internaciones K40",
  n_faec = sum(FINANC == "04"),
  media_faec = round(mean(VAL_TOT[FINANC == "04"]), 2),
  mediana_faec = round(median(VAL_TOT[FINANC == "04"]), 2),
  n_mac = sum(FINANC == "06"),
  media_mac = round(mean(VAL_TOT[FINANC == "06"]), 2),
  mediana_mac = round(median(VAL_TOT[FINANC == "06"]), 2),
  razon_media_faec_mac = round(mean(VAL_TOT[FINANC == "04"]) / mean(VAL_TOT[FINANC == "06"]), 3)
), by = periodo_faec]

tab_periodos_uni <- dt[PROC_REA == "0407040102" & uso_uci_bin == 0L, .(
  universo = "0407040102 (unilateral) sin UCI",
  n_faec = sum(FINANC == "04"),
  media_faec = round(mean(VAL_TOT[FINANC == "04"]), 2),
  mediana_faec = round(median(VAL_TOT[FINANC == "04"]), 2),
  n_mac = sum(FINANC == "06"),
  media_mac = round(mean(VAL_TOT[FINANC == "06"]), 2),
  mediana_mac = round(median(VAL_TOT[FINANC == "06"]), 2),
  razon_media_faec_mac = round(mean(VAL_TOT[FINANC == "04"]) / mean(VAL_TOT[FINANC == "06"]), 3)
), by = periodo_faec]

fwrite(rbind(tab_periodos_all, tab_periodos_uni), file.path(DIR_RESULT, "desc_faec_vs_mac_periodos.csv"))

# FIG 12: Media mensual FAEC vs MAC y razón calculada Media FAEC / Media MAC
p12a <- ggplot(tab_mes_financ, aes(x = fecha_cmpt, y = media, color = financ_desc)) +
  geom_line(linewidth = 1.2) +
  geom_point(size = 2.3) +
  geom_vline(xintercept = as.Date("2025-09-01"), linetype = "dashed", color = "#B45309", linewidth = 0.85) +
  annotate("text", x = as.Date("2025-09-05"), y = 1920,
           label = "Sep 2025: Portaria GM/MS 7.266/2025\ny SAES/MS 3.199, 3.200 y 3.245/2025",
           hjust = 1.03, vjust = 1, size = 3.0, color = "#92400E", fontface = "bold") +
  scale_color_manual(values = c("FAEC (Estratégico / PNRF)" = "#D97706", "MAC (Media y Alta Complejidad)" = "#1D4ED8")) +
  scale_x_date(date_breaks = "2 months", date_labels = "%Y-%m") +
  scale_y_continuous(labels = fmt_rs, limits = c(600, 2050)) +
  labs(
    title = "Evolución mensual de la media de VAL_TOT: FAEC vs. MAC (2024–2025)",
    subtitle = "Caída en feb–ago 2025 y repunte abrupto desde septiembre de 2025, con patrón similar al S2-2024",
    x = NULL, y = "Costo medio mensual (R$)", color = "Financiamiento"
  ) +
  tema_taller +
  theme(axis.text.x = element_text(angle = 25, hjust = 1))

p12b <- ggplot(tab_fm, aes(x = fecha_cmpt, y = razon_media_faec_mac)) +
  geom_area(fill = "#FDE68A", alpha = 0.55) +
  geom_line(color = "#B45309", linewidth = 1.1) +
  geom_point(color = "#92400E", size = 2.2) +
  geom_vline(xintercept = as.Date("2025-09-01"), linetype = "dashed", color = "#B45309", linewidth = 0.85) +
  geom_hline(yintercept = 1, linetype = "dotted", color = "#64748B") +
  scale_x_date(date_breaks = "2 months", date_labels = "%Y-%m") +
  scale_y_continuous(labels = label_number(suffix = "×", accuracy = 0.1), limits = c(1.0, 2.55)) +
  labs(
    title = "Razón mensual calculada: Media FAEC / Media MAC",
    x = "Mes de competencia", y = "Razón (Media FAEC / MAC)",
    caption = "Fuente: Elaboración propia con microdatos SIH-RD/DATASUS (n = 418,056). Razón calculada directamente de las medias mensuales."
  ) +
  tema_taller +
  theme(axis.text.x = element_text(angle = 25, hjust = 1))

fig12 <- p12a / p12b + plot_layout(heights = c(1.25, 0.9))
ggsave(file.path(DIR_FIG, "12_media_faec_vs_mac_mensual.png"), fig12, width = 10.5, height = 7.4, dpi = 300)

# FIG 3: Internaciones y costo por UF y Región
tab_uf_reg <- merge(tab_uf, unique(dt[, .(categoria = UF_ARCHIVO, region)]), by = "categoria")
tab_uf_reg[, categoria := factor(categoria, levels = tab_uf_reg[order(n)]$categoria)]

p3a <- ggplot(tab_uf_reg, aes(x = categoria, y = n, fill = region)) +
  geom_col() +
  coord_flip() +
  scale_y_continuous(labels = fmt_int) +
  scale_fill_brewer(palette = "Set2") +
  labs(title = "Internaciones K40 por estado (UF)", x = NULL, y = "Internaciones", fill = "Región") +
  tema_taller

tab_uf_reg[, cat_cost := factor(as.character(categoria), levels = tab_uf_reg[order(media)]$categoria)]
p3b <- ggplot(tab_uf_reg, aes(x = cat_cost, y = media, fill = region)) +
  geom_col() +
  geom_point(aes(y = mediana), color = "#111827", size = 1.8) +
  coord_flip() +
  scale_y_continuous(labels = fmt_rs) +
  scale_fill_brewer(palette = "Set2") +
  labs(title = "Costo promedio (barra) y mediana (punto) por UF", x = NULL, y = "VAL_TOT (R$)", fill = "Región") +
  tema_taller

fig3 <- (p3a | p3b) + plot_layout(guides = "collect") & theme(legend.position = "bottom")
ggsave(file.path(DIR_FIG, "03_volumen_y_costo_por_uf.png"), fig3, width = 11.5, height = 7.0, dpi = 300)

# FIG 4: Perfil demográfico y clínico (Edad x Sexo, Raza/color, Carácter, Especialidad)
p4a <- ggplot(dt[!is.na(edad_anios)], aes(x = edad_anios, fill = sexo_desc)) +
  geom_histogram(binwidth = 3, alpha = 0.85) +
  scale_fill_manual(values = c("Masculino" = "#2563EB", "Femenino" = "#DB2777")) +
  scale_y_continuous(labels = fmt_int) +
  labs(title = "Distribución por edad y sexo", x = "Edad (años)", y = "Internaciones", fill = "Sexo") +
  tema_taller

tab_raca[, categoria := factor(categoria, levels = tab_raca[order(n)]$categoria)]
p4b <- ggplot(tab_raca, aes(x = categoria, y = pct_n)) +
  geom_col(fill = "#0D9488") +
  geom_text(aes(label = sprintf("%.1f%%", pct_n)), hjust = -0.15, size = 3.2) +
  coord_flip() +
  scale_y_continuous(limits = c(0, max(tab_raca$pct_n) * 1.18)) +
  labs(title = "Distribución por raza/color", x = NULL, y = "% de internaciones") +
  tema_taller

p4c <- ggplot(tab_car_int, aes(x = reorder(categoria, n), y = pct_n, fill = categoria)) +
  geom_col(show.legend = FALSE) +
  geom_text(aes(label = sprintf("%.1f%%\n(Med: R$ %.0f)", pct_n, mediana)), hjust = -0.1, size = 3) +
  coord_flip() +
  scale_fill_manual(values = c("Electiva" = "#1D4ED8", "Urgencia" = "#DC2626")) +
  scale_y_continuous(limits = c(0, 115)) +
  labs(title = "Carácter de la internación", x = NULL, y = "% de internaciones") +
  tema_taller

tab_espec_top <- tab_espec[n >= 100]
p4d <- ggplot(tab_espec_top, aes(x = reorder(categoria, n), y = pct_n)) +
  geom_col(fill = "#4F46E5") +
  geom_text(aes(label = sprintf("%.1f%%", pct_n)), hjust = -0.15, size = 3.2) +
  coord_flip() +
  scale_y_continuous(limits = c(0, 115)) +
  labs(title = "Especialidad de la cama", x = NULL, y = "% de internaciones") +
  tema_taller

fig4 <- (p4a | p4b) / (p4c | p4d)
ggsave(file.path(DIR_FIG, "04_perfil_demografico_y_clinico.png"), fig4, width = 11, height = 7.5, dpi = 300)

# FIG 5: Costo según UCI, días de permanencia, desenlace y heterogeneidad hospitalaria
p5a <- ggplot(dt, aes(x = fifelse(uso_uci_bin == 1L, "Con UCI", "Sin UCI"), y = VAL_TOT,
                      fill = fifelse(uso_uci_bin == 1L, "Con UCI", "Sin UCI"))) +
  geom_boxplot(outlier.alpha = 0.12, outlier.size = 0.6, show.legend = FALSE) +
  scale_y_log10(labels = fmt_rs) +
  scale_fill_manual(values = c("Sin UCI" = "#60A5FA", "Con UCI" = "#EF4444")) +
  labs(title = "Costo según uso de UCI", x = NULL, y = "VAL_TOT (R$, log10)") +
  tema_taller

p5b <- ggplot(tab_estancia, aes(x = categoria, y = mediana)) +
  geom_col(fill = "#2563EB", alpha = 0.85) +
  geom_point(aes(y = media), color = "#DC2626", size = 2.5) +
  geom_line(aes(y = media, group = 1), color = "#DC2626", linewidth = 0.8) +
  scale_y_continuous(labels = fmt_rs) +
  labs(title = "Costo según días de permanencia",
       subtitle = "Barras: mediana | Línea roja: media",
       x = "Permanencia", y = "VAL_TOT (R$)") +
  tema_taller +
  theme(axis.text.x = element_text(angle = 25, hjust = 1))

p5c <- ggplot(dt, aes(x = desenlace_desc, y = VAL_TOT, fill = desenlace_desc)) +
  geom_boxplot(outlier.alpha = 0.12, outlier.size = 0.6, show.legend = FALSE) +
  scale_y_log10(labels = fmt_rs) +
  scale_fill_manual(values = c("Alta / Vivo" = "#10B981", "Óbito" = "#7F1D1D")) +
  labs(title = "Costo según desenlace", x = NULL, y = "VAL_TOT (R$, log10)") +
  tema_taller

hosp_30 <- tab_hosp[n >= 30]
p5d <- ggplot(hosp_30, aes(x = mediana, y = iqr)) +
  geom_point(aes(size = n, color = pct_faec), alpha = 0.55) +
  scale_x_continuous(labels = fmt_rs, limits = c(400, 3500)) +
  scale_y_continuous(labels = fmt_rs, limits = c(0, 2200)) +
  scale_color_viridis_c(option = "plasma", name = "% FAEC") +
  scale_size_continuous(range = c(1, 5), guide = "none") +
  labs(title = "Heterogeneidad entre hospitales (n ≥ 30 casos)",
       subtitle = sprintf("%s hospitales: amplia brecha entre medianas hospitalarias", fmt_int(nrow(hosp_30))),
       x = "Mediana de VAL_TOT del hospital (R$)", y = "IQR intra-hospital (R$)") +
  tema_taller

fig5 <- (p5a | p5c) / (p5b | p5d)
ggsave(file.path(DIR_FIG, "05_costo_uci_estancia_desenlace_hospital.png"), fig5, width = 11.5, height = 8.0, dpi = 300)

# FIG 6: Análisis de valores faltantes
falt <- fread(file.path(DIR_RESULT, "resumen_faltantes.csv"))
falt_nz <- falt[pct_total_ausente > 0]
if (nrow(falt_nz) > 0) {
  p6 <- ggplot(falt_nz, aes(x = reorder(variable, pct_total_ausente), y = pct_total_ausente)) +
    geom_col(fill = "#475569") +
    geom_text(aes(label = sprintf("%.2f%%", pct_total_ausente)), hjust = -0.1, size = 3.3) +
    coord_flip() +
    scale_y_continuous(limits = c(0, 112)) +
    labs(
      title = "Porcentaje de valores faltantes o 'sin información' en variables activas",
      subtitle = "Las variables principales (VAL_TOT, DIAG_PRINC, PROC_REA, SEXO, DIAS_PERM, CNES) presentan 0 % de faltantes",
      x = "Variable SIH-RD", y = "% de registros ausentes / no diligenciados",
      caption = "Nota: DIAGSEC1–3 son opcionales; FAEC_TP solo aplica a internaciones FAEC; FONTE_ORC existe desde marzo de 2025."
    ) +
    tema_taller
  ggsave(file.path(DIR_FIG, "06_valores_faltantes.png"), p6, width = 9.5, height = 5.0, dpi = 300)
}

# Guardar resumen compacto para Quarto
resumen_desc <- list(
  est_val_tot = est_val_tot,
  n_hospitales_30plus = nrow(hosp_30),
  mediana_hosp_p10 = round(as.numeric(quantile(hosp_30$mediana, 0.10)), 2),
  mediana_hosp_p90 = round(as.numeric(quantile(hosp_30$mediana, 0.90)), 2),
  edad_media = round(mean(dt$edad_anios, na.rm = TRUE), 2),
  edad_mediana = round(median(dt$edad_anios, na.rm = TRUE), 2),
  edad_iqr = round(IQR(dt$edad_anios, na.rm = TRUE), 2),
  pct_masculino = round(100 * mean(dt$SEXO == "1"), 2),
  pct_electiva = round(100 * mean(dt$CAR_INT == "01"), 2),
  pct_uci = round(100 * mean(dt$uso_uci_bin == 1L), 2),
  pct_obito = round(100 * mean(dt$MORTE == 1), 3),
  pct_fuera_munic = round(100 * mean(dt$fuera_municipio == 1L), 2),
  pct_fuera_uf = round(100 * mean(dt$fuera_uf == 1L), 2),
  pct_faec = round(100 * mean(dt$FINANC == "04"), 2),
  media_con_uci = round(mean(dt[uso_uci_bin == 1L, VAL_TOT]), 2),
  mediana_con_uci = round(median(dt[uso_uci_bin == 1L, VAL_TOT]), 2),
  media_sin_uci = round(mean(dt[uso_uci_bin == 0L, VAL_TOT]), 2),
  mediana_sin_uci = round(median(dt[uso_uci_bin == 0L, VAL_TOT]), 2),
  media_obito = round(mean(dt[MORTE == 1, VAL_TOT]), 2),
  mediana_obito = round(median(dt[MORTE == 1, VAL_TOT]), 2),
  media_alta = round(mean(dt[MORTE == 0, VAL_TOT]), 2),
  mediana_alta = round(median(dt[MORTE == 0, VAL_TOT]), 2)
)
saveRDS(resumen_desc, file.path(DIR_RESULT, "resumen_descriptivo.rds"))

dur <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)
cat(sprintf("=== [04_descriptivo.R] Finalizado en %.2f s | 6 figuras y 17 tablas generadas ===\n", dur))
