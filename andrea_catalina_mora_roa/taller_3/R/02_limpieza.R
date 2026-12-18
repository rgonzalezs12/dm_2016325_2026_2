# =============================================================================
# Taller 3 - Minería de Datos (2016325)
# 02_limpieza.R: calidad de datos, limpieza y construcción de variables
#
# Entrada:  datos/sih_h33_2024_2025.parquet  (generado por 01_descarga.R)
#           datos/control_descarga.csv
#           datos/cnes_camas.parquet          (opcional, 01c_descarga_cnes.R)
#           diccionario_sih_rd.csv
# Salidas:  datos/base_limpia.parquet          (una fila por internación)
#           salidas/*.csv, salidas/flujo_limpieza.csv
#
# Cada decisión está comentada con su justificación. Las tablas de salidas/
# son las que se muestran en taller_3.qmd.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr)
  library(tidyr)
  library(readr)
})

dir.create("salidas", showWarnings = FALSE)

# Registro del número de filas en cada paso (diagrama de flujo de la limpieza)
flujo <- tibble(paso = character(), filas = integer())
registrar <- function(paso, df) {
  flujo <<- bind_rows(flujo, tibble(paso = paso, filas = nrow(df)))
  message(sprintf("%-70s %9s filas", paso, format(nrow(df), big.mark = ".", decimal.mark = ",")))
}

vacio <- function(x) is.na(x) | trimws(x) == ""

# -----------------------------------------------------------------------------
# 1. Completitud de la descarga: 27 UF x 24 meses
# -----------------------------------------------------------------------------
control <- read_csv("datos/control_descarga.csv", show_col_types = FALSE) |>
  arrange(uf, anio, mes, fecha) |>
  group_by(uf, anio, mes) |>
  slice_tail(n = 1) |>                  # si un archivo falló y luego bajó, vale el último intento
  ungroup()

completitud <- control |>
  group_by(uf) |>
  summarise(meses_ok = sum(estado == "ok"),
            internaciones_total = sum(filas_total, na.rm = TRUE),
            internaciones_h33  = sum(filas_h33, na.rm = TRUE),
            .groups = "drop")
write_csv(completitud, "salidas/completitud_descarga.csv")

control |>
  group_by(anio, mes) |>
  summarise(uf_ok = sum(estado == "ok"),
            internaciones_total = sum(filas_total, na.rm = TRUE),
            internaciones_h33 = sum(filas_h33, na.rm = TRUE), .groups = "drop") |>
  write_csv("salidas/completitud_por_mes.csv")

message("UF con 24 meses completos: ", sum(completitud$meses_ok == 24), " de 27")
message("Internaciones totales en Brasil (todas las causas): ",
        format(sum(completitud$internaciones_total), big.mark = ".", decimal.mark = ","))

# -----------------------------------------------------------------------------
# 2. Lectura y perfil de columnas (vacías, constantes, identificadores)
# -----------------------------------------------------------------------------
crudo <- read_parquet("datos/sih_h33_2024_2025.parquet")

# Los .dbc del DATASUS vienen en latin1: algunos textos con acentos (p. ej.,
# las justificaciones AUD_JUST/SIS_JUST) llegan como UTF-8 inválido. Se
# convierten a UTF-8 para poder procesarlos.
a_utf8 <- function(x) {
  malo <- !is.na(x) & !validUTF8(x)
  x[malo] <- iconv(x[malo], from = "latin1", to = "UTF-8", sub = "?")
  x
}
crudo <- crudo |> mutate(across(where(is.character), a_utf8))
registrar("Registros H33 descargados (27 UF, 24 meses)", crudo)

diccionario <- read_csv("diccionario_sih_rd.csv", show_col_types = FALSE)

# Columnas que agregó 01_descarga.R para trazabilidad (no son del SIH)
cols_control <- c("UF_ARCHIVO", "ANIO_ARCHIVO", "MES_ARCHIVO")

# Valores que en la práctica significan "sin dato" en estos campos
es_vacio_o_cero <- function(x) vacio(x) | trimws(x) %in% c("0", "00", "000", "0000", "0.00")

identificadores <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
                     "SEQUENCIA", "REMESSA", "NUM_PROC", "INSC_PN", "SEQ_AIH5",
                     "AUD_JUST", "SIS_JUST", "CEP", "NASC", "GESTOR_DT")

