
# ============================================================
# TALLER 3 - SCRIPT 09
# CONCILIACION DE AIH E IDENTIFICADORES
# ============================================================

library(data.table)

base <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(base)

# 1. NORMALIZAR IDENTIFICADORES ------------------------------

base[, ID_AIH_LIMPIO := trimws(
  as.character(N_AIH)
)]

base[
  ID_AIH_LIMPIO == "",
  ID_AIH_LIMPIO := NA_character_
]

base[, IDENT_LIMPIO := trimws(
  as.character(IDENT)
)]

base[, COBRANCA_LIMPIO := trimws(
  as.character(COBRANCA)
)]

base[, COBRANCA_LIMPIO := fifelse(
  !is.na(COBRANCA_LIMPIO) &
    grepl("^[0-9]+$", COBRANCA_LIMPIO),
  sprintf(
    "%02d",
    as.integer(COBRANCA_LIMPIO)
  ),
  COBRANCA_LIMPIO
)]

# 2. RESUMEN DE IDENTIFICADORES ------------------------------

cat("\n========== IDENTIFICADORES ==========\n")

cat("Registros:", nrow(base), "\n")

cat(
  "Identificadores distintos no faltantes:",
  uniqueN(
    base$ID_AIH_LIMPIO,
    na.rm = TRUE
  ),
  "\n"
)

cat(
  "Identificadores faltantes:",
  sum(is.na(base$ID_AIH_LIMPIO)),
  "\n"
)

# 3. LOCALIZAR REGISTROS SIN N_AIH ----------------------------

sin_aih <- base[
  is.na(ID_AIH_LIMPIO)
]

columnas <- intersect(
  c(
    "IDENT",
    "COBRANCA",
    "DIAG_PRINC",
    "VAL_TOT",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "CNES",
    "source",
    "UF_ARCHIVO",
    "ANO_ARCHIVO",
    "MES_ARCHIVO"
  ),
  names(base)
)

cat("\n========== REGISTROS SIN N_AIH ==========\n")

print(
  sin_aih[, ..columnas]
)

# 4. CONCILIAR COBRANCA 21-28 -------------------------------

codigos <- sprintf("%02d", 21:28)

base_perm <- base[
  COBRANCA_LIMPIO %chin% codigos
]

cat("\n========== CONCILIACION PERMANENCIA ==========\n")

cat(
  "Registros COBRANCA 21-28:",
  nrow(base_perm),
  "\n"
)

cat(
  "Registros con N_AIH faltante:",
  sum(is.na(base_perm$ID_AIH_LIMPIO)),
  "\n"
)

print(
  base_perm[
    ,
    .(
      registros = .N,
      identificadores_validos = uniqueN(
        ID_AIH_LIMPIO,
        na.rm = TRUE
      ),
      identificadores_faltantes = sum(
        is.na(ID_AIH_LIMPIO)
      )
    ),
    by = COBRANCA_LIMPIO
  ][order(COBRANCA_LIMPIO)]
)

# 5. IDENTIFICAR AIH REPETIDAS -------------------------------

repetidas <- base[
  !is.na(ID_AIH_LIMPIO),
  .(registros = .N),
  by = ID_AIH_LIMPIO
][registros > 1]

cat("\n========== AIH REPETIDAS ==========\n")

print(repetidas)

if (nrow(repetidas) > 0) {
  
  detalle <- base[
    ID_AIH_LIMPIO %chin% repetidas$ID_AIH_LIMPIO
  ]
  
  print(
    detalle[
      ,
      intersect(
        c(
          "N_AIH",
          "IDENT",
          "COBRANCA",
          "DT_INTER",
          "DT_SAIDA",
          "VAL_TOT",
          "source"
        ),
        names(detalle)
      ),
      with = FALSE
    ]
  )
  
} else {
  
  detalle <- data.table()
  
}

# 6. RESUMEN POR IDENT ---------------------------------------

cat("\n========== IDENT ==========\n")

print(
  base[
    ,
    .(
      registros = .N,
      AIH_validas = uniqueN(
        ID_AIH_LIMPIO,
        na.rm = TRUE
      )
    ),
    by = IDENT_LIMPIO
  ]
)

# 7. GUARDAR INFORMES -----------------------------------------

dir.create(
  "data/metadata",
  recursive = TRUE,
  showWarnings = FALSE
)

fwrite(
  sin_aih,
  "data/metadata/09_registros_sin_aih.csv",
  bom = TRUE
)

fwrite(
  repetidas,
  "data/metadata/09_aih_repetidas.csv",
  bom = TRUE
)

fwrite(
  detalle,
  "data/metadata/09_detalle_aih_repetidas.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 09 COMPLETADO\n")
cat("============================================\n")



















library(data.table)

cat("\n========== ARCHIVOS DE MODELAMIENTO ==========\n")

archivos <- list.files(
  "data/processed",
  pattern = "\\.rds$",
  recursive = TRUE,
  full.names = TRUE
)

informacion <- data.table(
  archivo = archivos,
  nombre = basename(archivos),
  MB = round(
    file.info(archivos)$size / 1024^2,
    3
  )
)

print(
  informacion[
    grepl(
      "model|principal|ampliado",
      nombre,
      ignore.case = TRUE
    )
  ]
)

