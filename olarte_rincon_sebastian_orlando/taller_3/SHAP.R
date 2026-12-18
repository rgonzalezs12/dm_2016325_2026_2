
# ============================================================
# TALLER 3 - SCRIPT 11
# SHAP Y AUDITORIA DE PREDICTORES
# SIH-RD | N18 | BRASIL 2024-2025
# ============================================================

library(data.table)
library(Matrix)
library(xgboost)
library(ggplot2)

set.seed(20261205)

# ============================================================
# 1. CONFIGURACION
# ============================================================

dir.create("outputs", showWarnings = FALSE)
dir.create("data/metadata", recursive = TRUE,
           showWarnings = FALSE)

ruta_modelo <- "data/processed/modelo_candidato_n18.rds"

if (!file.exists(ruta_modelo)) {
  stop("No se encuentra el modelo candidato del Script 10.")
}

resultado <- readRDS(ruta_modelo)

if (resultado$algoritmo != "XGBOOST") {
  stop("El modelo guardado no corresponde a XGBoost.")
}

cat("\nMODELO:", resultado$nombre_modelo, "\n")

# ============================================================
# 2. PREPARAR MUESTRA PARA SHAP
# ============================================================

Xtest <- resultado$test_x

n_muestra <- min(3000L, nrow(Xtest))

indices <- sample.int(
  nrow(Xtest),
  n_muestra
)

X_muestra <- Xtest[
  indices,
  ,
  drop = FALSE
]

cat("Registros utilizados para SHAP:", n_muestra, "\n")

# ============================================================
# 3. CALCULAR VALORES SHAP
# ============================================================

dtest <- xgboost::xgb.DMatrix(
  data = X_muestra
)

shap_raw <- predict(
  resultado$modelo,
  dtest,
  predcontrib = TRUE
)

shap_raw <- as.matrix(shap_raw)

if (ncol(shap_raw) != ncol(X_muestra) + 1L) {
  stop("La dimension de los valores SHAP no coincide.")
}

if (is.null(colnames(shap_raw))) {
  colnames(shap_raw) <- c(
    colnames(X_muestra),
    "BIAS"
  )
}

# Separar contribuciones y valor base

shap <- shap_raw[
  ,
  -ncol(shap_raw),
  drop = FALSE
]

# ============================================================
# 4. IMPORTANCIA GLOBAL SHAP
# ============================================================

importancia_shap <- data.table(
  variable = colnames(shap),
  importancia_media = colMeans(abs(shap)),
  contribucion_media = colMeans(shap)
)

setorder(
  importancia_shap,
  -importancia_media
)

cat("\n========== TOP 30 VARIABLES SHAP ==========\n")

print(
  importancia_shap[
    1:min(30L, .N)
  ]
)

fwrite(
  importancia_shap,
  "outputs/11_importancia_shap.csv",
  bom = TRUE
)

# ============================================================
# 5. GRAFICO DE IMPORTANCIA GLOBAL
# ============================================================

top20 <- importancia_shap[
  1:min(20L, .N)
]

grafico_importancia <- ggplot(
  top20,
  aes(
    x = reorder(variable, importancia_media),
    y = importancia_media
  )
) +
  geom_col() +
  coord_flip() +
  labs(
    title = "Importancia global de variables SHAP",
    subtitle = "Modelo XGBoost candidato",
    x = "Variables",
    y = "Media del valor absoluto SHAP"
  ) +
  theme_minimal()

ggsave(
  "outputs/11_shap_importancia_global.png",
  grafico_importancia,
  width = 11,
  height = 8,
  dpi = 300
)

# ============================================================
# 6. GRAFICO BEESWARM
# ============================================================

top15 <- importancia_shap[
  1:min(15L, .N),
  variable
]

X_top <- as.matrix(
  X_muestra[, top15, drop = FALSE]
)

S_top <- shap[
  ,
  top15,
  drop = FALSE
]

