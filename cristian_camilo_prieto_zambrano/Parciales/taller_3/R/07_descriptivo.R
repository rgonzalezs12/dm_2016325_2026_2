# =============================================================================
# 07_descriptivo.R
# Taller 3 - Minería de Datos (2016325)
#
# Análisis descriptivo de la población de estudio (sección 4.4):
#   1. Análisis de faltantes (antes de excluir edades inválidas).
#   2. Número de internaciones por año, mes, estado y región.
#   3. Distribución de VAL_TOT: tendencia central, dispersión, asimetría,
#      extremos y concentración del gasto.
#   4. Distribución por sexo, edad, raza o color, carácter de la internación,
#      especialidad de la cama y tipo de ACV.
#   5. Costo según estado, hospital, uso de UCI, días de permanencia y
#      desenlace.
# Guarda tablas en tablas/ y figuras en figuras/ (se usan en taller_3.qmd).
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/07_descriptivo.R")
# =============================================================================

library(dplyr)
library(ggplot2)
source(file.path("R", "estilo.R"))

dir.create("tablas", showWarnings = FALSE)
guardar <- guardar_fig
tabla <- function(d, nombre) write.csv(d, file.path("tablas", nombre), row.names = FALSE)
reales <- function(x) paste0("R$ ", num_es(round(x)))

acv0 <- readRDS(file.path("data", "acv_limpio.rds"))

# =============================================================================
# 1. Faltantes
# =============================================================================
vacio <- function(x) {
  if (is.character(x) || is.factor(x)) is.na(x) | trimws(as.character(x)) == ""
  else is.na(x)
}
faltantes <- data.frame(variable = names(acv0),
                        n_faltante = sapply(acv0, function(x) sum(vacio(x))),
                        row.names = NULL) |>
  mutate(pct = round(100 * n_faltante / nrow(acv0), 3)) |>
  filter(n_faltante > 0) |>
  arrange(desc(pct))
tabla(faltantes, "faltantes.csv")
cat("== Variables con faltantes (tras la limpieza) ==\n")
print(faltantes, row.names = FALSE)

acv <- acv0 |> filter(!is.na(edad))
v   <- acv$VAL_TOT
cat("\nPoblación de estudio:", nrow(acv), "internaciones\n")

# =============================================================================
# 2. Internaciones por año, mes, estado y región
# =============================================================================
por_anio <- acv |> count(anio_cmpt, name = "internaciones") |>
  mutate(gasto_total = round(tapply(v, acv$anio_cmpt, sum)[as.character(anio_cmpt)]))
tabla(por_anio, "por_anio.csv")
cat("\n== Por año de competencia ==\n"); print(por_anio)

por_mes <- acv |> count(anio_cmpt, mes_cmpt, name = "internaciones") |>
  mutate(fecha = as.Date(sprintf("%d-%02d-01", anio_cmpt, mes_cmpt)))
tabla(por_mes, "por_mes.csv")
prom_anio <- por_mes |> group_by(anio_cmpt) |>
  summarise(prom = mean(internaciones), ini = min(fecha), fin = max(fecha), .groups = "drop")
g <- ggplot(por_mes, aes(fecha, internaciones)) +
  geom_segment(data = prom_anio, aes(x = ini, xend = fin, y = prom, yend = prom),
               inherit.aes = FALSE, color = COL$gris_dato, linewidth = 0.4) +
  geom_text(data = prom_anio, aes(x = ini, y = prom, label = paste0("Promedio ", anio_cmpt,
                                                                    ": ", num_es(round(prom)))),
            inherit.aes = FALSE, vjust = -0.7, hjust = 0, size = 3, color = COL$tinta2,
            family = TIPO) +
  geom_line(color = COL$azul, linewidth = 0.8) +
  geom_point(shape = 21, fill = COL$azul, color = "white", size = 2.6, stroke = 0.8) +
  scale_y_continuous(labels = num_es, limits = c(0, NA), expand = expansion(c(0, 0.08))) +
  scale_x_date(date_breaks = "3 months", date_labels = "%b\n%Y") +
  labs(title = "Internaciones por ACV pagadas por el SUS, por mes",
       subtitle = "Mes de competencia (mes en que se procesó el pago)",
       x = NULL, y = "Internaciones", caption = FUENTE_DATOS)
