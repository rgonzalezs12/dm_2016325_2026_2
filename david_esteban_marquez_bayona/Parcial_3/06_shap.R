# =============================================================================
# 06_shap.R — Interpretación del modelo final con valores SHAP (sección 4.6)
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data_limpia/modelo_final.rds (generado por 05_modelos.R)
# Salida  : resultados/shap_*.png, resultados/shap_importancia.csv
# =============================================================================

library(dplyr)
library(xgboost)
library(Matrix)
library(shapviz)     # install.packages("shapviz")
library(ggplot2)

set.seed(2026)
dir.create("resultados", showWarnings = FALSE)

obj <- readRDS("data_limpia/modelo_final.rds")
fit         <- obj$modelo
predictores <- obj$predictores

# -----------------------------------------------------------------------------
# 1. Muestra de prueba (10.000 internaciones) y SHAP exactos de XGBoost
# -----------------------------------------------------------------------------
idx  <- sample(nrow(obj$X_test), 10000)
Xs   <- obj$X_test[idx, ]
datos <- obj$datos_test[idx, ]

contrib <- predict(fit, Xs, predcontrib = TRUE)       # una columna por dummy + intercepto
# El intercepto se llama "BIAS" en xgboost < 3 y "(Intercept)" en xgboost >= 3
col_bias <- intersect(c("BIAS", "(Intercept)"), colnames(contrib))
if (length(col_bias) == 0) col_bias <- colnames(contrib)[ncol(contrib)]
bias    <- contrib[, col_bias]
contrib <- contrib[, colnames(contrib) != col_bias, drop = FALSE]

# -----------------------------------------------------------------------------
# 2. Agrupar columnas one-hot en su variable original
#    (cada dummy se asigna al predictor cuyo nombre es su prefijo más largo)
# -----------------------------------------------------------------------------
asignar <- function(col) {
  cand <- predictores[startsWith(col, predictores)]
  cand[which.max(nchar(cand))]
}
grupo <- vapply(colnames(contrib), asignar, character(1))

S <- sapply(predictores, function(p)
  rowSums(contrib[, grupo == p, drop = FALSE]))

# Valores originales de cada variable (para colorear y para dependencia)
Xorig <- datos |>
  select(all_of(predictores)) |>
  mutate(across(where(is.character), factor),
         across(where(is.logical), factor))

# Verificación: base + suma de SHAP = predicción del modelo
pred <- predict(fit, Xs)
max(abs(bias + rowSums(S) - pred))                   # debe ser ~0

sv <- shapviz(S, X = Xorig, baseline = unname(bias[1]))

# Nombres legibles para los gráficos
etiquetas <- c(
  edad_anios = "Edad", sexo = "Sexo", raza_color = "Raza/color",
  region = "Región", uf_hosp = "UF del hospital",
  fuera_municipio = "Fuera del municipio", fuera_uf = "Fuera de la UF",
  vol_hosp_k80 = "Volumen del hospital", NAT_JUR = "Naturaleza jurídica",
  GESTAO = "Gestión", REGCT = "Régimen contractual",
  anio_inter = "Año", mes_inter = "Mes", dia_semana = "Día de la semana",
  ESPEC = "Especialidad de la cama", caracter = "Carácter",
  DIAS_PERM = "Días de estancia", uso_uci = "Uso de UCI",
  UTI_MES_TO = "Días de UCI", MARCA_UTI = "Tipo de UCI",
  UTI_INT_TO = "Días unidad intermedia", muerte = "Muerte",
  COBRANCA = "Motivo de salida", PROC_SOLIC = "Procedimiento solicitado",
  PROC_REA = "Procedimiento realizado", proc_cambio = "Cambio de procedimiento",
  COMPLEX = "Complejidad", FINANC = "Financiación", FAEC_TP = "Subtipo FAEC",
  diag_sub = "Subcódigo K80", n_diag_sec = "N.º diagnósticos secundarios",
  cap_diag_sec1 = "Capítulo diag. secundario", cnes_te = "Efecto del hospital"
)
colnames(sv$S) <- etiquetas[colnames(sv$S)]
colnames(sv$X) <- etiquetas[colnames(sv$X)]

guardar <- function(g, archivo, w = 8, h = 6)
  ggsave(file.path("resultados", archivo), g, width = w, height = h, dpi = 150)

# -----------------------------------------------------------------------------
# 3. Importancia global y beeswarm
# -----------------------------------------------------------------------------
imp <- sort(colMeans(abs(sv$S)), decreasing = TRUE)
round(imp, 1)
write.csv(data.frame(variable = names(imp), media_abs_shap_R = round(imp, 2)),
          "resultados/shap_importancia.csv", row.names = FALSE)

guardar(sv_importance(sv, kind = "bar", max_display = 15) +
          labs(x = "Media |SHAP| (R$)"), "shap_importancia.png")

guardar(sv_importance(sv, kind = "beeswarm", max_display = 15) +
          labs(x = "SHAP (R$)"), "shap_beeswarm.png", h = 7)

# -----------------------------------------------------------------------------
# 4. Gráficos de dependencia
# -----------------------------------------------------------------------------
guardar(sv_dependence(sv, v = "Días de UCI", color_var = "Procedimiento realizado") +
          labs(y = "SHAP (R$)"), "shap_dep_dias_uci.png")

guardar(sv_dependence(sv, v = "Días de estancia", color_var = "Carácter") +
          labs(y = "SHAP (R$)"), "shap_dep_dias_estancia.png")

guardar(sv_dependence(sv, v = "Efecto del hospital", color_var = "Región") +
          labs(y = "SHAP (R$)"), "shap_dep_hospital.png")

guardar(sv_dependence(sv, v = "Procedimiento realizado") +
          labs(y = "SHAP (R$)") +
          theme(axis.text.x = element_text(angle = 90, hjust = 1)),
        "shap_dep_procedimiento.png", w = 10)

# -----------------------------------------------------------------------------
# 5. Explicaciones individuales: una internación de costo alto y una de costo bajo
# -----------------------------------------------------------------------------
i_alto <- which.max(datos$VAL_TOT)
i_bajo <- which.min(datos$VAL_TOT)

datos[c(i_alto, i_bajo), ] |>
  mutate(pred = pred[c(i_alto, i_bajo)]) |>
  select(VAL_TOT, pred, PROC_REA, caracter, DIAS_PERM, UTI_MES_TO, edad_anios, uf_hosp)

guardar(sv_waterfall(sv, row_id = i_alto, max_display = 10) +
          labs(title = sprintf("Costo alto: observado R$ %s, predicho R$ %s",
                               format(round(datos$VAL_TOT[i_alto]), big.mark = ".", decimal.mark = ","),
                               format(round(pred[i_alto]), big.mark = ".", decimal.mark = ","))),
        "shap_individual_alto.png")

guardar(sv_waterfall(sv, row_id = i_bajo, max_display = 10) +
          labs(title = sprintf("Costo bajo: observado R$ %s, predicho R$ %s",
                               format(round(datos$VAL_TOT[i_bajo]), big.mark = ".", decimal.mark = ","),
                               format(round(pred[i_bajo]), big.mark = ".", decimal.mark = ","))),
        "shap_individual_bajo.png")