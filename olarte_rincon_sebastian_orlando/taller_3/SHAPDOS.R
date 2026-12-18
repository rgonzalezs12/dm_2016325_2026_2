
# ============================================================
# SCRIPT 20.1 - AUDITORIA DE MODELOS Y DATOS PARA SHAP
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(xgboost)

cat("\n========== VERSIONES ==========\n")
cat("XGBoost:", as.character(packageVersion("xgboost")), "\n")

# ------------------------------------------------------------
# 1. INSPECCIONAR MODELOS GUARDADOS
# ------------------------------------------------------------

inspeccionar_modelo <- function(archivo) {
  
  cat("\n========================================\n")
  cat("ARCHIVO:", archivo, "\n")
  cat("========================================\n")
  
  if (!file.exists(archivo)) {
    cat("ARCHIVO NO ENCONTRADO\n")
    return(invisible(NULL))
  }
  
  objeto <- readRDS(archivo)
  
  cat("CLASE:", paste(class(objeto), collapse = ", "), "\n")
  cat("TIPO:", typeof(objeto), "\n")
  
  if (inherits(objeto, "xgb.Booster")) {
    
    cat("\nMODELO XGBOOST DIRECTO\n")
    cat("VARIABLES DEL MODELO:\n")
    print(objeto$feature_names)
    
  } else if (is.list(objeto)) {
    
    cat("\nELEMENTOS DEL OBJETO:\n")
    print(names(objeto))
    
    for (nombre in names(objeto)) {
      
      elemento <- objeto[[nombre]]
      
      cat("\nELEMENTO:", nombre, "\n")
      cat("Clase:", paste(class(elemento), collapse = ", "), "\n")
      
      if (!is.null(dim(elemento))) {
        cat("Dimensiones:", paste(dim(elemento), collapse = " x "), "\n")
      }
      
      if (is.data.frame(elemento)) {
        cat("Columnas:\n")
        print(names(elemento))
      }
      
      if (inherits(elemento, "xgb.Booster")) {
        cat("FEATURES XGBOOST:\n")
        print(elemento$feature_names)
      }
    }
    
  } else if (is.data.frame(objeto)) {
    
    cat("DIMENSIONES:\n")
    print(dim(objeto))
    
    cat("COLUMNAS:\n")
    print(names(objeto))
  }
  
  rm(objeto)
  invisible(gc())
}

modelos <- c(
  "models/18_xgb_ingreso.rds",
  "models/18_xgb_ingreso_hospital.rds",
  "models/18_xgb_sensibilidad_ampliado.rds",
  "models/18_ranger_ingreso.rds",
  "data/processed/modelo_final_temporal_n18.rds",
  "data/processed/modelo_anticipado_n18.rds",
  "data/processed/modelo_candidato_n18.rds"
)

for (archivo in modelos) {
  inspeccionar_modelo(archivo)
}

# ------------------------------------------------------------
# 2. INSPECCIONAR BASES PROCESADAS
# ------------------------------------------------------------

bases <- c(
  "data/processed/base_modelo_admision.rds",
  "data/processed/base_modelado_n18_principal.rds",
  "data/processed/base_modelado_n18_ampliado.rds"
)

for (archivo in bases) {
  
  cat("\n========================================\n")
  cat("BASE:", archivo, "\n")
  
  if (file.exists(archivo)) {
    
    base <- readRDS(archivo)
    
    cat("CLASE:", paste(class(base), collapse = ", "), "\n")
    
    if (is.data.frame(base)) {
      
      cat("DIMENSIONES:\n")
      print(dim(base))
      
      cat("COLUMNAS:\n")
      print(names(base))
      
    } else if (is.list(base)) {
      
      cat("ELEMENTOS:\n")
      print(names(base))
      
      for (nombre in names(base)) {
        
        elemento <- base[[nombre]]
        
        cat(
          nombre,
          "|",
          paste(class(elemento), collapse = ", "),
          "|"
        )
        
        if (!is.null(dim(elemento))) {
          cat(paste(dim(elemento), collapse = " x "))
        }
        
        cat("\n")
      }
    }
    
    rm(base)
    invisible(gc())
    
  } else {
    cat("NO ENCONTRADA\n")
  }
}

