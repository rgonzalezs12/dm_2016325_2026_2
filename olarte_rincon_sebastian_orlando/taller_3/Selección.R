
# ============================================================
# TALLER 3 - MINERIA DE DATOS
# SCRIPT 06 - VERSION CORREGIDA
# SELECCION DE VARIABLES Y CONSTRUCCION DE BASES
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. DIRECTORIO -----------------------------------------------

ruta <- getwd()

if (!file.exists(file.path(
  ruta, "data/processed/base_nacional_n18.rds"
))) {
  
  ruta <- paste0(
    "C:/Users/sebas/Desktop/",
    "SEBASTIAN_OLARTE_REPO/",
    "olarte_rincon_sebastian_orlando/",
    "taller_3"
  )
  
}

if (!file.exists(file.path(
  ruta, "data/processed/base_nacional_n18.rds"
))) {
  stop("No se encuentra la base consolidada.")
}

setwd(ruta)

dir.create("data/metadata", recursive = TRUE,
           showWarnings = FALSE)
dir.create("data/processed", recursive = TRUE,
           showWarnings = FALSE)


# 2. CARGAR BASE ----------------------------------------------

base <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(base)

n_original <- nrow(base)

# Normalizar texto para prevenir errores UTF-8.

for (v in names(base)) {
  
  if (is.character(base[[v]])) {
    
    set(
      base,
      j = v,
      value = iconv(
        base[[v]],
        from = "",
        to = "UTF-8",
        sub = ""
      )
    )
    
  }
  
}


# 3. FUNCIONES AUXILIARES -------------------------------------

limpiar_cat <- function(x) {
  
  z <- iconv(
    as.character(x),
    from = "",
    to = "UTF-8",
    sub = ""
  )
  
  z <- trimws(z)
  z[z == ""] <- NA_character_
  
  z
  
}

limpiar_cie <- function(x) {
  
  z <- toupper(limpiar_cat(x))
  
  z <- gsub("[^A-Z0-9]", "", z)
  
  z[z %in% c(
    "", "0", "0000", "00000", "000000", "NA"
  )] <- NA_character_
  
  z
  
}

a_numero <- function(x) {
  
  z <- limpiar_cat(x)
  z <- gsub(",", ".", z, fixed = TRUE)
  
  suppressWarnings(as.numeric(z))
  
}

obtener <- function(nombre) {
  
  if (nombre %in% names(base)) {
    return(base[[nombre]])
  }
  
  rep(NA_character_, nrow(base))
  
}

fecha_datasus <- function(x) {
  
  z <- limpiar_cat(x)
  
  z <- gsub("[^0-9]", "", z)
  
  incorrecta <- is.na(z) | nchar(z) != 8
  
  z[incorrecta] <- NA_character_
  
  as.Date(z, format = "%Y%m%d")
  
}


# 4. DICCIONARIO ----------------------------------------------

rutas_dic <- c(
  "data/metadata/diccionario_sih_rd.csv",
  "diccionario_sih_rd.csv",
  "data/diccionario_sih_rd.csv"
)

disponible <- rutas_dic[file.exists(rutas_dic)]

if (length(disponible) > 0) {
  
  dic <- fread(
    disponible[1],
    encoding = "UTF-8"
  )
  
  if (!all(c(
    "variable", "grupo", "descripcion", "tipo"
  ) %in% names(dic))) {
    stop("El diccionario tiene una estructura incorrecta.")
  }
  
} else {
  
  warning(
    "Diccionario original no encontrado. ",
    "Se generara una auditoria sin descripciones. ",
    "Incorpora el CSV original antes de la entrega."
  )
  
  dic <- data.table(
    variable = names(base),
    grupo = NA_character_,
    descripcion = NA_character_,
    tipo = NA_character_
  )
  
}

dic[, variable := toupper(trimws(variable))]

for (v in c("grupo", "descripcion", "tipo")) {
  dic[, (v) := iconv(
    as.character(get(v)),
    from = "",
    to = "UTF-8",
    sub = ""
  )]
}


# 5. VARIABLE OBJETIVO ----------------------------------------

