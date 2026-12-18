# ==============================================================================
# FASE 4: Auditoría Forense de Variables Proxy y Fuga de Información
# Autor: María Camila Herrera Cortés
# Objetivo: Probar con evidencia numérica (relación exacta, correlación, impacto
#           en modelo y peso en importancia) qué variables reconstruyen o
#           filtran el costo VAL_TOT, y definir el conjunto limpio de predictores.
# ==============================================================================

library(arrow)
library(dplyr)
library(tidyr)
library(stringr)
library(readr)
library(tibble)

if (!requireNamespace("ranger", quietly = TRUE)) install.packages("ranger")
library(ranger)

dir.create("outputs/proxies", recursive = TRUE, showWarnings = FALSE)

df <- read_parquet("data/processed/sih_j44_features.parquet")

# Función oficial WAPE del enunciado
calc_wape <- function(y_real, y_pred) {
  100 * sum(abs(y_real - y_pred), na.rm = TRUE) / sum(y_real, na.rm = TRUE)
}

# ------------------------------------------------------------------------------
# 1. Prueba de identidad contable exacta (Componentes VAL_* y US_TOT)
# ------------------------------------------------------------------------------
cat("=== 1. IDENTIDAD CONTABLE EXACTA DE COMPONENTES MONETARIOS ===\n")
df_contable <- df %>%
  mutate(
    suma_basica = coalesce(VAL_SH, 0) + coalesce(VAL_SP, 0),
    suma_ampliada = coalesce(VAL_SH, 0) + coalesce(VAL_SP, 0) +
      coalesce(VAL_UTI, 0) + coalesce(VAL_UCI, 0) +
      coalesce(VAL_SH_FED, 0) + coalesce(VAL_SP_FED, 0) +
      coalesce(VAL_SH_GES, 0) + coalesce(VAL_SP_GES, 0),
    diff_basica = abs(VAL_TOT - suma_basica),
    diff_ampliada = abs(VAL_TOT - suma_ampliada),
    ratio_usd = VAL_TOT / ifelse(US_TOT > 0, US_TOT, NA_real_)
  )

res_contable <- tibble(
  metrica = c(
    "% filas donde VAL_SH + VAL_SP == VAL_TOT (tolerancia < 0.05 R$)",
    "% filas donde suma ampliada VAL_* == VAL_TOT (tolerancia < 0.05 R$)",
    "Mediana tipo de cambio implícito (VAL_TOT / US_TOT)",
    "Desv. estándar tipo de cambio implícito (VAL_TOT / US_TOT)"
  ),
  valor = c(
    round(100 * mean(df_contable$diff_basica < 0.05), 3),
    round(100 * mean(df_contable$diff_ampliada < 0.05), 3),
    round(median(df_contable$ratio_usd, na.rm = TRUE), 4),
    round(sd(df_contable$ratio_usd, na.rm = TRUE), 4)
  )
)
print(res_contable)
write_csv(res_contable, "outputs/proxies/01_identidad_contable.csv")

# ------------------------------------------------------------------------------
# 2. Correlaciones y potencia univariada de candidatas a Proxy
# ------------------------------------------------------------------------------
candidatas_proxy <- c(
  "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
  "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
  "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO", "UTI_INT_TO"
)

correlaciones_proxy <- lapply(candidatas_proxy, function(v) {
  x <- df[[v]]
  tibble(
    variable = v,
    pct_mayor_cero = round(100 * mean(x > 0, na.rm = TRUE), 2),
    cor_pearson_val_tot = round(cor(x, df$VAL_TOT, use = "complete.obs"), 4),
    cor_spearman_val_tot = round(cor(x, df$VAL_TOT, method = "spearman", use = "complete.obs"), 4),
    cor_pearson_log_val = round(cor(log1p(pmax(x, 0)), log(df$VAL_TOT), use = "complete.obs"), 4)
  )
}) %>% bind_rows() %>%
  arrange(desc(abs(cor_pearson_val_tot)))

cat("\n=== 2. CORRELACIÓN DE CANDIDATAS PROXY CON VAL_TOT Y LOG(VAL_TOT) ===\n")
print(correlaciones_proxy)
write_csv(correlaciones_proxy, "outputs/proxies/02_correlaciones_proxies.csv")

# ------------------------------------------------------------------------------
# 3. Auditoría de Zonas Grises: PROC_REA vs PROC_SOLIC y DIAS_PERM / UTI
# ------------------------------------------------------------------------------
cat("\n=== 3. ZONA GRIS: COINCIDENCIA PROC_SOLIC vs PROC_REA Y TARIFAS ===\n")
coincidencia_proc <- mean(df$PROC_SOLIC == df$PROC_REA, na.rm = TRUE)
cat(sprintf("Coincidencia exacta entre PROC_SOLIC y PROC_REA: %.2f %%\n", 100 * coincidencia_proc))

# Dispersión del costo dentro de un mismo procedimiento (coeficiente de variación intra-PROC_REA)
var_intra_proc <- df %>%
  group_by(PROC_REA) %>%
  summarise(
    n = n(),
    media_val = mean(VAL_TOT),
    sd_val = sd(VAL_TOT),
    cv = sd_val / media_val,
    .groups = "drop"
  ) %>%
  filter(n >= 50) %>%
  arrange(desc(n))

