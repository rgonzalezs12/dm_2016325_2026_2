
# ============================================================
# TALLER 3 - SCRIPT 15 DEFINITIVO
# MODELAMIENTO PREDICTIVO DE COSTOS HOSPITALARIOS
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(Matrix)
library(ranger)
library(xgboost)

set.seed(20261205)

# ============================================================
# 1. CONFIGURACION
# ============================================================

hilos <- parallel::detectCores(logical = FALSE)

if (is.na(hilos)) hilos <- 2L

hilos <- max(1L, min(8L, hilos - 1L))

MAX_RONDAS <- 1200L
PASO_RONDAS <- 50L
PACIENCIA <- 5L

dir.create("outputs", showWarnings = FALSE, recursive = TRUE)

cat("HILOS:", hilos, "\n")
cat("MAXIMO RONDAS XGBOOST:", MAX_RONDAS, "\n")

# ============================================================
# 2. CARGAR ESCENARIOS
# ============================================================

rutas <- c(
  PRINCIPAL = "data/processed/base_modelado_n18_principal.rds",
  SOLICITADO = "data/processed/base_modelado_n18_ampliado.rds"
)

rutas <- rutas[file.exists(rutas)]

if (length(rutas) == 0) {
  stop("No se encontraron bases de modelamiento.")
}

bases <- lapply(rutas, function(r) {
  
  x <- readRDS(r)
  setDT(x)
  x
  
})

# ============================================================
# 3. NORMALIZAR BASES
# ============================================================

normalizar_base <- function(datos, nombre) {
  
  obligatorias <- c(
    "ID_REGISTRO",
    "GRUPO_SPLIT",
    "VAL_TOT",
    "ANIO_INTER_MODEL"
  )
  
  faltantes <- setdiff(obligatorias, names(datos))
  
  if (length(faltantes) > 0) {
    stop(
      "Faltan variables en ", nombre, ": ",
      paste(faltantes, collapse = ", ")
    )
  }
  
  datos[, ID_REGISTRO := as.character(ID_REGISTRO)]
  
  datos[, GRUPO_SPLIT := as.character(GRUPO_SPLIT)]
  
  datos[, VAL_TOT := as.numeric(VAL_TOT)]
  
  datos[, ANIO_INTER_MODEL := as.integer(
    ANIO_INTER_MODEL
  )]
  
  if (
    anyNA(datos$ID_REGISTRO) ||
    anyDuplicated(datos$ID_REGISTRO) > 0
  ) {
    stop("ID_REGISTRO inválido en ", nombre)
  }
  
  if (
    anyNA(datos$GRUPO_SPLIT) ||
    anyNA(datos$VAL_TOT) ||
    anyNA(datos$ANIO_INTER_MODEL) ||
    any(!is.finite(datos$VAL_TOT))
  ) {
    stop("Existen datos faltantes o inválidos en ", nombre)
  }
  
  if (any(datos$VAL_TOT < 0)) {
    stop("Existen costos negativos.")
  }
  
  datos[
    ,
    PARTICION := fcase(
      ANIO_INTER_MODEL == 2024L, "ENTRENAMIENTO",
      ANIO_INTER_MODEL == 2025L, "PRUEBA",
      default = "EXCLUIR"
    )
  ]
  
  cat("\nESCENARIO:", nombre, "\n")
  
  print(datos[, .N, by = PARTICION])
  
  datos
}

for (nombre in names(bases)) {
  
  bases[[nombre]] <- normalizar_base(
    bases[[nombre]],
    nombre
  )
  
}

# ============================================================
# 4. ALINEAR ESCENARIOS
# ============================================================

referencia <- if ("PRINCIPAL" %in% names(bases)) {
  bases[["PRINCIPAL"]]
} else {
  bases[[1]]
}

for (nombre in names(bases)) {
  
  x <- bases[[nombre]]
  
  posiciones <- match(
    referencia$ID_REGISTRO,
    x$ID_REGISTRO
  )
  
  if (anyNA(posiciones) || nrow(x) != nrow(referencia)) {
    stop("Los escenarios no contienen los mismos registros: ", nombre)
  }
  
  x <- x[posiciones]
  
  if (
    !identical(x$GRUPO_SPLIT, referencia$GRUPO_SPLIT) ||
    !isTRUE(all.equal(
      x$VAL_TOT,
      referencia$VAL_TOT,
      tolerance = 1e-12
    )) ||
    !identical(
      x$ANIO_INTER_MODEL,
      referencia$ANIO_INTER_MODEL
    )
  ) {
    stop("Inconsistencia entre escenarios: ", nombre)
  }
  
  bases[[nombre]] <- x
}

cat("\nESCENARIOS ALINEADOS CORRECTAMENTE.\n")

# ============================================================
# 5. PARTICION TEMPORAL
# ============================================================

train_completo <- referencia[
  PARTICION == "ENTRENAMIENTO"
]

test_referencia <- referencia[
  PARTICION == "PRUEBA"
]

if (nrow(train_completo) == 0 ||
    nrow(test_referencia) == 0) {
  stop("No hay registros suficientes.")
}

grupos_compartidos <- intersect(
  unique(train_completo$GRUPO_SPLIT),
  unique(test_referencia$GRUPO_SPLIT)
)

if (length(grupos_compartidos) > 0) {
  stop("Hay AIH compartidas entre entrenamiento y prueba.")
}

cat("\n========== PARTICION TEMPORAL ==========\n")

cat("ENTRENAMIENTO 2024:", nrow(train_completo), "\n")
cat("PRUEBA 2025:", nrow(test_referencia), "\n")
cat("EXCLUIDOS 2023:",
    sum(referencia$PARTICION == "EXCLUIR"), "\n")

# ============================================================
# 6. VALIDACION INTERNA POR GRUPOS
# ============================================================

grupos <- train_completo[
  ,
  .(costo_grupo = mean(VAL_TOT)),
  by = GRUPO_SPLIT
]

setorder(grupos, costo_grupo)

grupos[
  ,
  ESTRATO := pmin(
    10L,
    ceiling(seq_len(.N) * 10 / .N)
  )
]

set.seed(20261205)

valid_ids <- grupos[
  ,
  {
    ids <- sample(as.character(GRUPO_SPLIT))
    
    n_valid <- max(
      1L,
      floor(.N * 0.20)
    )
    
    .(
      GRUPO_SPLIT = ids[seq_len(n_valid)]
    )
  },
  by = ESTRATO
][["GRUPO_SPLIT"]]

train_groups <- setdiff(
  unique(train_completo$GRUPO_SPLIT),
  valid_ids
)

train_ids <- train_completo[
  GRUPO_SPLIT %chin% train_groups
]

valid_ids_data <- train_completo[
  GRUPO_SPLIT %chin% valid_ids
]

cat("\nENTRENAMIENTO INTERNO:", nrow(train_ids), "\n")
cat("VALIDACION INTERNA:", nrow(valid_ids_data), "\n")

# ============================================================
# 7. CONTROL DE FUGA DE INFORMACION
# ENFOQUE A: PREDICCION DESDE EL INGRESO
# ============================================================

variables_postingreso <- c(
  
  "IDENT_DESC_MODEL",
  "COBRANCA_COD_MODEL",
  "MORTE_DESC_MODEL",
  
  "MARCA_UTI_COD_MODEL",
  "MARCA_UCI_COD_MODEL",
  
  "UTI_MES_TO_MODEL",
  "UTI_INT_TO_MODEL",
  
  "DIAS_PERM_MODEL",
  "QT_DIARIAS_MODEL",
  "DIAR_ACOM_MODEL",
  
  "FLAG_DIAG_SECUNDARIO_MODEL",
  "N_DIAG_SECUNDARIOS_MODEL",
  "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
  "N_CAPITULOS_SECUNDARIOS_MODEL",
  
  "PROC_SOLIC_PREF4_MODEL",
  "PROC_REA_PREF4_MODEL",
  
  "COMPLEX_COD_MODEL",
  "FINANC_COD_MODEL",
  "FAEC_TP_COD_MODEL",
  "GESTOR_COD_COD_MODEL",
  
  paste0(
    "TPDISEC",
    1:9,
    "_COD_MODEL"
  ),
  
  paste0(
    "N_SEC_CAP_",
    c(
      "I", "II", "III", "IV", "V", "VI",
      "VII", "VIII", "IX", "X", "XI", "XII",
      "XIII", "XIV", "XV", "XVI", "XVII",
      "XVIII", "XIX", "XX", "XXI", "XXII"
    )
  )
  
)

# ============================================================
# 8. PREPARAR VARIABLES
# ============================================================

limpiar_texto <- function(x) {
  
  x <- as.character(x)
  
  x <- iconv(
    x,
    from = "",
    to = "UTF-8",
    sub = ""
  )
  
  x[is.na(x)] <- "SIN_DATO"
  
  x <- trimws(x)
  
  x[!nzchar(x)] <- "SIN_DATO"
  
  x
}

