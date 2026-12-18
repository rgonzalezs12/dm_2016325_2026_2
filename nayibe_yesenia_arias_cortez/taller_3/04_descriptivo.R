# =============================================================================
# 04_descriptivo.R · Taller 3 · Minería de Datos (2016325)
# Análisis descriptivo (sección 4.4) de las internaciones por insuficiencia
# cardíaca (I50) pagadas por el SUS, 2024-2025.
#
# Lee:     data/i50_modelo.parquet   (salida de 03_variables.R: una fila por AIH,
#                                     partición train/test y predictores)
#          data/i50_limpio.parquet   (solo algunas columnas: competencia, ESPEC
#                                     sin agrupar)
#          data/limpieza/perfil_columnas.csv   (vacíos de las 114 columnas crudas)
#          data/externos/pob_municipios_2024.csv (población IBGE, para tasas por UF)
# Escribe: data/descriptivo/*.csv    tablas para el informe
#          figuras/04_*.png          figuras para el informe
#
# Regla para no filtrar información del test:
#   - Lo que NO usa el costo (conteos de internaciones, perfil de los pacientes,
#     faltantes) se describe sobre TODA la población de estudio (419.479 AIH):
#     contar no ajusta nada y la sección 4.4 pide describir la población.
#   - Todo lo que usa VAL_TOT (distribución del costo, costo por grupo, extremos)
#     se calcula SOLO con train. El test queda intacto para 05_modelos.
#
# Pasos:
#   1. Internaciones por año, mes, estado y región
#   2. Distribución de VAL_TOT (train)
#   3. Perfil de la población: sexo, edad, raza o color, carácter, especialidad
#   4. Costo según estado, hospital, UCI, días de permanencia y desenlace (train)
#   5. Análisis de faltantes
#
# Uso (desde la carpeta taller_3/):  Rscript 04_descriptivo.R
# Cada decisión está explicada en DECISIONES.md.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr, warn.conflicts = FALSE)
  library(ggplot2)
})

invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "es_ES.UTF-8")))
options(scipen = 999, width = 110, dplyr.summarise.inform = FALSE)

DIR_DATOS <- "data"
DIR_TAB   <- file.path(DIR_DATOS, "descriptivo")
DIR_FIG   <- "figuras"
dir.create(DIR_TAB, showWarnings = FALSE, recursive = TRUE)
dir.create(DIR_FIG, showWarnings = FALSE, recursive = TRUE)

guardar <- function(df, nombre) data.table::fwrite(df, file.path(DIR_TAB, nombre))
titulo  <- function(x) cat("\n", strrep("=", 70), "\n", x, "\n", strrep("=", 70), "\n", sep = "")
pct     <- function(x) round(100 * mean(x, na.rm = TRUE), 2)
asimetria <- function(x) { m <- mean(x); mean((x - m)^3) / mean((x - m)^2)^1.5 }
curtosis  <- function(x) { m <- mean(x); mean((x - m)^4) / mean((x - m)^2)^2 - 3 }  # exceso

# Etiquetas en reales para los ejes: R$ 1.234
reales <- scales::label_number(prefix = "R$ ", big.mark = ".", decimal.mark = ",",
                               accuracy = 1)
miles  <- scales::label_number(big.mark = ".", decimal.mark = ",", accuracy = 1)

# Paleta: azul como color principal y naranja como segundo (paleta categórica de
# referencia, validada para daltonismo); 5 tonos en orden fijo para las regiones.
AZUL    <- "#2a78d6"
NARANJA <- "#eb6834"
REGION_COL <- c("Norte" = "#2a78d6", "Nordeste" = "#eb6834", "Centro-Oeste" = "#1baf7a",
                "Sudeste" = "#eda100", "Sur" = "#6250d6")

tema <- theme_minimal(base_size = 11) +
  theme(panel.grid.minor = element_blank(),
        plot.title = element_text(face = "bold"),
        plot.title.position = "plot",
        plot.caption = element_text(color = "grey40", hjust = 0),
        legend.position = "top")
theme_set(tema)
guardar_fig <- function(p, nombre, ancho = 8, alto = 5) {
  ggsave(file.path(DIR_FIG, nombre), p, width = ancho, height = alto, dpi = 150,
         device = ragg::agg_png, bg = "white")
}

# Resumen del costo de un grupo (se usa siempre sobre train)
resumen_costo <- function(df, ...) {
  gasto_total <- sum(df$VAL_TOT)
  df |>
    group_by(...) |>
    summarise(n = n(),
              media   = round(mean(VAL_TOT), 0),
              p25     = round(quantile(VAL_TOT, 0.25), 0),
              mediana = round(median(VAL_TOT), 0),
              p75     = round(quantile(VAL_TOT, 0.75), 0),
              p90     = round(quantile(VAL_TOT, 0.90), 0),
              gasto   = sum(VAL_TOT)) |>
    ungroup() |>
    mutate(pct_aih = round(100 * n / sum(n), 2),
           pct_gasto = round(100 * gasto / gasto_total, 2),
           .after = n) |>
    select(-gasto)
}

# -----------------------------------------------------------------------------
# Datos
# -----------------------------------------------------------------------------
d <- read_parquet(file.path(DIR_DATOS, "i50_modelo.parquet"))
extra <- read_parquet(file.path(DIR_DATOS, "i50_limpio.parquet"),
                      col_select = c("N_AIH", "ANO_CMPT", "MES_CMPT", "ESPEC"))
