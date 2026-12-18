# =============================================================================
# 03_calidad_limpieza.R
# Calidad de datos y limpieza (sección 4.1 del enunciado):
#   1. Completitud: 27 UF x 24 meses.
#   2. Diagnóstico de las 114 columnas: vacías, constantes, identificadores...
#   3. Duplicados exactos y N_AIH repetidos.
#   4. Edad en años (IDADE + COD_IDADE), contrastada con NASC.
#   5. Coherencia DT_INTER, DT_SAIDA y DIAS_PERM.
#   6. Costos nulos y extremos de VAL_TOT.
#   7. Coherencia clínica (sexo y edad compatibles con N40).
#   8. Decodificación de categóricas.
# Salida: data/procesados/base_limpia.parquet + tablas y resúmenes en outputs/.
# =============================================================================

source("R/00_configuracion.R")
message("== 03 Calidad de datos y limpieza ==")

# ---- 1. Completitud de la descarga ---------------------------------------------
ruta_log <- file.path(DIR_DATOS, "log_descarga.csv")
stopifnot("Falta data/log_descarga.csv: corra primero R/01_descarga_sih.R" = file.exists(ruta_log))

log_desc <- readr::read_csv(ruta_log, col_types = "ciiiicc") |>
  group_by(uf, anio, mes) |>
  slice_tail(n = 1) |>
  ungroup()

completitud <- tidyr::expand_grid(uf = UFS, anio = ANIOS, mes = MESES) |>
  left_join(log_desc, by = c("uf", "anio", "mes")) |>
  mutate(estado = coalesce(estado, "no descargado"),
         completo = estado == "ok" & !is.na(n_total) & n_total > 0)
guardar_tab(completitud, "calidad_completitud_archivos")

p_compl <- completitud |>
  mutate(periodo = sprintf("%d-%02d", anio, mes)) |>
  ggplot(aes(periodo, fct_rev(factor(uf)), fill = n_enfermedad)) +
  geom_tile(color = "white") +
  geom_point(data = function(d) filter(d, !completo), shape = 4, size = 2) +
  scale_fill_viridis_c(option = "C", na.value = "grey85",
                       name = paste("Internaciones", CID_CODIGOS)) +
  labs(title = "Archivos descargados: 27 UF x 24 meses de competencia",
       subtitle = "Color = internaciones N40 en el archivo; X = archivo faltante o vacío",
       x = "Competencia (año-mes)", y = NULL) +
  tema_taller() +
  theme(axis.text.x = element_text(angle = 90, vjust = 0.5, size = 7),
        legend.position = "right")
guardar_fig(p_compl, "calidad_completitud", ancho = 11, alto = 7)

# ---- Lectura de las piezas N40 ---------------------------------------------------
archivos <- list.files(DIR_CRUDOS, pattern = "\\.parquet$", full.names = TRUE)
stopifnot("No hay archivos en data/crudos_n40" = length(archivos) > 0)
crudo <- map(archivos, arrow::read_parquet) |> bind_rows()
# Texto con bytes inválidos (latin1) rompe sub()/trimws(): se normaliza ya.
crudo <- crudo |> mutate(across(where(is.character), limpiar_utf8))

dicc <- readr::read_csv(file.path("insumos", "diccionario_sih_rd.csv"),
                        show_col_types = FALSE)

# Columnas del diccionario que no vinieron en los archivos (se crean vacías).
columnas_faltantes <- setdiff(dicc$variable, names(crudo))
for (v in columnas_faltantes) crudo[[v]] <- NA_character_
columnas_extra <- setdiff(names(crudo), c(dicc$variable, "ARQ_UF", "ARQ_ANIO", "ARQ_MES"))

cols_originales <- setdiff(names(crudo), c("ARQ_UF", "ARQ_ANIO", "ARQ_MES"))
n_crudo <- nrow(crudo)
message("Registros N40 descargados: ", n_crudo)

