# ==============================================================================
# Taller 3 - Minería de Datos (Universidad Nacional de Colombia)
# Script 06: Interpretación del modelo final con valores SHAP (TreeSHAP exacto)
# ==============================================================================

suppressPackageStartupMessages({
  library(data.table)
  library(lightgbm)
  library(xgboost)
  library(shapviz)
  library(ggplot2)
  library(scales)
  library(patchwork)
})

set.seed(2026)

DIR_DATA   <- "data"
DIR_FIG    <- "figuras"
DIR_RESULT <- "resultados"
dir.create(DIR_FIG, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_RESULT, recursive = TRUE, showWarnings = FALSE)

cat("=== [06_shap.R] Iniciando interpretación con valores SHAP (TreeSHAP) ===\n")
t0 <- Sys.time()

insumos <- readRDS(file.path(DIR_DATA, "insumos_shap.rds"))
cat(sprintf("Modelo final cargado: %s | Muestra SHAP: %s internaciones de Q4-2025\n",
            insumos$nombre_ganador, format(nrow(insumos$X_shap_mat), big.mark = ",")))

# Cargar el modelo ganador desde disco
if (isTRUE(insumos$ganador_es_lgb)) {
  mod_final <- lgb.load(file.path(DIR_DATA, "modelo_final_lgb.txt"))
  sv <- shapviz::shapviz(
    mod_final,
    X_pred = insumos$X_shap_mat,
    X = as.data.frame(insumos$X_shap_df)
  )
} else {
  mod_final <- xgb.load(file.path(DIR_DATA, "modelo_final_xgb.ubj"))
  sv <- shapviz::shapviz(
    mod_final,
    X_pred = insumos$X_shap_mat,
    X = as.data.frame(insumos$X_shap_df)
  )
}

