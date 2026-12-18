# =============================================================================
# 07_descriptivo.R — Análisis descriptivo de la población de estudio (sección 4.4)
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data_limpia/k80_limpio.parquet, data_limpia/k80_variables.parquet
# Salida  : resultados/descriptivo/*.csv y *.png
# =============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(ggplot2)
library(scales)

dir_out <- "resultados/descriptivo"
dir.create(dir_out, recursive = TRUE, showWarnings = FALSE)

v <- read_parquet("data_limpia/k80_variables.parquet")

reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
miles  <- label_number(big.mark = ".", decimal.mark = ",")
tema   <- theme_minimal(base_size = 11)

guardar_tab <- function(x, nombre) write.csv(x, file.path(dir_out, nombre), row.names = FALSE)
guardar_fig <- function(g, nombre, w = 8, h = 5)
  ggsave(file.path(dir_out, nombre), g, width = w, height = h, dpi = 150)

# Resumen del costo por grupo (reutilizable)
resumen_costo <- function(df, ...) {
  df |>
    group_by(...) |>
    summarise(n = n(),
              pct = NA_real_,
              media = mean(VAL_TOT), mediana = median(VAL_TOT),
              p90 = quantile(VAL_TOT, 0.9), costo_total = sum(VAL_TOT),
              .groups = "drop") |>
    mutate(pct = round(100 * n / sum(n), 2))
}

# Etiquetas de especialidad de la cama (documentación SIH; confirmar códigos raros)
espec_lbl <- c("01" = "Quirúrgica", "02" = "Obstétrica", "03" = "Clínica",
               "04" = "Crónicos", "05" = "Psiquiátrica", "07" = "Pediátrica")
v <- v |>
  mutate(especialidad = coalesce(unname(espec_lbl[ESPEC]), paste("Otra", ESPEC)),
         uci = if_else(uso_uci, "Con UCI", "Sin UCI"),
         desenlace = if_else(muerte, "Muerte", "Alta/otro"),
         estancia = cut(DIAS_PERM, c(-Inf, 0, 1, 3, 7, 14, Inf),
                        labels = c("0", "1", "2-3", "4-7", "8-14", "15+")))

# -----------------------------------------------------------------------------
# 1. Número de internaciones por año, mes, estado y región
# -----------------------------------------------------------------------------
por_anio   <- v |> count(anio_inter, name = "n")
por_mes    <- v |> count(anio_inter, mes_inter, name = "n") |>
  mutate(fecha = as.Date(sprintf("%d-%02d-01", anio_inter, mes_inter)))
por_uf     <- resumen_costo(v, region, uf_hosp) |> arrange(desc(n))
por_region <- resumen_costo(v, region) |> arrange(desc(n))

por_anio; por_region
guardar_tab(por_anio, "n_por_anio.csv")
guardar_tab(por_mes, "n_por_mes.csv")
guardar_tab(por_uf, "n_costo_por_uf.csv")
guardar_tab(por_region, "n_costo_por_region.csv")

# Nota: hay internaciones con DT_INTER antes de 2024 (AIH procesadas en 2024–2025)
guardar_fig(
  ggplot(por_mes |> filter(fecha >= as.Date("2024-01-01")), aes(fecha, n)) +
    geom_line() + geom_point(size = 1) +
    scale_y_continuous(labels = miles) +
    labs(x = NULL, y = "Internaciones", title = "Internaciones por K80 por mes de internación") +
    tema,
  "n_por_mes.png")

guardar_fig(
  ggplot(por_uf, aes(reorder(uf_hosp, n), n, fill = region)) +
    geom_col() + coord_flip() +
    scale_y_continuous(labels = miles) +
    labs(x = NULL, y = "Internaciones", fill = "Región",
         title = "Internaciones por UF del hospital") + tema,
  "n_por_uf.png", h = 7)

# -----------------------------------------------------------------------------
# 2. Distribución de VAL_TOT
# -----------------------------------------------------------------------------
x <- v$VAL_TOT
asimetria <- mean((x - mean(x))^3) / sd(x)^3
curtosis  <- mean((x - mean(x))^4) / sd(x)^4
q <- quantile(x, c(0.25, 0.75)); iqr <- diff(q)