stopifnot(identical(d$N_AIH, extra$N_AIH))
d <- bind_cols(d, select(extra, -N_AIH)) |>
  mutate(competencia = as.Date(sprintf("%d-%02d-01", ANO_CMPT, MES_CMPT)),
         mes_fecha   = as.Date(format(DT_INTER, "%Y-%m-01")))
rm(extra)

tr <- filter(d, particion == "train")
cat("Población de estudio:", nrow(d), "AIH | train:", nrow(tr), "| test:",
    sum(d$particion == "test"), "\n")
cat("Conteos y perfil: población completa. Todo lo que usa VAL_TOT: solo train.\n")

# =============================================================================
# 1. Internaciones por año, mes, estado y región (población completa)
# =============================================================================
titulo("1. Internaciones por año, mes, estado y región")

# Hay dos "fechas": la competencia (mes en que se cobró, define los 24 archivos)
# y la fecha de internación (DT_INTER). Se muestran las dos.
por_anio <- bind_rows(
  d |> count(anio = ANO_CMPT) |> mutate(segun = "Año de competencia"),
  d |> count(anio = anio_inter) |> mutate(segun = "Año de internación")
) |> mutate(pct = round(100 * n / nrow(d), 2)) |> select(segun, anio, n, pct)
print(por_anio)
guardar(por_anio, "internaciones_anio.csv")

por_mes <- full_join(
  d |> count(mes = competencia, name = "n_competencia"),
  d |> count(mes = mes_fecha, name = "n_internacion"),
  by = "mes") |>
  arrange(mes) |>
  mutate(across(starts_with("n_"), ~ coalesce(.x, 0L)))
guardar(por_mes, "internaciones_mes.csv")
cat("\nMes de competencia: mínimo", min(por_mes$n_competencia[por_mes$n_competencia > 0]),
    "| máximo", max(por_mes$n_competencia), "| promedio",
    round(mean(por_mes$n_competencia[por_mes$n_competencia > 0])), "AIH por mes\n")
cat("Internaciones con DT_INTER en 2023:", sum(d$anio_inter == 2023),
    "(", pct(d$anio_inter == 2023), "%)\n")
ult <- tail(filter(por_mes, mes >= as.Date("2025-07-01")), 6)
cat("Últimos meses por fecha de internación (caen porque se cobran en 2026):\n")
print(ult)

# Estacionalidad: promedio por mes del año según la fecha de internación (solo 2024)
estacional <- d |> filter(anio_inter == 2024) |> count(mes_inter) |>
  mutate(indice = round(100 * n / mean(n), 1))
cat("\nEstacionalidad 2024 (índice, 100 = mes promedio):\n")
print(as.data.frame(estacional))
guardar(estacional, "estacionalidad_2024.csv")

serie <- por_mes |>
  filter(mes >= as.Date("2023-07-01")) |>
  tidyr::pivot_longer(starts_with("n_"), names_to = "segun", values_to = "n") |>
  filter(!(segun == "n_competencia" & mes < as.Date("2024-01-01"))) |>  # no hay archivos de 2023
  mutate(segun = recode(segun, n_competencia = "Mes de competencia (cobro)",
                        n_internacion = "Mes de internación (DT_INTER)"))
p <- ggplot(serie, aes(mes, n, color = segun)) +
  geom_line(linewidth = 0.8) +
  geom_point(size = 1.6) +
  scale_color_manual(values = c(AZUL, NARANJA), name = NULL) +
  scale_y_continuous(labels = miles, limits = c(0, NA)) +
  scale_x_date(date_breaks = "3 months", date_labels = "%m/%y") +
  labs(title = "Internaciones por insuficiencia cardíaca por mes",
       subtitle = "Los archivos van por mes de cobro; por fecha de internación, 2023 aparece y el final de 2025 queda incompleto",
       x = NULL, y = "Internaciones (AIH)",
       caption = "Fuente: SIH-RD/DATASUS, 27 UF, competencias 2024-2025. Población completa (419.479 AIH).")
guardar_fig(p, "04_serie_mensual.png", alto = 4.5)

# Por estado y región, con tasa por 100.000 habitantes (población IBGE 2024).
# El estado es el del hospital que cobró (la internación fuera de la UF es el 0,8 %).
cod_uf <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA", "16" = "AP",
            "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE", "24" = "RN", "25" = "PB",
            "26" = "PE", "27" = "AL", "28" = "SE", "29" = "BA", "31" = "MG", "32" = "ES",
            "33" = "RJ", "35" = "SP", "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS",
            "51" = "MT", "52" = "GO", "53" = "DF")
pob_uf <- data.table::fread(file.path(DIR_DATOS, "externos", "pob_municipios_2024.csv")) |>
  mutate(uf = cod_uf[substr(sprintf("%07d", cod_ibge), 1, 2)]) |>
  group_by(uf) |> summarise(poblacion = sum(poblacion, na.rm = TRUE))
# Un municipio sin estimación 2024 (Boa Esperança do Norte - MT, creado en 2023)
# viene vacío; se ignora en el total del estado (su población sigue contada en el
# municipio del que se separó).
stopifnot(nrow(pob_uf) == 27, !anyNA(pob_uf$uf), !anyNA(pob_uf$poblacion))

por_uf <- d |>
  count(region, uf) |>
  mutate(uf = as.character(uf)) |>
  left_join(pob_uf, by = "uf") |>
  mutate(pct = round(100 * n / sum(n), 2),
         tasa_100mil_anio = round(n / 2 / poblacion * 1e5, 1)) |>
  arrange(desc(n))
