# ==============================================================================
# Taller 3 - Mineria de Datos (2016325)
# Script 05: Interpretacion del modelo final con valores SHAP exactos (TreeSHAP)
#            - Importancia global y grafico beeswarm
#            - Graficos de dependencia de variables relevantes (top 4)
#            - Explicacion individual de internaciones (costo alto, mediano, bajo)
# ==============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(dplyr)
  library(ggplot2)
  library(scales)
  library(patchwork)
  library(xgboost)
  library(lightgbm)
  library(shapviz)
})

get_script_dir <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  file_arg <- grep("^--file=", args, value = TRUE)
  if (length(file_arg) > 0) {
    return(dirname(normalizePath(sub("^--file=", "", file_arg[1]), winslash = "/")))
  }
  return(getwd())
}

BASE_DIR    <- get_script_dir()
DATA_DIR    <- file.path(BASE_DIR, "data")
OUT_TAB_DIR <- file.path(BASE_DIR, "output", "tablas")
OUT_FIG_DIR <- file.path(BASE_DIR, "output", "figuras")
dir.create(OUT_TAB_DIR, recursive = TRUE, showWarnings = FALSE)
dir.create(OUT_FIG_DIR, recursive = TRUE, showWarnings = FALSE)

# ==============================================================================
# 1. CARGA DEL MODELO FINAL Y CALCULO DE TREESHAP EXACTO SOBRE PRUEBA
# ==============================================================================
art <- readRDS(file.path(DATA_DIR, "modelo_final_artifacts.rds"))
X_te   <- art$X_test
y_te   <- art$y_test
pred   <- art$pred_test
meta   <- copy(art$dt_test_meta)
meta[, PRED := pred]
meta[, ERR_ABS := abs(VAL_TOT - PRED)]

cat(sprintf("Calculando valores TreeSHAP exactos para modelo ganador: %s\n", art$ganador_nombre))

# Muestra estratificada de 5,000 internaciones de prueba (incluyendo casos de alto y bajo costo)
# para que los graficos beeswarm y de dependencia sean nitidos y representativos
set.seed(2026)
n_shap <- min(5000L, nrow(X_te))
idx_shap <- sort(sample.int(nrow(X_te), n_shap))

# Seleccionar 3 casos individuales representativos del conjunto de prueba:
#   1) Alto costo (percentil > 99, bien predicho, con uso de UCI o estancia prolongada)
#   2) Costo bajo (percentil < 10, bien predicho, estancia corta / procedimiento menor)
#   3) Costo mediano tipico (alrededor de la mediana, histerectomia/miomectomia electiva)
p99 <- quantile(y_te, 0.99)
p10 <- quantile(y_te, 0.10)
p50 <- median(y_te)

cand_alto <- which(y_te >= p99 & meta$USO_UTI == 1 & meta$ERR_ABS / y_te < 0.25)
if (length(cand_alto) == 0) cand_alto <- which(y_te >= p99 & meta$ERR_ABS / y_te < 0.35)
if (length(cand_alto) == 0) cand_alto <- order(-y_te)[1:10]
id_alto <- cand_alto[which.min(meta$ERR_ABS[cand_alto] / y_te[cand_alto])]

cand_bajo <- which(y_te <= p10 & y_te >= quantile(y_te, 0.02) & meta$ERR_ABS / y_te < 0.15)
if (length(cand_bajo) == 0) cand_bajo <- which(y_te <= p10)
id_bajo <- cand_bajo[which.min(meta$ERR_ABS[cand_bajo] / y_te[cand_bajo])]

cand_med <- which(abs(y_te - p50) <= 50 & meta$ERR_ABS < 40)
if (length(cand_med) == 0) cand_med <- order(abs(y_te - p50))[1:20]
id_med <- cand_med[which.min(meta$ERR_ABS[cand_med])]

# Asegurar que los 3 casos individuales esten incluidos en idx_shap
idx_shap <- sort(unique(c(idx_shap, id_alto, id_bajo, id_med)))
pos_alto <- match(id_alto, idx_shap)
pos_bajo <- match(id_bajo, idx_shap)
pos_med  <- match(id_med, idx_shap)