guardar(g, "desc_por_mes.png")

por_uf <- acv |>
  group_by(region, uf_hosp) |>
  summarise(internaciones = n(), mediana = median(VAL_TOT), media = mean(VAL_TOT),
            pct_uci = 100 * mean(uci), .groups = "drop") |>
  mutate(pct = round(100 * internaciones / sum(internaciones), 2),
         across(c(mediana, media, pct_uci), ~ round(.x, 1))) |>
  arrange(desc(internaciones))
tabla(por_uf, "por_uf.csv")
por_region <- acv |>
  group_by(region) |>
  summarise(internaciones = n(), mediana = round(median(VAL_TOT), 1),
            media = round(mean(VAL_TOT), 1), pct_uci = round(100 * mean(uci), 1),
            .groups = "drop") |>
  mutate(pct = round(100 * internaciones / sum(internaciones), 2)) |>
  arrange(desc(internaciones))
tabla(por_region, "por_region.csv")
cat("\n== Por región ==\n"); print(por_region)

orden_region <- por_region$region
g <- por_uf |>
  mutate(region = factor(region, levels = orden_region)) |>
  ggplot(aes(internaciones, reorder(uf_hosp, internaciones))) +
  geom_col(fill = COL$azul, width = 0.62) +
  geom_text(aes(label = num_es(internaciones)), hjust = -0.15, size = 2.8,
            color = COL$tinta2, family = TIPO) +
  facet_grid(region ~ ., scales = "free_y", space = "free_y", switch = "y") +
  scale_x_continuous(labels = num_es, expand = expansion(c(0, 0.15))) +
  labs(title = "Internaciones por estado del hospital",
       subtitle = "Estados agrupados por región, 2024–2025",
       x = "Internaciones", y = NULL, caption = FUENTE_DATOS) +
  tema_taller(rejilla = "x") +
  theme(strip.placement = "outside", strip.text.y.left = element_text(angle = 0, hjust = 1,
                                                                     face = "bold"))
guardar(g, "desc_por_uf.png", alto = 7.5)

# =============================================================================
# 3. Distribución de VAL_TOT
# =============================================================================
q <- quantile(v, c(0.01, 0.05, 0.25, 0.5, 0.75, 0.95, 0.99, 0.999))
lim_ext <- q[["75%"]] + 3 * IQR(v)
orden <- sort(v, decreasing = TRUE)
resumen_val <- data.frame(
  medida = c("n", "Media", "Mediana", "Desviación estándar", "Coef. de variación (%)",
             "Rango intercuartílico", "Mínimo", "Máximo",
             "Asimetría", "Curtosis (exceso)",
             paste0("Percentil ", c(1, 5, 25, 50, 75, 95, 99, 99.9)),
             "Límite de extremos (Q3 + 3·RIC)", "Internaciones sobre el límite",
             "% del gasto en el 1 % más caro", "% del gasto en el 10 % más caro",
             "Gasto total (R$ millones)"),
  valor = c(length(v), mean(v), median(v), sd(v), 100 * sd(v) / mean(v),
            IQR(v), min(v), max(v),
            mean((v - mean(v))^3) / sd(v)^3, mean((v - mean(v))^4) / sd(v)^4 - 3,
            unname(q), lim_ext, sum(v > lim_ext),
            100 * sum(orden[seq_len(ceiling(0.01 * length(v)))]) / sum(v),
            100 * sum(orden[seq_len(ceiling(0.10 * length(v)))]) / sum(v),
            sum(v) / 1e6)
) |> mutate(valor = round(valor, 2))
tabla(resumen_val, "val_tot_resumen.csv")
cat("\n== VAL_TOT ==\n"); print(resumen_val, row.names = FALSE)

refs <- data.frame(x = c(median(v), mean(v)),
                   etiqueta = c(paste0("Mediana\n", reales(median(v))),
                                paste0("Media\n", reales(mean(v)))))
