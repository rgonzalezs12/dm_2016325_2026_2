# =============================================================================
# 00_utils.R — Diccionarios de decodificación y funciones auxiliares
# Fuentes: documentación del SIH/DATASUS (layout RD), tabela SIGTAP,
#          CNES (tipo de unidad) y CIE-10 (capítulos).
# =============================================================================

suppressPackageStartupMessages({
  library(data.table)
})

# --- UF y región (primer dígito del código IBGE) ------------------------------
UF_COD <- c("11"="RO","12"="AC","13"="AM","14"="RR","15"="PA","16"="AP","17"="TO",
            "21"="MA","22"="PI","23"="CE","24"="RN","25"="PB","26"="PE","27"="AL",
            "28"="SE","29"="BA","31"="MG","32"="ES","33"="RJ","35"="SP","41"="PR",
            "42"="SC","43"="RS","50"="MS","51"="MT","52"="GO","53"="DF")
REGION_COD <- c("1"="Norte","2"="Nordeste","3"="Sudeste","4"="Sur","5"="Centro-Oeste")

# --- Variables categóricas del SIH-RD -----------------------------------------
SEXO_MAP <- c("1"="Masculino", "2"="Femenino", "3"="Femenino")
RACA_MAP <- c("01"="Blanca","02"="Negra","03"="Parda","04"="Amarilla",
              "05"="Indígena","99"="Sin información","00"="Sin información")
CAR_INT_MAP <- c("01"="Electiva","02"="Urgencia",
                 "03"="Accidente de trabajo","04"="Accidente en trayecto",
                 "05"="Otros accidentes de tránsito",
                 "06"="Otras lesiones/envenenamientos")
ESPEC_MAP <- c("01"="Quirúrgica","02"="Obstétrica","03"="Clínica","04"="Crónica",
               "05"="Psiquiatría","06"="Neumología sanitaria","07"="Pediátrica",
               "08"="Rehabilitación","09"="Hospital día quirúrgico",
               "10"="Hospital día SIDA","11"="Hospital día fibrosis quística",
               "12"="Hospital día postrasplante","13"="Hospital día geriatría",
               "14"="Hospital día salud mental")
COMPLEX_MAP <- c("01"="Atención básica","02"="Media complejidad","03"="Alta complejidad")
FINANC_MAP <- c("01"="Atención básica (PAB)","02"="Asistencia farmacéutica",
                "04"="FAEC","05"="Incentivo MAC","06"="Media y alta complejidad (MAC)",
                "07"="Vigilancia en salud")
GESTAO_MAP <- c("1"="Estatal","2"="Municipal plena")
# Motivo de salida (COBRANCA): se agrupa por el primer dígito
COBRANCA_GRUPO <- c("1"="Alta","2"="Permanencia","3"="Transferencia",
                    "4"="Óbito","5"="Cierre administrativo",
                    "6"="Alta obstétrica","7"="Alta obstétrica",
                    "8"="Alta obstétrica","9"="Otro")
# Naturaleza jurídica del establecimiento (NAT_JUR): primer dígito
NAT_JUR_GRUPO <- c("1"="Administración pública","2"="Entidad empresarial",
                   "3"="Entidad sin fines de lucro","4"="Persona física",
                   "5"="Organización internacional")
# Tipo de unidad del CNES (TP_UNID)
TP_UNID_MAP <- c("05"="Hospital general","07"="Hospital especializado",
                 "15"="Unidad mixta","62"="Hospital día","20"="Pronto socorro general",
                 "21"="Pronto socorro especializado","73"="Pronto atendimiento",
                 "36"="Clínica/centro de especialidad")
# Procedimientos SIGTAP más frecuentes en dengue
PROC_MAP <- c("0303010010"="Tratamiento de dengue clásico",
              "0303010029"="Tratamiento de dengue hemorrágico",
              "0301060088"="Atención en urgencia/observación (>24 h)",
              "0301060010"="Diagnóstico y/o atención de urgencia en clínica")

decodificar <- function(x, mapa, otro = "Otro", na = "Sin información") {
  out <- unname(mapa[x])
  out[is.na(out) & !is.na(x) & x != ""] <- otro
  out[is.na(out)] <- na
  out
}

# --- Capítulo CIE-10 a partir del código --------------------------------------
capitulo_cie10 <- function(cod) {
  cod <- toupper(substr(cod, 1, 3))
  l <- substr(cod, 1, 1); n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  fcase(
    is.na(cod) | cod == "" | is.na(n), NA_character_,
    l %in% c("A","B"), "I Infecciosas",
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
    l == "Q", "XVII Congénitas",
    l == "R", "XVIII Síntomas y signos",
    l %in% c("S","T"), "XIX Traumatismos",
    l %in% c("V","W","X","Y"), "XX Causas externas",
    l == "Z", "XXI Factores de contacto",
    l == "U", "XXII Códigos especiales",
    default = NA_character_)
}

# --- Edad en años a partir de IDADE y COD_IDADE --------------------------------
# COD_IDADE: 0/1 = ignorado/horas, 2 = días, 3 = meses, 4 = años,
#            5 = años con centena (100 + IDADE)
edad_en_anios <- function(idade, cod) {
  idade <- as.numeric(idade); cod <- as.character(cod)
  fcase(cod == "1", 0,
        cod == "2", idade / 365.25,
        cod == "3", idade / 12,
        cod == "4", idade,
        cod == "5", 100 + idade,
        default = NA_real_)
}

wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

es_vacio <- function(x) is.na(x) | trimws(x) == "" | grepl("^0+$", trimws(x))

# --- Matriz de diseño para modelos de árboles ----------------------------------
# Las categóricas se codifican como enteros ordenados por frecuencia (los
# árboles no necesitan one-hot y así SHAP queda en una columna por variable).
# Las categorías con menos de `min_n` casos en entrenamiento se agrupan en
# "Otro". Se devuelve también el diccionario para aplicar a prueba.
ajustar_codif <- function(dt, vars, min_n = 30) {
  lapply(setNames(vars, vars), function(v) {
    x <- dt[[v]]
    if (is.numeric(x) || is.logical(x)) return(NULL)
    f <- sort(table(as.character(x)), decreasing = TRUE)
    names(f)[f >= min_n]
  })
}
aplicar_codif <- function(dt, vars, codif) {
  out <- lapply(vars, function(v) {
    x <- dt[[v]]
    if (is.null(codif[[v]])) return(as.numeric(x))
    lv <- unique(c(codif[[v]], "Otro"))
    x <- as.character(x); x[is.na(x) | !(x %in% codif[[v]])] <- "Otro"
    as.numeric(match(x, lv))
  })
  m <- do.call(cbind, out); colnames(m) <- vars; m
}
# Versión "legible" (factores) para gráficos SHAP
aplicar_codif_df <- function(dt, vars, codif) {
  as.data.frame(lapply(setNames(vars, vars), function(v) {
    x <- dt[[v]]
    if (is.null(codif[[v]])) return(as.numeric(x))
    x <- as.character(x); x[is.na(x) | !(x %in% codif[[v]])] <- "Otro"
    factor(x, levels = unique(c(codif[[v]], "Otro")))
  }), check.names = FALSE)
}
