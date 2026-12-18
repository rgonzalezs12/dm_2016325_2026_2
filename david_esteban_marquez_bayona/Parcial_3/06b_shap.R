# =============================================================================
# 06b_shap.R — Interpretación del Random Forest (modelo final) con Kernel SHAP
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
#
# El bosque cuantílico predice la MEDIANA de las internaciones parecidas, que no
# se descompone árbol por árbol; por eso no se puede usar TreeSHAP exacto y se usa
# Kernel SHAP (aproximación por muestreo, paquete kernelshap).
#
# Antes del cálculo completo se mide el tiempo con 5 internaciones y se estima la
# duración total. Si supera MAX_MINUTOS el script se detiene sin calcular.
#
# Entrada : data_limpia/rf_final.rds (generado por 05b_modelos.R)
# Salida  : resultados/shap_rf_*.png, resultados/shap_rf_importancia.csv,
#           data_limpia/shap_rf.rds
# =============================================================================

library(dplyr)
library(ranger)
library(kernelshap)   # install.packages("kernelshap")
library(shapviz)
library(ggplot2)

# ---- Parámetros que puedes ajustar ------------------------------------------
# Elige una opción. El tiempo crece casi en proporción a N_SHAP × N_FONDO
# (referencia: ~90 s por caso con N_FONDO = 50 en un portátil de 2 núcleos).
#
#   Opción  N_SHAP  N_FONDO  Tiempo aprox.  Uso
#   "A"       200      50       ~5 h        Mejor calidad (dejar corriendo de noche)
#   "B"       120      30       ~2 h 40     Buena para todos los gráficos
#   "C"        60      20       ~40 min     Rápida; pocos puntos en beeswarm y dependencia
#   "manual"   —        —         —         Usa los valores de N_SHAP / N_FONDO / MAX_MINUTOS de abajo
OPCION <- "B"

opciones <- list(
  A = list(N_SHAP = 200, N_FONDO = 50, MAX_MINUTOS = 400),
  B = list(N_SHAP = 120, N_FONDO = 30, MAX_MINUTOS = 250),
  C = list(N_SHAP =  60, N_FONDO = 20, MAX_MINUTOS =  60)
)

if (OPCION == "manual") {
  N_SHAP      <- 120   # internaciones de prueba a explicar
  N_FONDO     <- 30    # internaciones de referencia (fondo)
  MAX_MINUTOS <- 150   # si la estimación supera esto, el script se detiene
} else {
  stopifnot(OPCION %in% names(opciones))
  list2env(opciones[[OPCION]], envir = environment())
}
message(sprintf("Opción %s: N_SHAP = %d, N_FONDO = %d, MAX_MINUTOS = %d",
                OPCION, N_SHAP, N_FONDO, MAX_MINUTOS))
# -----------------------------------------------------------------------------

set.seed(2026)
dir.create("resultados", showWarnings = FALSE)

obj <- readRDS("data_limpia/rf_final.rds")
fit         <- obj$modelo
predictores <- obj$predictores
n_hilos     <- max(1, parallel::detectCores() - 1)

pred_mediana <- function(m, X)
  predict(m, data = X, type = "quantiles", quantiles = 0.5,
          num.threads = n_hilos)$predictions[, 1]

# -----------------------------------------------------------------------------
# 1. Casos a explicar: el más caro y el más barato de la prueba + una muestra
# -----------------------------------------------------------------------------
yt     <- obj$datos_test$VAL_TOT
i_alto <- which.max(yt)
i_bajo <- which.min(yt)
idx    <- unique(c(i_alto, i_bajo,
                   sample(setdiff(seq_along(yt), c(i_alto, i_bajo)), N_SHAP - 2)))

X_exp  <- obj$df_test[idx, predictores]
X_bg   <- obj$df_fondo[sample(nrow(obj$df_fondo), N_FONDO), predictores]
datos  <- obj$datos_test[idx, ]

# -----------------------------------------------------------------------------
# 2. Prueba de tiempo con 5 internaciones y estimación del total
# -----------------------------------------------------------------------------
t_piloto <- system.time(
  kernelshap(fit, X_exp[1:5, ], bg_X = X_bg, pred_fun = pred_mediana, verbose = FALSE)
)["elapsed"]
min_estimados <- t_piloto / 5 * N_SHAP / 60
message(sprintf("Piloto: %.1f s para 5 casos. Estimado para %d casos: %.0f minutos.",
                t_piloto, N_SHAP, min_estimados))

if (min_estimados > MAX_MINUTOS)
  stop(sprintf(paste0("La estimación (%.0f min) supera MAX_MINUTOS = %d. ",
                      "Baja N_SHAP o N_FONDO, o sube MAX_MINUTOS."),
               min_estimados, MAX_MINUTOS))

# -----------------------------------------------------------------------------
# 3. Kernel SHAP completo
# -----------------------------------------------------------------------------
t_total <- system.time(
  ks <- kernelshap(fit, X_exp, bg_X = X_bg, pred_fun = pred_mediana, verbose = TRUE)
)["elapsed"]
message(sprintf("Kernel SHAP: %.1f minutos.", t_total / 60))
saveRDS(ks, "data_limpia/shap_rf.rds")