g <- ggplot(acv, aes(VAL_TOT)) +
  geom_histogram(bins = 70, fill = COL$azul, color = "white", linewidth = 0.25) +
  geom_vline(data = refs, aes(xintercept = x), color = COL$tinta, linewidth = 0.35) +
  geom_label(data = refs, aes(x = x, y = Inf, label = etiqueta), vjust = 1.15,
             hjust = c(1.06, -0.06), size = 3, color = COL$tinta, family = TIPO,
             lineheight = 0.95, fill = "white", label.size = 0,
             label.padding = unit(2, "pt")) +
  scale_x_log10(labels = reales_es, breaks = c(30, 100, 300, 1000, 3000, 10000, 30000, 100000)) +
  scale_y_continuous(labels = num_es, expand = expansion(c(0, 0.22))) +
  labs(title = "Distribución del costo por internación",
       subtitle = "VAL_TOT en escala logarítmica: la mayoría cuesta menos de R$ 2.000, pero la cola llega a R$ 168.000",
       x = "Costo de la internación (escala log)", y = "Internaciones", caption = FUENTE_DATOS)
guardar(g, "desc_val_tot.png")

curva <- data.frame(pct_internaciones = 100 * seq_along(orden) / length(orden),
                    pct_gasto = 100 * cumsum(orden) / sum(orden))
curva <- curva[unique(round(seq(1, nrow(curva), length.out = 2000))), ]
hitos <- data.frame(x = c(1, 10),
                    y = c(100 * sum(orden[seq_len(ceiling(0.01 * length(v)))]) / sum(v),
                          100 * sum(orden[seq_len(ceiling(0.10 * length(v)))]) / sum(v)))
hitos$etiqueta <- paste0("El ", c("1", "10"), " % más caro\n= ", pct_es(hitos$y, 0), " del gasto")
g <- ggplot(curva, aes(pct_internaciones, pct_gasto)) +
  geom_abline(color = COL$eje, linewidth = 0.4) +
  annotate("text", x = 62, y = 55, label = "Gasto repartido por igual", angle = 33,
           size = 2.8, color = COL$tinta2, family = TIPO) +
  geom_line(color = COL$azul, linewidth = 0.9) +
  geom_point(data = hitos, aes(x, y), shape = 21, fill = COL$azul, color = "white",
             size = 3, stroke = 0.8) +
  geom_text(data = hitos, aes(x, y, label = etiqueta), hjust = -0.12, vjust = 0.5,
            size = 3, color = COL$tinta, family = TIPO, lineheight = 0.95,
            nudge_x = 1.5) +
  coord_cartesian(clip = "off") +
  scale_x_continuous(labels = function(x) paste0(x, " %"), expand = expansion(c(0, 0.02))) +
  scale_y_continuous(labels = function(x) paste0(x, " %"), limits = c(0, 100),
                     expand = expansion(c(0, 0.02))) +
  labs(title = "Pocas internaciones concentran el gasto",
       subtitle = "Internaciones ordenadas de la más cara a la más barata",
       x = "Internaciones (acumulado)", y = "Gasto (acumulado)", caption = FUENTE_DATOS) +
  tema_taller(rejilla = "ambas")
guardar(g, "desc_concentracion.png", ancho = 7, alto = 5)

# =============================================================================
# 4 y 5. Distribución de la población y costo según características
# =============================================================================
acv <- acv |>
  mutate(
    uso_uci = ifelse(uci == 1, "Con UCI", "Sin UCI"),
    grupo_dias = cut(DIAS_PERM, c(-Inf, 0, 3, 7, 14, 30, Inf),
                     labels = c("0", "1-3", "4-7", "8-14", "15-30", "> 30")),
    tipo_acv = recode(diag3,
                      I60 = "I60 Hemorragia subaracnoidea",
                      I61 = "I61 Hemorragia intraencefálica",
                      I62 = "I62 Otras hemorragias no traumáticas",
                      I63 = "I63 Infarto cerebral",
                      I64 = "I64 No especificado")
  )

