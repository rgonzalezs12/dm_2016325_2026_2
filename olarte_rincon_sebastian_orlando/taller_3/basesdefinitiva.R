
# ============================================================
# TALLER 3 - SCRIPT 14
# CONSTRUCCION DE BASES DEFINITIVAS DE MODELAMIENTO
# SIH-RD | N18 | BRASIL 2024-2025
# PREDICCION DEL COSTO DESDE EL INGRESO
# ============================================================

library(data.table)

set.seed(2026)

# ============================================================
# 1. CARGAR BASE
# ============================================================

ruta <- "data/processed/base_modelado_n18_ampliado.rds"

datos <- readRDS(ruta)

setDT(datos)

cat("\n========== DIMENSIONES ORIGINALES ==========\n")

cat("Registros:", nrow(datos), "\n")
cat("Variables:", ncol(datos), "\n")

# ============================================================
# 2. VALIDAR VARIABLES OBLIGATORIAS
# ============================================================

obligatorias <- c(
  "VAL_TOT",
  "ANIO_INTER_MODEL",
  "GRUPO_SPLIT",
  "ID_REGISTRO"
)

faltantes <- setdiff(
  obligatorias,
  names(datos)
)

if (length(faltantes) > 0) {
  stop(
    paste(
      "Faltan variables obligatorias:",
      paste(faltantes, collapse = ", ")
    )
  )
}

# ============================================================
# 3. NORMALIZAR VARIABLES
# ============================================================

datos[
  ,
  VAL_TOT := suppressWarnings(
    as.numeric(as.character(VAL_TOT))
  )
]

datos[
  ,
  ANIO_INTER_MODEL := suppressWarnings(
    as.integer(as.character(ANIO_INTER_MODEL))
  )
]

datos[
  ,
  GRUPO_SPLIT := as.character(GRUPO_SPLIT)
]

# Verificar valores del objetivo

cat("\n========== AUDITORIA DEL OBJETIVO ==========\n")

cat("Costos faltantes:", sum(is.na(datos$VAL_TOT)), "\n")

cat(
  "Costos negativos:",
  sum(datos$VAL_TOT < 0, na.rm = TRUE),
  "\n"
)

cat(
  "Costos iguales a cero:",
  sum(datos$VAL_TOT == 0, na.rm = TRUE),
  "\n"
)

if (any(datos$VAL_TOT < 0, na.rm = TRUE)) {
  stop("Hay costos negativos. Revisar antes de continuar.")
}

# No eliminar costos cero: son observaciones válidas
# según la auditoría anterior.

datos <- datos[
  !is.na(VAL_TOT)
]

# ============================================================
# 4. REVISAR EDADES EXTREMAS
# ============================================================

if ("IDADE_ANOS_MODEL" %in% names(datos)) {
  
  datos[
    ,
    IDADE_ANOS_MODEL := suppressWarnings(
      as.numeric(as.character(IDADE_ANOS_MODEL))
    )
  ]
  
  # No eliminar el registro.
  # Marcar la edad extrema como faltante para modelar.
  
  datos[
    IDADE_ANOS_MODEL > 120,
    IDADE_ANOS_MODEL := NA_real_
  ]
  
}

# ============================================================
# 5. CREAR PARTICION TEMPORAL
# ============================================================

datos[
  ,
  PARTICION := fcase(
    ANIO_INTER_MODEL == 2024,
    "ENTRENAMIENTO",
    
    ANIO_INTER_MODEL == 2025,
    "PRUEBA",
    
    default = "EXCLUIR"
  )
]

cat("\n========== PARTICION INICIAL ==========\n")

print(
  datos[
    ,
    .(
      registros = .N,
      AIH = uniqueN(GRUPO_SPLIT)
    ),
    by = PARTICION
  ]
)

# ============================================================
# 6. EVITAR FUGA DE INFORMACION ENTRE GRUPOS AIH
# ============================================================

grupos_entrenamiento <- unique(
  datos[
    PARTICION == "ENTRENAMIENTO",
    GRUPO_SPLIT
  ]
)

grupos_prueba <- unique(
  datos[
    PARTICION == "PRUEBA",
    GRUPO_SPLIT
  ]
)

grupos_solapados <- intersect(
  grupos_entrenamiento,
  grupos_prueba
)

cat(
  "\nGrupos presentes en ambos años:",
  length(grupos_solapados),
  "\n"
)