base[, VAL_TOT_MODEL := a_numero(
  if ("VAL_TOT_NUM" %in% names(base)) {
    VAL_TOT_NUM
  } else {
    obtener("VAL_TOT")
  }
)]

if (all(is.na(base$VAL_TOT_MODEL))) {
  stop("VAL_TOT no pudo convertirse a numerico.")
}

n_costos_faltantes <- sum(
  is.na(base$VAL_TOT_MODEL)
)

n_costos_negativos <- sum(
  base$VAL_TOT_MODEL < 0,
  na.rm = TRUE
)

n_costos_cero <- sum(
  base$VAL_TOT_MODEL == 0,
  na.rm = TRUE
)

# No eliminar costos cero.
# No imputar el objetivo.
# Excluir solamente costos negativos, faltantes o infinitos.

base <- base[
  !is.na(VAL_TOT_MODEL) &
    is.finite(VAL_TOT_MODEL) &
    VAL_TOT_MODEL >= 0
]

cat("\nREGISTROS VALIDOS:", nrow(base), "\n")


# 6. IDENTIFICADOR DE AGRUPACION ------------------------------

aih <- limpiar_cat(obtener("N_AIH"))

sin_aih <- is.na(aih)

aih[sin_aih] <- paste0(
  "SIN_AIH_",
  which(sin_aih)
)

base[, GRUPO_SPLIT := aih]
base[, ID_REGISTRO_MODEL := seq_len(.N)]

grupos_aih <- base[
  ,
  .(registros = .N),
  by = GRUPO_SPLIT
]

grupos_repetidos <- grupos_aih[
  registros > 1
]


# 7. EDAD -----------------------------------------------------

edad <- a_numero(obtener("IDADE"))

cod_edad <- as.integer(
  a_numero(obtener("COD_IDADE"))
)

base[
  ,
  IDADE_ANOS_MODEL := fcase(
    
    cod_edad == 2, edad / 365.25,
    cod_edad == 3, edad / 12,
    cod_edad == 4, edad,
    cod_edad == 5, 100 + edad,
    
    default = NA_real_
    
  )
]

base[
  IDADE_ANOS_MODEL < 0,
  IDADE_ANOS_MODEL := NA_real_
]

base[
  ,
  GRUPO_EDAD_MODEL := as.character(
    cut(
      IDADE_ANOS_MODEL,
      breaks = c(
        -Inf, 1, 5, 12, 18, 30,
        45, 60, 75, 90, 100, Inf
      ),
      right = FALSE,
      labels = c(
        "<1", "1-4", "5-11", "12-17",
        "18-29", "30-44", "45-59",
        "60-74", "75-89", "90-99", "100+"
      )
    )
  )
]

base[
  ,
  FLAG_EDAD_EXTREMA_MODEL := fifelse(
    is.na(IDADE_ANOS_MODEL),
    NA_integer_,
    as.integer(IDADE_ANOS_MODEL > 120)
  )
]


# 8. DECODIFICACION DOCUMENTADA ------------------------------

sexo <- limpiar_cat(obtener("SEXO"))
raca <- limpiar_cat(obtener("RACA_COR"))
ident <- limpiar_cat(obtener("IDENT"))
morte <- limpiar_cat(obtener("MORTE"))

base[
  ,
  SEXO_DESC_MODEL := fcase(
    sexo == "1", "Masculino",
    sexo == "3", "Femenino",
    sexo %chin% c("0", "9"), "Ignorado",
    default = fifelse(
      is.na(sexo),
      "Sin informacion",
      paste0("Codigo_", sexo)
    )
  )
]

base[
  ,
  RACA_COR_DESC_MODEL := fcase(
    raca %chin% c("01", "1"), "Blanca",
    raca %chin% c("02", "2"), "Negra",
    raca %chin% c("03", "3"), "Parda",
    raca %chin% c("04", "4"), "Amarilla",
    raca %chin% c("05", "5"), "Indigena",
    raca == "99", "Sin informacion",
    default = fifelse(
      is.na(raca),
      "Sin informacion",
      paste0("Codigo_", raca)
    )
  )
]