# ---- 2. Diagnóstico de columnas ----------------------------------------------------
diagnostico <- map(cols_originales, function(v) {
  x <- texto_vacio_a_na(crudo[[v]])
  xn <- x[!is.na(x)]
  num <- suppressWarnings(as.numeric(xn))
  es_num <- length(xn) > 0 && mean(!is.na(num)) > 0.99
  tab <- if (length(xn) > 0) sort(table(xn), decreasing = TRUE) else integer(0)
  tibble(variable = v,
         pct_faltante = 100 * mean(is.na(x)),
         n_distintos = length(tab),
         valor_modal = if (length(tab) > 0) names(tab)[1] else NA_character_,
         pct_modal = if (length(tab) > 0) 100 * as.numeric(tab[1]) / length(xn) else NA_real_,
         todo_cero = es_num && all(num == 0, na.rm = TRUE))
}) |>
  bind_rows() |>
  left_join(dicc |> select(variable, grupo, descripcion), by = "variable") |>
  mutate(
    clasificacion = case_when(
      variable == "VAL_TOT" ~ "Variable objetivo",
      variable == "DIAG_PRINC" ~ "Criterio de inclusión",
      variable %in% PROXIES_COSTO ~ "Proxy del costo (valor monetario)",
      variable %in% CANTIDADES_FACTURADAS ~ "Cantidad facturada",
      variable %in% IDENTIFICADORES ~ "Identificador o texto libre",
      variable %in% SOLO_PLANIF_GESTACION ~ "Solo aplica a esterilización o gestación",
      pct_faltante >= 99.9 ~ "Vacía",
      todo_cero ~ "Vacía (solo ceros)",
      variable %in% INSUMOS ~ "Insumo para construir variables",
      n_distintos <= 1 ~ "Constante",
      variable %in% ADMINISTRATIVAS ~ "Administrativa",
      variable %in% CAMPOS_ESPECIFICOS ~ "Campo específico o descontinuado",
      str_detect(coalesce(descripcion, ""), "descontinuad") ~ "Campo específico o descontinuado",
      pct_modal >= 99.5 ~ "Casi constante (moda >= 99,5 %)",
      TRUE ~ "Predictor directo"),
    decision = case_when(
      clasificacion == "Variable objetivo" ~ "Objetivo",
      clasificacion == "Predictor directo" ~ "Conservar",
      clasificacion == "Insumo para construir variables" ~ "Transformar",
      clasificacion == "Criterio de inclusión" ~ "Usar para filtrar",
      TRUE ~ "Excluir")
  ) |>
  arrange(match(variable, dicc$variable))
guardar_tab(diagnostico, "calidad_diagnostico_columnas")

# ---- 3. Duplicados -----------------------------------------------------------------
es_dup_exacto <- duplicated(crudo[, cols_originales])
n_dup_exactos <- sum(es_dup_exacto)
datos <- crudo[!es_dup_exacto, ]
n_sin_dup <- nrow(datos)

# Tipos de las columnas que se usan en la limpieza.
datos <- datos |>
  mutate(
    N_AIH = texto_vacio_a_na(N_AIH),
    val_tot = como_num(VAL_TOT),
    fecha_inter = como_fecha(DT_INTER),
    fecha_salida = como_fecha(DT_SAIDA),
    fecha_nac = como_fecha(NASC),
    dias_perm = como_num(DIAS_PERM),
    dias_uci = coalesce(como_num(UTI_MES_TO), 0),
    dias_ui = coalesce(como_num(UTI_INT_TO), 0),
    ident = como_entero(IDENT),
    anio_cmpt = como_entero(ANO_CMPT),
    mes_cmpt = como_entero(MES_CMPT),
    orden_cmpt = anio_cmpt * 100L + mes_cmpt,
    morte = coalesce(como_entero(MORTE), 0L),
    cobranca = como_entero(COBRANCA)
  ) |>
  group_by(N_AIH) |>
  mutate(n_reg_aih = n()) |>
  ungroup() |>
  mutate(n_reg_aih = if_else(is.na(N_AIH), 1L, n_reg_aih))

# ¿Qué son los N_AIH repetidos? Si todos los registros tienen las mismas fechas,
# procedimiento y valor, es un reenvío administrativo del mismo cobro (se deja uno).
# Si difieren, son tramos de una misma internación (continuación o larga
# permanencia): se consolidan en una sola fila sumando el valor.
resumen_rep <- datos |>
  filter(n_reg_aih > 1) |>
  group_by(N_AIH) |>
  summarise(n_registros = n(),
            misma_fecha_inter = n_distinct(fecha_inter) == 1,
            misma_fecha_salida = n_distinct(fecha_salida) == 1,
            mismo_valor = n_distinct(val_tot) == 1,
            mismo_proc = n_distinct(PROC_REA) == 1,
            n_competencias = n_distinct(orden_cmpt),
            tipos_aih = paste(sort(unique(decodificar_ident(ident))), collapse = " + "),
            .groups = "drop") |>
  mutate(tipo = if_else(misma_fecha_inter & misma_fecha_salida & mismo_valor & mismo_proc,
                        "Reenvío idéntico", "Tramos de una internación"))

tabla_rep <- resumen_rep |>
  count(tipo, tipos_aih, n_registros, name = "n_aih") |>
  arrange(desc(n_aih))
