library(arrow)
library(data.table)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))

# Comparar 2025-S1 (último semestre de train) vs 2025-S2 (test temporal) por UF y FINANC
s1 <- dt[ANO_CMPT == 2025 & MES_CMPT <= 6 & PROC_REA == "0407040102" & uso_uci_bin == 0L,
         .(n_s1 = .N, med_s1 = median(VAL_TOT), mean_s1 = mean(VAL_TOT)),
         by = .(cnes7, FINANC, UF_ARCHIVO)]
s2 <- dt[ANO_CMPT == 2025 & MES_CMPT >= 7 & PROC_REA == "0407040102" & uso_uci_bin == 0L,
         .(n_s2 = .N, med_s2 = median(VAL_TOT), mean_s2 = mean(VAL_TOT)),
         by = .(cnes7, FINANC, UF_ARCHIVO)]

cmp <- merge(s2, s1, by = c("cnes7", "FINANC", "UF_ARCHIVO"), all.x = TRUE)
cmp[, diff_abs := abs(med_s2 - med_s1)]

cat("=== COBERTURA DE HOSPITALES (CNES+FINANC) DE 2025-S2 QUE EXISTÍAN EN 2025-S1 ===\n")
cat("Total casos en 2025-S2 (0407040102 sin UCI):", sum(cmp$n_s2), "\n")
cat("Casos con match en 2025-S1:", sum(cmp[!is.na(med_s1), n_s2]),
    sprintf("(%.2f%%)\n", 100 * sum(cmp[!is.na(med_s1), n_s2]) / sum(cmp$n_s2)))
cat("Por FINANC:\n")
print(cmp[, .(
  casos_s2 = sum(n_s2),
  pct_en_s1 = round(100 * sum(n_s2[!is.na(med_s1)]) / sum(n_s2), 2),
  wape_si_pred_es_med_s1 = round(100 * sum(n_s2[!is.na(med_s1)] * diff_abs[!is.na(med_s1)]) /
                                   sum(n_s2[!is.na(med_s1)] * mean_s2[!is.na(med_s1)]), 2),
  med_s1_global = round(median(med_s1, na.rm=TRUE), 1),
  med_s2_global = round(median(med_s2, na.rm=TRUE), 1)
), by = FINANC])

cat("\n=== TOP 15 UFs POR CAMBIO EN FAEC ENTRE 2025-S1 Y 2025-S2 ===\n")
print(cmp[FINANC == "04", .(
  casos_s2 = sum(n_s2),
  pct_en_s1 = round(100 * sum(n_s2[!is.na(med_s1)]) / sum(n_s2), 1),
  mean_s1 = round(weighted.mean(mean_s1, n_s1, na.rm=TRUE), 1),
  mean_s2 = round(weighted.mean(mean_s2, n_s2, na.rm=TRUE), 1),
  err_tot_mill = round(sum(n_s2[!is.na(med_s1)] * diff_abs[!is.na(med_s1)]) / 1e6, 2)
), by = UF_ARCHIVO][order(-err_tot_mill)][1:15])

cat("\n=== COMPARAR 2024+2025-S1 (TODO TRAIN) vs 2025-S2 ===\n")
tr_all <- dt[split_temporal == "train" & PROC_REA == "0407040102" & uso_uci_bin == 0L,
             .(n_tr = .N, med_tr = median(VAL_TOT),
               med_last3m = median(VAL_TOT[tiempo_mes_idx >= 16L]),
               med_last1m = median(VAL_TOT[tiempo_mes_idx == 18L])),
             by = .(cnes7, FINANC)]
cmp2 <- merge(s2, tr_all, by = c("cnes7", "FINANC"), all.x = TRUE)
print(cmp2[, .(
  casos_s2 = sum(n_s2),
  pct_en_train = round(100 * sum(n_s2[!is.na(med_tr)]) / sum(n_s2), 2),
  wape_med_all_train = round(100 * sum(n_s2[!is.na(med_tr)] * abs(med_s2[!is.na(med_tr)] - med_tr[!is.na(med_tr)])) /
                               sum(n_s2[!is.na(med_tr)] * mean_s2[!is.na(med_tr)]), 2),
  wape_med_last3m = round(100 * sum(n_s2[!is.na(med_last3m)] * abs(med_s2[!is.na(med_last3m)] - med_last3m[!is.na(med_last3m)])) /
                            sum(n_s2[!is.na(med_last3m)] * mean_s2[!is.na(med_last3m)]), 2)
), by = FINANC])

cat("\n=== EVOLUCIÓN MENSUAL COMPLETA DE FINANC=='04' (2024-01 a 2025-12) ===\n")
print(dt[FINANC == "04" & PROC_REA == "0407040102" & uso_uci_bin == 0L, .(
  n = .N, med = round(median(VAL_TOT), 1), mean = round(mean(VAL_TOT), 1),
  p25 = round(quantile(VAL_TOT, 0.25), 1), p75 = round(quantile(VAL_TOT, 0.75), 1)
), by = .(ANO_CMPT, MES_CMPT)][order(ANO_CMPT, MES_CMPT)], nrows = 30)
