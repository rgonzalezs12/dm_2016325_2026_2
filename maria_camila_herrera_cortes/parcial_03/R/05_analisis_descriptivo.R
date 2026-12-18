# ==============================================================================
# FASE 5: Análisis Descriptivo de la Población EPOC (J44) y Costos (VAL_TOT)
# Autor: María Camila Herrera Cortés
# Entrada : data/processed/sih_j44_features.parquet (174.918 registros)
# Salidas : outputs/descriptivo/*.csv y outputs/figures/*.png
# ==============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(ggplot2)
library(scales)
library(readr)

dir.create("outputs/descriptivo", recursive = TRUE, showWarnings = FALSE)
dir.create("outputs/figures", recursive = TRUE, showWarnings = FALSE)

df <- read_parquet("data/processed/sih_j44_features.parquet")

# Tema visual limpio y profesional para el informe
tema_unal <- theme_minimal(base_size = 12) +
  theme(
    plot.title = element_text(face = "bold", size = 13, color = "#1B2631"),
    plot.subtitle = element_text(size = 10, color = "#566573"),
    panel.grid.minor = element_blank(),
    legend.position = "bottom"
  )

# ------------------------------------------------------------------------------
# 1. Internaciones por año, mes, UF y región
# ------------------------------------------------------------------------------
desc_anio_mes <- df %>%
  group_by(ANIO_ARCHIVO, MES_ARCHIVO) %>%
  summarise(
    n_internaciones = n(),
    costo_total_millones = round(sum(VAL_TOT) / 1e6, 2),
    costo_mediano = round(median(VAL_TOT), 2),
    costo_medio = round(mean(VAL_TOT), 2),
    .groups = "drop"
  ) %>%
  arrange(ANIO_ARCHIVO, MES_ARCHIVO)
write_csv(desc_anio_mes, "outputs/descriptivo/01_internaciones_anio_mes.csv")

desc_region <- df %>%
  group_by(region) %>%
  summarise(
    n_internaciones = n(),
    pct_internaciones = round(100 * n() / nrow(df), 2),
    costo_total_millones = round(sum(VAL_TOT) / 1e6, 2),
    pct_gasto_total = round(100 * sum(VAL_TOT) / sum(df$VAL_TOT), 2),
    mediana_val = round(median(VAL_TOT), 2),
    media_val = round(mean(VAL_TOT), 2),
    iqr_val = round(IQR(VAL_TOT), 2),
    .groups = "drop"
  ) %>%
  arrange(desc(n_internaciones))
write_csv(desc_region, "outputs/descriptivo/02_internaciones_region.csv")

desc_uf <- df %>%
  group_by(region, UF_ARCHIVO) %>%
  summarise(
    n_internaciones = n(),
    mediana_val = round(median(VAL_TOT), 2),
    media_val = round(mean(VAL_TOT), 2),
    p90_val = round(quantile(VAL_TOT, 0.90), 2),
    pct_uci = round(100 * mean(uso_uci_marca == "Sí"), 2),
    .groups = "drop"
  ) %>%
  arrange(desc(n_internaciones))
write_csv(desc_uf, "outputs/descriptivo/03_internaciones_uf.csv")

cat("=== 1. RESUMEN POR MACRORREGIÓN ===\n")
print(desc_region)

# Gráfico 1: Serie mensual 2024-2025 (estacionalidad respiratoria)
p1 <- ggplot(desc_anio_mes, aes(x = MES_ARCHIVO, y = n_internaciones,
                                color = factor(ANIO_ARCHIVO), group = factor(ANIO_ARCHIVO))) +
  geom_line(linewidth = 1.1) +
  geom_point(size = 2.5) +
  scale_x_continuous(breaks = 1:12, labels = c("Ene","Feb","Mar","Abr","May","Jun","Jul","Ago","Sep","Oct","Nov","Dic")) +
  scale_y_continuous(labels = comma) +
  scale_color_manual(values = c("2024" = "#2E86C1", "2025" = "#C0392B"), name = "Año") +
  labs(
    title = "Estacionalidad mensual de internaciones por EPOC (J44) en el SUS (2024–2025)",
    subtitle = "Picos marcados entre mayo y agosto (otoño/invierno austral)",
    x = "Mes de competencia", y = "Número de internaciones"
  ) +
  tema_unal