# ------------------------------------------------------------
# 3. INSPECCIONAR ARCHIVOS DE PREDICCIONES
# ------------------------------------------------------------

archivos_csv <- c(
  "outputs/18_predicciones_test.csv",
  "outputs/15_predicciones_test.csv",
  "outputs/19_3_metricas_graficas.csv",
  "outputs/16_1_mapeo_features_xgboost.csv",
  "outputs/17_3_predictores_ingreso.csv",
  "outputs/17_3_predictores_ampliados.csv",
  "outputs/14_auditoria_variables_modelo.csv"
)

for (archivo in archivos_csv) {
  
  cat("\n========================================\n")
  cat("CSV:", archivo, "\n")
  
  if (file.exists(archivo)) {
    
    tabla <- fread(archivo, nrows = 5)
    
    cat("COLUMNAS:\n")
    print(names(tabla))
    
    cat("PRIMEROS REGISTROS:\n")
    print(tabla)
    
  } else {
    cat("NO ENCONTRADO\n")
  }
}

# ------------------------------------------------------------
# 4. OBJETOS DISPONIBLES EN RSTUDIO
# ------------------------------------------------------------

cat("\n========== OBJETOS EN MEMORIA ==========\n")

objetos <- ls(envir = .GlobalEnv)

objetos <- objetos[
  grepl(
    "train|test|xgb|model|base|pred|data|matriz|feature",
    objetos,
    ignore.case = TRUE
  )
]

print(objetos)

for (nombre in objetos) {
  
  objeto <- get(nombre, envir = .GlobalEnv)
  
  cat("\nOBJETO:", nombre, "\n")
  cat("CLASE:", paste(class(objeto), collapse = ", "), "\n")
  
  if (!is.null(dim(objeto))) {
    cat("DIMENSIONES:", paste(dim(objeto), collapse = " x "), "\n")
  }
}

cat("\n========================================\n")
cat("SCRIPT 20.1 FINALIZADO\n")
cat("========================================\n")
























# ============================================================
# TALLER 3 - SCRIPT 20.2
# CALCULO DE VALORES SHAP - XGBOOST
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(xgboost)
library(ggplot2)

# 1. CARGAR MODELO Y DATOS -------------------------------------

obj <- readRDS(
  "data/processed/modelo_candidato_n18.rds"
)

modelo_shap <- obj$modelo
X <- obj$test_x

y <- obj$test_y
pred_guardada <- obj$test_pred
ids <- obj$test_id

stopifnot(
  inherits(modelo_shap, "xgb.Booster"),
  nrow(X) == length(y),
  nrow(X) == length(pred_guardada),
  nrow(X) == length(ids)
)

cat("\n========== MODELO SHAP ==========\n")

cat("Observaciones:", nrow(X), "\n")
cat("Variables codificadas:", ncol(X), "\n")
cat("Variables originales:", length(obj$predictores), "\n")

cat("\nPrimeras columnas de la matriz:\n")
print(head(colnames(X), 15))

# 2. SELECCIONAR MUESTRA ---------------------------------------

set.seed(20261205)

n_shap <- min(1000L, nrow(X))

indices <- sort(
  sample(seq_len(nrow(X)), n_shap)
)

X_shap <- X[
  indices,
  ,
  drop = FALSE
]

cat("\nObservaciones seleccionadas:", n_shap, "\n")

# 3. IDENTIFICAR NOMBRES DE VARIABLES -------------------------

features <- colnames(X)

if (is.null(features)) {
  
  features <- paste0(
    "f",
    0:(ncol(X) - 1)
  )
  
}

features <- make.unique(features)

# 4. CALCULAR SHAP --------------------------------------------