obtener_predictores <- function(datos) {
  
  candidatos <- grep(
    "_MODEL$",
    names(datos),
    value = TRUE
  )
  
  candidatos <- setdiff(
    candidatos,
    variables_postingreso
  )
  
  candidatos <- candidatos[
    !grepl("^TPDISEC[0-9]+_COD_MODEL$", candidatos) &
      !grepl("^N_SEC_CAP_", candidatos)
  ]
  
  if (length(candidatos) == 0) {
    stop("No hay predictores disponibles.")
  }
  
  candidatos
}

preparar_datos <- function(
    entrenamiento,
    nuevos,
    max_niveles = 200
) {
  
  entrenamiento <- as.data.frame(entrenamiento)
  nuevos <- as.data.frame(nuevos)
  
  for (v in names(entrenamiento)) {
    
    a <- entrenamiento[[v]]
    b <- nuevos[[v]]
    
    if (is.numeric(a) || is.integer(a) || is.logical(a)) {
      
      a <- as.numeric(a)
      b <- as.numeric(b)
      
      a[!is.finite(a)] <- NA_real_
      b[!is.finite(b)] <- NA_real_
      
      mediana <- median(a, na.rm = TRUE)
      
      if (!is.finite(mediana)) {
        mediana <- 0
      }
      
      a[is.na(a)] <- mediana
      b[is.na(b)] <- mediana
      
      entrenamiento[[v]] <- a
      nuevos[[v]] <- b
      
    } else {
      
      a <- limpiar_texto(a)
      b <- limpiar_texto(b)
      
      frecuencias <- sort(
        table(a),
        decreasing = TRUE
      )
      
      if (length(frecuencias) > max_niveles) {
        
        conservar <- names(frecuencias)[
          seq_len(max_niveles - 1L)
        ]
        
        a[!a %chin% conservar] <- "OTROS"
        
      }
      
      niveles <- unique(a)
      
      desconocidos <- !b %chin% niveles
      
      if (any(desconocidos)) {
        
        destino <- if ("OTROS" %in% niveles) {
          "OTROS"
        } else {
          names(frecuencias)[1]
        }
        
        b[desconocidos] <- destino
        
      }
      
      entrenamiento[[v]] <- factor(
        a,
        levels = niveles
      )
      
      nuevos[[v]] <- factor(
        b,
        levels = niveles
      )
      
    }
    
  }
  
  constantes <- names(entrenamiento)[
    vapply(
      entrenamiento,
      function(x) uniqueN(x) <= 1,
      logical(1)
    )
  ]
  
  if (length(constantes) > 0) {
    
    entrenamiento <- entrenamiento[
      ,
      !names(entrenamiento) %in% constantes,
      drop = FALSE
    ]
    
    nuevos <- nuevos[
      ,
      !names(nuevos) %in% constantes,
      drop = FALSE
    ]
    
  }
  
  if (ncol(entrenamiento) == 0) {
    stop("No quedaron predictores después del preprocesamiento.")
  }
  
  list(
    train = entrenamiento,
    new = nuevos,
    constantes = constantes
  )
}

# ============================================================
# 9. MATRICES XGBOOST
# ============================================================

crear_matrices <- function(prep) {
  
  n_train <- nrow(prep$train)
  
  combinado <- rbind(
    prep$train,
    prep$new
  )
  
  matriz <- Matrix::sparse.model.matrix(
    ~ . - 1,
    data = combinado
  )
  
  list(
    
    train = matriz[
      seq_len(n_train),
      ,
      drop = FALSE
    ],
    
    new = matriz[
      seq.int(n_train + 1L, nrow(matriz)),
      ,
      drop = FALSE
    ]
    
  )
}

# ============================================================
# 10. METRICAS
# ============================================================

calcular_metricas <- function(y, pred) {
  
  pred <- pmax(0, as.numeric(pred))
  
  denominador <- sum(y)
  
  wape <- if (denominador > 0) {
    100 * sum(abs(y - pred)) / denominador
  } else {
    NA_real_
  }
  
  data.table(
    
    WAPE = wape,
    
    MAE = mean(abs(y - pred)),
    
    RMSE = sqrt(mean((y - pred)^2)),
    
    SESGO_PCT = if (denominador > 0) {
      100 * sum(pred - y) / denominador
    } else {
      NA_real_
    }
    
  )
}

factor_calibracion <- function(y, pred) {
  
  if (sum(pred) <= 0) return(1)
  
  sum(y) / sum(pred)
}

# ============================================================
# 11. PARAMETROS XGBOOST
# ============================================================

parametros_xgb <- function() {
  
  list(
    
    objective = "reg:tweedie",
    
    tweedie_variance_power = 1.5,
    
    eta = 0.04,
    
    max_depth = 6,
    
    min_child_weight = 10,
    
    subsample = 0.85,
    
    colsample_bytree = 0.85,
    
    lambda = 5,
    
    alpha = 0.1,
    
    tree_method = "hist",
    
    nthread = hilos
    
  )
}

# ============================================================
# 12. XGBOOST SIN EVALUATION_LOG
# ENTRENAMIENTO INCREMENTAL Y VALIDACION EXTERNA
# ============================================================

entrenar_xgb_validacion <- function(
    
  params,
  dtrain,
  dvalid,
  y_valid,
  max_rounds = 1200L,
  step = 50L,
  patience = 5L
  
) {
  
  if (!"xgb_model" %in% names(
    formals(xgboost::xgb.train)
  )) {
    stop("La version de XGBoost no admite entrenamiento incremental.")
  }
  
  archivo_mejor <- tempfile(
    fileext = ".model"
  )
  
  on.exit(
    unlink(archivo_mejor),
    add = TRUE
  )
  
  modelo <- NULL
  
  mejor_mae <- Inf
  
  mejor_ronda <- 0L
  
  sin_mejora <- 0L
  
  historial <- list()
  
  rondas_actuales <- 0L
  
  cat("\nINICIO DE ENTRENAMIENTO XGBOOST\n")
  
  for (inicio in seq(
    1L,
    max_rounds,
    by = step
  )) {
    
    agregar <- min(
      step,
      max_rounds - rondas_actuales
    )
    
    argumentos <- list(
      
      params = params,
      
      data = dtrain,
      
      nrounds = agregar,
      
      verbose = 0
      
    )
    
    if (!is.null(modelo)) {
      
      argumentos$xgb_model <- modelo
      
    }
    
    modelo <- do.call(
      xgboost::xgb.train,
      argumentos
    )
    
    rondas_actuales <- rondas_actuales + agregar
    
    # Prediccion directa sobre validacion.
    # No se consulta evaluation_log.
    
    pred <- predict(
      modelo,
      dvalid
    )
    
    mae <- mean(
      abs(y_valid - pred)
    )
    
    historial[[length(historial) + 1L]] <- data.table(
      
      iteracion = rondas_actuales,
      
      MAE_validacion = mae
      
    )
    
    cat(
      "Rondas:",
      rondas_actuales,
      "| MAE:",
      round(mae, 4),
      "\n"
    )
    
    if (is.finite(mae) && mae < mejor_mae) {
      
      mejor_mae <- mae
      
      mejor_ronda <- rondas_actuales
      
      # Guardar el mejor modelo en disco.
      # Asi no dependemos de evaluation_log.
      
      xgboost::xgb.save(
        modelo,
        archivo_mejor
      )
      
      sin_mejora <- 0L
      
    } else {
      
      sin_mejora <- sin_mejora + 1L
      
    }
    
    if (sin_mejora >= patience) {
      
      cat("\nDETENCION TEMPRANA.\n")
      
      break
      
    }
    
  }
  
  if (
    mejor_ronda == 0L ||
    !file.exists(archivo_mejor)
  ) {
    stop("No se pudo guardar el mejor modelo XGBoost.")
  }
  
  # Recuperar el modelo con menor MAE.
  
  mejor_modelo <- xgboost::xgb.load(
    archivo_mejor
  )
  
  list(
    
    modelo = mejor_modelo,
    
    mejor_ronda = mejor_ronda,
    
    mejor_mae = mejor_mae,
    
    historial = rbindlist(historial)
    
  )
  
}

# ============================================================
# 13. ENTRENAMIENTO Y COMPARACION
# ============================================================

comparaciones <- list()

configuraciones <- list()