guardar(por_uf, "internaciones_uf.csv")
print(as.data.frame(por_uf))

por_region <- por_uf |>
  group_by(region) |>
  summarise(n = sum(n), poblacion = sum(poblacion)) |>
  mutate(pct = round(100 * n / sum(n), 2),
         tasa_100mil_anio = round(n / 2 / poblacion * 1e5, 1))
cat("\nPor región:\n"); print(as.data.frame(por_region))
guardar(por_region, "internaciones_region.csv")

tasa_br <- round(nrow(d) / 2 / sum(pob_uf$poblacion) * 1e5, 1)
cat("Tasa nacional:", tasa_br, "internaciones I50 por 100.000 habitantes por año\n")

p <- ggplot(por_uf, aes(x = n, y = reorder(uf, n), fill = region)) +
  geom_col(width = 0.75) +
  geom_text(aes(label = paste0(miles(n), "  (", format(tasa_100mil_anio, decimal.mark = ","), ")")),
            hjust = -0.08, size = 2.9, color = "grey25") +
  scale_fill_manual(values = REGION_COL, name = NULL) +
  scale_x_continuous(labels = miles, expand = expansion(mult = c(0, 0.25))) +
  labs(title = "Internaciones por estado, 2024-2025",
       subtitle = paste0("Entre paréntesis: internaciones por 100.000 habitantes por año (Brasil: ",
                         format(tasa_br, decimal.mark = ","), ")"),
       x = "Internaciones (AIH)", y = NULL,
       caption = "Estado del hospital que cobró la AIH. Población: IBGE, estimación 2024.")
guardar_fig(p, "04_internaciones_uf.png", alto = 6.5)

# Control: la partición estratificada por costo deja ~80 % de cada estado en train
rep_uf <- d |> group_by(uf) |> summarise(pct_train = pct(particion == "train"))
cat("\n% en train por UF: entre", min(rep_uf$pct_train), "y", max(rep_uf$pct_train), "\n")
guardar(rep_uf, "particion_por_uf.csv")

# =============================================================================
# 2. Distribución de VAL_TOT (solo train)
# =============================================================================
titulo("2. Distribución de VAL_TOT (train)")

y <- tr$VAL_TOT
ly <- log(y)
probs <- c(0.01, 0.05, 0.10, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99, 0.999)
moda_aprox <- {               # moda de la densidad en escala log (VAL_TOT es continuo)
  den <- density(ly, n = 2048); exp(den$x[which.max(den$y)])
}
estad <- tibble::tribble(
  ~medida, ~valor,
  "n (train)",                 length(y),
  "Suma (R$)",                 sum(y),
  "Media",                     mean(y),
  "Media recortada 5 %",       mean(y, trim = 0.05),
  "Mediana",                   median(y),
  "Moda aproximada (densidad)", moda_aprox,
  "Media geométrica",          exp(mean(ly)),
  "Desviación estándar",       sd(y),
  "Coeficiente de variación (%)", 100 * sd(y) / mean(y),
  "Rango intercuartílico",     IQR(y),
  "MAD (mediana de desviaciones absolutas)", mad(y, constant = 1),
  "Mínimo",                    min(y),
  "Máximo",                    max(y),
  "Asimetría",                 asimetria(y),
  "Curtosis (exceso)",         curtosis(y),
  "Asimetría de log(VAL_TOT)", asimetria(ly),
  "Curtosis de log(VAL_TOT)",  curtosis(ly)
) |>
  bind_rows(tibble(medida = paste0("Percentil ", 100 * probs),
                   valor = unname(quantile(y, probs)))) |>
  mutate(valor = round(valor, 2))
print(as.data.frame(estad))
guardar(estad, "val_tot_estadisticos.csv")

# Valores extremos: valla de Tukey (k = 3) en escala log, recalculada con train
q <- quantile(ly, c(0.25, 0.75)); k <- 3 * diff(q)
valla <- exp(c(inferior = unname(q[1] - k), superior = unname(q[2] + k)))
ext <- tibble(
  criterio = c("Tukey k=3 en log: por debajo", "Tukey k=3 en log: por encima",
               "Tukey k=1,5 en reales (referencia)"),
  umbral = round(c(valla, quantile(y, 0.75) + 1.5 * IQR(y)), 0),
  n = c(sum(y < valla[1]), sum(y > valla[2]), sum(y > quantile(y, 0.75) + 1.5 * IQR(y)))) |>
  mutate(pct = round(100 * n / length(y), 2))
print(ext)
guardar(ext, "val_tot_extremos.csv")

# ¿Cómo son los extremos altos? (para entender la cola, no para quitarla)
tr <- tr |> mutate(cola = case_when(VAL_TOT > valla[2] ~ "Extremo alto",
                                    VAL_TOT < valla[1] ~ "Extremo bajo",
                                    TRUE ~ "Resto"))
perfil_cola <- tr |>
  group_by(cola) |>
  summarise(n = n(), mediana_costo = median(VAL_TOT), mediana_dias = median(DIAS_PERM),
            pct_uti = pct(uso_uti), pct_quirurgico = pct(proc_quirurgico),
            pct_alta_complejidad = pct(alta_complejidad), pct_obito = pct(cobranca_g == "Óbito"),
            pct_gasto = round(100 * sum(VAL_TOT) / sum(tr$VAL_TOT), 2))
print(as.data.frame(perfil_cola))
guardar(perfil_cola, "val_tot_perfil_extremos.csv")