cat("\nCalculando valores SHAP...\n")

shap_raw <- predict(
  modelo_shap,
  newdata = X_shap,
  predcontrib = TRUE
)

shap_raw <- as.matrix(shap_raw)

stopifnot(
  nrow(shap_raw) == n_shap,
  ncol(shap_raw) == ncol(X) + 1
)

# Separar contribuciones y valor base

shap <- shap_raw[
  ,
  -ncol(shap_raw),
  drop = FALSE
]

colnames(shap) <- features

valor_base <- shap_raw[
  ,
  ncol(shap_raw)
]

# 5. VALIDAR PROPIEDAD ADITIVA -------------------------------

margen <- as.numeric(
  predict(
    modelo_shap,
    newdata = X_shap,
    outputmargin = TRUE
  )
)

error_aditivo <- max(
  abs(rowSums(shap_raw) - margen)
)

pred_directa <- as.numeric(
  predict(
    modelo_shap,
    newdata = X_shap
  )
)

error_prediccion <- max(
  abs(pred_directa - pred_guardada[indices]),
  na.rm = TRUE
)

cat("\n========== VALIDACION SHAP ==========\n")

cat("Error de aditividad:", error_aditivo, "\n")

cat(
  "Diferencia frente a predicciones guardadas:",
  error_prediccion,
  "\n"
)

# 6. IMPORTANCIA GLOBAL SHAP ----------------------------------

importancia_shap <- data.table(
  Feature = features,
  SHAP_medio_absoluto = colMeans(abs(shap)),
  SHAP_medio = colMeans(shap),
  SHAP_desviacion = apply(shap, 2, sd)
)

importancia_shap[
  ,
  importancia_pct :=
    100 * SHAP_medio_absoluto /
    sum(SHAP_medio_absoluto)
]

setorder(
  importancia_shap,
  -SHAP_medio_absoluto
)

# 7. RECUPERAR MAPEO DE VARIABLES ------------------------------

archivo_mapa <- "outputs/16_1_mapeo_features_xgboost.csv"

if (file.exists(archivo_mapa)) {
  
  mapa <- fread(archivo_mapa)
  
  if (all(c(
    "Feature",
    "predictor_original"
  ) %in% names(mapa))) {
    
    mapa <- unique(
      mapa[
        ,
        .(Feature, predictor_original)
      ]
    )
    
    importancia_shap <- merge(
      importancia_shap,
      mapa,
      by = "Feature",
      all.x = TRUE
    )
    
  }
}

# Incorporar importancia nativa del modelo

if (!is.null(obj$importancia) &&
    "Feature" %in% names(obj$importancia)) {
  
  imp_nativa <- as.data.table(obj$importancia)
  
  columnas_imp <- intersect(
    c("Feature", "Gain", "Cover", "Frequency"),
    names(imp_nativa)
  )
  
  importancia_shap <- merge(
    importancia_shap,
    imp_nativa[, ..columnas_imp],
    by = "Feature",
    all.x = TRUE
  )
  
}

setorder(
  importancia_shap,
  -SHAP_medio_absoluto
)

cat("\n========== TOP 20 IMPORTANCIA SHAP ==========\n")

print(
  head(importancia_shap, 20)
)

# 8. GRAFICA DE IMPORTANCIA GLOBAL ----------------------------

top20 <- head(importancia_shap, 20)

g_importancia <- ggplot(
  top20,
  aes(
    x = reorder(Feature, SHAP_medio_absoluto),
    y = SHAP_medio_absoluto
  )
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "Importancia global de variables - SHAP",
    subtitle = "Media del valor absoluto de SHAP",
    x = "Variable",
    y = "Importancia SHAP"
  ) +
  theme_minimal(base_size = 11)

ggsave(
  "outputs/20_2_importancia_SHAP.png",
  g_importancia,
  width = 11,
  height = 8,
  dpi = 300
)

# 9. DISTRIBUCION DE CONTRIBUCIONES SHAP ----------------------