for (escenario in names(bases)) {
  
  cat("\n============================================\n")
  cat("ESCENARIO:", escenario, "\n")
  cat("============================================\n")
  
  datos <- bases[[escenario]]
  
  predictores <- obtener_predictores(datos)
  
  cat(
    "\nPredictores disponibles:",
    length(predictores),
    "\n"
  )
  
  fwrite(
    data.table(
      predictor = predictores
    ),
    paste0(
      "outputs/15_predictores_",
      escenario,
      ".csv"
    ),
    bom = TRUE
  )
  
  entrenamiento <- datos[
    PARTICION == "ENTRENAMIENTO" &
      GRUPO_SPLIT %chin% train_groups
  ]
  
  validacion <- datos[
    PARTICION == "ENTRENAMIENTO" &
      GRUPO_SPLIT %chin% valid_ids
  ]
  
  y_train <- entrenamiento$VAL_TOT
  
  y_valid <- validacion$VAL_TOT
  
  x_train <- entrenamiento[, ..predictores]
  
  x_valid <- validacion[, ..predictores]
  
  # ----------------------------------------------------------
  # 13.1 RANGER
  # ----------------------------------------------------------
  
  cat("\nENTRENANDO RANGER...\n")
  
  prep_ranger <- preparar_datos(
    x_train,
    x_valid,
    max_niveles = 50
  )
  
  datos_ranger <- data.frame(
    
    VAL_TOT = y_train,
    
    prep_ranger$train
    
  )
  
  modelo_ranger <- ranger::ranger(
    
    dependent.variable.name = "VAL_TOT",
    
    data = datos_ranger,
    
    num.trees = 350,
    
    mtry = max(
      1L,
      floor(sqrt(ncol(prep_ranger$train)))
    ),
    
    min.node.size = 10,
    
    respect.unordered.factors = "order",
    
    importance = "impurity",
    
    num.threads = hilos
    
  )
  
  pred_ranger <- predict(
    
    modelo_ranger,
    
    data = prep_ranger$new,
    
    num.threads = hilos
    
  )$predictions
  
  cal_ranger <- factor_calibracion(
    y_valid,
    pred_ranger
  )
  
  met_raw <- calcular_metricas(
    y_valid,
    pred_ranger
  )
  
  met <- calcular_metricas(
    y_valid,
    pred_ranger * cal_ranger
  )
  
  comparaciones[[length(comparaciones) + 1L]] <- data.table(
    
    escenario = escenario,
    
    modelo = "RANGER",
    
    predictores = length(predictores),
    
    iteraciones = 350L,
    
    factor_cal = cal_ranger,
    
    WAPE_sin_calibrar = met_raw$WAPE,
    
    WAPE = met$WAPE,
    
    MAE = met$MAE,
    
    RMSE = met$RMSE,
    
    SESGO_PCT = met$SESGO_PCT
    
  )
  
  clave <- paste(
    escenario,
    "RANGER",
    sep = "__"
  )
  
  configuraciones[[clave]] <- list(
    
    predictores = predictores,
    
    iteraciones = 350L,
    
    factor = cal_ranger
    
  )
  
  rm(
    modelo_ranger,
    datos_ranger,
    prep_ranger
  )
  
  gc()
  
  # ----------------------------------------------------------
  # 13.2 XGBOOST TWEEDIE
  # ----------------------------------------------------------
  
  cat("\nENTRENANDO XGBOOST TWEEDIE...\n")
  
  prep_xgb <- preparar_datos(
    x_train,
    x_valid,
    max_niveles = 300
  )
  
  matrices <- crear_matrices(
    prep_xgb
  )
  
  dtrain <- xgboost::xgb.DMatrix(
    
    data = matrices$train,
    
    label = y_train,
    
    nthread = hilos
    
  )
  
  dvalid <- xgboost::xgb.DMatrix(
    
    data = matrices$new,
    
    label = y_valid,
    
    nthread = hilos
    
  )
  
  resultado_xgb <- entrenar_xgb_validacion(
    
    params = parametros_xgb(),
    
    dtrain = dtrain,
    
    dvalid = dvalid,
    
    y_valid = y_valid,
    
    max_rounds = MAX_RONDAS,
    
    step = PASO_RONDAS,
    
    patience = PACIENCIA
    
  )
  
  mejor_iteracion <- resultado_xgb$mejor_ronda
  
  modelo_xgb <- resultado_xgb$modelo
  
  pred_xgb <- predict(
    modelo_xgb,
    dvalid
  )
  
  cal_xgb <- factor_calibracion(
    y_valid,
    pred_xgb
  )
  
  met_raw <- calcular_metricas(
    y_valid,
    pred_xgb
  )
  
  met <- calcular_metricas(
    y_valid,
    pred_xgb * cal_xgb
  )
  
  comparaciones[[length(comparaciones) + 1L]] <- data.table(
    
    escenario = escenario,
    
    modelo = "XGBOOST_TWEEDIE",
    
    predictores = length(predictores),
    
    iteraciones = mejor_iteracion,
    
    factor_cal = cal_xgb,
    
    WAPE_sin_calibrar = met_raw$WAPE,
    
    WAPE = met$WAPE,
    
    MAE = met$MAE,
    
    RMSE = met$RMSE,
    
    SESGO_PCT = met$SESGO_PCT
    
  )
  
  clave <- paste(
    escenario,
    "XGBOOST_TWEEDIE",
    sep = "__"
  )
  
  configuraciones[[clave]] <- list(
    
    predictores = predictores,
    
    iteraciones = mejor_iteracion,
    
    factor = cal_xgb
    
  )
  
  fwrite(
    resultado_xgb$historial,
    paste0(
      "outputs/15_historial_xgb_",
      escenario,
      ".csv"
    ),
    bom = TRUE
  )
  
  rm(
    modelo_xgb,
    dtrain,
    dvalid,
    matrices,
    prep_xgb,
    resultado_xgb
  )
  
  gc()
  
}

# ============================================================
# 14. COMPARACION DE MODELOS
# ============================================================

comparacion <- rbindlist(
  comparaciones,
  use.names = TRUE,
  fill = TRUE
)

setorder(
  comparacion,
  WAPE
)

cat("\n============================================\n")
cat("COMPARACION DE MODELOS EN VALIDACION\n")
cat("============================================\n")

print(comparacion)

fwrite(
  comparacion,
  "outputs/15_comparacion_validacion.csv",
  bom = TRUE
)

# ============================================================
# 15. SELECCION DEL GANADOR
# ============================================================

ganador <- comparacion[1]

nombre_ganador <- paste(
  
  ganador$escenario,
  
  ganador$modelo,
  
  sep = "__"
  
)

config_ganador <- configuraciones[[nombre_ganador]]

if (is.null(config_ganador)) {
  
  stop("No se encontro la configuracion ganadora.")
  
}

cat("\nMODELO GANADOR:\n")

print(ganador)

# ============================================================
# 16. PREPARACION FINAL
# ============================================================

datos_final <- bases[[ganador$escenario]]

predictores <- config_ganador$predictores

train_final <- datos_final[
  PARTICION == "ENTRENAMIENTO"
]

test_final <- datos_final[
  PARTICION == "PRUEBA"
]

x_train_final <- train_final[, ..predictores]

x_test_final <- test_final[, ..predictores]

y_train_final <- train_final$VAL_TOT

y_test <- test_final$VAL_TOT

factor_final <- config_ganador$factor

# ============================================================
# 17. REENTRENAR GANADOR RANGER
# ============================================================

if (ganador$modelo == "RANGER") {
  
  cat("\nREENTRENANDO RANGER FINAL...\n")
  
  prep_final <- preparar_datos(
    
    x_train_final,
    
    x_test_final,
    
    max_niveles = 50
    
  )
  
  datos_final_ranger <- data.frame(
    
    VAL_TOT = y_train_final,
    
    prep_final$train
    
  )
  
  modelo_final <- ranger::ranger(
    
    dependent.variable.name = "VAL_TOT",
    
    data = datos_final_ranger,
    
    num.trees = 350,
    
    mtry = max(
      1L,
      floor(sqrt(ncol(prep_final$train)))
    ),
    
    min.node.size = 10,
    
    respect.unordered.factors = "order",
    
    importance = "impurity",
    
    num.threads = hilos
    
  )
  
  pred_test_raw <- predict(
    
    modelo_final,
    
    data = prep_final$new,
    
    num.threads = hilos
    
  )$predictions
  
  vi <- modelo_final$variable.importance
  
  importancia <- data.table(
    
    Feature = names(vi),
    
    Importance = as.numeric(vi)
    
  )
  
  setorder(
    importancia,
    -Importance
  )
  
}

# ============================================================
# 18. REENTRENAR GANADOR XGBOOST
# ============================================================

if (ganador$modelo == "XGBOOST_TWEEDIE") {
  
  cat("\nREENTRENANDO XGBOOST FINAL...\n")
  
  prep_final <- preparar_datos(
    
    x_train_final,
    
    x_test_final,
    
    max_niveles = 300
    
  )
  
  matrices_finales <- crear_matrices(
    prep_final
  )
  
  dtrain_final <- xgboost::xgb.DMatrix(
    
    data = matrices_finales$train,
    
    label = y_train_final,
    
    nthread = hilos
    
  )
  
  dtest_final <- xgboost::xgb.DMatrix(
    
    data = matrices_finales$new,
    
    nthread = hilos
    
  )
  
  modelo_final <- xgboost::xgb.train(
    
    params = parametros_xgb(),
    
    data = dtrain_final,
    
    nrounds = as.integer(
      config_ganador$iteraciones
    ),
    
    verbose = 0
    
  )
  
  pred_test_raw <- predict(
    
    modelo_final,
    
    dtest_final
    
  )
  
  importancia <- as.data.table(
    
    xgboost::xgb.importance(
      model = modelo_final
    )
    
  )
  
}

