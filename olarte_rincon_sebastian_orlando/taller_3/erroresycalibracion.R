
# ============================================================
# TALLER 3 - SCRIPT 19
# AUDITORIA DE DESEMPENO Y ERRORES
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# ============================================================
# 1. CARGAR RESULTADOS
# ============================================================

pred <- fread(
  "outputs/18_predicciones_test.csv"
)

base <- readRDS(
  "data/processed/base_modelado_n18_ampliado.rds"
)

setDT(base)

dir.create(
  "outputs",
  showWarnings = FALSE,
  recursive = TRUE
)

stopifnot(
  all(c(
    "REAL",
    "PREDICHO",
    "ESCENARIO",
    "MODELO",
    "GRUPO_SPLIT",
    "ESPEC"
  ) %in% names(pred))
)

# ============================================================
# 2. AUDITORIA DE AIH REPETIDAS
# ============================================================

cat("\n========== AUDITORIA DE AIH ==========\n")

print(
  pred[
    ,
    .(
      registros = .N,
      AIH_unicas = uniqueN(GRUPO_SPLIT),
      grupos_repetidos = sum(duplicated(GRUPO_SPLIT))
    ),
    by = .(ESCENARIO, MODELO)
  ]
)

base[
  ,
  ANIO_AUD := as.integer(
    as.character(ANIO_INTER_MODEL)
  )
]

test_base <- base[
  ANIO_AUD == 2025L
]

duplicadas <- test_base[
  ,
  .(registros = .N),
  by = GRUPO_SPLIT
][
  registros > 1
]

campos <- intersect(
  c(
    "ID_REGISTRO",
    "GRUPO_SPLIT",
    "N_AIH",
    "IDENT",
    "COBRANCA",
    "DT_INTER",
    "DT_SAIDA",
    "DIAS_PERM",
    "VAL_TOT",
    "ESPEC_COD_MODEL",
    "source"
  ),
  names(test_base)
)

detalle_duplicadas <- test_base[
  GRUPO_SPLIT %chin% duplicadas$GRUPO_SPLIT,
  ..campos
]

cat("\n========== DETALLE AIH REPETIDAS ==========\n")

print(detalle_duplicadas)

# ============================================================
# 3. CALCULAR ERRORES
# ============================================================

pred[
  ,
  ERROR := PREDICHO - REAL
]

pred[
  ,
  ERROR_ABS := abs(ERROR)
]

pred[
  ,
  ERROR_CUADRADO := ERROR^2
]

pred[
  ,
  ERROR_PCT := fifelse(
    REAL > 0,
    100 * ERROR_ABS / REAL,
    NA_real_
  )
]

# ============================================================
# 4. DESEMPENO POR ESPECIALIDAD
# ============================================================

cat("\n========== DESEMPENO POR ESPECIALIDAD ==========\n")

por_especialidad <- pred[
  ,
  .(
    
    registros = .N,
    
    costo_real = sum(REAL),
    
    costo_predicho = sum(PREDICHO),
    
    diferencia_total =
      sum(PREDICHO) - sum(REAL),
    
    WAPE = if (sum(REAL) > 0) {
      100 * sum(ERROR_ABS) / sum(REAL)
    } else {
      NA_real_
    },
    
    MAE = mean(ERROR_ABS),
    
    RMSE = sqrt(mean(ERROR_CUADRADO)),
    
    sesgo_pct = if (sum(REAL) > 0) {
      100 * sum(ERROR) / sum(REAL)
    } else {
      NA_real_
    }
    
  ),
  by = .(
    ESCENARIO,
    MODELO,
    ESPEC
  )
]

setorder(
  por_especialidad,
  ESCENARIO,
  -registros
)

print(por_especialidad)

# ============================================================
# 5. DESEMPENO SEGUN DECILES DEL COSTO REAL
# ============================================================