cat("\n========== SCRIPTS DISPONIBLES ==========\n")

print(
  list.files(
    "R",
    pattern = "\\.R$",
    full.names = TRUE
  )
)

cat("\n========== PAQUETES ==========\n")

paquetes <- c(
  "data.table",
  "dplyr",
  "ggplot2",
  "ranger",
  "xgboost",
  "shapviz",
  "glmnet",
  "renv"
)

print(
  data.table(
    paquete = paquetes,
    instalado = vapply(
      paquetes,
      requireNamespace,
      quietly = TRUE,
      FUN.VALUE = logical(1)
    )
  )
)






# ============================================================
# TALLER 3 - DIAGNOSTICO DEFINITIVO PARA MODELAMIENTO
# ============================================================

library(data.table)

# 1. CARGAR BASES --------------------------------------------

ruta_principal <- "data/processed/base_modelado_n18_principal.rds"

ruta_ampliada <- "data/processed/base_modelado_n18_ampliado.rds"

stopifnot(
  file.exists(ruta_principal),
  file.exists(ruta_ampliada)
)

principal <- readRDS(ruta_principal)
ampliado <- readRDS(ruta_ampliada)

setDT(principal)
setDT(ampliado)

# 2. DIMENSIONES ---------------------------------------------

cat("\n========== DIMENSIONES ==========\n")

cat(
  "Principal:",
  nrow(principal), "filas y",
  ncol(principal), "columnas\n"
)

cat(
  "Ampliado:",
  nrow(ampliado), "filas y",
  ncol(ampliado), "columnas\n"
)

# 3. VARIABLES DISPONIBLES -----------------------------------

cat("\n========== COLUMNAS PRINCIPALES ==========\n")

print(names(principal))

cat("\n========== COLUMNAS AMPLIADAS ==========\n")

print(names(ampliado))

# 4. VARIABLES OBJETIVO --------------------------------------

cat("\n========== VARIABLES VAL_TOT ==========\n")

print(
  grep(
    "VAL_TOT",
    names(principal),
    value = TRUE
  )
)

for (v in grep(
  "VAL_TOT",
  names(principal),
  value = TRUE
)) {
  
  cat("\nVariable:", v, "\n")
  cat("Clase:", class(principal[[v]]), "\n")
  
  print(
    summary(
      suppressWarnings(
        as.numeric(as.character(principal[[v]]))
      )
    )
  )
}

# 5. VARIABLES MONETARIAS QUE PODRIAN GENERAR FUGA ----------

cat("\n========== POSIBLES PROXIES MONETARIOS ==========\n")

monetarias <- grep(
  "^VAL_|^US_",
  names(principal),
  value = TRUE
)

print(monetarias)

# 6. IDENTIFICADORES Y GRUPOS --------------------------------

cat("\n========== IDENTIFICADORES ==========\n")

ids <- intersect(
  c(
    "N_AIH",
    "ID_AIH",
    "GRUPO_SPLIT",
    "FLAG_DUPLICADO_EXACTO"
  ),
  names(principal)
)

print(ids)

if ("N_AIH" %in% names(principal)) {
  
  cat(
    "AIH distintas:",
    uniqueN(principal$N_AIH),
    "\n"
  )
  
  cat(
    "AIH repetidas:",
    principal[
      ,
      .N,
      by = N_AIH
    ][N > 1, .N],
    "\n"
  )
  
}

if ("GRUPO_SPLIT" %in% names(principal)) {
  
  cat(
    "Grupos distintos:",
    uniqueN(principal$GRUPO_SPLIT),
    "\n"
  )
  
  cat(
    "Grupos repetidos:",
    principal[
      ,
      .N,
      by = GRUPO_SPLIT
    ][N > 1, .N],
    "\n"
  )
  
}

# 7. FALTANTES DE LAS VARIABLES ------------------------------

cat("\n========== FALTANTES ==========\n")

faltantes <- data.table(
  variable = names(principal),
  faltantes = vapply(
    principal,
    function(x) sum(is.na(x)),
    numeric(1)
  )
)

faltantes[
  ,
  porcentaje := round(
    faltantes / nrow(principal) * 100,
    3
  )
]

print(
  faltantes[
    porcentaje > 0
  ][order(-porcentaje)]
)

# 8. CLASES DE VARIABLES -------------------------------------

cat("\n========== CLASES ==========\n")

clases <- data.table(
  variable = names(principal),
  clase = vapply(
    principal,
    function(x) class(x)[1],
    character(1)
  ),
  valores_distintos = vapply(
    principal,
    function(x) uniqueN(x),
    numeric(1)
  )
)

print(clases)

# 9. COMPARAR BASES ------------------------------------------

cat("\n========== COMPARACION DE BASES ==========\n")

cat(
  "Columnas exclusivas de principal:\n"
)

print(
  setdiff(
    names(principal),
    names(ampliado)
  )
)

cat(
  "Columnas exclusivas de ampliado:\n"
)

print(
  setdiff(
    names(ampliado),
    names(principal)
  )
)

# 10. FINAL --------------------------------------------------

cat("\n============================================\n")
cat("DIAGNOSTICO COMPLETADO\n")
cat("============================================\n")
