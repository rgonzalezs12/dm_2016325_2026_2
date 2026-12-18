
# ============================================================
# TALLER 3 - SCRIPT 10
# MODELAMIENTO PREDICTIVO DEL COSTO DE INTERNACIONES N18
# SIH-RD BRASIL 2024-2025
# ============================================================

library(data.table)

set.seed(20261205)

# ============================================================
# 1. PAQUETES
# ============================================================

paquetes <- c(
  "data.table",
  "Matrix",
  "ranger",
  "xgboost"
)

faltantes <- paquetes[
  !vapply(
    paquetes,
    requireNamespace,
    quietly = TRUE,
    FUN.VALUE = logical(1)
  )
]

if (length(faltantes) > 0) {
  install.packages(faltantes)
}

library(data.table)
library(Matrix)
library(ranger)
library(xgboost)

# ============================================================
# 2. CONFIGURACION
# ============================================================

if (!dir.exists("data/processed")) {
  stop("Ejecuta el script desde la carpeta taller_3.")
}

dir.create("outputs", showWarnings = FALSE)
dir.create("R", showWarnings = FALSE)

semilla <- 20261205

nc <- parallel::detectCores(logical = FALSE)

if (is.na(nc)) nc <- 2L

hilos <- max(1L, min(8L, nc - 1L))

# ============================================================
# 3. CARGAR BASES
# ============================================================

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

stopifnot(
  nrow(principal) == nrow(ampliado),
  identical(principal$ID_REGISTRO, ampliado$ID_REGISTRO),
  isTRUE(all.equal(principal$VAL_TOT, ampliado$VAL_TOT))
)

principal[, GRUPO_SPLIT := as.character(GRUPO_SPLIT)]
ampliado[, GRUPO_SPLIT := as.character(GRUPO_SPLIT)]

if (
  anyNA(principal$GRUPO_SPLIT) ||
  any(!is.finite(principal$VAL_TOT)) ||
  any(principal$VAL_TOT < 0)
) {
  stop("Hay identificadores o costos invalidos.")
}

cat("\n========== BASES CARGADAS ==========\n")

cat("Registros:", nrow(principal), "\n")
cat("AIH distintas:", uniqueN(principal$GRUPO_SPLIT), "\n")
cat("Costos cero:", sum(principal$VAL_TOT == 0), "\n")
cat("Costo medio:", mean(principal$VAL_TOT), "\n")
cat("Costo mediano:", median(principal$VAL_TOT), "\n")

# ============================================================
# 4. CONSTRUIR GRUPOS DE AIH
# ============================================================

# IMPORTANTE:
# Una AIH repetida debe permanecer en una sola particion.
# Se utiliza el costo promedio del grupo para estratificar.

grupos <- principal[
  ,
  .(
    Y_GRUPO = mean(VAL_TOT)
  ),
  by = GRUPO_SPLIT
]

stopifnot(
  nrow(grupos) == uniqueN(principal$GRUPO_SPLIT)
)

cat("\nGrupos construidos:", nrow(grupos), "\n")

# ============================================================
# 5. ESTRATIFICACION POR COSTO
# ============================================================

grupos[
  ,
  DECIL := pmin(
    10L,
    ceiling(
      frank(
        Y_GRUPO,
        ties.method = "average"
      ) / .N * 10
    )
  )
]

# ============================================================
# 6. PARTICIONES 70 / 15 / 15
# ============================================================

set.seed(semilla)

grupos[
  ,
  PARTICION := {
    
    orden <- sample.int(.N)
    
    n_test <- floor(0.15 * .N)
    n_valid <- floor(0.15 * .N)
    
    resultado <- rep("train", .N)
    
    if (n_test > 0) {
      resultado[
        orden[seq_len(n_test)]
      ] <- "test"
    }
    
    if (n_valid > 0) {
      resultado[
        orden[n_test + seq_len(n_valid)]
      ] <- "valid"
    }
    
    resultado
    
  },
  by = DECIL
]

# Incorporar particiones a ambas bases

principal[
  grupos,
  on = "GRUPO_SPLIT",
  PARTICION := i.PARTICION
]

ampliado[
  grupos,
  on = "GRUPO_SPLIT",
  PARTICION := i.PARTICION
]