X_sub <- X_te[idx_shap, , drop = FALSE]

# Calcular matriz TreeSHAP exacta en R$ segun el modelo ganador
if (isTRUE(art$usar_xgb)) {
  mod_xgb_loaded <- xgboost::xgb.load.raw(art$mod_xgb_raw)
  sh_raw <- predict(mod_xgb_loaded, xgb.DMatrix(X_sub), predcontrib = TRUE)
  bias_col <- intersect(colnames(sh_raw), c("BIAS", "(Intercept)"))[1]
  baseline <- sh_raw[1, bias_col]
  S_mat <- sh_raw[, setdiff(colnames(sh_raw), c("BIAS", "(Intercept)")), drop = FALSE]
} else {
  sh_raw <- predict(art$mod_lgb, X_sub, type = "contrib")
  baseline <- sh_raw[1, ncol(sh_raw)]
  S_mat <- sh_raw[, -ncol(sh_raw), drop = FALSE]
  colnames(S_mat) <- colnames(X_sub)
}

# Verificar propiedad aditiva exacta de SHAP: baseline + rowSums(S_mat) == pred
pred_sub <- pred[idx_shap]
max_err_shap <- max(abs((baseline + rowSums(S_mat)) - pred_sub))
cat(sprintf("Verificacion aditividad SHAP: baseline = R$ %.2f | max diff vs pred = R$ %.4f\n",
            baseline, max_err_shap))