guardar_tab(tabla_rep, "calidad_aih_repetidas")

aih_reenvio <- resumen_rep$N_AIH[resumen_rep$tipo == "Reenvío idéntico"]
aih_tramos  <- resumen_rep$N_AIH[resumen_rep$tipo == "Tramos de una internación"]

reenvios <- datos |>
  filter(N_AIH %in% aih_reenvio) |>
  group_by(N_AIH) |>
  slice_max(orden_cmpt, n = 1, with_ties = FALSE) |>
  ungroup() |>
  mutate(consolidada = FALSE)

tramos <- datos |> filter(N_AIH %in% aih_tramos)
tramos_agr <- tramos |>
  group_by(N_AIH) |>
  summarise(val_tot_cons = sum(val_tot, na.rm = TRUE),
            dias_uci_cons = sum(dias_uci, na.rm = TRUE),
            dias_ui_cons = sum(dias_ui, na.rm = TRUE),
            fecha_inter_cons = if (all(is.na(fecha_inter))) as.Date(NA) else min(fecha_inter, na.rm = TRUE),
            fecha_salida_cons = if (all(is.na(fecha_salida))) as.Date(NA) else max(fecha_salida, na.rm = TRUE),
            dias_perm_cons = sum(dias_perm, na.rm = TRUE),
            morte_cons = max(morte, na.rm = TRUE),
            cobranca_cons = dplyr::last(cobranca, order_by = orden_cmpt),
            .groups = "drop")

tramos_base <- tramos |>
  arrange(N_AIH, ident != 1L, orden_cmpt) |>
  group_by(N_AIH) |>
  slice(1) |>
  ungroup() |>
  left_join(tramos_agr, by = "N_AIH") |>
  mutate(val_tot = val_tot_cons, dias_uci = dias_uci_cons, dias_ui = dias_ui_cons,
         fecha_inter = fecha_inter_cons, fecha_salida = fecha_salida_cons,
         dias_perm = dias_perm_cons, morte = morte_cons, cobranca = cobranca_cons,
         consolidada = TRUE) |>
  select(-ends_with("_cons"))

datos <- bind_rows(datos |> filter(n_reg_aih == 1) |> mutate(consolidada = FALSE),
                   reenvios, tramos_base)
n_una_fila <- nrow(datos)
stopifnot(!anyDuplicated(datos$N_AIH[!is.na(datos$N_AIH)]))

# ---- 4. Edad en años -----------------------------------------------------------------
# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = más de 100 años (IDADE guarda
# los años por encima de 100). Se contrasta con la edad calculada con NASC.
datos <- datos |>
  mutate(
    idade = como_num(IDADE),
    cod_idade = como_entero(COD_IDADE),
    edad_anios = case_when(
      cod_idade == 4L ~ idade,
      cod_idade == 5L & idade >= 100 ~ idade,
      cod_idade == 5L ~ 100 + idade,
      cod_idade == 3L ~ idade / 12,
      cod_idade == 2L ~ idade / 365.25,
      cod_idade == 1L ~ idade / 8766,
      TRUE ~ NA_real_),
    edad_fechas = as.numeric(fecha_inter - fecha_nac) / 365.25,
    edad_concuerda = abs(edad_anios - floor(edad_fechas)) <= 1,
    # Si falta la edad declarada pero las fechas son válidas, se usa la calculada.
    edad_anios = if_else(is.na(edad_anios) & !is.na(edad_fechas) &
                           edad_fechas >= 0 & edad_fechas < 120,
                         floor(edad_fechas), edad_anios)
  )

tabla_cod_idade <- datos |>
  count(COD_IDADE) |>
  mutate(unidad = case_when(como_entero(COD_IDADE) == 2L ~ "Días",
                            como_entero(COD_IDADE) == 3L ~ "Meses",
                            como_entero(COD_IDADE) == 4L ~ "Años",
                            como_entero(COD_IDADE) == 5L ~ "Más de 100 años",
                            TRUE ~ "Otro o faltante"),
         pct = 100 * n / sum(n))
guardar_tab(tabla_cod_idade, "calidad_cod_idade")
pct_edad_concuerda <- 100 * mean(datos$edad_concuerda, na.rm = TRUE)

# ---- 5. Coherencia de fechas y estancia -------------------------------------------------
siguiente_mes <- function(anio, mes) {
  as.Date(ifelse(mes == 12L, sprintf("%04d-01-01", anio + 1L),
                 sprintf("%04d-%02d-01", anio, mes + 1L)), format = "%Y-%m-%d")
}