stopifnot(
  !anyNA(principal$PARTICION),
  !anyNA(ampliado$PARTICION)
)

# Verificar que los grupos no se mezclen

grupos_train <- unique(
  principal[PARTICION == "train", GRUPO_SPLIT]
)

grupos_valid <- unique(
  principal[PARTICION == "valid", GRUPO_SPLIT]
)

grupos_test <- unique(
  principal[PARTICION == "test", GRUPO_SPLIT]
)

stopifnot(
  length(intersect(grupos_train, grupos_valid)) == 0,
  length(intersect(grupos_train, grupos_test)) == 0,
  length(intersect(grupos_valid, grupos_test)) == 0
)

resumen_particiones <- principal[
  ,
  .(
    registros = .N,
    grupos = uniqueN(GRUPO_SPLIT),
    costo_total = sum(VAL_TOT),
    costo_medio = mean(VAL_TOT)
  ),
  by = PARTICION
]

cat("\n========== PARTICIONES ==========\n")

print(resumen_particiones)

fwrite(
  resumen_particiones,
  "outputs/10_resumen_particiones.csv"
)

# ============================================================
# 7. DEFINIR PREDICTORES
# ============================================================

excluir <- c(
  "ID_REGISTRO",
  "GRUPO_SPLIT",
  "VAL_TOT",
  "PARTICION"
)

pred_principal <- setdiff(
  names(principal),
  excluir
)

pred_ampliado <- setdiff(
  names(ampliado),
  excluir
)

cat("\nPredictores principales:", length(pred_principal), "\n")
cat("Predictores ampliados:", length(pred_ampliado), "\n")

# ============================================================
# 8. PREPARACION DE VARIABLES
# ============================================================

preparar_datos <- function(
    entrenamiento,
    nuevos,
    max_niveles = 500
) {
  
  entrenamiento <- as.data.frame(entrenamiento)
  nuevos <- as.data.frame(nuevos)
  
  for (v in names(entrenamiento)) {
    
    if (is.numeric(entrenamiento[[v]])) {
      
      a <- as.numeric(entrenamiento[[v]])
      b <- as.numeric(nuevos[[v]])
      
      a[!is.finite(a)] <- NA_real_
      b[!is.finite(b)] <- NA_real_
      
      if (v == "IDADE_ANOS_MODEL") {
        a[a < 0 | a > 120] <- NA_real_
        b[b < 0 | b > 120] <- NA_real_
      }
      
      mediana <- median(a, na.rm = TRUE)
      
      if (!is.finite(mediana)) {
        mediana <- 0
      }
      
      a[is.na(a)] <- mediana
      b[is.na(b)] <- mediana
      
      entrenamiento[[v]] <- a
      nuevos[[v]] <- b
      
    } else {
      
      a <- trimws(as.character(entrenamiento[[v]]))
      b <- trimws(as.character(nuevos[[v]]))
      
      a[is.na(a) | a == ""] <- "SIN_DATO"
      b[is.na(b) | b == ""] <- "SIN_DATO"
      
      frecuencias <- sort(
        table(a),
        decreasing = TRUE
      )
      
      if (length(frecuencias) > max_niveles) {
        
        conservar <- names(frecuencias)[
          seq_len(max_niveles - 1L)
        ]
        
        a[!a %in% conservar] <- "OTROS"
        b[!b %in% conservar] <- "OTROS"
        
        niveles <- unique(c(conservar, "OTROS"))
        
      } else {
        
        niveles <- unique(c(a, "OTROS"))
        
        b[!b %in% niveles] <- "OTROS"
        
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
  
  list(
    train = entrenamiento,
    new = nuevos
  )
}

# ============================================================
# 9. MATRICES PARA XGBOOST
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
      (n_train + 1L):nrow(matriz),
      ,
      drop = FALSE
    ]
  )
}

# ============================================================
# 10. METRICAS DE EVALUACION
# ============================================================

calcular_metricas <- function(y, pred) {
  
  pred <- pmax(0, as.numeric(pred))
  
  data.table(
    WAPE = 100 *
      sum(abs(y - pred)) /
      sum(abs(y)),
    
    MAE = mean(abs(y - pred)),
    
    RMSE = sqrt(mean((y - pred)^2)),
    
    SESGO_PCT = 100 *
      sum(pred - y) /
      sum(y)
  )
}