# Diccionario de etiquetas legibles en español para gráficos y tablas SHAP
etiquetas_es <- c(
  tarifa_prev_cnes_fp    = "Tarifa histórica hospital (CNES×Financ×Proc)",
  tarifa_prev_cnes_f     = "Tarifa histórica hospital (CNES×Financ)",
  tarifa_prev_ufzi_fp    = "Tarifa histórica municipio gestor (UF_ZI)",
  tarifa_prev_uf_fp      = "Tarifa histórica estatal (UF×Financ×Proc)",
  tarifa_prev_proc       = "Tarifa histórica procedimiento (SIGTAP)",
  ratio_cnes_vs_proc     = "Razón tarifaria hospital / procedimiento",
  UTI_MES_TO             = "Días en UCI (UTI_MES_TO)",
  UTI_INT_TO             = "Días en unidad intermedia (UTI_INT_TO)",
  uso_uci_bin            = "Uso de UCI (sí/no)",
  uso_ucint_bin          = "Uso de unidad intermedia (sí/no)",
  DIAS_PERM              = "Días de permanencia (DIAS_PERM)",
  QT_DIARIAS             = "Diarias pagadas (QT_DIARIAS)",
  DIAR_ACOM              = "Diarias de acompañante (DIAR_ACOM)",
  diff_diarias_perm      = "Diferencia diarias pagadas vs. permanencia",
  dias_sin_uci           = "Días de estancia fuera de UCI",
  prop_dias_uci          = "Proporción de estancia en UCI",
  MORTE                  = "Desenlace: óbito (MORTE)",
  cambio_proc            = "Cambio de procedimiento (realizado ≠ solicitado)",
  k40_bilateral          = "Hernia bilateral (K40.0–K40.2)",
  k40_obstruccion        = "Hernia con obstrucción (K40.0/K40.3)",
  k40_gangrena           = "Hernia con gangrena (K40.1/K40.4)",
  k40_complicada         = "Hernia complicada (obstrucción/gangrena)",
  n_diag_sec             = "N.º de diagnósticos secundarios",
  tiene_diag_sec         = "Presencia de diagnóstico secundario",
  es_faec_pnrf           = "Financiamiento FAEC–PNRF (040080)",
  tiene_regct_especial   = "Régimen contractual especial (REGCT)",
  edad_anios             = "Edad del paciente (años)",
  es_extranjero          = "Paciente extranjero",
  fuera_municipio        = "Internación fuera del municipio de residencia",
  fuera_uf               = "Internación fuera del estado de residencia",
  log_pop_res            = "Log población municipio residencia (IBGE)",
  log_pop_mov            = "Log población municipio hospital (IBGE)",
  cnes_leitos_total      = "Camas totales del hospital (CNES)",
  cnes_leitos_sus        = "Camas SUS del hospital (CNES)",
  cnes_leitos_cirurgicos = "Camas quirúrgicas del hospital (CNES)",
  cnes_leitos_uci        = "Camas UCI del hospital (CNES)",
  cnes_pct_leitos_sus    = "% camas SUS del hospital (CNES)",
  cnes_tiene_uci         = "Hospital dispone de UCI (CNES)",
  cnes_ensino            = "Hospital de enseñanza / universitario (CNES)",
  cnes_urgemerg          = "Hospital con urgencias (CNES)",
  cnes_centrcir          = "Hospital con centro quirúrgico (CNES)",
  log_vol_hosp_tr        = "Log volumen histórico K40 del hospital",
  tasa_faec_hosp_tr      = "Tasa histórica FAEC del hospital",
  tasa_urg_hosp_tr       = "Tasa histórica de urgencias del hospital",
  tasa_uci_hosp_tr       = "Tasa histórica de UCI del hospital",
  mes_cmpt_num           = "Mes de competencia",
  dia_semana_num         = "Día de la semana de ingreso",
  es_fin_semana_inter    = "Ingreso en fin de semana",
  UF_ARCHIVO             = "Estado (UF)",
  region                 = "Macrorregión de Brasil",
  sexo_desc              = "Sexo del paciente",
  raca_cor_desc          = "Raza / color del paciente",
  DIAG_PRINC             = "Subcategoría diagnóstica (K40.x)",
  cap_diagsec1           = "Capítulo CID-10 diagnóstico secundario 1",
  car_int_desc           = "Carácter de la internación (electiva/urgencia)",
  espec_desc             = "Especialidad de la cama",
  complex_desc           = "Complejidad del procedimiento",
  financ_desc            = "Tipo de financiamiento (MAC vs. FAEC)",
  faec_tp_clean          = "Subtipo de financiamiento FAEC",
  gestao_desc            = "Tipo de gestión (municipal/estatal)",
  nat_jur_grupo          = "Naturaleza jurídica del hospital",
  regct_clean            = "Código de régimen contractual",
  cnes_tp_unid_desc      = "Tipo de establecimiento (CNES)",
  proc_rea_top           = "Código SIGTAP procedimiento realizado",
  proc_rea_grupo         = "Grupo de procedimiento realizado",
  proc_solic_grupo       = "Grupo de procedimiento solicitado",
  marca_uti_grupo        = "Tipo de UCI utilizada",
  cobranca_grupo         = "Motivo de egreso / cobranza"
)

# Guardar tabla de importancia global SHAP (en R$ promedio de |SHAP| y % relativo)
S_mat <- sv$S
imp_abs <- colMeans(abs(S_mat))
imp_dt <- data.table(
  variable = names(imp_abs),
  etiqueta = ifelse(names(imp_abs) %in% names(etiquetas_es), etiquetas_es[names(imp_abs)], names(imp_abs)),
  mean_abs_shap_rs = round(as.numeric(imp_abs), 2)
)[order(-mean_abs_shap_rs)]
imp_dt[, pct_importancia := round(100 * mean_abs_shap_rs / sum(mean_abs_shap_rs), 2)]
fwrite(imp_dt, file.path(DIR_RESULT, "shap_importancia_global.csv"))

cat("\nTop 15 variables por importancia global SHAP (|SHAP| medio en R$):\n")
print(head(imp_dt, 15))

# Crear copia de shapviz con nombres legibles en español para los gráficos
sv_es <- sv
nuevos_nombres <- ifelse(colnames(sv_es$S) %in% names(etiquetas_es),
                         etiquetas_es[colnames(sv_es$S)], colnames(sv_es$S))