beeswarm <- rbindlist(
  lapply(
    seq_along(top15),
    function(j) {
      
      data.table(
        variable = top15[j],
        valor = as.numeric(X_top[, j]),
        shap = as.numeric(S_top[, j])
      )
      
    }
  )
)

beeswarm[
  ,
  variable := factor(
    variable,
    levels = rev(top15)
  )
]

grafico_beeswarm <- ggplot(
  beeswarm,
  aes(
    x = shap,
    y = variable,
    color = valor
  )
) +
  geom_point(
    position = position_jitter(
      height = 0.15,
      width = 0
    ),
    alpha = 0.4,
    size = 0.8
  ) +
  labs(
    title = "SHAP Beeswarm",
    x = "Contribucion SHAP",
    y = "Variable",
    color = "Valor codificado"
  ) +
  theme_minimal()

ggsave(
  "outputs/11_shap_beeswarm.png",
  grafico_beeswarm,
  width = 11,
  height = 8,
  dpi = 300
)


# ============================================================
# 7. GRAFICOS DE DEPENDENCIA SHAP CORREGIDOS
# ============================================================

for (j in seq_len(min(2L, nrow(importancia_shap)))) {
  
  variable <- importancia_shap$variable[j]
  
  datos_plot <- data.table(
    valor = as.numeric(X_muestra[, variable]),
    shap = as.numeric(shap[, variable])
  )
  
  datos_plot <- datos_plot[
    is.finite(valor) & is.finite(shap)
  ]
  
  if (uniqueN(datos_plot$valor) <= 12) {
    
    resumen <- datos_plot[
      ,
      .(
        shap_medio = mean(shap),
        registros = .N
      ),
      by = valor
    ][order(valor)]
    
    grafico <- ggplot(
      resumen,
      aes(
        x = factor(valor),
        y = shap_medio
      )
    ) +
      geom_col() +
      geom_hline(
        yintercept = 0,
        linetype = "dashed"
      ) +
      labs(
        title = paste("Dependencia SHAP:", variable),
        x = "Valor de la variable",
        y = "SHAP medio"
      ) +
      theme_minimal()
    
  } else {
    
    cortes <- unique(
      as.numeric(
        quantile(
          datos_plot$valor,
          probs = seq(0, 1, length.out = 11),
          na.rm = TRUE
        )
      )
    )
    
    datos_plot[
      ,
      grupo := cut(
        valor,
        breaks = cortes,
        include.lowest = TRUE
      )
    ]
    
    resumen <- datos_plot[
      ,
      .(
        valor_medio = mean(valor),
        shap_medio = mean(shap),
        registros = .N
      ),
      by = grupo
    ][order(valor_medio)]
    
    grafico <- ggplot(
      resumen,
      aes(
        x = valor_medio,
        y = shap_medio
      )
    ) +
      geom_point(aes(size = registros)) +
      geom_line() +
      geom_hline(
        yintercept = 0,
        linetype = "dashed"
      ) +
      labs(
        title = paste("Dependencia SHAP:", variable),
        x = "Valor medio por intervalo",
        y = "SHAP medio"
      ) +
      theme_minimal()
    
  }
  
  ggsave(
    paste0(
      "outputs/11_shap_dependencia_",
      j,
      ".png"
    ),
    grafico,
    width = 9,
    height = 6,
    dpi = 300
  )
}

# ============================================================
# 8. AUDITORIA DE DISPONIBILIDAD AL INGRESO
# ============================================================

predictores <- resultado$predictores

# Variables posteriores al ingreso