cat("\nTop 10 procedimientos (PROC_REA) más frecuentes y variación de su costo:\n")
print(head(var_intra_proc, 10))
write_csv(var_intra_proc, "outputs/proxies/03_variacion_intra_proc_rea.csv")

# ------------------------------------------------------------------------------
# 4. Experimento controlado (muestra 40.000 filas, split 80/20):
#    Comparar WAPE con proxies monetarios, con zonas grises y sin proxies
# ------------------------------------------------------------------------------
cat("\n=== 4. EXPERIMENTO DE IMPACTO EN WAPE Y R2 (CON vs SIN PROXIES) ===\n")
set.seed(2026)
idx_sub <- sample(seq_len(nrow(df)), size = min(40000, nrow(df)))
df_sub <- df[idx_sub, ] %>%
  mutate(
    across(c(sexo, raca_cor, car_int, espec_cama, subtipo_j44, cap_diagsec1,
             region, UF_ARCHIVO, dia_semana_inter, ingreso_fin_semana,
             fuera_municipio_res, nat_jur_grupo, gestao_desc, complex_desc,
             financ_desc, uso_uci_marca, uso_uci_interm, cnes_tiene_uci,
             tamano_ciudad_hosp), ~ as.factor(coalesce(as.character(.x), "NA"))),
    # Agrupar procedimientos poco frecuentes para evaluar su efecto sin alta cardinalidad
    proc_rea_top = as.factor(forcats::fct_lump_n(as.character(PROC_REA), n = 25)),
    proc_solic_top = as.factor(forcats::fct_lump_n(as.character(PROC_SOLIC), n = 25)),
    cnes_camas_tot = coalesce(cnes_camas_tot, median(cnes_camas_tot, na.rm = TRUE)),
    cnes_camas_uci = coalesce(cnes_camas_uci, 0),
    pob_mun_hosp = coalesce(pob_mun_hosp, median(pob_mun_hosp, na.rm = TRUE)),
    pob_mun_res = coalesce(pob_mun_res, median(pob_mun_res, na.rm = TRUE))
  )

train_flag <- runif(nrow(df_sub)) < 0.8
d_tr <- df_sub[train_flag, ]
d_te <- df_sub[!train_flag, ]

vars_base_ex_ante <- c(
  "edad_anios", "sexo", "raca_cor", "subtipo_j44", "n_diag_sec", "cap_diagsec1",
  "car_int", "espec_cama", "region", "UF_ARCHIVO", "mes_inter", "dia_semana_inter",
  "ingreso_fin_semana", "fuera_municipio_res", "nat_jur_grupo", "gestao_desc",
  "complex_desc", "financ_desc", "cnes_camas_tot", "cnes_camas_uci",
  "cnes_tiene_uci", "pob_mun_hosp", "pob_mun_res", "tamano_ciudad_hosp"
)

escenarios <- list(
  "E1. Trampa total (incluye VAL_SH, VAL_SP, VAL_UTI)" = c(vars_base_ex_ante, "DIAS_PERM", "UTI_MES_TO", "VAL_SH", "VAL_SP", "VAL_UTI"),
  "E2. Ex-post completo (sin VAL_*, con DIAS_PERM + UTI_MES_TO + PROC_REA)" = c(vars_base_ex_ante, "DIAS_PERM", "QT_DIARIAS", "UTI_MES_TO", "uso_uci_marca", "proc_rea_top"),
  "E3. Ex-post clínico sin PROC_REA (sin VAL_*, con DIAS_PERM + UTI_MES_TO + PROC_SOLIC)" = c(vars_base_ex_ante, "DIAS_PERM", "UTI_MES_TO", "uso_uci_marca", "proc_solic_top"),
  "E4. Estricto ingreso + PROC_SOLIC (sin VAL_*, sin DIAS_PERM, sin UTI_MES_TO)" = c(vars_base_ex_ante, "proc_solic_top"),
  "E5. Estricto ingreso puro (solo paciente + hospital + entorno)" = vars_base_ex_ante
)

resultados_escenarios <- lapply(names(escenarios), function(nombre) {
  vars <- escenarios[[nombre]]
  fml <- as.formula(paste("log(VAL_TOT) ~", paste(vars, collapse = " + ")))
  mod <- ranger(fml, data = d_tr, num.trees = 120, seed = 2026, importance = "impurity")
  
  # Predicción en escala original (corrección de smearing de Duan para exp(log_pred))
  pred_log_tr <- predict(mod, d_tr)$predictions
  smearing <- mean(exp(log(d_tr$VAL_TOT) - pred_log_tr))
  pred_val <- exp(predict(mod, d_te)$predictions) * smearing
  
  wape_te <- calc_wape(d_te$VAL_TOT, pred_val)
  r2_te <- 1 - sum((d_te$VAL_TOT - pred_val)^2) / sum((d_te$VAL_TOT - mean(d_te$VAL_TOT))^2)
  top_var <- names(sort(mod$variable.importance, decreasing = TRUE))[1]
  pct_imp_top1 <- round(100 * max(mod$variable.importance) / sum(mod$variable.importance), 1)
  
  tibble(
    escenario = nombre,
    n_vars = length(vars),
    wape_test_pct = round(wape_te, 2),
    r2_test = round(r2_te, 4),
    var_mas_importante = top_var,
    peso_imp_top1_pct = pct_imp_top1
  )
}) %>% bind_rows()

print(resultados_escenarios)
write_csv(resultados_escenarios, "outputs/proxies/04_comparacion_escenarios_proxies.csv")
