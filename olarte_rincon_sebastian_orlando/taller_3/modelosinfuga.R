
# ============================================================
# TALLER 3 - SCRIPT 12
# MODELAMIENTO PREDICTIVO SIN FUGA DE INFORMACION
# SIH-RD | N18 | BRASIL 2024-2025
# PREDICCION DEL COSTO AL MOMENTO DEL INGRESO
# ============================================================

# ============================================================
# 1. PAQUETES
# ============================================================

paquetes <- c(
  "data.table",
  "Matrix",
  "ranger",
  "xgboost"
)

faltantes_paquetes <- paquetes[
  !vapply(
    paquetes,
    requireNamespace,
    logical(1),
    quietly = TRUE
  )
]

if (length(faltantes_paquetes) > 0) {
  
  install.packages(
    faltantes_paquetes,
    repos = "https://cloud.r-project.org"
  )
  
}

for (p in paquetes) {
  
  if (!requireNamespace(p, quietly = TRUE)) {
    stop("No se pudo instalar el paquete: ", p)
  }
  
}

library(data.table)
library(Matrix)
library(ranger)
library(xgboost)

# ============================================================
# 2. CONFIGURACION
# ============================================================

set.seed(20261205)

nc <- parallel::detectCores(logical = FALSE)

if (is.na(nc)) nc <- 2L

hilos <- max(1L, min(8L, nc - 1L))

dir.create("outputs", showWarnings = FALSE)
dir.create("data/metadata", recursive = TRUE,
           showWarnings = FALSE)

ruta_base <- "data/processed/base_modelado_n18_ampliado.rds"

if (!file.exists(ruta_base)) {
  stop(
    "No se encuentra la base ampliada. ",
    "Directorio actual: ", getwd()
  )
}

cat("\n============================================\n")
cat("SCRIPT 12 - MODELAMIENTO PREDICTIVO\n")
cat("============================================\n")

cat("R:", R.version.string, "\n")
cat("Hilos:", hilos, "\n")

# ============================================================
# 3. CARGAR BASE
# ============================================================

datos <- readRDS(ruta_base)

setDT(datos)

variables_obligatorias <- c(
  "VAL_TOT",
  "ID_REGISTRO",
  "GRUPO_SPLIT"
)

if (!all(variables_obligatorias %in% names(datos))) {
  stop("Faltan variables obligatorias en la base.")
}

datos[, VAL_TOT := as.numeric(as.character(VAL_TOT))]

datos[, GRUPO_SPLIT := trimws(
  as.character(GRUPO_SPLIT)
)]

if (anyNA(datos$VAL_TOT) ||
    any(!is.finite(datos$VAL_TOT))) {
  stop("VAL_TOT contiene valores faltantes o no finitos.")
}

if (any(datos$VAL_TOT < 0)) {
  stop("Se encontraron costos negativos. Revisar antes de modelar.")
}

if (anyNA(datos$GRUPO_SPLIT) ||
    any(datos$GRUPO_SPLIT == "")) {
  stop("Hay identificadores GRUPO_SPLIT faltantes.")
}

if (anyDuplicated(datos$ID_REGISTRO)) {
  stop("ID_REGISTRO debería identificar cada registro.")
}

cat("\n========== BASE ==========\n")
cat("Registros:", nrow(datos), "\n")
cat("AIH únicas:", uniqueN(datos$GRUPO_SPLIT), "\n")
cat("Costo medio:", mean(datos$VAL_TOT), "\n")
cat("Costo mediano:", median(datos$VAL_TOT), "\n")

# ============================================================
# 4. CREACION DE PARTICIONES POR GRUPO
# ============================================================

# Cada AIH permanece en una sola partición.
# Se estratifica según el costo promedio de cada grupo.

grupos <- datos[
  ,
  .(
    Y_GRUPO = mean(VAL_TOT),
    N_REGISTROS = .N
  ),
  by = GRUPO_SPLIT
]

setorder(grupos, Y_GRUPO)

# Diez estratos de costo.

grupos[
  ,
  ESTRATO_COSTO := pmin(
    10L,
    ceiling(seq_len(.N) * 10 / .N)
  )
]

set.seed(20261205)

asignacion <- grupos[
  ,
  {
    
    ids <- sample(GRUPO_SPLIT)
    
    n <- length(ids)
    
    n_train <- floor(0.70 * n)
    
    n_valid <- floor(0.15 * n)
    
    data.table(
      
      GRUPO_SPLIT = ids,
      
      PARTICION = c(
        
        rep("train", n_train),
        
        rep("valid", n_valid),
        
        rep("test", n - n_train - n_valid)
        
      )
      
    )
    
  },
  by = ESTRATO_COSTO
]

# Incorporar partición a cada registro.

datos[
  ,
  PARTICION := asignacion$PARTICION[
    match(
      GRUPO_SPLIT,
      asignacion$GRUPO_SPLIT
    )
  ]
]

if (anyNA(datos$PARTICION)) {
  stop("No se pudieron asignar todas las particiones.")
}

# Comprobar que ningún grupo quedó dividido.

control_grupos <- datos[
  ,
  .(n_particiones = uniqueN(PARTICION)),
  by = GRUPO_SPLIT
]

if (any(control_grupos$n_particiones != 1)) {
  stop("Hay grupos de internación repartidos entre particiones.")
}

# Resumen.

resumen_particiones <- datos[
  ,
  .(
    registros = .N,
    grupos = uniqueN(GRUPO_SPLIT),
    costo_medio = mean(VAL_TOT),
    costo_mediano = median(VAL_TOT),
    costo_total = sum(VAL_TOT)
  ),
  by = PARTICION
]

cat("\n========== PARTICIONES ==========\n")

print(resumen_particiones)

fwrite(
  asignacion,
  "outputs/12_asignacion_grupos.csv",
  bom = TRUE
)

fwrite(
  resumen_particiones,
  "outputs/12_resumen_particiones.csv",
  bom = TRUE
)

# ============================================================
# 5. PREDICTORES DISPONIBLES AL INGRESO
# ============================================================

predictores <- c(
  
  "IDADE_ANOS_MODEL",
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
  
  "CAR_INT_COD_MODEL",
  "ESPEC_COD_MODEL",
  
  "NAT_JUR_COD_MODEL",
  "GESTAO_COD_MODEL",
  "REGCT_COD_MODEL",
  "GESTOR_TP_COD_MODEL"
  
)

faltantes <- setdiff(
  predictores,
  names(datos)
)

if (length(faltantes) > 0) {
  
  stop(
    "Faltan predictores: ",
    paste(faltantes, collapse = ", ")
  )
  
}

# Verificar exclusión de posibles variables proxy.

proxies <- grep(
  "VAL_|US_TOT|DIAS_PERM|QT_DIARIAS|UTI|MORTE|COBRANCA|DIAG_SEC|PROC_|IDENT|N_AIH",
  predictores,
  value = TRUE,
  ignore.case = TRUE
)

if (length(proxies) > 0) {
  stop("Se detectaron posibles proxies: ",
       paste(proxies, collapse = ", "))
}

cat("\n========== PREDICTORES ==========\n")
cat("Cantidad:", length(predictores), "\n")
print(predictores)

writeLines(
  predictores,
  "outputs/12_predictores_admision.txt"
)

# ============================================================
# 6. SEPARAR PARTICIONES
# ============================================================

train <- datos[PARTICION == "train"]

valid <- datos[PARTICION == "valid"]

test <- datos[PARTICION == "test"]

stopifnot(
  nrow(train) > 0,
  nrow(valid) > 0,
  nrow(test) > 0
)

cat("\nENTRENAMIENTO:", nrow(train), "\n")
cat("VALIDACION:", nrow(valid), "\n")
cat("PRUEBA:", nrow(test), "\n")

# ============================================================
# 7. FUNCION DE PREPARACION DE VARIABLES
# ============================================================