base[
  ,
  IDENT_DESC_MODEL := fcase(
    ident == "1", "Principal",
    ident == "3", "Continuacion",
    ident == "5", "Larga permanencia",
    default = fifelse(
      is.na(ident),
      "Sin informacion",
      paste0("Codigo_", ident)
    )
  )
]

base[
  ,
  MORTE_DESC_MODEL := fcase(
    morte == "1", "Si",
    morte == "0", "No",
    default = "Sin informacion"
  )
]


# 9. VARIABLES CATEGORICAS -----------------------------------

categoricas <- c(
  "NACIONAL", "ETNIA", "ESPEC", "CAR_INT",
  "COBRANCA", "NAT_JUR", "GESTAO", "REGCT",
  "MARCA_UTI", "MARCA_UCI", "HOMONIMO",
  "VINCPREV", "CBOR", "CNAER", "GESTOR_TP",
  "GESTOR_COD", "COMPLEX", "FINANC", "FAEC_TP",
  "FONTE_ORC", "INFEHOSP",
  paste0("TPDISEC", 1:9)
)

for (v in categoricas) {
  
  if (v %in% names(base)) {
    
    base[
      ,
      (paste0(v, "_COD_MODEL")) :=
        limpiar_cat(get(v))
    ]
    
  }
  
}


# 10. VARIABLES NUMERICAS ------------------------------------

numericas <- c(
  "DIAS_PERM",
  "QT_DIARIAS",
  "DIAR_ACOM",
  "UTI_MES_TO",
  "UTI_INT_TO"
)

for (v in numericas) {
  
  base[
    ,
    (paste0(v, "_MODEL")) :=
      a_numero(obtener(v))
  ]
  
}


# 11. VARIABLES TEMPORALES -----------------------------------

base[
  ,
  DT_INTER_DATE_MODEL :=
    fecha_datasus(obtener("DT_INTER"))
]

base[
  ,
  DT_SAIDA_DATE_MODEL :=
    fecha_datasus(obtener("DT_SAIDA"))
]

base[
  ,
  ANIO_INTER_MODEL :=
    as.integer(format(DT_INTER_DATE_MODEL, "%Y"))
]

base[
  ,
  MES_INTER_MODEL :=
    as.integer(format(DT_INTER_DATE_MODEL, "%m"))
]

base[
  ,
  DIA_SEMANA_INTER_MODEL :=
    as.integer(format(DT_INTER_DATE_MODEL, "%u"))
]

base[
  ,
  DIA_MES_INTER_MODEL :=
    as.integer(format(DT_INTER_DATE_MODEL, "%d"))
]

base[
  ,
  FLAG_FIN_SEMANA_MODEL := fifelse(
    is.na(DIA_SEMANA_INTER_MODEL),
    NA_integer_,
    as.integer(
      DIA_SEMANA_INTER_MODEL %in% c(6, 7)
    )
  )
]


# 12. ESTADO Y REGION ----------------------------------------

uf <- toupper(limpiar_cat(
  obtener("UF_ARCHIVO")
))

source_archivo <- limpiar_cat(
  obtener("source")
)

faltan_uf <- is.na(uf)

uf[faltan_uf] <- substr(
  source_archivo[faltan_uf],
  3,
  4
)

base[, UF_ARCHIVO_MODEL := uf]

base[
  ,
  REGION_BR_MODEL := fcase(
    
    uf %chin% c(
      "AC", "AP", "AM", "PA",
      "RO", "RR", "TO"
    ), "Norte",
    
    uf %chin% c(
      "AL", "BA", "CE", "MA", "PB",
      "PE", "PI", "RN", "SE"
    ), "Nordeste",
    
    uf %chin% c(
      "DF", "GO", "MT", "MS"
    ), "Centro-Oeste",
    
    uf %chin% c(
      "ES", "MG", "RJ", "SP"
    ), "Sudeste",
    
    uf %chin% c(
      "PR", "RS", "SC"
    ), "Sul",
    
    default = NA_character_
    
  )
]


# 13. MUNICIPIO DE RESIDENCIA Y HOSPITAL ----------------------

mun_res <- limpiar_cat(obtener("MUNIC_RES"))
mun_hosp <- limpiar_cat(obtener("MUNIC_MOV"))

fuera <- rep(NA_integer_, nrow(base))