# Si una AIH aparece en ambos años,
# se conserva en prueba y se retira de entrenamiento.

if (length(grupos_solapados) > 0) {
  
  datos <- datos[
    !(
      PARTICION == "ENTRENAMIENTO" &
        GRUPO_SPLIT %chin% grupos_solapados
    )
  ]
  
}

# Confirmar ausencia de solapamiento

grupos_entrenamiento <- unique(
  datos[
    PARTICION == "ENTRENAMIENTO",
    GRUPO_SPLIT
  ]
)

grupos_prueba <- unique(
  datos[
    PARTICION == "PRUEBA",
    GRUPO_SPLIT
  ]
)

solapamiento_final <- intersect(
  grupos_entrenamiento,
  grupos_prueba
)

stopifnot(length(solapamiento_final) == 0)

# ============================================================
# 7. DEFINIR PREDICTORES DEL MODELO BASE
# ============================================================

pred_base <- c(
  
  "IDADE_ANOS_MODEL",
  "FLAG_EDAD_EXTREMA_MODEL",
  
  "UF_ARCHIVO_MODEL",
  "REGION_BR_MODEL",
  
  "MES_INTER_MODEL",
  "DIA_SEMANA_INTER_MODEL",
  "FLAG_FIN_SEMANA_MODEL",
  
  "FLAG_FUERA_MUNICIPIO_MODEL",
  
  "ESPEC_COD_MODEL",
  "CAR_INT_COD_MODEL",
  
  "NAT_JUR_COD_MODEL",
  "GESTAO_COD_MODEL",
  "GESTOR_TP_COD_MODEL",
  
  "SUBTIPO_N18_MODEL"
  
)

# ============================================================
# 8. VARIABLES DEMOGRAFICAS ADICIONALES
# ============================================================

pred_demograficos <- c(
  
  "SEXO_DESC_MODEL",
  "RACA_COR_DESC_MODEL",
  "NACIONAL_COD_MODEL",
  "ETNIA_COD_MODEL"
  
)

# ============================================================
# 9. PROCEDIMIENTO SOLICITADO
# ============================================================

pred_solicitado <- c(
  "PROC_SOLIC_PREF4_MODEL"
)

# ============================================================
# 10. COMPROBAR DISPONIBILIDAD
# ============================================================

cat("\n========== VARIABLES BASE ==========\n")

print(
  data.table(
    variable = pred_base,
    disponible = pred_base %in% names(datos)
  )
)

cat("\n========== VARIABLES DEMOGRAFICAS ==========\n")

print(
  data.table(
    variable = pred_demograficos,
    disponible = pred_demograficos %in% names(datos)
  )
)

cat("\n========== PROCEDIMIENTO SOLICITADO ==========\n")

print(
  data.table(
    variable = pred_solicitado,
    disponible = pred_solicitado %in% names(datos)
  )
)

pred_base_ok <- intersect(
  pred_base,
  names(datos)
)

pred_demo_ok <- intersect(
  pred_demograficos,
  names(datos)
)

pred_solicitado_ok <- intersect(
  pred_solicitado,
  names(datos)
)

if (length(pred_base_ok) < 8) {
  stop("Hay menos de ocho predictores base disponibles.")
}

# ============================================================
# 11. VARIABLES QUE SE EXCLUYEN POR FUGA
# ============================================================

pred_excluidos <- c(
  
  "MORTE_DESC_MODEL",
  
  "DIAS_PERM_MODEL",
  "QT_DIARIAS_MODEL",
  "DIAR_ACOM_MODEL",
  
  "UTI_MES_TO_MODEL",
  "UTI_INT_TO_MODEL",
  
  "MARCA_UTI_COD_MODEL",
  "MARCA_UCI_COD_MODEL",
  
  "PROC_REA_PREF4_MODEL",
  
  "IDENT_DESC_MODEL",
  "COBRANCA_COD_MODEL",
  
  "FLAG_DIAG_SECUNDARIO_MODEL",
  "N_DIAG_SECUNDARIOS_MODEL",
  "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
  "N_CAPITULOS_SECUNDARIOS_MODEL"
  
)

pred_excluidos_ok <- intersect(
  pred_excluidos,
  names(datos)
)

# ============================================================
# 12. FUNCION PARA CONSTRUIR LAS BASES
# ============================================================

