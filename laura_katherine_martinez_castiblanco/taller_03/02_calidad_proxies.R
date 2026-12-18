# =============================================================================
# 02_calidad_proxies.R · Calidad de datos + evidencia de variables proxy del costo
# Uso: source("02_calidad_proxies.R"); res <- correr_calidad()
# Entrada: datos/base_modelo.rds (de 01_construir_base.R). Salida: datos/base_limpia.rds
# =============================================================================
source("config.R")
suppressPackageStartupMessages({ library(dplyr); library(tidyr); library(lubridate) })

UF_SIGLA <- c("11"="RO","12"="AC","13"="AM","14"="RR","15"="PA","16"="AP","17"="TO","21"="MA","22"="PI","23"="CE",
  "24"="RN","25"="PB","26"="PE","27"="AL","28"="SE","29"="BA","31"="MG","32"="ES","33"="RJ","35"="SP","41"="PR",
  "42"="SC","43"="RS","50"="MS","51"="MT","52"="GO","53"="DF")
REGION <- c("1"="Norte","2"="Nordeste","3"="Sudeste","4"="Sul","5"="Centro-Oeste")

correr_calidad <- function() {
  base <- readRDS(CFG3$base_modelo)
  out <- list()

  # --- 1. Estados y meses (hospital = MUNIC_MOV) ---------------------------------
  base <- base |> mutate(uf_cod = substr(MUNIC_MOV, 1, 2), uf = unname(UF_SIGLA[uf_cod]),
                         region = unname(REGION[substr(MUNIC_MOV, 1, 1)]),
                         anio = year(dt_inter), mes = month(dt_inter))
  out$n_uf <- n_distinct(base$uf, na.rm = TRUE)
  out$por_anio_mes <- count(base, anio, mes)             # ojo: DT_INTER puede caer fuera de 2024-2025
  out$por_uf <- count(base, uf, sort = TRUE)
  cat("Estados presentes:", out$n_uf, "(esperado 27)\n")

  # --- 2. Columnas vacías / constantes: eliminar ---------------------------------
  vacias <- attr(base, "auditoria")$cols_vacias
  cat("Columnas vacías/constantes (", length(vacias), "):\n"); print(vacias)
  base <- base |> select(-any_of(vacias))
  out$cols_vacias <- vacias

  # --- 3. Coherencia de fechas ----------------------------------------------------
  out$fechas <- tibble(
    saida_antes_de_inter = sum(base$dt_saida < base$dt_inter, na.rm = TRUE),
    sin_fecha            = sum(is.na(base$dt_inter) | is.na(base$dt_saida)),
    dias_perm_distinto   = sum(base$DIAS_PERM != base$dias_fechas, na.rm = TRUE),
    inter_fuera_2024_25  = sum(!(base$anio %in% CFG3$anios), na.rm = TRUE),
    saida_fuera_2024_25  = sum(!(year(base$dt_saida) %in% CFG3$anios), na.rm = TRUE))
  print(out$fechas)
  # Qué hacer: justificar. Si DIAS_PERM difiere de las fechas, ver cuántos difieren en > 1 día.
  # Internaciones iniciadas en 2023 y dadas de alta en 2024 son legítimas (SIH-RD se organiza por mes de ALTA).

  # --- 4. Costo VAL_TOT: nulos, ceros, asimetría, extremos --------------------------
  v <- base$VAL_TOT
  q <- quantile(v, c(0, .01, .25, .5, .75, .95, .99, 1), na.rm = TRUE)
  lv <- log(v[v > 0]); iqr <- IQR(lv); lim <- quantile(lv, c(.25, .75)) + c(-3, 3) * iqr
  out$costo <- list(
    resumen = q, media = mean(v), cv = sd(v) / mean(v),
    asimetria = mean((v - mean(v))^3) / sd(v)^3,
    n_nulos_o_cero = sum(is.na(v) | v <= 0),
    n_extremos_log_3iqr = sum(log(v) < lim[1] | log(v) > lim[2], na.rm = TRUE))
  print(out$costo)

  # --- 5. PROXIES del costo --------------------------------------------------------
  # Verifique estos nombres en diccionario_sih_rd.csv (los ausentes se ignoran).
  cand <- intersect(c("VAL_SH","VAL_SP","VAL_SADT","VAL_RN","VAL_ACOMP","VAL_ORTP","VAL_SANGUE","VAL_SADTSR",
                      "VAL_TRANSP","VAL_OBSANG","VAL_PED1AC","VAL_UTI","US_TOT"), names(base))
  M <- as.data.frame(lapply(base[cand], function(x) suppressWarnings(as.numeric(x))))
  out$corr <- sort(sapply(M, function(x) cor(x, base$VAL_TOT, use = "complete.obs")), decreasing = TRUE)
  cat("\nCorrelación con VAL_TOT:\n"); print(round(out$corr, 4))

  # 5a. ¿VAL_TOT es la suma exacta de componentes? (probar combinaciones)
  prueba_suma <- function(cols) { s <- rowSums(M[, cols, drop = FALSE], na.rm = TRUE)
    mean(abs(s - base$VAL_TOT) < 0.01) }
  combos <- list(SH_SP = c("VAL_SH","VAL_SP"),
                 todos_sin_UTI_ni_USD = setdiff(cand, c("VAL_UTI","US_TOT")))
  combos <- lapply(combos, intersect, cand)
  out$suma_exacta <- sapply(combos, prueba_suma)
  cat("\nProporción de filas donde la suma reproduce VAL_TOT (±0,01):\n"); print(out$suma_exacta)

  # 5b. US_TOT = VAL_TOT en dólares (misma información, otra unidad): ¿razón casi constante por mes?
  if ("US_TOT" %in% cand) {
    r <- base$VAL_TOT / M$US_TOT
    out$razon_us <- base |> mutate(r = r) |> filter(is.finite(r)) |>
      group_by(anio, mes) |> summarise(mediana = median(r), cv = sd(r) / mean(r), .groups = "drop")
    cat("\nRazón VAL_TOT/US_TOT por mes (cv ~ 0 => es el mismo costo en USD):\n"); print(head(out$razon_us, 6))
  }

  # 5c. Evidencia adicional (hacer después): modelo con y sin cada variable y su peso en SHAP.
  # Decisión (a justificar en el informe): proxies = VAL_* y US_TOT -> EXCLUIR.
  # A discutir aparte (no son proxy exacto): PROC_REA, MORTE, DIAS_PERM, UTI_* (posteriores al ingreso).
  out$proxies_excluir <- intersect(cand, names(base))
  
  saveRDS(out, file.path(CFG3$dir_datos, "calidad_proxies.rds"))
  saveRDS(base, file.path(CFG3$dir_datos, "base_limpia.rds"))
  invisible(out)
}
# --- 6. VALIDACIÓN DEL PIPELINE  ---------------------------------------
validar_pipeline <- function() {
  base <- readRDS(file.path(CFG3$dir_datos, "base_limpia.rds"))
  out  <- list()
  out$validacion <- list(
    n_filas_base       = nrow(base),
    n_hospitales_base  = length(unique(trimws(as.character(base$CNES)))),
    n_filas_final      = nrow(readRDS(file.path(CFG3$dir_datos, "base_modelo_final.rds"))),
    n_hospitales_final = length(unique(trimws(as.character(
      readRDS(file.path(CFG3$dir_datos, "base_modelo_final.rds"))$CNES)))),
    cnes_distintos_largos = table(nchar(trimws(as.character(base$CNES)))),
    filtros = base |> summarise(
      n_na_valtot      = sum(is.na(VAL_TOT)),
      n_valtot_cero    = sum(VAL_TOT <= 0, na.rm = TRUE),
      n_na_cnes        = sum(is.na(CNES)),
      n_na_edad        = sum(is.na(edad)),
      n_edad_fuera     = sum(edad < 0 | edad > 120, na.rm = TRUE),
      n_na_diag        = sum(is.na(DIAG_PRINC)),
      n_diag_corto     = sum(nchar(trimws(DIAG_PRINC)) < 3, na.rm = TRUE),
      n_na_diasperm    = sum(is.na(DIAS_PERM)),
      n_diasperm_fuera = sum(DIAS_PERM <= 0 | DIAS_PERM > 90, na.rm = TRUE)),
    cnes_features = if ("tiene_uti_cap" %in% names(base)) base |>
      summarise(
        cobertura_uti = mean(tiene_uti_cap > 0, na.rm = TRUE),
        n_con_uti     = sum(tiene_uti_cap > 0, na.rm = TRUE),
        n_sin_uti     = sum(tiene_uti_cap == 0, na.rm = TRUE),
        n_na_uti      = sum(is.na(tiene_uti_cap))) else NULL)
  
  cat("\n=== VALIDACIÓN DEL PIPELINE ===\n")
  cat(sprintf("Filas base: %d | Filas final: %d | Diferencia: %d\n",
              out$validacion$n_filas_base, out$validacion$n_filas_final,
              out$validacion$n_filas_base - out$validacion$n_filas_final))
  cat(sprintf("Hospitales base: %d | Hospitales final: %d | Diferencia: %d\n",
              out$validacion$n_hospitales_base, out$validacion$n_hospitales_final,
              out$validacion$n_hospitales_base - out$validacion$n_hospitales_final))
  print(out$validacion$filtros)
  if (!is.null(out$validacion$cnes_features)) print(out$validacion$cnes_features)
  invisible(out$validacion)
}