# ============================================================
# 19. EVALUACION DEFINITIVA 2025
# ============================================================

pred_test <- pmax(
  
  0,
  
  as.numeric(pred_test_raw) * factor_final
  
)

metricas_raw <- calcular_metricas(
  
  y_test,
  
  pred_test_raw
  
)

metricas_cal <- calcular_metricas(
  
  y_test,
  
  pred_test
  
)

metricas_test <- data.table(
  
  escenario = ganador$escenario,
  
  modelo = ganador$modelo,
  
  registros_test = length(y_test),
  
  factor_calibracion = factor_final,
  
  WAPE_sin_calibrar = metricas_raw$WAPE,
  
  WAPE = metricas_cal$WAPE,
  
  MAE = metricas_cal$MAE,
  
  RMSE = metricas_cal$RMSE,
  
  SESGO_PCT = metricas_cal$SESGO_PCT
  
)

cat("\n============================================\n")
cat("RESULTADOS DEFINITIVOS EN PRUEBA 2025\n")
cat("============================================\n")

print(metricas_test)

fwrite(
  
  metricas_test,
  
  "outputs/15_metricas_test.csv",
  
  bom = TRUE
  
)

# ============================================================
# 20. PREDICCIONES INDIVIDUALES
# ============================================================

predicciones <- data.table(
  
  ID_REGISTRO = test_final$ID_REGISTRO,
  
  GRUPO_SPLIT = test_final$GRUPO_SPLIT,
  
  ANIO = test_final$ANIO_INTER_MODEL,
  
  VAL_TOT = y_test,
  
  PREDICCION = pred_test,
  
  ERROR_ABSOLUTO = abs(
    y_test - pred_test
  ),
  
  ERROR_PORCENTUAL = fifelse(
    
    y_test > 0,
    
    100 * abs(y_test - pred_test) / y_test,
    
    NA_real_
    
  )
  
)

for (v in c(
  
  "ESPEC_COD_MODEL",
  
  "REGION_BR_MODEL",
  
  "UF_ARCHIVO_MODEL"
  
)) {
  
  if (v %in% names(test_final)) {
    
    predicciones[, (v) := test_final[[v]]]
    
  }
  
}

fwrite(
  
  predicciones,
  
  "outputs/15_predicciones_test.csv",
  
  bom = TRUE
  
)

# ============================================================
# 21. METRICAS POR ESPECIALIDAD
# ============================================================

if ("ESPEC_COD_MODEL" %in% names(test_final)) {
  
  temporal <- data.table(
    
    especialidad = as.character(
      test_final$ESPEC_COD_MODEL
    ),
    
    observado = y_test,
    
    predicho = pred_test
    
  )
  
  metricas_especialidad <- temporal[
    
    ,
    
    .(
      
      registros = .N,
      
      costo_total = sum(observado),
      
      costo_medio = mean(observado),
      
      WAPE = if (sum(observado) > 0) {
        
        100 * sum(
          abs(observado - predicho)
        ) / sum(observado)
        
      } else {
        
        NA_real_
        
      },
      
      MAE = mean(
        abs(observado - predicho)
      )
      
    ),
    
    by = especialidad
    
  ]
  
  setorder(
    metricas_especialidad,
    -registros
  )
  
  fwrite(
    
    metricas_especialidad,
    
    "outputs/15_metricas_especialidad.csv",
    
    bom = TRUE
    
  )
  
}

# ============================================================
# 22. IMPORTANCIA DE VARIABLES
# ============================================================

fwrite(
  
  importancia,
  
  "outputs/15_importancia_variables.csv",
  
  bom = TRUE
  
)

# ============================================================
# 23. GUARDAR MODELO DEFINITIVO
# ============================================================

preprocesamiento <- lapply(
  
  prep_final$train,
  
  function(x) {
    
    if (is.factor(x)) {
      
      list(
        
        tipo = "factor",
        
        niveles = levels(x)
        
      )
      
    } else {
      
      list(
        
        tipo = "numerico"
        
      )
      
    }
    
  }
  
)

resultado_final <- list(
  
  modelo = modelo_final,
  
  algoritmo = ganador$modelo,
  
  escenario = ganador$escenario,
  
  predictores = predictores,
  
  iteraciones = config_ganador$iteraciones,
  
  factor_calibracion = factor_final,
  
  metricas_validacion = ganador,
  
  metricas_test = metricas_test,
  
  importancia = importancia,
  
  preprocesamiento = preprocesamiento
  
)

saveRDS(
  
  resultado_final,
  
  "data/processed/modelo_final_temporal_n18.rds",
  
  compress = "gzip"
  
)

# ============================================================
# 24. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 15 FINALIZADO\n")
cat("============================================\n")

cat("Escenario:", ganador$escenario, "\n")

cat("Modelo:", ganador$modelo, "\n")

cat("Predictores:", length(predictores), "\n")

cat("Iteraciones:", config_ganador$iteraciones, "\n")

cat("Registros prueba:", length(y_test), "\n")

cat("WAPE validacion:", ganador$WAPE, "%\n")

cat("WAPE prueba:", metricas_test$WAPE, "%\n")

cat("\nARCHIVOS GENERADOS:\n")

cat("outputs/15_comparacion_validacion.csv\n")

cat("outputs/15_metricas_test.csv\n")

cat("outputs/15_predicciones_test.csv\n")

cat("outputs/15_importancia_variables.csv\n")

cat("outputs/15_metricas_especialidad.csv\n")

cat("data/processed/modelo_final_temporal_n18.rds\n")

cat("\n============================================\n")
cat("PROCESO COMPLETADO\n")
cat("============================================\n")








library(data.table)

# 1. IMPORTANCIA DE VARIABLES

imp <- fread(
  "outputs/15_importancia_variables.csv"
)

if ("Gain" %in% names(imp)) {
  setorder(imp, -Gain)
}

cat("\n========== TOP 20 VARIABLES ==========\n")

print(head(imp, 20))


# 2. COMPARAR LOS PREDICTORES

principal <- fread(
  "outputs/15_predictores_PRINCIPAL.csv"
)$predictor

solicitado <- fread(
  "outputs/15_predictores_SOLICITADO.csv"
)$predictor

cat("\n========== DIFERENCIAS ENTRE ESCENARIOS ==========\n")

cat(
  "Predictores PRINCIPAL:",
  length(principal), "\n"
)

cat(
  "Predictores SOLICITADO:",
  length(solicitado), "\n"
)

cat("\nSolo PRINCIPAL:\n")
print(setdiff(principal, solicitado))

cat("\nSolo SOLICITADO:\n")
print(setdiff(solicitado, principal))

cat(
  "\n¿Son idénticos los predictores?:",
  setequal(principal, solicitado),
  "\n"
)


# 3. RESULTADOS POR ESPECIALIDAD

ruta_esp <- "outputs/15_metricas_especialidad.csv"

if (file.exists(ruta_esp)) {
  
  esp <- fread(ruta_esp)
  
  setorder(esp, -registros)
  
  cat("\n========== TOP 15 ESPECIALIDADES ==========\n")
  
  print(head(esp, 15))
  
}











library(data.table)

# ============================================================
# AUDITORIA DE DIFERENCIAS ENTRE ESCENARIOS
# ============================================================

principal <- readRDS(
  "data/processed/base_modelado_n18_principal.rds"
)

solicitado <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(principal)
setDT(solicitado)

# Alinear por identificador
pos <- match(
  principal$ID_REGISTRO,
  solicitado$ID_REGISTRO
)

stopifnot(!anyNA(pos))

solicitado <- solicitado[pos]

# Cargar predictores
predictores <- fread(
  "outputs/15_predictores_PRINCIPAL.csv"
)$predictor

# Comparar valores
diferencias <- rbindlist(
  lapply(predictores, function(v) {
    
    a <- principal[[v]]
    b <- solicitado[[v]]
    
    if (is.numeric(a) && is.numeric(b)) {
      
      d <- xor(is.na(a), is.na(b))
      
      ok <- !is.na(a) & !is.na(b)
      
      d[ok] <- abs(a[ok] - b[ok]) > 1e-12
      
    } else {
      
      a <- as.character(a)
      b <- as.character(b)
      
      d <- xor(is.na(a), is.na(b))
      
      ok <- !is.na(a) & !is.na(b)
      
      d[ok] <- a[ok] != b[ok]
      
    }
    
    d[is.na(d)] <- TRUE
    
    data.table(
      variable = v,
      diferencias = sum(d),
      porcentaje = 100 * mean(d)
    )
    
  })
)

setorder(
  diferencias,
  -diferencias
)

cat("\n========== DIFERENCIAS ENTRE BASES ==========\n")

print(
  diferencias[diferencias > 0],
  if (nrow(diferencias[diferencias > 0]) == 0) {
    "No existen diferencias en los predictores."
  }
)

