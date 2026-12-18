# ==============================================================================
# 02_limpieza_y_proxies.R
# Limpieza, auditoría de calidad de datos, ingeniería de variables y análisis
# de evidencia de variables proxy del costo (SIH-RD Urolitiasis N20–N23).
#
# Entradas:
#   - data_filtrada/sih_rd_urolitiasis_2024_2025.rds
#   - diccionario_sih_rd.csv
#
# Salidas:
#   - taller_3/resultados/auditoria_114_variables.csv
#   - taller_3/resultados/evidencia_proxies_costo.csv
#   - taller_3/resultados/verificacion_identidad_proxies.txt
#   - taller_3/resultados/resumen_calidad_y_val_tot.txt
#   - taller_3/resultados/analisis_val_tot.csv
#   - data_filtrada/sih_rd_limpio_sin_proxies.rds (ignorado por .gitignore)
# ==============================================================================

suppressPackageStartupMessages({
  for (pkg in c("dplyr", "microdatasus")) {
    if (!requireNamespace(pkg, quietly = TRUE)) {
      stop(sprintf("El paquete '%s' es requerido y no está instalado.", pkg), call. = FALSE)
    }
  }
  library(dplyr)
  library(microdatasus)
})

# ------------------------------------------------------------------------------
# Rutas y utilidades
# ------------------------------------------------------------------------------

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

#' Resuelve diccionario_sih_rd.csv priorizando taller_3/ y como respaldo ..
resolver_ruta_diccionario <- function(dir_taller) {
  cand_interno <- file.path(dir_taller, "diccionario_sih_rd.csv")
  if (file.exists(cand_interno)) return(cand_interno)
  cand_padre <- file.path(dirname(dir_taller), "diccionario_sih_rd.csv")
  if (file.exists(cand_padre)) return(cand_padre)
  cand_interno
}

#' Sanitiza columnas de texto de latin1/CP1252 a UTF-8 válido y recorta espacios
sanitizar_texto <- function(df) {
  for (col in names(df)) {
    if (is.character(df[[col]]) || is.factor(df[[col]])) {
      x <- iconv(as.character(df[[col]]), from = "latin1", to = "UTF-8", sub = "")
      x <- trimws(x)
      x[x == ""] <- NA_character_
      df[[col]] <- x
    }
  }
  df
}

#' Recodifica códigos de forma segura aceptando variantes con o sin cero inicial
recodificar_seguro <- function(x, mapa, default_na = FALSE) {
  val <- trimws(as.character(x))
  val_sin_cero <- sub("^0+([0-9]+)$", "\\1", val)
  res <- unname(mapa[val])
  falt <- is.na(res) & !is.na(val_sin_cero)
  res[falt] <- unname(mapa[val_sin_cero[falt]])
  if (!default_na) {
    sin_match <- is.na(res) & !is.na(val)
    res[sin_match] <- val[sin_match]
  }
  res
}

# ------------------------------------------------------------------------------
# 1. Auditoría de las 114 variables con diccionario_sih_rd.csv
# ------------------------------------------------------------------------------

VARS_COSTO_PROXIES <- c(
  "VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP",
  "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
  "VAL_UTI", "US_TOT", "TOT_PT_SP", "VAL_SH_FED", "VAL_SP_FED",
  "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI"
)

VARS_IDENTIFICADORES <- c(
  "N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
  "CEP", "SEQUENCIA", "REMESSA", "INSC_PN", "AUD_JUST", "SIS_JUST"
)

VARS_OTRO_TIPO_AIH <- c(
  "NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2",
  "GESTRISCO", "IND_VDRL", "CID_NOTIF"
)

VARS_DESCARTADAS_MANUALMENTE <- c(
  "VINCPREV", "CBOR", "CNAER", "NACIONAL", "HOMONIMO",
  "GESTOR_COD", "GESTOR_TP", "FONTE_ORC", "ETNIA", "FAEC_TP",
  "MARCA_UCI", paste0("TPDISEC", 1:9)
)

VARS_REEMPLAZADAS_DERIVADAS <- c(
  "NASC", "DT_INTER", "DT_SAIDA", "IDADE", "COD_IDADE", "UF_ZI",
  "SEXO", "RACA_COR", "ESPEC", "CAR_INT", "COMPLEX", "FINANC", "GESTAO", "MORTE",
  "DIAG_PRINC", "PROC_REA", "PROC_SOLIC", "MUNIC_RES", "MUNIC_MOV",
  "COBRANCA", "NAT_JUR", "REGCT", "MARCA_UTI", "DIAGSEC1"
)

