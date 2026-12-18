
# ============================================================
# TALLER 3 - SCRIPT 20.6
# SHAP DEFINITIVO DE LOS TRES MODELOS XGBOOST
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(Matrix)
library(xgboost)
library(ggplot2)

# ============================================================
# 1. CARGAR Y RECONSTRUIR PARTICION ORIGINAL
# ============================================================

base <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(base)

base[
  ,
  ANIO_MODEL := as.integer(as.character(ANIO_INTER_MODEL))
]

base[
  ,
  VAL_TOT_MODEL := as.numeric(VAL_TOT)
]

base[
  ,
  GRUPO_SPLIT := as.character(GRUPO_SPLIT)
]

base <- base[
  ANIO_MODEL %in% c(2024L, 2025L) &
    !is.na(VAL_TOT_MODEL) &
    is.finite(VAL_TOT_MODEL) &
    VAL_TOT_MODEL >= 0 &
    !is.na(GRUPO_SPLIT) &
    GRUPO_SPLIT != ""
]

control_grupos <- base[
  ,
  .(anios = uniqueN(ANIO_MODEL)),
  by = GRUPO_SPLIT
]

if (any(control_grupos$anios > 1)) {
  stop("Existen AIH compartidas entre entrenamiento y prueba.")
}

train <- base[ANIO_MODEL == 2024L]
test <- base[ANIO_MODEL == 2025L]

cat("\n========== PARTICION ==========\n")
cat("Entrenamiento:", nrow(train), "\n")
cat("Prueba:", nrow(test), "\n")

# ============================================================
# 2. REPRODUCIR PREPARACION ORIGINAL DEL SCRIPT 18
# ============================================================

preparar_datos <- function(train_dt, test_dt, predictores) {
  
  xtr <- as.data.frame(
    train_dt[, ..predictores]
  )
  
  xte <- as.data.frame(
    test_dt[, ..predictores]
  )
  
  for (v in predictores) {
    
    if (is.numeric(xtr[[v]]) ||
        is.integer(xtr[[v]])) {
      
      a <- suppressWarnings(as.numeric(xtr[[v]]))
      b <- suppressWarnings(as.numeric(xte[[v]]))
      
      mediana <- median(
        a[is.finite(a)],
        na.rm = TRUE
      )
      
      if (!is.finite(mediana)) {
        mediana <- 0
      }
      
      a[!is.finite(a)] <- mediana
      b[!is.finite(b)] <- mediana
      
      xtr[[v]] <- a
      xte[[v]] <- b
      
    } else {
      
      a <- trimws(as.character(xtr[[v]]))
      b <- trimws(as.character(xte[[v]]))
      
      a[is.na(a) | a == ""] <- "SIN_DATO"
      b[is.na(b) | b == ""] <- "SIN_DATO"
      
      niveles <- unique(
        c(a, b, "SIN_DATO", "OTRO")
      )
      
      xtr[[v]] <- factor(a, levels = niveles)
      xte[[v]] <- factor(b, levels = niveles)
      
    }
  }
  
  variacion <- vapply(
    xtr,
    function(x) uniqueN(x) > 1,
    logical(1)
  )
  
  utilizados <- names(xtr)[variacion]
  
  if (length(utilizados) == 0) {
    stop("No quedan predictores variables.")
  }
  
  xtr <- xtr[, utilizados, drop = FALSE]
  xte <- xte[, utilizados, drop = FALSE]
  
  list(
    train = xtr,
    test = xte,
    predictores = utilizados
  )
}

# ============================================================
# 3. IDENTIFICAR MODELOS DEFINITIVOS
# ============================================================

rutas <- c(
  
  INGRESO =
    "models/18_xgb_ingreso.rds",
  
  INGRESO_HOSPITAL =
    "models/18_xgb_ingreso_hospital.rds",
  
  SENSIBILIDAD_AMPLIADO =
    "models/18_xgb_sensibilidad_ampliado.rds"
  
)

dir.create(
  "outputs",
  showWarnings = FALSE,
  recursive = TRUE
)

validaciones <- list()

# ============================================================
# 4. FUNCION DE CALCULO SHAP
# ============================================================