preparar_datos <- function(
    entrenamiento,
    nuevos,
    max_niveles = 100
) {
  
  entrenamiento <- as.data.frame(
    entrenamiento,
    check.names = FALSE
  )
  
  nuevos <- as.data.frame(
    nuevos,
    check.names = FALSE
  )
  
  for (v in names(entrenamiento)) {
    
    a <- entrenamiento[[v]]
    
    b <- nuevos[[v]]
    
    if (is.numeric(a)) {
      
      a <- as.numeric(a)
      b <- as.numeric(b)
      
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
      
      a <- trimws(as.character(a))
      b <- trimws(as.character(b))
      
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
        
      } else {
        
        conservar <- names(frecuencias)
        
      }
      
      niveles <- unique(a)
      
      desconocidos <- !b %in% niveles
      
      if (any(desconocidos)) {
        
        if ("OTROS" %in% niveles) {
          
          b[desconocidos] <- "OTROS"
          
        } else {
          
          b[desconocidos] <- conservar[1]
          
        }
        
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
  
  # Eliminar variables constantes en entrenamiento.
  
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
    stop("No quedan predictores después de la preparación.")
  }
  
  list(
    train = entrenamiento,
    new = nuevos,
    constantes = constantes
  )
  
}

# ============================================================
# 8. MATRICES DISPERSAS PARA XGBOOST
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
  
  if (ncol(matriz) == 0) {
    stop("La matriz XGBoost quedó sin predictores.")
  }
  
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
# 9. METRICAS DE EVALUACION
# ============================================================

calcular_metricas <- function(y, pred) {
  
  pred <- pmax(0, as.numeric(pred))
  
  data.table(
    
    WAPE = 100 *
      sum(abs(y - pred)) /
      sum(y),
    
    MAE = mean(abs(y - pred)),
    
    RMSE = sqrt(
      mean((y - pred)^2)
    ),
    
    SESGO_PCT = 100 *
      sum(pred - y) /
      sum(y)
    
  )
  
}

# ============================================================
# 10. PREPARAR ENTRENAMIENTO Y VALIDACION
# ============================================================

x_train <- train[, ..predictores]

x_valid <- valid[, ..predictores]

y_train <- train$VAL_TOT

y_valid <- valid$VAL_TOT

# ============================================================
# 11. MODELO RANDOM FOREST - RANGER
# ============================================================

cat("\n========== ENTRENANDO RANGER ==========\n")

prep_ranger <- preparar_datos(
  x_train,
  x_valid,
  max_niveles = 50
)

datos_ranger <- data.frame(
  VAL_TOT = y_train,
  prep_ranger$train,
  check.names = FALSE
)

modelo_ranger <- ranger::ranger(
  
  dependent.variable.name = "VAL_TOT",
  
  data = datos_ranger,
  
  num.trees = 300,
  
  mtry = max(
    1L,
    floor(sqrt(ncol(prep_ranger$train)))
  ),
  
  min.node.size = 5,
  
  respect.unordered.factors = "order",
  
  importance = "impurity",
  
  num.threads = hilos,
  
  verbose = TRUE
  
)

pred_ranger <- predict(
  modelo_ranger,
  data = prep_ranger$new,
  num.threads = hilos
)$predictions

metricas_ranger <- calcular_metricas(
  y_valid,
  pred_ranger
)

# ============================================================
# 12. MODELO XGBOOST - TWEEDIE
# ============================================================

cat("\n========== ENTRENANDO XGBOOST ==========\n")

prep_xgb <- preparar_datos(
  x_train,
  x_valid,
  max_niveles = 500
)

matrices <- crear_matrices(prep_xgb)

dtrain <- xgboost::xgb.DMatrix(
  data = matrices$train,
  label = y_train
)

dvalid <- xgboost::xgb.DMatrix(
  data = matrices$new,
  label = y_valid
)

parametros <- list(
  
  objective = "reg:tweedie",
  
  tweedie_variance_power = 1.5,
  
  eval_metric = "mae",
  
  base_score = max(mean(y_train), 1e-6),
  
  eta = 0.05,
  
  max_depth = 6,
  
  min_child_weight = 10,
  
  subsample = 0.85,
  
  colsample_bytree = 0.85,
  
  lambda = 5,
  
  alpha = 0.1,
  
  tree_method = "hist",
  
  nthread = hilos
  
)

modelo_xgb_es <- xgboost::xgb.train(
  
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

# Obtener la mejor iteración.

mejor_iteracion <- tryCatch(
  as.integer(modelo_xgb_es$best_iteration),
  error = function(e) NA_integer_
)

if (
  length(mejor_iteracion) == 0 ||
  is.na(mejor_iteracion) ||
  mejor_iteracion < 1
) {
  
  mejor_iteracion <- 900L
  
}

cat(
  "Mejor iteración XGBoost:",
  mejor_iteracion,
  "\n"
)

# Reentrenar usando la mejor cantidad de iteraciones.

modelo_xgb <- xgboost::xgb.train(
  
  params = parametros,
  
  data = dtrain,
  
  nrounds = mejor_iteracion,
  
  verbose = 0
  
)

pred_xgb <- predict(
  modelo_xgb,
  dvalid
)

metricas_xgb <- calcular_metricas(
  y_valid,
  pred_xgb
)

# ============================================================
# 13. COMPARACION DE MODELOS
# ============================================================

comparacion <- rbindlist(
  
  list(
    
    cbind(
      data.table(
        modelo = "RANGER",
        iteraciones = 300
      ),
      metricas_ranger
    ),
    
    cbind(
      data.table(
        modelo = "XGBOOST_TWEEDIE",
        iteraciones = mejor_iteracion
      ),
      metricas_xgb
    )
    
  )
  
)

setorder(
  comparacion,
  WAPE
)

cat("\n============================================\n")
cat("COMPARACION EN VALIDACION\n")
cat("============================================\n")

print(comparacion)

fwrite(
  comparacion,
  "outputs/12_comparacion_validacion.csv",
  bom = TRUE
)

ganador <- comparacion$modelo[1]

cat("\nMODELO SELECCIONADO:", ganador, "\n")

# ============================================================
# 14. ENTRENAMIENTO FINAL TRAIN + VALID
# ============================================================

train_final <- datos[
  PARTICION %chin% c("train", "valid")
]

test_final <- datos[
  PARTICION == "test"
]

x_train_final <- train_final[, ..predictores]

x_test_final <- test_final[, ..predictores]

y_train_final <- train_final$VAL_TOT

y_test <- test_final$VAL_TOT

# ============================================================
# 15. AJUSTE FINAL DEL MEJOR MODELO
# ============================================================

if (ganador == "RANGER") {
  
  cat("\nREENTRENANDO RANGER FINAL...\n")
  
  prep_final <- preparar_datos(
    x_train_final,
    x_test_final,
    max_niveles = 50
  )
  
  datos_final <- data.frame(
    VAL_TOT = y_train_final,
    prep_final$train,
    check.names = FALSE
  )
  
  modelo_final <- ranger::ranger(
    
    dependent.variable.name = "VAL_TOT",
    
    data = datos_final,
    
    num.trees = 300,
    
    mtry = max(
      1L,
      floor(sqrt(ncol(prep_final$train)))
    ),
    
    min.node.size = 5,
    
    respect.unordered.factors = "order",
    
    importance = "impurity",
    
    num.threads = hilos,
    
    verbose = TRUE
    
  )
  
  pred_test <- predict(
    modelo_final,
    data = prep_final$new,
    num.threads = hilos
  )$predictions
  
  test_x <- prep_final$new
  
  importancia <- data.table(
    
    variable = names(
      modelo_final$variable.importance
    ),
    
    importancia = as.numeric(
      modelo_final$variable.importance
    )
    
  )
  
  setorder(
    importancia,
    -importancia
  )
  
} else {
  
  cat("\nREENTRENANDO XGBOOST FINAL...\n")
  
  prep_final <- preparar_datos(
    x_train_final,
    x_test_final,
    max_niveles = 500
  )
  
  matrices_finales <- crear_matrices(prep_final)
  
  dtrain_final <- xgboost::xgb.DMatrix(
    data = matrices_finales$train,
    label = y_train_final
  )
  
  dtest_final <- xgboost::xgb.DMatrix(
    data = matrices_finales$new,
    label = y_test
  )
  
  parametros_finales <- parametros
  
  parametros_finales$base_score <- max(
    mean(y_train_final),
    1e-6
  )
  
  modelo_final <- xgboost::xgb.train(
    
    params = parametros_finales,
    
    data = dtrain_final,
    
    nrounds = mejor_iteracion,
    
    verbose = 0
    
  )
  
  pred_test <- predict(
    modelo_final,
    dtest_final
  )
  
  test_x <- matrices_finales$new
  
  importancia <- as.data.table(
    xgboost::xgb.importance(
      model = modelo_final
    )
  )
  
}

# ============================================================
# 16. EVALUACION DEFINITIVA EN TEST
# ============================================================

pred_test <- pmax(
  0,
  as.numeric(pred_test)
)

metricas_test <- calcular_metricas(
  y_test,
  pred_test
)

metricas_test[
  ,
  modelo := ganador
]

cat("\n============================================\n")
cat("RESULTADOS DEFINITIVOS EN TEST\n")
cat("============================================\n")

print(metricas_test)

fwrite(
  metricas_test,
  "outputs/12_metricas_test.csv",
  bom = TRUE
)

# ============================================================
# 17. PREDICCIONES INDIVIDUALES
# ============================================================

predicciones <- data.table(
  
  ID_REGISTRO = test_final$ID_REGISTRO,
  
  GRUPO_SPLIT = test_final$GRUPO_SPLIT,
  
  VAL_TOT_OBSERVADO = y_test,
  
  VAL_TOT_PREDICHO = pred_test,
  
  ERROR_ABSOLUTO = abs(
    y_test - pred_test
  )
  
)

fwrite(
  predicciones,
  "outputs/12_predicciones_test.csv",
  bom = TRUE
)

# ============================================================
# 18. GUARDAR IMPORTANCIA
# ============================================================

fwrite(
  importancia,
  "outputs/12_importancia_variables.csv",
  bom = TRUE
)

# ============================================================
# 19. GUARDAR MODELO Y OBJETOS PARA SHAP
# ============================================================

resultado_final <- list(
  
  modelo = modelo_final,
  
  nombre_modelo = ganador,
  
  escenario = "PREDICCION_AL_INGRESO",
  
  predictores = predictores,
  
  test_x = test_x,
  
  test_y = y_test,
  
  test_pred = pred_test,
  
  test_id = test_final$ID_REGISTRO,
  
  test_grupo = test_final$GRUPO_SPLIT,
  
  metricas_test = metricas_test,
  
  comparacion_validacion = comparacion,
  
  importancia = importancia,
  
  mejor_iteracion = mejor_iteracion,
  
  resumen_particiones = resumen_particiones
  
)

saveRDS(
  resultado_final,
  "data/processed/modelo_anticipado_n18.rds",
  compress = "gzip"
)

# ============================================================
# 20. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 12 FINALIZADO\n")
cat("============================================\n")

cat("Registros:", nrow(datos), "\n")

cat("Predictores:", length(predictores), "\n")

cat("Modelo seleccionado:", ganador, "\n")

cat(
  "WAPE VALIDACION:",
  round(comparacion$WAPE[comparacion$modelo == ganador], 4),
  "%\n"
)

cat(
  "WAPE TEST:",
  round(metricas_test$WAPE, 4),
  "%\n"
)

cat(
  "MAE:",
  round(metricas_test$MAE, 4),
  "\n"
)

cat(
  "RMSE:",
  round(metricas_test$RMSE, 4),
  "\n"
)

if (metricas_test$WAPE < 15) {
  
  cat("\nMETA DEL PROFESOR ALCANZADA\n")
  
} else {
  
  cat("\nMETA PENDIENTE: WAPE DEBE SER MENOR AL 15%\n")
  
}

cat("\nMODELO GUARDADO:\n")

cat("data/processed/modelo_anticipado_n18.rds\n")

cat("\n============================================\n")





library(data.table)

importancia <- fread(
  "outputs/12_importancia_variables.csv"
)

cat("\nIMPORTANCIA DE LOS PREDICTORES:\n")

print(head(importancia, 20))








# ============================================================
# TALLER 3 - SCRIPT 13.1
# DIAGNOSTICO DE ESPECIALIDAD DEL LECHO
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR BASE -----------------------------------------------

datos <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(datos)

stopifnot(
  all(c("VAL_TOT", "ESPEC_COD_MODEL") %in% names(datos))
)

# 2. PREPARAR ESPECIALIDAD -------------------------------------

datos[, ESPEC_COD := trimws(
  as.character(ESPEC_COD_MODEL)
)]

datos[
  is.na(ESPEC_COD) | ESPEC_COD == "",
  ESPEC_COD := "SIN_DATO"
]

datos[, ESPEC_LIMPIO := sub(
  "^0+",
  "",
  ESPEC_COD
)]

# 3. DECODIFICAR CATEGORIAS ------------------------------------

datos[
  ,
  ESPEC_DESC := fcase(
    
    ESPEC_LIMPIO == "1", "01 - Cirugico",
    
    ESPEC_LIMPIO == "2", "02 - Obstetricia",
    
    ESPEC_LIMPIO == "3", "03 - Clinicos",
    
    ESPEC_LIMPIO == "4", "04 - Cronicos",
    
    ESPEC_LIMPIO == "5", "05 - Psiquiatria",
    
    ESPEC_LIMPIO == "6", "06 - Pneumologia sanitaria",
    
    ESPEC_LIMPIO == "7", "07 - Pediatricos",
    
    ESPEC_LIMPIO == "8", "08 - Rehabilitacion",
    
    ESPEC_LIMPIO == "9", "09 - Leito dia quirurgicos",
    
    default = paste("Codigo", ESPEC_COD)
    
  )
]

# 4. RESUMEN POR ESPECIALIDAD -------------------------------

N_total <- nrow(datos)

costo_total <- sum(datos$VAL_TOT, na.rm = TRUE)

tabla_espec <- datos[
  ,
  .(
    
    registros = .N,
    
    porcentaje_registros =
      100 * .N / N_total,
    
    costo_medio =
      mean(VAL_TOT, na.rm = TRUE),
    
    costo_mediano =
      median(VAL_TOT, na.rm = TRUE),
    
    percentil_90 =
      as.numeric(quantile(
        VAL_TOT, 0.90, na.rm = TRUE
      )),
    
    percentil_95 =
      as.numeric(quantile(
        VAL_TOT, 0.95, na.rm = TRUE
      )),
    
    costo_total =
      sum(VAL_TOT, na.rm = TRUE),
    
    participacion_costo =
      100 * sum(VAL_TOT, na.rm = TRUE) / costo_total
    
  ),
  
  by = .(
    codigo = ESPEC_COD,
    especialidad = ESPEC_DESC
  )
]

setorder(tabla_espec, -porcentaje_registros)

cat("\n========== COSTOS POR ESPECIALIDAD ==========\n")

print(tabla_espec)

# 5. COMPARAR CODIGO 01 CONTRA LAS DEMAS ----------------------

datos[
  ,
  GRUPO_ESPEC := fifelse(
    ESPEC_LIMPIO == "1",
    "01 - Cirugico",
    "Otras especialidades"
  )
]

comparacion_01 <- datos[
  ,
  .(
    
    registros = .N,
    
    porcentaje = 100 * .N / N_total,
    
    costo_medio = mean(VAL_TOT),
    
    costo_mediano = median(VAL_TOT),
    
    percentil_90 = as.numeric(
      quantile(VAL_TOT, 0.90)
    ),
    
    costo_total = sum(VAL_TOT),
    
    participacion_costo =
      100 * sum(VAL_TOT) / costo_total
    
  ),
  
  by = GRUPO_ESPEC
]

cat("\n========== CODIGO 01 VS RESTO ==========\n")

print(comparacion_01)

# 6. GUARDAR RESULTADOS ---------------------------------------

dir.create("outputs", showWarnings = FALSE)

fwrite(
  tabla_espec,
  "outputs/13_diagnostico_especialidad.csv",
  bom = TRUE
)

fwrite(
  comparacion_01,
  "outputs/13_comparacion_especialidad_01.csv",
  bom = TRUE
)

cat("\nDIAGNOSTICO FINALIZADO\n")







# ============================================================
# TALLER 3 - SCRIPT 13.2
# AUDITORIA DE DISTRIBUCION DEL VALOR AIH
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR BASE -----------------------------------------------

datos <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(datos)

datos[, VAL_TOT := as.numeric(VAL_TOT)]

# 2. CORREGIR CODIFICACION -------------------------------------

datos[, ESPEC_COD := trimws(
  as.character(ESPEC_COD_MODEL)
)]

datos[
  is.na(ESPEC_COD) | ESPEC_COD == "",
  ESPEC_COD := "SIN_DATO"
]

datos[, ESPEC_LIMPIO := sub(
  "^0+", "", ESPEC_COD
)]

# 3. ETIQUETAS CORRECTAS ---------------------------------------

datos[
  ,
  ESPEC_DESC := fcase(
    
    ESPEC_LIMPIO == "1", "01 - Cirurgico",
    
    ESPEC_LIMPIO == "2", "02 - Obstetricia",
    
    ESPEC_LIMPIO == "3", "03 - Clinicos",
    
    ESPEC_LIMPIO == "4", "04 - Cronicos",
    
    ESPEC_LIMPIO == "7", "07 - Pediatricos",
    
    ESPEC_LIMPIO == "9", "09 - Hospital dia quirurgico",
    
    ESPEC_LIMPIO == "12",
    "12 - Hospital dia pos-transplante",
    
    ESPEC_LIMPIO == "13",
    "13 - Hospital dia geriatria",
    
    ESPEC_LIMPIO == "87",
    "87 - Salud mental clinico",
    
    default = paste("Codigo", ESPEC_COD)
    
  )
]

# 4. DISTRIBUCION DETALLADA POR ESPECIALIDAD ---------------

resumen <- datos[
  ,
  {
    
    q <- quantile(
      VAL_TOT,
      probs = c(
        0, 0.01, 0.05, 0.10,
        0.25, 0.50, 0.75,
        0.90, 0.95, 0.99, 1
      ),
      na.rm = TRUE
    )
    
    .(
      
      registros = .N,
      
      media = mean(VAL_TOT),
      
      mediana = median(VAL_TOT),
      
      desviacion = sd(VAL_TOT),
      
      minimo = q[1],
      
      q01 = q[2],
      
      q05 = q[3],
      
      q10 = q[4],
      
      q25 = q[5],
      
      q50 = q[6],
      
      q75 = q[7],
      
      q90 = q[8],
      
      q95 = q[9],
      
      q99 = q[10],
      
      maximo = q[11],
      
      pct_cero = mean(VAL_TOT == 0) * 100,
      
      pct_menor_1000 =
        mean(VAL_TOT < 1000) * 100,
      
      pct_menor_5000 =
        mean(VAL_TOT < 5000) * 100,
      
      pct_mayor_50000 =
        mean(VAL_TOT >= 50000) * 100
      
    )
    
  },
  
  by = .(
    codigo = ESPEC_COD,
    especialidad = ESPEC_DESC
  )
]

setorder(resumen, -registros)

cat("\n========== DISTRIBUCION POR ESPECIALIDAD ==========\n")

print(resumen)

# 5. COMPARACION ESPECIAL 01 Y 03 -----------------------------

cat("\n========== COMPARACION 01 Y 03 ==========\n")

print(
  resumen[
    codigo %chin% c("01", "03")
  ]
)

# 6. REVISION DE VALORES QUIRURGICOS --------------------------

quirurgicos <- datos[
  ESPEC_LIMPIO == "1"
]

cat("\n========== VALORES QUIRURGICOS ==========\n")

cat("Registros:", nrow(quirurgicos), "\n")

cat("Valor minimo:", min(quirurgicos$VAL_TOT), "\n")

cat("Valor maximo:", max(quirurgicos$VAL_TOT), "\n")

cat("Valores iguales a cero:",
    sum(quirurgicos$VAL_TOT == 0), "\n")

cat("Valores inferiores a 1000:",
    sum(quirurgicos$VAL_TOT < 1000), "\n")

cat("Valores inferiores a 5000:",
    sum(quirurgicos$VAL_TOT < 5000), "\n")

cat("Valores superiores o iguales a 50000:",
    sum(quirurgicos$VAL_TOT >= 50000), "\n")

# 7. GUARDAR RESULTADOS ---------------------------------------

dir.create("outputs", showWarnings = FALSE)

fwrite(
  resumen,
  "outputs/13_2_distribucion_valor_especialidad.csv",
  bom = TRUE
)

cat("\nSCRIPT 13.2 FINALIZADO\n")







# ============================================================
# TALLER 3 - SCRIPT 13.3
# AUDITORIA ESTADISTICA AVANZADA DE VAL_TOT
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# ============================================================
# 1. CONFIGURACION
# ============================================================

ruta_base <- "data/processed/base_nacional_n18.rds"

if (!file.exists(ruta_base)) {
  stop("No se encuentra la base nacional.")
}

dir.create("outputs", showWarnings = FALSE)

datos <- readRDS(ruta_base)

setDT(datos)

# ============================================================
# 2. VERIFICAR VARIABLES
# ============================================================

if (!"VAL_TOT" %in% names(datos)) {
  stop("No existe VAL_TOT.")
}

candidatas_espec <- intersect(
  c("ESPEC", "ESPEC_COD", "ESPEC_COD_MODEL"),
  names(datos)
)

if (length(candidatas_espec) == 0) {
  stop("No se encuentra la variable de especialidad.")
}

col_espec <- candidatas_espec[1]

cat("Variable de especialidad:", col_espec, "\n")

# ============================================================
# 3. NORMALIZAR VARIABLES
# ============================================================

datos[, VAL_TOT_NUM := suppressWarnings(
  as.numeric(
    gsub(
      ",", ".",
      trimws(as.character(VAL_TOT)),
      fixed = TRUE
    )
  )
)]

datos[, ESPEC_COD_AUD := trimws(
  as.character(get(col_espec))
)]

datos[
  is.na(ESPEC_COD_AUD) | ESPEC_COD_AUD == "",
  ESPEC_COD_AUD := "SIN_DATO"
]

datos[
  grepl("^[0-9]+$", ESPEC_COD_AUD),
  ESPEC_COD_AUD := sprintf(
    "%02d",
    as.integer(ESPEC_COD_AUD)
  )
]

if (anyNA(datos$VAL_TOT_NUM)) {
  stop("Hay valores de VAL_TOT que no pudieron convertirse.")
}

if (any(datos$VAL_TOT_NUM < 0)) {
  stop("Se encontraron costos negativos. Revisar.")
}

cat("\nREGISTROS:", nrow(datos), "\n")

# ============================================================
# 4. FUNCION DE ASIMETRIA
# ============================================================

calcular_asimetria <- function(x) {

  x <- x[is.finite(x)]

  if (length(x) < 3 || sd(x) == 0) {
    return(NA_real_)
  }

  mean(
    ((x - mean(x)) / sd(x))^3
  )

}

# ============================================================
# 5. DISTRIBUCION ESTADISTICA POR ESPECIALIDAD
# ============================================================

resumen <- datos[
  ,
  {

    x <- VAL_TOT_NUM

    q <- quantile(
      x,
      probs = c(
        0, 0.01, 0.05, 0.25,
        0.50, 0.75, 0.90,
        0.95, 0.99, 1
      ),
      na.rm = TRUE
    )

    iqr <- IQR(x, na.rm = TRUE)

    limite_inferior <- q[4] - 1.5 * iqr

    limite_superior <- q[6] + 1.5 * iqr

    extremos <- (
      x < limite_inferior |
      x > limite_superior
    )

    .(

      registros = .N,

      media = mean(x),

      mediana = median(x),

      desviacion = sd(x),

      asimetria = calcular_asimetria(x),

      asimetria_log = calcular_asimetria(
        log1p(x)
      ),

      q01 = q[2],

      q05 = q[3],

      q25 = q[4],

      q50 = q[5],

      q75 = q[6],

      q90 = q[7],

      q95 = q[8],

      q99 = q[9],

      minimo = q[1],

      maximo = q[10],

      IQR = iqr,

      limite_inferior_IQR = limite_inferior,

      limite_superior_IQR = limite_superior,

      valores_extremos = sum(extremos),

      porcentaje_extremos =
        mean(extremos) * 100,

      costos_cero = sum(x == 0),

      porcentaje_cero =
        mean(x == 0) * 100

    )

  },

  by = ESPEC_COD_AUD
]

setorder(resumen, -registros)

cat("\n========== AUDITORIA ESTADISTICA ==========\n")

print(resumen)

# ============================================================
# 6. COMPARACION DE COSTOS POR INTERVALOS
# ============================================================

datos[
  ,
  RANGO_COSTO := fcase(

    VAL_TOT_NUM < 5000,
    "01 - Menor de 5.000",

    VAL_TOT_NUM < 50000,
    "02 - Entre 5.000 y 49.999,99",

    default = "03 - Igual o superior a 50.000"

  )
]

tabla_rangos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03"),
  .(registros = .N),
  by = .(
    especialidad = ESPEC_COD_AUD,
    rango = RANGO_COSTO
  )
]

tabla_rangos[
  ,
  porcentaje := 100 * registros / sum(registros),
  by = especialidad
]

setorder(tabla_rangos, especialidad, rango)

cat("\n========== INTERVALOS DE COSTO ==========\n")

print(tabla_rangos)

# ============================================================
# 7. IDENTIFICAR REGISTROS CON COSTO CERO
# ============================================================

ceros <- datos[
  VAL_TOT_NUM == 0
]

campos_ceros <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "COBRANCA",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "MUNIC_RES",
    "UF_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(ceros)
)

