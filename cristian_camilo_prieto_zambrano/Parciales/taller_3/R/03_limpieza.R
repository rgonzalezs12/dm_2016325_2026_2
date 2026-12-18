# =============================================================================
# 03_limpieza.R
# Taller 3 - Minería de Datos (2016325)
#
# Parte de data/acv_crudo.rds (salida de 02_union_diagnostico.R) y aplica las
# decisiones de calidad registradas en decisiones.md:
#   A. Filas: excluye AIH de larga permanencia, resuelve N_AIH repetidos y
#      elimina VAL_TOT = 0. Cada paso queda en data/flujo_limpieza.csv.
#   B. Columnas: elimina vacías, constantes, identificadores sin uso y campos
#      que solo se diligencian para otros tipos de internación.
#   C. Tipos: numéricos y fechas.
#   D. Edad en años (IDADE + COD_IDADE), validada contra NASC.
#   E. Decodificación de categóricas y variables derivadas.
# Guarda data/acv_limpio.rds. Imprime tablas para verificar cada paso.
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/03_limpieza.R")
# =============================================================================

library(dplyr)

acv    <- readRDS(file.path("data", "acv_crudo.rds"))
perfil <- read.csv(file.path("data", "perfil_columnas.csv"))

flujo <- data.frame(paso = "Registros con DIAG_PRINC I60-I64 (648 archivos)",
                    filas = nrow(acv))
anotar <- function(paso, d) {
  flujo[nrow(flujo) + 1, ] <<- list(paso, nrow(d))
  invisible(d)
}
pad2 <- function(x) ifelse(is.na(x) | trimws(x) == "", NA,
                           sprintf("%02d", suppressWarnings(as.integer(x))))

# =============================================================================
# A. Filas
# =============================================================================

# A1. AIH de larga permanencia (IDENT = 5): se facturan por tramos mensuales
#     con el mismo N_AIH; DIAS_PERM es el tramo y DT_INTER la admisión original.
#     El costo total de la internación no es reconstruible dentro de la ventana.
acv <- acv |> filter(IDENT != "5")
anotar("Sin AIH de larga permanencia (IDENT = 5)", acv)

# A2. N_AIH que siguen repetidos
dup <- acv |> group_by(N_AIH) |> filter(n() > 1) |> ungroup()
cat("\n== N_AIH repetidos tras excluir IDENT = 5 ==\n")
cat("N_AIH:", n_distinct(dup$N_AIH), "| registros:", nrow(dup), "\n")
if (nrow(dup) > 0) {
  print(dup |>
          select(N_AIH, ANO_CMPT, MES_CMPT, DT_INTER, DT_SAIDA, DIAS_PERM,
                 VAL_TOT, COBRANCA, PROC_REA) |>
          arrange(N_AIH, ANO_CMPT, MES_CMPT) |>
          head(12))
}
# Regla preliminar: conservar el registro de competencia más reciente
acv <- acv |>
  mutate(cmpt = as.integer(ANO_CMPT) * 100L + as.integer(MES_CMPT)) |>
  group_by(N_AIH) |>
  slice_max(cmpt, n = 1, with_ties = FALSE) |>
  ungroup() |>
  select(-cmpt)
anotar("Un registro por N_AIH (competencia más reciente)", acv)

# A3. Costo cero
acv <- acv |> filter(as.numeric(VAL_TOT) > 0)
anotar("VAL_TOT > 0", acv)

# =============================================================================
# B. Columnas
# =============================================================================
sin_info <- perfil$variable[perfil$tipo_problema %in% c("vacía", "constante")]
identificadores <- c("CGC_HOSP", "CNPJ_MANT", "CEP", "GESTOR_CPF",
                     "SEQUENCIA", "REMESSA", "AUD_JUST", "SIS_JUST")
otros_tipos <- c("NUM_FILHOS", "INSTRU", "CONTRACEP1", "IND_VDRL")