perfil <- tibble(variable = setdiff(names(crudo), cols_control)) |>
  rowwise() |>
  mutate(
    pct_vacio        = mean(vacio(crudo[[variable]])) * 100,
    pct_vacio_o_cero = mean(es_vacio_o_cero(crudo[[variable]])) * 100,
    n_distintos      = n_distinct(crudo[[variable]][!vacio(crudo[[variable]])]),
    ejemplo          = paste(head(unique(crudo[[variable]][!vacio(crudo[[variable]])]), 3),
                             collapse = " | ")
  ) |>
  ungroup() |>
  left_join(diccionario |> select(variable, grupo, descripcion), by = "variable") |>
  mutate(
    descontinuada = grepl("descontinuad", descripcion, ignore.case = TRUE),
    clasificacion = case_when(
      pct_vacio == 100                     ~ "Vacía",
      n_distintos <= 1                     ~ "Constante",
      variable %in% identificadores        ~ "Identificador / dato personal",
      pct_vacio_o_cero == 100              ~ "Solo ceros",
      descontinuada                        ~ "Descontinuada con datos",
      pct_vacio_o_cero >= 95               ~ "Casi vacía (>= 95 %)",
      TRUE                                 ~ "Útil"
    )
  )
write_csv(perfil, "salidas/perfil_columnas.csv")

cols_no_diccionario <- setdiff(perfil$variable, diccionario$variable)
cols_no_en_datos    <- setdiff(diccionario$variable, names(crudo))
write_csv(tibble(variable = c(cols_no_diccionario, cols_no_en_datos),
                 situacion = c(rep("En los datos, no en el diccionario", length(cols_no_diccionario)),
                               rep("En el diccionario, no en los datos", length(cols_no_en_datos)))),
          "salidas/columnas_diccionario_vs_datos.csv")

message("Clasificación de columnas:")
print(count(perfil, clasificacion))

# -----------------------------------------------------------------------------
# 3. Tipos: numéricos y fechas
# -----------------------------------------------------------------------------
num <- function(x) suppressWarnings(as.numeric(trimws(x)))
fecha <- function(x) as.Date(trimws(x), format = "%Y%m%d")

cols_valor <- grep("^VAL_|^US_TOT$", names(crudo), value = TRUE)
cols_numericas <- intersect(
  c(cols_valor, "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO", "UTI_INT_TO",
    "IDADE", "COD_IDADE", "ANO_CMPT", "MES_CMPT", "MORTE", "NUM_FILHOS", "IDENT"),
  names(crudo))

base <- crudo |>
  mutate(across(all_of(cols_numericas), num),
         DT_INTER_D = fecha(DT_INTER),
         DT_SAIDA_D = fecha(DT_SAIDA),
         across(where(is.character), trimws))

# -----------------------------------------------------------------------------
# 4. Registros repetidos (N_AIH)
# -----------------------------------------------------------------------------
# 4a. Filas idénticas en todas las columnas del SIH: se eliminan.
cols_sih <- setdiff(names(base), cols_control)
n_antes <- nrow(base)
base <- base |> distinct(across(all_of(cols_sih)), .keep_all = TRUE)
registrar("Sin filas exactamente duplicadas", base)

# 4b. Una misma AIH en varios registros (continuación, larga permanencia o
#     reapresentación en otra competencia). La pregunta del taller es el costo
#     FINAL de la internación, así que se consolidan en una fila por N_AIH:
#     se suman los valores y los días, y se conservan las características del
#     registro principal (IDENT = 1) o, si no existe, del primero en el tiempo.
dup_tabla <- base |>
  count(N_AIH, name = "registros") |>
  count(registros, name = "n_aih")
write_csv(dup_tabla, "salidas/duplicados_n_aih.csv")

base |>
  group_by(N_AIH) |> filter(n() > 1) |> ungroup() |>
  count(IDENT, name = "registros") |>
  write_csv("salidas/duplicados_por_ident.csv")

cols_suma <- intersect(c(cols_valor, "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM",
                         "UTI_MES_TO", "UTI_INT_TO"), names(base))

unicos <- base |> group_by(N_AIH) |> filter(n() == 1) |> ungroup()
repetidos <- base |> group_by(N_AIH) |> filter(n() > 1) |> ungroup()

