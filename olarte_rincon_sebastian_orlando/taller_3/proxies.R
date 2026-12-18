
# ============================================================
# TALLER 3 - MINERIA DE DATOS
# AUDITORIA FINAL, EDAD Y VARIABLES PROXY
# SIH-RD | N18 | BRASIL 2024-2025
# VERSION 1.0
# ============================================================

library(data.table)

# ============================================================
# 1. CONFIGURACION
# ============================================================

setwd(
  "C:/Users/sebas/Desktop/SEBASTIAN_OLARTE_REPO/olarte_rincon_sebastian_orlando/taller_3"
)

ruta_base <- "data/processed/base_nacional_n18.rds"
ruta_meta <- "data/metadata"

if (!file.exists(ruta_base)) {
  stop("No se encuentra la base nacional consolidada.")
}

base <- readRDS(ruta_base)
setDT(base)

cat("\n============================================\n")
cat("AUDITORIA FINAL Y ANALISIS DE PROXIES\n")
cat("============================================\n")

cat("Registros:", nrow(base), "\n")


# ============================================================
# 2. FUNCION NUMERICA SEGURA
# ============================================================

a_numero <- function(x) {
  
  z <- trimws(as.character(x))
  z[z == ""] <- NA_character_
  z <- gsub(",", ".", z, fixed = TRUE)
  
  suppressWarnings(as.numeric(z))
  
}


# ============================================================
# 3. CORREGIR CONVERSION DE EDAD
# ============================================================

base[
  ,
  COD_IDADE_NUM := as.integer(
    a_numero(COD_IDADE)
  )
]

base[
  ,
  IDADE_NUM := a_numero(IDADE)
]

# COD_IDADE:
# 2 = dias
# 3 = meses
# 4 = anos
# 5 = centena de anos (100 + IDADE)

base[
  ,
  IDADE_ANOS := fcase(
    
    COD_IDADE_NUM == 2,
    IDADE_NUM / 365.25,
    
    COD_IDADE_NUM == 3,
    IDADE_NUM / 12,
    
    COD_IDADE_NUM == 4,
    IDADE_NUM,
    
    COD_IDADE_NUM == 5,
    100 + IDADE_NUM,
    
    default = NA_real_
    
  )
]

base[
  ,
  GRUPO_EDAD := as.character(
    cut(
      IDADE_ANOS,
      breaks = c(
        -Inf, 1, 5, 12, 18, 30,
        45, 60, 75, 90, 100, Inf
      ),
      right = FALSE,
      labels = c(
        "<1",
        "1-4",
        "5-11",
        "12-17",
        "18-29",
        "30-44",
        "45-59",
        "60-74",
        "75-89",
        "90-99",
        "100+"
      )
    )
  )
]

base[
  is.na(GRUPO_EDAD),
  GRUPO_EDAD := "Sin informacion"
]

base[
  ,
  FLAG_IDADE_MAS_100 := fifelse(
    is.na(IDADE_ANOS),
    NA_integer_,
    as.integer(IDADE_ANOS >= 100)
  )
]

base[
  ,
  FLAG_EDAD_FALTANTE_REAL := as.integer(
    is.na(IDADE_NUM) |
      !COD_IDADE_NUM %in% c(2, 3, 4, 5)
  )
]

base[
  ,
  FLAG_EDAD_FUERA_RANGO := fifelse(
    is.na(IDADE_ANOS),
    NA_integer_,
    as.integer(
      IDADE_ANOS < 0 | IDADE_ANOS > 120
    )
  )
]


# Resumen corregido

resumen_edades <- data.table(
  
  indicador = c(
    "Edad exacta disponible",
    "Edad superior o igual a 100",
    "Edad realmente faltante",
    "Edad superior a 120 (revisar)",
    "Codigo de edad desconocido"
  ),
  
  cantidad = c(
    
    sum(!is.na(base$IDADE_ANOS)),
    
    sum(
      base$FLAG_IDADE_MAS_100 == 1,
      na.rm = TRUE
    ),
    
    sum(base$FLAG_EDAD_FALTANTE_REAL),
    
    sum(
      base$FLAG_EDAD_FUERA_RANGO == 1,
      na.rm = TRUE
    ),
    
    sum(
      !is.na(base$COD_IDADE_NUM) &
        !base$COD_IDADE_NUM %in% c(2, 3, 4, 5)
    )
    
  )
  
)