# Concentración del gasto: qué parte del gasto se llevan las AIH más caras
ys <- sort(y, decreasing = TRUE)
conc <- tibble(top_pct = c(1, 5, 10, 20, 50)) |>
  mutate(pct_gasto = round(100 * sapply(top_pct, \(p) sum(ys[seq_len(ceiling(length(ys) * p / 100))])) / sum(ys), 1))
gini <- { s <- sort(y); n <- length(s); sum((2 * seq_len(n) - n - 1) * s) / (n * sum(s)) }
cat("\nConcentración del gasto (las X % AIH más caras se llevan Y % del gasto):\n")
print(as.data.frame(conc)); cat("Índice de Gini del costo:", round(gini, 3), "\n")
guardar(bind_rows(conc, tibble(top_pct = NA, pct_gasto = round(gini, 3))) |>
          mutate(nota = c(rep("", nrow(conc)), "Gini")), "val_tot_concentracion.csv")

# Figura: histograma en escala log, con mediana y media marcadas
p <- ggplot(tr, aes(VAL_TOT)) +
  geom_histogram(bins = 80, fill = AZUL, color = "white", linewidth = 0.1) +
  geom_vline(xintercept = median(y), color = "grey20", linewidth = 0.6) +
  geom_vline(xintercept = mean(y), color = NARANJA, linewidth = 0.6, linetype = "22") +
  geom_vline(xintercept = valla[2], color = "grey50", linewidth = 0.4, linetype = "dotted") +
  annotate("text", x = median(y), y = Inf, vjust = 1.5, hjust = 1.05, size = 3.2,
           label = paste0("Mediana\n", reales(median(y)))) +
  annotate("text", x = mean(y), y = Inf, vjust = 1.5, hjust = -0.05, size = 3.2,
           color = NARANJA, label = paste0("Media\n", reales(mean(y)))) +
  annotate("text", x = valla[2], y = Inf, vjust = 4.5, hjust = -0.05, size = 3,
           color = "grey35", label = paste0("Extremo alto\n> ", reales(valla[2]))) +
  scale_x_log10(labels = reales, breaks = c(30, 100, 300, 1000, 3000, 10000, 30000, 100000)) +
  scale_y_continuous(labels = miles) +
  labs(title = "Distribución del costo de la internación (VAL_TOT), escala logarítmica",
       subtitle = paste0("Asimetría ", format(round(asimetria(y), 1), decimal.mark = ","),
                         " en reales y ", format(round(asimetria(ly), 1), decimal.mark = ","),
                         " en log: la mayoría cuesta menos de R$ 1.500 y una cola larga llega a R$ 100.000"),
       x = "Valor total pagado por el SUS (escala log)", y = "Internaciones (AIH)",
       caption = "Train: 335.580 AIH. Línea punteada gris: valla de Tukey (k = 3) en escala log.")
guardar_fig(p, "04_val_tot_histograma.png")

# Figura: curva de concentración del gasto (Lorenz invertida)
curva <- tibble(pct_aih = 100 * seq_along(ys) / length(ys),
                pct_gasto = 100 * cumsum(ys) / sum(ys)) |>
  slice(unique(c(round(seq(1, n(), length.out = 2000)), n())))
p <- ggplot(curva, aes(pct_aih, pct_gasto)) +
  geom_abline(slope = 1, intercept = 0, color = "grey70", linetype = "22") +
  geom_line(color = AZUL, linewidth = 0.9) +
  geom_point(data = filter(conc, top_pct %in% c(1, 10, 20)), aes(top_pct, pct_gasto),
             color = AZUL, size = 2.5) +
  geom_text(data = filter(conc, top_pct %in% c(1, 10, 20)),
            aes(top_pct, pct_gasto, label = paste0(top_pct, " % de las AIH → ",
                                                   format(pct_gasto, decimal.mark = ","), " % del gasto")),
            hjust = -0.08, vjust = 1.2, size = 3.2) +
  scale_x_continuous(labels = \(x) paste0(x, " %")) +
  scale_y_continuous(labels = \(x) paste0(x, " %")) +
  labs(title = "Pocas internaciones concentran gran parte del gasto",
       subtitle = paste0("AIH ordenadas de la más cara a la más barata. Índice de Gini: ",
                         format(round(gini, 2), decimal.mark = ",")),
       x = "Porcentaje acumulado de internaciones", y = "Porcentaje acumulado del gasto",
       caption = "Train: 335.580 AIH. La diagonal sería un gasto repartido por igual.")
guardar_fig(p, "04_concentracion_gasto.png", ancho = 7, alto = 5)

# =============================================================================
# 3. Perfil de la población: sexo, edad, raza o color, carácter, especialidad
# =============================================================================
titulo("3. Perfil de la población (conteos: población completa; costo: train)")

vars_perfil <- c("Sexo" = "SEXO", "Grupo de edad" = "grupo_edad", "Raza o color" = "RACA_COR",
                 "Carácter de la internación" = "CAR_INT",
                 "Especialidad de la cama" = "ESPEC", "Diagnóstico principal" = "DIAG_PRINC")
perfil <- lapply(names(vars_perfil), function(nom) {
  v <- vars_perfil[[nom]]
  conteo <- d |> count(categoria = .data[[v]], .drop = TRUE) |>
    mutate(pct_poblacion = round(100 * n / sum(n), 2))
  costo <- resumen_costo(tr, categoria = .data[[v]]) |>
    select(categoria, mediana, media, p90, pct_gasto)
  left_join(conteo, costo, by = "categoria") |>
    mutate(variable = nom, categoria = as.character(categoria), .before = 1)
}) |> bind_rows()
print(as.data.frame(perfil))
guardar(perfil, "perfil_poblacion.csv")