pred[
  ,
  DECIL_REAL := pmin(
    10L,
    ceiling(
      10 * frank(
        REAL,
        ties.method = "average"
      ) / .N
    )
  ),
  by = .(
    ESCENARIO,
    MODELO
  )
]

por_decil <- pred[
  ,
  .(
    
    registros = .N,
    
    costo_real_medio = mean(REAL),
    
    costo_predicho_medio = mean(PREDICHO),
    
    error_absoluto_medio = mean(ERROR_ABS),
    
    WAPE = if (sum(REAL) > 0) {
      100 * sum(ERROR_ABS) / sum(REAL)
    } else {
      NA_real_
    },
    
    sesgo_pct = if (sum(REAL) > 0) {
      100 * sum(ERROR) / sum(REAL)
    } else {
      NA_real_
    }
    
  ),
  by = .(
    ESCENARIO,
    MODELO,
    DECIL_REAL
  )
]

setorder(
  por_decil,
  ESCENARIO,
  MODELO,
  DECIL_REAL
)

cat("\n========== ERROR POR DECIL ==========\n")

print(por_decil)

# ============================================================
# 6. ANALISIS ESPECIAL DE ESPECIALIDADES 01 Y 03
# ============================================================

principales <- pred[
  ESPEC %chin% c("01", "03")
]

principales[
  ,
  DECIL_REAL := pmin(
    10L,
    ceiling(
      10 * frank(
        REAL,
        ties.method = "average"
      ) / .N
    )
  ),
  by = .(
    ESCENARIO,
    MODELO,
    ESPEC
  )
]

detalle_principales <- principales[
  ,
  .(
    
    registros = .N,
    
    real_medio = mean(REAL),
    
    predicho_medio = mean(PREDICHO),
    
    WAPE = if (sum(REAL) > 0) {
      100 * sum(ERROR_ABS) / sum(REAL)
    } else {
      NA_real_
    },
    
    sesgo_pct = if (sum(REAL) > 0) {
      100 * sum(ERROR) / sum(REAL)
    } else {
      NA_real_
    }
    
  ),
  by = .(
    ESCENARIO,
    MODELO,
    ESPEC,
    DECIL_REAL
  )
]

cat("\n========== ESPECIALIDADES 01 Y 03 ==========\n")

print(detalle_principales)

# ============================================================
# 7. IDENTIFICAR LOS MAYORES ERRORES
# ============================================================

top_errores <- pred[
  ,
  head(
    .SD[order(-ERROR_ABS)],
    30
  ),
  by = .(
    ESCENARIO,
    MODELO
  ),
  .SDcols = c(
    "GRUPO_SPLIT",
    "ESPEC",
    "REAL",
    "PREDICHO",
    "ERROR",
    "ERROR_ABS",
    "ERROR_PCT"
  )
]

cat("\n========== 30 MAYORES ERRORES POR MODELO ==========\n")

print(top_errores)

# ============================================================
# 8. CALIBRACION GLOBAL
# ============================================================

calibracion <- pred[
  ,
  .(
    
    registros = .N,
    
    media_real = mean(REAL),
    
    media_predicha = mean(PREDICHO),
    
    mediana_real = median(REAL),
    
    mediana_predicha = median(PREDICHO),
    
    correlacion = if (
      sd(REAL) > 0 &&
      sd(PREDICHO) > 0
    ) {
      cor(REAL, PREDICHO)
    } else {
      NA_real_
    }
    
  ),
  by = .(
    ESCENARIO,
    MODELO
  )
]

cat("\n========== CALIBRACION ==========\n")

print(calibracion)

# ============================================================
# 9. GUARDAR RESULTADOS
# ============================================================

fwrite(
  detalle_duplicadas,
  "outputs/19_detalle_aih_repetidas.csv",
  bom = TRUE
)

fwrite(
  por_especialidad,
  "outputs/19_desempeno_especialidad.csv",
  bom = TRUE
)

fwrite(
  por_decil,
  "outputs/19_desempeno_deciles.csv",
  bom = TRUE
)