crear_base_modelo <- function(
    variables,
    nombre_archivo,
    nombre_escenario
) {
  
  variables <- intersect(
    variables,
    names(datos)
  )
  
  columnas <- unique(
    c(
      "ID_REGISTRO",
      "GRUPO_SPLIT",
      "PARTICION",
      "ANIO_INTER_MODEL",
      "MES_INTER_MODEL",
      "VAL_TOT",
      variables
    )
  )
  
  columnas <- intersect(
    columnas,
    names(datos)
  )
  
  salida <- copy(
    datos[
      PARTICION %chin% c(
        "ENTRENAMIENTO",
        "PRUEBA"
      ),
      ..columnas
    ]
  )
  
  # Transformacion logaritmica del costo.
  # El objetivo original VAL_TOT se conserva.
  
  salida[
    ,
    Y_LOG := log1p(VAL_TOT)
  ]
  
  saveRDS(
    salida,
    nombre_archivo,
    compress = "gzip"
  )
  
  cat("\nBASE GENERADA:", nombre_escenario, "\n")
  
  cat("Registros:", nrow(salida), "\n")
  
  cat("Predictores:", length(variables), "\n")
  
  cat(
    "Entrenamiento:",
    sum(salida$PARTICION == "ENTRENAMIENTO"),
    "\n"
  )
  
  cat(
    "Prueba:",
    sum(salida$PARTICION == "PRUEBA"),
    "\n"
  )
  
  return(salida)
  
}

# ============================================================
# 13. MODELO BASE
# ============================================================

base_admision <- crear_base_modelo(
  
  variables = pred_base_ok,
  
  nombre_archivo =
    "data/processed/base_modelo_admision.rds",
  
  nombre_escenario =
    "ADMISION BASE"
  
)

# ============================================================
# 14. MODELO CON INFORMACION DEMOGRAFICA
# ============================================================

base_demografica <- crear_base_modelo(
  
  variables = c(
    pred_base_ok,
    pred_demo_ok
  ),
  
  nombre_archivo =
    "data/processed/base_modelo_admision_demografico.rds",
  
  nombre_escenario =
    "ADMISION + DEMOGRAFIA"
  
)

# ============================================================
# 15. MODELO CON PROCEDIMIENTO SOLICITADO
# ============================================================

if (length(pred_solicitado_ok) > 0) {
  
  base_solicitado <- crear_base_modelo(
    
    variables = c(
      pred_base_ok,
      pred_demo_ok,
      pred_solicitado_ok
    ),
    
    nombre_archivo =
      "data/processed/base_modelo_admision_solicitado.rds",
    
    nombre_escenario =
      "ADMISION + DEMOGRAFIA + SOLICITUD"
    
  )
  
} else {
  
  cat(
    "\nNo se genero el escenario con procedimiento solicitado:",
    "variable no disponible.\n"
  )
  
}

# ============================================================
# 16. AUDITORIA DE VARIABLES
# ============================================================

auditoria_variables <- rbindlist(
  list(
    
    data.table(
      variable = pred_base,
      escenario = "BASE",
      decision = ifelse(
        pred_base %in% names(datos),
        "INCLUIR",
        "NO DISPONIBLE"
      ),
      motivo = "Informacion clinica o administrativa de ingreso"
    ),
    
    data.table(
      variable = pred_demograficos,
      escenario = "DEMOGRAFICO",
      decision = ifelse(
        pred_demograficos %in% names(datos),
        "INCLUIR",
        "NO DISPONIBLE"
      ),
      motivo = "Variables demograficas; evaluar equidad"
    ),
    
    data.table(
      variable = pred_solicitado,
      escenario = "SOLICITADO",
      decision = ifelse(
        pred_solicitado %in% names(datos),
        "INCLUIR CONDICIONAL",
        "NO DISPONIBLE"
      ),
      motivo = "Solo si se conoce en el momento de prediccion"
    ),
    
    data.table(
      variable = pred_excluidos_ok,
      escenario = "EXCLUIDO",
      decision = "EXCLUIR",
      motivo = "Informacion posterior al ingreso o potencial fuga"
    )
    
  ),
  use.names = TRUE,
  fill = TRUE
)

dir.create(
  "outputs",
  showWarnings = FALSE
)

fwrite(
  auditoria_variables,
  "outputs/14_auditoria_variables_modelo.csv",
  bom = TRUE
)

# ============================================================
# 17. RESUMEN DE PARTICIONES
# ============================================================