cat("\n== % de registros con dato en campos de esterilización/gestación ==\n")
print(sapply(acv[intersect(otros_tipos, names(acv))], function(x)
  round(100 * mean(!is.na(x) & !trimws(x) %in% c("", "0", "00", "000")), 3)))

eliminar <- intersect(unique(c(sin_info, identificadores, otros_tipos)), names(acv))
acv <- acv[, setdiff(names(acv), eliminar)]
cat("\nColumnas eliminadas:", length(eliminar), "| quedan:", ncol(acv), "\n")

# =============================================================================
# C. Tipos
# =============================================================================
num_cols <- intersect(c("IDADE", "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM",
                        "UTI_MES_TO", "UTI_INT_TO", "US_TOT",
                        grep("^VAL_", names(acv), value = TRUE)),
                      names(acv))
acv[num_cols] <- lapply(acv[num_cols], as.numeric)
for (v in c("DT_INTER", "DT_SAIDA", "NASC")) acv[[v]] <- as.Date(acv[[v]], "%Y%m%d")

# =============================================================================
# D. Edad en años
# =============================================================================
acv <- acv |>
  mutate(
    edad_cod = case_when(
      COD_IDADE == "4" ~ IDADE,
      COD_IDADE == "3" ~ IDADE / 12,
      COD_IDADE == "2" ~ IDADE / 365.25,
      COD_IDADE == "5" ~ 100 + IDADE,
      TRUE ~ NA_real_),
    edad_nasc = as.numeric(DT_INTER - NASC) / 365.25
  )

cat("\n== Edad: IDADE/COD_IDADE frente a NASC ==\n")
print(suppressWarnings(acv |>
        group_by(COD_IDADE) |>
        summarise(n = n(),
                  pct_coincide_1_anio = round(100 * mean(abs(edad_cod - edad_nasc) <= 1,
                                                         na.rm = TRUE), 2),
                  edad_cod_min = round(min(edad_cod, na.rm = TRUE), 2),
                  edad_cod_max = round(max(edad_cod, na.rm = TRUE), 2),
                  .groups = "drop")))

# Regla: se usa IDADE/COD_IDADE; si falta o es > 110 años, se usa NASC si es
# plausible (0-110); si ninguna es plausible, queda NA.
plaus <- function(x) !is.na(x) & x >= 0 & x <= 110
acv <- acv |>
  mutate(edad = case_when(plaus(edad_cod) ~ edad_cod,
                          plaus(edad_nasc) ~ edad_nasc,
                          TRUE ~ NA_real_),
         grupo_edad = cut(edad, c(-Inf, 18, 40, 60, 70, 80, Inf), right = FALSE,
                          labels = c("<18", "18-39", "40-59", "60-69",
                                     "70-79", "80+")))
cat("Edad tomada de NASC:", sum(!plaus(acv$edad_cod) & plaus(acv$edad_nasc)),
    "| edad NA:", sum(is.na(acv$edad)), "\n")

# =============================================================================
# E. Decodificación y variables derivadas
# =============================================================================

# Códigos IBGE de UF y regiones
uf_ibge <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
             "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
             "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
             "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
             "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
             "52" = "GO", "53" = "DF")
region_uf <- c(RO = "Norte", AC = "Norte", AM = "Norte", RR = "Norte",
               PA = "Norte", AP = "Norte", TO = "Norte",
               MA = "Nordeste", PI = "Nordeste", CE = "Nordeste", RN = "Nordeste",
               PB = "Nordeste", PE = "Nordeste", AL = "Nordeste", SE = "Nordeste",
               BA = "Nordeste",
               MG = "Sudeste", ES = "Sudeste", RJ = "Sudeste", SP = "Sudeste",
               PR = "Sur", SC = "Sur", RS = "Sur",
               MS = "Centro-Oeste", MT = "Centro-Oeste", GO = "Centro-Oeste",
               DF = "Centro-Oeste")