top_features <- top20$Feature

posiciones <- match(
  top_features,
  features
)

valores <- as.matrix(
  X_shap[
    ,
    posiciones,
    drop = FALSE
  ]
)

shap_top <- shap[
  ,
  posiciones,
  drop = FALSE
]

datos_beeswarm <- data.table(
  ID = rep(seq_len(n_shap), times = length(posiciones)),
  Feature = rep(top_features, each = n_shap),
  SHAP = as.vector(shap_top),
  VALOR = as.vector(valores)
)

datos_beeswarm[
  ,
  valor_relativo := {
    
    minimo <- min(VALOR, na.rm = TRUE)
    maximo <- max(VALOR, na.rm = TRUE)
    
    if (!is.finite(minimo) ||
        !is.finite(maximo) ||
        maximo == minimo) {
      
      rep(0.5, .N)
      
    } else {
      
      (VALOR - minimo) / (maximo - minimo)
      
    }
    
  },
  by = Feature
]

datos_beeswarm[
  ,
  Feature := factor(
    Feature,
    levels = rev(top_features)
  )
]

g_beeswarm <- ggplot(
  datos_beeswarm,
  aes(
    x = SHAP,
    y = Feature,
    color = valor_relativo
  )
) +
  geom_point(
    alpha = 0.45,
    size = 0.9,
    position = position_jitter(height = 0.15)
  ) +
  scale_color_gradient(
    low = "blue",
    high = "red",
    name = "Valor relativo"
  ) +
  labs(
    title = "Distribución de contribuciones SHAP",
    subtitle = "Principales 20 variables",
    x = "Valor SHAP",
    y = "Variable"
  ) +
  theme_minimal(base_size = 11)

ggsave(
  "outputs/20_2_distribucion_SHAP.png",
  g_beeswarm,
  width = 12,
  height = 9,
  dpi = 300
)

# 10. GUARDAR CONTRIBUCIONES INDIVIDUALES ---------------------

contribuciones <- as.data.table(shap)

setnames(
  contribuciones,
  features
)

contribuciones[
  ,
  `:=`(
    ID_REGISTRO = ids[indices],
    VALOR_REAL = y[indices],
    PREDICCION = pred_directa,
    VALOR_BASE_SHAP = valor_base
  )
]

setcolorder(
  contribuciones,
  c(
    "ID_REGISTRO",
    "VALOR_REAL",
    "PREDICCION",
    "VALOR_BASE_SHAP",
    features
  )
)

fwrite(
  contribuciones,
  "outputs/20_2_contribuciones_SHAP.csv",
  bom = TRUE
)

fwrite(
  importancia_shap,
  "outputs/20_2_importancia_SHAP.csv",
  bom = TRUE
)

# 11. AUDITORIA FINAL -----------------------------------------

auditoria <- data.table(
  observaciones = n_shap,
  variables = ncol(X),
  error_aditividad = error_aditivo,
  diferencia_prediccion = error_prediccion
)

fwrite(
  auditoria,
  "outputs/20_2_auditoria_SHAP.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 20.2 FINALIZADO\n")
cat("RESULTADOS SHAP GUARDADOS\n")
cat("============================================\n")












# ============================================================
# TALLER 3 - SCRIPT 20.3
# AGRUPACION SHAP Y AUDITORIA DE DISPONIBILIDAD TEMPORAL
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# 1. CARGAR RESULTADOS -----------------------------------------

obj <- readRDS(
  "data/processed/modelo_candidato_n18.rds"
)

contrib <- fread(
  "outputs/20_2_contribuciones_SHAP.csv"
)

predictores_originales <- unique(obj$predictores)

columnas_meta <- c(
  "ID_REGISTRO",
  "VALOR_REAL",
  "PREDICCION",
  "VALOR_BASE_SHAP"
)

features <- setdiff(
  names(contrib),
  columnas_meta
)

stopifnot(
  length(features) > 0,
  nrow(contrib) == 1000
)