cat("\n========== COMPARACION DE VARIABLES ==========\n")

cat(
  "VAL_TOT idéntico:",
  isTRUE(all.equal(
    principal$VAL_TOT,
    solicitado$VAL_TOT
  )),
  "\n"
)

cat(
  "Año idéntico:",
  identical(
    principal$ANIO_INTER_MODEL,
    solicitado$ANIO_INTER_MODEL
  ),
  "\n"
)

cat(
  "Especialidad idéntica:",
  identical(
    principal$ESPEC_COD_MODEL,
    solicitado$ESPEC_COD_MODEL
  ),
  "\n"
)

cat("\nAUDITORIA FINALIZADA\n")









# ============================================================
# TALLER 3 - SCRIPT 16.1
# AUDITORIA CORREGIDA DE IMPORTANCIA Y FUGA TEMPORAL
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR INFORMACION ----------------------------------------

ruta_imp <- "outputs/15_importancia_variables.csv"
ruta_pred <- "outputs/15_predictores_PRINCIPAL.csv"

if (!file.exists(ruta_imp) || !file.exists(ruta_pred)) {
  stop("No se encuentran los archivos de importancia o predictores.")
}

imp <- fread(ruta_imp)
pred_principal <- fread(ruta_pred)$predictor

if (!all(c("Feature", "Gain", "Cover", "Frequency") %in% names(imp))) {
  stop("El archivo de importancia no contiene las columnas esperadas.")
}

imp[, Feature := trimws(as.character(Feature))]

pred_principal <- unique(
  trimws(as.character(pred_principal))
)

# 2. RELACIONAR VARIABLES CODIFICADAS CON VARIABLES ORIGINALES

mapear_predictor <- function(feature, predictores) {
  
  if (is.na(feature) || !nzchar(feature)) {
    return(NA_character_)
  }
  
  candidatos <- predictores[
    startsWith(feature, predictores)
  ]
  
  if (length(candidatos) == 0) {
    return(NA_character_)
  }
  
  # Seleccionar el prefijo mas largo
  candidatos[
    which.max(nchar(candidatos))
  ]
}

imp[
  ,
  predictor_original := vapply(
    Feature,
    mapear_predictor,
    FUN.VALUE = character(1),
    predictores = pred_principal
  )
]

imp[
  ,
  tipo_asignacion := fifelse(
    Feature %chin% pred_principal,
    "COINCIDENCIA EXACTA",
    fifelse(
      !is.na(predictor_original),
      "VARIABLE CODIFICADA",
      "SIN ASIGNAR"
    )
  )
]

# 3. AUDITAR ASIGNACION ----------------------------------------

cat("\n========== ASIGNACION DE VARIABLES ==========\n")

cat("Features XGBoost:", nrow(imp), "\n")

cat(
  "Features asignadas:",
  sum(!is.na(imp$predictor_original)),
  "\n"
)

cat(
  "Features sin asignar:",
  sum(is.na(imp$predictor_original)),
  "\n"
)

cat(
  "Gain original:",
  sum(imp$Gain, na.rm = TRUE),
  "\n"
)

cat(
  "Gain asignado:",
  sum(
    imp[!is.na(predictor_original), Gain],
    na.rm = TRUE
  ),
  "\n"
)

# 4. AGRUPAR IMPORTANCIA POR PREDICTOR ORIGINAL ----------------

resumen_imp <- imp[
  !is.na(predictor_original),
  .(
    n_features_codificados = .N,
    
    Gain = sum(Gain, na.rm = TRUE),
    
    Cover = sum(Cover, na.rm = TRUE),
    
    Frequency = sum(Frequency, na.rm = TRUE),
    
    features_codificados = paste(
      Feature,
      collapse = " | "
    )
  ),
  by = .(predictor = predictor_original)
]

# 5. RECUPERAR LOS 26 PREDICTORES ------------------------------

tabla <- merge(
  data.table(predictor = pred_principal),
  resumen_imp,
  by = "predictor",
  all.x = TRUE,
  sort = FALSE
)

tabla[
  ,
  estado_importancia := fifelse(
    is.na(Gain),
    "SIN IMPORTANCIA ASIGNADA",
    "IMPORTANCIA RECUPERADA"
  )
]

tabla[
  ,
  Gain_relativo_pct := 100 * Gain /
    sum(Gain, na.rm = TRUE)
]

setorder(tabla, -Gain)

cat("\n========== IMPORTANCIA POR PREDICTOR ==========\n")

print(tabla)

# 6. IDENTIFICAR FEATURES SIN ASIGNAR --------------------------

sin_asignar <- imp[
  is.na(predictor_original)
]

cat("\n========== FEATURES SIN ASIGNAR ==========\n")

print(sin_asignar)

# 7. CLASIFICACION TEMPORAL ------------------------------------

# Variables demograficas y de fecha de ingreso

disponibles_aparentes <- c(
  "IDADE_ANOS_MODEL",
  "GRUPO_EDAD_MODEL",
  "FLAG_EDAD_EXTREMA_MODEL",
  "SEXO_DESC_MODEL",
  "RACA_COR_DESC_MODEL",
  "NACIONAL_COD_MODEL",
  "ETNIA_COD_MODEL",
  "ANIO_INTER_MODEL",
  "MES_INTER_MODEL",
  "DIA_SEMANA_INTER_MODEL",
  "DIA_MES_INTER_MODEL",
  "FLAG_FIN_SEMANA_MODEL",
  "FLAG_FUERA_MUNICIPIO_MODEL",
  "UF_ARCHIVO_MODEL",
  "REGION_BR_MODEL"
)

# Variables administrativas que requieren verificar
# su momento de registro.

administrativas_revision <- c(
  "ESPEC_COD_MODEL",
  "CAR_INT_COD_MODEL",
  "CBOR_COD_MODEL",
  "CNAER_COD_MODEL",
  "GESTAO_COD_MODEL",
  "GESTOR_TP_COD_MODEL",
  "HOMONIMO_COD_MODEL",
  "NAT_JUR_COD_MODEL",
  "REGCT_COD_MODEL",
  "VINCPREV_COD_MODEL"
)

# Diagnostico que requiere verificar si estaba disponible
# al momento del ingreso.

diagnostico_revision <- c(
  "SUBTIPO_N18_MODEL"
)

tabla[
  ,
  disponibilidad_temporal := fcase(
    
    predictor %chin% disponibles_aparentes,
    "APARENTEMENTE DISPONIBLE AL INGRESO",
    
    predictor %chin% administrativas_revision,
    "VERIFICAR MOMENTO DE REGISTRO",
    
    predictor %chin% diagnostico_revision,
    "VERIFICAR DIAGNOSTICO AL INGRESO",
    
    default = "REQUIERE REVISION"
  )
]

cat("\n========== AUDITORIA TEMPORAL ==========\n")

print(
  tabla[
    ,
    .(
      predictor,
      Gain,
      Gain_relativo_pct,
      disponibilidad_temporal
    )
  ]
)

# 8. BUSCAR VARIABLES POSTERIORES EN LOS PREDICTORES ----------

posteriores <- c(
  "DIAS_PERM_MODEL",
  "QT_DIARIAS_MODEL",
  "DIAR_ACOM_MODEL",
  "UTI_MES_TO_MODEL",
  "UTI_INT_TO_MODEL",
  "MARCA_UTI_COD_MODEL",
  "MARCA_UCI_COD_MODEL",
  "MORTE_DESC_MODEL",
  "PROC_REA_PREF4_MODEL",
  "FLAG_DIAG_SECUNDARIO_MODEL",
  "N_DIAG_SECUNDARIOS_MODEL",
  "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
  "N_CAPITULOS_SECUNDARIOS_MODEL"
)

post_seleccionados <- intersect(
  pred_principal,
  posteriores
)

cat("\n========== VARIABLES POSTERIORES ==========\n")

print(post_seleccionados)

cat(
  "Cantidad de variables posteriores seleccionadas:",
  length(post_seleccionados),
  "\n"
)

# 9. RESUMEN FINAL ----------------------------------------------

cat("\n========== RESUMEN FINAL ==========\n")

print(
  tabla[
    ,
    .(
      predictores = .N,
      con_importancia = sum(!is.na(Gain)),
      sin_importancia = sum(is.na(Gain)),
      Gain_total = sum(Gain, na.rm = TRUE),
      Gain_maximo = max(Gain, na.rm = TRUE)
    )
  ]
)

# 10. GUARDAR INFORMES -------------------------------------------

dir.create(
  "outputs",
  recursive = TRUE,
  showWarnings = FALSE
)

fwrite(
  tabla,
  "outputs/16_1_importancia_agrupada.csv",
  bom = TRUE
)

fwrite(
  imp,
  "outputs/16_1_mapeo_features_xgboost.csv",
  bom = TRUE
)

fwrite(
  sin_asignar,
  "outputs/16_1_features_sin_asignar.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 16.1 FINALIZADO\n")