colnames(sv_es$S) <- nuevos_nombres
colnames(sv_es$X) <- nuevos_nombres

tema_shap <- theme_minimal(base_size = 10.5) +
  theme(
    plot.title = element_text(face = "bold", size = 12, color = "#1B2631"),
    plot.subtitle = element_text(size = 9.2, color = "#4A5568"),
    plot.caption = element_text(size = 8, color = "#718096", hjust = 0),
    panel.grid.minor = element_blank()
  )

# ------------------------------------------------------------------------------
# FIG 9: Importancia global (barras) y Beeswarm (top 15)
# ------------------------------------------------------------------------------
p_bar <- sv_importance(sv_es, kind = "bar", max_display = 15L, fill = "#1D4ED8") +
  labs(
    title = "Importancia global SHAP (Top 15)",
    subtitle = "Impacto medio absoluto en el costo predicho",
    x = "Media de |valor SHAP| (R$)", y = NULL
  ) +
  tema_shap

p_bee <- sv_importance(sv_es, kind = "beeswarm", max_display = 15L, alpha = 0.35, size = 0.8) +
  labs(
    title = "Distribución de impactos (Beeswarm)",
    subtitle = "Dirección y magnitud del efecto sobre VAL_TOT (R$)",
    x = "Valor SHAP (impacto en R$ sobre la predicción)", y = NULL,
    color = "Valor de\nla variable"
  ) +
  tema_shap

fig9 <- (p_bar | p_bee) + plot_layout(widths = c(1, 1.25))
ggsave(file.path(DIR_FIG, "09_shap_importancia_y_beeswarm.png"), fig9, width = 14, height = 6.8, dpi = 300)

# ------------------------------------------------------------------------------
# FIG 10: Gráficos de dependencia SHAP (4 variables relevantes)
# ------------------------------------------------------------------------------
p_dep1 <- sv_dependence(sv_es, v = "Tarifa histórica hospital (CNES×Financ×Proc)",
                        color_var = "Tipo de financiamiento (MAC vs. FAEC)", alpha = 0.3, size = 0.9) +
  scale_x_continuous(limits = c(0, 4000), labels = label_number(prefix = "R$ ", big.mark = ",")) +
  scale_y_continuous(labels = label_number(prefix = "R$ ", big.mark = ",")) +
  labs(title = "A. Tarifa histórica hospitalaria × Financiamiento",
       y = "Valor SHAP (R$)") +
  tema_shap + theme(legend.position = "bottom")

p_dep2 <- sv_dependence(sv_es, v = "Días en UCI (UTI_MES_TO)",
                        color_var = "Tipo de UCI utilizada", alpha = 0.55, size = 1.2) +
  scale_x_continuous(limits = c(0, 35)) +
  scale_y_continuous(labels = label_number(prefix = "R$ ", big.mark = ",")) +
  labs(title = "B. Días en UCI × Tipo de UCI",
       y = "Valor SHAP (R$)") +
  tema_shap + theme(legend.position = "bottom")

p_dep3 <- sv_dependence(sv_es, v = "Días de permanencia (DIAS_PERM)",
                        color_var = "Uso de UCI (sí/no)", alpha = 0.35, size = 0.9) +
  scale_x_continuous(limits = c(0, 20)) +
  scale_y_continuous(labels = label_number(prefix = "R$ ", big.mark = ",")) +
  labs(title = "C. Días de permanencia × Uso de UCI",
       y = "Valor SHAP (R$)") +
  tema_shap + theme(legend.position = "bottom")

p_dep4 <- sv_dependence(sv_es, v = "Edad del paciente (años)",
                        color_var = "Uso de UCI (sí/no)", alpha = 0.3, size = 0.9) +
  scale_y_continuous(limits = c(-300, 600), labels = label_number(prefix = "R$ ", big.mark = ",")) +
  labs(title = "D. Edad del paciente × Uso de UCI",
       y = "Valor SHAP (R$)") +
  tema_shap + theme(legend.position = "bottom")