# 2. MAPEAR VARIABLES CODIFICADAS -----------------------------

mapear_original <- function(feature) {
  
  coincidencias <- predictores_originales[
    startsWith(feature, predictores_originales)
  ]
  
  if (length(coincidencias) == 0) {
    return(NA_character_)
  }
  
  coincidencias[
    which.max(nchar(coincidencias))
  ]
}

mapeo <- data.table(
  Feature = features,
  predictor_original = vapply(
    features,
    mapear_original,
    character(1)
  )
)

cat("\n========== AUDITORIA DEL MAPEO ==========\n")

cat("Variables codificadas:", nrow(mapeo), "\n")

cat(
  "Variables correctamente asociadas:",
  sum(!is.na(mapeo$predictor_original)),
  "\n"
)

cat(
  "Variables sin asociación:",
  sum(is.na(mapeo$predictor_original)),
  "\n"
)

print(
  mapeo[is.na(predictor_original)]
)

fwrite(
  mapeo,
  "outputs/20_3_mapeo_SHAP_original.csv",
  bom = TRUE
)

# 3. AGRUPAR CONTRIBUCIONES POR VARIABLE ORIGINAL -------------

shap_original <- data.table(
  ID_REGISTRO = contrib$ID_REGISTRO,
  VALOR_REAL = contrib$VALOR_REAL,
  PREDICCION = contrib$PREDICCION
)

variables_mapeadas <- unique(
  na.omit(mapeo$predictor_original)
)

for (variable in variables_mapeadas) {
  
  columnas <- mapeo[
    predictor_original == variable,
    Feature
  ]
  
  valores <- as.matrix(
    contrib[, ..columnas]
  )
  
  shap_original[
    ,
    (variable) := rowSums(valores)
  ]
}

# 4. IMPORTANCIA SHAP POR VARIABLE ORIGINAL -------------------

importancia_original <- rbindlist(
  lapply(
    variables_mapeadas,
    function(variable) {
      
      valores <- shap_original[[variable]]
      
      data.table(
        predictor = variable,
        numero_features = sum(
          mapeo$predictor_original == variable
        ),
        SHAP_medio_absoluto = mean(abs(valores)),
        SHAP_medio = mean(valores),
        SHAP_desviacion = sd(valores)
      )
    }
  )
)

importancia_original[
  ,
  importancia_pct :=
    100 * SHAP_medio_absoluto /
    sum(SHAP_medio_absoluto)
]

setorder(
  importancia_original,
  -SHAP_medio_absoluto
)

cat("\n========== TOP 25 VARIABLES ORIGINALES ==========\n")

print(
  head(importancia_original, 25)
)

# 5. AUDITORIA DE DISPONIBILIDAD TEMPORAL ----------------------

archivo_auditoria <- 
  "outputs/17_3_auditoria_temporal.csv"

if (file.exists(archivo_auditoria)) {
  
  auditoria <- fread(archivo_auditoria)
  
  columnas_auditoria <- intersect(
    c(
      "predictor",
      "decision",
      "disponibilidad_temporal",
      "fuente_original_presente"
    ),
    names(auditoria)
  )
  
  auditoria <- unique(
    auditoria[, ..columnas_auditoria]
  )
  
  importancia_original <- merge(
    importancia_original,
    auditoria,
    by = "predictor",
    all.x = TRUE
  )
  
} else {
  
  importancia_original[
    ,
    `:=`(
      decision = NA_character_,
      disponibilidad_temporal = NA_character_
    )
  ]
  
}

# Clasificaciones que requieren revisión por su naturaleza

post_ingreso <- c(
  "DIAS_PERM_MODEL",
  "PROC_REA_PREF4_MODEL",
  "UTI_MES_TO_MODEL"
)

importancia_original[
  predictor %chin% post_ingreso,
  disponibilidad_temporal :=
    "POSTERIOR AL INGRESO: NO UTILIZAR EN PREDICCION AL INGRESO"
]