edad <- d |> summarise(media = mean(edad_anos), mediana = median(edad_anos),
                       de = sd(edad_anos), p25 = quantile(edad_anos, 0.25),
                       p75 = quantile(edad_anos, 0.75), pct_60_mas = pct(edad_anos >= 60),
                       pct_menor_18 = pct(edad_anos < 18))
cat("\nEdad (años):\n"); print(as.data.frame(round(edad, 1)))
edad_sexo <- d |> group_by(SEXO) |> summarise(n = n(), edad_media = round(mean(edad_anos), 1),
                                              edad_mediana = median(edad_anos))
print(as.data.frame(edad_sexo))
guardar(bind_rows(mutate(edad, SEXO = "Total"), edad_sexo), "edad_resumen.csv")

# Figura: barras de porcentaje por categoría, un panel por variable
fig_perfil <- perfil |>
  filter(variable != "Diagnóstico principal", n > 0) |>
  group_by(variable) |>
  mutate(categoria = ifelse(pct_poblacion < 0.5 & variable == "Especialidad de la cama",
                            "Otras (< 0,5 % c/u)", categoria)) |>
  group_by(variable, categoria) |>
  summarise(pct_poblacion = sum(pct_poblacion)) |>
  ungroup() |>
  mutate(variable = factor(variable, levels = names(vars_perfil)),
         etiqueta = paste0(format(round(pct_poblacion, 1), decimal.mark = ","), " %"))
orden_edad <- levels(d$grupo_edad)
fig_perfil <- fig_perfil |>
  mutate(categoria = factor(categoria, levels = unique(c(rev(orden_edad),
                                                         categoria[order(pct_poblacion)]))))
p <- ggplot(fig_perfil, aes(pct_poblacion, categoria)) +
  geom_col(fill = AZUL, width = 0.7) +
  geom_text(aes(label = etiqueta), hjust = -0.1, size = 3, color = "grey25") +
  facet_wrap(~ variable, scales = "free_y", ncol = 2) +
  scale_x_continuous(labels = \(x) paste0(x, " %"), breaks = seq(0, 100, 25),
                     limits = c(0, 112), expand = expansion(mult = c(0, 0))) +
  labs(title = "¿Quién se interna por insuficiencia cardíaca en el SUS?",
       x = "Porcentaje de las internaciones", y = NULL,
       caption = "Población completa: 419.479 AIH, 2024-2025.") +
  theme(strip.text = element_text(face = "bold", hjust = 0))
guardar_fig(p, "04_perfil_poblacion.png", ancho = 9, alto = 6.5)

# Figura: edad por sexo
p <- ggplot(d, aes(edad_anos, fill = SEXO)) +
  geom_histogram(binwidth = 2, boundary = 0, position = "identity", alpha = 0.6, color = NA) +
  scale_fill_manual(values = c(Masculino = AZUL, Femenino = NARANJA), name = NULL) +
  scale_y_continuous(labels = miles) +
  scale_x_continuous(breaks = seq(0, 110, 10)) +
  labs(title = "Edad de los pacientes según sexo",
       subtitle = paste0("Mediana ", edad$mediana, " años; ", format(edad$pct_60_mas, decimal.mark = ","),
                         " % tiene 60 años o más"),
       x = "Edad (años)", y = "Internaciones (AIH)",
       caption = "Población completa: 419.479 AIH. Barras de 2 años, superpuestas.")
guardar_fig(p, "04_edad_sexo.png", alto = 4.5)

# Costo según sexo y grupo de edad (train): una mirada rápida a la interacción
costo_edad_sexo <- resumen_costo(tr, grupo_edad, SEXO)
guardar(costo_edad_sexo, "costo_edad_sexo.csv")

# =============================================================================
# 4. Costo según estado, hospital, UCI, permanencia y desenlace (train)
# =============================================================================
titulo("4. Costo según estado, hospital, UCI, permanencia y desenlace (train)")

# --- 4a. Estado y región ------------------------------------------------------
costo_uf <- resumen_costo(tr, region, uf) |> arrange(desc(mediana))
costo_region <- resumen_costo(tr, region)
cat("Por región:\n"); print(as.data.frame(costo_region))
cat("\nUF con mayor y menor mediana:\n"); print(as.data.frame(costo_uf[c(1:3, 25:27), ]))
guardar(costo_uf, "costo_uf.csv"); guardar(costo_region, "costo_region.csv")

# % de la varianza de log(VAL_TOT) que se explica por estado (eta²)
eta2 <- function(y, g) { m <- ave(y, g); 1 - sum((y - m)^2) / sum((y - mean(y))^2) }
cat("eta² de log(VAL_TOT) por UF:", round(eta2(tr$log_val_tot, tr$uf), 3), "\n")

orden_uf <- costo_uf |> arrange(mediana) |> pull(uf) |> as.character()
p <- ggplot(tr, aes(VAL_TOT, factor(uf, levels = orden_uf), fill = region)) +
  geom_boxplot(outlier.shape = NA, width = 0.65, linewidth = 0.3, coef = 1.5) +
  stat_summary(fun = mean, geom = "point", shape = 21, fill = "white", size = 1.6) +
  scale_fill_manual(values = REGION_COL, name = NULL) +
  scale_x_log10(labels = reales, breaks = c(100, 300, 1000, 3000, 10000)) +
  coord_cartesian(xlim = c(80, 15000)) +
  labs(title = "Costo de la internación por estado",
       subtitle = "Ordenados por la mediana; el punto blanco es la media, siempre por encima por la cola de costos altos",
       x = "VAL_TOT (escala log; cajas sin atípicos)", y = NULL,
       caption = "Train: 335.580 AIH.")