detalle_ceros <- ceros[
  ,
  ..campos_ceros
]

cat("\n========== REGISTROS CON COSTO CERO ==========\n")

print(detalle_ceros)

# ============================================================
# 8. IDENTIFICAR COSTOS EXTREMOS
# ============================================================

limites <- resumen[
  ,
  .(
    ESPEC_COD_AUD,
    limite_superior_IQR
  )
]

campos_extremos <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DIAG_SECUN",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "UF_ARCHIVO",
    "ANO_ARCHIVO",
    "MES_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(datos)
)

extremos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

extremos <- merge(
  extremos,
  limites,
  by = "ESPEC_COD_AUD"
)

extremos <- extremos[
  VAL_TOT_NUM > limite_superior_IQR
]

setorder(
  extremos,
  ESPEC_COD_AUD,
  -VAL_TOT_NUM
)

extremos_top <- extremos[
  ,
  head(.SD, 25),
  by = ESPEC_COD_AUD,
  .SDcols = campos_extremos
]

cat("\n========== MAYORES COSTOS EXTREMOS ==========\n")

print(extremos_top)

# ============================================================
# 9. PREPARAR DATOS PARA GRAFICOS
# ============================================================

graf <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

graf[
  ,
  COSTO_LOG10 := log10(VAL_TOT_NUM + 1)
]