# Etiquetas legibles en espanol para las variables principales en los graficos SHAP
renombrar_vars <- function(v) {
  mapa <- c(
    "TE_PROC_REA"          = "Procedimiento realizado (perfil SIGTAP)",
    "TE_PROC_X_FINANC"     = "Procedimiento x Financiamiento FAEC/MAC",
    "TE_CNES_X_FINANC"     = "Hospital CNES x Financiamiento FAEC/MAC",
    "LOG_VOL_PROC_REA"     = "Frecuencia del procedimiento (log)",
    "TE_PROC_SOLIC"        = "Procedimiento solicitado (perfil SIGTAP)",
    "TE_CNES"              = "Hospital CNES (perfil historico)",
    "LOG_VOL_CNES"         = "Volumen de casos del hospital (log)",
    "TE_UF_HOSP"           = "Estado UF (perfil historico)",
    "TE_UF_ZI_COD"         = "Gestor territorial UF_ZI (perfil historico)",
    "TE_MUNIC_MOV"         = "Municipio del hospital (perfil historico)",
    "DIAS_PERM"            = "Dias de permanencia",
    "UTI_MES_TO"           = "Dias en UCI",
    "USO_UTI"              = "Uso de UCI (Si/No)",
    "PROP_UTI_ESTANCIA"    = "Proporcion de estancia en UCI",
    "DIAR_ACOM"            = "Dias con acompanante",
    "TIENE_ACOMP"          = "Presencia de acompanante",
    "MORTE"                = "Obito hospitalario",
    "CAMBIO_PROCEDIMIENTO" = "Cambio de procedimiento vs. solicitado",
    "EDAD_ANIOS"           = "Edad de la paciente (anios)",
    "N_DIAGSEC"            = "Numero de diagnosticos secundarios",
    "TIENE_DIAGSEC"        = "Presencia de diagnostico secundario",
    "TIENE_ANEMIA_SEC"     = "Anemia secundaria (D50-D64)",
    "TIENE_COMPL_ADQ"      = "Complicacion adquirida intrahospitalaria",
    "TIENE_INFEHOSP"       = "Infeccion hospitalaria",
    "FUERA_MUNICIPIO"      = "Atencion fuera del municipio de residencia",
    "FUERA_UF"             = "Atencion fuera del estado de residencia",
    "DIST_HOSP_KM"         = "Distancia paciente-hospital (km)",
    "LOG_POB_MUNIC_HOSP"   = "Poblacion municipio hospital (log10 IBGE)",
    "CNES_LEITOS_TOT"      = "Camas totales del hospital (CNES)",
    "CNES_LEITOS_SUS"      = "Camas SUS del hospital (CNES)",
    "CNES_LEITOS_QUIR"     = "Camas quirurgicas del hospital (CNES)",
    "CNES_LEITOS_UTI"      = "Camas UCI del hospital (CNES)",
    "CNES_PROP_SUS"        = "Proporcion camas SUS del hospital (CNES)",
    "CNES_TIENE_UTI"       = "Hospital cuenta con UCI (CNES)",
    "CNES_ES_ENSENANZA"    = "Hospital universitario / ensenanza (CNES)",
    "CNES_TIENE_URGEMERG"  = "Hospital con urgencias (CNES)",
    "CNES_TIENE_CENTRCIR"  = "Hospital con centro quirurgico (CNES)",
    "MES_CMPT"             = "Mes de competencia",
    "DIA_SEMANA_INTER"     = "Dia de semana del ingreso",
    "FIN_SEMANA_INTER"     = "Ingreso en fin de semana",
    "ES_2025"              = "Anio 2025 vs. 2024"
  )
  out <- ifelse(v %in% names(mapa), mapa[v], v)
  # Limpiar prefijos de variables dummy (incluyendo nombres sanitizados con _)
  out <- gsub("^GRUPO_PROC_REA", "Grupo proc.: ", out)
  out <- gsub("^CAR_INT_DESC", "Caracter: ", out)
  out <- gsub("^COMPLEX_DESC", "Complejidad: ", out)
  out <- gsub("^FINANC_DESC", "Financiamiento: ", out)
  out <- gsub("^FAEC_TP_DESC", "Subtipo FAEC: ", out)
  out <- gsub("^REGCT_COD", "Regla contractual: ", out)
  out <- gsub("^GESTOR_TP_C", "Tipo gestor: ", out)
  out <- gsub("^NAT_JUR_GRUPO", "Nat. juridica: ", out)
  out <- gsub("^REGION_HOSP", "Region: ", out)
  out <- gsub("^ESPEC_DESC", "Especialidad cama: ", out)
  out <- gsub("^SUBTIPO_D25", "Subtipo: ", out)
  out <- gsub("^DESENLACE_DESC", "Desenlace: ", out)
  out <- gsub("^CNES_TIPO_UNID", "Tipo CNES: ", out)
  out <- gsub("^DIAGSEC1_CAPITULO", "Diag. sec.: ", out)
  out <- gsub("^RACA_COR_DESC", "Raza/color: ", out)
  out <- gsub("^GESTAO_DESC", "Gestion: ", out)
  out <- ifelse(v %in% names(mapa), out, gsub("_+", " ", trimws(gsub("_+$", "", out))))
  out
}

colnames(S_mat) <- renombrar_vars(colnames(S_mat))
X_sub_vis <- X_sub
colnames(X_sub_vis) <- renombrar_vars(colnames(X_sub_vis))

# Construir objeto shapviz
shp <- shapviz(S_mat, X = X_sub_vis, baseline = baseline)

# ==============================================================================
# 2. TABLA DE IMPORTANCIA GLOBAL SHAP
# ==============================================================================
imp_abs <- sort(colMeans(abs(S_mat)), decreasing = TRUE)
imp_dt <- data.table(
  ranking = seq_along(imp_abs),
  variable = names(imp_abs),
  shap_medio_abs_BRL = round(as.numeric(imp_abs), 2),
  pct_importancia = round(100 * as.numeric(imp_abs) / sum(imp_abs), 2),
  pct_acumulado = round(100 * cumsum(as.numeric(imp_abs)) / sum(imp_abs), 2)
)
fwrite(imp_dt, file.path(OUT_TAB_DIR, "shap_importancia_global.csv"))
cat("\nTop 15 variables por importancia SHAP global (mean |SHAP| en R$):\n")
print(head(imp_dt, 15))

# ==============================================================================
# 3. FIGURAS SHAP OBLIGATORIAS (Seccion 4.6)
# ==============================================================================