auditar_variables <- function(df, dicc) {
  n_total <- nrow(df)

  metricas <- lapply(names(df), function(v) {
    x <- df[[v]]
    es_na <- if (is.character(x)) is.na(x) | x == "" else is.na(x)
    n_na <- sum(es_na)
    vals_validos <- x[!es_na]
    n_uniq <- length(unique(vals_validos))
    ejemplo <- if (length(vals_validos) > 0) as.character(vals_validos[1]) else NA_character_

    data.frame(
      variable = v,
      clase_actual = class(x)[1],
      n_total = n_total,
      n_na_vacio = n_na,
      pct_na_vacio = round(100 * n_na / n_total, 4),
      n_unicos = n_uniq,
      es_vacia_100 = (n_na == n_total),
      es_constante = (n_uniq <= 1L),
      ejemplo = substr(ejemplo, 1, 40),
      stringsAsFactors = FALSE
    )
  })
  tabla <- bind_rows(metricas)

  auditoria <- dicc %>%
    left_join(tabla, by = "variable") %>%
    mutate(
      es_descontinuada = grepl("descontinuado", tolower(descripcion)),
      es_identificador = variable %in% VARS_IDENTIFICADORES,
      es_otro_tipo_aih = variable %in% VARS_OTRO_TIPO_AIH,
      es_descartada_manual = variable %in% VARS_DESCARTADAS_MANUALMENTE,
      es_reemplazada_derivada = variable %in% VARS_REEMPLAZADAS_DERIVADAS,
      es_proxy_costo = variable %in% VARS_COSTO_PROXIES,
      es_objetivo = (variable == "VAL_TOT"),
      accion = case_when(
        es_objetivo ~ "TARGET",
        es_proxy_costo ~ "EXCLUIR_PROXY_COSTO",
        es_vacia_100 ~ "EXCLUIR_VACIA_100",
        es_constante ~ "EXCLUIR_CONSTANTE",
        es_identificador ~ "EXCLUIR_IDENTIFICADOR",
        es_otro_tipo_aih ~ "EXCLUIR_CAMPO_TIPO_AIH",
        es_descontinuada ~ "EXCLUIR_DESCONTINUADA",
        pct_na_vacio >= 95 ~ "EXCLUIR_NULIDAD_EXTREMA",
        es_descartada_manual ~ "EXCLUIR_DESCARTADA_SIN_APORTE",
        es_reemplazada_derivada ~ "DECODIFICAR_O_DERIVAR",
        TRUE ~ "CONSERVAR_DIRECTA"
      ),
      justificacion = case_when(
        es_objetivo ~ "Variable objetivo (VAL_TOT en R$).",
        es_proxy_costo ~ "Proxy/componente del costo: reconstruye o expresa VAL_TOT.",
        es_vacia_100 ~ "100% valores faltantes en los datos 2024-2025.",
        es_constante ~ "Varianza nula (un único valor en toda la cohorte, p. ej. IDENT=1 o ceros).",
        es_identificador ~ "Identificador administrativo/tributario o texto libre de auditoría.",
        es_otro_tipo_aih ~ "Campo específico de AIH de esterilización/gestación según diccionario_sih_rd.csv.",
        es_descontinuada ~ "Campo marcado como descontinuado en diccionario_sih_rd.csv.",
        pct_na_vacio >= 95 ~ sprintf("Nulidad extrema (%.2f%% faltantes); información capturada en derivadas.", pct_na_vacio),
        es_descartada_manual ~ "Descartada por alta nulidad parcial, nula variación práctica en urolitiasis o redundancia con variables derivadas.",
        es_reemplazada_derivada ~ "Decodificada a etiqueta legible DATASUS o transformada en variables derivadas limpias.",
        TRUE ~ "Variable clínica/hospitalaria numérica o de referencia conservada directamente."
      )
    )

  auditoria
}

# ------------------------------------------------------------------------------
# 2. Tabla de evidencia de variables proxy del costo
# ------------------------------------------------------------------------------

