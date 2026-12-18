
# ============================================================
# TALLER 3 - MINERIA DE DATOS
# SCRIPT 07: AUDITORIA PREVIA AL MODELAMIENTO
# SIH-RD | N18 | 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR INFORMACION ---------------------------------------

base <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(base)

base_modelo <- readRDS(
  "data/processed/base_modelado_n18_principal.rds"
)

setDT(base_modelo)

dir.create(
  "data/metadata",
  recursive = TRUE,
  showWarnings = FALSE
)

dir.create(
  "outputs",
  showWarnings = FALSE
)

# Funciones

num <- function(x) {
  suppressWarnings(
    as.numeric(
      gsub(",", ".", trimws(as.character(x)))
    )
  )
}

fecha <- function(x) {
  
  z <- gsub(
    "[^0-9]",
    "",
    trimws(as.character(x))
  )
  
  z[nchar(z) != 8] <- NA_character_
  
  as.Date(z, format = "%Y%m%d")
  
}

columna <- function(datos, nombre) {
  
  if (nombre %in% names(datos)) {
    return(datos[[nombre]])
  }
  
  rep(NA_character_, nrow(datos))
  
}


# 2. VERIFICACION DE DIAGNOSTICO N18 -------------------------

diag <- toupper(
  gsub(
    "[^A-Z0-9]",
    "",
    trimws(as.character(
      columna(base, "DIAG_PRINC")
    ))
  )
)

tabla_diag <- data.table(
  diagnostico = substr(diag, 1, 3)
)[
  ,
  .(registros = .N),
  by = diagnostico
][order(-registros)]

cat("\n========== DIAGNOSTICOS PRINCIPALES ==========\n")

print(tabla_diag)

cat(
  "\nRegistros cuyo diagnostico empieza por N18:",
  sum(substr(diag, 1, 3) == "N18", na.rm = TRUE),
  "\n"
)

cat(
  "Registros con diagnostico faltante:",
  sum(is.na(diag) | diag == ""),
  "\n"
)


# 3. IDENTIFICAR AIH REPETIDAS -------------------------------

if ("N_AIH" %in% names(base)) {
  
  base[, ID_AIH_AUD := trimws(as.character(N_AIH))]
  
  repetidas <- base[
    !is.na(ID_AIH_AUD) & ID_AIH_AUD != "",
    .(cantidad = .N),
    by = ID_AIH_AUD
  ][cantidad > 1]
  
  cat("\n========== AIH REPETIDAS ==========\n")
  
  print(repetidas)
  
  if (nrow(repetidas) > 0) {
    
    columnas_revision <- intersect(
      c(
        "N_AIH",
        "source",
        "UF_ARCHIVO",
        "ANO_CMPT",
        "MES_CMPT",
        "DIAG_PRINC",
        "DT_INTER",
        "DT_SAIDA",
        "DIAS_PERM",
        "VAL_TOT",
        "VAL_TOT_NUM",
        "IDENT",
        "PROC_REA"
      ),
      names(base)
    )
    
    detalle_repetidas <- base[
      ID_AIH_AUD %in% repetidas$ID_AIH_AUD,
      ..columnas_revision
    ]
    
    print(detalle_repetidas)
    
    fwrite(
      detalle_repetidas,
      "data/metadata/detalle_aih_repetidas_07.csv",
      bom = TRUE
    )
    
  }
  
}

# Revisar duplicados exactos.

cat(
  "\nFilas duplicadas exactamente:",
  sum(duplicated(base)),
  "\n"
)


# 4. ANALIZAR COSTOS CERO ------------------------------------

y <- if ("VAL_TOT_NUM" %in% names(base)) {
  num(base$VAL_TOT_NUM)
} else {
  num(columna(base, "VAL_TOT"))
}

base[, COSTO_AUD := y]

cero <- base[
  !is.na(COSTO_AUD) &
    COSTO_AUD == 0
]

columnas_cero <- intersect(
  c(
    "N_AIH",
    "source",
    "UF_ARCHIVO",
    "ANO_CMPT",
    "MES_CMPT",
    "DIAG_PRINC",
    "IDENT",
    "COBRANCA",
    "MORTE",
    "VAL_SH",
    "VAL_SP",
    "VAL_UTI",
    "VAL_UCI",
    "VAL_TOT"
  ),
  names(cero)
)