resumen_particiones <- datos[
  PARTICION %chin% c(
    "ENTRENAMIENTO",
    "PRUEBA"
  ),
  .(
    registros = .N,
    AIH_unicas = uniqueN(GRUPO_SPLIT),
    costo_medio = mean(VAL_TOT),
    costo_mediano = median(VAL_TOT),
    costo_minimo = min(VAL_TOT),
    costo_maximo = max(VAL_TOT),
    costos_cero = sum(VAL_TOT == 0)
  ),
  by = PARTICION
]

print(resumen_particiones)

fwrite(
  resumen_particiones,
  "outputs/14_resumen_particiones.csv",
  bom = TRUE
)

# ============================================================
# 18. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 14 FINALIZADO\n")
cat("============================================\n")

cat(
  "Registros modelables:",
  nrow(datos[PARTICION %chin% c("ENTRENAMIENTO", "PRUEBA")]),
  "\n"
)

cat(
  "Predictores base:",
  length(pred_base_ok),
  "\n"
)

cat(
  "Variables demograficas adicionales:",
  length(pred_demo_ok),
  "\n"
)

cat(
  "Variables de procedimiento solicitado:",
  length(pred_solicitado_ok),
  "\n"
)

cat(
  "Grupos AIH compartidos entre particiones:",
  length(solapamiento_final),
  "\n"
)

cat("\nBASES GENERADAS EN data/processed\n")
cat("INFORMES GENERADOS EN outputs\n")

cat("\n============================================\n")








# ============================================================
# TALLER 3 - SCRIPT 14.1
# AUDITORIA DE REGISTROS EXCLUIDOS DE LA PARTICION TEMPORAL
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR BASE ORIGINAL DE MODELAMIENTO

datos <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(datos)

# 2. NORMALIZAR AÑO

datos[
  ,
  ANIO_DIAGNOSTICO := suppressWarnings(
    as.integer(as.character(ANIO_INTER_MODEL))
  )
]

# 3. RECONSTRUIR PARTICION

datos[
  ,
  PARTICION_DIAGNOSTICO := fcase(
    ANIO_DIAGNOSTICO == 2024L,
    "ENTRENAMIENTO",
    
    ANIO_DIAGNOSTICO == 2025L,
    "PRUEBA",
    
    default = "EXCLUIR"
  )
]

# 4. RESUMEN GENERAL

cat("\n============================================\n")
cat("AUDITORIA DE PARTICION TEMPORAL\n")
cat("============================================\n")

print(
  datos[
    ,
    .(
      registros = .N,
      AIH_unicas = uniqueN(GRUPO_SPLIT),
      anio_faltante = sum(is.na(ANIO_DIAGNOSTICO))
    ),
    by = PARTICION_DIAGNOSTICO
  ]
)

# 5. DISTRIBUCION DE AÑOS

cat("\n========== DISTRIBUCION DE ANIOS ==========\n")

print(
  datos[
    ,
    .N,
    by = .(ANIO_DIAGNOSTICO)
  ][order(ANIO_DIAGNOSTICO)]
)

# 6. IDENTIFICAR REGISTROS EXCLUIDOS

excluidos <- datos[
  PARTICION_DIAGNOSTICO == "EXCLUIR"
]

cat("\n========== REGISTROS EXCLUIDOS ==========\n")

cat("Total:", nrow(excluidos), "\n")

# 7. EXAMINAR VARIABLES DE FECHA Y PROCEDENCIA

campos_revision <- intersect(
  c(
    "ID_REGISTRO",
    "N_AIH",
    "GRUPO_SPLIT",
    "ANIO_INTER_MODEL",
    "ANIO_DIAGNOSTICO",
    "ANO_ARCHIVO",
    "ANIO_ARCHIVO",
    "MES_ARCHIVO",
    "UF_ARCHIVO",
    "DT_INTER",
    "DT_SAIDA",
    "IDENT",
    "COBRANCA",
    "VAL_TOT",
    "source"
  ),
  names(excluidos)
)

cat("\n========== PRIMEROS 30 EXCLUIDOS ==========\n")

print(
  head(
    excluidos[, ..campos_revision],
    30
  )
)

# 8. DISTRIBUCION POR AÑO DE ARCHIVO

for (v in c(
  "ANO_ARCHIVO",
  "ANIO_ARCHIVO",
  "MES_ARCHIVO",
  "IDENT",
  "COBRANCA",
  "UF_ARCHIVO"
)) {
  
  if (v %in% names(excluidos)) {
    
    cat("\n========== DISTRIBUCION:", v, "==========\n")
    
    print(
      excluidos[
        ,
        .N,
        by = c(v)
      ][order(-N)][1:min(20, .N)]
    )
    
  }
  
}