guardar_fig(p, "04_costo_uf.png", alto = 7)

# --- 4b. Hospital -----------------------------------------------------------
hosp <- tr |>
  group_by(CNES) |>
  summarise(n = n(), mediana = median(VAL_TOT), media = mean(VAL_TOT),
            gasto = sum(VAL_TOT), pct_uti = pct(uso_uti),
            camas_sus = first(camas_sus), tiene_uti = first(hosp_tiene_uti),
            tipo = first(as.character(tipo_establecimiento)), uf = first(as.character(uf))) |>
  arrange(desc(gasto)) |>
  mutate(pct_gasto = round(100 * gasto / sum(gasto), 2),
         pct_gasto_acum = round(cumsum(pct_gasto), 1))
h30 <- filter(hosp, n >= 30)
res_hosp <- tibble(
  medida = c("Hospitales con AIH en train", "Hospitales con >= 30 AIH",
             "AIH en hospitales con >= 30 AIH (%)",
             "Mediana de AIH por hospital",
             "Hospitales que concentran el 50 % del gasto",
             "Hospitales que concentran el 50 % de las AIH",
             "Mediana del costo medio por hospital (>= 30 AIH)",
             "Percentil 10 del costo medio por hospital (>= 30 AIH)",
             "Percentil 90 del costo medio por hospital (>= 30 AIH)",
             "eta² de log(VAL_TOT) por hospital (>= 30 AIH)",
             "Correlación de Spearman: % UCI del hospital vs costo medio (>= 30 AIH)"),
  valor = c(nrow(hosp), nrow(h30), round(100 * sum(h30$n) / nrow(tr), 1),
            median(hosp$n), which(hosp$pct_gasto_acum >= 50)[1],
            which(cumsum(sort(hosp$n, decreasing = TRUE)) >= nrow(tr) / 2)[1],
            round(median(h30$media)), round(quantile(h30$media, 0.1)),
            round(quantile(h30$media, 0.9)),
            round(eta2(tr$log_val_tot[tr$CNES %in% h30$CNES], tr$CNES[tr$CNES %in% h30$CNES]), 3),
            round(cor(h30$pct_uti, h30$media, method = "spearman"), 3)))
print(as.data.frame(res_hosp))
guardar(res_hosp, "costo_hospital_resumen.csv")
guardar(hosp, "costo_por_hospital.csv")
cat("\n10 hospitales con mayor gasto:\n")
print(as.data.frame(select(head(hosp, 10), CNES, uf, tipo, n, mediana, media, pct_uti, pct_gasto)))

# Costo según características del hospital (CNES)
costo_hosp_uti <- resumen_costo(tr, hosp_tiene_uti)
costo_hosp_tipo <- resumen_costo(tr, tipo_establecimiento)
tr <- tr |> mutate(tamano_hosp = cut(camas_sus, c(-Inf, 50, 100, 200, 400, Inf),
                                     labels = c("<= 50", "51-100", "101-200", "201-400", "> 400")))
costo_hosp_tamano <- resumen_costo(tr, tamano_hosp)
cat("\nSegún el hospital tenga camas de UCI:\n"); print(as.data.frame(costo_hosp_uti))
cat("\nSegún camas SUS del hospital:\n"); print(as.data.frame(costo_hosp_tamano))
guardar(costo_hosp_uti, "costo_hospital_tiene_uti.csv")
guardar(costo_hosp_tipo, "costo_hospital_tipo.csv")
guardar(costo_hosp_tamano, "costo_hospital_tamano.csv")

p <- ggplot(h30, aes(n, media, color = coalesce(tiene_uti, FALSE))) +
  geom_point(alpha = 0.55, size = 1.6) +
  scale_color_manual(values = c(`TRUE` = NARANJA, `FALSE` = AZUL),
                     labels = c(`TRUE` = "Con camas de UCI (CNES)", `FALSE` = "Sin camas de UCI"),
                     name = NULL) +
  scale_x_log10(labels = miles) +
  scale_y_log10(labels = reales) +
  labs(title = "Costo medio por internación en cada hospital",
       subtitle = paste0("Cada punto es un hospital con al menos 30 AIH en train (", nrow(h30),
                         ").\nLos que tienen UCI y más volumen cobran más por internación"),
       x = "Internaciones I50 del hospital en train (escala log)",
       y = "Costo medio por AIH (escala log)",
       caption = "Camas de UCI: CNES-LT, diciembre de 2024.")
guardar_fig(p, "04_costo_hospital.png", alto = 5)

# --- 4c. UCI ----------------------------------------------------------------
costo_uti <- resumen_costo(tr, uso_uti)
costo_tipo_uti <- resumen_costo(tr, tipo_uti) |> arrange(desc(n))
dias_uti <- tr |> filter(uso_uti) |>
  summarise(mediana_dias_uti = median(UTI_MES_TO), media_dias_uti = round(mean(UTI_MES_TO), 1),
            mediana_prop_dias_uti = round(median(prop_dias_uti), 2))
cat("Uso de UCI:\n"); print(as.data.frame(costo_uti))
cat("\nTipo de UCI:\n"); print(as.data.frame(costo_tipo_uti))
cat("\nDías en UCI entre quienes la usan:\n"); print(as.data.frame(dias_uti))
guardar(costo_uti, "costo_uso_uti.csv"); guardar(costo_tipo_uti, "costo_tipo_uti.csv")