# Verificación de aditividad: base + suma de SHAP = predicción del modelo
pred <- pred_mediana(fit, X_exp)
err_aditividad <- max(abs(ks$baseline + rowSums(ks$S) - pred))
err_aditividad

# -----------------------------------------------------------------------------
# 4. Objeto shapviz con nombres legibles y valores originales para colorear
# -----------------------------------------------------------------------------
Xorig <- datos |>
  select(all_of(predictores)) |>
  mutate(across(where(is.character), factor),
         across(where(is.logical), factor))

sv <- shapviz(ks$S, X = Xorig, baseline = ks$baseline)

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
  COMPLEX = "Complejidad", diag_sub = "Subcódigo K80",
  n_diag_sec = "N.º diagnósticos secundarios",
  cap_diag_sec1 = "Capítulo diag. secundario", cnes_te = "Efecto del hospital"
)
colnames(sv$S) <- etiquetas[colnames(sv$S)]
colnames(sv$X) <- etiquetas[colnames(sv$X)]

guardar <- function(g, archivo, w = 8, h = 6)
  ggsave(file.path("resultados", archivo), g, width = w, height = h, dpi = 150)
fmt <- function(x) format(round(x), big.mark = ".", decimal.mark = ",")

# -----------------------------------------------------------------------------
# 5. Importancia global y beeswarm
# -----------------------------------------------------------------------------
imp <- sort(colMeans(abs(sv$S)), decreasing = TRUE)
round(imp, 1)
write.csv(data.frame(variable = names(imp), media_abs_shap_R = round(imp, 2)),
          "resultados/shap_rf_importancia.csv", row.names = FALSE)

guardar(sv_importance(sv, kind = "bar", max_display = 15) +
          labs(x = "Media |SHAP| (R$)"), "shap_rf_importancia.png")
guardar(sv_importance(sv, kind = "beeswarm", max_display = 15) +
          labs(x = "SHAP (R$)"), "shap_rf_beeswarm.png", h = 7)

# -----------------------------------------------------------------------------
# 6. Gráficos de dependencia
# -----------------------------------------------------------------------------
guardar(sv_dependence(sv, v = "Días de UCI", color_var = "Carácter") +
          labs(y = "SHAP (R$)"), "shap_rf_dep_dias_uci.png")
guardar(sv_dependence(sv, v = "Días de estancia", color_var = "Carácter") +
          labs(y = "SHAP (R$)"), "shap_rf_dep_dias_estancia.png")
guardar(sv_dependence(sv, v = "Efecto del hospital", color_var = "Región") +
          labs(y = "SHAP (R$)"), "shap_rf_dep_hospital.png")
guardar(sv_dependence(sv, v = "Procedimiento realizado") +
          labs(y = "SHAP (R$)") +
          theme(axis.text.x = element_text(angle = 90, hjust = 1)),
        "shap_rf_dep_procedimiento.png", w = 10)

# -----------------------------------------------------------------------------
# 7. Explicaciones individuales: costo más alto y más bajo de la prueba
#    (son las filas 1 y 2 de X_exp)
# -----------------------------------------------------------------------------
datos[1:2, ] |>
  mutate(pred = pred[1:2]) |>
  select(VAL_TOT, pred, PROC_REA, caracter, DIAS_PERM, UTI_MES_TO, edad_anios, uf_hosp)

guardar(sv_waterfall(sv, row_id = 1, max_display = 10) +
          labs(title = sprintf("Costo alto: observado R$ %s, predicho R$ %s",
                               fmt(datos$VAL_TOT[1]), fmt(pred[1]))),
        "shap_rf_individual_alto.png")
guardar(sv_waterfall(sv, row_id = 2, max_display = 10) +
          labs(title = sprintf("Costo bajo: observado R$ %s, predicho R$ %s",
                               fmt(datos$VAL_TOT[2]), fmt(pred[2]))),
        "shap_rf_individual_bajo.png")

# -----------------------------------------------------------------------------
# 8. Resúmenes para el informe (los lee Parcial_3.qmd)
#    Si el script ya terminó en la sesión, basta con correr solo esta sección.
# -----------------------------------------------------------------------------
aportes <- vapply(1:2, function(i) {
  s <- sv$S[i, ]
  o <- order(-abs(s))[1:4]
  paste(sprintf("%s: %s R$ %s", names(s)[o], ifelse(s[o] >= 0, "+", "−"), fmt(abs(s[o]))),
        collapse = "; ")
}, character(1))

casos <- datos[1:2, ] |>
  transmute(caso = c("Costo alto", "Costo bajo"), VAL_TOT, pred = pred[1:2],
            PROC_REA, caracter, DIAS_PERM, UTI_MES_TO, edad_anios, uf_hosp,
            principales_aportes = aportes)
write.csv(casos, "resultados/shap_rf_casos.csv", row.names = FALSE)

write.csv(data.frame(opcion = OPCION, n_explicados = nrow(X_exp), n_fondo = nrow(X_bg),
                     base = ks$baseline, minutos = round(t_total / 60, 1),
                     max_error_aditividad = err_aditividad),
          "resultados/shap_rf_resumen.csv", row.names = FALSE)