calcular_shap <- function(ruta, nombre) {
  
  cat("\n====================================\n")
  cat("MODELO:", nombre, "\n")
  cat("====================================\n")
  
  obj <- readRDS(ruta)
  
  if (!inherits(obj$modelo, "xgb.Booster")) {
    stop("El objeto no contiene un XGBoost valido.")
  }
  
  predictores <- obj$predictores
  
  # Preparar variables exactamente como en Script 18.
  
  prep <- preparar_datos(
    train,
    test,
    predictores
  )
  
  # Codificacion original.
  
  x_completo <- rbind(
    prep$train,
    prep$test
  )
  
  matriz <- Matrix::sparse.model.matrix(
    ~ . - 1,
    data = x_completo
  )
  
  # Validar columnas almacenadas en el modelo.
  
  columnas_originales <- obj$columnas_matriz
  
  faltantes <- setdiff(
    columnas_originales,
    colnames(matriz)
  )
  
  adicionales <- setdiff(
    colnames(matriz),
    columnas_originales
  )
  
  if (length(faltantes) > 0 ||
      length(adicionales) > 0) {
    
    stop(
      paste(
        "Las columnas reconstruidas no coinciden.",
        "Faltantes:", length(faltantes),
        "Adicionales:", length(adicionales)
      )
    )
  }
  
  # Recuperar exactamente el orden original.
  
  matriz <- matriz[
    ,
    columnas_originales,
    drop = FALSE
  ]
  
  ntr <- nrow(prep$train)
  
  matriz_test <- matriz[
    seq.int(ntr + 1L, nrow(matriz)),
    ,
    drop = FALSE
  ]
  
  if (ncol(matriz_test) != length(columnas_originales)) {
    stop("El numero de columnas no coincide con el modelo.")
  }
  
  cat("Columnas verificadas:", ncol(matriz_test), "\n")
  cat("Filas de prueba:", nrow(matriz_test), "\n")
  
  # ==========================================================
  # 5. CALCULAR SHAP NATIVO DE XGBOOST
  # ==========================================================
  
  dtest <- xgboost::xgb.DMatrix(
    data = matriz_test
  )
  
  shap <- predict(
    obj$modelo,
    dtest,
    predcontrib = TRUE
  )
  
  shap <- as.matrix(shap)
  
  if (ncol(shap) != ncol(matriz_test) + 1L) {
    stop("Dimensiones inesperadas en las contribuciones SHAP.")
  }
  
  colnames(shap) <- c(
    columnas_originales,
    "BIAS"
  )
  
  # Validar propiedad de aditividad.
  
  margen <- as.numeric(
    predict(
      obj$modelo,
      dtest,
      outputmargin = TRUE
    )
  )
  
  error_aditividad <- max(
    abs(rowSums(shap) - margen)
  )
  
  cat("Error maximo de aditividad:", error_aditividad, "\n")
  
  if (!is.finite(error_aditividad) ||
      error_aditividad > 1e-3) {
    
    stop("No se cumple la validacion de aditividad SHAP.")
  }
  
  # Prediccion en escala de respuesta.
  
  predicho <- as.numeric(
    predict(
      obj$modelo,
      dtest
    )
  )
  
  # Separar contribuciones de variables y BIAS.
  
  shap_x <- shap[
    ,
    -ncol(shap),
    drop = FALSE
  ]
  
  # ==========================================================
  # 6. MAPEAR VARIABLES CODIFICADAS A VARIABLES ORIGINALES
  # ==========================================================
  
  mapa <- data.table(
    feature = columnas_originales
  )
  
  mapa[
    ,
    predictor_original := vapply(
      feature,
      function(f) {
        
        candidatos <- predictores[
          startsWith(f, predictores)
        ]
        
        if (length(candidatos) == 0) {
          return(NA_character_)
        }
        
        candidatos[
          which.max(nchar(candidatos))
        ]
      },
      character(1)
    )
  ]
  
  if (anyNA(mapa$predictor_original)) {
    
    print(mapa[is.na(predictor_original)])
    
    stop("Hay columnas que no pudieron mapearse.")
  }
  
  # ==========================================================
  # 7. AGRUPAR SHAP POR VARIABLE ORIGINAL
  # ==========================================================
  
  shap_original <- matrix(
    0,
    nrow = nrow(shap_x),
    ncol = length(predictores),
    dimnames = list(
      NULL,
      predictores
    )
  )
  
  for (v in predictores) {
    
    posiciones <- which(
      mapa$predictor_original == v
    )
    
    if (length(posiciones) == 0) {
      stop(paste("Variable sin columnas:", v))
    }
    
    shap_original[, v] <- rowSums(
      shap_x[
        ,
        posiciones,
        drop = FALSE
      ]
    )
  }
  
  # Importancia agrupada.
  
  importancia_original <- data.table(
    
    predictor = colnames(shap_original),
    
    SHAP_medio_absoluto =
      colMeans(abs(shap_original)),
    
    SHAP_medio =
      colMeans(shap_original)
    
  )
  
  importancia_original[
    ,
    importancia_pct :=
      100 * SHAP_medio_absoluto /
      sum(SHAP_medio_absoluto)
  ]
  
  columnas_por_variable <- mapa[
    ,
    .(columnas_codificadas = .N),
    by = predictor_original
  ]
  
  importancia_original <- merge(
    importancia_original,
    columnas_por_variable,
    by.x = "predictor",
    by.y = "predictor_original",
    all.x = TRUE
  )
  
  setorder(
    importancia_original,
    -SHAP_medio_absoluto
  )
  
  # ==========================================================
  # 8. IMPORTANCIA DE VARIABLES CODIFICADAS
  # ==========================================================
  
  importancia_codificada <- data.table(
    
    feature = colnames(shap_x),
    
    SHAP_medio_absoluto =
      colMeans(abs(shap_x)),
    
    SHAP_medio =
      colMeans(shap_x)
    
  )
  
  importancia_codificada[
    ,
    importancia_pct :=
      100 * SHAP_medio_absoluto /
      sum(SHAP_medio_absoluto)
  ]
  
  setorder(
    importancia_codificada,
    -SHAP_medio_absoluto
  )
  
  # ==========================================================
  # 9. GUARDAR RESULTADOS
  # ==========================================================
  
  fwrite(
    importancia_original,
    paste0(
      "outputs/20_6_SHAP_original_",
      nombre,
      ".csv"
    ),
    bom = TRUE
  )
  
  fwrite(
    importancia_codificada,
    paste0(
      "outputs/20_6_SHAP_codificado_",
      nombre,
      ".csv"
    ),
    bom = TRUE
  )
  
  # Muestra de explicaciones individuales.
  
  set.seed(20261206)
  
  idx <- sort(
    sample.int(
      nrow(test),
      min(1000L, nrow(test))
    )
  )
  
  muestra <- as.data.table(
    shap_original[idx, , drop = FALSE]
  )
  
  muestra[
    ,
    `:=`(
      ID_REGISTRO = test$ID_REGISTRO[idx],
      REAL = test$VAL_TOT_MODEL[idx],
      PREDICHO = predicho[idx],
      ESCENARIO = nombre
    )
  ]
  
  fwrite(
    muestra,
    paste0(
      "outputs/20_6_SHAP_individual_",
      nombre,
      ".csv"
    ),
    bom = TRUE
  )
  
  # ==========================================================
  # 10. GRAFICA DE IMPORTANCIA SHAP
  # ==========================================================
  
  top <- importancia_original[
    1:min(20, .N)
  ]
  
  grafica <- ggplot(
    top,
    aes(
      x = reorder(predictor, SHAP_medio_absoluto),
      y = SHAP_medio_absoluto
    )
  ) +
    geom_col() +
    coord_flip() +
    labs(
      title = paste("Importancia SHAP:", nombre),
      subtitle = "Variables originales agrupadas",
      x = "Predictor",
      y = "Media del valor absoluto SHAP (escala de margen)"
    ) +
    theme_minimal(base_size = 11)
  
  ggsave(
    paste0(
      "outputs/20_6_SHAP_",
      nombre,
      ".png"
    ),
    grafica,
    width = 12,
    height = 8,
    dpi = 300
  )
  
  # ==========================================================
  # 11. INFORMAR RESULTADOS
  # ==========================================================
  
  cat("\nTOP 15 VARIABLES SHAP:\n")
  
  print(
    head(
      importancia_original,
      15
    )
  )
  
  resultado <- data.table(
    
    escenario = nombre,
    
    filas_prueba = nrow(matriz_test),
    
    columnas = ncol(matriz_test),
    
    predictores_originales = length(predictores),
    
    error_aditividad = error_aditividad
    
  )
  
  rm(
    obj,
    prep,
    x_completo,
    matriz,
    matriz_test,
    dtest,
    shap,
    shap_x,
    shap_original,
    margen,
    predicho,
    mapa,
    muestra
  )
  
  gc()
  
  resultado
}

# ============================================================
# 12. EJECUTAR LOS TRES MODELOS
# ============================================================

for (nombre in names(rutas)) {
  
  validaciones[[nombre]] <- calcular_shap(
    rutas[[nombre]],
    nombre
  )
  
}

# ============================================================
# 13. CONSOLIDAR VALIDACIONES
# ============================================================

resumen_validacion <- rbindlist(
  validaciones
)

fwrite(
  resumen_validacion,
  "outputs/20_6_validacion_SHAP.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 20.6 FINALIZADO CORRECTAMENTE\n")
cat("============================================\n")

print(resumen_validacion)

















# COPIAR TODAS LAS GRAFICAS A REPORTS

dir.create(
  "reports/figures",
  recursive = TRUE,
  showWarnings = FALSE
)

imagenes <- list.files(
  "outputs",
  pattern = "\\.png$",
  full.names = TRUE,
  ignore.case = TRUE
)

file.copy(
  imagenes,
  "reports/figures",
  overwrite = TRUE
)

cat("Imagenes copiadas:", length(imagenes), "\n")