# --- 4d. Días de permanencia ------------------------------------------------
tr <- tr |> mutate(dias_g = cut(DIAS_PERM, c(-Inf, 0, 2, 4, 7, 14, 30, Inf),
                                labels = c("0", "1-2", "3-4", "5-7", "8-14", "15-30", "> 30")))
costo_dias <- resumen_costo(tr, dias_g)
costo_dias_uti <- resumen_costo(tr, dias_g, uso_uti)
perm <- tr |> summarise(media = mean(DIAS_PERM), mediana = median(DIAS_PERM),
                        p90 = quantile(DIAS_PERM, 0.9), p99 = quantile(DIAS_PERM, 0.99),
                        maximo = max(DIAS_PERM), pct_cero = pct(DIAS_PERM == 0),
                        spearman_costo = cor(DIAS_PERM, VAL_TOT, method = "spearman"),
                        pearson_log = cor(log1p(DIAS_PERM), log_val_tot))
cat("Permanencia (días):\n"); print(as.data.frame(round(perm, 3)))
cat("\nCosto por días de permanencia:\n"); print(as.data.frame(costo_dias))
guardar(costo_dias, "costo_dias_perm.csv"); guardar(costo_dias_uti, "costo_dias_perm_uti.csv")
guardar(perm, "permanencia_resumen.csv")

# Figura conjunta: permanencia × UCI (las dos fuentes principales de costo)
p <- ggplot(tr, aes(dias_g, VAL_TOT, fill = uso_uti)) +
  geom_boxplot(outlier.shape = NA, width = 0.7, linewidth = 0.3,
               position = position_dodge(width = 0.8)) +
  scale_fill_manual(values = c(`FALSE` = AZUL, `TRUE` = NARANJA),
                    labels = c(`FALSE` = "Sin UCI", `TRUE` = "Con UCI"), name = NULL) +
  scale_y_log10(labels = reales, breaks = c(100, 300, 1000, 3000, 10000, 30000, 100000)) +
  coord_cartesian(ylim = c(60, 90000)) +
  labs(title = "El costo crece con los días de permanencia y se multiplica con la UCI",
       subtitle = paste0("Con UCI: mediana ", reales(costo_uti$mediana[costo_uti$uso_uti]),
                         " vs ", reales(costo_uti$mediana[!costo_uti$uso_uti]),
                         " sin UCI. Las AIH con UCI son el ",
                         format(round(costo_uti$pct_aih[costo_uti$uso_uti], 1), decimal.mark = ","),
                         " % y se llevan el ",
                         format(round(costo_uti$pct_gasto[costo_uti$uso_uti], 1), decimal.mark = ","), " % del gasto"),
       x = "Días de permanencia", y = "VAL_TOT (escala log; cajas sin atípicos)",
       caption = "Train: 335.580 AIH.")
guardar_fig(p, "04_costo_permanencia_uti.png")

etq_uti <- with(costo_tipo_uti, setNames(paste0(tipo_uti, " (n = ", miles(n), ")"), tipo_uti))
p <- ggplot(filter(tr, uso_uti) |> mutate(tipo_etq = etq_uti[as.character(tipo_uti)]),
            aes(VAL_TOT, reorder(tipo_etq, VAL_TOT, median))) +
  geom_boxplot(outlier.shape = NA, fill = NARANJA, width = 0.6, linewidth = 0.3) +
  scale_x_log10(labels = reales, breaks = c(1000, 3000, 10000, 30000, 100000)) +
  coord_cartesian(xlim = c(450, 120000)) +
  labs(title = "Costo según el tipo de UCI", subtitle = "Solo internaciones que usaron UCI",
       x = "VAL_TOT (escala log; cajas sin atípicos)", y = NULL, caption = "Train.")
guardar_fig(p, "04_costo_tipo_uti.png", alto = 4.5)

# --- 4e. Desenlace ----------------------------------------------------------
costo_desenlace <- resumen_costo(tr, cobranca_g) |>
  left_join(tr |> group_by(cobranca_g) |>
              summarise(mediana_dias = median(DIAS_PERM), pct_uti = pct(uso_uti)),
            by = "cobranca_g") |>
  arrange(desc(n))
cat("Costo según desenlace:\n"); print(as.data.frame(costo_desenlace))
guardar(costo_desenlace, "costo_desenlace.csv")

p <- ggplot(filter(tr, cobranca_g != "Otro desenlace"),
            aes(VAL_TOT, reorder(cobranca_g, VAL_TOT, median))) +
  geom_boxplot(outlier.shape = NA, fill = AZUL, width = 0.6, linewidth = 0.3) +
  stat_summary(fun = mean, geom = "point", shape = 21, fill = "white", size = 2) +
  scale_x_log10(labels = reales, breaks = c(100, 300, 1000, 3000, 10000, 30000)) +
  coord_cartesian(xlim = c(60, 40000)) +
  labs(title = "Costo según el desenlace de la internación",
       subtitle = "Las que terminan en óbito cuestan más: más UCI. Las transferencias, menos: el costo sigue en otra AIH",
       x = "VAL_TOT (escala log; cajas sin atípicos); punto blanco = media", y = NULL,
       caption = paste0("Train. Se omite 'Otro desenlace' (",
                        sum(tr$cobranca_g == "Otro desenlace"), " AIH)."))
guardar_fig(p, "04_costo_desenlace.png", alto = 4)