importancia_original[
  is.na(disponibilidad_temporal),
  disponibilidad_temporal :=
    "PENDIENTE DE VERIFICACION EN DICCIONARIO SIH-RD"
]

# 6. RESULTADOS PRINCIPALES ------------------------------------

cat("\n========== IMPORTANCIA Y DISPONIBILIDAD ==========\n")

print(
  head(
    importancia_original,
    25
  )
)

# 7. GRAFICA DE IMPORTANCIA AGRUPADA --------------------------

top25 <- head(
  importancia_original,
  25
)

g_original <- ggplot(
  top25,
  aes(
    x = reorder(predictor, SHAP_medio_absoluto),
    y = SHAP_medio_absoluto
  )
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "Importancia SHAP por variable original",
    subtitle = "Contribuciones agrupadas de variables codificadas",
    x = "Variable original",
    y = "SHAP medio absoluto"
  ) +
  theme_minimal(base_size = 11)

ggsave(
  "outputs/20_3_importancia_SHAP_original.png",
  g_original,
  width = 12,
  height = 9,
  dpi = 300
)

# 8. GUARDAR RESULTADOS ----------------------------------------

fwrite(
  importancia_original,
  "outputs/20_3_importancia_SHAP_original.csv",
  bom = TRUE
)

fwrite(
  shap_original,
  "outputs/20_3_SHAP_agrupado_individual.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 20.3 FINALIZADO\n")
cat("AGRUPACION Y AUDITORIA COMPLETADAS\n")
cat("============================================\n")






















# ============================================================
# TALLER 3 - SCRIPT 20.4
# AUDITORIA FINAL SHAP Y MODELOS DEFINITIVOS
# ============================================================

library(data.table)
library(ggplot2)

# 1. CARGAR IMPORTANCIA SHAP

imp <- fread(
  "outputs/20_3_importancia_SHAP_original.csv"
)

# CORREGIR ORDENAMIENTO

setorder(
  imp,
  -SHAP_medio_absoluto
)

# 2. INCORPORAR DICCIONARIO SIH-RD

dic <- fread(
  "data/metadata/diccionario_sih_rd.csv"
)

mapear_dic <- function(x) {
  
  candidatos <- dic$variable[
    startsWith(x, dic$variable)
  ]
  
  if (length(candidatos) == 0) {
    return(NA_character_)
  }
  
  candidatos[
    which.max(nchar(candidatos))
  ]
}

imp[
  ,
  variable_dic := vapply(
    sub("_MODEL$", "", predictor),
    mapear_dic,
    character(1)
  )
]

pos <- match(
  imp$variable_dic,
  dic$variable
)

imp[
  ,
  `:=`(
    descripcion = dic$descripcion[pos],
    grupo = dic$grupo[pos],
    tipo = dic$tipo[pos]
  )
]

# 3. AUDITORIA TEMPORAL

imp[
  ,
  revision_temporal := 
    "PENDIENTE DE VERIFICACION"
]

imp[
  predictor == "DIAS_PERM_MODEL",
  revision_temporal :=
    "POSTERIOR AL INGRESO"
]

imp[
  predictor == "PROC_REA_PREF4_MODEL",
  revision_temporal :=
    "POSTERIOR AL INGRESO"
]

imp[
  predictor == "UTI_MES_TO_MODEL",
  revision_temporal :=
    "VERIFICAR MOMENTO DE DISPONIBILIDAD"
]

# 4. RECUPERAR DECISIONES ANTERIORES

imp[
  is.na(decision),
  decision := "SIN CLASIFICAR EN AUDITORIA 17.3"
]

# 5. MOSTRAR TOP 25 CORRECTAMENTE ORDENADO

setorder(
  imp,
  -SHAP_medio_absoluto
)

cat("\n========== TOP 25 SHAP ==========\n")

print(
  imp[
    1:min(25, .N),
    .(
      predictor,
      importancia_pct,
      SHAP_medio_absoluto,
      descripcion,
      revision_temporal
    )
  ]
)