# ============================================================
# 10. HISTOGRAMAS COMPARATIVOS
# ============================================================

graf_hist <- ggplot(
  graf,
  aes(x = COSTO_LOG10)
) +

  geom_histogram(
    bins = 60
  ) +

  facet_wrap(
    ~ ESPEC_COD_AUD,
    scales = "free_y"
  ) +

  labs(
    title = "Distribucion del valor AIH",
    subtitle = "Especialidades clinica y quirurgica",
    x = "log10(VAL_TOT + 1)",
    y = "Numero de hospitalizaciones"
  ) +

  theme_minimal()

ggsave(
  "outputs/13_3_histograma_costos.png",
  graf_hist,
  width = 10,
  height = 6,
  dpi = 300
)

# ============================================================
# 11. BOXPLOT COMPARATIVO
# ============================================================

graf_box <- ggplot(
  graf,
  aes(
    x = ESPEC_COD_AUD,
    y = COSTO_LOG10
  )
) +

  geom_boxplot(
    outlier.alpha = 0.15
  ) +

  labs(
    title = "Comparacion de costos por especialidad",
    x = "Codigo de especialidad",
    y = "log10(VAL_TOT + 1)"
  ) +

  theme_minimal()

ggsave(
  "outputs/13_3_boxplot_costos.png",
  graf_box,
  width = 9,
  height = 6,
  dpi = 300
)