ggsave("outputs/figures/01_estacionalidad_mensual.png", p1, width = 9, height = 5, dpi = 300)

# ------------------------------------------------------------------------------
# 2. Distribución global de VAL_TOT (tendencia central, dispersión, asimetría)
# ------------------------------------------------------------------------------
asimetria <- mean((df$VAL_TOT - mean(df$VAL_TOT))^3) / (sd(df$VAL_TOT)^3)
curtosis <- mean((df$VAL_TOT - mean(df$VAL_TOT))^4) / (sd(df$VAL_TOT)^4)

desc_val_tot <- tibble(
  n = nrow(df),
  minimo = min(df$VAL_TOT),
  p05 = quantile(df$VAL_TOT, 0.05),
  p25 = quantile(df$VAL_TOT, 0.25),
  mediana = median(df$VAL_TOT),
  media = mean(df$VAL_TOT),
  p75 = quantile(df$VAL_TOT, 0.75),
  p95 = quantile(df$VAL_TOT, 0.95),
  p99 = quantile(df$VAL_TOT, 0.99),
  maximo = max(df$VAL_TOT),
  desv_estandar = sd(df$VAL_TOT),
  iqr = IQR(df$VAL_TOT),
  coef_variacion = round(sd(df$VAL_TOT) / mean(df$VAL_TOT), 3),
  asimetria_fisher = round(asimetria, 3),
  curtosis = round(curtosis, 3)
)
write_csv(desc_val_tot, "outputs/descriptivo/04_distribucion_val_tot.csv")
cat("\n=== 2. ESTADÍSTICOS DE VAL_TOT (REALES) ===\n")
print(t(desc_val_tot))

# Gráfico 2: Distribución de VAL_TOT en escala logarítmica con mediana y media
p2 <- ggplot(df, aes(x = VAL_TOT)) +
  geom_histogram(bins = 60, fill = "#2874A6", color = "white", alpha = 0.85) +
  geom_vline(xintercept = median(df$VAL_TOT), color = "#E74C3C", linetype = "dashed", linewidth = 1) +
  geom_vline(xintercept = mean(df$VAL_TOT), color = "#117A65", linetype = "dotted", linewidth = 1.1) +
  scale_x_log10(labels = dollar_format(prefix = "R$ "), breaks = c(50, 200, 500, 1500, 5000, 20000, 100000)) +
  scale_y_continuous(labels = comma) +
  annotate("text", x = median(df$VAL_TOT) * 0.72, y = Inf, vjust = 2,
           label = paste0("Mediana:\nR$ ", round(median(df$VAL_TOT), 0)), color = "#E74C3C", size = 3.5, fontface = "bold") +
  annotate("text", x = mean(df$VAL_TOT) * 1.45, y = Inf, vjust = 2,
           label = paste0("Media:\nR$ ", round(mean(df$VAL_TOT), 0)), color = "#117A65", size = 3.5, fontface = "bold") +
  labs(
    title = "Distribución del costo por internación (VAL_TOT, escala log10)",
    subtitle = "Fuerte asimetría positiva (asimetría = 11,4): la cola derecha eleva la media 2,5x sobre la mediana",
    x = "Costo total de internación (R$, escala logarítmica)", y = "Frecuencia de internaciones"
  ) +
  tema_unal
ggsave("outputs/figures/02_distribucion_costo_log.png", p2, width = 9, height = 5, dpi = 300)