edad_por_codigo <- base[
  ,
  .(
    registros = .N,
    edad_minima_codificada = min(IDADE_NUM, na.rm = TRUE),
    edad_maxima_codificada = max(IDADE_NUM, na.rm = TRUE),
    edad_minima_anios = min(IDADE_ANOS, na.rm = TRUE),
    edad_maxima_anios = max(IDADE_ANOS, na.rm = TRUE)
  ),
  by = COD_IDADE_NUM
]


# ============================================================
# 4. VARIABLES VACIAS Y CONSTANTES
# ============================================================

ruta_inventario <- file.path(
  ruta_meta,
  "inventario_variables.csv"
)

if (!file.exists(ruta_inventario)) {
  stop("No se encuentra el inventario de variables.")
}

inventario <- fread(ruta_inventario)

variables_vacias <- inventario[
  es_vacia == TRUE
]

variables_constantes <- inventario[
  es_constante == TRUE
]

cat("\n========== VARIABLES VACIAS ==========\n")

print(
  variables_vacias[
    ,
    .(variable, grupo, descripcion, tipo)
  ]
)

cat("\n========== VARIABLES CONSTANTES ==========\n")

print(
  variables_constantes[
    ,
    .(
      variable,
      grupo,
      descripcion,
      tipo,
      valores_distintos,
      porcentaje_faltantes
    )
  ]
)


# ============================================================
# 5. IDENTIFICADORES AIH REPETIDOS
# ============================================================

aih_repetidas <- base[
  !is.na(N_AIH) & trimws(N_AIH) != "",
  .(frecuencia = .N),
  by = N_AIH
][frecuencia > 1]

if (nrow(aih_repetidas) > 0) {
  
  ids_repetidos <- aih_repetidas$N_AIH
  
  detalle_aih <- base[
    N_AIH %chin% ids_repetidos,
    .(
      N_AIH,
      IDENT,
      UF_ARCHIVO,
      ANO_ARCHIVO,
      MES_ARCHIVO,
      CNES,
      MUNIC_RES,
      MUNIC_MOV,
      DT_INTER,
      DT_SAIDA,
      DIAS_PERM,
      DIAG_PRINC,
      VAL_TOT_NUM,
      ARCHIVO_RDS
    )
  ]
  
  detalle_aih[
    ,
    IDENT_DESC := fcase(
      IDENT == "1", "Principal",
      IDENT == "3", "Continuacion",
      IDENT == "5", "Larga permanencia",
      default = as.character(IDENT)
    )
  ]
  
} else {
  
  detalle_aih <- data.table()
  
}

cat("\n========== AIH REPETIDAS ==========\n")
print(aih_repetidas)

cat("\nDETALLE:\n")
print(detalle_aih)


# ============================================================
# 6. INCONSISTENCIA DE PERMANENCIA
# ============================================================

anomalias_fechas <- base[
  FLAG_DIF_PERMANENCIA == 1,
  .(
    N_AIH,
    UF_ARCHIVO,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    IDENT,
    DT_INTER,
    DT_SAIDA,
    DIAS_PERM,
    DIF_FECHAS_DIAS,
    DIF_PERM_FECHAS,
    COBRANCA,
    VAL_TOT_NUM
  )
]

cat("\n========== ANOMALIAS DE FECHAS ==========\n")
print(anomalias_fechas)


# ============================================================
# 7. COSTOS IGUALES A CERO
# ============================================================

costos_cero <- base[
  VAL_TOT_NUM == 0,
  .(
    N_AIH,
    UF_ARCHIVO,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    IDENT,
    COBRANCA,
    DT_INTER,
    DT_SAIDA,
    DIAS_PERM,
    DIAG_PRINC,
    VAL_TOT_NUM,
    VAL_SH_NUM,
    VAL_SP_NUM,
    VAL_UTI_NUM,
    VAL_UCI_NUM,
    ARCHIVO_RDS
  )
]

costos_cero[
  ,
  COBRANCA_DESC := fcase(
    COBRANCA == "16",
    "Alta por evasao",
    
    COBRANCA == "21",
    "Permanencia por caracteristicas propias de la enfermedad",
    
    default = as.character(COBRANCA)
  )
]

cat("\n========== COSTOS CERO ==========\n")
print(costos_cero)


# ============================================================
# 8. ANALISIS DE VARIABLES MONETARIAS
# ============================================================