cat("\n========== COSTOS CERO ==========\n")

print(
  cero[, ..columnas_cero]
)

fwrite(
  cero[, ..columnas_cero],
  "data/metadata/costos_cero_07.csv",
  bom = TRUE
)


# 5. DISTRIBUCION DEL COSTO ----------------------------------

costos_validos <- y[
  is.finite(y) & y >= 0
]

media <- mean(costos_validos)
mediana <- median(costos_validos)
desviacion <- sd(costos_validos)

asimetria <- mean(
  (costos_validos - media)^3
) / desviacion^3

percentiles <- quantile(
  costos_validos,
  probs = c(
    0, 0.25, 0.50, 0.75,
    0.90, 0.95, 0.99,
    0.995, 0.999, 1
  ),
  na.rm = TRUE
)

cat("\n========== DISTRIBUCION DE VAL_TOT ==========\n")

cat("Media:", media, "\n")
cat("Mediana:", mediana, "\n")
cat("Desviacion:", desviacion, "\n")
cat("Asimetria:", asimetria, "\n")

print(percentiles)

fwrite(
  data.table(
    percentil = names(percentiles),
    costo = as.numeric(percentiles)
  ),
  "data/metadata/percentiles_costo_07.csv",
  bom = TRUE
)


# 6. COHERENCIA DE FECHAS Y ESTANCIA --------------------------

fecha_in <- fecha(
  columna(base, "DT_INTER")
)

fecha_out <- fecha(
  columna(base, "DT_SAIDA")
)

dias <- num(
  columna(base, "DIAS_PERM")
)

diferencia_fechas <- as.numeric(
  fecha_out - fecha_in
)

comparacion <- data.table(
  fecha_ingreso = fecha_in,
  fecha_salida = fecha_out,
  dias_reportados = dias,
  dias_diferencia_fechas = diferencia_fechas,
  diferencia = dias - diferencia_fechas
)

cat("\n========== COHERENCIA DE FECHAS ==========\n")

cat(
  "Fechas de ingreso faltantes:",
  sum(is.na(fecha_in)),
  "\n"
)

cat(
  "Fechas de salida faltantes:",
  sum(is.na(fecha_out)),
  "\n"
)

cat(
  "Salidas anteriores al ingreso:",
  sum(
    fecha_out < fecha_in,
    na.rm = TRUE
  ),
  "\n"
)

cat(
  "Dias de permanencia negativos:",
  sum(dias < 0, na.rm = TRUE),
  "\n"
)

validos_fechas <- comparacion[
  !is.na(dias) &
    !is.na(dias_diferencia_fechas) &
    dias >= 0
]

cat(
  "Registros comparables:",
  nrow(validos_fechas),
  "\n"
)

cat(
  "Diferencia absoluta superior a un dia:",
  sum(
    abs(
      validos_fechas$diferencia
    ) > 1
  ),
  "\n"
)

cat("\nResumen de diferencias:\n")

print(
  summary(validos_fechas$diferencia)
)

fwrite(
  comparacion[
    !is.na(diferencia) &
      abs(diferencia) > 1
  ],
  "data/metadata/inconsistencias_estancia_07.csv",
  bom = TRUE
)


# 7. ANALISIS DE COMPONENTES MONETARIOS ----------------------

# Estas variables NO se utilizaran como predictores.
# Se analizan para demostrar su relacion con VAL_TOT.

componentes <- intersect(
  c(
    "VAL_SH",
    "VAL_SP",
    "VAL_UTI",
    "VAL_UCI",
    "VAL_SH_FED",
    "VAL_SP_FED",
    "VAL_SH_GES",
    "VAL_SP_GES"
  ),
  names(base)
)

tabla_proxies <- rbindlist(
  lapply(componentes, function(v) {
    
    x <- num(base[[v]])
    
    correlacion <- suppressWarnings(
      cor(
        y,
        x,
        use = "complete.obs"
      )
    )
    
    data.table(
      variable = v,
      correlacion_VAL_TOT = correlacion,
      registros_disponibles = sum(
        complete.cases(y, x)
      ),
      faltantes = sum(is.na(x))
    )
    
  }),
  fill = TRUE
)

