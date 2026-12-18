# ==============================================================================
# 03_analisis_descriptivo.R
# Análisis descriptivo completo de la cohorte limpia de internaciones por
# litiasis urinaria (CIE-10 N20–N23) en el SUS de Brasil (2024–2025).
#
# Salidas en taller_3/resultados/:
#   - desc_faltantes.rds
#   - desc_val_tot.rds
#   - desc_tablas_categorias.rds
#   - desc_dist_val_tot.png
#   - desc_internaciones_mes.png
#   - desc_costo_uci.png
#   - desc_costo_dias.png
# ==============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(ggplot2)
  library(scales)
})

#' Detecta la propia carpeta taller_3/ buscando taller_3.qmd (--file=, '.', './taller_3')
detectar_dir_taller <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  idx_file <- grep("^--file=", args)
  if (length(idx_file) > 0) {
    ruta_script <- sub("^--file=", "", args[idx_file[1]])
    dir_script <- dirname(normalizePath(ruta_script, winslash = "/", mustWork = FALSE))
    if (file.exists(file.path(dir_script, "taller_3.qmd"))) {
      return(normalizePath(dir_script, winslash = "/", mustWork = TRUE))
    }
  }
  for (cand in c(".", "taller_3")) {
    if (file.exists(file.path(cand, "taller_3.qmd"))) {
      return(normalizePath(cand, winslash = "/", mustWork = TRUE))
    }
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

#' Resuelve data_filtrada/ priorizando taller_3/data_filtrada y luego ../data_filtrada
resolver_dir_datos <- function(dir_taller) {
  cand_interno <- file.path(dir_taller, "data_filtrada")
  cand_padre   <- file.path(dirname(dir_taller), "data_filtrada")
  if (dir.exists(cand_interno)) return(cand_interno)
  if (dir.exists(cand_padre))   return(cand_padre)
  cand_interno
}

#' Localiza la primera columna disponible entre candidatos
buscar_col <- function(df, candidatos) {
  encontrada <- intersect(candidatos, names(df))
  if (length(encontrada) == 0) return(NULL)
  encontrada[1]
}

#' Resume conteo, participación porcentual y estadísticos de VAL_TOT con encabezado claro
resumir_grupo <- function(df, col_name, top_n = 20, ordenar_por = c("n", "nivel"), etiqueta_col = "Categoría") {
  if (is.null(col_name)) return(NULL)
  ordenar_por <- match.arg(ordenar_por)

  res <- df %>%
    mutate(grupo = ifelse(is.na(.data[[col_name]]), "Sin dato", as.character(.data[[col_name]]))) %>%
    group_by(grupo) %>%
    summarise(
      Internaciones = n(),
      `Porcentaje (%)` = round(100 * n() / nrow(df), 2),
      `Media (R$)` = round(mean(VAL_TOT), 2),
      `Mediana (R$)` = round(median(VAL_TOT), 2),
      `RIC (R$)` = round(IQR(VAL_TOT), 2),
      .groups = "drop"
    )

  if (ordenar_por == "n") {
    res <- res %>% arrange(desc(Internaciones))
  }
  res <- res %>% slice_head(n = top_n)
  names(res)[1] <- etiqueta_col
  res
}

main <- function() {
  dir_taller <- detectar_dir_taller()
  dir_filtrada <- resolver_dir_datos(dir_taller)
  dir_resultados <- file.path(dir_taller, "resultados")
  dir.create(dir_resultados, recursive = TRUE, showWarnings = FALSE)

  ruta_datos <- file.path(dir_filtrada, "sih_rd_limpio_sin_proxies.rds")
  datos <- readRDS(ruta_datos)

  # 1. Análisis de valores faltantes (Sección 4.4)
  tabla_na <- data.frame(
    Variable = names(datos),
    Faltantes = colSums(is.na(datos)),
    Porcentaje_NA = round(100 * colMeans(is.na(datos)), 2),
    row.names = NULL,
    stringsAsFactors = FALSE
  ) %>% arrange(desc(Faltantes))

  saveRDS(tabla_na, file.path(dir_resultados, "desc_faltantes.rds"))

  # 2. Distribución general de VAL_TOT (tendencia central, dispersión, asimetría y extremos)
  v <- datos$VAL_TOT
  asimetria <- mean((v - mean(v))^3) / (sd(v)^3)

  resumen_val_tot <- data.frame(
    N = length(v),
    Media = round(mean(v), 2),
    DE = round(sd(v), 2),
    Mediana = round(median(v), 2),
    RIC = round(IQR(v), 2),
    Asimetria = round(asimetria, 3),
    Minimo = round(min(v), 2),
    P05 = round(as.numeric(quantile(v, 0.05)), 2),
    P25 = round(as.numeric(quantile(v, 0.25)), 2),
    P75 = round(as.numeric(quantile(v, 0.75)), 2),
    P95 = round(as.numeric(quantile(v, 0.95)), 2),
    P99 = round(as.numeric(quantile(v, 0.99)), 2),
    Maximo = round(max(v), 2),
    row.names = NULL
  )

  print(resumen_val_tot)
  saveRDS(resumen_val_tot, file.path(dir_resultados, "desc_val_tot.rds"))

  fmt_reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
  fmt_miles  <- label_number(big.mark = ".", decimal.mark = ",")

  # Gráfico de distribución de VAL_TOT (escala log10 para visualizar asimetría)
  g_dist_val <- ggplot(datos, aes(x = VAL_TOT)) +
    geom_histogram(bins = 60, fill = "#2b5c8f", color = "white", alpha = 0.9) +
    geom_vline(xintercept = median(v), color = "#cb4335", linetype = "dashed", linewidth = 0.8) +
    geom_vline(xintercept = mean(v), color = "#d68910", linetype = "dotted", linewidth = 0.9) +
    scale_x_log10(labels = fmt_reales, expand = expansion(mult = c(0.02, 0.08))) +
    scale_y_continuous(labels = fmt_miles) +
    labs(
      title = "Distribución del costo por internación (VAL_TOT) — Litiasis urinaria (N20–N23)",
      subtitle = sprintf("Mediana: R$ %.2f (rojo) | Media: R$ %.2f (ámbar) | Asimetría: %.2f",
                         median(v), mean(v), asimetria),
      x = "Costo total de la internación (Reales - escala log)",
      y = "Número de internaciones"
    ) +
    theme_minimal()

  ggsave(file.path(dir_resultados, "desc_dist_val_tot.png"),
         g_dist_val, width = 8, height = 4.8, dpi = 150)

  # 3. Tramos de días de permanencia (consistentes con boxplot)
  if ("DIAS_PERM" %in% names(datos)) {
    datos <- datos %>%
      mutate(tramo_dias = cut(
        DIAS_PERM,
        breaks = c(-1, 1, 3, 7, 14, Inf),
        labels = c("0-1 días", "2-3 días", "4-7 días", "8-14 días", "15+ días")
      ))
  }

  col_anio   <- buscar_col(datos, c("ANO_CMPT", "anio_inter", "anio"))
  col_mes    <- buscar_col(datos, c("MES_CMPT", "mes_inter", "mes"))
  col_estado <- buscar_col(datos, c("uf_hospital", "uf_hosp", "UF_ZI", "estado"))
  col_region <- buscar_col(datos, c("region_hospital", "region_hosp", "region"))
  col_sexo   <- buscar_col(datos, c("sexo", "sexo_desc", "SEXO"))
  col_edad_g <- buscar_col(datos, c("grupo_edad", "rango_edad"))
  col_raza   <- buscar_col(datos, c("raca_cor", "raca_cor_desc", "RACA_COR"))
  col_car    <- buscar_col(datos, c("car_int", "car_int_desc", "CAR_INT"))
  col_espec  <- buscar_col(datos, c("espec", "espec_desc", "ESPEC"))
  col_uti    <- buscar_col(datos, c("uso_uti"))
  col_desenl <- buscar_col(datos, c("motivo_salida_grupo", "morte", "MORTE"))
  col_morte  <- buscar_col(datos, c("morte", "MORTE"))
  col_hosp   <- buscar_col(datos, c("CNES", "cnes"))

  tabla_mes <- resumir_grupo(datos, col_mes, 12, ordenar_por = "nivel", etiqueta_col = "Mes")
  if (!is.null(tabla_mes)) {
    tabla_mes <- tabla_mes %>% arrange(as.integer(.data[["Mes"]]))
  }

  tabla_anio <- resumir_grupo(datos, col_anio, 10, ordenar_por = "nivel", etiqueta_col = "Año")
  if (!is.null(tabla_anio)) {
    tabla_anio <- tabla_anio %>% arrange(as.integer(.data[["Año"]]))
  }

  tabla_tramo_dias <- resumir_grupo(datos, "tramo_dias", 10, ordenar_por = "nivel", etiqueta_col = "Tramo de estancia")
  if (!is.null(tabla_tramo_dias)) {
    orden_tramos <- c("0-1 días", "2-3 días", "4-7 días", "8-14 días", "15+ días")
    tabla_tramo_dias <- tabla_tramo_dias %>%
      mutate(`Tramo de estancia` = factor(`Tramo de estancia`, levels = orden_tramos)) %>%
      arrange(`Tramo de estancia`) %>%
      mutate(`Tramo de estancia` = as.character(`Tramo de estancia`))
  }

  tablas_desc <- list(
    por_anio       = tabla_anio,
    por_mes        = tabla_mes,
    por_estado     = resumir_grupo(datos, col_estado, 27, etiqueta_col = "UF"),
    por_region     = resumir_grupo(datos, col_region, 10, etiqueta_col = "Macrorregión"),
    por_sexo       = resumir_grupo(datos, col_sexo, 10, etiqueta_col = "Sexo"),
    por_edad_grp   = resumir_grupo(datos, col_edad_g, 15, ordenar_por = "nivel", etiqueta_col = "Grupo etario"),
    por_raza       = resumir_grupo(datos, col_raza, 10, etiqueta_col = "Raza o color"),
    por_caracter   = resumir_grupo(datos, col_car, 10, etiqueta_col = "Carácter de internación"),
    por_espec      = resumir_grupo(datos, col_espec, 15, etiqueta_col = "Especialidad de cama"),
    por_uci        = resumir_grupo(datos, col_uti, 5, etiqueta_col = "Uso de UCI"),
    por_desenlace  = resumir_grupo(datos, col_desenl, 10, etiqueta_col = "Motivo de salida"),
    por_morte      = resumir_grupo(datos, col_morte, 5, etiqueta_col = "Óbito hospitalario"),
    top_hospital   = resumir_grupo(datos, col_hosp, 15, etiqueta_col = "Hospital (CNES)"),
    por_tramo_dias = tabla_tramo_dias
  )

  saveRDS(tablas_desc, file.path(dir_resultados, "desc_tablas_categorias.rds"))

  # 4. Gráfico adicional: número de internaciones por mes/año
  if (!is.null(col_anio) && !is.null(col_mes)) {
    df_mensual <- datos %>%
      group_by(Anio = factor(.data[[col_anio]]), Mes = as.integer(.data[[col_mes]])) %>%
      summarise(Internaciones = n(), .groups = "drop")

    g_mes <- ggplot(df_mensual, aes(x = Mes, y = Internaciones, color = Anio, group = Anio)) +
      geom_line(linewidth = 1) +
      geom_point(size = 2.2) +
      scale_x_continuous(breaks = 1:12) +
      scale_y_continuous(labels = fmt_miles) +
      scale_color_manual(values = c("2024" = "#1f618d", "2025" = "#cb4335")) +
      labs(
        title = "Evolución mensual de internaciones por litiasis urinaria (2024–2025)",
        subtitle = "Competencia SIH-RD (27 unidades federativas de Brasil)",
        x = "Mes de competencia",
        y = "Número de internaciones",
        color = "Año"
      ) +
      theme_minimal()

    ggsave(file.path(dir_resultados, "desc_internaciones_mes.png"),
           g_mes, width = 8, height = 4.5, dpi = 150)
  }

  # 5. Gráficos descriptivos clave (UCI y Días de permanencia vs Costo)
  if (!is.null(col_uti)) {
    g_uci <- datos %>%
      mutate(UCI = ifelse(is.na(.data[[col_uti]]), "Sin dato", as.character(.data[[col_uti]]))) %>%
      ggplot(aes(x = UCI, y = VAL_TOT, fill = UCI)) +
      geom_boxplot(outlier.alpha = 0.15, show.legend = FALSE) +
      scale_y_log10(labels = fmt_reales) +
      labs(
        title = "Costo de internación según uso de UCI",
        x = "Uso de Unidad de Cuidados Intensivos (UCI)",
        y = "VAL_TOT (Reales - escala log)"
      ) +
      theme_minimal()
    ggsave(file.path(dir_resultados, "desc_costo_uci.png"), g_uci, width = 6.5, height = 4.5, dpi = 150)
  }

  if ("tramo_dias" %in% names(datos)) {
    g_dias <- datos %>%
      filter(!is.na(tramo_dias)) %>%
      ggplot(aes(x = tramo_dias, y = VAL_TOT, fill = tramo_dias)) +
      geom_boxplot(outlier.alpha = 0.12, show.legend = FALSE) +
      scale_y_log10(labels = fmt_reales) +
      labs(
        title = "Costo de internación según días de permanencia",
        x = "Duración de la estancia (DIAS_PERM)",
        y = "VAL_TOT (Reales - escala log)"
      ) +
      theme_minimal()
    ggsave(file.path(dir_resultados, "desc_costo_dias.png"), g_dias, width = 7.5, height = 4.5, dpi = 150)
  }

  cat(sprintf("Análisis descriptivo completado. Resultados guardados en: %s\n", dir_resultados))
}

if (sys.nframe() == 0) {
  main()
}
