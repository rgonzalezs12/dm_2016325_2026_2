# 04_descriptivo.R - analisis descriptivo de las internaciones por artrosis
# Juan Felipe Rojas - 2016325
#
# Entrada: data/artrosis.rds (03_limpieza.R)
# Salida:  tablas en resultados/ y graficos en resultados/figuras/

library(dplyr)
library(ggplot2)
library(scales)

dir.create("resultados/figuras", recursive = TRUE, showWarnings = FALSE)
guardar <- function(tabla, nombre) {
  write.csv(tabla, file.path("resultados", paste0(nombre, ".csv")), row.names = FALSE)
}
grafico <- function(g, nombre, ancho = 8, alto = 5) {
  ggsave(file.path("resultados/figuras", paste0(nombre, ".png")), g,
         width = ancho, height = alto, dpi = 120, bg = "white")
}
azul <- "#2E86AB"
colores_art <- c("Cadera" = "#2E86AB", "Rodilla" = "#E07A5F")
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")

d <- readRDS("data/artrosis.rds")
d$artroplastia <- grepl("ARTROPLASTIA", d$nombre_solic)
# el precio depende de la fecha de ingreso (tabla SIGTAP nueva desde enero de 2025)
d$ingreso <- ifelse(d$anio_ingreso == "2025", "Ingreso en 2025", "Ingreso antes de 2025")
colores_ingreso <- c("Ingreso antes de 2025" = "#2E86AB", "Ingreso en 2025" = "#E07A5F")

# ---- archivos descargados: 27 estados x 24 meses ----
comp <- read.csv("resultados/completitud.csv")
g <- ggplot(comp, aes(sprintf("%d-%02d", anio, mes), uf, fill = filas / 1000)) +
  geom_tile(color = "white") +
  scale_fill_gradient(low = "#D6EAF8", high = azul, name = "Miles de\ninternaciones") +
  labs(title = "Archivos SIH-RD descargados (27 estados x 24 meses)",
       subtitle = "Cada cuadro es un archivo; el color es el numero de internaciones (todas las causas)",
       x = NULL, y = NULL) +
  theme_minimal() + theme(axis.text.x = element_text(angle = 90, vjust = 0.5, size = 7))
grafico(g, "completitud", alto = 6.5)

# ---- numero de internaciones por año, mes, estado y region ----
guardar(d %>% count(anio, articulacion) %>% tidyr::pivot_wider(names_from = articulacion, values_from = n) %>%
          mutate(Total = Cadera + Rodilla), "n_anio")

por_mes <- d %>% mutate(mes = as.Date(sprintf("%d-%02d-01", anio, MES_CMPT))) %>%
  count(mes, articulacion)
g <- ggplot(por_mes, aes(mes, n, color = articulacion)) +
  geom_line(linewidth = 1) + geom_point() +
  scale_color_manual(values = colores_art) +
  scale_x_date(date_labels = "%b %Y", date_breaks = "3 months") +
  labs(title = "Internaciones por artrosis por mes de competencia",
       x = NULL, y = "Internaciones", color = NULL) +
  theme_minimal() + theme(legend.position = "bottom")
grafico(g, "n_por_mes")

por_uf <- d %>% count(region, uf) %>% arrange(desc(n))
guardar(por_uf, "n_uf")
guardar(d %>% count(region) %>% mutate(pct = round(100 * n / sum(n), 1)), "n_region")
g <- ggplot(por_uf, aes(reorder(uf, n), n, fill = region)) +
  geom_col() + coord_flip() +
  scale_fill_brewer(palette = "Set2") +
  labs(title = "Internaciones por estado del hospital", x = NULL, y = "Internaciones", fill = "Region") +
  theme_minimal()
grafico(g, "n_por_uf", alto = 6)

# ---- distribucion del costo (VAL_TOT) ----
x <- d$VAL_TOT
m <- mean(x)
s <- sd(x)
resumen <- data.frame(
  n = length(x), media = m, mediana = median(x), desv_est = s, cv = s / m,
  minimo = min(x), p01 = quantile(x, .01), p25 = quantile(x, .25), p75 = quantile(x, .75),
  p99 = quantile(x, .99), maximo = max(x),
  asimetria = mean((x - m)^3) / s^3, curtosis = mean((x - m)^4) / s^4 - 3,
  n_extremos = sum(d$extremo), pct_costo_extremos = 100 * sum(x[d$extremo]) / sum(x),
  costo_total = sum(x))