cat("\n========== CORRELACION DE PROXIES ==========\n")

print(
  tabla_proxies[
    order(-abs(correlacion_VAL_TOT))
  ]
)

fwrite(
  tabla_proxies,
  "data/metadata/correlacion_proxies_07.csv",
  bom = TRUE
)


# 8. COMPROBAR POSIBLES IDENTIDADES MONETARIAS --------------

combinaciones <- list(
  
  SH_SP_UTI = c(
    "VAL_SH",
    "VAL_SP",
    "VAL_UTI"
  ),
  
  SH_SP_UCI = c(
    "VAL_SH",
    "VAL_SP",
    "VAL_UCI"
  )
  
)

tabla_identidades <- rbindlist(
  lapply(names(combinaciones), function(nombre) {
    
    vars <- combinaciones[[nombre]]
    
    if (!all(vars %in% names(base))) {
      return(NULL)
    }
    
    matriz <- sapply(
      vars,
      function(v) num(base[[v]])
    )
    
    if (is.null(dim(matriz))) {
      return(NULL)
    }
    
    suma <- rowSums(
      matriz,
      na.rm = TRUE
    )
    
    disponibles <- rowSums(
      !is.na(matriz)
    )
    
    valido <- is.finite(y) &
      is.finite(suma) &
      disponibles > 0
    
    diferencia <- abs(
      y[valido] - suma[valido]
    )
    
    data.table(
      combinacion = nombre,
      registros = sum(valido),
      correlacion = suppressWarnings(
        cor(y[valido], suma[valido])
      ),
      MAE_reconstruccion = mean(diferencia),
      coincidencia_01 = mean(
        diferencia <= 0.01
      ) * 100
    )
    
  }),
  fill = TRUE
)

cat("\n========== IDENTIDADES MONETARIAS ==========\n")

print(tabla_identidades)

fwrite(
  tabla_identidades,
  "data/metadata/identidades_monetarias_07.csv",
  bom = TRUE
)


# 9. VARIABLES POSTERIORES AL INGRESO ------------------------

variables_temporales <- intersect(
  c(
    "DIAS_PERM_MODEL",
    "QT_DIARIAS_MODEL",
    "UTI_MES_TO_MODEL",
    "UTI_INT_TO_MODEL",
    "COBRANCA_COD_MODEL",
    "MORTE_DESC_MODEL",
    "DIAGSEC1_COD_MODEL",
    "PROC_REA_PREF4_MODEL"
  ),
  names(base_modelo)
)

cat("\n========== VARIABLES POSTERIORES AL INGRESO ==========\n")

print(variables_temporales)


# 10. COBERTURA DE ESTADOS Y MESES ---------------------------

# Esta seccion mide la presencia de registros de la
# enfermedad en la base filtrada.
# No demuestra por si sola que todos los archivos fueron
# descargados. Para eso se debe revisar el manifiesto
# de descarga original.

uf <- toupper(
  trimws(as.character(
    columna(base, "UF_ARCHIVO")
  ))
)

if (all(is.na(uf))) {
  
  src <- trimws(as.character(
    columna(base, "source")
  ))
  
  uf <- substr(src, 3, 4)
  
}

tabla_uf <- data.table(
  UF = uf
)[
  !is.na(UF),
  .(internaciones = .N),
  by = UF
][order(UF)]

cat("\n========== ESTADOS PRESENTES ==========\n")

print(tabla_uf)

fwrite(
  tabla_uf,
  "data/metadata/cobertura_uf_enfermedad_07.csv",
  bom = TRUE
)


# 11. RESUMEN FINAL ------------------------------------------

cat("\n============================================\n")
cat("AUDITORIA PRE-MODELAMIENTO FINALIZADA\n")
cat("============================================\n")

cat("Registros:", nrow(base), "\n")
cat("Costos cero:", nrow(cero), "\n")
cat("Grupos AIH repetidos:", 
    if (exists("repetidas")) nrow(repetidas) else 0,
    "\n")

cat("Predictores principales:",
    ncol(base_modelo) - 3,
    "\n")

cat("\nArchivos generados en data/metadata/\n")

cat("============================================\n")