resumen_por <- function(var) {
  acv |>
    group_by(categoria = as.character(.data[[var]])) |>
    summarise(n = n(), mediana = median(VAL_TOT), media = mean(VAL_TOT),
              p90 = quantile(VAL_TOT, 0.9), gasto = sum(VAL_TOT), .groups = "drop") |>
    mutate(variable = var,
           pct = round(100 * n / sum(n), 2),
           pct_gasto = round(100 * gasto / sum(gasto), 2),
           across(c(mediana, media, p90), ~ round(.x, 1))) |>
    select(variable, categoria, n, pct, mediana, media, p90, pct_gasto)
}

perfil <- bind_rows(lapply(c("sexo", "grupo_edad", "raza_color", "caracter_int",
                             "especialidad", "tipo_acv"), resumen_por))
tabla(perfil, "perfil_poblacion.csv")
cat("\n== Perfil de la población ==\n"); print(perfil, row.names = FALSE)

costo_segun <- bind_rows(lapply(c("uso_uci", "grupo_dias", "desenlace",
                                  "region", "nat_juridica"), resumen_por))
tabla(costo_segun, "costo_segun.csv")
cat("\n== Costo según características ==\n"); print(costo_segun, row.names = FALSE)

g <- ggplot(acv, aes(edad, color = sexo)) +
  geom_freqpoly(binwidth = 2, linewidth = 0.8, boundary = 0) +
  scale_color_manual(values = c(Femenino = COL$naranja, Masculino = COL$azul), name = NULL) +
  scale_x_continuous(breaks = seq(0, 110, 10)) +
  scale_y_continuous(labels = num_es, expand = expansion(c(0, 0.05))) +
  labs(title = "Edad de los pacientes",
       subtitle = "Internaciones por grupos de 2 años de edad",
       x = "Edad (años)", y = "Internaciones", caption = FUENTE_DATOS)
guardar(g, "desc_edad.png")

caja <- function(var, titulo, subtitulo, nombre, ordenar = TRUE) {
  d <- acv |> mutate(cat = as.character(.data[[var]]))
  if (ordenar) {
    niveles <- d |> group_by(cat) |> summarise(m = median(VAL_TOT)) |> arrange(m) |> pull(cat)
  } else {
    niveles <- rev(levels(acv[[var]]))
  }
  d$cat <- factor(d$cat, levels = niveles)
  med <- d |> group_by(cat) |>
    summarise(mediana = median(VAL_TOT), n = n(), .groups = "drop")
  args_caja <- list(outlier.shape = NA, width = 0.55, fill = scales::alpha(COL$azul, 0.12),
                    color = COL$azul, linewidth = 0.45, coef = 1.5)
  if (utils::packageVersion("ggplot2") >= "3.5.0") {
    args_caja <- c(args_caja, list(median.colour = COL$tinta, median.linewidth = 0.9))
  }
  g <- ggplot(d, aes(VAL_TOT, cat)) +
    do.call(geom_boxplot, args_caja) +
    geom_label(data = med, aes(x = mediana, y = cat, label = reales(mediana)),
               nudge_y = 0.43, size = 2.9, color = COL$tinta, family = TIPO,
               fill = "white", label.size = 0, label.padding = unit(1.5, "pt")) +
    scale_x_log10(labels = reales_es, breaks = c(100, 300, 1000, 3000, 10000, 30000)) +
    labs(title = titulo, subtitle = subtitulo,
         x = "Costo de la internación (escala log)", y = NULL, caption = FUENTE_DATOS) +
    tema_taller(rejilla = "x")
  guardar(g, nombre, alto = 1.6 + 0.55 * length(niveles))
}
sub_caja <- "Caja: 50 % central; línea gruesa y etiqueta: mediana; bigotes: 1,5 RIC"
razon_uci <- median(acv$VAL_TOT[acv$uci == 1]) / median(acv$VAL_TOT[acv$uci == 0])
caja("uso_uci",    paste0("Con UCI, el costo mediano es ",
                          formatC(razon_uci, format = "f", digits = 1, decimal.mark = ","),
                          " veces el de una internación sin UCI"),
     sub_caja, "desc_costo_uci.png")