dist_costo <- tibble(
  n = length(x), media = mean(x), mediana = median(x), desv_est = sd(x),
  cv = sd(x) / mean(x), min = min(x), p01 = quantile(x, .01),
  p25 = q[1], p75 = q[2], p99 = quantile(x, .99), max = max(x),
  asimetria = asimetria, curtosis = curtosis,
  pct_atipicos_tukey = 100 * mean(x > q[2] + 1.5 * iqr | x < q[1] - 1.5 * iqr),
  costo_total = sum(x)
)
dist_costo |> mutate(across(everything(), ~ round(.x, 2))) |> t()
guardar_tab(dist_costo, "distribucion_val_tot.csv")

guardar_fig(
  ggplot(v, aes(VAL_TOT)) +
    geom_histogram(bins = 100) +
    scale_x_log10(labels = reales) +
    scale_y_continuous(labels = miles) +
    labs(x = "VAL_TOT (escala log)", y = "Internaciones",
         title = "Distribución del costo por internación") + tema,
  "hist_val_tot_log.png")

guardar_fig(
  ggplot(v |> filter(VAL_TOT <= quantile(VAL_TOT, 0.99)), aes(VAL_TOT)) +
    geom_histogram(bins = 80) +
    scale_x_continuous(labels = reales) +
    scale_y_continuous(labels = miles) +
    labs(x = "VAL_TOT (hasta el percentil 99)", y = "Internaciones",
         title = "Distribución del costo: bimodalidad por tipo de procedimiento") + tema,
  "hist_val_tot_p99.png")

# -----------------------------------------------------------------------------
# 3. Distribución por sexo, edad, raza/color, carácter y especialidad
# -----------------------------------------------------------------------------
perfil <- list(
  sexo         = resumen_costo(v, sexo),
  grupo_edad   = resumen_costo(v, grupo_edad),
  raza_color   = resumen_costo(v, raza_color),
  caracter     = resumen_costo(v, caracter),
  especialidad = resumen_costo(v, especialidad)
)
perfil
for (nm in names(perfil)) guardar_tab(perfil[[nm]], paste0("perfil_", nm, ".csv"))

summary(v$edad_anios)

guardar_fig(
  ggplot(v, aes(edad_anios, fill = sexo)) +
    geom_histogram(binwidth = 2, position = "identity", alpha = 0.6) +
    scale_y_continuous(labels = miles) +
    labs(x = "Edad (años)", y = "Internaciones", fill = "Sexo",
         title = "Edad de los pacientes por sexo") + tema,
  "edad_sexo.png")

# -----------------------------------------------------------------------------
# 4. Costo según estado, hospital, UCI, días de permanencia y desenlace
# -----------------------------------------------------------------------------
costo_uci       <- resumen_costo(v, uci)
costo_estancia  <- resumen_costo(v, estancia)
costo_desenlace <- resumen_costo(v, desenlace)
costo_proc      <- resumen_costo(v, proc_grupo, proc_video) |> arrange(desc(n))

costo_uci; costo_estancia; costo_desenlace; costo_proc
guardar_tab(costo_uci, "costo_uci.csv")
guardar_tab(costo_estancia, "costo_estancia.csv")
guardar_tab(costo_desenlace, "costo_desenlace.csv")
guardar_tab(costo_proc, "costo_procedimiento.csv")

# Hospitales: dispersión del costo medio entre establecimientos (≥ 30 internaciones)
hosp <- v |>
  group_by(CNES, uf_hosp, region) |>
  summarise(n = n(), media = mean(VAL_TOT), mediana = median(VAL_TOT), .groups = "drop") |>
  filter(n >= 30)
summary(hosp$media)
guardar_tab(hosp |> arrange(desc(n)) |> head(20), "top20_hospitales.csv")

