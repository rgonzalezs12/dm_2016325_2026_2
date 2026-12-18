library(arrow)
library(data.table)

dt <- as.data.table(read_parquet("data/k40_features.parquet"))

cat("=== 1. EVOLUCIÓN TEMPORAL DE VAL_TOT Y FINANC (2024 vs 2025) ===\n")
print(dt[, .(
  n = .N,
  med = round(median(VAL_TOT), 1),
  mean = round(mean(VAL_TOT), 1),
  pct_faec = round(100 * mean(FINANC == "04"), 1)
), by = .(ANO_CMPT, sem = fifelse(MES_CMPT <= 6, "S1", "S2"))][order(ANO_CMPT, sem)])

cat("\n=== 2. DISTRIBUCIÓN DE VAL_TOT PARA PROC_REA == 0407040102 (unilateral, 75% de los casos) ===\n")
sub1 <- dt[PROC_REA == "0407040102" & UTI_MES_TO == 0 & DIAS_PERM <= 2]
print(sub1[, .(
  n = .N,
  p10 = round(quantile(VAL_TOT, 0.1), 1),
  p25 = round(quantile(VAL_TOT, 0.25), 1),
  med = round(median(VAL_TOT), 1),
  mean = round(mean(VAL_TOT), 1),
  p75 = round(quantile(VAL_TOT, 0.75), 1),
  p90 = round(quantile(VAL_TOT, 0.9), 1),
  sd = round(sd(VAL_TOT), 1)
), by = .(FINANC, faec_tp_clean, ANO_CMPT)][order(-n)])

cat("\n=== 3. VAL_TOT POR TOP 15 VALORES EXACTOS EN 0407040102 ===\n")
print(sub1[, .N, by = .(VAL_TOT = round(VAL_TOT, 2), FINANC, faec_tp_clean)][order(-N)][1:20])

cat("\n=== 4. VARIANZA DE VAL_TOT EXPLICADA POR HOSPITAL (CNES) DENTRO DE 0407040102 + FINANC ===\n")
# Dentro de mismo PROC_REA + FINANC + CAR_INT + sin UCI, ¿cuánto varía entre hospitales vs dentro del mismo hospital?
h_stat <- sub1[, .(n = .N, med = median(VAL_TOT), sd = sd(VAL_TOT), iqr = IQR(VAL_TOT), cv = sd(VAL_TOT)/mean(VAL_TOT)),
               by = .(cnes7, FINANC, ANO_CMPT)][n >= 10]
cat("Hospital-FINANC-Año grupos (n>=10):", nrow(h_stat), "\n")
cat("Mediana del IQR dentro del mismo hospital+FINANC+Año:", round(median(h_stat$iqr, na.rm=TRUE), 2), "\n")
cat("Mediana del SD dentro del mismo hospital+FINANC+Año:", round(median(h_stat$sd, na.rm=TRUE), 2), "\n")
cat("SD global en sub1:", round(sd(sub1$VAL_TOT), 2), "| IQR global:", round(IQR(sub1$VAL_TOT), 2), "\n")

cat("\n=== 5. ¿POR QUÉ VARÍA VAL_TOT DENTRO DE 0407040102 + FINANC=='04' (FAEC)? ===\n")
sub_faec <- sub1[FINANC == "04"]
print(sub_faec[, .(
  n = .N,
  med = round(median(VAL_TOT), 1),
  mean = round(mean(VAL_TOT), 1),
  iqr = round(IQR(VAL_TOT), 1)
), by = .(UF_ARCHIVO)][order(-mean)][1:15])

cat("\n=== 6. ¿CÓMO SE COMPORTA POR MES EN 2024-2025 DENTRO DE FINANC=='04' Y '06'? ===\n")
print(sub1[, .(
  n = .N,
  med = round(median(VAL_TOT), 1),
  mean = round(mean(VAL_TOT), 1),
  p25 = round(quantile(VAL_TOT, 0.25), 1),
  p75 = round(quantile(VAL_TOT, 0.75), 1)
), by = .(FINANC, ym = sprintf("%04d-%02d", as.integer(ANO_CMPT), as.integer(MES_CMPT)))][order(FINANC, ym)], nrows = 60)

cat("\n=== 7. REVISAR VALORES EXACTOS DE VAL_TOT EN FINANC=='04' (0407040102) ===\n")
print(sub_faec[, .(n = .N, pct = round(100*.N/nrow(sub_faec), 2)), by = .(val_r = round(VAL_TOT, 0))][order(-n)][1:20])

cat("\n=== 8. REVISAR OTRAS VARIABLES EN k40_limpio QUE PUEDAN EXPLICAR LA DIFERENCIA EN FAEC ===\n")
# Comprobar relación con GESTAO, UF_ZI, NAT_JUR, ESPEC, REGCT, QT_DIARIAS, CAR_INT, cnes_ensino, cnes_tp_unid
for (v in c("GESTAO", "ESPEC", "CAR_INT", "nat_jur_grupo", "regct_clean", "cnes_ensino", "cnes_tp_unid_desc", "FONTE_ORC")) {
  cat("\n--", v, "(dentro de 0407040102 + FAEC) --\n")
  print(sub_faec[, .(n=.N, med=round(median(VAL_TOT),1), mean=round(mean(VAL_TOT),1), iqr=round(IQR(VAL_TOT),1)), by=v][order(-n)][1:8])
}