# 6. GRAFICA CORREGIDA

top25 <- head(imp, 25)

g <- ggplot(
  top25,
  aes(
    x = reorder(predictor, SHAP_medio_absoluto),
    y = SHAP_medio_absoluto
  )
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "Importancia SHAP por variable original",
    subtitle = "Top 25 - SIH-RD N18",
    x = "Variable",
    y = "SHAP medio absoluto"
  ) +
  theme_minimal(base_size = 11)

ggsave(
  "outputs/20_4_top25_SHAP_CORREGIDO.png",
  g,
  width = 12,
  height = 9,
  dpi = 300
)

# 7. INSPECCIONAR MODELOS DEFINITIVOS

rutas <- c(
  "models/18_xgb_sensibilidad_ampliado.rds",
  "models/18_xgb_ingreso_hospital.rds",
  "models/18_xgb_ingreso.rds"
)

cat("\n========== MODELOS GUARDADOS ==========\n")

for (ruta in rutas) {
  
  if (file.exists(ruta)) {
    
    modelo <- readRDS(ruta)
    
    cat("\nARCHIVO:", ruta, "\n")
    
    cat(
      "CLASE:",
      paste(class(modelo), collapse = ", "),
      "\n"
    )
    
    if (inherits(modelo, "xgb.Booster")) {
      
      cat(
        "NUMERO DE VARIABLES:",
        length(modelo$feature_names),
        "\n"
      )
      
      print(head(modelo$feature_names, 10))
      
    } else if (is.list(modelo)) {
      
      cat("COMPONENTES:\n")
      print(names(modelo))
      
    }
    
  } else {
    
    cat("\nNO ENCONTRADO:", ruta, "\n")
    
  }
}

# 8. GUARDAR RESULTADOS

fwrite(
  imp,
  "outputs/20_4_auditoria_SHAP_definitiva.csv",
  bom = TRUE
)

fwrite(
  top25,
  "outputs/20_4_top25_SHAP.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 20.4 FINALIZADO\n")
cat("============================================\n")








# ============================================================
# SCRIPT 20.5 - DIAGNOSTICO DE MATRICES PARA SHAP
# ============================================================

library(data.table)

rutas <- c(
  "models/18_xgb_sensibilidad_ampliado.rds",
  "models/18_xgb_ingreso_hospital.rds",
  "models/18_xgb_ingreso.rds"
)

for (ruta in rutas) {
  
  cat("\n====================================\n")
  cat("MODELO:", ruta, "\n")
  cat("====================================\n")
  
  obj <- readRDS(ruta)
  
  cat("\nClase del booster:\n")
  print(class(obj$modelo))
  
  cat("\nObjetivo:\n")
  print(obj$objetivo)
  
  cat("\nNumero de rondas:\n")
  print(obj$nrounds)
  
  cat("\nNumero de predictores originales:\n")
  print(length(obj$predictores))
  
  cat("\nNumero de columnas de matriz:\n")
  print(length(obj$columnas_matriz))
  
  cat("\nPrimeras columnas de matriz:\n")
  print(head(obj$columnas_matriz, 15))
  
  cat("\nVariables del booster:\n")
  print(head(obj$modelo$feature_names, 15))
  
  for (v in c("entrenamiento", "prueba")) {
    
    x <- obj[[v]]
    
    cat("\nCOMPONENTE:", v, "\n")
    cat("Clase:", paste(class(x), collapse = ", "), "\n")
    cat("Longitud:", length(x), "\n")
    
    if (is.data.frame(x) || is.matrix(x)) {
      
      cat("Dimensiones:\n")
      print(dim(x))
      
      if (is.data.frame(x)) {
        cat("Columnas:\n")
        print(head(names(x), 15))
      }
      
    } else if (is.numeric(x) || is.integer(x)) {
      
      print(head(x, 10))
      
    }
    
  }
  
}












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