if (nrow(repetidos) > 0) {
  sumas <- repetidos |>
    group_by(N_AIH) |>
    summarise(across(all_of(cols_suma), ~ sum(.x, na.rm = TRUE)),
              DT_INTER_D = suppressWarnings(min(DT_INTER_D, na.rm = TRUE)),
              DT_SAIDA_D = suppressWarnings(max(DT_SAIDA_D, na.rm = TRUE)),
              MORTE = as.numeric(any(MORTE == 1, na.rm = TRUE)),
              REGISTROS_AIH = n(), .groups = "drop")
  principal <- repetidos |>
    arrange(N_AIH, IDENT != 1, ANO_CMPT, MES_CMPT) |>
    group_by(N_AIH) |> slice(1) |> ungroup() |>
    select(-all_of(cols_suma), -DT_INTER_D, -DT_SAIDA_D, -MORTE)
  consolidados <- principal |> left_join(sumas, by = "N_AIH")
} else {
  consolidados <- NULL
}
base <- bind_rows(unicos |> mutate(REGISTROS_AIH = 1L), consolidados)
registrar("Una fila por internación (N_AIH consolidado)", base)

# -----------------------------------------------------------------------------
# 5. Costo: nulos, ceros y extremos de VAL_TOT
# -----------------------------------------------------------------------------
resumen_costo <- function(x) tibble(
  n = length(x), n_na = sum(is.na(x)), n_cero = sum(x == 0, na.rm = TRUE),
  minimo = min(x, na.rm = TRUE), p01 = quantile(x, .01, na.rm = TRUE),
  p25 = quantile(x, .25, na.rm = TRUE), mediana = median(x, na.rm = TRUE),
  media = mean(x, na.rm = TRUE), p75 = quantile(x, .75, na.rm = TRUE),
  p99 = quantile(x, .99, na.rm = TRUE), maximo = max(x, na.rm = TRUE),
  desv_est = sd(x, na.rm = TRUE),
  coef_var = sd(x, na.rm = TRUE) / mean(x, na.rm = TRUE),
  asimetria = mean((x - mean(x, na.rm = TRUE))^3, na.rm = TRUE) / sd(x, na.rm = TRUE)^3
)
write_csv(resumen_costo(base$VAL_TOT), "salidas/costo_antes_limpieza.csv")

# Decisión: se excluyen las internaciones con VAL_TOT nulo o <= 0. No hay un
# costo que predecir y suelen ser registros administrativos (AIH sin pago).
base <- base |> filter(!is.na(VAL_TOT), VAL_TOT > 0)
registrar("Con VAL_TOT > 0", base)

# Extremos: se identifican con la regla de Tukey sobre log(VAL_TOT) (la
# distribución es muy asimétrica) y se CONSERVAN: son internaciones reales y
# costosas, justo las que más interesan a quien presupuesta. Se marcan para el
# análisis descriptivo y para revisar el error del modelo en ellas.
# Si muchas internaciones tienen exactamente la misma tarifa, el RIC es casi
# cero y Tukey marcaría como "extremo" una fracción enorme de la base. En ese
# caso se usan los percentiles 1 y 99.
lq <- quantile(log(base$VAL_TOT), c(.25, .75))
lim_sup <- exp(lq[2] + 3 * diff(lq))
lim_inf <- exp(lq[1] - 3 * diff(lq))
regla <- "la regla de Tukey sobre el logaritmo del costo (fuera de Q1 − 3·RIC o Q3 + 3·RIC)"
if (mean(base$VAL_TOT > lim_sup | base$VAL_TOT < lim_inf) > 0.10) {
  lim_inf <- unname(quantile(base$VAL_TOT, .01))
  lim_sup <- unname(quantile(base$VAL_TOT, .99))
  regla <- paste("los percentiles 1 y 99 del costo (la regla de Tukey no sirve aquí: buena parte",
                 "de las internaciones tiene exactamente la misma tarifa, el RIC es casi cero y",
                 "Tukey marcaría como extremo a más del 10 % de la base)")
}
base <- base |> mutate(COSTO_EXTREMO = VAL_TOT > lim_sup | VAL_TOT < lim_inf)
write_csv(tibble(regla = regla, limite_inferior = lim_inf, limite_superior = lim_sup,
                 n_extremos = sum(base$COSTO_EXTREMO),
                 pct_extremos = mean(base$COSTO_EXTREMO) * 100),
          "salidas/costo_extremos.csv")