cat("============================================\n")

























library(data.table)

tabla <- fread(
  "outputs/16_1_importancia_agrupada.csv"
)

tabla[
  is.na(Gain),
  `:=`(
    n_features_codificados = 0L,
    Gain = 0,
    Cover = 0,
    Frequency = 0,
    features_codificados = "NO UTILIZADO EN DIVISIONES",
    estado_importancia = "SIN USO POR XGBOOST"
  )
]

tabla[
  ,
  Gain_relativo_pct := 100 * Gain / sum(Gain)
]

setorder(tabla, -Gain)

fwrite(
  tabla,
  "outputs/16_1_importancia_agrupada_final.csv",
  bom = TRUE
)

print(tabla)













# ============================================================
# SCRIPT 17.1 - LOCALIZAR DICCIONARIO SIH-RD
# ============================================================

library(data.table)

archivos_dic <- list.files(
  ".",
  pattern = "diccionario.*sih.*rd.*\\.csv$",
  recursive = TRUE,
  full.names = TRUE,
  ignore.case = TRUE
)

cat("\nDICCIONARIOS ENCONTRADOS:\n")
print(archivos_dic)

if (length(archivos_dic) > 0) {
  
  dic <- fread(
    archivos_dic[1],
    encoding = "UTF-8"
  )
  
  cat("\nCOLUMNAS DEL DICCIONARIO:\n")
  print(names(dic))
  
  cat("\nPRIMEROS REGISTROS:\n")
  print(head(dic, 10))
  
  palabras <- c(
    "ESPEC",
    "NAT_JUR",
    "GESTOR",
    "REGCT",
    "SUBTIPO",
    "GESTAO",
    "CAR_INT",
    "CBOR",
    "CNAER",
    "VINCPREV",
    "HOMONIMO"
  )
  
  texto <- apply(
    as.data.frame(dic),
    1,
    paste,
    collapse = " "
  )
  
  seleccion <- Reduce(
    `|`,
    lapply(
      palabras,
      function(x) grepl(
        x,
        texto,
        ignore.case = TRUE
      )
    )
  )
  
  cat("\nVARIABLES RELEVANTES DEL DICCIONARIO:\n")
  print(dic[seleccion])
  
} else {
  
  cat("\nNO SE ENCONTRO EL DICCIONARIO SIH-RD\n")
  
}























# ============================================================
# TALLER 3 - SCRIPT 17.2
# AUDITORIA DE TRAZABILIDAD Y FUGA TEMPORAL
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR ARCHIVOS -------------------------------------------

ruta_modelo <- "data/processed/base_modelado_n18_ampliado.rds"
ruta_original <- "data/processed/base_nacional_n18.rds"

rutas_dic <- c(
  "data/metadata/diccionario_sih_rd.csv",
  "diccionario_sih_rd.csv"
)

ruta_dic <- rutas_dic[file.exists(rutas_dic)][1]

ruta_imp <- c(
  "outputs/16_1_importancia_agrupada_final.csv",
  "outputs/16_1_importancia_agrupada.csv"
)

ruta_imp <- ruta_imp[file.exists(ruta_imp)][1]

if (!file.exists(ruta_modelo)) {
  stop("No se encuentra la base ampliada.")
}

if (!file.exists(ruta_original)) {
  stop("No se encuentra la base original.")
}

if (is.na(ruta_dic)) {
  stop("No se encuentra el diccionario SIH-RD.")
}

if (is.na(ruta_imp)) {
  stop("No se encuentra el archivo de importancia.")
}

modelo <- readRDS(ruta_modelo)
original <- readRDS(ruta_original)

setDT(modelo)
setDT(original)

dic <- fread(
  ruta_dic,
  encoding = "UTF-8"
)

imp <- fread(ruta_imp)

dic[, variable_norm := toupper(trimws(variable))]

# 2. DEFINIR TRAZABILIDAD DE LOS PREDICTORES ---------------

mapa <- data.table(
  
  predictor = c(
    "ESPEC_COD_MODEL",
    "UF_ARCHIVO_MODEL",
    "NAT_JUR_COD_MODEL",
    "GESTOR_TP_COD_MODEL",
    "IDADE_ANOS_MODEL",
    "REGCT_COD_MODEL",
    "SUBTIPO_N18_MODEL",
    "DIA_MES_INTER_MODEL",
    "GESTAO_COD_MODEL",
    "REGION_BR_MODEL",
    "MES_INTER_MODEL",
    "CAR_INT_COD_MODEL",
    "FLAG_FUERA_MUNICIPIO_MODEL",
    "DIA_SEMANA_INTER_MODEL",
    "RACA_COR_DESC_MODEL",
    "GRUPO_EDAD_MODEL",
    "SEXO_DESC_MODEL",
    "NACIONAL_COD_MODEL",
    "FLAG_FIN_SEMANA_MODEL",
    "ETNIA_COD_MODEL",
    "VINCPREV_COD_MODEL",
    "HOMONIMO_COD_MODEL",
    "CBOR_COD_MODEL",
    "FLAG_EDAD_EXTREMA_MODEL",
    "ANIO_INTER_MODEL",
    "CNAER_COD_MODEL"
  ),
  
  fuente_sih = c(
    "ESPEC",
    "UF_ARCHIVO",
    "NAT_JUR",
    "GESTOR_TP",
    "NASC;DT_INTER",
    "REGCT",
    "DIAG_PRINC",
    "DT_INTER",
    "GESTAO",
    "UF_ARCHIVO",
    "DT_INTER",
    "CAR_INT",
    "MUNIC_RES;MUNIC_MOV",
    "DT_INTER",
    "RACA_COR",
    "NASC;DT_INTER",
    "SEXO",
    "NACIONAL",
    "DT_INTER",
    "ETNIA",
    "VINCPREV",
    "HOMONIMO",
    "CBOR",
    "NASC;DT_INTER",
    "DT_INTER",
    "CNAER"
  ),
  
  disponibilidad_temporal = c(
    "Verificar momento de asignacion de la especialidad",
    "Metadato de procedencia del archivo",
    "Verificar vigencia de la naturaleza juridica",
    "Verificar momento de autorizacion del gestor",
    "Derivada de nacimiento e ingreso",
    "Verificar vigencia del regimen contractual",
    "Verificar diagnostico registrado al ingreso",
    "Derivada de fecha de ingreso",
    "Verificar vigencia de la gestion hospitalaria",
    "Derivada de procedencia geografica",
    "Derivada de fecha de ingreso",
    "Verificar registro del caracter de internacion",
    "Verificar municipios utilizados en el calculo",
    "Derivada de fecha de ingreso",
    "Dato demografico: verificar captura",
    "Derivada de edad al ingreso",
    "Dato demografico: verificar captura",
    "Dato administrativo del paciente",
    "Derivada de fecha de ingreso",
    "Dato administrativo del paciente",
    "Dato administrativo del paciente",
    "Dato administrativo del paciente",
    "Dato ocupacional del paciente",
    "Derivada de edad al ingreso",
    "Derivada de fecha de ingreso",
    "Dato relacionado con accidente de trabajo"
  )
)

# 3. FUNCION PARA SEPARAR FUENTES -----------------------------

separar_fuentes <- function(x) {
  
  z <- trimws(
    unlist(
      strsplit(x, ";", fixed = TRUE)
    )
  )
  
  z[nzchar(z)]
}

# 4. CONSULTAR EL DICCIONARIO ---------------------------------

obtener_descripcion <- function(x) {
  
  fuentes <- separar_fuentes(x)
  
  indices <- match(
    fuentes,
    dic$variable_norm
  )
  
  descripciones <- dic$descripcion[indices]
  
  descripciones[is.na(descripciones)] <-
    "No aparece en el diccionario"
  
  paste(
    paste0(fuentes, ": ", descripciones),
    collapse = " | "
  )
}

mapa[
  ,
  descripcion_fuente := vapply(
    fuente_sih,
    obtener_descripcion,
    character(1)
  )
]

# 5. COMPROBAR EXISTENCIA DE FUENTES --------------------------

mapa[
  ,
  fuentes_presentes_original := vapply(
    fuente_sih,
    function(x) {
      
      f <- separar_fuentes(x)
      
      paste(
        f[f %chin% names(original)],
        collapse = ";"
      )
      
    },
    character(1)
  )
]

mapa[
  ,
  fuentes_faltantes_original := vapply(
    fuente_sih,
    function(x) {
      
      f <- separar_fuentes(x)
      
      paste(
        f[!f %chin% names(original)],
        collapse = ";"
      )
      
    },
    character(1)
  )
]

mapa[
  ,
  fuentes_en_diccionario := vapply(
    fuente_sih,
    function(x) {
      
      f <- separar_fuentes(x)
      
      paste(
        f[f %chin% dic$variable_norm],
        collapse = ";"
      )
      
    },
    character(1)
  )
]

# 6. INCORPORAR IMPORTANCIA DEL MODELO ------------------------

