# =============================================================================
# Taller 3 · Tablas de decodificación del SIH-RD
# -----------------------------------------------------------------------------
# Fuentes: documentación del SIH/DATASUS ("Informe técnico / leia-me" del
# SIH-RD, disponible en https://datasus.saude.gov.br/transferencia-de-arquivos/,
# opción SIH > Documentação), tabla de tipos de unidad del CNES y tabla de
# naturaleza jurídica (CONCLA/IBGE).
# =============================================================================

# Devuelve la etiqueta; los códigos no documentados quedan como "Otro (código)"
decod <- function(x, mapa, sin_dato = "Sin dato") {
  x <- as.character(x)
  out <- unname(mapa[x])
  out[is.na(out) & !is.na(x)] <- paste0("Otro (", x[is.na(out) & !is.na(x)], ")")
  out[is.na(x)] <- sin_dato
  out
}

MAP_SEXO <- c("1" = "Masculino", "2" = "Femenino", "3" = "Femenino", "0" = "Ignorado", "9" = "Ignorado")

MAP_RACA <- c("01" = "Blanca", "02" = "Negra", "03" = "Parda", "04" = "Amarilla",
              "05" = "Indígena", "99" = "Sin información", "00" = "Sin información")

MAP_CAR_INT <- c("01" = "Electiva", "02" = "Urgencia",
                 "03" = "Accidente de trabajo", "04" = "Accidente de trayecto al trabajo",
                 "05" = "Accidente de tránsito", "06" = "Otras lesiones o envenenamientos")

MAP_ESPEC <- c("01" = "Quirúrgica", "02" = "Obstétrica", "03" = "Clínica", "04" = "Crónicos",
               "05" = "Psiquiatría", "06" = "Tisiología", "07" = "Pediátrica",
               "08" = "Rehabilitación", "09" = "Hospital día quirúrgico",
               "10" = "Hospital día SIDA", "11" = "Hospital día fibrosis quística",
               "12" = "Hospital día postrasplante", "13" = "Hospital día geriatría",
               "14" = "Hospital día salud mental")

MAP_COMPLEX <- c("01" = "Atención básica", "02" = "Media complejidad", "03" = "Alta complejidad")

MAP_FINANC <- c("01" = "Atención básica (PAB)", "02" = "Asistencia farmacéutica",
                "04" = "FAEC", "05" = "Incentivo MAC", "06" = "Media y alta complejidad (MAC)",
                "07" = "Vigilancia en salud")

MAP_IDENT <- c("1" = "Principal", "3" = "Continuación", "5" = "Larga permanencia")

# COBRANCA = motivo de salida/permanencia; se agrupa por el primer dígito
MAP_COBRANCA_GRUPO <- c("1" = "Alta", "2" = "Permanencia", "3" = "Transferencia",
                        "4" = "Óbito", "5" = "Cierre administrativo", "6" = "Alta (obstétrica)",
                        "7" = "Alta (obstétrica)", "8" = "Alta (obstétrica)", "9" = "Alta (otros)")

# Naturaleza jurídica (CONCLA): primer dígito del código de 4 dígitos
MAP_NAT_JUR <- c("1" = "Administración pública", "2" = "Entidad empresarial",
                 "3" = "Entidad sin fines de lucro", "4" = "Persona física",
                 "5" = "Organización internacional")

MAP_TP_UNID <- c("05" = "Hospital general", "07" = "Hospital especializado",
                 "15" = "Unidad mixta", "62" = "Hospital día", "20" = "Urgencias general",
                 "21" = "Urgencias especializada", "36" = "Clínica especializada",
                 "73" = "Urgencias (UPA)")

MAP_UF <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA", "16" = "AP",
            "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE", "24" = "RN", "25" = "PB",
            "26" = "PE", "27" = "AL", "28" = "SE", "29" = "BA", "31" = "MG", "32" = "ES",
            "33" = "RJ", "35" = "SP", "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS",
            "51" = "MT", "52" = "GO", "53" = "DF")

MAP_REGION <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste", "4" = "Sur", "5" = "Centro-Oeste")

# Capítulo CIE-10 a partir del código (letra + 2 dígitos)
capitulo_cid <- function(cod) {
  l <- substr(cod, 1, 1); n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  fcase(l %in% c("A", "B"), "I Infecciosas",
        l == "C" | (l == "D" & n <= 48), "II Neoplasias",
        l == "D", "III Sangre e inmunidad",
        l == "E", "IV Endocrinas y metabólicas",
        l == "F", "V Mentales",
        l == "G", "VI Sistema nervioso",
        l == "H" & n <= 59, "VII Ojo",
        l == "H", "VIII Oído",
        l == "I", "IX Circulatorio",
        l == "J", "X Respiratorio",
        l == "K", "XI Digestivo",
        l == "L", "XII Piel",
        l == "M", "XIII Osteomuscular",
        l == "N", "XIV Genitourinario",
        l == "O", "XV Embarazo y parto",
        l == "P", "XVI Perinatal",
        l == "Q", "XVII Malformaciones",
        l == "R", "XVIII Síntomas y hallazgos",
        l %in% c("S", "T"), "XIX Traumatismos",
        l %in% c("V", "W", "X", "Y"), "XX Causas externas",
        l == "Z", "XXI Contacto con servicios",
        l == "U", "XXII Códigos especiales",
        default = "Otro")
}

# Identificadores y datos personales: no se usan como predictores
VARIABLES_ID <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "NASC", "CPF_AUT", "GESTOR_CPF",
                  "AUD_JUST", "SIS_JUST", "SEQUENCIA", "REMESSA", "SEQ_AIH5", "NUM_PROC",
                  "CNES", "GESTOR_COD", "GESTOR_DT")

# Clasificación de cada variable frente al modelo (se completa en el informe)
DICCIONARIO_USO <- data.table::data.table(
  variable = c("VAL_TOT", "VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP",
               "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "VAL_UTI",
               "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "US_TOT",
               "TOT_PT_SP", "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO", "DIAS_PERM", "PROC_REA",
               "PROC_SOLIC"),
  uso = c("objetivo", rep("proxy directa: componente del costo", 17),
          "proxy directa: costo en dólares", "proxy: puntos de servicios profesionales",
          "candidata a proxy: cantidad facturada", "candidata a proxy: cantidad facturada",
          "evaluada: días de UTI", "evaluada: días de permanencia",
          "evaluada: procedimiento realizado", "predictor: procedimiento solicitado")
)