# ============================================================
# 12. GUARDAR RESULTADOS
# ============================================================

fwrite(
  resumen,
  "outputs/13_3_auditoria_estadistica.csv",
  bom = TRUE
)

fwrite(
  tabla_rangos,
  "outputs/13_3_intervalos_costos.csv",
  bom = TRUE
)

fwrite(
  detalle_ceros,
  "outputs/13_3_detalle_costos_cero.csv",
  bom = TRUE
)

fwrite(
  extremos_top,
  "outputs/13_3_costos_extremos.csv",
  bom = TRUE
)

# ============================================================
# 13. INFORME FINAL
# ============================================================

cat("\n============================================\n")

cat("SCRIPT 13.3 FINALIZADO\n")

cat("============================================\n")

cat("Registros analizados:", nrow(datos), "\n")

cat("Registros con costo cero:", nrow(ceros), "\n")

cat("Extremos quirurgicos:",
    extremos[ESPEC_COD_AUD == "01", .N], "\n")

cat("Extremos clinicos:",
    extremos[ESPEC_COD_AUD == "03", .N], "\n")

cat("\nResultados guardados en outputs/\n")

cat("\n============================================\n")




























# ============================================================
# TALLER 3 - SCRIPT 13.3
# AUDITORIA ESTADISTICA AVANZADA DE VAL_TOT
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# ============================================================
# 1. CONFIGURACION
# ============================================================

ruta_base <- "data/processed/base_nacional_n18.rds"

if (!file.exists(ruta_base)) {
  stop("No se encuentra la base nacional.")
}

dir.create("outputs", showWarnings = FALSE)

datos <- readRDS(ruta_base)

setDT(datos)

# ============================================================
# 2. VERIFICAR VARIABLES
# ============================================================

if (!"VAL_TOT" %in% names(datos)) {
  stop("No existe VAL_TOT.")
}

candidatas_espec <- intersect(
  c("ESPEC", "ESPEC_COD", "ESPEC_COD_MODEL"),
  names(datos)
)

if (length(candidatas_espec) == 0) {
  stop("No se encuentra la variable de especialidad.")
}

col_espec <- candidatas_espec[1]

cat("Variable de especialidad:", col_espec, "\n")

# ============================================================
# 3. NORMALIZAR VARIABLES
# ============================================================

datos[, VAL_TOT_NUM := suppressWarnings(
  as.numeric(
    gsub(
      ",", ".",
      trimws(as.character(VAL_TOT)),
      fixed = TRUE
    )
  )
)]

datos[, ESPEC_COD_AUD := trimws(
  as.character(get(col_espec))
)]

datos[
  is.na(ESPEC_COD_AUD) | ESPEC_COD_AUD == "",
  ESPEC_COD_AUD := "SIN_DATO"
]

datos[
  grepl("^[0-9]+$", ESPEC_COD_AUD),
  ESPEC_COD_AUD := sprintf(
    "%02d",
    as.integer(ESPEC_COD_AUD)
  )
]

if (anyNA(datos$VAL_TOT_NUM)) {
  stop("Hay valores de VAL_TOT que no pudieron convertirse.")
}

if (any(datos$VAL_TOT_NUM < 0)) {
  stop("Se encontraron costos negativos. Revisar.")
}

cat("\nREGISTROS:", nrow(datos), "\n")

# ============================================================
# 4. FUNCION DE ASIMETRIA
# ============================================================

calcular_asimetria <- function(x) {

  x <- x[is.finite(x)]

  if (length(x) < 3 || sd(x) == 0) {
    return(NA_real_)
  }

  mean(
    ((x - mean(x)) / sd(x))^3
  )

}

# ============================================================
# 5. DISTRIBUCION ESTADISTICA POR ESPECIALIDAD
# ============================================================

resumen <- datos[
  ,
  {

    x <- VAL_TOT_NUM

    q <- quantile(
      x,
      probs = c(
        0, 0.01, 0.05, 0.25,
        0.50, 0.75, 0.90,
        0.95, 0.99, 1
      ),
      na.rm = TRUE
    )

    iqr <- IQR(x, na.rm = TRUE)

    limite_inferior <- q[4] - 1.5 * iqr

    limite_superior <- q[6] + 1.5 * iqr

    extremos <- (
      x < limite_inferior |
      x > limite_superior
    )

    .(

      registros = .N,

      media = mean(x),

      mediana = median(x),

      desviacion = sd(x),

      asimetria = calcular_asimetria(x),

      asimetria_log = calcular_asimetria(
        log1p(x)
      ),

      q01 = q[2],

      q05 = q[3],

      q25 = q[4],

      q50 = q[5],

      q75 = q[6],

      q90 = q[7],

      q95 = q[8],

      q99 = q[9],

      minimo = q[1],

      maximo = q[10],

      IQR = iqr,

      limite_inferior_IQR = limite_inferior,

      limite_superior_IQR = limite_superior,

      valores_extremos = sum(extremos),

      porcentaje_extremos =
        mean(extremos) * 100,

      costos_cero = sum(x == 0),

      porcentaje_cero =
        mean(x == 0) * 100

    )

  },

  by = ESPEC_COD_AUD
]

setorder(resumen, -registros)

cat("\n========== AUDITORIA ESTADISTICA ==========\n")

print(resumen)

# ============================================================
# 6. COMPARACION DE COSTOS POR INTERVALOS
# ============================================================

datos[
  ,
  RANGO_COSTO := fcase(

    VAL_TOT_NUM < 5000,
    "01 - Menor de 5.000",

    VAL_TOT_NUM < 50000,
    "02 - Entre 5.000 y 49.999,99",

    default = "03 - Igual o superior a 50.000"

  )
]

tabla_rangos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03"),
  .(registros = .N),
  by = .(
    especialidad = ESPEC_COD_AUD,
    rango = RANGO_COSTO
  )
]

tabla_rangos[
  ,
  porcentaje := 100 * registros / sum(registros),
  by = especialidad
]

setorder(tabla_rangos, especialidad, rango)

