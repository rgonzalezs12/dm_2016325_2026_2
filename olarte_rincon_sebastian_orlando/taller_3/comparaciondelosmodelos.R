
# ============================================================
# TALLER 3 - SCRIPT 18
# COMPARACION EXPERIMENTAL DE MODELOS
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

if (!requireNamespace("ranger", quietly = TRUE)) {
  stop("Falta ranger. Ejecuta install.packages('ranger').")
}

if (!requireNamespace("xgboost", quietly = TRUE)) {
  stop("Falta xgboost. Ejecuta install.packages('xgboost').")
}

if (!requireNamespace("Matrix", quietly = TRUE)) {
  stop("Falta Matrix. Ejecuta install.packages('Matrix').")
}

# ============================================================
# 1. CONFIGURACION
# ============================================================

set.seed(20261205)

dir.create("outputs", showWarnings = FALSE, recursive = TRUE)
dir.create("models", showWarnings = FALSE, recursive = TRUE)

cores <- parallel::detectCores(logical = TRUE)

if (is.na(cores)) cores <- 2L

hilos <- max(1L, min(4L, cores - 1L))

nrounds_xgb <- 500L
arboles_ranger <- 400L

cat("\n============================================\n")
cat("SCRIPT 18 - COMPARACION DE MODELOS\n")
cat("Hilos:", hilos, "\n")
cat("Rondas XGBoost:", nrounds_xgb, "\n")
cat("Arboles Ranger:", arboles_ranger, "\n")
cat("============================================\n")

# ============================================================
# 2. CARGAR BASE Y PREDICTORES
# ============================================================

base <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(base)

pred_ingreso <- fread(
  "outputs/17_3_predictores_ingreso.csv"
)$predictor

pred_ampliado <- fread(
  "outputs/17_3_predictores_ampliados.csv"
)$predictor

hospitales <- c(
  "ESPEC_COD_MODEL",
  "UF_ARCHIVO_MODEL",
  "NAT_JUR_COD_MODEL",
  "GESTOR_TP_COD_MODEL",
  "REGCT_COD_MODEL",
  "GESTAO_COD_MODEL"
)

pred_hospital <- unique(
  c(pred_ingreso, hospitales)
)

# ============================================================
# 3. VALIDAR ESTRUCTURA
# ============================================================

obligatorias <- c(
  "VAL_TOT",
  "ANIO_INTER_MODEL",
  "GRUPO_SPLIT",
  "ID_REGISTRO",
  "ESPEC_COD_MODEL"
)

faltantes <- setdiff(
  obligatorias,
  names(base)
)

if (length(faltantes) > 0) {
  stop(
    paste(
      "Faltan variables:",
      paste(faltantes, collapse = ", ")
    )
  )
}

if (anyDuplicated(pred_ingreso)) {
  stop("Hay predictores repetidos en el escenario de ingreso.")
}

if (length(setdiff(pred_ingreso, names(base))) > 0) {
  stop("Hay predictores de ingreso inexistentes.")
}

if (length(setdiff(pred_hospital, names(base))) > 0) {
  stop("Hay predictores hospitalarios inexistentes.")
}

if (length(setdiff(pred_ampliado, names(base))) > 0) {
  stop("Hay predictores ampliados inexistentes.")
}

# ============================================================
# 4. PREPARAR VARIABLE OBJETIVO Y PARTICION
# ============================================================

base[
  ,
  ANIO_MODEL := suppressWarnings(
    as.integer(as.character(ANIO_INTER_MODEL))
  )
]