# ============================================================
# 11. FUNCION DE ENTRENAMIENTO
# ============================================================

entrenar_modelo <- function(
    escenario,
    algoritmo,
    datos,
    predictores
) {
  
  train <- datos[PARTICION == "train"]
  valid <- datos[PARTICION == "valid"]
  
  x_train <- as.data.frame(
    train[, ..predictores]
  )
  
  x_valid <- as.data.frame(
    valid[, ..predictores]
  )
  
  y_train <- train$VAL_TOT
  y_valid <- valid$VAL_TOT
  
  cat(
    "\nEntrenando:",
    algoritmo,
    escenario,
    "\n"
  )
  
  if (algoritmo == "RANGER") {
    
    prep <- preparar_datos(
      x_train,
      x_valid,
      max_niveles = 50
    )
    
    modelo <- ranger::ranger(
      x = prep$train,
      y = y_train,
      num.trees = 300,
      mtry = max(
        1L,
        floor(sqrt(ncol(prep$train)))
      ),
      min.node.size = 5,
      respect.unordered.factors = "order",
      importance = "impurity",
      num.threads = hilos,
      seed = semilla
    )
    
    pred <- predict(
      modelo,
      data = prep$new
    )$predictions
    
    mejor_iteracion <- NA_integer_
    
  } else {
    
    prep <- preparar_datos(
      x_train,
      x_valid,
      max_niveles = 500
    )
    
    matrices <- crear_matrices(prep)
    
    dtrain <- xgboost::xgb.DMatrix(
      matrices$train,
      label = y_train
    )
    
    dvalid <- xgboost::xgb.DMatrix(
      matrices$new,
      label = y_valid
    )
    
    parametros <- list(
      objective = "reg:tweedie",
      tweedie_variance_power = 1.5,
      eval_metric = "mae",
      base_score = mean(y_train),
      eta = 0.05,
      max_depth = 6,
      min_child_weight = 10,
      subsample = 0.85,
      colsample_bytree = 0.85,
      lambda = 5,
      alpha = 0.1,
      nthread = hilos
    )
    
    modelo_es <- xgboost::xgb.train(
      params = parametros,
      data = dtrain,
      nrounds = 900,
      watchlist = list(
        entrenamiento = dtrain,
        validacion = dvalid
      ),
      early_stopping_rounds = 40,
      verbose = 0
    )
    
    mejor_iteracion <- modelo_es$best_iteration
    
    if (
      is.null(mejor_iteracion) ||
      length(mejor_iteracion) == 0 ||
      is.na(mejor_iteracion)
    ) {
      
      atributo <- xgboost::xgb.attr(
        modelo_es,
        "best_iteration"
      )
      
      mejor_iteracion <- if (is.null(atributo)) {
        900L
      } else {
        as.integer(atributo)
      }
      
    }
    
    mejor_iteracion <- max(
      50L,
      min(900L, as.integer(mejor_iteracion))
    )
    
    modelo <- xgboost::xgb.train(
      params = parametros,
      data = dtrain,
      nrounds = mejor_iteracion,
      verbose = 0
    )
    
    pred <- predict(
      modelo,
      dvalid
    )
    
    rm(modelo_es)
    
  }
  
  pred <- pmax(0, as.numeric(pred))
  
  list(
    escenario = escenario,
    algoritmo = algoritmo,
    predicciones = pred,
    metricas = calcular_metricas(y_valid, pred),
    mejor_iteracion = mejor_iteracion
  )
}

# ============================================================
# 12. ENTRENAR Y COMPARAR MODELOS
# ============================================================

evaluaciones <- list()

evaluaciones[["RANGER_PRINCIPAL"]] <-
  entrenar_modelo(
    "PRINCIPAL",
    "RANGER",
    principal,
    pred_principal
  )

evaluaciones[["RANGER_AMPLIADO"]] <-
  entrenar_modelo(
    "AMPLIADO",
    "RANGER",
    ampliado,
    pred_ampliado
  )

evaluaciones[["XGBOOST_PRINCIPAL"]] <-
  entrenar_modelo(
    "PRINCIPAL",
    "XGBOOST",
    principal,
    pred_principal
  )

evaluaciones[["XGBOOST_AMPLIADO"]] <-
  entrenar_modelo(
    "AMPLIADO",
    "XGBOOST",
    ampliado,
    pred_ampliado
  )