cat("\n========== INTERVALOS DE COSTO ==========\n")

print(tabla_rangos)

# ============================================================
# 7. IDENTIFICAR REGISTROS CON COSTO CERO
# ============================================================

ceros <- datos[
  VAL_TOT_NUM == 0
]

campos_ceros <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "COBRANCA",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "MUNIC_RES",
    "UF_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(ceros)
)

detalle_ceros <- ceros[
  ,
  ..campos_ceros
]

cat("\n========== REGISTROS CON COSTO CERO ==========\n")

print(detalle_ceros)

# ============================================================
# 8. IDENTIFICAR COSTOS EXTREMOS
# ============================================================

limites <- resumen[
  ,
  .(
    ESPEC_COD_AUD,
    limite_superior_IQR
  )
]

campos_extremos <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DIAG_SECUN",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "UF_ARCHIVO",
    "ANO_ARCHIVO",
    "MES_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(datos)
)

extremos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

extremos <- merge(
  extremos,
  limites,
  by = "ESPEC_COD_AUD"
)

extremos <- extremos[
  VAL_TOT_NUM > limite_superior_IQR
]

setorder(
  extremos,
  ESPEC_COD_AUD,
  -VAL_TOT_NUM
)

extremos_top <- extremos[
  ,
  head(.SD, 25),
  by = ESPEC_COD_AUD,
  .SDcols = campos_extremos
]

cat("\n========== MAYORES COSTOS EXTREMOS ==========\n")

print(extremos_top)

# ============================================================
# 9. PREPARAR DATOS PARA GRAFICOS
# ============================================================

graf <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

graf[
  ,
  COSTO_LOG10 := log10(VAL_TOT_NUM + 1)
]

# ============================================================
# 10. HISTOGRAMAS COMPARATIVOS
# ============================================================

graf_hist <- ggplot(
  graf,
  aes(x = COSTO_LOG10)
) +

  geom_histogram(
    bins = 60
  ) +

  facet_wrap(
    ~ ESPEC_COD_AUD,
    scales = "free_y"
  ) +

  labs(
    title = "Distribucion del valor AIH",
    subtitle = "Especialidades clinica y quirurgica",
    x = "log10(VAL_TOT + 1)",
    y = "Numero de hospitalizaciones"
  ) +

  theme_minimal()

ggsave(
  "outputs/13_3_histograma_costos.png",
  graf_hist,
  width = 10,
  height = 6,
  dpi = 300
)

# ============================================================
# 11. BOXPLOT COMPARATIVO
# ============================================================

graf_box <- ggplot(
  graf,
  aes(
    x = ESPEC_COD_AUD,
    y = COSTO_LOG10
  )
) +

  geom_boxplot(
    outlier.alpha = 0.15
  ) +

  labs(
    title = "Comparacion de costos por especialidad",
    x = "Codigo de especialidad",
    y = "log10(VAL_TOT + 1)"
  ) +

  theme_minimal()

ggsave(
  "outputs/13_3_boxplot_costos.png",
  graf_box,
  width = 9,
  height = 6,
  dpi = 300
)

# ============================================================
# 12. GUARDAR RESULTADOS
# ============================================================

fwrite(
  resumen,
  "outputs/13_3_auditoria_estadistica.csv",
  bom = TRUE
)

fwrite(
  tabla_rangos,
  "outputs/13_3_intervalos_costos.csv",
  bom = TRUE
)

fwrite(
  detalle_ceros,
  "outputs/13_3_detalle_costos_cero.csv",
  bom = TRUE
)

fwrite(
  extremos_top,
  "outputs/13_3_costos_extremos.csv",
  bom = TRUE
)

# ============================================================
# 13. INFORME FINAL
# ============================================================

cat("\n============================================\n")

cat("SCRIPT 13.3 FINALIZADO\n")

cat("============================================\n")

cat("Registros analizados:", nrow(datos), "\n")

cat("Registros con costo cero:", nrow(ceros), "\n")

cat("Extremos quirurgicos:",
    extremos[ESPEC_COD_AUD == "01", .N], "\n")

cat("Extremos clinicos:",
    extremos[ESPEC_COD_AUD == "03", .N], "\n")

cat("\nResultados guardados en outputs/\n")

cat("\n============================================\n")





























# ============================================================
# TALLER 3 - SCRIPT 13.3
# AUDITORIA ESTADISTICA AVANZADA DE VAL_TOT
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# ============================================================
# 1. CONFIGURACION
# ============================================================

ruta_base <- "data/processed/base_nacional_n18.rds"

if (!file.exists(ruta_base)) {
  stop("No se encuentra la base nacional.")
}

dir.create("outputs", showWarnings = FALSE)

datos <- readRDS(ruta_base)

setDT(datos)

# ============================================================
# 2. VERIFICAR VARIABLES
# ============================================================

if (!"VAL_TOT" %in% names(datos)) {
  stop("No existe VAL_TOT.")
}

candidatas_espec <- intersect(
  c("ESPEC", "ESPEC_COD", "ESPEC_COD_MODEL"),
  names(datos)
)

if (length(candidatas_espec) == 0) {
  stop("No se encuentra la variable de especialidad.")
}

col_espec <- candidatas_espec[1]

cat("Variable de especialidad:", col_espec, "\n")

# ============================================================
# 3. NORMALIZAR VARIABLES
# ============================================================

datos[, VAL_TOT_NUM := suppressWarnings(
  as.numeric(
    gsub(
      ",", ".",
      trimws(as.character(VAL_TOT)),
      fixed = TRUE
    )
  )
)]

datos[, ESPEC_COD_AUD := trimws(
  as.character(get(col_espec))
)]

datos[
  is.na(ESPEC_COD_AUD) | ESPEC_COD_AUD == "",
  ESPEC_COD_AUD := "SIN_DATO"
]

datos[
  grepl("^[0-9]+$", ESPEC_COD_AUD),
  ESPEC_COD_AUD := sprintf(
    "%02d",
    as.integer(ESPEC_COD_AUD)
  )
]

if (anyNA(datos$VAL_TOT_NUM)) {
  stop("Hay valores de VAL_TOT que no pudieron convertirse.")
}

if (any(datos$VAL_TOT_NUM < 0)) {
  stop("Se encontraron costos negativos. Revisar.")
}

cat("\nREGISTROS:", nrow(datos), "\n")

# ============================================================
# 4. FUNCION DE ASIMETRIA
# ============================================================

calcular_asimetria <- function(x) {
  
  x <- x[is.finite(x)]
  
  if (length(x) < 3 || sd(x) == 0) {
    return(NA_real_)
  }
  
  mean(
    ((x - mean(x)) / sd(x))^3
  )
  
}

# ============================================================
# 5. DISTRIBUCION ESTADISTICA POR ESPECIALIDAD
# ============================================================

resumen <- datos[
  ,
  {
    
    x <- VAL_TOT_NUM
    
    q <- quantile(
      x,
      probs = c(
        0, 0.01, 0.05, 0.25,
        0.50, 0.75, 0.90,
        0.95, 0.99, 1
      ),
      na.rm = TRUE
    )
    
    iqr <- IQR(x, na.rm = TRUE)
    
    limite_inferior <- q[4] - 1.5 * iqr
    
    limite_superior <- q[6] + 1.5 * iqr
    
    extremos <- (
      x < limite_inferior |
        x > limite_superior
    )
    
    .(
      
      registros = .N,
      
      media = mean(x),
      
      mediana = median(x),
      
      desviacion = sd(x),
      
      asimetria = calcular_asimetria(x),
      
      asimetria_log = calcular_asimetria(
        log1p(x)
      ),
      
      q01 = q[2],
      
      q05 = q[3],
      
      q25 = q[4],
      
      q50 = q[5],
      
      q75 = q[6],
      
      q90 = q[7],
      
      q95 = q[8],
      
      q99 = q[9],
      
      minimo = q[1],
      
      maximo = q[10],
      
      IQR = iqr,
      
      limite_inferior_IQR = limite_inferior,
      
      limite_superior_IQR = limite_superior,
      
      valores_extremos = sum(extremos),
      
      porcentaje_extremos =
        mean(extremos) * 100,
      
      costos_cero = sum(x == 0),
      
      porcentaje_cero =
        mean(x == 0) * 100
      
    )
    
  },
  
  by = ESPEC_COD_AUD
]

setorder(resumen, -registros)

cat("\n========== AUDITORIA ESTADISTICA ==========\n")

print(resumen)

# ============================================================
# 6. COMPARACION DE COSTOS POR INTERVALOS
# ============================================================