fwrite(
  detalle_principales,
  "outputs/19_especialidades_principales.csv",
  bom = TRUE
)

fwrite(
  top_errores,
  "outputs/19_mayores_errores.csv",
  bom = TRUE
)

fwrite(
  calibracion,
  "outputs/19_calibracion.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 19 FINALIZADO\n")
cat("============================================\n")

cat("Resultados guardados en outputs/19_*\n")






















# CORRECCION SCRIPT 19 - ESPECIALIDADES

principales <- copy(pred)[
  as.integer(as.character(ESPEC)) %in% c(1L, 3L)
]

principales[
  ,
  ESPEC := sprintf("%02d", as.integer(ESPEC))
]

principales[
  ,
  DECIL_REAL := pmin(
    10L,
    ceiling(
      10 * frank(REAL, ties.method = "average") / .N
    )
  ),
  by = .(ESCENARIO, MODELO, ESPEC)
]

detalle_principales <- principales[
  ,
  .(
    registros = .N,
    real_medio = mean(REAL),
    predicho_medio = mean(PREDICHO),
    WAPE = 100 * sum(abs(REAL - PREDICHO)) / sum(REAL),
    sesgo_pct = 100 * sum(PREDICHO - REAL) / sum(REAL)
  ),
  by = .(ESCENARIO, MODELO, ESPEC, DECIL_REAL)
]

print(detalle_principales)

fwrite(
  detalle_principales,
  "outputs/19_especialidades_principales.csv",
  bom = TRUE
)




























# ============================================================
# SCRIPT 19.2 - COMPARACION FINAL POR ESPECIALIDAD
# ============================================================

library(data.table)

# Normalizar especialidad
pred[, ESPEC := sprintf(
  "%02d",
  as.integer(as.character(ESPEC))
)]

# Comparar especialidades 01 y 03
resumen_final <- pred[
  ESPEC %chin% c("01", "03"),
  {
    ok <- is.finite(REAL) & is.finite(PREDICHO)
    
    r <- REAL[ok]
    p <- PREDICHO[ok]
    
    error <- p - r
    
    .(
      registros = length(r),
      costo_real = sum(r),
      costo_predicho = sum(p),
      WAPE = if (sum(r) > 0)
        100 * sum(abs(error)) / sum(r) else NA_real_,
      MAE = mean(abs(error)),
      RMSE = sqrt(mean(error^2)),
      sesgo_pct = if (sum(r) > 0)
        100 * sum(error) / sum(r) else NA_real_,
      correlacion = if (length(r) > 1 &&
                        sd(r) > 0 &&
                        sd(p) > 0)
        cor(r, p) else NA_real_
    )
  },
  by = .(ESCENARIO, MODELO, ESPEC)
]

setorder(resumen_final, ESPEC, WAPE)

cat("\n========== COMPARACION FINAL ==========\n")
print(resumen_final)

# Ranking por especialidad
mejor_modelo <- resumen_final[
  ,
  .SD[which.min(WAPE)],
  by = ESPEC
]

cat("\n========== MEJOR MODELO POR ESPECIALIDAD ==========\n")
print(mejor_modelo)

# Guardar
fwrite(
  resumen_final,
  "outputs/19_2_comparacion_final_especialidades.csv",
  bom = TRUE
)

fwrite(
  mejor_modelo,
  "outputs/19_2_mejor_modelo_especialidad.csv",
  bom = TRUE
)

cat("\nSCRIPT 19.2 FINALIZADO\n")





















# ============================================================
# TALLER 3 - SCRIPT 19.3
# VISUALIZACION Y COMPARACION FINAL DE MODELOS
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# 1. PREPARAR INFORMACION --------------------------------------

stopifnot(
  all(c(
    "ESCENARIO", "MODELO", "ESPEC",
    "REAL", "PREDICHO"
  ) %in% names(pred))
)

datos19 <- copy(pred)