comparables <- !is.na(mun_res) &
  !is.na(mun_hosp)

fuera[comparables] <- as.integer(
  mun_res[comparables] != mun_hosp[comparables]
)

base[
  ,
  FLAG_FUERA_MUNICIPIO_MODEL := fuera
]


# 14. DIAGNOSTICOS SECUNDARIOS -------------------------------

base[
  ,
  DIAG_PRINC_COD_MODEL :=
    limpiar_cie(obtener("DIAG_PRINC"))
]

base[
  ,
  SUBTIPO_N18_MODEL :=
    substr(DIAG_PRINC_COD_MODEL, 1, 4)
]

cols_diag <- intersect(
  paste0("DIAGSEC", 1:9),
  names(base)
)

mat_diag <- matrix(
  NA_character_,
  nrow = nrow(base),
  ncol = length(cols_diag)
)

if (length(cols_diag) > 0) {
  
  for (j in seq_along(cols_diag)) {
    mat_diag[, j] <- limpiar_cie(
      base[[cols_diag[j]]]
    )
  }
  
}

base[
  ,
  N_DIAG_SECUNDARIOS_MODEL :=
    as.integer(rowSums(!is.na(mat_diag)))
]

base[
  ,
  FLAG_DIAG_SECUNDARIO_MODEL :=
    as.integer(N_DIAG_SECUNDARIOS_MODEL > 0)
]


# 15. CLASIFICAR CAPITULOS CIE-10 ----------------------------

capitulo_cie10 <- function(x) {
  
  resultado <- rep(NA_character_, length(x))
  
  for (i in seq_along(x)) {
    
    cod <- x[i]
    
    if (is.na(cod) || nchar(cod) < 3) next
    
    letra <- substr(cod, 1, 1)
    
    numero <- suppressWarnings(
      as.integer(substr(cod, 2, 3))
    )
    
    if (is.na(numero)) next
    
    resultado[i] <- if (letra %in% c("A", "B")) {
      "I"
    } else if (
      letra == "C" ||
      (letra == "D" && numero <= 48)
    ) {
      "II"
    } else if (
      letra == "D" && numero >= 50 && numero <= 89
    ) {
      "III"
    } else if (letra == "E") {
      "IV"
    } else if (letra == "F") {
      "V"
    } else if (letra == "G") {
      "VI"
    } else if (letra == "H" && numero <= 59) {
      "VII"
    } else if (letra == "H" && numero >= 60) {
      "VIII"
    } else if (letra == "I") {
      "IX"
    } else if (letra == "J") {
      "X"
    } else if (letra == "K") {
      "XI"
    } else if (letra == "L") {
      "XII"
    } else if (letra == "M") {
      "XIII"
    } else if (letra == "N") {
      "XIV"
    } else if (letra == "O") {
      "XV"
    } else if (letra == "P") {
      "XVI"
    } else if (letra == "Q") {
      "XVII"
    } else if (letra == "R") {
      "XVIII"
    } else if (letra %in% c("S", "T")) {
      "XIX"
    } else if (letra %in% c("V", "W", "X", "Y")) {
      "XX"
    } else if (letra == "Z") {
      "XXI"
    } else if (letra == "U") {
      "XXII"
    } else {
      NA_character_
    }
    
  }
  
  resultado
  
}

capitulos <- c(
  "I", "II", "III", "IV", "V", "VI",
  "VII", "VIII", "IX", "X", "XI", "XII",
  "XIII", "XIV", "XV", "XVI", "XVII",
  "XVIII", "XIX", "XX", "XXI", "XXII"
)

mat_cap <- matrix(
  NA_character_,
  nrow = nrow(base),
  ncol = length(cols_diag)
)

if (length(cols_diag) > 0) {
  
  for (j in seq_along(cols_diag)) {
    mat_cap[, j] <- capitulo_cie10(
      mat_diag[, j]
    )
  }
  
}

primer_cap <- rep(NA_character_, nrow(base))

if (ncol(mat_cap) > 0) {
  
  hay <- rowSums(!is.na(mat_cap)) > 0
  
  primero <- max.col(
    !is.na(mat_cap),
    ties.method = "first"
  )
  
  primer_cap[hay] <- mat_cap[
    cbind(which(hay), primero[hay])
  ]
  
}