guardar(resumen, "resumen_costo")
# que son las internaciones con costo extremo
guardar(d %>% filter(extremo) %>% group_by(proc_solic, nombre_solic) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), pct_uci = 100 * mean(uso_uci),
                    dias_mediana = median(dias_perm), .groups = "drop") %>% arrange(desc(n)),
        "extremos")
guardar(d %>% group_by(articulacion) %>%
          summarise(n = n(), media = mean(VAL_TOT), mediana = median(VAL_TOT),
                    p25 = quantile(VAL_TOT, .25), p75 = quantile(VAL_TOT, .75),
                    costo_total = sum(VAL_TOT)), "costo_articulacion")

g <- ggplot(d, aes(VAL_TOT)) +
  geom_histogram(bins = 80, fill = azul, color = "white", linewidth = 0.1) +
  geom_vline(xintercept = median(x), linetype = "dashed") +
  scale_x_log10(labels = reales) +
  labs(title = "Distribucion del costo por internacion (escala logaritmica)",
       subtitle = "La linea punteada es la mediana", x = "VAL_TOT", y = "Internaciones") +
  theme_minimal()
grafico(g, "hist_costo")

# ---- perfil: sexo, edad, raza, caracter, especialidad y otras ----
perfil_var <- c("articulacion", "tipo_artrosis", "bilateral", "sexo", "grupo_edad", "raza",
                "car_int", "espec", "complejidad", "financiacion", "tipo_uci", "salida",
                "nat_jur", "tipo_unidad")
perfil <- bind_rows(lapply(perfil_var, function(v) {
  d %>% group_by(categoria = as.character(.data[[v]])) %>%
    summarise(n = n(), costo_mediano = median(VAL_TOT), costo_medio = mean(VAL_TOT)) %>%
    mutate(variable = v, pct = 100 * n / sum(n))
})) %>% select(variable, categoria, n, pct, costo_mediano, costo_medio)
guardar(perfil, "perfil_categoricas")

g <- ggplot(d %>% filter(sexo != "Ignorado"), aes(edad, fill = articulacion)) +
  geom_histogram(binwidth = 2, color = "white", linewidth = 0.1) +
  facet_wrap(~sexo) +
  scale_fill_manual(values = colores_art) +
  labs(title = "Edad de los pacientes por sexo", x = "Edad (años)", y = "Internaciones", fill = NULL) +
  theme_minimal() + theme(legend.position = "bottom")
grafico(g, "edad_sexo")

# procedimientos mas comunes (nombre del SIGTAP)
proc <- d %>% group_by(proc_solic, nombre_solic) %>%
  summarise(n = n(), costo_mediano = median(VAL_TOT), pct_uci = 100 * mean(uso_uci),
            dias_mediana = median(dias_perm), .groups = "drop") %>%
  mutate(pct = 100 * n / sum(n)) %>% arrange(desc(n))
guardar(head(proc, 12), "procedimientos")

# ---- cambio de precios en enero de 2025 ----
# costo mediano por mes de ingreso de los 3 procedimientos mas comunes
por_mes_proc <- d %>% filter(proc_solic %in% head(proc$proc_solic, 3),
                             dt_inter >= as.Date("2024-01-01")) %>%
  mutate(mes = as.Date(format(dt_inter, "%Y-%m-01")),
         procedimiento = paste(proc_solic, substr(nombre_solic, 1, 45))) %>%
  group_by(mes, procedimiento) %>%
  summarise(n = n(), mediana = median(VAL_TOT), .groups = "drop")
g <- ggplot(por_mes_proc, aes(mes, mediana, color = procedimiento)) +
  geom_vline(xintercept = as.Date("2025-01-01"), linetype = "dashed", color = "grey40") +
  geom_line(linewidth = 1) + geom_point() +
  scale_color_manual(values = c(azul, "#E07A5F", "#6A994E")) +
  scale_y_continuous(labels = reales) +
  scale_x_date(date_labels = "%b %Y", date_breaks = "3 months") +
  labs(title = "Costo mediano por mes de ingreso de los 3 procedimientos mas comunes",
       subtitle = "La linea punteada marca enero de 2025, cuando cambio la tabla SIGTAP",
       x = "Mes de ingreso", y = "VAL_TOT mediano", color = NULL) +
  theme_minimal() + theme(legend.position = "bottom", legend.direction = "vertical")
grafico(g, "costo_por_mes")

# el precio depende de la fecha de ingreso y no del mes de la cuenta: en las cuentas
# de enero a marzo de 2025 hay internaciones que entraron en 2024 y se pagaron con
# la tabla vieja
guardar(d %>% filter(anio == 2025, MES_CMPT <= 3, proc_solic %in% head(proc$proc_solic, 3)) %>%
          group_by(mes_cuenta = MES_CMPT, anio_ingreso) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), .groups = "drop"),
        "precio_segun_ingreso")