if (!all(c("predictor", "Gain") %in% names(imp))) {
  stop("El archivo de importancia no tiene predictor y Gain.")
}

tabla <- merge(
  mapa,
  imp[, .(predictor, Gain)],
  by = "predictor",
  all.x = TRUE,
  sort = FALSE
)

gain_total <- sum(imp$Gain, na.rm = TRUE)

tabla[
  ,
  Gain_relativo_pct :=
    100 * Gain / gain_total
]

setorder(tabla, -Gain)

# 7. CREAR DETALLE INDIVIDUAL DE LAS FUENTES ------------------

detalle_fuentes <- rbindlist(
  lapply(seq_len(nrow(mapa)), function(i) {
    
    f <- separar_fuentes(mapa$fuente_sih[i])
    
    data.table(
      predictor = mapa$predictor[i],
      fuente = f
    )
    
  })
)

detalle_fuentes <- merge(
  detalle_fuentes,
  dic[
    ,
    .(
      variable_norm,
      grupo,
      descripcion,
      tipo
    )
  ],
  by.x = "fuente",
  by.y = "variable_norm",
  all.x = TRUE
)

detalle_fuentes[
  ,
  existe_base_original :=
    fuente %chin% names(original)
]

detalle_fuentes[
  ,
  existe_base_modelo :=
    fuente %chin% names(modelo)
]

# 8. AUDITORIA DE RESULTADOS ----------------------------------

cat("\n============================================\n")
cat("SCRIPT 17.2 - AUDITORIA DE TRAZABILIDAD\n")
cat("============================================\n")

cat("\nDIMENSIONES:\n")

cat("Base original:", nrow(original), "\n")
cat("Base modelo:", nrow(modelo), "\n")
cat("Predictores auditados:", nrow(tabla), "\n")

cat("\nIMPORTANCIA Y DISPONIBILIDAD TEMPORAL:\n")

print(
  tabla[
    ,
    .(
      predictor,
      Gain,
      Gain_relativo_pct,
      fuente_sih,
      descripcion_fuente,
      disponibilidad_temporal,
      fuentes_faltantes_original
    )
  ]
)

cat("\nFUENTES NO ENCONTRADAS EN LA BASE ORIGINAL:\n")

print(
  detalle_fuentes[
    existe_base_original == FALSE
  ]
)

cat("\nFUENTES NO ENCONTRADAS EN EL DICCIONARIO:\n")

print(
  detalle_fuentes[
    is.na(descripcion)
  ]
)

cat("\nRESUMEN DE IMPORTANCIA:\n")

print(
  tabla[
    ,
    .(
      predictores = .N,
      importancia_total = sum(Gain, na.rm = TRUE),
      mayor_importancia = max(Gain, na.rm = TRUE)
    )
  ]
)

# 9. GUARDAR RESULTADOS ---------------------------------------

dir.create(
  "outputs",
  showWarnings = FALSE,
  recursive = TRUE
)

fwrite(
  tabla,
  "outputs/17_2_auditoria_trazabilidad.csv",
  bom = TRUE
)

fwrite(
  detalle_fuentes,
  "outputs/17_2_detalle_diccionario.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 17.2 FINALIZADO\n")
cat("INFORMES GUARDADOS EN OUTPUTS\n")
cat("============================================\n")








# ============================================================
# TALLER 3 - SCRIPT 17.3
# AUDITORIA DEFINITIVA DE DISPONIBILIDAD TEMPORAL
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

set.seed(20261205)

dir.create("outputs", showWarnings = FALSE, recursive = TRUE)

# ============================================================
# 1. CARGAR ARCHIVOS
# ============================================================

ruta_modelo <- "data/processed/base_modelado_n18_ampliado.rds"
ruta_original <- "data/processed/base_nacional_n18.rds"

ruta_auditoria <- "outputs/17_2_auditoria_trazabilidad.csv"
ruta_detalle <- "outputs/17_2_detalle_diccionario.csv"

if (!file.exists(ruta_modelo)) {
  stop("No se encuentra la base de modelamiento.")
}

if (!file.exists(ruta_original)) {
  stop("No se encuentra la base original.")
}

if (!file.exists(ruta_auditoria)) {
  stop("Primero debe ejecutarse el Script 17.2.")
}

if (!file.exists(ruta_detalle)) {
  stop("Falta el detalle del diccionario del Script 17.2.")
}

modelo <- readRDS(ruta_modelo)
original <- readRDS(ruta_original)

setDT(modelo)
setDT(original)

aud <- fread(ruta_auditoria)
detalle <- fread(ruta_detalle)

# ============================================================
# 2. VALIDAR ALINEACION DE LAS BASES
# ============================================================

if (!all(c("GRUPO_SPLIT", "VAL_TOT") %in% names(modelo))) {
  stop("Faltan identificadores o VAL_TOT en el modelo.")
}

if (!all(c("N_AIH", "VAL_TOT") %in% names(original))) {
  stop("Faltan N_AIH o VAL_TOT en la base original.")
}

if (nrow(modelo) != nrow(original)) {
  stop("Las bases tienen diferente cantidad de registros.")
}

id_modelo <- trimws(as.character(modelo$GRUPO_SPLIT))
id_original <- trimws(as.character(original$N_AIH))

if (!identical(id_modelo, id_original)) {
  stop("Las bases no conservan la misma alineacion.")
}

y1 <- as.numeric(modelo$VAL_TOT)
y2 <- as.numeric(original$VAL_TOT)

coinciden_costos <- all(
  (is.na(y1) & is.na(y2)) |
    (!is.na(y1) & !is.na(y2) &
       abs(y1 - y2) < 1e-8)
)

if (!coinciden_costos) {
  stop("Los costos no coinciden entre las bases.")
}

cat("\n============================================\n")
cat("ALINEACION DE BASES CONFIRMADA\n")
cat("Registros:", nrow(modelo), "\n")
cat("AIH identificadas correctamente.\n")
cat("Costos coincidentes.\n")
cat("============================================\n")

# ============================================================
# 3. CLASIFICACION DE PREDICTORES
# ============================================================

# A. Variables compatibles con prediccion desde el ingreso.

grupo_ingreso <- data.table(
  
  predictor = c(
    "IDADE_ANOS_MODEL",
    "SEXO_DESC_MODEL",
    "RACA_COR_DESC_MODEL",
    "NACIONAL_COD_MODEL",
    "ETNIA_COD_MODEL",
    "MES_INTER_MODEL",
    "DIA_SEMANA_INTER_MODEL",
    "DIA_MES_INTER_MODEL",
    "FLAG_FIN_SEMANA_MODEL",
    "FLAG_FUERA_MUNICIPIO_MODEL",
    "CAR_INT_COD_MODEL"
  ),
  
  decision = "CORE_INGRESO",
  
  disponibilidad_temporal =
    "Compatible con prediccion al ingreso",
  
  justificacion = c(
    "Edad calculada con nacimiento e ingreso.",
    "Caracteristica demografica del paciente.",
    "Caracteristica demografica del paciente.",
    "Dato de nacionalidad del paciente.",
    "Dato de etnia del paciente.",
    "Derivada de la fecha de ingreso.",
    "Derivada de la fecha de ingreso.",
    "Derivada de la fecha de ingreso.",
    "Derivada de la fecha de ingreso.",
    "Residencia y municipio del establecimiento.",
    "Caracter de internacion: electiva o urgencia."
  )
)

# B. Variables que requieren verificacion temporal.
# Se utilizaran en analisis de sensibilidad.

grupo_revision <- data.table(
  
  predictor = c(
    "ESPEC_COD_MODEL",
    "UF_ARCHIVO_MODEL",
    "NAT_JUR_COD_MODEL",
    "GESTOR_TP_COD_MODEL",
    "REGCT_COD_MODEL",
    "SUBTIPO_N18_MODEL",
    "GESTAO_COD_MODEL",
    "VINCPREV_COD_MODEL",
    "HOMONIMO_COD_MODEL",
    "CBOR_COD_MODEL",
    "CNAER_COD_MODEL"
  ),
  
  decision = "REVISION_SENSIBILIDAD",
  
  disponibilidad_temporal =
    "No demostrada; requiere verificacion",
  
  justificacion = c(
    "Especialidad de cama. Gain elevado; verificar asignacion.",
    "Metadato de archivo; verificar que identifica el estado del hospital.",
    "Naturaleza juridica del establecimiento.",
    "Tipo de gestor del establecimiento.",
    "Regimen contractual del establecimiento.",
    "Subtipo del diagnostico principal; verificar momento de registro.",
    "Tipo de gestion del establecimiento.",
    "Vinculo con la prevision social.",
    "Indicador administrativo del paciente.",
    "Codigo de ocupacion del paciente.",
    "Codigo relacionado con accidente de trabajo."
  )
)

# C. Variable geografica alternativa.