base[
  ,
  CAPITULO_DIAG_SEC_PRIMERO_MODEL := primer_cap
]

mat_conteos <- matrix(
  0L,
  nrow = nrow(base),
  ncol = length(capitulos)
)

colnames(mat_conteos) <- capitulos

if (ncol(mat_cap) > 0) {
  
  for (j in seq_along(capitulos)) {
    
    mat_conteos[, j] <- rowSums(
      mat_cap == capitulos[j],
      na.rm = TRUE
    )
    
  }
  
}

for (j in seq_along(capitulos)) {
  
  base[
    ,
    (paste0("N_SEC_CAP_", capitulos[j])) :=
      mat_conteos[, j]
  ]
  
}

base[
  ,
  N_CAPITULOS_SECUNDARIOS_MODEL :=
    as.integer(rowSums(mat_conteos > 0))
]


# 16. DIAGNOSTICOS ASOCIADOS Y MORTALIDAD ---------------------

cid_asso <- limpiar_cie(obtener("CID_ASSO"))
cid_morte <- limpiar_cie(obtener("CID_MORTE"))

base[
  ,
  CAPITULO_CID_ASSO_MODEL :=
    capitulo_cie10(cid_asso)
]

base[
  ,
  CAPITULO_CID_MORTE_MODEL :=
    capitulo_cie10(cid_morte)
]

base[
  ,
  FLAG_CID_ASSO_MODEL :=
    as.integer(!is.na(cid_asso))
]

base[
  ,
  FLAG_CID_MORTE_MODEL :=
    as.integer(!is.na(cid_morte))
]


# 17. PROCEDIMIENTOS PARA SENSIBILIDAD ------------------------

for (v in c("PROC_SOLIC", "PROC_REA")) {
  
  cod <- limpiar_cie(obtener(v))
  
  base[
    ,
    (paste0(v, "_PREF4_MODEL")) :=
      ifelse(
        is.na(cod),
        NA_character_,
        substr(cod, 1, 4)
      )
  ]
  
}


# 18. INVENTARIO DE VARIABLES -------------------------------

faltantes_pct <- function(x) {
  
  if (is.character(x)) {
    
    return(
      mean(is.na(x) | trimws(x) == "") * 100
    )
    
  }
  
  mean(is.na(x)) * 100
  
}

es_vacia <- function(x) {
  
  if (is.character(x)) {
    return(all(is.na(x) | trimws(x) == ""))
  }
  
  all(is.na(x))
  
}

inventario <- rbindlist(
  lapply(names(base), function(v) {
    
    x <- base[[v]]
    
    data.table(
      
      variable = v,
      
      clase_R = paste(class(x), collapse = "/"),
      
      valores_distintos = uniqueN(
        x,
        na.rm = TRUE
      ),
      
      faltantes_pct = faltantes_pct(x),
      
      vacia = es_vacia(x),
      
      constante = uniqueN(
        x,
        na.rm = TRUE
      ) <= 1
      
    )
    
  }),
  fill = TRUE
)


# 19. PREDICTORES PRINCIPALES -------------------------------