datos[
  ,
  RANGO_COSTO := fcase(
    
    VAL_TOT_NUM < 5000,
    "01 - Menor de 5.000",
    
    VAL_TOT_NUM < 50000,
    "02 - Entre 5.000 y 49.999,99",
    
    default = "03 - Igual o superior a 50.000"
    
  )
]

tabla_rangos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03"),
  .(registros = .N),
  by = .(
    especialidad = ESPEC_COD_AUD,
    rango = RANGO_COSTO
  )
]

tabla_rangos[
  ,
  porcentaje := 100 * registros / sum(registros),
  by = especialidad
]

setorder(tabla_rangos, especialidad, rango)

cat("\n========== INTERVALOS DE COSTO ==========\n")

print(tabla_rangos)

# ============================================================
# 7. IDENTIFICAR REGISTROS CON COSTO CERO
# ============================================================

ceros <- datos[
  VAL_TOT_NUM == 0
]

campos_ceros <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "COBRANCA",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "MUNIC_RES",
    "UF_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(ceros)
)

detalle_ceros <- ceros[
  ,
  ..campos_ceros
]

cat("\n========== REGISTROS CON COSTO CERO ==========\n")

print(detalle_ceros)

# ============================================================
# 8. IDENTIFICAR COSTOS EXTREMOS
# ============================================================

limites <- resumen[
  ,
  .(
    ESPEC_COD_AUD,
    limite_superior_IQR
  )
]

campos_extremos <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "DIAG_PRINC",
    "DIAG_SECUN",
    "PROC_SOLIC",
    "PROC_REA",
    "CNES",
    "UF_ARCHIVO",
    "ANO_ARCHIVO",
    "MES_ARCHIVO",
    "source",
    "VAL_TOT",
    "VAL_TOT_NUM"
  ),
  names(datos)
)

extremos <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

extremos <- merge(
  extremos,
  limites,
  by = "ESPEC_COD_AUD"
)

extremos <- extremos[
  VAL_TOT_NUM > limite_superior_IQR
]

setorder(
  extremos,
  ESPEC_COD_AUD,
  -VAL_TOT_NUM
)

extremos_top <- extremos[
  ,
  head(.SD, 25),
  by = ESPEC_COD_AUD,
  .SDcols = campos_extremos
]

cat("\n========== MAYORES COSTOS EXTREMOS ==========\n")

print(extremos_top)

# ============================================================
# 9. PREPARAR DATOS PARA GRAFICOS
# ============================================================

graf <- datos[
  ESPEC_COD_AUD %chin% c("01", "03")
]

graf[
  ,
  COSTO_LOG10 := log10(VAL_TOT_NUM + 1)
]

# ============================================================
# 10. HISTOGRAMAS COMPARATIVOS
# ============================================================

graf_hist <- ggplot(
  graf,
  aes(x = COSTO_LOG10)
) +
  
  geom_histogram(
    bins = 60
  ) +
  
  facet_wrap(
    ~ ESPEC_COD_AUD,
    scales = "free_y"
  ) +
  
  labs(
    title = "Distribucion del valor AIH",
    subtitle = "Especialidades clinica y quirurgica",
    x = "log10(VAL_TOT + 1)",
    y = "Numero de hospitalizaciones"
  ) +
  
  theme_minimal()

ggsave(
  "outputs/13_3_histograma_costos.png",
  graf_hist,
  width = 10,
  height = 6,
  dpi = 300
)

# ============================================================
# 11. BOXPLOT COMPARATIVO
# ============================================================

graf_box <- ggplot(
  graf,
  aes(
    x = ESPEC_COD_AUD,
    y = COSTO_LOG10
  )
) +
  
  geom_boxplot(
    outlier.alpha = 0.15
  ) +
  
  labs(
    title = "Comparacion de costos por especialidad",
    x = "Codigo de especialidad",
    y = "log10(VAL_TOT + 1)"
  ) +
  
  theme_minimal()

ggsave(
  "outputs/13_3_boxplot_costos.png",
  graf_box,
  width = 9,
  height = 6,
  dpi = 300
)

# ============================================================
# 12. GUARDAR RESULTADOS
# ============================================================

fwrite(
  resumen,
  "outputs/13_3_auditoria_estadistica.csv",
  bom = TRUE
)

fwrite(
  tabla_rangos,
  "outputs/13_3_intervalos_costos.csv",
  bom = TRUE
)

fwrite(
  detalle_ceros,
  "outputs/13_3_detalle_costos_cero.csv",
  bom = TRUE
)

fwrite(
  extremos_top,
  "outputs/13_3_costos_extremos.csv",
  bom = TRUE
)

# ============================================================
# 13. INFORME FINAL
# ============================================================

cat("\n============================================\n")

cat("SCRIPT 13.3 FINALIZADO\n")

cat("============================================\n")

cat("Registros analizados:", nrow(datos), "\n")

cat("Registros con costo cero:", nrow(ceros), "\n")

cat("Extremos quirurgicos:",
    extremos[ESPEC_COD_AUD == "01", .N], "\n")

cat("Extremos clinicos:",
    extremos[ESPEC_COD_AUD == "03", .N], "\n")

cat("\nResultados guardados en outputs/\n")

cat("\n============================================\n")































# ============================================================
# TALLER 3 - SCRIPT 13.4
# AUDITORIA DE HOSPITALES Y PROCEDIMIENTOS
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# ============================================================
# 1. CARGAR BASE
# ============================================================

datos <- readRDS(
  "data/processed/base_nacional_n18.rds"
)

setDT(datos)

dir.create(
  "outputs",
  showWarnings = FALSE
)

# ============================================================
# 2. VALIDAR VARIABLES
# ============================================================

requeridas <- c(
  "N_AIH",
  "IDENT",
  "ESPEC",
  "VAL_TOT",
  "CNES",
  "PROC_REA",
  "PROC_SOLIC"
)

faltantes <- setdiff(
  requeridas,
  names(datos)
)

if (length(faltantes) > 0) {
  stop(
    paste(
      "Faltan variables:",
      paste(faltantes, collapse = ", ")
    )
  )
}

# ============================================================
# 3. NORMALIZAR
# ============================================================

datos[
  ,
  VAL_TOT_NUM := as.numeric(
    gsub(
      ",",
      ".",
      trimws(as.character(VAL_TOT)),
      fixed = TRUE
    )
  )
]

datos[
  ,
  ESPEC_COD_AUD := trimws(
    as.character(ESPEC)
  )
]

datos[
  grepl("^[0-9]+$", ESPEC_COD_AUD),
  ESPEC_COD_AUD := sprintf(
    "%02d",
    as.integer(ESPEC_COD_AUD)
  )
]

if (anyNA(datos$VAL_TOT_NUM)) {
  stop("Existen valores no convertibles en VAL_TOT.")
}

# ============================================================
# 4. CALCULAR LIMITES IQR
# ============================================================

limites <- datos[
  ESPEC_COD_AUD %chin% c("01", "03"),
  {
    q1 <- quantile(
      VAL_TOT_NUM,
      0.25,
      names = FALSE
    )
    
    q3 <- quantile(
      VAL_TOT_NUM,
      0.75,
      names = FALSE
    )
    
    .(
      q1 = q1,
      q3 = q3,
      limite_superior = q3 + 1.5 * (q3 - q1)
    )
  },
  by = ESPEC_COD_AUD
]

# ============================================================
# 5. EXTRAER COSTOS EXTREMOS
# ============================================================

extremos <- merge(
  datos[
    ESPEC_COD_AUD %chin% c("01", "03")
  ],
  limites[
    ,
    .(
      ESPEC_COD_AUD,
      limite_superior
    )
  ],
  by = "ESPEC_COD_AUD"
)

extremos <- extremos[
  VAL_TOT_NUM > limite_superior
]

cat("\n========== COSTOS EXTREMOS ==========\n")

print(
  extremos[
    ,
    .(
      registros = .N,
      media = mean(VAL_TOT_NUM),
      mediana = median(VAL_TOT_NUM),
      maximo = max(VAL_TOT_NUM)
    ),
    by = ESPEC_COD_AUD
  ]
)

# ============================================================
# 6. AUDITORIA POR HOSPITAL (CNES)
# ============================================================

hospital_total <- datos[
  ESPEC_COD_AUD %chin% c("01", "03") &
    !is.na(CNES) & CNES != "",
  .(
    n_total = .N,
    mediana_total = median(VAL_TOT_NUM),
    maximo_total = max(VAL_TOT_NUM)
  ),
  by = .(
    ESPEC_COD_AUD,
    CNES
  )
]

