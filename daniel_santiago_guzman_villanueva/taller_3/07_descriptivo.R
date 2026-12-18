# Taller 3 - Análisis descriptivo (4.4)
# Entrada : datos/internaciones.rds (todas las internaciones consolidadas, incluye ESPEC 87)
#           datos/modelo_base.rds   (población de modelamiento, costo observado)
# Salida  : tablas en salidas/tablas/ y figuras en salidas/figuras/

# Tourner dans le vide, vide. (Indila. 2014)

library(dplyr)
library(ggplot2)
dir.create(file.path("salidas", "tablas"),  recursive = TRUE, showWarnings = FALSE)
dir.create(file.path("salidas", "figuras"), recursive = TRUE, showWarnings = FALSE)

vide <- function(x) is.na(x) | !grepl("[^[:space:]]", x, useBytes = TRUE)
guardar <- function(df, nombre) write.csv(df, file.path("salidas", "tablas", nombre), row.names = FALSE)
figura  <- function(p, nombre, w = 8, h = 5)
  ggsave(file.path("salidas", "figuras", nombre), p, width = w, height = h, dpi = 150)

todas <- readRDS(file.path("datos", "internaciones.rds"))
d     <- readRDS(file.path("datos", "modelo_base.rds"))

uf_lookup <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
               "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
               "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
               "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
               "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
               "52" = "GO", "53" = "DF")
region_lookup <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste",
                   "4" = "Sul", "5" = "Centro-Oeste")

# ---- 1. Número de internaciones (población completa: 143.905) ---------------
todas <- todas %>%
  mutate(anio = format(f_inter, "%Y"), mes = format(f_inter, "%Y-%m"),
         uf = unname(uf_lookup[substr(MUNIC_MOV, 1, 2)]),
         region = unname(region_lookup[substr(MUNIC_MOV, 1, 1)]))
por_anio   <- count(todas, anio);   print(por_anio)
por_mes    <- count(todas, mes)
por_uf     <- count(todas, uf, sort = TRUE)
por_region <- count(todas, region, sort = TRUE); print(por_region)
guardar(por_anio, "n_por_anio.csv"); guardar(por_mes, "n_por_mes.csv")
guardar(por_uf, "n_por_uf.csv");     guardar(por_region, "n_por_region.csv")

figura(ggplot(por_mes %>% filter(mes >= "2023-12"), aes(mes, n, group = 1)) +
         geom_line() + geom_point() +
         labs(x = "Mes de ingreso", y = "Internaciones",
              title = "Internaciones F30-F39 por mes de ingreso") +
         theme_minimal() + theme(axis.text.x = element_text(angle = 90, vjust = .5)),
       "internaciones_por_mes.png")

# ---- 2. Distribución de VAL_TOT (población de modelamiento) -----------------
y <- d$val_tot
asimetria <- mean((y - mean(y))^3) / mean((y - mean(y))^2)^1.5
q <- quantile(y, c(.01, .05, .25, .5, .75, .95, .99, .999))
iqr_lim <- quantile(y, .75) + 1.5 * IQR(y)
resumen_costo <- tibble(
  n = length(y), media = mean(y), mediana = median(y), de = sd(y),
  cv = sd(y) / mean(y), asimetria = asimetria, minimo = min(y), maximo = max(y),
  p99 = q[["99%"]], n_extremos_iqr = sum(y > iqr_lim),
  pct_extremos_iqr = 100 * mean(y > iqr_lim),
  pct_costo_top1pct = 100 * sum(y[y >= q[["99%"]]]) / sum(y))
print(t(resumen_costo)); guardar(resumen_costo, "resumen_val_tot.csv")

figura(ggplot(d, aes(val_tot)) + geom_histogram(bins = 60) +
         scale_x_log10(labels = scales::label_number()) +
         labs(x = "VAL_TOT (R$, escala log)", y = "Internaciones",
              title = "Distribución del costo total por internación") + theme_minimal(),
       "hist_val_tot_log.png")

# ---- 3. Distribución por sexo, edad, raza, carácter y especialidad ----------
tab_costo <- function(df, var) {
  df %>% group_by(.data[[var]]) %>%
    summarise(n = n(), pct = 100 * n() / nrow(df), media = mean(val_tot),
              mediana = median(val_tot), p90 = quantile(val_tot, .9),
              costo_total = sum(val_tot), .groups = "drop") %>%
    arrange(desc(n))
}
for (v in c("sexo", "grupo_edad", "raza", "CAR_INT", "ESPEC", "region", "uf_hosp",
            "uso_uci", "morte", "diag3")) {
  t <- tab_costo(d, v); cat("\n---", v, "---\n"); print(t, n = 30)
  guardar(t, paste0("costo_por_", v, ".csv"))
}
# Especialidad de cama en TODAS las internaciones (incluye el 87 sin valor)
esp_todas <- count(todas, ESPEC, sort = TRUE); print(esp_todas)
guardar(esp_todas, "n_por_espec_todas.csv")

# ---- 4. Costo según estado, hospital, UCI, días y desenlace -----------------
hosp <- d %>% group_by(CNES) %>%
  summarise(n = n(), mediana_costo = median(val_tot), media_costo = mean(val_tot),
            mediana_dias = median(dias_total),
            costo_por_dia = sum(val_tot) / sum(dias_total), .groups = "drop") %>%
  arrange(desc(n))
print(head(hosp, 15)); guardar(hosp, "costo_por_hospital.csv")

figura(ggplot(d, aes(reorder(uf_hosp, val_tot, median), val_tot)) +
         geom_boxplot(outlier.alpha = .1) + scale_y_log10() + coord_flip() +
         labs(x = "Estado del hospital", y = "VAL_TOT (R$, escala log)",
              title = "Costo por estado") + theme_minimal(), "costo_por_estado.png", h = 7)
figura(ggplot(d, aes(factor(uso_uci, labels = c("sin UCI", "con UCI")), val_tot)) +
         geom_boxplot() + scale_y_log10() +
         labs(x = NULL, y = "VAL_TOT (R$, escala log)", title = "Costo según uso de UCI") +
         theme_minimal(), "costo_por_uci.png", w = 5)
figura(ggplot(d, aes(dias_total, val_tot, colour = factor(uso_uci))) +
         geom_point(alpha = .15, size = .6) + scale_x_log10() + scale_y_log10() +
         labs(x = "Días de permanencia (escala log)", y = "VAL_TOT (R$, escala log)",
              colour = "Usó UCI", title = "Costo vs. días de permanencia") + theme_minimal(),
       "costo_vs_dias.png")
cat("\nCorrelación de Spearman costo ~ días:",
    cor(d$val_tot, d$dias_total, method = "spearman"), "\n")

# ---- 5. Valores faltantes ----------------------------------------------------
faltantes <- tibble(
  variable = names(d),
  pct_faltante = sapply(d, function(x)
    100 * mean(if (is.character(x)) vide(x) else is.na(x)))) %>%
  filter(pct_faltante > 0) %>% arrange(desc(pct_faltante))
print(faltantes, n = 30); guardar(faltantes, "valores_faltantes.csv")
cat("\nNOTA: DIAGSEC1-5 vacíos = 'sin diagnóstico secundario', no dato perdido.\n")