grupo_alternativo <- data.table(
  
  predictor = "REGION_BR_MODEL",
  
  decision = "ALTERNATIVA_GEOGRAFICA",
  
  disponibilidad_temporal =
    "Derivada de UF_ARCHIVO",
  
  justificacion =
    "Alternativa geografica a UF_ARCHIVO. No utilizar ambas simultaneamente."
)

# D. Variables que no se incorporan al modelo principal.

grupo_excluir <- data.table(
  
  predictor = c(
    "GRUPO_EDAD_MODEL",
    "FLAG_EDAD_EXTREMA_MODEL",
    "ANIO_INTER_MODEL"
  ),
  
  decision = "EXCLUIR",
  
  disponibilidad_temporal =
    "Redundante o sin variacion util",
  
  justificacion = c(
    "Informacion redundante con la edad continua.",
    "Informacion redundante con la edad continua.",
    "El entrenamiento temporal utiliza exclusivamente 2024."
  )
)

clasificacion <- rbindlist(
  list(
    grupo_ingreso,
    grupo_revision,
    grupo_alternativo,
    grupo_excluir
  )
)

if (anyDuplicated(clasificacion$predictor)) {
  stop("Hay predictores clasificados mas de una vez.")
}

# ============================================================
# 4. COMPROBAR QUE TODOS LOS PREDICTORES ESTEN CLASIFICADOS
# ============================================================

faltantes_clasificacion <- setdiff(
  aud$predictor,
  clasificacion$predictor
)

if (length(faltantes_clasificacion) > 0) {
  
  stop(
    paste(
      "Predictores sin clasificacion:",
      paste(faltantes_clasificacion, collapse = ", ")
    )
  )
  
}

# Comprobar existencia en la base de modelamiento.

clasificacion[
  ,
  disponible_en_modelo :=
    predictor %chin% names(modelo)
]

if (any(!clasificacion$disponible_en_modelo)) {
  
  print(
    clasificacion[disponible_en_modelo == FALSE]
  )
  
  stop("Hay predictores que no existen en la base de modelamiento.")
  
}

# ============================================================
# 5. INCORPORAR IMPORTANCIA DEL MODELO ANTERIOR
# ============================================================

tabla_final <- merge(
  aud,
  clasificacion,
  by = "predictor",
  all.x = TRUE,
  sort = FALSE
)

tabla_final[
  ,
  fuente_original_presente :=
    fifelse(
      is.na(fuentes_faltantes_original) |
        trimws(fuentes_faltantes_original) == "",
      "SI",
      "REVISAR"
    )
]

tabla_final[
  ,
  orden :=
    match(
      decision,
      c(
        "CORE_INGRESO",
        "REVISION_SENSIBILIDAD",
        "ALTERNATIVA_GEOGRAFICA",
        "EXCLUIR"
      )
    )
]

setorder(tabla_final, orden, -Gain)

tabla_final[, orden := NULL]

# ============================================================
# 6. CONSTRUIR ESCENARIOS DE PREDICTORES
# ============================================================

predictores_ingreso <- clasificacion[
  decision == "CORE_INGRESO",
  predictor
]

predictores_revision <- clasificacion[
  decision == "REVISION_SENSIBILIDAD",
  predictor
]

predictores_ampliados <- unique(
  c(
    predictores_ingreso,
    predictores_revision
  )
)

predictores_alternativa <- unique(
  c(
    predictores_ingreso,
    "REGION_BR_MODEL"
  )
)

# Verificacion de fuga directa de costos.

patron_fuga <- paste(
  "VAL_|US_TOT|DIAS_PERM|QT_DIARIAS|",
  "UTI|MORTE|COBRANCA|PROC_|DIAG_SEC|N_AIH|IDENT",
  sep = ""
)

if (
  any(grepl(
    patron_fuga,
    predictores_ampliados,
    ignore.case = TRUE
  ))
) {
  stop("Se detecto una variable potencialmente contaminante.")
}

# ============================================================
# 7. AUDITORIA DE FUENTES ORIGINALES
# ============================================================

fuentes <- unique(
  as.character(detalle$fuente)
)

fuentes <- fuentes[
  !is.na(fuentes) & nzchar(fuentes)
]

resumen_fuentes <- rbindlist(
  lapply(fuentes, function(v) {
    
    if (!v %in% names(original)) {
      
      return(
        data.table(
          fuente = v,
          faltantes = NA_integer_,
          porcentaje_faltantes = NA_real_,
          valores_distintos = NA_integer_,
          muestra_valores = "NO ENCONTRADA"
        )
      )
      
    }
    
    x <- trimws(
      as.character(original[[v]])
    )
    
    validos <- !is.na(x) & nzchar(x)
    
    valores <- unique(x[validos])
    
    data.table(
      
      fuente = v,
      
      faltantes = sum(!validos),
      
      porcentaje_faltantes =
        round(100 * mean(!validos), 3),
      
      valores_distintos = length(valores),
      
      muestra_valores = paste(
        head(valores, 5),
        collapse = " | "
      )
      
    )
    
  })
)

# Incorporar descripciones del diccionario.

meta_fuentes <- unique(
  detalle[
    ,
    .(
      fuente,
      grupo,
      descripcion,
      tipo,
      existe_base_original
    )
  ]
)

resumen_fuentes <- merge(
  meta_fuentes,
  resumen_fuentes,
  by = "fuente",
  all.x = TRUE
)

# ============================================================
# 8. RESUMEN DE CLASIFICACION
# ============================================================

resumen_decisiones <- tabla_final[
  ,
  .(
    cantidad_predictores = .N,
    con_importancia = sum(!is.na(Gain)),
    Gain_acumulado = sum(Gain, na.rm = TRUE)
  ),
  by = decision
]

cat("\n============================================\n")
cat("SCRIPT 17.3 - RESULTADOS\n")
cat("============================================\n")

cat("\nCLASIFICACION:\n")
print(resumen_decisiones)

cat("\nPREDICTORES DE INGRESO:\n")
print(predictores_ingreso)

cat("\nPREDICTORES PARA SENSIBILIDAD:\n")
print(predictores_revision)

cat("\nALTERNATIVA GEOGRAFICA:\n")
print(predictores_alternativa)

cat("\nIMPORTANCIA Y DECISION:\n")

print(
  tabla_final[
    ,
    .(
      predictor,
      Gain_relativo_pct,
      decision,
      disponibilidad_temporal,
      fuente_original_presente
    )
  ]
)

cat("\nAUDITORIA DE FUENTES:\n")
print(resumen_fuentes)

# ============================================================
# 9. GUARDAR RESULTADOS
# ============================================================

fwrite(
  tabla_final,
  "outputs/17_3_auditoria_temporal.csv",
  bom = TRUE
)

fwrite(
  resumen_decisiones,
  "outputs/17_3_resumen_decisiones.csv",
  bom = TRUE
)

fwrite(
  resumen_fuentes,
  "outputs/17_3_auditoria_fuentes.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_ingreso),
    predictor = predictores_ingreso
  ),
  "outputs/17_3_predictores_ingreso.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_ampliados),
    predictor = predictores_ampliados
  ),
  "outputs/17_3_predictores_ampliados.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_alternativa),
    predictor = predictores_alternativa
  ),
  "outputs/17_3_predictores_alternativa.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 17.3 FINALIZADO CORRECTAMENTE\n")
cat("INFORMES GUARDADOS EN OUTPUTS\n")
cat("============================================\n")










# ============================================================
# CORRECCION SCRIPT 17.3
# ============================================================

# Recuperar la clasificacion temporal definitiva

if ("disponibilidad_temporal.y" %in% names(tabla_final)) {
  
  setnames(
    tabla_final,
    "disponibilidad_temporal.y",
    "disponibilidad_temporal"
  )
  
} else if (!"disponibilidad_temporal" %in% names(tabla_final)) {
  
  stop("No se encuentra la columna de disponibilidad temporal.")
  
}

# Mostrar resultados

cat("\n========== IMPORTANCIA Y DECISION ==========\n")

print(
  tabla_final[
    ,
    .(
      predictor,
      Gain_relativo_pct,
      decision,
      disponibilidad_temporal,
      fuente_original_presente
    )
  ]
)

# Guardar resultados

fwrite(
  tabla_final,
  "outputs/17_3_auditoria_temporal.csv",
  bom = TRUE
)

fwrite(
  resumen_decisiones,
  "outputs/17_3_resumen_decisiones.csv",
  bom = TRUE
)

fwrite(
  resumen_fuentes,
  "outputs/17_3_auditoria_fuentes.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_ingreso),
    predictor = predictores_ingreso
  ),
  "outputs/17_3_predictores_ingreso.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_ampliados),
    predictor = predictores_ampliados
  ),
  "outputs/17_3_predictores_ampliados.csv",
  bom = TRUE
)

fwrite(
  data.table(
    orden = seq_along(predictores_alternativa),
    predictor = predictores_alternativa
  ),
  "outputs/17_3_predictores_alternativa.csv",
  bom = TRUE
)

cat("\nSCRIPT 17.3 FINALIZADO CORRECTAMENTE\n")