vars_base <- c(
  
  "IDADE_ANOS_MODEL",
  "GRUPO_EDAD_MODEL",
  "FLAG_EDAD_EXTREMA_MODEL",
  "SEXO_DESC_MODEL",
  "RACA_COR_DESC_MODEL",
  "NACIONAL_COD_MODEL",
  "ETNIA_COD_MODEL",
  
  "UF_ARCHIVO_MODEL",
  "REGION_BR_MODEL",
  "ANIO_INTER_MODEL",
  "MES_INTER_MODEL",
  "DIA_SEMANA_INTER_MODEL",
  "DIA_MES_INTER_MODEL",
  "FLAG_FIN_SEMANA_MODEL",
  "FLAG_FUERA_MUNICIPIO_MODEL",
  
  "IDENT_DESC_MODEL",
  "ESPEC_COD_MODEL",
  "CAR_INT_COD_MODEL",
  "COBRANCA_COD_MODEL",
  "MORTE_DESC_MODEL",
  
  "NAT_JUR_COD_MODEL",
  "GESTAO_COD_MODEL",
  "REGCT_COD_MODEL",
  "GESTOR_TP_COD_MODEL",
  
  "MARCA_UTI_COD_MODEL",
  "MARCA_UCI_COD_MODEL",
  "UTI_MES_TO_MODEL",
  "UTI_INT_TO_MODEL",
  
  "DIAS_PERM_MODEL",
  "QT_DIARIAS_MODEL",
  "DIAR_ACOM_MODEL",
  
  "SUBTIPO_N18_MODEL",
  "FLAG_DIAG_SECUNDARIO_MODEL",
  "N_DIAG_SECUNDARIOS_MODEL",
  "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
  "N_CAPITULOS_SECUNDARIOS_MODEL",
  "CAPITULO_CID_ASSO_MODEL",
  "CAPITULO_CID_MORTE_MODEL",
  "FLAG_CID_ASSO_MODEL",
  "FLAG_CID_MORTE_MODEL",
  
  "HOMONIMO_COD_MODEL",
  "VINCPREV_COD_MODEL",
  "CBOR_COD_MODEL",
  "CNAER_COD_MODEL",
  "INFEHOSP_COD_MODEL",
  
  paste0("TPDISEC", 1:9, "_COD_MODEL"),
  paste0("N_SEC_CAP_", capitulos)
  
)


# 20. ESCENARIO AMPLIADO -------------------------------------

vars_extra <- c(
  
  "PROC_SOLIC_PREF4_MODEL",
  "PROC_REA_PREF4_MODEL",
  "COMPLEX_COD_MODEL",
  "FINANC_COD_MODEL",
  "FAEC_TP_COD_MODEL",
  "FONTE_ORC_COD_MODEL",
  "GESTOR_COD_COD_MODEL"
  
)

vars_ampliado <- unique(
  c(vars_base, vars_extra)
)


# 21. AUDITORIA DE PREDICTORES -------------------------------

evaluar_vars <- function(datos, variables, escenario) {
  
  variables <- intersect(
    unique(variables),
    names(datos)
  )
  
  if (length(variables) == 0) {
    return(data.table())
  }
  
  rbindlist(
    lapply(variables, function(v) {
      
      x <- datos[[v]]
      
      faltantes <- if (is.character(x)) {
        is.na(x) | trimws(x) == ""
      } else {
        is.na(x)
      }
      
      pct <- mean(faltantes) * 100
      
      unicos <- uniqueN(
        x[!faltantes]
      )
      
      categorica <- is.character(x) ||
        is.factor(x)
      
      cardinalidad_alta <- categorica &&
        unicos > 1000
      
      incluir <- pct < 95 &&
        unicos > 1 &&
        !cardinalidad_alta
      
      razon <- if (unicos == 0) {
        "Sin informacion"
      } else if (pct >= 95) {
        "Mas de 95% de faltantes"
      } else if (unicos <= 1) {
        "Variable constante"
      } else if (cardinalidad_alta) {
        "Mas de 1000 categorias"
      } else {
        "Incluida"
      }
      
      data.table(
        escenario = escenario,
        variable = v,
        tipo = ifelse(
          categorica,
          "Categorica",
          "Numerica"
        ),
        faltantes_pct = pct,
        valores_distintos = unicos,
        incluir = incluir,
        razon = razon
      )
      
    }),
    fill = TRUE
  )
  
}

auditoria_principal <- evaluar_vars(
  base,
  vars_base,
  "Principal"
)

auditoria_ampliada <- evaluar_vars(
  base,
  vars_ampliado,
  "Ampliado"
)

pred_principal <- auditoria_principal[
  incluir == TRUE,
  variable
]

pred_ampliado <- auditoria_ampliada[
  incluir == TRUE,
  variable
]

if (length(pred_principal) < 5) {
  stop("Cantidad insuficiente de predictores principales.")
}


# 22. CONSTRUIR BASES DE MODELAMIENTO ------------------------