# --- 4f. Otros cortes útiles para el modelo (tabla) -------------------------
otros <- list(
  "Carácter de la internación" = resumen_costo(tr, categoria = CAR_INT),
  "Procedimiento quirúrgico" = resumen_costo(tr, categoria = proc_quirurgico),
  "Complejidad" = resumen_costo(tr, categoria = COMPLEX),
  "Diagnóstico secundario" = resumen_costo(tr, categoria = tiene_diag_sec),
  "Fuera del municipio" = resumen_costo(tr, categoria = fuera_municipio),
  "Año de competencia" = resumen_costo(tr, categoria = ANO_CMPT)
)
otros <- bind_rows(lapply(names(otros), \(nom) mutate(otros[[nom]], variable = nom,
                                                    categoria = as.character(categoria), .before = 1)))
print(as.data.frame(otros))
guardar(otros, "costo_otros_cortes.csv")

# Estabilidad en el tiempo: mediana y media por mes de competencia
costo_mes <- resumen_costo(tr, competencia)
cat("\nMediana mensual (competencia): entre", min(costo_mes$mediana), "y", max(costo_mes$mediana),
    "| media mensual entre", min(costo_mes$media), "y", max(costo_mes$media), "\n")
guardar(costo_mes, "costo_mes_competencia.csv")

# =============================================================================
# 5. Análisis de faltantes
# =============================================================================
titulo("5. Análisis de faltantes")

# (a) Columnas crudas del SIH-RD (114): porcentaje vacío, del perfil de 02_limpieza
perfil_cols <- data.table::fread(file.path(DIR_DATOS, "limpieza", "perfil_columnas.csv"))
crudas <- perfil_cols |>
  mutate(rango = cut(pct_vacio, c(-Inf, 0, 50, 99.9, Inf),
                     labels = c("0 %", "(0, 50] %", "(50, 99,9] %", "> 99,9 % (vacía)"))) |>
  count(rango, name = "columnas")
cat("Columnas crudas según % vacío:\n"); print(as.data.frame(crudas))
guardar(crudas, "faltantes_crudas_resumen.csv")

# (b) Base de modelamiento: NA explícitos por columna
na_modelo <- tibble(variable = names(d), n_na = colSums(is.na(d))) |>
  mutate(pct_na = round(100 * n_na / nrow(d), 3)) |> arrange(desc(n_na))
cat("\nColumnas de la base de modelamiento con NA:\n"); print(as.data.frame(filter(na_modelo, n_na > 0)))
guardar(na_modelo, "faltantes_base_modelo.csv")

# (c) Faltantes "disfrazados": categorías que significan "sin dato"
disfrazados <- tibble(
  variable = c("Diagnóstico secundario (DIAGSEC1-9)", "Camas del CNES (hospital no encontrado)",
               "Raza o color sin información (RACA_COR = 99)"),
  n = c(sum(!d$tiene_diag_sec), sum(is.na(d$camas_sus)), sum(is.na(d$RACA_COR)))) |>
  mutate(pct = round(100 * n / nrow(d), 2))
print(as.data.frame(disfrazados))
guardar(disfrazados, "faltantes_disfrazados.csv")

# (d) ¿El faltante se asocia con el costo? (train)
na_costo <- bind_rows(
  resumen_costo(tr, falta = !tiene_diag_sec) |> mutate(variable = "Sin diagnóstico secundario"),
  resumen_costo(tr, falta = is.na(camas_sus)) |> mutate(variable = "Sin camas CNES")) |>
  select(variable, falta, n, mediana, media, pct_gasto)
cat("\nCosto según falte o no el dato (train):\n"); print(as.data.frame(na_costo))
guardar(na_costo, "faltantes_vs_costo.csv")

# ¿Registrar diagnóstico secundario es práctica de algunos estados? (% con dato por UF)
dsec_uf <- d |> group_by(uf) |> summarise(pct_con_diag_sec = pct(tiene_diag_sec)) |>
  arrange(desc(pct_con_diag_sec))
cat("\n% de AIH con diagnóstico secundario por UF: entre", min(dsec_uf$pct_con_diag_sec),
    "y", max(dsec_uf$pct_con_diag_sec), "\n")
guardar(dsec_uf, "faltantes_diag_sec_uf.csv")

# Figura: % vacío de las columnas crudas que tienen algún vacío, coloreado por decisión
fig_na <- perfil_cols |> filter(pct_vacio > 0) |>
  mutate(decision = ifelse(grepl("^conservar", decision), "Se conserva", "Se elimina"))
p <- ggplot(fig_na, aes(pct_vacio, reorder(variable, pct_vacio), fill = decision)) +
  geom_col(width = 0.7) +
  scale_fill_manual(values = c("Se conserva" = AZUL, "Se elimina" = "grey70"), name = NULL) +
  scale_x_continuous(labels = \(x) paste0(x, " %"), limits = c(0, 100)) +
  labs(title = "Columnas del SIH-RD con valores vacíos (registros I50)",
       subtitle = paste0(nrow(fig_na), " de ", nrow(perfil_cols),
                         " columnas tienen algún vacío; los diagnósticos secundarios se conservan para construir variables"),
       x = "Porcentaje de registros vacíos", y = NULL,
       caption = "419.557 registros I50 antes de consolidar. Decisión por columna: data/limpieza/perfil_columnas.csv")
guardar_fig(p, "04_faltantes.png", alto = max(4, 0.17 * nrow(fig_na) + 1.5))

cat("\nTablas en", DIR_TAB, "y figuras en", DIR_FIG, "\n")