datos19[, ESPEC := sprintf(
  "%02d",
  as.integer(as.character(ESPEC))
)]

datos19[, REAL := as.numeric(REAL)]
datos19[, PREDICHO := as.numeric(PREDICHO)]

datos19 <- datos19[
  ESPEC %chin% c("01", "03") &
    is.finite(REAL) &
    is.finite(PREDICHO)
]

dir.create(
  "outputs",
  showWarnings = FALSE,
  recursive = TRUE
)

# 2. RESUMEN DE DESEMPENO --------------------------------------

metricas <- datos19[
  ,
  {
    error <- PREDICHO - REAL
    
    .(
      registros = .N,
      costo_real = sum(REAL),
      costo_predicho = sum(PREDICHO),
      WAPE = 100 * sum(abs(error)) / sum(REAL),
      MAE = mean(abs(error)),
      RMSE = sqrt(mean(error^2)),
      sesgo_pct = 100 * sum(error) / sum(REAL)
    )
  },
  by = .(ESPEC, ESCENARIO, MODELO)
]

fwrite(
  metricas,
  "outputs/19_3_metricas_graficas.csv",
  bom = TRUE
)

# 3. GRAFICA WAPE ----------------------------------------------

g_wape <- ggplot(
  metricas,
  aes(
    x = interaction(ESCENARIO, MODELO),
    y = WAPE,
    fill = MODELO
  )
) +
  geom_col() +
  coord_flip() +
  facet_wrap(~ESPEC, scales = "free_y") +
  labs(
    title = "Comparacion del error predictivo por especialidad",
    subtitle = "WAPE (%) - SIH-RD N18",
    x = "Escenario y modelo",
    y = "WAPE (%)",
    fill = "Modelo"
  ) +
  theme_minimal(base_size = 11) +
  theme(
    legend.position = "bottom",
    plot.title = element_text(face = "bold")
  )

ggsave(
  "outputs/19_3_comparacion_WAPE.png",
  g_wape,
  width = 12,
  height = 8,
  dpi = 300
)

# 4. GRAFICA DE SESGO ------------------------------------------

g_sesgo <- ggplot(
  metricas,
  aes(
    x = interaction(ESCENARIO, MODELO),
    y = sesgo_pct,
    fill = MODELO
  )
) +
  geom_col() +
  geom_hline(
    yintercept = 0,
    linetype = "dashed"
  ) +
  coord_flip() +
  facet_wrap(~ESPEC, scales = "free_x") +
  labs(
    title = "Sesgo de las predicciones por especialidad",
    x = "Escenario y modelo",
    y = "Sesgo porcentual (%)",
    fill = "Modelo"
  ) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")

ggsave(
  "outputs/19_3_sesgo_modelos.png",
  g_sesgo,
  width = 12,
  height = 8,
  dpi = 300
)

# 5. COSTOS REALES VS PREDICHOS -------------------------------

totales <- melt(
  metricas,
  id.vars = c("ESPEC", "ESCENARIO", "MODELO"),
  measure.vars = c(
    "costo_real",
    "costo_predicho"
  ),
  variable.name = "tipo",
  value.name = "costo"
)

totales[, etiqueta := paste(
  ESCENARIO,
  MODELO,
  sep = " | "
)]

g_totales <- ggplot(
  totales,
  aes(
    x = etiqueta,
    y = costo,
    fill = tipo
  )
) +
  geom_col(position = "dodge") +
  coord_flip() +
  facet_wrap(~ESPEC, scales = "free_x") +
  labs(
    title = "Comparacion de costos reales y predichos",
    x = "Modelo",
    y = "Costo total",
    fill = "Tipo de costo"
  ) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")

ggsave(
  "outputs/19_3_costos_reales_predichos.png",
  g_totales,
  width = 13,
  height = 9,
  dpi = 300
)

# 6. REAL VS PREDICHO EN MODELOS REPRESENTATIVOS -----------