variables_monetarias <- c(
  "VAL_SH",
  "VAL_SP",
  "VAL_SADT",
  "VAL_RN",
  "VAL_ACOMP",
  "VAL_ORTP",
  "VAL_SANGUE",
  "VAL_SADTSR",
  "VAL_TRANSP",
  "VAL_OBSANG",
  "VAL_PED1AC",
  "VAL_UTI",
  "VAL_SH_FED",
  "VAL_SP_FED",
  "VAL_SH_GES",
  "VAL_SP_GES",
  "VAL_UCI",
  "US_TOT"
)

cor_segura <- function(x, y, metodo = "pearson") {
  
  ok <- is.finite(x) & is.finite(y)
  
  if (
    sum(ok) < 3 ||
    uniqueN(x[ok]) < 2 ||
    uniqueN(y[ok]) < 2
  ) {
    return(NA_real_)
  }
  
  suppressWarnings(
    cor(
      x[ok],
      y[ok],
      method = metodo
    )
  )
  
}

y <- base$VAL_TOT_NUM

auditoria_monetaria <- rbindlist(
  lapply(variables_monetarias, function(v) {
    
    columna <- paste0(v, "_NUM")
    
    if (!columna %in% names(base)) {
      return(NULL)
    }
    
    x <- base[[columna]]
    
    ok <- is.finite(x) & is.finite(y)
    
    ratio_ok <- ok & x > 0 & y > 0
    
    ratio <- y[ratio_ok] / x[ratio_ok]
    
    coincidencia <- NA_real_
    
    # Comparacion directa solo para valores expresados en reales.
    
    if (v != "US_TOT" && sum(ok) > 0) {
      
      coincidencia <- mean(
        abs(x[ok] - y[ok]) <= 0.01
      ) * 100
      
    }
    
    data.table(
      
      variable = v,
      
      registros_validos = sum(ok),
      
      valores_cero = sum(x == 0, na.rm = TRUE),
      
      valores_distintos = uniqueN(x[ok]),
      
      correlacion_pearson = cor_segura(
        x,
        y,
        "pearson"
      ),
      
      correlacion_spearman = cor_segura(
        x,
        y,
        "spearman"
      ),
      
      coincidencia_exacta_pct = coincidencia,
      
      mediana_ratio_VAL_TOT_variable = if (
        length(ratio) > 0
      ) median(ratio) else NA_real_,
      
      CV_ratio = if (
        length(ratio) > 1 &&
        mean(ratio) != 0
      ) {
        sd(ratio) / mean(ratio)
      } else {
        NA_real_
      }
      
    )
    
  }),
  fill = TRUE
)

setorder(
  auditoria_monetaria,
  -correlacion_spearman
)

cat("\n========== VARIABLES MONETARIAS ==========\n")
print(auditoria_monetaria)


# ============================================================
# 9. COMPROBAR POSIBLES RECONSTRUCCIONES DE VAL_TOT
# ============================================================

formulas <- list(
  
  "VAL_SH + VAL_SP" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM"
  ),
  
  "VAL_SH + VAL_SP + VAL_UTI" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM",
    "VAL_UTI_NUM"
  ),
  
  "VAL_SH + VAL_SP + VAL_UCI" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM",
    "VAL_UCI_NUM"
  ),
  
  "Complementos federales y del gestor" = c(
    "VAL_SH_FED_NUM",
    "VAL_SP_FED_NUM",
    "VAL_SH_GES_NUM",
    "VAL_SP_GES_NUM"
  ),
  
  "Servicios y complementos" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM",
    "VAL_SH_FED_NUM",
    "VAL_SP_FED_NUM",
    "VAL_SH_GES_NUM",
    "VAL_SP_GES_NUM"
  ),
  
  "Servicios, UTI y complementos" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM",
    "VAL_UTI_NUM",
    "VAL_SH_FED_NUM",
    "VAL_SP_FED_NUM",
    "VAL_SH_GES_NUM",
    "VAL_SP_GES_NUM"
  ),
  
  "Servicios, UCI y complementos" = c(
    "VAL_SH_NUM",
    "VAL_SP_NUM",
    "VAL_UCI_NUM",
    "VAL_SH_FED_NUM",
    "VAL_SP_FED_NUM",
    "VAL_SH_GES_NUM",
    "VAL_SP_GES_NUM"
  )
  
)