fig10 <- (p_dep1 | p_dep2) / (p_dep3 | p_dep4)
ggsave(file.path(DIR_FIG, "10_shap_dependencia.png"), fig10, width = 13.5, height = 9.5, dpi = 300)

# ------------------------------------------------------------------------------
# FIG 11: Explicación individual (Waterfall) — Caso de costo ALTO y caso de costo BAJO
# ------------------------------------------------------------------------------
pos_alto <- insumos$pos_caso_alto
pos_bajo <- insumos$pos_caso_bajo

m_alto <- insumos$meta_shap[pos_alto]
m_bajo <- insumos$meta_shap[pos_bajo]
y_obs_alto  <- insumos$y_shap_obs[pos_alto]
y_pred_alto <- insumos$y_shap_pred[pos_alto]
y_obs_bajo  <- insumos$y_shap_obs[pos_bajo]
y_pred_bajo <- insumos$y_shap_pred[pos_bajo]

p_wf_alto <- sv_waterfall(sv_es, row_id = pos_alto, max_display = 10L) +
  labs(
    title = sprintf("Caso de costo ALTO (Observado: R$ %s | Predicho: R$ %s)",
                    format(round(y_obs_alto, 2), big.mark = ","),
                    format(round(y_pred_alto, 2), big.mark = ",")),
    subtitle = sprintf("UF: %s | %s, %.1f años | %s | %s | Estancia: %d d | UCI: %d d (%s)",
                       m_alto$UF_ARCHIVO, m_alto$sexo_desc, m_alto$edad_anios,
                       m_alto$DIAG_PRINC, m_alto$proc_rea_grupo,
                       m_alto$DIAS_PERM, m_alto$UTI_MES_TO, m_alto$marca_uti_grupo)
  ) +
  tema_shap

p_wf_bajo <- sv_waterfall(sv_es, row_id = pos_bajo, max_display = 10L) +
  labs(
    title = sprintf("Caso de costo BAJO (Observado: R$ %s | Predicho: R$ %s)",
                    format(round(y_obs_bajo, 2), big.mark = ","),
                    format(round(y_pred_bajo, 2), big.mark = ",")),
    subtitle = sprintf("UF: %s | %s, %.1f años | %s | %s | Estancia: %d d | Sin UCI | %s",
                       m_bajo$UF_ARCHIVO, m_bajo$sexo_desc, m_bajo$edad_anios,
                       m_bajo$DIAG_PRINC, m_bajo$proc_rea_grupo,
                       m_bajo$DIAS_PERM, m_bajo$financ_desc)
  ) +
  tema_shap

fig11 <- p_wf_alto / p_wf_bajo
ggsave(file.path(DIR_FIG, "11_shap_waterfall_alto_y_bajo.png"), fig11, width = 12, height = 10.5, dpi = 300)

# Guardar detalle numérico de los dos casos individuales para el informe Quarto
extraer_top_shap <- function(row_idx, top_k = 8L) {
  s_vec <- sv_es$S[row_idx, ]
  x_vec <- as.character(sv_es$X[row_idx, ])
  dt_case <- data.table(
    variable = names(s_vec),
    valor = x_vec,
    shap_rs = round(as.numeric(s_vec), 2)
  )[order(-abs(shap_rs))]
  dt_case[1:top_k]
}

saveRDS(list(
  baseline_rs = round(as.numeric(sv$baseline), 2),
  n_muestra_shap = nrow(sv$S),
  caso_alto = list(
    meta = m_alto, y_obs = round(y_obs_alto, 2), y_pred = round(y_pred_alto, 2),
    top_shap = extraer_top_shap(pos_alto)
  ),
  caso_bajo = list(
    meta = m_bajo, y_obs = round(y_obs_bajo, 2), y_pred = round(y_pred_bajo, 2),
    top_shap = extraer_top_shap(pos_bajo)
  ),
  top15_global = head(imp_dt, 15)
), file.path(DIR_RESULT, "shap_resumen.rds"))

dur <- round(as.numeric(difftime(Sys.time(), t0, units = "secs")), 2)
cat(sprintf("=== [06_shap.R] Finalizado en %.2f s | 3 figuras SHAP y resumen guardados ===\n", dur))