base |> arrange(desc(VAL_TOT)) |> head(15) |>
  select(N_AIH, UF_ARCHIVO, CNES, PROC_REA, DIAS_PERM, UTI_MES_TO, VAL_TOT) |>
  write_csv("salidas/costo_top15.csv")

# -----------------------------------------------------------------------------
# 6. Edad en años (IDADE + COD_IDADE)
# -----------------------------------------------------------------------------
# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = años por encima de 100
base <- base |>
  mutate(
    EDAD = case_when(
      COD_IDADE == 2 ~ IDADE / 365.25,
      COD_IDADE == 3 ~ IDADE / 12,
      COD_IDADE == 4 ~ IDADE,
      COD_IDADE == 5 ~ 100 + IDADE,
      TRUE           ~ NA_real_
    ),
    EDAD = if_else(EDAD < 0 | EDAD > 120, NA_real_, EDAD),
    GRUPO_EDAD = cut(EDAD, c(-Inf, 18, 40, 60, 70, 80, Inf), right = FALSE,
                     labels = c("<18", "18-39", "40-59", "60-69", "70-79", "80+"))
  )
count(base, COD_IDADE) |> write_csv("salidas/cod_idade.csv")

# -----------------------------------------------------------------------------
# 7. Coherencia de fechas: DT_INTER, DT_SAIDA y DIAS_PERM
# -----------------------------------------------------------------------------
base <- base |>
  mutate(DIAS_CALC = as.numeric(DT_SAIDA_D - DT_INTER_D),
         FECHAS_COHERENTES = !is.na(DIAS_CALC) & DIAS_CALC == DIAS_PERM)

tibble(
  sin_fecha_internacion = sum(is.na(base$DT_INTER_D)),
  sin_fecha_salida      = sum(is.na(base$DT_SAIDA_D)),
  salida_antes_ingreso  = sum(base$DIAS_CALC < 0, na.rm = TRUE),
  dias_perm_coincide    = sum(base$FECHAS_COHERENTES),
  pct_coincide          = mean(base$FECHAS_COHERENTES) * 100,
  diferencia_mediana    = median(abs(base$DIAS_CALC - base$DIAS_PERM), na.rm = TRUE),
  ingreso_antes_2023    = sum(base$DT_INTER_D < as.Date("2023-01-01"), na.rm = TRUE)
) |> write_csv("salidas/coherencia_fechas.csv")

# Decisión: se eliminan las internaciones con fechas faltantes o con salida
# anterior al ingreso (error de registro). Cuando DIAS_PERM no coincide con la
# diferencia de fechas, se usa la diferencia de fechas, que es verificable.
base <- base |> filter(!is.na(DIAS_CALC), DIAS_CALC >= 0)
registrar("Con fechas válidas (salida >= ingreso)", base)
base <- base |> mutate(DIAS_PERM_ORIGINAL = DIAS_PERM, DIAS_PERM = DIAS_CALC)

# -----------------------------------------------------------------------------
# 8. Decodificación de variables categóricas (documentación SIH/DATASUS)
# -----------------------------------------------------------------------------
uf_codigos <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
                "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
                "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
                "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
                "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
                "52" = "GO", "53" = "DF")
region_codigos <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste",
                    "4" = "Sul", "5" = "Centro-Oeste")

etiqueta <- function(x, mapa, otro = "Otro") {
  y <- unname(mapa[as.character(x)])
  if_else(is.na(y), if_else(vacio(x) | x == "NA", "Sin dato", otro), y)
}

sub_h33 <- c("H330" = "H33.0 Desprendimiento con ruptura",
             "H331" = "H33.1 Retinosquisis y quistes",
             "H332" = "H33.2 Desprendimiento seroso",
             "H333" = "H33.3 Desgarro sin desprendimiento",
             "H334" = "H33.4 Desprendimiento por tracción",
             "H335" = "H33.5 Otros desprendimientos")