base[
  ,
  VAL_TOT_MODEL := suppressWarnings(
    as.numeric(as.character(VAL_TOT))
  )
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

# Comprobar que una misma AIH no aparezca
# simultaneamente en entrenamiento y prueba.

control_grupos <- base[
  ,
  .(anios = uniqueN(ANIO_MODEL)),
  by = GRUPO_SPLIT
]

if (any(control_grupos$anios > 1)) {
  stop("Hay AIH compartidas entre entrenamiento y prueba.")
}

train <- base[ANIO_MODEL == 2024L]
test <- base[ANIO_MODEL == 2025L]

if (nrow(train) == 0 || nrow(test) == 0) {
  stop("No hay registros suficientes para entrenar o probar.")
}

y_train <- train$VAL_TOT_MODEL
y_test <- test$VAL_TOT_MODEL

cat("\n========== PARTICION TEMPORAL ==========\n")

cat("Entrenamiento 2024:", nrow(train), "\n")
cat("Prueba 2025:", nrow(test), "\n")
cat("AIH entrenamiento:", uniqueN(train$GRUPO_SPLIT), "\n")
cat("AIH prueba:", uniqueN(test$GRUPO_SPLIT), "\n")

# ============================================================
# 5. DEFINIR ESCENARIOS
# ============================================================

escenarios <- list(
  
  INGRESO = pred_ingreso,
  
  INGRESO_HOSPITAL = pred_hospital,
  
  SENSIBILIDAD_AMPLIADO = pred_ampliado
  
)

cat("\n========== ESCENARIOS ==========\n")

for (e in names(escenarios)) {
  cat(
    e,
    ":",
    length(escenarios[[e]]),
    "predictores\n"
  )
}

# ============================================================
# 6. FUNCION DE PREPARACION DE VARIABLES
# ============================================================

preparar_datos <- function(train_dt, test_dt, predictores) {
  
  xtr <- as.data.frame(
    train_dt[, ..predictores]
  )
  
  xte <- as.data.frame(
    test_dt[, ..predictores]
  )
  
  for (v in predictores) {
    
    if (
      is.numeric(xtr[[v]]) ||
      is.integer(xtr[[v]])
    ) {
      
      a <- suppressWarnings(
        as.numeric(xtr[[v]])
      )
      
      b <- suppressWarnings(
        as.numeric(xte[[v]])
      )
      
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
      
      xtr[[v]] <- factor(
        a,
        levels = niveles
      )
      
      xte[[v]] <- factor(
        b,
        levels = niveles
      )
      
    }
    
  }
  
  # Eliminar variables constantes en entrenamiento.
  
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
# 7. FUNCION DE EVALUACION
# ============================================================

calcular_metricas <- function(y, p, escenario, modelo) {
  
  p <- pmax(0, as.numeric(p))
  
  error <- p - y
  
  denominador <- sum(y)
  
  data.table(
    
    escenario = escenario,
    
    modelo = modelo,
    
    registros = length(y),
    
    WAPE_pct = if (denominador > 0) {
      100 * sum(abs(error)) / denominador
    } else {
      NA_real_
    },
    
    MAE = mean(abs(error)),
    
    RMSE = sqrt(mean(error^2)),
    
    R2 = if (length(y) > 1 && sum((y - mean(y))^2) > 0) {
      1 - sum(error^2) / sum((y - mean(y))^2)
    } else {
      NA_real_
    },
    
    sesgo_pct = if (denominador > 0) {
      100 * sum(error) / denominador
    } else {
      NA_real_
    }
    
  )
  
}

# ============================================================
# 8. PREPARAR ALMACENAMIENTO
# ============================================================

resultados <- list()
predicciones <- list()
importancias <- list()
modelos_xgb <- list()

agregar_resultado <- function(
    p,
    escenario,
    modelo
) {
  
  p <- pmax(0, as.numeric(p))
  
  resultados[[length(resultados) + 1]] <<-
    calcular_metricas(
      y_test,
      p,
      escenario,
      modelo
    )
  
  predicciones[[length(predicciones) + 1]] <<-
    data.table(
      
      ID_REGISTRO = test$ID_REGISTRO,
      
      GRUPO_SPLIT = test$GRUPO_SPLIT,
      
      ANIO = test$ANIO_MODEL,
      
      ESPEC = as.character(test$ESPEC_COD_MODEL),
      
      REAL = y_test,
      
      PREDICHO = p,
      
      ESCENARIO = escenario,
      
      MODELO = modelo
      
    )
  
}

# ============================================================
# 9. MODELOS BASELINE
# ============================================================

cat("\n========== BASELINES ==========\n")

pred_media <- rep(
  mean(y_train),
  length(y_test)
)

pred_mediana <- rep(
  median(y_train),
  length(y_test)
)

agregar_resultado(
  pred_media,
  "BASELINE",
  "MEDIA"
)

agregar_resultado(
  pred_mediana,
  "BASELINE",
  "MEDIANA"
)

# ============================================================
# 10. RANGER - ESCENARIO INGRESO
# ============================================================

cat("\n========== ENTRENANDO RANGER ==========\n")

prep_ranger <- preparar_datos(
  train,
  test,
  pred_ingreso
)

modelo_ranger <- ranger::ranger(
  
  x = prep_ranger$train,
  
  y = y_train,
  
  num.trees = arboles_ranger,
  
  mtry = max(
    1L,
    floor(sqrt(ncol(prep_ranger$train)))
  ),
  
  min.node.size = 10,
  
  importance = "permutation",
  
  num.threads = hilos,
  
  seed = 20261205,
  
  respect.unordered.factors = "order"
  
)

pred_ranger <- predict(
  modelo_ranger,
  data = prep_ranger$test
)$predictions

agregar_resultado(
  pred_ranger,
  "INGRESO",
  "RANGER"
)

saveRDS(
  modelo_ranger,
  "models/18_ranger_ingreso.rds",
  compress = "gzip"
)

imp_ranger <- data.table(
  
  predictor = names(modelo_ranger$variable.importance),
  
  importancia = as.numeric(
    modelo_ranger$variable.importance
  )
  
)

setorder(
  imp_ranger,
  -importancia
)

fwrite(
  imp_ranger,
  "outputs/18_importancia_ranger.csv",
  bom = TRUE
)

rm(prep_ranger, modelo_ranger, pred_ranger)
gc()

# ============================================================
# 11. FUNCION XGBOOST TWEEDIE
# ============================================================

entrenar_xgb <- function(
    escenario,
    predictores
) {
  
  cat(
    "\nEntrenando XGBOOST:",
    escenario,
    "\n"
  )
  
  prep <- preparar_datos(
    train,
    test,
    predictores
  )
  
  # Codificacion one-hot.
  
  x_completo <- rbind(
    prep$train,
    prep$test
  )
  
  matriz <- Matrix::sparse.model.matrix(
    ~ . - 1,
    data = x_completo
  )
  
  ntr <- nrow(prep$train)
  
  matriz_train <- matriz[
    seq_len(ntr),
    ,
    drop = FALSE
  ]
  
  matriz_test <- matriz[
    (ntr + 1):nrow(matriz),
    ,
    drop = FALSE
  ]
  
  dtrain <- xgboost::xgb.DMatrix(
    data = matriz_train,
    label = y_train
  )
  
  dtest <- xgboost::xgb.DMatrix(
    data = matriz_test
  )
  
  parametros <- list(
    
    objective = "reg:tweedie",
    
    eval_metric = "rmse",
    
    tweedie_variance_power = 1.5,
    
    eta = 0.03,
    
    max_depth = 6,
    
    min_child_weight = 10,
    
    subsample = 0.80,
    
    colsample_bytree = 0.80,
    
    lambda = 5,
    
    tree_method = "hist",
    
    nthread = hilos
    
  )
  
  # Se utilizan rondas fijas.
  # No se emplea iterationrange ni early stopping.
  
  modelo <- xgboost::xgb.train(
    
    params = parametros,
    
    data = dtrain,
    
    nrounds = nrounds_xgb,
    
    verbose = 0
    
  )
  
  pred <- predict(
    modelo,
    dtest
  )
  
  pred <- pmax(
    0,
    as.numeric(pred)
  )
  
  agregar_resultado(
    pred,
    escenario,
    "XGBOOST_TWEEDIE"
  )
  
  # Importancia.
  
  imp <- as.data.table(
    xgboost::xgb.importance(
      model = modelo
    )
  )
  
  if (nrow(imp) > 0) {
    
    imp[
      ,
      escenario := escenario
    ]
    
    importancias[[length(importancias) + 1]] <<- imp
    
  }
  
  # Guardar modelo y metadatos.
  
  objeto <- list(
    
    modelo = modelo,
    
    escenario = escenario,
    
    predictores = prep$predictores,
    
    columnas_matriz = colnames(matriz),
    
    nrounds = nrounds_xgb,
    
    objetivo = "VAL_TOT",
    
    entrenamiento = 2024L,
    
    prueba = 2025L
    
  )
  
  modelos_xgb[[escenario]] <<- objeto
  
  rm(
    prep,
    x_completo,
    matriz,
    matriz_train,
    matriz_test,
    dtrain,
    dtest,
    modelo,
    pred,
    imp
  )
  
  gc()
  
  invisible(NULL)
  
}

# ============================================================
# 12. XGBOOST - ESCENARIO INGRESO
# ============================================================

entrenar_xgb(
  "INGRESO",
  pred_ingreso
)

# ============================================================
# 13. XGBOOST - ESCENARIO HOSPITALARIO
# ============================================================

entrenar_xgb(
  "INGRESO_HOSPITAL",
  pred_hospital
)

# ============================================================
# 14. XGBOOST - ESCENARIO AMPLIADO
# ============================================================

entrenar_xgb(
  "SENSIBILIDAD_AMPLIADO",
  pred_ampliado
)

# ============================================================
# 15. CONSOLIDAR RESULTADOS
# ============================================================

metricas <- rbindlist(
  resultados,
  fill = TRUE
)

predicciones_final <- rbindlist(
  predicciones,
  fill = TRUE
)

importancias_final <- rbindlist(
  importancias,
  fill = TRUE
)

setorder(
  metricas,
  WAPE_pct
)

cat("\n============================================\n")
cat("COMPARACION FINAL DE MODELOS\n")
cat("============================================\n")

print(metricas)

# ============================================================
# 16. METRICAS POR ESPECIALIDAD
# ============================================================

metricas_especialidad <- predicciones_final[
  ,
  .(
    
    registros = .N,
    
    costo_real = sum(REAL),
    
    costo_predicho = sum(PREDICHO),
    
    WAPE_pct = if (sum(REAL) > 0) {
      100 * sum(abs(REAL - PREDICHO)) / sum(REAL)
    } else {
      NA_real_
    },
    
    MAE = mean(abs(REAL - PREDICHO)),
    
    RMSE = sqrt(
      mean((REAL - PREDICHO)^2)
    )
    
  ),
  by = .(
    ESCENARIO,
    MODELO,
    ESPEC
  )
]

setorder(
  metricas_especialidad,
  ESCENARIO,
  -registros
)

cat("\n========== RESULTADOS POR ESPECIALIDAD ==========\n")

print(metricas_especialidad)

# ============================================================
# 17. GUARDAR MODELOS XGBOOST
# ============================================================

for (nombre in names(modelos_xgb)) {
  
  archivo <- paste0(
    "models/18_xgb_",
    tolower(nombre),
    ".rds"
  )
  
  saveRDS(
    modelos_xgb[[nombre]],
    archivo,
    compress = "gzip"
  )
  
}

# ============================================================
# 18. GUARDAR IMPORTANCIAS
# ============================================================

if (nrow(importancias_final) > 0) {
  
  fwrite(
    importancias_final,
    "outputs/18_importancia_xgboost.csv",
    bom = TRUE
  )
  
}

# ============================================================
# 19. GUARDAR RESULTADOS
# ============================================================

fwrite(
  metricas,
  "outputs/18_metricas_modelos.csv",
  bom = TRUE
)

fwrite(
  metricas_especialidad,
  "outputs/18_metricas_especialidad.csv",
  bom = TRUE
)

fwrite(
  predicciones_final,
  "outputs/18_predicciones_test.csv",
  bom = TRUE
)

# ============================================================
# 20. RESUMEN FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 18 FINALIZADO\n")
cat("============================================\n")

cat("Registros entrenamiento:", nrow(train), "\n")
cat("Registros prueba:", nrow(test), "\n")

cat(
  "Modelos comparados:",
  nrow(metricas),
  "\n"
)

cat("\nMEJOR RESULTADO NUMERICO:\n")

print(
  metricas[1]
)

cat("\nARCHIVOS GENERADOS:\n")

cat("outputs/18_metricas_modelos.csv\n")
cat("outputs/18_metricas_especialidad.csv\n")
cat("outputs/18_predicciones_test.csv\n")
cat("outputs/18_importancia_xgboost.csv\n")
cat("outputs/18_importancia_ranger.csv\n")

cat("\nMODELOS GUARDADOS EN MODELS/\n")

cat("\n============================================\n")
cat("FIN DEL SCRIPT 18\n")
cat("============================================\n")