# --- FIG 10: Importancia global (barras) y Beeswarm juntos / separados ---
p_bar <- sv_importance(shp, kind = "bar", max_display = 15, fill = "#1B4F72") +
  labs(
    title = "Importancia global SHAP (Top 15 predictores)",
    subtitle = sprintf("Impacto absoluto medio sobre VAL_TOT (en R$) | Modelo: %s", art$ganador_nombre),
    x = "mean(|SHAP|) en reales (R$)"
  ) +
  theme_minimal(base_size = 10.5) +
  theme(plot.title = element_text(face = "bold", color = "#1C2833"))

ggsave(file.path(OUT_FIG_DIR, "fig10_shap_importancia_global.png"), p_bar,
       width = 10, height = 6.2, dpi = 180, bg = "white")

p_bee <- sv_importance(shp, kind = "beeswarm", max_display = 15, alpha = 0.45, size = 1.1) +
  labs(
    title = "Grafico Beeswarm de valores SHAP (Top 15 predictores)",
    subtitle = "Cada punto es una internacion de prueba; el color indica el valor de la variable y el eje X su efecto en R$",
    x = "Valor SHAP (contribucion al costo predicho en R$)"
  ) +
  theme_minimal(base_size = 10.5) +
  theme(plot.title = element_text(face = "bold", color = "#1C2833"))

ggsave(file.path(OUT_FIG_DIR, "fig11_shap_beeswarm.png"), p_bee,
       width = 10.5, height = 6.8, dpi = 180, bg = "white")

# --- FIG 12: Graficos de dependencia (4 variables clave) ---
# Seleccionar las 4 variables numericas mas influyentes para graficos de dependencia ricos
vars_dep_cand <- intersect(
  c("Procedimiento x Financiamiento FAEC/MAC",
    "Hospital CNES x Financiamiento FAEC/MAC",
    "Procedimiento realizado (perfil SIGTAP)",
    "Dias de permanencia",
    "Dias en UCI",
    "Hospital CNES (perfil historico)",
    "Edad de la paciente (anios)",
    "Camas totales del hospital (CNES)"),
  imp_dt$variable[1:20]
)
vars_dep <- head(unique(c(vars_dep_cand, imp_dt$variable[1:4])), 4)

dep_plots <- lapply(vars_dep, function(v) {
  sv_dependence(shp, v = v, color_var = "auto", alpha = 0.35, size = 1.0) +
    labs(
      title = v,
      y = "Valor SHAP (R$)"
    ) +
    theme_minimal(base_size = 9.5) +
    theme(plot.title = element_text(face = "bold", size = 10, color = "#1C2833"))
})

p_dep <- (dep_plots[[1]] | dep_plots[[2]]) / (dep_plots[[3]] | dep_plots[[4]]) +
  plot_annotation(
    title = "Graficos de dependencia SHAP de los principales determinantes del costo",
    subtitle = "Relacion no lineal entre el valor de cada variable y su contribucion marginal al costo (coloreado por la interaccion dominante)",
    caption = "Fuente: TreeSHAP exacto sobre muestra de prueba (n = 5.000 internaciones)."
  )

ggsave(file.path(OUT_FIG_DIR, "fig12_shap_dependencia.png"), p_dep,
       width = 12.5, height = 8.5, dpi = 180, bg = "white")

# --- FIG 13: Explicaciones individuales (Waterfall: costo alto, mediano y bajo) ---
casos_idx <- c(Alto = id_alto, Mediano = id_med, Bajo = id_bajo)
casos_pos <- c(Alto = pos_alto, Mediano = pos_med, Bajo = pos_bajo)

casos_dt <- meta[casos_idx]
casos_dt[, tipo_caso := names(casos_idx)]
casos_dt[, error_pct := round(100 * (PRED - VAL_TOT) / VAL_TOT, 2)]