datos <- datos |>
  mutate(
    dias_fechas = as.numeric(fecha_salida - fecha_inter),
    coherencia_fechas = case_when(
      is.na(fecha_inter) | is.na(fecha_salida) ~ "Fecha faltante o inválida",
      dias_fechas < 0 ~ "Salida anterior al ingreso",
      is.na(dias_perm) ~ "DIAS_PERM faltante",
      dias_fechas == dias_perm ~ "Coinciden",
      abs(dias_fechas - dias_perm) == 1 ~ "Difieren en 1 día",
      TRUE ~ "Difieren en más de 1 día"),
    salida_despues_cmpt = !is.na(fecha_salida) & !is.na(anio_cmpt) &
      fecha_salida >= siguiente_mes(anio_cmpt, mes_cmpt),
    # Estancia: diferencia de fechas cuando es válida; si no, DIAS_PERM.
    estancia_dias = if_else(!is.na(dias_fechas) & dias_fechas >= 0, dias_fechas, dias_perm)
  )

tabla_fechas <- datos |>
  count(coherencia_fechas) |>
  mutate(pct = 100 * n / sum(n)) |>
  arrange(desc(n))
guardar_tab(tabla_fechas, "calidad_coherencia_fechas")

n_salida_despues_cmpt <- sum(datos$salida_despues_cmpt)
n_ingreso_antiguo <- sum(datos$fecha_inter < as.Date("2023-01-01"), na.rm = TRUE)
rango_ingreso <- range(datos$fecha_inter, na.rm = TRUE)

# ---- 6. Costos nulos y extremos ----------------------------------------------------------
datos <- datos |> mutate(costo_valido = !is.na(val_tot) & val_tot > 0)
n_costo_na <- sum(is.na(datos$val_tot))
n_costo_cero <- sum(datos$val_tot <= 0, na.rm = TRUE)

lv <- log(datos$val_tot[datos$costo_valido])
q_log <- quantile(lv, c(0.25, 0.75))
iqr_log <- diff(q_log)
lim_inf <- unname(exp(q_log[1] - 3 * iqr_log))
lim_sup <- unname(exp(q_log[2] + 3 * iqr_log))

datos <- datos |>
  mutate(costo_extremo = costo_valido & (val_tot > lim_sup | val_tot < lim_inf),
         tipo_extremo = case_when(!costo_valido ~ NA_character_,
                                  val_tot > lim_sup ~ "Extremo alto",
                                  val_tot < lim_inf ~ "Extremo bajo",
                                  TRUE ~ "No extremo"))

tabla_extremos <- datos |>
  filter(costo_valido) |>
  group_by(tipo_extremo) |>
  summarise(n = n(),
            pct_internaciones = NA_real_,
            costo_total = sum(val_tot),
            mediana_costo = median(val_tot),
            mediana_estancia = median(estancia_dias, na.rm = TRUE),
            pct_uso_uci = 100 * mean(dias_uci > 0),
            pct_obito = 100 * mean(morte == 1L),
            .groups = "drop") |>
  mutate(pct_internaciones = 100 * n / sum(n),
         pct_costo_total = 100 * costo_total / sum(costo_total))
guardar_tab(tabla_extremos, "calidad_extremos")

# ---- 7. Coherencia clínica ---------------------------------------------------------------
datos <- datos |> mutate(sexo = decodificar_sexo(SEXO))
tabla_sexo <- datos |> count(SEXO, sexo)
guardar_tab(tabla_sexo, "calidad_sexo")

# ---- Embudo de limpieza ----------------------------------------------------------------
paso1 <- datos |> filter(!is.na(estancia_dias), coherencia_fechas != "Salida anterior al ingreso")
paso2 <- paso1 |> filter(costo_valido)
paso3 <- paso2 |> filter(sexo != "Femenino")
paso4 <- paso3 |> filter(!is.na(edad_anios), edad_anios >= 18)

embudo <- tibble(
  paso = c("Registros N40 descargados",
           "Sin duplicados exactos",
           "Una fila por internación (N_AIH)",
           "Fechas válidas (salida >= ingreso)",
           "Costo válido (VAL_TOT > 0)",
           "Sexo compatible con N40 (excluye femenino)",
           "Edad válida (>= 18 años)"),
  registros = c(n_crudo, n_sin_dup, n_una_fila, nrow(paso1), nrow(paso2),
                nrow(paso3), nrow(paso4))
) |>
  mutate(excluidos = lag(registros, default = first(registros)) - registros,
         pct_del_inicial = 100 * registros / first(registros))