# Capítulo CIE-10 de un código
capitulo_cie <- function(cod) {
  l <- substr(cod, 1, 1)
  n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  case_when(
    is.na(cod) | cod == "" ~ NA_character_,
    l %in% c("A", "B") ~ "I Infecciosas",
    l == "C" | (l == "D" & n <= 48) ~ "II Neoplasias",
    l == "D" ~ "III Sangre e inmunidad",
    l == "E" ~ "IV Endocrinas y metabólicas",
    l == "F" ~ "V Mentales",
    l == "G" ~ "VI Sistema nervioso",
    l == "H" & n <= 59 ~ "VII Ojo",
    l == "H" ~ "VIII Oído",
    l == "I" ~ "IX Circulatorio",
    l == "J" ~ "X Respiratorio",
    l == "K" ~ "XI Digestivo",
    l == "L" ~ "XII Piel",
    l == "M" ~ "XIII Osteomuscular",
    l == "N" ~ "XIV Genitourinario",
    l == "O" ~ "XV Embarazo",
    l == "P" ~ "XVI Perinatal",
    l == "Q" ~ "XVII Congénitas",
    l == "R" ~ "XVIII Síntomas y hallazgos",
    l %in% c("S", "T") ~ "XIX Lesiones",
    l %in% c("V", "W", "X", "Y") ~ "XX Causas externas",
    l == "Z" ~ "XXI Factores de salud",
    l == "U" ~ "XXII Códigos especiales",
    TRUE ~ "Otro")
}

acv <- acv |>
  mutate(
    # Diagnóstico principal
    diag3 = substr(DIAG_PRINC, 1, 3),
    # Paciente
    sexo = case_when(SEXO == "1" ~ "Masculino",
                     SEXO %in% c("2", "3") ~ "Femenino",
                     TRUE ~ "Ignorado"),
    raza_color = recode(pad2(RACA_COR),
                        "01" = "Blanca", "02" = "Negra", "03" = "Parda",
                        "04" = "Amarilla", "05" = "Indígena",
                        .default = "Sin información", .missing = "Sin información"),
    # Internación
    caracter_int = recode(pad2(CAR_INT),
                          "01" = "Electiva", "02" = "Urgencia",
                          "03" = "Accidente de trabajo",
                          "04" = "Accidente de trayecto",
                          "05" = "Otro accidente de tránsito",
                          "06" = "Otras lesiones o envenenamientos",
                          .default = "Otro", .missing = "Otro"),
    especialidad = recode(pad2(ESPEC),
                          "01" = "Quirúrgica", "02" = "Obstétrica",
                          "03" = "Clínica", "04" = "Crónicos",
                          "05" = "Psiquiatría", "06" = "Tisiología",
                          "07" = "Pediátrica", "08" = "Rehabilitación",
                          .default = "Otra", .missing = "Otra"),
    desenlace = case_when(substr(pad2(COBRANCA), 1, 1) == "1" ~ "Alta",
                          substr(pad2(COBRANCA), 1, 1) == "2" ~ "Permanencia",
                          substr(pad2(COBRANCA), 1, 1) == "3" ~ "Transferencia",
                          substr(pad2(COBRANCA), 1, 1) == "4" ~ "Óbito",
                          substr(pad2(COBRANCA), 1, 1) == "5" ~ "Cierre administrativo",
                          TRUE ~ "Otro"),
    muerte = as.integer(MORTE == "1"),
    uci = as.integer(!is.na(UTI_MES_TO) & UTI_MES_TO > 0),
    # Hospital
    nat_juridica = case_when(substr(NAT_JUR, 1, 1) == "1" ~ "Pública",
                             substr(NAT_JUR, 1, 1) == "2" ~ "Empresarial",
                             substr(NAT_JUR, 1, 1) == "3" ~ "Sin fines de lucro",
                             TRUE ~ "Otra/sin dato"),
    # Lugar
    uf_hosp = UF_ARCHIVO,
    region = unname(region_uf[UF_ARCHIVO]),
    uf_res = unname(uf_ibge[substr(MUNIC_RES, 1, 2)]),
    fuera_municipio = as.integer(MUNIC_RES != MUNIC_MOV),
    fuera_uf = as.integer(substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2)),
    # Tiempo
    anio_cmpt = as.integer(ANO_CMPT),
    mes_cmpt = as.integer(MES_CMPT),
    mes_inter = as.integer(format(DT_INTER, "%m")),
    dia_semana = factor(as.integer(format(DT_INTER, "%u")), levels = 1:7,
                        labels = c("Lunes", "Martes", "Miércoles", "Jueves",
                                   "Viernes", "Sábado", "Domingo")),
    fin_de_semana = as.integer(format(DT_INTER, "%u") %in% c("6", "7"))
  )