seleccion <- datos19[
  (
    ESPEC == "01" &
      MODELO == "XGBOOST_TWEEDIE" &
      ESCENARIO %chin% c(
        "SENSIBILIDAD_AMPLIADO",
        "INGRESO_HOSPITAL"
      )
  ) |
    (
      ESPEC == "03" &
        (
          (
            ESCENARIO == "SENSIBILIDAD_AMPLIADO" &
              MODELO == "XGBOOST_TWEEDIE"
          ) |
            (
              ESCENARIO == "BASELINE" &
                MODELO == "MEDIANA"
            )
        )
    )
]

seleccion[, modelo_grafico := paste(
  ESCENARIO,
  MODELO,
  sep = " | "
)]

g_dispersion <- ggplot(
  seleccion,
  aes(
    x = REAL,
    y = PREDICHO,
    color = modelo_grafico
  )
) +
  geom_point(
    alpha = 0.12,
    size = 0.6
  ) +
  geom_abline(
    slope = 1,
    intercept = 0,
    linetype = "dashed",
    linewidth = 0.8
  ) +
  facet_wrap(
    ~ESPEC,
    scales = "free"
  ) +
  labs(
    title = "Costos reales frente a costos predichos",
    subtitle = "La diagonal representa prediccion perfecta",
    x = "Costo real",
    y = "Costo predicho",
    color = "Modelo"
  ) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")

ggsave(
  "outputs/19_3_real_vs_predicho.png",
  g_dispersion,
  width = 12,
  height = 8,
  dpi = 300
)

# 7. MOSTRAR GRAFICAS ------------------------------------------

print(g_wape)
print(g_sesgo)
print(g_totales)
print(g_dispersion)

cat("\n============================================\n")
cat("SCRIPT 19.3 FINALIZADO\n")
cat("GRAFICAS Y TABLAS GUARDADAS\n")
cat("============================================\n")














# ============================================================
# TALLER 3 - SCRIPT 19.4
# INTERPRETABILIDAD Y AUDITORIA DE PREDICTORES
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(ggplot2)

# 1. CARGAR IMPORTANCIA ----------------------------------------

imp <- fread(
  "outputs/15_importancia_variables.csv"
)

stopifnot(
  all(c("Feature", "Gain") %in% names(imp))
)

# Agrupar niveles de variables categoricas
imp[, predictor := sub(
  "(_MODEL).*",
  "\\1",
  Feature
)]

importancia <- imp[
  ,
  .(
    Gain = sum(Gain, na.rm = TRUE),
    Cover = sum(Cover, na.rm = TRUE),
    Frequency = sum(Frequency, na.rm = TRUE),
    niveles = .N
  ),
  by = predictor
]

importancia[
  ,
  Gain_relativo_pct :=
    100 * Gain / sum(Gain, na.rm = TRUE)
]

# 2. INCORPORAR AUDITORIA TEMPORAL -----------------------------

ruta_auditoria <- "outputs/17_3_auditoria_temporal.csv"

if (file.exists(ruta_auditoria)) {
  
  auditoria <- fread(ruta_auditoria)
  
  campos <- intersect(
    c(
      "predictor",
      "decision",
      "disponibilidad_temporal",
      "fuente_original_presente"
    ),
    names(auditoria)
  )
  
  auditoria <- unique(
    auditoria[, ..campos],
    by = "predictor"
  )
  
  importancia <- merge(
    importancia,
    auditoria,
    by = "predictor",
    all.x = TRUE
  )
  
} else {
  
  importancia[, decision := NA_character_]
  importancia[, disponibilidad_temporal := NA_character_]
  importancia[, fuente_original_presente := NA_character_]
  
}

# 3. BUSCAR DICCIONARIO ----------------------------------------

rutas_dic <- c(
  "data/metadata/diccionario_sih_rd.csv",
  "diccionario_sih_rd.csv"
)

rutas_dic <- rutas_dic[file.exists(rutas_dic)]