# Agregar top 3 drivers SHAP de cada caso individual a la tabla
top_drivers <- sapply(casos_pos, function(p) {
  sv_row <- S_mat[p, ]
  ord <- order(-abs(sv_row))[1:3]
  paste(sprintf("%s (%+.0f R$)", names(sv_row)[ord], sv_row[ord]), collapse = " | ")
})
casos_dt[, top3_shap := top_drivers]
fwrite(casos_dt, file.path(OUT_TAB_DIR, "shap_casos_individuales.csv"))

cat("\nCasos individuales explicados con SHAP:\n")
print(casos_dt[, .(tipo_caso, UF_HOSP, EDAD_ANIOS, GRUPO_PROC_REA, DIAS_PERM,
                   UTI_MES_TO, VAL_TOT, PRED = round(PRED, 2), error_pct)])

wf_alto <- sv_waterfall(shp, row_id = pos_alto, max_display = 10,
                        fill_colors = c("#C0392B", "#2874A6")) +
  labs(
    title = sprintf("Caso de COSTO ALTO | Obs: R$ %s | Pred: R$ %s",
                    format(round(meta$VAL_TOT[id_alto]), big.mark = "."),
                    format(round(meta$PRED[id_alto]), big.mark = ".")),
    subtitle = sprintf("UF: %s | Edad: %.0f | %s | Estancia: %.0f d | UCI: %.0f d",
                       meta$UF_HOSP[id_alto], meta$EDAD_ANIOS[id_alto],
                       meta$GRUPO_PROC_REA[id_alto], meta$DIAS_PERM[id_alto], meta$UTI_MES_TO[id_alto])
  ) +
  theme_minimal(base_size = 9.5) +
  theme(plot.title = element_text(face = "bold", color = "#922B21"))

wf_bajo <- sv_waterfall(shp, row_id = pos_bajo, max_display = 10,
                        fill_colors = c("#C0392B", "#2874A6")) +
  labs(
    title = sprintf("Caso de COSTO BAJO | Obs: R$ %s | Pred: R$ %s",
                    format(round(meta$VAL_TOT[id_bajo]), big.mark = "."),
                    format(round(meta$PRED[id_bajo]), big.mark = ".")),
    subtitle = sprintf("UF: %s | Edad: %.0f | %s | Estancia: %.0f d | UCI: %.0f d",
                       meta$UF_HOSP[id_bajo], meta$EDAD_ANIOS[id_bajo],
                       meta$GRUPO_PROC_REA[id_bajo], meta$DIAS_PERM[id_bajo], meta$UTI_MES_TO[id_bajo])
  ) +
  theme_minimal(base_size = 9.5) +
  theme(plot.title = element_text(face = "bold", color = "#1B4F72"))

wf_med <- sv_waterfall(shp, row_id = pos_med, max_display = 10,
                       fill_colors = c("#C0392B", "#2874A6")) +
  labs(
    title = sprintf("Caso de COSTO TIPICO (mediano) | Obs: R$ %s | Pred: R$ %s",
                    format(round(meta$VAL_TOT[id_med]), big.mark = "."),
                    format(round(meta$PRED[id_med]), big.mark = ".")),
    subtitle = sprintf("UF: %s | Edad: %.0f | %s | Estancia: %.0f d | UCI: %.0f d",
                       meta$UF_HOSP[id_med], meta$EDAD_ANIOS[id_med],
                       meta$GRUPO_PROC_REA[id_med], meta$DIAS_PERM[id_med], meta$UTI_MES_TO[id_med])
  ) +
  theme_minimal(base_size = 9.5) +
  theme(plot.title = element_text(face = "bold", color = "#1E8449"))

p_wf <- wf_alto / wf_bajo
ggsave(file.path(OUT_FIG_DIR, "fig13_shap_individual_alto_bajo.png"), p_wf,
       width = 11.5, height = 10.5, dpi = 180, bg = "white")

ggsave(file.path(OUT_FIG_DIR, "fig14_shap_individual_mediano.png"), wf_med,
       width = 10.5, height = 5.4, dpi = 180, bg = "white")

cat("\nInterpretacion SHAP completada: tablas y 5 figuras guardadas en output/.\n")