# ============================================================
# 13. COMPARACION EN VALIDACION
# ============================================================

comparacion <- rbindlist(
  lapply(
    names(evaluaciones),
    function(nombre) {
      
      resultado <- evaluaciones[[nombre]]
      
      cbind(
        data.table(
          modelo = nombre,
          algoritmo = resultado$algoritmo,
          escenario = resultado$escenario,
          iteraciones = resultado$mejor_iteracion
        ),
        resultado$metricas
      )
      
    }
  )
)

y_train <- principal[
  PARTICION == "train",
  VAL_TOT
]

y_valid <- principal[
  PARTICION == "valid",
  VAL_TOT
]

comparacion <- rbindlist(
  list(
    comparacion,
    cbind(
      data.table(
        modelo = "BASELINE_MEDIA",
        algoritmo = "REFERENCIA",
        escenario = "NINGUNO",
        iteraciones = NA_integer_
      ),
      calcular_metricas(
        y_valid,
        rep(mean(y_train), length(y_valid))
      )
    ),
    cbind(
      data.table(
        modelo = "BASELINE_MEDIANA",
        algoritmo = "REFERENCIA",
        escenario = "NINGUNO",
        iteraciones = NA_integer_
      ),
      calcular_metricas(
        y_valid,
        rep(median(y_train), length(y_valid))
      )
    )
  ),
  fill = TRUE
)

setorder(comparacion, WAPE)

cat("\n========== COMPARACION DE MODELOS ==========\n")

print(comparacion)

fwrite(
  comparacion,
  "outputs/10_comparacion_modelos_validacion.csv"
)

# ============================================================
# 14. SELECCION DEL MEJOR CANDIDATO
# ============================================================

modelos_validos <- comparacion[
  !grepl("^BASELINE", modelo)
]

ganador <- modelos_validos[
  which.min(WAPE),
  modelo
]

cat("\nMEJOR CANDIDATO:\n")
cat(ganador, "\n")

algoritmo_final <- if (
  startsWith(ganador, "RANGER")
) {
  "RANGER"
} else {
  "XGBOOST"
}

escenario_final <- if (
  grepl("AMPLIADO", ganador)
) {
  "AMPLIADO"
} else {
  "PRINCIPAL"
}

# ============================================================
# 15. REENTRENAMIENTO CON TRAIN + VALID
# ============================================================

datos_finales <- if (
  escenario_final == "PRINCIPAL"
) {
  principal
} else {
  ampliado
}

predictores_finales <- if (
  escenario_final == "PRINCIPAL"
) {
  pred_principal
} else {
  pred_ampliado
}

train_final <- datos_finales[
  PARTICION %chin% c("train", "valid")
]

test_final <- datos_finales[
  PARTICION == "test"
]

x_train_final <- as.data.frame(
  train_final[, ..predictores_finales]
)

x_test_final <- as.data.frame(
  test_final[, ..predictores_finales]
)

y_train_final <- train_final$VAL_TOT
y_test <- test_final$VAL_TOT

# ============================================================
# 16. AJUSTAR MODELO DEFINITIVO CANDIDATO
# ============================================================

if (algoritmo_final == "RANGER") {
  
  prep_final <- preparar_datos(
    x_train_final,
    x_test_final,
    max_niveles = 50
  )
  
  modelo_final <- ranger::ranger(
    x = prep_final$train,
    y = y_train_final,
    num.trees = 300,
    mtry = max(
      1L,
      floor(sqrt(ncol(prep_final$train)))
    ),
    min.node.size = 5,
    respect.unordered.factors = "order",
    importance = "impurity",
    num.threads = hilos,
    seed = semilla
  )
  
  pred_test <- predict(
    modelo_final,
    data = prep_final$new
  )$predictions
  
  x_test_shap <- prep_final$new
  
} else {
  
  prep_final <- preparar_datos(
    x_train_final,
    x_test_final,
    max_niveles = 500
  )
  
  matrices_finales <- crear_matrices(prep_final)
  
  dtrain_final <- xgboost::xgb.DMatrix(
    matrices_finales$train,
    label = y_train_final
  )
  
  dtest_final <- xgboost::xgb.DMatrix(
    matrices_finales$new,
    label = y_test
  )
  
  parametros_finales <- list(
    objective = "reg:tweedie",
    tweedie_variance_power = 1.5,
    eval_metric = "mae",
    base_score = mean(y_train_final),
    eta = 0.05,
    max_depth = 6,
    min_child_weight = 10,
    subsample = 0.85,
    colsample_bytree = 0.85,
    lambda = 5,
    alpha = 0.1,
    nthread = hilos
  )
  
  nrounds_final <- evaluaciones[[ganador]]$mejor_iteracion
  
  modelo_final <- xgboost::xgb.train(
    params = parametros_finales,
    data = dtrain_final,
    nrounds = nrounds_final,
    verbose = 0
  )
  
  pred_test <- predict(
    modelo_final,
    dtest_final
  )
  
  x_test_shap <- matrices_finales$new
  
}