variables_posteriores <- c(
  "MORTE_DESC_MODEL",
  "DIAS_PERM_MODEL",
  "QT_DIARIAS_MODEL",
  "DIAR_ACOM_MODEL",
  "MARCA_UTI_COD_MODEL",
  "MARCA_UCI_COD_MODEL",
  "UTI_MES_TO_MODEL",
  "UTI_INT_TO_MODEL",
  "FLAG_DIAG_SECUNDARIO_MODEL",
  "N_DIAG_SECUNDARIOS_MODEL",
  "CAPITULO_DIAG_SEC_PRIMERO_MODEL",
  "N_CAPITULOS_SECUNDARIOS_MODEL",
  "PROC_REA_PREF4_MODEL",
  "COBRANCA_COD_MODEL",
  "IDENT_DESC_MODEL",
  paste0("TPDISEC", 1:9, "_COD_MODEL"),
  paste0(
    "N_SEC_CAP_",
    c(
      "I", "II", "III", "IV", "V", "VI",
      "VII", "VIII", "IX", "X", "XI",
      "XII", "XIII", "XIV", "XV", "XVI",
      "XVII", "XVIII", "XIX", "XX",
      "XXI", "XXII"
    )
  )
)

# Variables que requieren confirmar su disponibilidad

variables_condicionales <- c(
  "SUBTIPO_N18_MODEL",
  "PROC_SOLIC_PREF4_MODEL"
)

# Variables administrativas que deben contrastarse
# con el momento en que se conocen.

variables_revision <- c(
  "HOMONIMO_COD_MODEL",
  "VINCPREV_COD_MODEL",
  "CBOR_COD_MODEL",
  "CNAER_COD_MODEL",
  "COMPLEX_COD_MODEL",
  "FINANC_COD_MODEL",
  "FAEC_TP_COD_MODEL",
  "GESTOR_COD_COD_MODEL"
)

# Variables disponibles desde el ingreso o contexto previo

variables_ingreso <- c(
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

auditoria <- data.table(
  variable = predictores
)

auditoria[
  ,
  decision := "REVISAR DEFINICION Y DISPONIBILIDAD"
]

auditoria[
  variable %chin% variables_posteriores,
  decision := "EXCLUIR: INFORMACION POSTERIOR AL INGRESO"
]

auditoria[
  variable %chin% variables_condicionales,
  decision := "CONDICIONAL: VERIFICAR DISPONIBILIDAD"
]

auditoria[
  variable %chin% variables_revision,
  decision := "REVISAR: VARIABLE ADMINISTRATIVA"
]

auditoria[
  variable %chin% variables_ingreso,
  decision := "CANDIDATA: DISPONIBLE AL INGRESO"
]

auditoria[
  variable == "FLAG_EDAD_EXTREMA_MODEL",
  decision := "EXCLUIR: INDICADOR DE CALIDAD"
]

auditoria[
  variable == "GRUPO_EDAD_MODEL",
  decision := "REVISAR REDUNDANCIA CON EDAD"
]

auditoria[
  grepl("^VAL_|^US_TOT", variable),
  decision := "EXCLUIR: POSIBLE PROXY MONETARIA"
]

setorder(auditoria, decision, variable)

cat("\n========== AUDITORIA DE PREDICTORES ==========\n")

print(auditoria)

fwrite(
  auditoria,
  "outputs/11_auditoria_predictoras.csv",
  bom = TRUE
)

# ============================================================
# 9. COMPROBAR PROXIES MONETARIAS DIRECTAS
# ============================================================

proxies_directas <- predictores[
  grepl("^VAL_|^US_TOT", predictores)
]

cat("\nPROXIES MONETARIAS EN EL MODELO:\n")

print(proxies_directas)

# ============================================================
# 10. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("SCRIPT 11 FINALIZADO\n")
cat("============================================\n")

cat("Modelo analizado:", resultado$nombre_modelo, "\n")

cat("Variables SHAP:", ncol(shap), "\n")

cat("Registros analizados:", n_muestra, "\n")

cat("Gráficos generados: 4\n")

cat("\nArchivos generados:\n")

cat("outputs/11_importancia_shap.csv\n")
cat("outputs/11_shap_importancia_global.png\n")
cat("outputs/11_shap_beeswarm.png\n")
cat("outputs/11_shap_dependencia_1.png\n")
cat("outputs/11_shap_dependencia_2.png\n")
cat("outputs/11_auditoria_predictoras.csv\n")

cat("\n============================================\n")