guardar_fig(
  ggplot(por_uf, aes(reorder(uf_hosp, mediana), mediana, fill = region)) +
    geom_col() + coord_flip() +
    scale_y_continuous(labels = reales) +
    labs(x = NULL, y = "Mediana de VAL_TOT", fill = "Región",
         title = "Costo mediano por UF del hospital") + tema,
  "costo_por_uf.png", h = 7)

guardar_fig(
  ggplot(hosp, aes(media)) +
    geom_histogram(bins = 60) +
    scale_x_log10(labels = reales) +
    labs(x = "Costo medio del hospital (escala log)", y = "Hospitales",
         title = "Variación del costo medio entre hospitales (≥ 30 internaciones)") + tema,
  "costo_hospitales.png")

guardar_fig(
  ggplot(v, aes(estancia, VAL_TOT, fill = uci)) +
    geom_boxplot(outlier.size = 0.3, outlier.alpha = 0.2) +
    scale_y_log10(labels = reales) +
    labs(x = "Días de permanencia", y = "VAL_TOT (escala log)", fill = NULL,
         title = "Costo según días de permanencia y uso de UCI") + tema,
  "costo_estancia_uci.png")

guardar_fig(
  ggplot(v, aes(desenlace, VAL_TOT)) +
    geom_boxplot(outlier.size = 0.3, outlier.alpha = 0.2) +
    scale_y_log10(labels = reales) +
    labs(x = NULL, y = "VAL_TOT (escala log)", title = "Costo según desenlace") + tema,
  "costo_desenlace.png", w = 6)

# Costo medio por mes: muestra el cambio de nivel en el tiempo (complementos de pago)
costo_mes <- v |>
  group_by(anio_inter, mes_inter, caracter) |>
  summarise(n = n(), media = mean(VAL_TOT), .groups = "drop") |>
  mutate(fecha = as.Date(sprintf("%d-%02d-01", anio_inter, mes_inter))) |>
  filter(fecha >= as.Date("2024-01-01"))
guardar_tab(costo_mes, "costo_por_mes.csv")

guardar_fig(
  ggplot(costo_mes, aes(fecha, media, colour = caracter)) +
    geom_line() + geom_point(size = 1) +
    scale_y_continuous(labels = reales) +
    labs(x = NULL, y = "Costo medio", colour = NULL,
         title = "Costo medio por mes de internación") + tema,
  "costo_por_mes.png")

# -----------------------------------------------------------------------------
# 5. Análisis de valores faltantes (base limpia, antes de construir variables)
#    Se considera faltante: NA, cadena vacía o cadena de solo ceros en campos de código.
# -----------------------------------------------------------------------------
d <- read_parquet("data_limpia/k80_limpio.parquet")

faltante <- function(x) {
  if (is.numeric(x) || inherits(x, "Date")) return(is.na(x))
  is.na(x) | trimws(x) == ""
}
ceros <- function(x) if (is.character(x)) grepl("^0+$", trimws(x)) else rep(FALSE, length(x))

faltantes <- tibble(
  variable      = names(d),
  pct_na_vacio  = sapply(d, function(x) round(100 * mean(faltante(x)), 2)),
  pct_solo_ceros = sapply(d, function(x) round(100 * mean(ceros(x)), 2))
) |>
  arrange(desc(pct_na_vacio + pct_solo_ceros))

faltantes |> filter(pct_na_vacio + pct_solo_ceros > 0) |> print(n = 40)
guardar_tab(faltantes, "faltantes.csv")

guardar_fig(
  faltantes |>
    filter(pct_na_vacio + pct_solo_ceros > 0) |>
    pivot_longer(c(pct_na_vacio, pct_solo_ceros), names_to = "tipo", values_to = "pct") |>
    mutate(tipo = recode(tipo, pct_na_vacio = "NA o vacío", pct_solo_ceros = "Solo ceros")) |>
    ggplot(aes(reorder(variable, pct), pct, fill = tipo)) +
    geom_col() + coord_flip() +
    labs(x = NULL, y = "% de internaciones", fill = NULL,
         title = "Valores faltantes por variable") + tema,
  "faltantes.png", h = 8)