# precio de tabla SIGTAP (SH + SA + SP) en dic-2024 y ene-2025 frente al costo observado
tabla_sigtap <- readRDS("data/aux/sigtap_valores.rds") %>%
  mutate(valor_tabla = vl_sh + vl_sa + vl_sp) %>%
  select(proc, competencia, valor_tabla) %>%
  tidyr::pivot_wider(names_from = competencia, values_from = valor_tabla, names_prefix = "tabla_")
cambio <- d %>% filter(proc_solic %in% head(proc$proc_solic, 6)) %>%
  group_by(proc_solic, nombre_solic) %>%
  summarise(n = n(), costo_mediano_2024 = median(VAL_TOT[anio_ingreso != "2025"]),
            costo_mediano_2025 = median(VAL_TOT[anio_ingreso == "2025"]), .groups = "drop") %>%
  left_join(tabla_sigtap, by = c("proc_solic" = "proc")) %>%
  arrange(desc(n))
guardar(cambio, "cambio_precios_2025")
guardar(d %>% group_by(anio) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), costo_medio = mean(VAL_TOT),
                    costo_total = sum(VAL_TOT),
                    pct_complemento_federal = 100 * mean(VAL_SH_FED + VAL_SP_FED > 0)),
        "costo_anio")
# financiacion segun el año de ingreso: con la tabla nueva el complemento federal casi
# desaparece y la diferencia entre FAEC y MAC se achica
guardar(d %>% group_by(anio_ingreso, financiacion) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT),
                    pct_complemento_federal = 100 * mean(VAL_SH_FED + VAL_SP_FED > 0), .groups = "drop"),
        "financiacion_anio")

# ---- costo segun estado, hospital, UCI, dias y desenlace ----
g <- ggplot(d, aes(reorder(uf, VAL_TOT, median), VAL_TOT)) +
  geom_boxplot(fill = azul, alpha = 0.6, outlier.size = 0.3, outlier.alpha = 0.3) +
  scale_y_log10(labels = reales) + coord_flip() +
  labs(title = "Costo por estado del hospital", x = NULL, y = "VAL_TOT (escala log)") +
  theme_minimal()
grafico(g, "costo_uf", alto = 7)
# para comparar estados con la misma cirugia y la misma tabla: costo mediano de las
# artroplastias que entraron en 2025
guardar(d %>% group_by(region, uf) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), pct_artroplastia = 100 * mean(artroplastia),
                    pct_faec = 100 * mean(financiacion == "FAEC"),
                    artroplastias_2025 = sum(artroplastia & anio_ingreso == "2025"),
                    mediano_artroplastia_2025 = median(VAL_TOT[artroplastia & anio_ingreso == "2025"]),
                    .groups = "drop") %>% arrange(costo_mediano),
        "costo_uf")

# costo segun el tamaño del municipio del hospital
guardar(d %>% mutate(poblacion = cut(pob_mun_hosp, c(0, 1e5, 5e5, 1e6, 3e6, Inf),
                                     labels = c("Menos de 100 mil", "100 a 500 mil", "500 mil a 1 millon",
                                                "1 a 3 millones", "Mas de 3 millones"))) %>%
          group_by(poblacion) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), pct_faec = 100 * mean(financiacion == "FAEC"),
                    pct_ingreso_2025 = 100 * mean(anio_ingreso == "2025"), pct_uci = 100 * mean(uso_uci)),
        "costo_poblacion_hospital")

g <- ggplot(d, aes(tipo_uci, VAL_TOT, fill = tipo_uci)) +
  geom_boxplot(alpha = 0.7, outlier.size = 0.3) +
  scale_y_log10(labels = reales) +
  labs(title = "Costo segun uso y tipo de UCI", x = NULL, y = "VAL_TOT (escala log)") +
  theme_minimal() + theme(legend.position = "none")
grafico(g, "costo_uci")
guardar(d %>% group_by(uso_uci) %>% summarise(n = n(), pct = 100 * n() / nrow(d),
          costo_mediano = median(VAL_TOT), costo_medio = mean(VAL_TOT),
          dias_uci_medio = mean(dias_uci)), "costo_uci")