# 9. COMPROBAR AÑO REAL DE LA FECHA DE INGRESO

if ("DT_INTER" %in% names(excluidos)) {
  
  fecha_ingreso <- as.Date(
    as.character(excluidos$DT_INTER),
    format = "%Y%m%d"
  )
  
  resumen_fecha <- data.table(
    fecha = fecha_ingreso
  )
  
  resumen_fecha[
    ,
    anio_fecha := format(fecha, "%Y")
  ]
  
  cat("\n========== AÑO DE FECHA DE INGRESO ==========\n")
  
  print(
    resumen_fecha[
      ,
      .N,
      by = anio_fecha
    ][order(anio_fecha)]
  )
  
}

# 10. RESUMEN DE COSTOS EXCLUIDOS

cat("\n========== COSTOS EXCLUIDOS ==========\n")

print(
  excluidos[
    ,
    .(
      registros = .N,
      costo_total = sum(VAL_TOT, na.rm = TRUE),
      costo_medio = mean(VAL_TOT, na.rm = TRUE),
      costo_mediano = median(VAL_TOT, na.rm = TRUE),
      minimo = min(VAL_TOT, na.rm = TRUE),
      maximo = max(VAL_TOT, na.rm = TRUE)
    )
  ]
)

# 11. GUARDAR RESULTADOS

dir.create(
  "outputs",
  showWarnings = FALSE,
  recursive = TRUE
)

fwrite(
  excluidos[, ..campos_revision],
  "outputs/14_1_registros_excluidos.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 14.1 FINALIZADO\n")
cat("============================================\n")














# ============================================================
# TALLER 3 - SCRIPT 14.2 CORREGIDO
# AUDITORIA DE PROCEDENCIA DE REGISTROS 2023
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR BASES ---------------------------------------------

modelo <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

base_original <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(modelo)
setDT(base_original)

cat("\n========== DIMENSIONES ==========\n")

cat("Modelo:", nrow(modelo), "\n")
cat("Original:", nrow(base_original), "\n")

if (nrow(modelo) != nrow(base_original)) {
  stop("Las bases tienen diferente cantidad de registros.")
}

# 2. IDENTIFICAR VARIABLES DE IDENTIFICACION ------------------

cat("\n========== VARIABLES DISPONIBLES ==========\n")

cat("\nModelo:\n")
print(names(modelo))

cat("\nBase original:\n")
print(names(base_original))

# 3. COMPROBAR IDENTIFICADORES -------------------------------

normalizar <- function(x) {
  x <- trimws(as.character(x))
  x[x == ""] <- NA_character_
  x
}

pares_id <- list(
  c("GRUPO_SPLIT", "N_AIH"),
  c("GRUPO_SPLIT", "ID_AIH_AUD"),
  c("GRUPO_SPLIT", "ID_AIH_LIMPIO"),
  c("ID_AIH_AUD", "N_AIH"),
  c("ID_AIH_LIMPIO", "N_AIH"),
  c("N_AIH", "N_AIH")
)

coincidencias <- list()

for (p in pares_id) {
  
  if (
    p[1] %in% names(modelo) &&
    p[2] %in% names(base_original)
  ) {
    
    iguales <- identical(
      normalizar(modelo[[p[1]]]),
      normalizar(base_original[[p[2]]])
    )
    
    coincidencias[[length(coincidencias) + 1]] <-
      data.table(
        variable_modelo = p[1],
        variable_original = p[2],
        coincide = iguales
      )
  }
}

if (length(coincidencias) > 0) {
  
  diagnostico_id <- rbindlist(coincidencias)
  
  print(diagnostico_id)
  
} else {
  
  diagnostico_id <- data.table()
  
}

# 4. VALIDAR COSTOS -------------------------------------------

if (
  !all(c("VAL_TOT") %in% names(modelo)) ||
  !all(c("VAL_TOT") %in% names(base_original))
) {
  stop("No se encuentra VAL_TOT en ambas bases.")
}

costo_modelo <- as.numeric(modelo$VAL_TOT)
costo_original <- as.numeric(base_original$VAL_TOT)

costos_iguales <- all(
  (is.na(costo_modelo) & is.na(costo_original)) |
    (
      !is.na(costo_modelo) &
        !is.na(costo_original) &
        abs(costo_modelo - costo_original) < 1e-8
    )
)