crear_base <- function(datos, predictores) {
  
  columnas <- unique(c(
    "ID_REGISTRO_MODEL",
    "GRUPO_SPLIT",
    "VAL_TOT_MODEL",
    predictores
  ))
  
  columnas <- intersect(
    columnas,
    names(datos)
  )
  
  resultado <- copy(
    datos[, columnas, with = FALSE]
  )
  
  setnames(
    resultado,
    "ID_REGISTRO_MODEL",
    "ID_REGISTRO"
  )
  
  setnames(
    resultado,
    "VAL_TOT_MODEL",
    "VAL_TOT"
  )
  
  resultado
  
}

base_principal <- crear_base(
  base,
  pred_principal
)

base_ampliada <- crear_base(
  base,
  pred_ampliado
)


# 23. DECISIONES DEL DICCIONARIO -----------------------------

vars_monetarias <- setdiff(
  unique(c(
    grep("^VAL_", dic$variable, value = TRUE),
    "US_TOT"
  )),
  "VAL_TOT"
)

vars_ids <- c(
  "N_AIH", "CNES", "CGC_HOSP",
  "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
  "CEP", "UF_ZI", "SEQUENCIA",
  "REMESSA", "SEQ_AIH5", "source"
)

vars_derivar <- c(
  "NASC", "IDADE", "COD_IDADE",
  "DT_INTER", "DT_SAIDA",
  "MUNIC_RES", "MUNIC_MOV",
  "DIAG_PRINC", paste0("DIAGSEC", 1:9),
  "CID_ASSO", "CID_MORTE"
)

vars_sensibilidad <- c(
  "PROC_SOLIC", "PROC_REA", "COMPLEX",
  "FINANC", "FAEC_TP", "FONTE_ORC",
  "GESTOR_COD"
)

vars_base_raw <- c(
  "SEXO", "RACA_COR", "NACIONAL",
  "ETNIA", "IDENT", "ESPEC",
  "CAR_INT", "COBRANCA", "MORTE",
  "NAT_JUR", "GESTAO", "REGCT",
  "MARCA_UTI", "MARCA_UCI",
  "DIAS_PERM", "QT_DIARIAS",
  "DIAR_ACOM", "UTI_MES_TO",
  "UTI_INT_TO", "HOMONIMO",
  "VINCPREV", "CBOR", "CNAER",
  "INFEHOSP", paste0("TPDISEC", 1:9)
)

vars_descontinuadas <- dic[
  !is.na(descripcion) &
    grepl(
      "descontinuado",
      descripcion,
      ignore.case = TRUE
    ),
  variable
]

decisiones <- merge(
  dic,
  inventario,
  by = "variable",
  all.x = TRUE
)

decisiones[
  ,
  decision_modelado := fcase(
    
    variable == "VAL_TOT",
    "Objetivo",
    
    variable %chin% vars_monetarias,
    "Excluir: proxy monetario directo",
    
    variable == "N_AIH",
    "Solo agrupacion de registros",
    
    variable %chin% vars_ids,
    "Identificador: no usar como predictor",
    
    variable %chin% vars_descontinuadas,
    "Campo descontinuado: excluir",
    
    variable %chin% vars_derivar,
    "Usar para construir variables derivadas",
    
    variable %chin% vars_sensibilidad,
    "Escenario ampliado: evaluar posible proxy tarifario",
    
    variable %chin% vars_base_raw,
    "Candidata para modelo principal",
    
    default =
      "Conservar para auditoria o analisis descriptivo"
    
  )
]


# 24. DICCIONARIO DE VARIABLES DERIVADAS ---------------------

dic_derivadas <- data.table(
  
  variable = c(
    "IDADE_ANOS_MODEL",
    "GRUPO_EDAD_MODEL",
    "SEXO_DESC_MODEL",
    "RACA_COR_DESC_MODEL",
    "REGION_BR_MODEL",
    "FLAG_FUERA_MUNICIPIO_MODEL",
    "N_DIAG_SECUNDARIOS_MODEL",
    "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
    "N_CAPITULOS_SECUNDARIOS_MODEL",
    "DIAS_PERM_MODEL",
    "UTI_MES_TO_MODEL",
    "PROC_SOLIC_PREF4_MODEL",
    "PROC_REA_PREF4_MODEL"
  ),
  
  descripcion = c(
    "Edad homogeneizada a años",
    "Grupo de edad",
    "Sexo decodificado",
    "Raza o color decodificado",
    "Region geografica de Brasil",
    "Internacion fuera del municipio de residencia",
    "Numero de diagnosticos secundarios",
    "Capitulo del primer diagnostico secundario",
    "Numero de capitulos secundarios distintos",
    "Dias de permanencia",
    "Dias totales de UCI",
    "Prefijo de cuatro caracteres del procedimiento solicitado",
    "Prefijo de cuatro caracteres del procedimiento realizado"
  )
  
)