importancia[
  ,
  variable_origen := sub(
    "_MODEL$",
    "",
    predictor
  )
]

importancia[
  ,
  variable_origen := sub(
    "_(COD|DESC)$",
    "",
    variable_origen
  )
]

# Variables derivadas de campos originales
importancia[
  variable_origen %chin% c(
    "IDADE_ANOS",
    "GRUPO_EDAD",
    "FLAG_EDAD_EXTREMA"
  ),
  variable_origen := "NASC"
]

importancia[
  variable_origen %chin% c(
    "DIA_MES_INTER",
    "MES_INTER",
    "DIA_SEMANA_INTER",
    "FLAG_FIN_SEMANA"
  ),
  variable_origen := "DT_INTER"
]

importancia[
  variable_origen == "SUBTIPO_N18",
  variable_origen := "DIAG_PRINC"
]

if (length(rutas_dic) > 0) {
  
  dic <- fread(
    rutas_dic[1],
    encoding = "UTF-8"
  )
  
  if (all(c("variable", "descripcion") %in% names(dic))) {
    
    dic <- unique(
      dic[
        ,
        .(
          variable_origen = variable,
          descripcion
        )
      ]
    )
    
    importancia <- merge(
      importancia,
      dic,
      by = "variable_origen",
      all.x = TRUE
    )
    
  } else {
    
    importancia[, descripcion := NA_character_]
    
  }
  
} else {
  
  importancia[, descripcion := NA_character_]
  
}

# 4. CLASIFICAR RESULTADOS -------------------------------------

importancia[
  is.na(decision),
  decision := "PENDIENTE DE CLASIFICACION"
]

importancia[
  is.na(disponibilidad_temporal),
  disponibilidad_temporal := "PENDIENTE DE REVISION"
]

setorder(
  importancia,
  -Gain_relativo_pct
)

cat("\n========== TOP 20 PREDICTORES ==========\n")

print(
  head(
    importancia[
      ,
      .(
        predictor,
        Gain_relativo_pct,
        decision,
        disponibilidad_temporal,
        descripcion
      )
    ],
    20
  )
)

# 5. RESUMEN DE IMPORTANCIA POR DECISION -----------------------

resumen_decisiones <- importancia[
  ,
  .(
    numero_predictores = .N,
    importancia_acumulada = sum(
      Gain_relativo_pct,
      na.rm = TRUE
    )
  ),
  by = decision
]

setorder(
  resumen_decisiones,
  -importancia_acumulada
)

cat("\n========== IMPORTANCIA POR DECISION ==========\n")

print(resumen_decisiones)

# 6. GRAFICA TOP 15 --------------------------------------------

top15 <- head(
  importancia,
  15
)

g_importancia <- ggplot(
  top15,
  aes(
    x = reorder(predictor, Gain_relativo_pct),
    y = Gain_relativo_pct
  )
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "Importancia de los predictores",
    subtitle = "Importancia relativa acumulada de XGBoost",
    x = "Predictor",
    y = "Importancia (%)"
  ) +
  theme_minimal(base_size = 11) +
  theme(
    plot.title = element_text(face = "bold")
  )

print(g_importancia)

ggsave(
  "outputs/19_4_importancia_predictoras.png",
  g_importancia,
  width = 11,
  height = 8,
  dpi = 300
)

# 7. GUARDAR RESULTADOS ----------------------------------------

fwrite(
  importancia,
  "outputs/19_4_importancia_auditada.csv",
  bom = TRUE
)

fwrite(
  resumen_decisiones,
  "outputs/19_4_importancia_por_decision.csv",
  bom = TRUE
)

fwrite(
  top15,
  "outputs/19_4_top15_predictoras.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 19.4 FINALIZADO\n")
cat("INTERPRETABILIDAD GENERADA\n")
cat("============================================\n")




















# ============================================================
# SCRIPT 19.5 - SELECCION Y DECISION FINAL DE MODELOS
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)

# 1. CARGAR RESULTADOS