auditoria_formulas <- rbindlist(
  lapply(names(formulas), function(nombre) {
    
    vars <- formulas[[nombre]]
    
    if (!all(vars %in% names(base))) {
      return(NULL)
    }
    
    matriz <- as.matrix(
      base[, ..vars]
    )
    
    ok <- complete.cases(matriz) &
      is.finite(y)
    
    if (sum(ok) == 0 || sum(y[ok]) == 0) {
      return(NULL)
    }
    
    predicho <- rowSums(
      matriz[ok, , drop = FALSE]
    )
    
    observado <- y[ok]
    
    error <- abs(observado - predicho)
    
    data.table(
      
      formula = nombre,
      
      registros_evaluados = sum(ok),
      
      MAE = mean(error),
      
      WAPE_formula_pct =
        100 * sum(error) / sum(observado),
      
      coincidencia_exacta_pct =
        100 * mean(error <= 0.01),
      
      correlacion = cor_segura(
        observado,
        predicho
      )
      
    )
    
  }),
  fill = TRUE
)

setorder(
  auditoria_formulas,
  WAPE_formula_pct
)

cat("\n========== RECONSTRUCCION DEL COSTO ==========\n")
print(auditoria_formulas)


# ============================================================
# 10. DISTRIBUCION Y VALORES EXTREMOS
# ============================================================

valores <- y[
  is.finite(y)
]

q <- quantile(
  valores,
  probs = c(
    0.25,
    0.50,
    0.75,
    0.95,
    0.99
  )
)

RIC <- q[3] - q[1]

limite_superior <- q[3] + 1.5 * RIC

asimetria <- mean(
  (valores - mean(valores))^3
) / sd(valores)^3

resumen_extremos <- data.table(
  
  registros = length(valores),
  
  minimo = min(valores),
  
  Q1 = q[1],
  
  mediana = q[2],
  
  Q3 = q[3],
  
  Q95 = q[4],
  
  Q99 = q[5],
  
  maximo = max(valores),
  
  media = mean(valores),
  
  desviacion = sd(valores),
  
  asimetria = asimetria,
  
  limite_superior_RIC = limite_superior,
  
  cantidad_extremos_RIC = sum(
    valores > limite_superior
  ),
  
  cantidad_superior_Q99 = sum(
    valores > q[5]
  )
  
)

extremos_costos <- base[
  order(-VAL_TOT_NUM),
  .(
    N_AIH,
    UF_ARCHIVO,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    DIAG_PRINC,
    DIAS_PERM,
    VAL_TOT_NUM,
    IDENT,
    CNES
  )
][1:min(20, .N)]

cat("\n========== DISTRIBUCION DE COSTOS ==========\n")
print(resumen_extremos)

cat("\n========== 20 COSTOS MAS ALTOS ==========\n")
print(extremos_costos)


# ============================================================
# 11. GUARDAR BASE CORREGIDA
# ============================================================

saveRDS(
  base,
  ruta_base,
  compress = "gzip"
)


# ============================================================
# 12. GUARDAR RESULTADOS DE AUDITORIA
# ============================================================

salidas <- list(
  
  resumen_edades_corregido = resumen_edades,
  
  edad_por_codigo = edad_por_codigo,
  
  detalle_aih_repetidas = detalle_aih,
  
  anomalias_fechas = anomalias_fechas,
  
  costos_cero_auditoria = costos_cero,
  
  auditoria_proxies_individuales = auditoria_monetaria,
  
  auditoria_proxies_formulas = auditoria_formulas,
  
  resumen_costos_extremos = resumen_extremos,
  
  veinte_costos_mas_altos = extremos_costos
  
)

for (nombre in names(salidas)) {
  
  fwrite(
    salidas[[nombre]],
    file.path(
      ruta_meta,
      paste0(nombre, ".csv")
    ),
    bom = TRUE
  )
  
}


# ============================================================
# 13. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("AUDITORIA FINALIZADA\n")
cat("============================================\n")

cat("\nEDADES CORREGIDAS:\n")
print(resumen_edades)

cat("\nAIH REPETIDAS:", nrow(aih_repetidas), "\n")

cat("ANOMALIAS DE FECHAS:", nrow(anomalias_fechas), "\n")

cat("COSTOS CERO:", nrow(costos_cero), "\n")

cat("VARIABLES MONETARIAS EXAMINADAS:",
    nrow(auditoria_monetaria), "\n")

cat("FORMULAS EXAMINADAS:",
    nrow(auditoria_formulas), "\n")

cat("\nBASE ACTUALIZADA:\n")
cat(ruta_base, "\n")

cat("\nINFORMES GUARDADOS EN:\n")
cat(ruta_meta, "\n")

