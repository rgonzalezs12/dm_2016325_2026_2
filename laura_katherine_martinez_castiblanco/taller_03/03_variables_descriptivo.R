# =============================================================================
# 03_variables_descriptivo.R · Construcción de variables + análisis descriptivo
# Uso: source("03_variables_descriptivo.R"); b <- construir_variables(); d <- descriptivo(b); validar_pipeline()
# Entrada: datos/base_limpia.rds. Salida: datos/base_modelo_final.rds (sin proxies)
# Verifique las codificaciones (SEXO, RACA_COR, CAR_INT, ESPEC, MORTE) en diccionario_sih_rd.csv.
# =============================================================================
source("config.R")
suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(lubridate); library(ggplot2) })
PROXIES <- c("VAL_SH", "VAL_SP", "VAL_UTI", "US_TOT", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI")          # evidencia en 02_calidad_proxies.R
num <- function(x) suppressWarnings(as.numeric(x))

construir_variables <- function(top_proc = 8) {
  b <- readRDS(file.path(CFG3$dir_datos, "base_limpia.rds"))
  
  # Nota metodológica: ¿en qué filas VAL_SH + VAL_SP no reproduce VAL_TOT? (1,4 %)
  dif <- num(b$VAL_SH) + num(b$VAL_SP) - b$VAL_TOT
  cat("Filas donde SH+SP != VAL_TOT:", sum(abs(dif) > 0.01, na.rm = TRUE), "\n"); print(summary(dif[abs(dif) > 0.01]))
  
  procs <- names(sort(table(b$PROC_REA), decreasing = TRUE))[seq_len(top_proc)]
  b <- b |> mutate(
    anio_cmpt = as.integer(ANO_CMPT), mes_cmpt = as.integer(MES_CMPT),     # periodo = mes de competencia
    sexo   = case_when(SEXO == "1" ~ "Masculino", SEXO == "3" ~ "Femenino", TRUE ~ NA_character_),
    raza   = case_when(as.integer(RACA_COR) == 1 ~ "Blanca", as.integer(RACA_COR) == 2 ~ "Negra",
                       as.integer(RACA_COR) == 3 ~ "Parda", as.integer(RACA_COR) == 4 ~ "Amarilla",
                       as.integer(RACA_COR) == 5 ~ "Indígena", TRUE ~ "Sin información"),
    caracter = case_when(as.integer(CAR_INT) == 1 ~ "Electiva", as.integer(CAR_INT) == 2 ~ "Urgencia", TRUE ~ "Otro"),
    grupo_edad = cut(edad, c(-Inf, 39, 49, 59, 69, 79, Inf), labels = c("<40","40-49","50-59","60-69","70-79","80+")),
    muerte  = as.integer(MORTE),
    usa_uti = if ("UTI_MES_TO" %in% names(b)) as.integer(num(UTI_MES_TO) > 0) else NA_integer_,
    dias_uti = if ("UTI_MES_TO" %in% names(b)) num(UTI_MES_TO) else NA_real_,
    cid4    = substr(DIAG_PRINC, 1, 4),
    proc_grupo = ifelse(PROC_REA %in% procs, PROC_REA, "Otro"),
    estancia_corta = as.integer(DIAS_PERM <= 1),
    atencion_urgencia = as.integer(PROC_REA == "0301060088"),   # SIGTAP: urgencia en clínica médica, R$ 44,22 fijo
    fuera_mun = as.integer(MUNIC_RES != MUNIC_MOV))
  b$costo_ln <- log(b$VAL_TOT)
  saveRDS(b |> select(-any_of(PROXIES)), file.path(CFG3$dir_datos, "base_modelo_final.rds"))
  invisible(b)
}

descriptivo <- function(b) {
  d <- list()
  d$por_cmpt  <- count(b, anio_cmpt, mes_cmpt)
  d$por_uf    <- b |> group_by(region, uf) |> summarise(n = n(), costo_med = median(VAL_TOT), costo_total = sum(VAL_TOT), .groups = "drop") |> arrange(desc(n))
  d$sexo_edad <- b |> count(sexo, grupo_edad)
  d$raza      <- count(b, raza); d$caracter <- count(b, caracter)
  if ("ESPEC" %in% names(b)) d$espec <- count(b, ESPEC, sort = TRUE)
  cost <- function(g) b |> group_by({{ g }}) |> summarise(n = n(), mediana = median(VAL_TOT), media = mean(VAL_TOT),
                                                          p25 = quantile(VAL_TOT, .25), p75 = quantile(VAL_TOT, .75), .groups = "drop")
  d$costo_uti <- cost(usa_uti); d$costo_muerte <- cost(muerte); d$costo_proc <- cost(proc_grupo) |> arrange(desc(n))
  d$costo_corta <- cost(estancia_corta)
  d$costo_dias <- b |> mutate(dias = pmin(DIAS_PERM, 15)) |> group_by(dias) |> summarise(n = n(), mediana = median(VAL_TOT), .groups = "drop")
  d$hospitales <- b |> group_by(CNES) |> summarise(n = n(), costo_med = median(VAL_TOT), .groups = "drop")
  d$faltantes <- tibble(variable = names(b), pct_na = sapply(b, function(x) 100 * mean(is.na(x) | x == ""))) |> filter(pct_na > 0) |> arrange(desc(pct_na))
  # Prueba de bimodalidad: histograma del log del costo por procedimiento
  d$g_hist <- ggplot(b, aes(VAL_TOT, fill = proc_grupo)) + geom_histogram(bins = 80) + scale_x_log10() +
    labs(x = "VAL_TOT (R$, escala log)", y = "Internaciones", fill = "PROC_REA")
  d
}