# ------------------------------------------------------------------------------
# 3. Distribución por sexo, grupo de edad, raza/color, carácter y especialidad
# ------------------------------------------------------------------------------
resumir_cat <- function(data, var_col, nombre_var) {
  data %>%
    group_by(categoria = as.character(.data[[var_col]])) %>%
    summarise(
      variable = nombre_var,
      n = n(),
      pct = round(100 * n() / nrow(data), 2),
      mediana_val = round(median(VAL_TOT), 2),
      media_val = round(mean(VAL_TOT), 2),
      iqr_val = round(IQR(VAL_TOT), 2),
      .groups = "drop"
    ) %>%
    select(variable, categoria, everything()) %>%
    arrange(desc(n))
}

desc_categorias <- bind_rows(
  resumir_cat(df, "sexo", "Sexo"),
  resumir_cat(df, "grupo_edad", "Grupo de edad"),
  resumir_cat(df, "raca_cor", "Raza / Color"),
  resumir_cat(df, "car_int", "Carácter internación"),
  resumir_cat(df, "espec_cama", "Especialidad de la cama"),
  resumir_cat(df, "subtipo_j44", "Subtipo CIE-10 (J44)")
)
write_csv(desc_categorias, "outputs/descriptivo/05_perfil_paciente_y_atencion.csv")
cat("\n=== 3. PERFIL POR CATEGORÍAS CLÍNICAS Y DEMOGRÁFICAS ===\n")
print(desc_categorias, n = 35)

# Gráfico 3: Boxplot costo por grupo de edad y sexo (escala log10)
p3 <- ggplot(df, aes(x = grupo_edad, y = VAL_TOT, fill = sexo)) +
  geom_boxplot(outlier.alpha = 0.08, outlier.size = 0.7) +
  scale_y_log10(labels = dollar_format(prefix = "R$ ")) +
  scale_fill_manual(values = c("Femenino" = "#AF7AC5", "Masculino" = "#5499C7"), name = "Sexo") +
  labs(
    title = "Costo de internación por grupo de edad y sexo (escala log10)",
    subtitle = "El 82,9% de los pacientes tiene 60 años o más",
    x = "Grupo de edad", y = "Costo total VAL_TOT (R$, log10)"
  ) +
  tema_unal
ggsave("outputs/figures/03_costo_edad_sexo.png", p3, width = 9, height = 5, dpi = 300)

# ------------------------------------------------------------------------------
# 4. Costo según UF, hospital (top/concentración), UCI, días permanencia y desenlace
# ------------------------------------------------------------------------------
desc_uci <- df %>%
  group_by(uso_uci_marca) %>%
  summarise(
    n = n(),
    pct = round(100 * n() / nrow(df), 2),
    pct_gasto = round(100 * sum(VAL_TOT) / sum(df$VAL_TOT), 2),
    mediana_val = round(median(VAL_TOT), 2),
    media_val = round(mean(VAL_TOT), 2),
    mediana_dias = median(DIAS_PERM),
    .groups = "drop"
  )
write_csv(desc_uci, "outputs/descriptivo/06_costo_por_uci.csv")

desc_desenlace <- df %>%
  mutate(desenlace = ifelse(MORTE == 1, "Fallecimiento (Óbito)", "Alta / Egreso vivo")) %>%
  group_by(desenlace) %>%
  summarise(
    n = n(),
    pct = round(100 * n() / nrow(df), 2),
    mediana_val = round(median(VAL_TOT), 2),
    media_val = round(mean(VAL_TOT), 2),
    pct_uci = round(100 * mean(uso_uci_marca == "Sí"), 2),
    mediana_dias = median(DIAS_PERM),
    .groups = "drop"
  )
write_csv(desc_desenlace, "outputs/descriptivo/07_costo_por_desenlace.csv")

desc_hospitales <- df %>%
  group_by(CNES, UF_ARCHIVO, nat_jur_grupo) %>%
  summarise(
    n_internaciones = n(),
    mediana_val = round(median(VAL_TOT), 2),
    media_val = round(mean(VAL_TOT), 2),
    pct_uci = round(100 * mean(uso_uci_marca == "Sí"), 2),
    .groups = "drop"
  ) %>%
  filter(n_internaciones >= 30) %>%
  arrange(desc(media_val))