cat("\n============================================\n")



















# ============================================================
# TALLER 3 - VALIDACION FINAL DE ANOMALIAS
# ============================================================

library(data.table)

base <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(base)

# ------------------------------------------------------------
# 1. VERIFICAR LA EDAD SUPERIOR A 120
# ------------------------------------------------------------

base[
  ,
  NASC_DATE_AUDIT := as.Date(
    as.character(NASC),
    format = "%Y%m%d"
  )
]

edad_extrema <- base[
  FLAG_EDAD_FUERA_RANGO == 1,
  .(
    N_AIH,
    IDENT,
    COD_IDADE,
    IDADE,
    IDADE_ANOS,
    NASC,
    DT_INTER,
    edad_segun_nacimiento =
      as.numeric(
        DT_INTER_DATE - NASC_DATE_AUDIT
      ) / 365.2425
  )
]

cat("\nEDAD SUPERIOR A 120:\n")
print(edad_extrema)


# ------------------------------------------------------------
# 2. CORREGIR LA AUDITORIA DE PERMANENCIA
# ------------------------------------------------------------

base[
  ,
  DT_INICIO_COMP_AUDIT := as.Date(
    sprintf(
      "%04d-%02d-01",
      ANO_ARCHIVO,
      MES_ARCHIVO
    )
  )
]

base[
  ,
  DIAS_PERM_ESPERADOS_AUDIT := NA_real_
]

# AIH normales: diferencia entre ingreso y salida.

base[
  IDENT != "5",
  DIAS_PERM_ESPERADOS_AUDIT :=
    as.numeric(DT_SAIDA_DATE - DT_INTER_DATE)
]

# AIH de larga permanencia:
# comparar con el inicio de la competencia mensual.

base[
  IDENT == "5",
  DIAS_PERM_ESPERADOS_AUDIT :=
    as.numeric(
      DT_SAIDA_DATE - DT_INICIO_COMP_AUDIT
    ) + 1
]

base[
  ,
  FLAG_DIF_PERMANENCIA_AUDIT := fifelse(
    is.na(DIAS_PERM_NUM) |
      is.na(DIAS_PERM_ESPERADOS_AUDIT),
    NA_integer_,
    as.integer(
      abs(
        DIAS_PERM_NUM -
          DIAS_PERM_ESPERADOS_AUDIT
      ) > 1
    )
  )
]

anomalias_finales <- base[
  FLAG_DIF_PERMANENCIA_AUDIT == 1,
  .(
    N_AIH,
    IDENT,
    UF_ARCHIVO,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    DT_INTER,
    DT_SAIDA,
    DIAS_PERM_NUM,
    DIAS_PERM_ESPERADOS_AUDIT
  )
]

cat("\nANOMALIAS DE PERMANENCIA REVISADAS:\n")
print(anomalias_finales)


# ------------------------------------------------------------
# 3. CONFIRMAR LA AIH REPETIDA
# ------------------------------------------------------------

detalle_final <- base[
  N_AIH == "3125101335939",
  .(
    N_AIH,
    IDENT,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    DT_INTER,
    DT_SAIDA,
    DIAS_PERM_NUM,
    VAL_TOT_NUM
  )
]

cat("\nDETALLE AIH DE LARGA PERMANENCIA:\n")
print(detalle_final)


# ------------------------------------------------------------
# 4. GUARDAR INFORMES
# ------------------------------------------------------------

fwrite(
  edad_extrema,
  "data/metadata/validacion_edad_extrema.csv",
  bom = TRUE
)

fwrite(
  anomalias_finales,
  "data/metadata/anomalias_permanencia_final.csv",
  bom = TRUE
)

fwrite(
  detalle_final,
  "data/metadata/detalle_aih_larga_permanencia.csv",
  bom = TRUE
)

cat("\nVALIDACION COMPLETADA\n")












  
  # Marcar edades extremas
  base[
    ,
    FLAG_EDAD_EXTREMA :=
      as.integer(IDADE_ANOS > 120)
  ]
  
  # Guardar resultado de auditoría de permanencia
  base[
    ,
    FLAG_ANOMALIA_PERMANENCIA_FINAL :=
      FLAG_DIF_PERMANENCIA_AUDIT
  ]
  
  # Guardar base actualizada
  saveRDS(
    base,
    "data/processed/base_nacional_n18.rds",
    compress = "gzip"
  )
  
  cat("BASE ACTUALIZADA Y GUARDADA\n")