cat("\nCostos coincidentes:", costos_iguales, "\n")

# 5. COMPROBAR ALINEACION -------------------------------------

if (
  nrow(diagnostico_id) == 0 ||
  !any(diagnostico_id$coincide) ||
  !costos_iguales
) {
  
  cat("\nNO SE PUEDE CONFIRMAR LA ALINEACION.\n")
  
  cat("\nVariables comunes:\n")
  print(intersect(names(modelo), names(base_original)))
  
  stop(
    "No se asignaron identificadores. Revisar diagnostico."
  )
  
}

if (
  anyNA(modelo$ID_REGISTRO) ||
  anyDuplicated(modelo$ID_REGISTRO)
) {
  stop("ID_REGISTRO tiene faltantes o duplicados.")
}

# 6. RECONSTRUIR IDENTIFICADOR -------------------------------

base_original[
  ,
  ID_REGISTRO := modelo$ID_REGISTRO
]

# Incorporar año de ingreso validado desde el modelo.

base_original[
  ,
  ANIO_INTER_MODEL_AUD :=
    as.integer(modelo$ANIO_INTER_MODEL)
]

cat("\nALINEACION CONFIRMADA.\n")
cat("ID_REGISTRO reconstruido correctamente.\n")

# 7. IDENTIFICAR REGISTROS DE 2023 ----------------------------

registros_2023 <- base_original[
  ANIO_INTER_MODEL_AUD == 2023L
]

cat("\n========== REGISTROS DE 2023 ==========\n")

cat("Total:", nrow(registros_2023), "\n")

cat(
  "AIH distintas:",
  uniqueN(registros_2023$N_AIH),
  "\n"
)

cat(
  "Costo total:",
  sum(as.numeric(registros_2023$VAL_TOT), na.rm = TRUE),
  "\n"
)

# 8. PROCEDENCIA DE LOS REGISTROS -----------------------------

campos_procedencia <- intersect(
  c(
    "ANO_ARCHIVO",
    "MES_ARCHIVO",
    "UF_ARCHIVO"
  ),
  names(registros_2023)
)

if (length(campos_procedencia) > 0) {
  
  resumen_procedencia <- registros_2023[
    ,
    .(
      registros = .N,
      AIH_unicas = uniqueN(N_AIH),
      costo_total = sum(
        as.numeric(VAL_TOT),
        na.rm = TRUE
      )
    ),
    by = campos_procedencia
  ]
  
  setorderv(
    resumen_procedencia,
    campos_procedencia
  )
  
  print(resumen_procedencia)
  
} else {
  
  resumen_procedencia <- data.table()
  
}

# 9. CRUCE AÑO DE INGRESO Y AÑO DE ARCHIVO --------------------

if ("ANO_ARCHIVO" %in% names(base_original)) {
  
  base_original[
    ,
    ANIO_ARCHIVO_AUD := as.integer(ANO_ARCHIVO)
  ]
  
  cruce_anios <- base_original[
    ,
    .(
      registros = .N,
      costo_total = sum(
        as.numeric(VAL_TOT),
        na.rm = TRUE
      )
    ),
    by = .(
      ANIO_INTER_MODEL_AUD,
      ANIO_ARCHIVO_AUD
    )
  ][order(ANIO_INTER_MODEL_AUD, ANIO_ARCHIVO_AUD)]
  
  cat("\n========== CRUCE DE ANIOS ==========\n")
  print(cruce_anios)
  
} else {
  
  cruce_anios <- data.table()
  
}

# 10. GUARDAR RESULTADOS --------------------------------------

dir.create(
  "outputs",
  recursive = TRUE,
  showWarnings = FALSE
)

fwrite(
  registros_2023,
  "outputs/14_2_registros_2023_procedencia.csv",
  bom = TRUE
)

fwrite(
  resumen_procedencia,
  "outputs/14_2_resumen_procedencia.csv",
  bom = TRUE
)

fwrite(
  diagnostico_id,
  "outputs/14_2_validacion_identificadores.csv",
  bom = TRUE
)

if (nrow(cruce_anios) > 0) {
  
  fwrite(
    cruce_anios,
    "outputs/14_2_cruce_anios.csv",
    bom = TRUE
  )
  
}

cat("\n============================================\n")
cat("SCRIPT 14.2 FINALIZADO\n")
cat("============================================\n")