metricas <- fread(
  "outputs/19_3_metricas_graficas.csv"
)

importancia <- fread(
  "outputs/19_4_importancia_por_decision.csv"
)

# 2. NORMALIZAR ESPECIALIDAD

metricas[, ESPEC := sprintf(
  "%02d",
  as.integer(as.character(ESPEC))
)]

metricas <- metricas[
  is.finite(WAPE) &
    is.finite(sesgo_pct)
]

# 3. MEJOR MODELO POR WAPE

mejor_wape <- metricas[
  ,
  .SD[which.min(WAPE)],
  by = ESPEC
]

mejor_wape[, criterio := "MENOR WAPE"]

# 4. MEJOR MODELO POR CALIBRACION AGREGADA

mejor_sesgo <- metricas[
  ,
  .SD[which.min(abs(sesgo_pct))],
  by = ESPEC
]

mejor_sesgo[, criterio := "MENOR SESGO ABSOLUTO"]

# 5. TABLA DE DECISION

decision_final <- rbindlist(
  list(mejor_wape, mejor_sesgo),
  use.names = TRUE,
  fill = TRUE
)

setcolorder(
  decision_final,
  c(
    "ESPEC",
    "criterio",
    "ESCENARIO",
    "MODELO",
    "registros",
    "WAPE",
    "MAE",
    "RMSE",
    "sesgo_pct",
    "costo_real",
    "costo_predicho"
  )
)

cat("\n========== DECISION FINAL ==========\n")

print(decision_final)

# 6. AUDITORIA DE IMPORTANCIA

cat("\n========== IMPORTANCIA POR DECISION ==========\n")

print(importancia)

# 7. CONCLUSIONES AUTOMATICAS

cat("\n========== CONCLUSIONES ==========\n")

for (e in unique(metricas$ESPEC)) {
  
  cat("\nESPECIALIDAD:", e, "\n")
  
  resultado <- decision_final[ESPEC == e]
  
  print(
    resultado[
      ,
      .(
        criterio,
        ESCENARIO,
        MODELO,
        WAPE,
        sesgo_pct
      )
    ]
  )
}

# 8. GUARDAR RESULTADOS

fwrite(
  decision_final,
  "outputs/19_5_decision_final_modelos.csv",
  bom = TRUE
)

cat("\nSCRIPT 19.5 FINALIZADO\n")





















# ============================================================
# SCRIPT 20.0 - DIAGNOSTICO PARA INTERPRETABILIDAD SHAP
# ============================================================

library(data.table)

# 1. VERIFICAR PAQUETES

paquetes <- c(
  "xgboost",
  "shapviz",
  "SHAPforxgboost",
  "ggplot2",
  "data.table"
)

print(data.table(
  paquete = paquetes,
  instalado = vapply(
    paquetes,
    requireNamespace,
    quietly = TRUE,
    FUN.VALUE = logical(1)
  )
))

# 2. LOCALIZAR MODELOS GUARDADOS

directorios <- c(
  "outputs",
  "models",
  "data/processed"
)

archivos_modelo <- unlist(
  lapply(directorios, function(d) {
    if (dir.exists(d)) {
      list.files(
        d,
        recursive = TRUE,
        full.names = TRUE,
        ignore.case = TRUE
      )
    } else {
      character(0)
    }
  })
)

archivos_modelo <- archivos_modelo[
  grepl(
    "(modelo|model|xgb|ranger|boost)",
    basename(archivos_modelo),
    ignore.case = TRUE
  )
]

cat("\n========== MODELOS LOCALIZADOS ==========\n")

print(archivos_modelo)

# 3. VERIFICAR PREDICCIONES

cat("\n========== ARCHIVOS DE PREDICCIONES ==========\n")

print(
  list.files(
    "outputs",
    pattern = "predic|metricas",
    full.names = TRUE,
    ignore.case = TRUE
  )
)

cat("\nDIAGNOSTICO SHAP COMPLETADO\n")