base <- base |>
  mutate(
    SEXO_D = etiqueta(SEXO, c("1" = "Masculino", "2" = "Femenino", "3" = "Femenino",
                              "0" = "Ignorado", "9" = "Ignorado")),
    RAZA_D = etiqueta(sprintf("%02d", suppressWarnings(as.integer(RACA_COR))),
                      c("01" = "Blanca", "02" = "Negra", "03" = "Parda",
                        "04" = "Amarilla", "05" = "Indígena", "99" = "Sin información"),
                      otro = "Sin información"),
    CAR_INT_D = etiqueta(sprintf("%02d", suppressWarnings(as.integer(CAR_INT))),
                         c("01" = "Electiva", "02" = "Urgencia",
                           "03" = "Accidente de trabajo", "04" = "Accidente de trayecto",
                           "05" = "Otro accidente de tránsito", "06" = "Otras lesiones")),
    ESPEC_D = etiqueta(sprintf("%02d", suppressWarnings(as.integer(ESPEC))),
                       c("01" = "Quirúrgica", "02" = "Obstétrica", "03" = "Clínica",
                         "04" = "Crónica", "05" = "Psiquiátrica", "06" = "Tisiología",
                         "07" = "Pediátrica", "08" = "Rehabilitación",
                         "09" = "Hospital día quirúrgico")),
    COMPLEX_D = etiqueta(sprintf("%02d", suppressWarnings(as.integer(COMPLEX))),
                         c("01" = "Atención básica", "02" = "Media complejidad",
                           "03" = "Alta complejidad")),
    FINANC_D = etiqueta(sprintf("%02d", suppressWarnings(as.integer(FINANC))),
                        c("01" = "Atención básica (PAB)", "04" = "FAEC",
                          "05" = "Incentivo MAC", "06" = "Media y alta complejidad (MAC)")),
    # Naturaleza jurídica (tabla CONCLA/IBGE): el primer dígito da el grupo
    NAT_JUR_D = etiqueta(substr(NAT_JUR, 1, 1),
                         c("1" = "Administración pública", "2" = "Entidad empresarial",
                           "3" = "Entidad sin fines de lucro", "4" = "Persona física",
                           "5" = "Organización internacional")),
    # Motivo de salida (COBRANCA): el primer dígito da el grupo
    SALIDA_D = etiqueta(substr(sprintf("%02d", suppressWarnings(as.integer(COBRANCA))), 1, 1),
                        c("1" = "Alta", "2" = "Permanencia", "3" = "Transferencia",
                          "4" = "Óbito", "5" = "Encierre administrativo",
                          "6" = "Alta (obstetricia)", "7" = "Alta (obstetricia)",
                          "9" = "Otros")),
    GESTAO_D = if_else(vacio(GESTAO), "Sin dato", paste("Código", GESTAO)),
    MORTE = if_else(is.na(MORTE), 0, MORTE),
    SUBTIPO_H33 = etiqueta(substr(DIAG_PRINC, 1, 4), sub_h33, otro = "H33 sin subcategoría")
  )

# -----------------------------------------------------------------------------
# 9. Construcción de variables
# -----------------------------------------------------------------------------
cols_diagsec <- intersect(paste0("DIAGSEC", 1:9), names(base))
es_diag <- function(x) !vacio(x) & !trimws(x) %in% c("0", "0000")

capitulo_cid <- function(cod) {
  l <- substr(cod, 1, 1); n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  case_when(
    l %in% c("A", "B")             ~ "I Infecciosas",
    l == "C" | (l == "D" & n <= 48) ~ "II Neoplasias",
    l == "D"                        ~ "III Sangre",
    l == "E"                        ~ "IV Endocrinas y metabólicas",
    l == "F"                        ~ "V Mentales",
    l == "G"                        ~ "VI Nervioso",
    l == "H" & n <= 59              ~ "VII Ojo",
    l == "H"                        ~ "VIII Oído",
    l == "I"                        ~ "IX Circulatorio",
    l == "J"                        ~ "X Respiratorio",
    l == "K"                        ~ "XI Digestivo",
    l == "L"                        ~ "XII Piel",
    l == "M"                        ~ "XIII Osteomuscular",
    l == "N"                        ~ "XIV Genitourinario",
    l == "O"                        ~ "XV Embarazo",
    l == "P"                        ~ "XVI Perinatal",
    l == "Q"                        ~ "XVII Malformaciones",
    l == "R"                        ~ "XVIII Síntomas",
    l %in% c("S", "T")              ~ "XIX Traumatismos",
    l %in% c("V", "W", "X", "Y")    ~ "XX Causas externas",
    l == "Z"                        ~ "XXI Contacto con servicios",
    TRUE                            ~ "Otro"
  )
}