generar_evidencia_proxies <- function(df, dicc, ruta_csv, ruta_txt) {
  y <- df$VAL_TOT
  evidencia <- lapply(VARS_COSTO_PROXIES, function(v) {
    x <- as.numeric(df[[v]])
    no_na <- sum(!is.na(x))
    n_pos <- sum(x > 0, na.rm = TRUE)
    sd_x <- stats::sd(x, na.rm = TRUE)
    cor_p <- if (!is.na(sd_x) && sd_x > 0) stats::cor(x, y, use = "complete.obs", method = "pearson") else NA_real_
    cor_s <- if (!is.na(sd_x) && sd_x > 0) stats::cor(x, y, use = "complete.obs", method = "spearman") else NA_real_

    mecanismo <- dplyr::case_when(
      v %in% c("VAL_SH", "VAL_SP", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES") ~
        "Sumando exacto de VAL_TOT (VAL_SH + VAL_SP + VAL_SH_FED + VAL_SP_FED + VAL_SH_GES + VAL_SP_GES == VAL_TOT)",
      v == "US_TOT" ~
        sprintf("Conversión directa de VAL_TOT a dólares estadounidenses (r = %.4f)", cor_p),
      v %in% c("VAL_UTI", "VAL_UCI") ~
        "Subcomponente monetario de cuidado crítico incluido dentro de VAL_TOT",
      v == "TOT_PT_SP" ~
        "Total de puntos de servicios profesionales SIGTAP (determinante directo del pago)",
      TRUE ~
        "Campo monetario descontinuado en DATASUS (constante 0 en 2024-2025)"
    )

    data.frame(
      variable = v,
      descripcion = dicc$descripcion[match(v, dicc$variable)],
      n_validos = no_na,
      n_mayor_cero = n_pos,
      pct_mayor_cero = round(100 * n_pos / nrow(df), 4),
      min = round(min(x, na.rm = TRUE), 2),
      mediana = round(stats::median(x, na.rm = TRUE), 2),
      media = round(mean(x, na.rm = TRUE), 2),
      max = round(max(x, na.rm = TRUE), 2),
      suma_total = round(sum(x, na.rm = TRUE), 2),
      cor_pearson_val_tot = round(cor_p, 6),
      cor_spearman_val_tot = round(cor_s, 6),
      r2_lineal_val_tot = round(cor_p^2, 6),
      mecanismo_fuga = mecanismo,
      decision = "EXCLUIR",
      stringsAsFactors = FALSE
    )
  }) %>% bind_rows()

  utils::write.csv(evidencia, file = ruta_csv, row.names = FALSE, fileEncoding = "UTF-8")

  # Verificación algebraica exacta de reconstrucción de VAL_TOT
  suma_comp <- df$VAL_SH + df$VAL_SP + df$VAL_SH_FED + df$VAL_SP_FED + df$VAL_SH_GES + df$VAL_SP_GES
  diff_abs <- abs(suma_comp - y)
  fit_lineal <- stats::lm(VAL_TOT ~ VAL_SH + VAL_SP + VAL_SH_FED + VAL_SP_FED + VAL_SH_GES + VAL_SP_GES, data = df)
  r2_comp <- summary(fit_lineal)$r.squared

  lineas <- c(
    "======================================================================",
    "EVIDENCIA ALGEBRAICA DE VARIABLES PROXY DEL COSTO (VAL_TOT)",
    "======================================================================",
    "Identidad verificada: VAL_TOT = VAL_SH + VAL_SP + VAL_SH_FED + VAL_SP_FED + VAL_SH_GES + VAL_SP_GES",
    sprintf("Registros evaluados:                        %s", format(nrow(df), big.mark = ",")),
    sprintf("Error absoluto máximo |Suma - VAL_TOT|:     %.12f R$", max(diff_abs, na.rm = TRUE)),
    sprintf("Error absoluto medio (MAE):                 %.12f R$", mean(diff_abs, na.rm = TRUE)),
    sprintf("Porcentaje exacto (< 0.01 R$ diferencia):   %.4f%%", 100 * mean(diff_abs < 0.01, na.rm = TRUE)),
    sprintf("R^2 de regresión lineal múltiple:           %.8f", r2_comp),
    sprintf("Correlación Pearson US_TOT vs VAL_TOT:      %.6f",
            stats::cor(df$US_TOT, y, use = "complete.obs")),
    sprintf("Correlación Pearson VAL_UTI vs VAL_TOT:     %.6f",
            stats::cor(df$VAL_UTI, y, use = "complete.obs")),
    "Conclusión: Todas las variables del grupo 'Valores' (distintas de VAL_TOT)",
    "reconstruyen o reflejan el costo facturado a posteriori y deben excluirse.",
    "======================================================================"
  )
  writeLines(lineas, con = ruta_txt)
  evidencia
}

# ------------------------------------------------------------------------------
# 3. Verificación de fechas, duplicados y análisis de VAL_TOT
# ------------------------------------------------------------------------------

verificar_fechas_y_duplicados <- function(df) {
  dt_inter <- as.Date(df$DT_INTER, format = "%Y%m%d")
  dt_saida <- as.Date(df$DT_SAIDA, format = "%Y%m%d")
  dias_calc <- as.numeric(dt_saida - dt_inter)

  n_dup_aih <- sum(duplicated(df$N_AIH))
  if (n_dup_aih > 0) {
    # Regla determinista si existieran duplicados: conservar última competencia y mayor secuencia
    df <- df %>%
      arrange(N_AIH, desc(ANO_CMPT), desc(MES_CMPT), desc(SEQUENCIA)) %>%
      distinct(N_AIH, .keep_all = TRUE)
    dt_inter <- as.Date(df$DT_INTER, format = "%Y%m%d")
    dt_saida <- as.Date(df$DT_SAIDA, format = "%Y%m%d")
    dias_calc <- as.numeric(dt_saida - dt_inter)
  }

  info <- list(
    n_inicial = length(dt_inter) + n_dup_aih,
    n_duplicados_n_aih = n_dup_aih,
    n_ident_distinto_1 = sum(df$IDENT != "1", na.rm = TRUE),
    na_dt_inter = sum(is.na(dt_inter)),
    na_dt_saida = sum(is.na(dt_saida)),
    n_salida_menor_inter = sum(dias_calc < 0, na.rm = TRUE),
    n_dias_perm_distinto_calc = sum(df$DIAS_PERM != dias_calc, na.rm = TRUE),
    n_qt_diarias_distinto_perm = sum(df$QT_DIARIAS != df$DIAS_PERM, na.rm = TRUE)
  )

  df$dt_inter_date <- dt_inter
  df$dt_saida_date <- dt_saida
  df$dias_estancia_calc <- dias_calc

  list(df = df, info = info)
}

analizar_val_tot <- function(df, ruta_csv) {
  v <- df$VAL_TOT
  q <- stats::quantile(v, probs = c(0, 0.01, 0.05, 0.25, 0.50, 0.75, 0.90, 0.95, 0.99, 0.999, 1), na.rm = TRUE)
  iqr_val <- q[["75%"]] - q[["25%"]]
  lim_sup_iqr <- q[["75%"]] + 1.5 * iqr_val

  resumen <- data.frame(
    metrica = c(
      "n_total", "n_na", "n_cero_o_negativo", "n_outliers_iqr",
      "n_mayor_p99", "min", "p01", "p05", "p25", "mediana",
      "media", "desv_est", "p75", "p90", "p95", "p99", "p999",
      "max", "limite_superior_iqr"
    ),
    valor = c(
      length(v), sum(is.na(v)), sum(v <= 0, na.rm = TRUE),
      sum(v > lim_sup_iqr, na.rm = TRUE), sum(v > q[["99%"]], na.rm = TRUE),
      q[["0%"]], q[["1%"]], q[["5%"]], q[["25%"]], q[["50%"]],
      mean(v, na.rm = TRUE), stats::sd(v, na.rm = TRUE),
      q[["75%"]], q[["90%"]], q[["95%"]], q[["99%"]], q[["99.9%"]],
      q[["100%"]], lim_sup_iqr
    ),
    stringsAsFactors = FALSE
  )
  resumen$valor <- round(resumen$valor, 4)
  utils::write.csv(resumen, file = ruta_csv, row.names = FALSE, fileEncoding = "UTF-8")
  resumen
}

# ------------------------------------------------------------------------------
# 4. Decodificación de categorías DATASUS e ingeniería de variables
# ------------------------------------------------------------------------------

MAPA_UF_IBGE <- c(
  "11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA", "16" = "AP", "17" = "TO",
  "21" = "MA", "22" = "PI", "23" = "CE", "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL",
  "28" = "SE", "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
  "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT", "52" = "GO", "53" = "DF"
)

asignar_region <- function(cod_2) {
  d1 <- substr(cod_2, 1, 1)
  dplyr::case_when(
    d1 == "1" ~ "Norte",
    d1 == "2" ~ "Nordeste",
    d1 == "3" ~ "Sudeste",
    d1 == "4" ~ "Sur",
    d1 == "5" ~ "Centro-Oeste",
    TRUE ~ NA_character_
  )
}

clasificar_capitulo_cie10 <- function(cod) {
  x <- toupper(trimws(as.character(cod)))
  letra <- substr(x, 1, 1)
  num <- suppressWarnings(as.integer(substr(x, 2, 3)))
  dplyr::case_when(
    is.na(x) | x == "" ~ "Sin diag. secundario",
    letra %in% c("A", "B") ~ "Cap I - Infecciosas",
    letra %in% c("C") | (letra == "D" & num <= 48) ~ "Cap II - Neoplasias",
    letra == "D" & num >= 50 ~ "Cap III - Sangre/Inmune",
    letra == "E" ~ "Cap IV - Endocrinas/Metab.",
    letra == "F" ~ "Cap V - Mentales",
    letra == "G" ~ "Cap VI - Sistema nervioso",
    letra == "H" & num <= 59 ~ "Cap VII - Ojo",
    letra == "H" & num >= 60 ~ "Cap VIII - Oido",
    letra == "I" ~ "Cap IX - Circulatorio",
    letra == "J" ~ "Cap X - Respiratorio",
    letra == "K" ~ "Cap XI - Digestivo",
    letra == "L" ~ "Cap XII - Piel",
    letra == "M" ~ "Cap XIII - Osteomuscular",
    letra == "N" ~ "Cap XIV - Genitourinario",
    letra == "O" ~ "Cap XV - Embarazo/Parto",
    letra == "P" ~ "Cap XVI - Perinatal",
    letra == "Q" ~ "Cap XVII - Malformaciones",
    letra == "R" ~ "Cap XVIII - Sintomas/Hallazgos",
    letra %in% c("S", "T") ~ "Cap XIX - Traumatismos/Enven.",
    letra %in% c("V", "W", "X", "Y") ~ "Cap XX - Causas externas",
    letra == "Z" ~ "Cap XXI - Factores salud",
    TRUE ~ "Otro capitulo"
  )
}

distancia_haversine_km <- function(lat1, lon1, lat2, lon2) {
  rad <- pi / 180
  dlat <- (lat2 - lat1) * rad
  dlon <- (lon2 - lon1) * rad
  a <- sin(dlat / 2)^2 + cos(lat1 * rad) * cos(lat2 * rad) * sin(dlon / 2)^2
  2 * 6371 * asin(pmin(1, sqrt(a)))
}

decodificar_y_derivar <- function(df) {
  # Mapas oficiales DATASUS (normalizados para códigos con/sin cero inicial)
  mapa_sexo <- c("1" = "Masculino", "2" = "Femenino", "3" = "Femenino")
  mapa_raca <- c("1" = "Blanca", "2" = "Negra", "3" = "Parda", "4" = "Amarilla", "5" = "Indigena")
  mapa_espec <- c(
    "1" = "Quirurgico", "2" = "Obstetrico", "3" = "Clinico", "4" = "Cronico",
    "5" = "Psiquiatria", "6" = "Neumologia sanitaria", "7" = "Pediatrico",
    "8" = "Rehabilitacion", "9" = "Hospital Dia - Quirurgico",
    "13" = "Hospital Dia - Geriatria", "87" = "Salud Mental - Clinico"
  )
  mapa_car_int <- c(
    "1" = "Electiva", "2" = "Urgencia", "3" = "Accidente laboral",
    "4" = "Accidente trayecto", "5" = "Accidente transito", "6" = "Otras lesiones/envenen."
  )
  mapa_complex <- c("1" = "Atencion Basica", "2" = "Media complejidad", "3" = "Alta complejidad")
  mapa_financ <- c(
    "1" = "Atencion Basica", "2" = "Asistencia Farmaceutica",
    "4" = "FAEC", "5" = "Incentivo MAC", "6" = "MAC (Media y Alta Complejidad)",
    "7" = "Vigilancia en Salud"
  )
  mapa_gestao <- c("0" = "Estatal", "1" = "Municipal plena", "2" = "Estatal plena")
  mapa_morte <- c("0" = "No", "1" = "Si")
  mapa_cod_idade <- c("2" = "Dias", "3" = "Meses", "4" = "Anos", "5" = "Centena (100+)")

  # Unificación de edad usando IDADE y COD_IDADE
  cod_edad_clean <- trimws(as.character(df$COD_IDADE))
  edad_anios <- dplyr::case_when(
    cod_edad_clean == "2" ~ df$IDADE / 365.25,
    cod_edad_clean == "3" ~ df$IDADE / 12,
    cod_edad_clean == "4" ~ df$IDADE,
    cod_edad_clean == "5" ~ 100 + df$IDADE,
    TRUE ~ NA_real_
  )

  # Códigos de 2 dígitos UF desde MUNIC_MOV (hospital) y MUNIC_RES (paciente)
  cod_uf_hosp <- substr(sprintf("%-6s", df$MUNIC_MOV), 1, 2)
  cod_uf_res <- substr(sprintf("%-6s", df$MUNIC_RES), 1, 2)

  # Conteo y capítulo de diagnósticos secundarios DIAGSEC1..DIAGSEC9
  cols_diagsec <- paste0("DIAGSEC", 1:9)
  mat_diagsec <- sapply(cols_diagsec, function(c) {
    x <- df[[c]]
    !is.na(x) & x != ""
  })
  n_diag_sec <- rowSums(mat_diagsec)

  # Enriquecimiento IBGE con microdatasus::tabMun
  mun_ref <- microdatasus::tabMun %>%
    transmute(
      mun_cod = as.character(munResCod),
      mun_lat = as.numeric(munResLat),
      mun_lon = as.numeric(munResLon),
      mun_tipo = as.character(munResTipo)
    ) %>%
    distinct(mun_cod, .keep_all = TRUE)

  df <- df %>%
    left_join(
      mun_ref %>% rename(MUNIC_RES = mun_cod, lat_res = mun_lat, lon_res = mun_lon, tipo_mun_res = mun_tipo),
      by = "MUNIC_RES"
    ) %>%
    left_join(
      mun_ref %>% rename(MUNIC_MOV = mun_cod, lat_mov = mun_lat, lon_mov = mun_lon, tipo_mun_mov = mun_tipo),
      by = "MUNIC_MOV"
    )

  # Enriquecimiento SIGTAP con microdatasus::sigtab para descripción del procedimiento
  sigtab_ref <- microdatasus::sigtab %>%
    transmute(
      PROC_REA = as.character(COD),
      proc_rea_desc = iconv(as.character(nome_proced), from = "latin1", to = "UTF-8", sub = "")
    ) %>%
    distinct(PROC_REA, .keep_all = TRUE)

  df <- df %>% left_join(sigtab_ref, by = "PROC_REA")

  # Días de semana en español sin depender de locale del sistema
  dias_es <- c("Domingo", "Lunes", "Martes", "Miercoles", "Jueves", "Viernes", "Sabado")
  wday_idx <- as.POSIXlt(df$dt_inter_date)$wday + 1L

  df %>%
    mutate(
      # Decodificaciones DATASUS
      sexo = factor(recodificar_seguro(SEXO, mapa_sexo, default_na = TRUE)),
      raca_cor = factor(recodificar_seguro(RACA_COR, mapa_raca, default_na = TRUE)),
      espec = factor(recodificar_seguro(ESPEC, mapa_espec)),
      car_int = factor(recodificar_seguro(CAR_INT, mapa_car_int)),
      complex = factor(recodificar_seguro(COMPLEX, mapa_complex)),
      financ = factor(recodificar_seguro(FINANC, mapa_financ)),
      gestao = factor(recodificar_seguro(GESTAO, mapa_gestao, default_na = TRUE)),
      morte = factor(recodificar_seguro(MORTE, mapa_morte)),
      cod_idade_desc = factor(recodificar_seguro(COD_IDADE, mapa_cod_idade)),
      nat_jur_grupo = factor(dplyr::case_when(
        substr(NAT_JUR, 1, 1) == "1" ~ "Publico",
        substr(NAT_JUR, 1, 1) == "2" ~ "Privado empresarial",
        substr(NAT_JUR, 1, 1) == "3" ~ "Sin fines de lucro / Filantropico",
        TRUE ~ "Otros"
      )),
      motivo_salida_grupo = factor(dplyr::case_when(
        substr(COBRANCA, 1, 1) == "1" ~ "Alta",
        substr(COBRANCA, 1, 1) == "2" ~ "Permanencia",
        substr(COBRANCA, 1, 1) == "3" ~ "Transferencia",
        substr(COBRANCA, 1, 1) == "4" ~ "Obito",
        substr(COBRANCA, 1, 1) == "5" ~ "Cierre administrativo",
        substr(COBRANCA, 1, 1) == "6" ~ "Alta obstetrica",
        TRUE ~ "Otro"
      )),
      tiene_regla_contractual = factor(ifelse(REGCT == "0000" | is.na(REGCT), "No", "Si")),

      # Edad unificada y grupos
      edad_anios = round(edad_anios, 4),
      grupo_edad = factor(
        cut(
          edad_anios,
          breaks = c(-Inf, 17.9999, 29.9999, 44.9999, 59.9999, 74.9999, Inf),
          labels = c("0-17", "18-29", "30-44", "45-59", "60-74", "75+")
        ),
        ordered = TRUE
      ),

      # Geografía hospital y residencia
      uf_hospital = factor(unname(MAPA_UF_IBGE[cod_uf_hosp])),
      region_hospital = factor(asignar_region(cod_uf_hosp)),
      uf_residencia = factor(unname(MAPA_UF_IBGE[cod_uf_res])),
      region_residencia = factor(asignar_region(cod_uf_res)),
      fuera_municipio_res = factor(ifelse(MUNIC_RES != MUNIC_MOV, "Si", "No")),
      fuera_uf_res = factor(ifelse(cod_uf_res != cod_uf_hosp, "Si", "No")),
      distancia_res_hosp_km = round(distancia_haversine_km(lat_res, lon_res, lat_mov, lon_mov), 2),

      # Temporalidad de internación y competencia
      anio_inter = as.integer(format(dt_inter_date, "%Y")),
      mes_inter = as.integer(format(dt_inter_date, "%m")),
      dia_semana_inter = factor(dias_es[wday_idx], levels = dias_es),
      fin_semana_inter = factor(ifelse(wday_idx %in% c(1L, 7L), "Si", "No")),

      # Diagnósticos principal y secundarios
      diag_princ_3cat = factor(substr(toupper(DIAG_PRINC), 1, 3)),
      diag_princ_subcat = factor(toupper(DIAG_PRINC)),
      tiene_diag_sec = factor(ifelse(n_diag_sec > 0, "Si", "No")),
      n_diag_sec = as.integer(n_diag_sec),
      cap_diag_sec1 = factor(clasificar_capitulo_cie10(DIAGSEC1)),

      # Procedimientos y estancia/UTI
      proc_rea_cod = PROC_REA,
      proc_rea_subgrupo = factor(substr(PROC_REA, 1, 4)),
      cambio_procedimiento = factor(ifelse(PROC_REA != PROC_SOLIC, "Si", "No")),
      uso_uti = factor(ifelse(
        (!is.na(UTI_MES_TO) & UTI_MES_TO > 0) | (!is.na(MARCA_UTI) & !(MARCA_UTI %in% c("0", "00"))),
        "Si", "No"
      )),
      diferencia_diarias = as.numeric(QT_DIARIAS - DIAS_PERM)
    )
}

# ------------------------------------------------------------------------------
# Ejecución principal
# ------------------------------------------------------------------------------
main <- function() {
  dir_taller <- detectar_dir_taller()
  dir_filtrada <- resolver_dir_datos(dir_taller)
  dir_resultados <- file.path(dir_taller, "resultados")
  dir.create(dir_filtrada, recursive = TRUE, showWarnings = FALSE)
  dir.create(dir_resultados, recursive = TRUE, showWarnings = FALSE)

  ruta_entrada <- file.path(dir_filtrada, "sih_rd_urolitiasis_2024_2025.rds")
  ruta_dicc <- resolver_ruta_diccionario(dir_taller)
  ruta_salida_limpia <- file.path(dir_filtrada, "sih_rd_limpio_sin_proxies.rds")

  message("Cargando microdatos consolidados...")
  df_raw <- readRDS(ruta_entrada)
  df_raw <- sanitizar_texto(df_raw)
  dicc <- utils::read.csv(ruta_dicc, stringsAsFactors = FALSE, fileEncoding = "UTF-8")

  # 1. Auditoría de las 114 variables (sincronizada con cols_excluir)
  message("Auditando las 114 variables con diccionario_sih_rd.csv...")
  auditoria <- auditar_variables(df_raw, dicc)
  utils::write.csv(
    auditoria,
    file = file.path(dir_resultados, "auditoria_114_variables.csv"),
    row.names = FALSE,
    fileEncoding = "UTF-8"
  )

  # 2. Evidencia empírica y algebraica de variables proxy del costo
  message("Generando evidencia de variables proxy del costo...")
  generar_evidencia_proxies(
    df_raw,
    dicc,
    ruta_csv = file.path(dir_resultados, "evidencia_proxies_costo.csv"),
    ruta_txt = file.path(dir_resultados, "verificacion_identidad_proxies.txt")
  )

  # 3. Verificación de fechas y duplicados por N_AIH
  message("Verificando coherencia de fechas y duplicados por N_AIH...")
  res_fd <- verificar_fechas_y_duplicados(df_raw)
  df_work <- res_fd$df
  info_fd <- res_fd$info
  rm(df_raw)
  invisible(gc(verbose = FALSE))

  # 4. Análisis de VAL_TOT (antes de filtrar registros con VAL_TOT <= 0)
  message("Analizando distribución, ceros y extremos de VAL_TOT...")
  resumen_val <- analizar_val_tot(df_work, file.path(dir_resultados, "analisis_val_tot.csv"))
  n_cero <- sum(df_work$VAL_TOT <= 0, na.rm = TRUE)

  # 5. Decodificación e ingeniería de variables
  message("Decodificando categorías DATASUS y construyendo variables derivadas...")
  df_enriq <- decodificar_y_derivar(df_work)
  rm(df_work)
  invisible(gc(verbose = FALSE))

  # Excluir registros con costo nulo o negativo (VAL_TOT <= 0) para modelamiento
  df_enriq <- df_enriq %>% filter(!is.na(VAL_TOT), VAL_TOT > 0)

  # 6. Selección final estricta: sincronizada 100% con auditoria_114_variables.csv
  cols_excluir <- unique(c(
    auditoria$variable[grepl("^EXCLUIR_", auditoria$accion) |
      auditoria$accion == "DECODIFICAR_O_DERIVAR"],
    VARS_DESCARTADAS_MANUALMENTE,
    VARS_REEMPLAZADAS_DERIVADAS,
    "dt_inter_date", "dt_saida_date", "dias_estancia_calc",
    "lat_res", "lon_res", "lat_mov", "lon_mov"
  ))

  # Conservar CNES opcionalmente para referencia de establecimiento/agregaciones
  cols_mantener <- setdiff(names(df_enriq), cols_excluir)
  df_limpio <- df_enriq[, cols_mantener, drop = FALSE]
  rm(df_enriq)
  invisible(gc(verbose = FALSE))

  # Verificación de seguridad: ninguna variable proxy ni excluida puede permanecer
  proxies_remanentes <- intersect(names(df_limpio), VARS_COSTO_PROXIES)
  if (length(proxies_remanentes) > 0) {
    stop("Error crítico: permanecieron proxies del costo: ",
         paste(proxies_remanentes, collapse = ", "), call. = FALSE)
  }

  saveRDS(df_limpio, file = ruta_salida_limpia, compress = "gzip")

  resumen_calidad <- list(
    n_inicial = info_fd$n_inicial,
    n_duplicados_n_aih = info_fd$n_duplicados_n_aih,
    n_ident_distinto_1 = info_fd$n_ident_distinto_1,
    na_dt_inter = info_fd$na_dt_inter,
    na_dt_saida = info_fd$na_dt_saida,
    n_salida_menor_inter = info_fd$n_salida_menor_inter,
    n_dias_perm_distinto_calc = info_fd$n_dias_perm_distinto_calc,
    n_qt_diarias_distinto_perm = info_fd$n_qt_diarias_distinto_perm,
    n_val_tot_cero_neg = n_cero,
    n_final = nrow(df_limpio),
    n_cols_final = ncol(df_limpio)
  )
  saveRDS(resumen_calidad, file = file.path(dir_resultados, "resumen_calidad.rds"))

  # Reporte textual resumen de calidad
  lineas_calidad <- c(
    "======================================================================",
    "RESUMEN DE CALIDAD DE DATOS Y LIMPIEZA (SIH-RD Urolitiasis 2024-2025)",
    "======================================================================",
    sprintf("Registros iniciales consolidados:               %s", format(info_fd$n_inicial, big.mark = ",")),
    sprintf("Duplicados por N_AIH detectados:                %d", info_fd$n_duplicados_n_aih),
    sprintf("Registros con IDENT != 1:                       %d", info_fd$n_ident_distinto_1),
    sprintf("NAs en DT_INTER / DT_SAIDA:                     %d / %d", info_fd$na_dt_inter, info_fd$na_dt_saida),
    sprintf("Inconsistencias DT_SAIDA < DT_INTER:            %d", info_fd$n_salida_menor_inter),
    sprintf("Discrepancias DIAS_PERM != (DT_SAIDA-DT_INTER): %d", info_fd$n_dias_perm_distinto_calc),
    sprintf("Registros con QT_DIARIAS != DIAS_PERM:          %s", format(info_fd$n_qt_diarias_distinto_perm, big.mark = ",")),
    sprintf("Registros excluidos por VAL_TOT <= 0:           %d", n_cero),
    sprintf("Registros finales en dataset limpio:            %s", format(nrow(df_limpio), big.mark = ",")),
    sprintf("Columnas en dataset limpio (sin proxies):       %d", ncol(df_limpio)),
    sprintf("Archivo limpio guardado en:                     %s (%.2f MB)",
            ruta_salida_limpia, file.info(ruta_salida_limpia)$size / (1024^2)),
    "",
    "Columnas finales del dataset limpio:",
    paste(" -", names(df_limpio))
  )
  writeLines(lineas_calidad, con = file.path(dir_resultados, "resumen_calidad_y_val_tot.txt"))
  cat(paste(lineas_calidad, collapse = "\n"), "\n")
}

if (sys.nframe() == 0) {
  main()
}