# 25. RESUMEN DE FALTANTES ------------------------------------

resumen_faltantes <- rbindlist(
  list(
    auditoria_principal,
    auditoria_ampliada
  ),
  fill = TRUE
)

setorder(
  resumen_faltantes,
  escenario,
  -faltantes_pct
)


# 26. RESUMEN GENERAL -----------------------------------------

resumen <- data.table(
  
  escenario = c("Principal", "Ampliado"),
  
  registros = c(
    nrow(base_principal),
    nrow(base_ampliada)
  ),
  
  columnas = c(
    ncol(base_principal),
    ncol(base_ampliada)
  ),
  
  predictores = c(
    length(pred_principal),
    length(pred_ampliado)
  ),
  
  grupos_AIH = uniqueN(base$GRUPO_SPLIT),
  
  costo_cero = sum(
    base$VAL_TOT_MODEL == 0
  ),
  
  costo_medio = mean(base$VAL_TOT_MODEL),
  
  costo_mediano = median(base$VAL_TOT_MODEL)
  
)


# 27. GUARDAR RESULTADOS --------------------------------------

saveRDS(
  base_principal,
  "data/processed/base_modelado_n18_principal.rds",
  compress = "gzip"
)

saveRDS(
  base_ampliada,
  "data/processed/base_modelado_n18_ampliado.rds",
  compress = "gzip"
)

fwrite(
  inventario,
  "data/metadata/inventario_variables_06.csv",
  bom = TRUE
)

fwrite(
  decisiones,
  "data/metadata/decision_variables_06.csv",
  bom = TRUE
)

fwrite(
  dic_derivadas,
  "data/metadata/diccionario_derivadas_06.csv",
  bom = TRUE
)

fwrite(
  auditoria_principal,
  "data/metadata/variables_modelo_principal_06.csv",
  bom = TRUE
)

fwrite(
  auditoria_ampliada,
  "data/metadata/variables_modelo_ampliado_06.csv",
  bom = TRUE
)

fwrite(
  resumen_faltantes,
  "data/metadata/resumen_faltantes_modelado_06.csv",
  bom = TRUE
)

fwrite(
  resumen,
  "data/metadata/resumen_base_modelado_06.csv",
  bom = TRUE
)

fwrite(
  grupos_repetidos,
  "data/metadata/grupos_aih_repetidos_06.csv",
  bom = TRUE
)


# 28. INFORME FINAL -------------------------------------------

cat("\n============================================\n")
cat("SCRIPT 06 FINALIZADO\n")
cat("============================================\n")

cat("\nREGISTROS ORIGINALES:", n_original, "\n")
cat("REGISTROS MODELABLES:", nrow(base), "\n")

cat(
  "PREDICTORES PRINCIPALES:",
  length(pred_principal),
  "\n"
)

cat(
  "PREDICTORES AMPLIADOS:",
  length(pred_ampliado),
  "\n"
)

cat(
  "GRUPOS AIH:",
  uniqueN(base$GRUPO_SPLIT),
  "\n"
)

cat(
  "GRUPOS AIH REPETIDOS:",
  nrow(grupos_repetidos),
  "\n"
)

cat(
  "COSTOS CERO CONSERVADOS:",
  sum(base$VAL_TOT_MODEL == 0),
  "\n"
)

cat("\nRESUMEN:\n")
print(resumen)

cat("\nPREDICTORES PRINCIPALES:\n")
print(pred_principal)

cat("\nPREDICTORES AMPLIADOS:\n")
print(pred_ampliado)

cat("\n============================================\n")
cat("BASES DE MODELAMIENTO GENERADAS\n")
cat("============================================\n")