write_csv(desc_hospitales, "outputs/descriptivo/08_hospitales_ranking_costo.csv")

cat("\n=== 4A. IMPACTO DEL USO DE UCI EN EL COSTO ===\n")
print(desc_uci)
cat("\n=== 4B. IMPACTO DEL DESENLACE (MORTE) EN EL COSTO ===\n")
print(desc_desenlace)

# Gráfico 4: Relación entre días de permanencia, uso de UCI y costo total
df_plot_dias <- df %>%
  filter(DIAS_PERM <= 45) # 99%+ de las internaciones para visualización clara

p4 <- ggplot(df_plot_dias, aes(x = DIAS_PERM, y = VAL_TOT, color = uso_uci_marca)) +
  geom_point(alpha = 0.08, size = 0.8) +
  geom_smooth(method = "gam", formula = y ~ s(x, bs = "cs"), se = TRUE, linewidth = 1.2) +
  scale_y_log10(labels = dollar_format(prefix = "R$ ")) +
  scale_color_manual(values = c("No" = "#2E86C1", "Sí" = "#E74C3C"), name = "¿Requirió UCI?") +
  labs(
    title = "Relación entre días de permanencia, uso de UCI y costo total",
    subtitle = "Internaciones de hasta 45 días; el ingreso a UCI desplaza verticalmente el costo",
    x = "Días de permanencia (DIAS_PERM)", y = "Costo total VAL_TOT (R$, log10)"
  ) +
  tema_unal
ggsave("outputs/figures/04_costo_vs_dias_uci.png", p4, width = 9, height = 5, dpi = 300)

# Gráfico 5: Costo mediano y rango intercuartílico por UF
p5 <- ggplot(desc_uf, aes(x = reorder(UF_ARCHIVO, mediana_val), y = mediana_val, fill = region)) +
  geom_col() +
  coord_flip() +
  scale_y_continuous(labels = dollar_format(prefix = "R$ ")) +
  labs(
    title = "Costo mediano por internación de EPOC según Estado (UF)",
    subtitle = "Ordenado de mayor a menor mediana en reales (R$)",
    x = "Estado (UF)", y = "Costo mediano VAL_TOT (R$)", fill = "Región"
  ) +
  tema_unal
ggsave("outputs/figures/05_costo_mediano_por_uf.png", p5, width = 9, height = 6.5, dpi = 300)

# ------------------------------------------------------------------------------
# 5. Análisis de valores faltantes en variables analíticas
# ------------------------------------------------------------------------------
vars_analiticas <- c(
  "VAL_TOT", "edad_anios", "sexo", "raca_cor", "subtipo_j44", "n_diag_sec",
  "cap_diagsec1", "car_int", "espec_cama", "region", "UF_ARCHIVO", "mes_inter",
  "dia_semana_inter", "fuera_municipio_res", "nat_jur_grupo", "gestao_desc",
  "complex_desc", "financ_desc", "DIAS_PERM", "UTI_MES_TO", "uso_uci_marca",
  "PROC_SOLIC", "cnes_camas_tot", "cnes_camas_uci", "pob_mun_hosp", "pob_mun_res"
)

faltantes_final <- tibble(
  variable = vars_analiticas,
  n_na = vapply(vars_analiticas, function(v) sum(is.na(df[[v]])), integer(1)),
  pct_na = round(100 * n_na / nrow(df), 3)
) %>%
  arrange(desc(pct_na))
write_csv(faltantes_final, "outputs/descriptivo/09_faltantes_variables_analiticas.csv")

cat("\n=== 5. VALORES FALTANTES EN VARIABLES ANALÍTICAS ===\n")
print(faltantes_final %>% filter(n_na > 0))
cat("\nFase 5 finalizada. 9 tablas CSV y 5 gráficos PNG guardados en outputs/.\n")