pred_test <- pmax(
  0,
  as.numeric(pred_test)
)

# ============================================================
# 17. EVALUACION EN PRUEBA
# ============================================================

metricas_test <- calcular_metricas(
  y_test,
  pred_test
)

metricas_test[
  ,
  modelo := ganador
]

cat("\n========== RESULTADOS EN PRUEBA ==========\n")

print(metricas_test)

fwrite(
  metricas_test,
  "outputs/10_metricas_candidato_prueba.csv"
)

# ============================================================
# 18. IMPORTANCIA DE VARIABLES
# ============================================================

if (algoritmo_final == "RANGER") {
  
  importancia <- data.table(
    variable = names(modelo_final$variable.importance),
    importancia = as.numeric(
      modelo_final$variable.importance
    )
  )
  
  setorder(importancia, -importancia)
  
} else {
  
  importancia <- as.data.table(
    xgboost::xgb.importance(
      model = modelo_final
    )
  )
  
}

fwrite(
  importancia,
  "outputs/10_importancia_variables_candidato.csv"
)

# ============================================================
# 19. PREDICCIONES
# ============================================================

predicciones <- data.table(
  ID_REGISTRO = test_final$ID_REGISTRO,
  GRUPO_SPLIT = test_final$GRUPO_SPLIT,
  VAL_TOT_OBSERVADO = y_test,
  VAL_TOT_PREDICHO = pred_test,
  ERROR_ABSOLUTO = abs(y_test - pred_test)
)

saveRDS(
  predicciones,
  "data/processed/predicciones_test_candidato_n18.rds",
  compress = "gzip"
)

# ============================================================
# 20. PREPARAR OBJETOS PARA SHAP
# ============================================================

set.seed(semilla)

indices_background <- sample.int(
  nrow(prep_final$train),
  min(300L, nrow(prep_final$train))
)

background <- prep_final$train[
  indices_background,
  ,
  drop = FALSE
]

resultado_final <- list(
  modelo = modelo_final,
  nombre_modelo = ganador,
  algoritmo = algoritmo_final,
  escenario = escenario_final,
  predictores = predictores_finales,
  test_x = x_test_shap,
  test_y = y_test,
  test_id = test_final$ID_REGISTRO,
  test_pred = pred_test,
  background = background,
  metricas = metricas_test,
  comparacion_validacion = comparacion,
  importancia = importancia
)

saveRDS(
  resultado_final,
  "data/processed/modelo_candidato_n18.rds",
  compress = "gzip"
)

# ============================================================
# 21. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 10 FINALIZADO\n")
cat("============================================\n")

cat("Modelo candidato:", ganador, "\n")
cat("Algoritmo:", algoritmo_final, "\n")
cat("Base:", escenario_final, "\n")

cat("Entrenamiento + validacion:",
    nrow(train_final), "\n")

cat("Prueba:",
    nrow(test_final), "\n")

cat("WAPE prueba:",
    round(metricas_test$WAPE, 3), "%\n")

cat("MAE:",
    round(metricas_test$MAE, 3), "\n")

cat("RMSE:",
    round(metricas_test$RMSE, 3), "\n")

cat("\nArchivos generados:\n")

cat("outputs/10_comparacion_modelos_validacion.csv\n")
cat("outputs/10_metricas_candidato_prueba.csv\n")
cat("outputs/10_importancia_variables_candidato.csv\n")

cat("data/processed/modelo_candidato_n18.rds\n")

cat("\n============================================\n")