caja("grupo_dias", "El costo crece con los días de estancia",
     paste(sub_caja, "· días de permanencia"), "desc_costo_dias.png", ordenar = FALSE)
caja("desenlace",  "Costo según el desenlace de la internación",
     sub_caja, "desc_costo_desenlace.png")
caja("tipo_acv",   "Costo según el tipo de ACV (CID-10)",
     sub_caja, "desc_costo_tipo_acv.png")

# Costo según estado
g <- por_uf |>
  mutate(region = factor(region, levels = orden_region)) |>
  ggplot(aes(mediana, reorder(uf_hosp, mediana))) +
  geom_vline(xintercept = median(v), color = COL$eje, linewidth = 0.4) +
  geom_segment(aes(x = 0, xend = mediana, yend = reorder(uf_hosp, mediana)),
               color = COL$rejilla, linewidth = 0.6) +
  geom_point(shape = 21, fill = COL$azul, color = "white", size = 2.8, stroke = 0.8) +
  geom_text(aes(label = num_es(round(mediana))), hjust = -0.35, size = 2.8,
            color = COL$tinta2, family = TIPO) +
  facet_grid(region ~ ., scales = "free_y", space = "free_y", switch = "y") +
  scale_x_continuous(labels = reales_es, expand = expansion(c(0, 0.12))) +
  labs(title = "Costo mediano por estado del hospital",
       subtitle = paste0("Línea vertical: mediana nacional (", reales(median(v)), ")"),
       x = "Mediana de VAL_TOT", y = NULL, caption = FUENTE_DATOS) +
  tema_taller(rejilla = "x") +
  theme(strip.placement = "outside", strip.text.y.left = element_text(angle = 0, hjust = 1,
                                                                     face = "bold"))
guardar(g, "desc_costo_uf.png", alto = 7.5)

# Costo según hospital
por_hosp <- acv |>
  group_by(CNES) |>
  summarise(internaciones = n(), mediana = median(VAL_TOT), media = mean(VAL_TOT),
            pct_uci = 100 * mean(uci), .groups = "drop")
hosp_res <- data.frame(
  medida = c("Hospitales", "Hospitales con 100 o más internaciones",
             "% de internaciones en hospitales con 100 o más",
             "Mediana del costo mediano por hospital (≥ 100 internaciones)",
             "P10 del costo mediano por hospital (≥ 100)",
             "P90 del costo mediano por hospital (≥ 100)",
             "Correlación de Spearman: volumen vs. costo mediano (≥ 100)"),
  valor = with(por_hosp, c(
    length(CNES), sum(internaciones >= 100),
    100 * sum(internaciones[internaciones >= 100]) / sum(internaciones),
    median(mediana[internaciones >= 100]),
    quantile(mediana[internaciones >= 100], 0.1),
    quantile(mediana[internaciones >= 100], 0.9),
    cor(internaciones[internaciones >= 100], mediana[internaciones >= 100],
        method = "spearman")))
) |> mutate(valor = round(valor, 2))
tabla(hosp_res, "costo_hospital_resumen.csv")
cat("\n== Costo según hospital ==\n"); print(hosp_res, row.names = FALSE)

g <- ggplot(filter(por_hosp, internaciones >= 30), aes(internaciones, mediana)) +
  geom_point(shape = 21, fill = scales::alpha(COL$azul, 0.45), color = "white",
             size = 2, stroke = 0.3) +
  geom_smooth(method = "loess", formula = y ~ x, se = FALSE, color = COL$naranja,
              linewidth = 0.9) +
  scale_x_log10(labels = num_es) +
  scale_y_log10(labels = reales_es) +
  labs(title = "Los hospitales con más casos tienen costos más altos",
       subtitle = paste0("Cada punto es un hospital con 30 o más internaciones por ACV; ",
                         "línea: tendencia (loess)"),
       x = "Internaciones por ACV del hospital, 2024–2025 (escala log)",
       y = "Costo mediano por internación (escala log)", caption = FUENTE_DATOS) +
  tema_taller(rejilla = "ambas")
guardar(g, "desc_costo_hospital.png")

cat("\nTablas en tablas/ y figuras en figuras/\n")