hospital_extremos <- extremos[
  !is.na(CNES) & CNES != "",
  .(
    n_extremos = .N,
    mediana_extremos = median(VAL_TOT_NUM),
    maximo_extremos = max(VAL_TOT_NUM)
  ),
  by = .(
    ESPEC_COD_AUD,
    CNES
  )
]

auditoria_hospitales <- merge(
  hospital_total,
  hospital_extremos,
  by = c(
    "ESPEC_COD_AUD",
    "CNES"
  ),
  all.x = TRUE
)

auditoria_hospitales[
  is.na(n_extremos),
  n_extremos := 0L
]

auditoria_hospitales[
  ,
  pct_extremos := 100 * n_extremos / n_total
]

auditoria_hospitales <- auditoria_hospitales[
  n_total >= 10
]

setorder(
  auditoria_hospitales,
  ESPEC_COD_AUD,
  -n_extremos,
  -pct_extremos
)

top_hospitales <- auditoria_hospitales[
  ,
  head(.SD, 20),
  by = ESPEC_COD_AUD
]

cat("\n========== HOSPITALES CON MAYORES COSTOS ==========\n")

print(top_hospitales)

# ============================================================
# 7. AUDITORIA POR PROCEDIMIENTO REALIZADO
# ============================================================

procedimiento_total <- datos[
  ESPEC_COD_AUD %chin% c("01", "03") &
    !is.na(PROC_REA) &
    PROC_REA != "" &
    PROC_REA != "0000",
  .(
    n_total = .N,
    mediana_total = median(VAL_TOT_NUM),
    maximo_total = max(VAL_TOT_NUM)
  ),
  by = .(
    ESPEC_COD_AUD,
    PROC_REA
  )
]

procedimiento_extremos <- extremos[
  !is.na(PROC_REA) &
    PROC_REA != "" &
    PROC_REA != "0000",
  .(
    n_extremos = .N,
    mediana_extremos = median(VAL_TOT_NUM),
    maximo_extremos = max(VAL_TOT_NUM)
  ),
  by = .(
    ESPEC_COD_AUD,
    PROC_REA
  )
]

auditoria_procedimientos <- merge(
  procedimiento_total,
  procedimiento_extremos,
  by = c(
    "ESPEC_COD_AUD",
    "PROC_REA"
  ),
  all.x = TRUE
)

auditoria_procedimientos[
  is.na(n_extremos),
  n_extremos := 0L
]

auditoria_procedimientos[
  ,
  pct_extremos := 100 * n_extremos / n_total
]

setorder(
  auditoria_procedimientos,
  ESPEC_COD_AUD,
  -n_extremos,
  -pct_extremos
)

top_procedimientos <- auditoria_procedimientos[
  ,
  head(.SD, 20),
  by = ESPEC_COD_AUD
]

cat("\n========== PROCEDIMIENTOS ==========\n")

print(top_procedimientos)

# ============================================================
# 8. AUDITORIA DE AIH REPETIDAS
# ============================================================

duplicados_aih <- datos[
  !is.na(N_AIH) & N_AIH != "",
  .(
    n_registros = .N,
    
    n_valores_VAL_TOT = uniqueN(VAL_TOT_NUM),
    
    n_especialidades = uniqueN(ESPEC_COD_AUD),
    
    n_ident = uniqueN(IDENT),
    
    valores = paste(
      sort(unique(VAL_TOT_NUM)),
      collapse = " | "
    ),
    
    especialidades = paste(
      sort(unique(ESPEC_COD_AUD)),
      collapse = " | "
    ),
    
    identificaciones = paste(
      sort(unique(IDENT)),
      collapse = " | "
    )
  ),
  by = N_AIH
]

duplicados_aih <- duplicados_aih[
  n_registros > 1
]

setorder(
  duplicados_aih,
  -n_registros
)

detalle_duplicados <- datos[
  N_AIH %chin% duplicados_aih$N_AIH
]

cat("\n========== AIH REPETIDAS ==========\n")

cat(
  "AIH con mas de un registro:",
  nrow(duplicados_aih),
  "\n"
)

cat(
  "Registros involucrados:",
  nrow(detalle_duplicados),
  "\n"
)

cat(
  "AIH con valores diferentes de VAL_TOT:",
  sum(duplicados_aih$n_valores_VAL_TOT > 1),
  "\n"
)

print(duplicados_aih)

# ============================================================
# 9. GUARDAR RESULTADOS
# ============================================================

fwrite(
  limites,
  "outputs/13_4_limites_iqr.csv",
  bom = TRUE
)

fwrite(
  top_hospitales,
  "outputs/13_4_auditoria_hospitales.csv",
  bom = TRUE
)

fwrite(
  top_procedimientos,
  "outputs/13_4_auditoria_procedimientos.csv",
  bom = TRUE
)

fwrite(
  duplicados_aih,
  "outputs/13_4_aih_duplicadas.csv",
  bom = TRUE
)

fwrite(
  detalle_duplicados,
  "outputs/13_4_detalle_aih_duplicadas.csv",
  bom = TRUE
)

# ============================================================
# 10. FINAL
# ============================================================

cat("\n============================================\n")

cat("SCRIPT 13.4 FINALIZADO\n")

cat("Registros analizados:", nrow(datos), "\n")

cat("Costos extremos:", nrow(extremos), "\n")

cat("AIH repetidas:", nrow(duplicados_aih), "\n")

cat("============================================\n")























# ============================================================
# TALLER 3 - SCRIPT 13.5
# REVISION FINAL DE DUPLICADOS Y HOSPITALES
# ============================================================

library(data.table)

# 1. DETALLE DE LA AIH REPETIDA

campos_revision <- intersect(
  c(
    "N_AIH",
    "IDENT",
    "ESPEC",
    "UF_ARCHIVO",
    "ANO_ARCHIVO",
    "MES_ARCHIVO",
    "source",
    "CNES",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "DIAG_PRINC",
    "PROC_SOLIC",
    "PROC_REA",
    "VAL_TOT",
    "COBRANCA",
    "NASC",
    "SEXO",
    "MUNIC_RES",
    "SEQ_AIH5"
  ),
  names(datos)
)

cat("\n========== DETALLE AIH REPETIDA ==========\n")

print(
  detalle_duplicados[
    ,
    ..campos_revision
  ]
)

# 2. COMPROBAR DUPLICADOS DENTRO DEL ARCHIVO FUENTE

if ("source" %in% names(datos)) {
  
  duplicados_fuente <- datos[
    !is.na(N_AIH) & N_AIH != "",
    .(
      registros = .N,
      identificaciones = paste(
        sort(unique(IDENT)),
        collapse = " | "
      )
    ),
    by = .(source, N_AIH)
  ][
    registros > 1
  ]
  
} else {
  
  duplicados_fuente <- datos[
    !is.na(N_AIH) & N_AIH != "",
    .(
      registros = .N,
      identificaciones = paste(
        sort(unique(IDENT)),
        collapse = " | "
      )
    ),
    by = .(
      UF_ARCHIVO,
      ANO_ARCHIVO,
      MES_ARCHIVO,
      N_AIH
    )
  ][
    registros > 1
  ]
  
}

cat("\n========== DUPLICADOS POR ARCHIVO ==========\n")

print(duplicados_fuente)

# 3. IDENTIFICAR FILAS COMPLETAMENTE IDENTICAS

cat(
  "\nFilas completamente identicas:",
  sum(duplicated(datos)),
  "\n"
)

# 4. RANKING DE HOSPITALES POR PORCENTAJE
# Solo hospitales con al menos 100 registros

hospitales_pct <- copy(
  auditoria_hospitales[
    n_total >= 100
  ]
)

setorder(
  hospitales_pct,
  ESPEC_COD_AUD,
  -pct_extremos,
  -n_extremos
)

top_hospitales_pct <- hospitales_pct[
  ,
  head(.SD, 10),
  by = ESPEC_COD_AUD
]

cat("\n========== HOSPITALES POR PORCENTAJE ==========\n")

print(top_hospitales_pct)

# 5. GUARDAR RESULTADOS

fwrite(
  duplicados_fuente,
  "outputs/13_5_duplicados_por_archivo.csv",
  bom = TRUE
)

fwrite(
  top_hospitales_pct,
  "outputs/13_5_hospitales_porcentaje.csv",
  bom = TRUE
)

fwrite(
  detalle_duplicados,
  "outputs/13_5_detalle_duplicados.csv",
  bom = TRUE
)

cat("\nSCRIPT 13.5 FINALIZADO\n")