# la comparacion de arriba mezcla procedimientos y años; dentro de una misma cirugia
# y la misma tabla (artroplastias que entraron en 2025) se ve mejor el efecto de la UCI
guardar(d %>% filter(artroplastia, anio_ingreso == "2025") %>%
          mutate(dias_uci = ifelse(dias_uci >= 4, "4 o mas", as.character(dias_uci))) %>%
          group_by(dias_uci) %>%
          summarise(n = n(), costo_mediano = median(VAL_TOT), costo_medio = mean(VAL_TOT)),
        "costo_uci_artroplastia_2025")

por_dias <- d %>% mutate(dias = pmin(dias_perm, 15)) %>% group_by(ingreso, dias) %>%
  summarise(n = n(), mediana = median(VAL_TOT), p25 = quantile(VAL_TOT, .25),
            p75 = quantile(VAL_TOT, .75), .groups = "drop")
guardar(por_dias, "costo_dias")
g <- ggplot(por_dias, aes(dias, mediana, color = ingreso, fill = ingreso)) +
  geom_ribbon(aes(ymin = p25, ymax = p75), alpha = 0.15, color = NA) +
  geom_line(linewidth = 1) + geom_point() +
  scale_color_manual(values = colores_ingreso, name = NULL) +
  scale_fill_manual(values = colores_ingreso, name = NULL) +
  scale_y_continuous(labels = reales) +
  scale_x_continuous(breaks = 0:15, labels = c(0:14, "15+")) +
  labs(title = "Costo mediano segun dias de permanencia y año de ingreso",
       subtitle = "La banda va del percentil 25 al 75", x = "Dias de permanencia", y = "VAL_TOT") +
  theme_minimal() + theme(legend.position = "bottom")
grafico(g, "costo_dias")

g <- ggplot(d, aes(salida, VAL_TOT)) +
  geom_boxplot(fill = azul, alpha = 0.6, outlier.size = 0.3) +
  scale_y_log10(labels = reales) +
  labs(title = "Costo segun el desenlace (motivo de salida)", x = NULL, y = "VAL_TOT (escala log)") +
  theme_minimal()
grafico(g, "costo_salida")

hosp <- d %>% group_by(CNES, uf, tipo_unidad) %>%
  summarise(n = n(), costo_mediano = median(VAL_TOT), costo_medio = mean(VAL_TOT),
            pct_uci = 100 * mean(uso_uci), camas = first(camas_total), .groups = "drop")
guardar(hosp %>% arrange(desc(n)) %>% head(10), "top_hospitales")
calidad_hosp <- data.frame(hospitales = nrow(hosp),
                           hosp_10_o_mas = sum(hosp$n >= 10),
                           p10_costo_mediano = quantile(hosp$costo_mediano[hosp$n >= 10], .1),
                           p90_costo_mediano = quantile(hosp$costo_mediano[hosp$n >= 10], .9))
guardar(calidad_hosp, "resumen_hospitales")
g <- ggplot(hosp %>% filter(n >= 10), aes(n, costo_mediano)) +
  geom_point(alpha = 0.5, color = azul) +
  scale_x_log10() + scale_y_continuous(labels = reales) +
  labs(title = "Costo mediano de cada hospital frente a su numero de internaciones",
       subtitle = "Hospitales con 10 o mas internaciones por artrosis",
       x = "Internaciones del hospital (escala log)", y = "Costo mediano") +
  theme_minimal()
grafico(g, "costo_hospital")

# ---- valores faltantes ----
faltantes <- data.frame(
  variable = c("edad", "raza", "camas del hospital (CNES)", "tipo de unidad (CNES)",
               "poblacion municipio residencia", "poblacion municipio hospital",
               "diagnostico secundario", "procedimiento con nombre en SIGTAP"),
  pct_faltante = c(mean(is.na(d$edad)), mean(d$raza == "Sin informacion"),
                   mean(is.na(d$camas_total)), mean(d$tipo_unidad == "Sin dato"),
                   mean(is.na(d$pob_mun_res)), mean(is.na(d$pob_mun_hosp)),
                   mean(!d$tiene_diag_sec), mean(is.na(d$nombre_solic))) * 100)
guardar(faltantes, "faltantes")
g <- ggplot(faltantes, aes(reorder(variable, pct_faltante), pct_faltante)) +
  geom_col(fill = azul) + coord_flip() +
  geom_text(aes(label = sprintf("%.1f%%", pct_faltante)), hjust = -0.1, size = 3.5) +
  expand_limits(y = 100) +
  labs(title = "Porcentaje de datos faltantes", x = NULL, y = "% de internaciones") +
  theme_minimal()
grafico(g, "faltantes")

cat("Descriptivo listo\n")