guardar_tab(embudo, "calidad_embudo")

limpia <- paso4
rm(paso1, paso2, paso3)

# ---- 8. Decodificación --------------------------------------------------------------------
limpia <- limpia |>
  mutate(
    raza_cor = decodificar_raza(RACA_COR),
    car_int = decodificar_car_int(CAR_INT),
    espec = decodificar_espec(ESPEC),
    cobranca_grupo = decodificar_cobranca(cobranca),
    complex = decodificar_complex(COMPLEX),
    financ = decodificar_financ(FINANC),
    nat_jur_grupo = decodificar_nat_jur(NAT_JUR),
    tipo_aih = decodificar_ident(ident),
    marca_uti_cod = como_entero(coalesce(texto_vacio_a_na(MARCA_UTI), texto_vacio_a_na(MARCA_UCI))),
    marca_uti = case_when(is.na(marca_uti_cod) ~ "Sin información",
                          marca_uti_cod == 0L ~ "No usó UCI",
                          TRUE ~ paste0("Código ", sprintf("%02d", marca_uti_cod))),
    gestao = codigo_como_categoria(GESTAO),
    regct = codigo_como_categoria(REGCT),
    faec_tp = codigo_como_categoria(FAEC_TP),
    infehosp = codigo_como_categoria(INFEHOSP),
    obito = if_else(morte == 1L, "Óbito", "Vivo al egreso")
  )

decodificacion <- bind_rows(
  limpia |> count(codigo = RACA_COR, etiqueta = raza_cor) |> mutate(variable = "RACA_COR"),
  limpia |> count(codigo = CAR_INT, etiqueta = car_int) |> mutate(variable = "CAR_INT"),
  limpia |> count(codigo = ESPEC, etiqueta = espec) |> mutate(variable = "ESPEC"),
  limpia |> count(codigo = COBRANCA, etiqueta = cobranca_grupo) |> mutate(variable = "COBRANCA"),
  limpia |> count(codigo = COMPLEX, etiqueta = complex) |> mutate(variable = "COMPLEX"),
  limpia |> count(codigo = FINANC, etiqueta = financ) |> mutate(variable = "FINANC"),
  limpia |> count(codigo = NAT_JUR, etiqueta = nat_jur_grupo) |> mutate(variable = "NAT_JUR"),
  limpia |> count(codigo = IDENT, etiqueta = tipo_aih) |> mutate(variable = "IDENT"),
  limpia |> count(codigo = MORTE, etiqueta = obito) |> mutate(variable = "MORTE")
) |>
  select(variable, codigo, etiqueta, n) |>
  arrange(variable, desc(n))
guardar_tab(decodificacion, "calidad_decodificacion")

# ---- Guardar --------------------------------------------------------------------------------
arrow::write_parquet(limpia, file.path(DIR_PROCESADOS, "base_limpia.parquet"))

guardar_resumen(list(
  n_archivos_ok = sum(completitud$completo),
  n_archivos_plan = nrow(completitud),
  archivos_faltantes = completitud |> filter(!completo) |> select(uf, anio, mes, estado),
  n_registros_sih_total = sum(completitud$n_total, na.rm = TRUE),
  n_crudo = n_crudo,
  columnas_faltantes = columnas_faltantes,
  columnas_extra = columnas_extra,
  n_columnas = length(cols_originales),
  clasificacion = diagnostico |> count(clasificacion, decision),
  n_dup_exactos = n_dup_exactos,
  n_aih_repetidas = nrow(resumen_rep),
  n_aih_reenvio = length(aih_reenvio),
  n_aih_tramos = length(aih_tramos),
  pct_edad_concuerda = pct_edad_concuerda,
  n_salida_despues_cmpt = n_salida_despues_cmpt,
  n_ingreso_antiguo = n_ingreso_antiguo,
  rango_ingreso = rango_ingreso,
  n_costo_na = n_costo_na,
  n_costo_cero = n_costo_cero,
  lim_inf = lim_inf,
  lim_sup = lim_sup,
  n_extremos_altos = sum(limpia$tipo_extremo == "Extremo alto", na.rm = TRUE),
  n_extremos_bajos = sum(limpia$tipo_extremo == "Extremo bajo", na.rm = TRUE),
  n_femenino = embudo$excluidos[embudo$paso == "Sexo compatible con N40 (excluye femenino)"],
  n_menores = embudo$excluidos[embudo$paso == "Edad válida (>= 18 años)"],
  embudo = embudo,
  n_final = nrow(limpia)
), "calidad")

message("Base limpia: ", nrow(limpia), " internaciones.")