diag_mat <- as.data.frame(lapply(base[cols_diagsec], function(x) if_else(es_diag(x), x, NA_character_)))
primer_sec <- apply(diag_mat, 1, function(r) { r <- r[!is.na(r)]; if (length(r)) r[1] else NA_character_ })
tiene_patron <- function(patron) apply(diag_mat, 1, function(r) any(grepl(patron, r[!is.na(r)])))

base <- base |>
  mutate(
    # Hospital y municipio
    UF_HOSP     = etiqueta(substr(MUNIC_MOV, 1, 2), uf_codigos),
    REGION_HOSP = etiqueta(substr(MUNIC_MOV, 1, 1), region_codigos),
    UF_RES      = etiqueta(substr(MUNIC_RES, 1, 2), uf_codigos),
    FUERA_MUNICIPIO = MUNIC_RES != MUNIC_MOV,
    FUERA_UF        = substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2),
    # Tiempo
    ANIO_INTER = as.integer(format(DT_INTER_D, "%Y")),
    MES_INTER  = as.integer(format(DT_INTER_D, "%m")),
    DIA_SEMANA = factor(as.integer(format(DT_INTER_D, "%u")), levels = 1:7,
                        labels = c("Lun", "Mar", "Mié", "Jue", "Vie", "Sáb", "Dom")),
    FIN_DE_SEMANA = DIA_SEMANA %in% c("Sáb", "Dom"),
    COMPETENCIA = sprintf("%d-%02d", ANO_CMPT, MES_CMPT),
    # Diagnósticos secundarios
    N_DIAG_SEC   = rowSums(!is.na(diag_mat)),
    TIENE_DIAG_SEC = N_DIAG_SEC > 0,
    CAP_DIAG_SEC1  = if_else(is.na(primer_sec), "Sin diagnóstico secundario", capitulo_cid(primer_sec)),
    DIABETES_SEC   = tiene_patron("^E1[0-4]"),
    HTA_SEC        = tiene_patron("^I1[0-5]"),
    # Procedimientos (código SIGTAP de 10 dígitos: grupo 2, subgrupo 4, forma 6)
    PROC_REA_GRUPO = substr(PROC_REA, 1, 2),
    PROC_REA_SUBGRUPO = substr(PROC_REA, 1, 4),
    PROC_REA_FORMA = substr(PROC_REA, 1, 6),
    PROC_SOLIC_FORMA = substr(PROC_SOLIC, 1, 6),
    PROC_CAMBIO = PROC_SOLIC != PROC_REA,
    # UCI
    UCI = coalesce(UTI_MES_TO, 0) > 0,
    DIAS_UCI = coalesce(UTI_MES_TO, 0),
    # Volumen de internaciones H33 del hospital (no usa el costo)
    VOLUMEN_HOSP = ave(rep(1, n()), CNES, FUN = length)
  )

# Fuente adicional: camas del hospital según CNES (si se descargó)
if (file.exists("datos/cnes_camas.parquet")) {
  cnes <- read_parquet("datos/cnes_camas.parquet")
  base <- base |> left_join(cnes, by = "CNES")
  message("CNES unido: ", round(mean(!is.na(base$CAMAS_TOTAL)) * 100, 1),
          " % de las internaciones tienen datos de camas")
}

# -----------------------------------------------------------------------------
# 10. Análisis de faltantes en las variables construidas
# -----------------------------------------------------------------------------
vars_finales <- c("EDAD", "SEXO_D", "RAZA_D", "CAR_INT_D", "ESPEC_D", "COMPLEX_D",
                  "FINANC_D", "NAT_JUR_D", "SALIDA_D", "UF_HOSP", "UF_RES",
                  "PROC_REA", "PROC_SOLIC", "CNES", "DIAS_PERM", "DIAS_UCI",
                  intersect(c("CAMAS_TOTAL", "CAMAS_UCI"), names(base)))
tibble(variable = vars_finales) |>
  rowwise() |>
  mutate(faltantes = sum(is.na(base[[variable]]) |
                           base[[variable]] %in% c("Sin dato", "Sin información", "")),
         pct = faltantes / nrow(base) * 100) |>
  ungroup() |>
  write_csv("salidas/faltantes_variables.csv")

# -----------------------------------------------------------------------------
# 11. Guardar
# -----------------------------------------------------------------------------
write_csv(flujo, "salidas/flujo_limpieza.csv")
write_parquet(base, "datos/base_limpia.parquet")
message("Base limpia: ", nrow(base), " internaciones, ", ncol(base), " columnas")
