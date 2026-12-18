# =============================================================================
# 04_analisis_descriptivo.R | Caracterización de la población y del costo (VAL_TOT)
#
# Análisis descriptivo sobre toda la base (no usa el test para decidir nada).
# Salidas: tablas CSV en outputs/tables/ y figuras PNG en outputs/figures/
# =============================================================================

source("scripts/00_config.R")
suppressPackageStartupMessages({
  library(ggplot2)
  library(lubridate)
  library(scales)
})

b <- readRDS(file.path(DIR_PROC, "base_analitica.rds")) |>
  mutate(anio_ing = year(fecha_inter), mes_ing = month(fecha_inter),
         uci = if_else(UTI_MES_TO > 0, "Con UCI", "Sin UCI"),
         grupo_edad = cut(edad_anios, c(0, 1/12, .5, 1, 3, 5, Inf), right = FALSE,
                          labels = c("<1 mes", "1-5 meses", "6-11 meses",
                                     "1-2 años", "3-4 años", "5+ años")),
         dias_g = cut(DIAS_PERM, c(-Inf, 2, 4, 6, 9, 14, Inf),
                      labels = c("0-2", "3-4", "5-6", "7-9", "10-14", "15+")))

# Resumen de costo por grupo (proporciones sobre la base completa)
resumen <- function(d, ...) {
  d |> group_by(...) |>
    summarise(n = n(), prop = n() / nrow(b), costo_medio = mean(VAL_TOT),
              mediana = median(VAL_TOT), p90 = quantile(VAL_TOT, .9),
              prop_costo_total = sum(VAL_TOT) / sum(b$VAL_TOT), .groups = "drop")
}

# 1. Conteos por año, mes, estado y región ------------------------------------
guardar_tabla(count(b, ANO_CMPT, MES_CMPT, name = "internaciones"), "desc_conteo_competencia")
guardar_tabla(count(b, anio_ing, mes_ing, name = "internaciones"), "desc_conteo_ingreso")
guardar_tabla(count(b, mes = floor_date(fecha_inter, "month"), name = "internaciones"),
              "desc_conteo_mes_ingreso")
guardar_tabla(resumen(b, region), "desc_region")
guardar_tabla(resumen(b, UF_DESCARGA) |> arrange(desc(n)), "desc_uf")

g1 <- b |> count(ANO_CMPT, MES_CMPT) |>
  mutate(fecha = make_date(as.integer(ANO_CMPT), as.integer(MES_CMPT), 1)) |>
  ggplot(aes(fecha, n)) + geom_col() +
  labs(x = "Mes de competencia", y = "Internaciones",
       title = "Internaciones por bronquiolitis aguda (J21) por mes")
guardar_figura(g1, "conteo_mes", 8, 4)

# 2. Distribución de VAL_TOT --------------------------------------------------
y <- b$VAL_TOT
q <- quantile(y, c(.01, .05, .25, .75, .95, .99, .999))
dist_valtot <- c(n = length(y), minimo = min(y), q[1:3], mediana = median(y), q[4:7],
                 maximo = max(y), media = mean(y), sd = sd(y), cv = sd(y) / mean(y),
                 asimetria = mean((y - mean(y))^3) / sd(y)^3,
                 ceros_o_negativos = sum(y <= 0), faltantes = sum(is.na(y)))
guardar_tabla(tibble(estadistico = names(dist_valtot), valor = as.numeric(dist_valtot)),
              "desc_valtot")

g2 <- ggplot(b, aes(VAL_TOT)) + geom_histogram(bins = 60) +
  scale_x_log10(labels = label_comma()) +
  labs(x = "VAL_TOT (R$, escala log)", y = "Registros")
guardar_figura(g2, "dist_valtot", 8, 4)

g3 <- ggplot(b, aes(uci, VAL_TOT)) + geom_boxplot() +
  scale_y_log10(labels = label_comma()) +
  labs(x = NULL, y = "VAL_TOT (R$, escala log)")
guardar_figura(g3, "valtot_uci", 5, 4)

guardar_tabla(b |> filter(VAL_TOT < 100) |>
                summarise(n = n(), dias_medio = mean(DIAS_PERM), prop_uci = mean(UTI_MES_TO > 0)),
              "desc_costos_bajos")

# 3. Perfil demográfico y clínico ---------------------------------------------
guardar_tabla(resumen(b, SEXO), "desc_sexo")
guardar_tabla(resumen(b, grupo_edad), "desc_edad")
guardar_tabla(resumen(b, RACA_COR), "desc_raza_color")
guardar_tabla(resumen(b, CAR_INT), "desc_caracter_ingreso")
guardar_tabla(resumen(b, ESPEC), "desc_especialidad_cama")
guardar_tabla(resumen(b, DIAG_PRINC), "desc_diag_principal")

# 4. Costos según estancia, UCI, hospital, estado y desenlace -----------------
guardar_tabla(resumen(b, uci), "desc_uci")
guardar_tabla(resumen(b, dias_g, uci), "desc_dias_uci")
guardar_tabla(resumen(b, NAT_JUR), "desc_nat_jur")
guardar_tabla(resumen(b, REGCT), "desc_regct")
guardar_tabla(resumen(b, CNES) |> slice_max(n, n = 15), "desc_cnes_top15")
guardar_tabla(resumen(b, MORTE), "desc_morte")
guardar_tabla(resumen(b, COBRANCA), "desc_cobranca")

set.seed(1)
g4 <- b |> slice_sample(n = 30000) |>
  ggplot(aes(DIAS_PERM, VAL_TOT, colour = uci)) + geom_point(alpha = .25) +
  scale_y_log10(labels = label_comma()) +
  labs(x = "Días de permanencia", y = "VAL_TOT (R$, escala log)", colour = NULL)
guardar_figura(g4, "costo_vs_dias", 8, 5)

# 5. Datos faltantes en la base analítica -------------------------------------
faltantes_base <- tibble(variable = names(b), faltantes = colSums(is.na(b))) |>
  filter(faltantes > 0)
guardar_tabla(faltantes_base, "desc_faltantes_base")
guardar_tabla(tibble(prop_con_diag_secundario = mean(b$tiene_diag_sec)), "desc_diag_secundario")

print(resumen(b, uci))