# Diagnósticos secundarios
cols_dsec <- intersect(paste0("DIAGSEC", 1:9), names(acv))
dsec <- as.matrix(acv[cols_dsec])
dsec[is.na(dsec) | trimws(dsec) == ""] <- NA
d3 <- matrix(substr(dsec, 1, 3), nrow = nrow(dsec))
tiene <- function(cods) as.integer(rowSums(matrix(d3 %in% cods, nrow = nrow(d3))) > 0)
acv$n_diag_sec    <- rowSums(!is.na(dsec))
acv$tiene_diag_sec <- as.integer(acv$n_diag_sec > 0)
acv$cap_diag_sec1 <- capitulo_cie(dsec[, 1])
acv$hta           <- tiene(paste0("I1", 0:5))   # hipertensión
acv$diabetes      <- tiene(paste0("E1", 0:4))
acv$fibrilacion   <- tiene("I48")               # fibrilación/aleteo auricular
rm(dsec, d3); gc(verbose = FALSE)

# =============================================================================
# Verificaciones
# =============================================================================
cat("\n== DIAS_PERM frente a DT_SAIDA - DT_INTER (tras excluir IDENT = 5) ==\n")
cat("Coincide:", round(100 * mean(as.numeric(acv$DT_SAIDA - acv$DT_INTER) ==
                                    acv$DIAS_PERM, na.rm = TRUE), 3), "%\n")

cat("\n== Tablas de las variables decodificadas ==\n")
for (v in c("diag3", "sexo", "raza_color", "caracter_int", "especialidad",
            "desenlace", "muerte", "uci", "nat_juridica", "region",
            "fuera_municipio", "fuera_uf", "grupo_edad", "dia_semana",
            "tiene_diag_sec", "cap_diag_sec1", "hta", "diabetes", "fibrilacion")) {
  cat("\n--", v, "--\n"); print(table(acv[[v]], useNA = "ifany"))
}

cat("\n== Códigos sin decodificar aún (para revisar) ==\n")
for (v in intersect(c("ESPEC", "COBRANCA", "MARCA_UTI", "MARCA_UCI", "COMPLEX",
                      "FINANC", "GESTAO", "NAT_JUR"), names(acv))) {
  cat("\n--", v, "--\n")
  print(head(sort(table(acv[[v]], useNA = "ifany"), decreasing = TRUE), 15))
}
cat("\nCruce uci (UTI_MES_TO > 0) vs. MARCA_UTI:\n")
print(table(uci = acv$uci, MARCA_UTI = acv$MARCA_UTI)[, 1:min(8, length(unique(acv$MARCA_UTI)))])

# =============================================================================
# Guardar
# =============================================================================
saveRDS(acv, file.path("data", "acv_limpio.rds"))
write.csv(flujo, file.path("data", "flujo_limpieza.csv"), row.names = FALSE)
cat("\n== Flujo de registros ==\n"); print(flujo, row.names = FALSE)
cat("\nGuardado data/acv_limpio.rds:", nrow(acv), "filas x", ncol(acv), "columnas\n")
