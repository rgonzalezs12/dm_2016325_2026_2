library(arrow)
library(data.table)
library(lubridate)

dt <- as.data.table(read_parquet("data/k40_2024_2025.parquet"))
cat("=== DIMENSIONES ===\n")
cat("Filas:", nrow(dt), "| Columnas:", ncol(dt), "\n")

# 1. Auditoría de columnas vacías / constantes / % NA
aud <- rbindlist(lapply(names(dt), function(col) {
  x <- dt[[col]]
  if (is.character(x)) {
    x_utf8 <- iconv(x, from = "latin1", to = "UTF-8", sub = "")
    x_trim <- trimws(x_utf8)
    n_miss <- sum(is.na(x_trim) | x_trim == "" | (x_trim == "00000000" & col %in% c("NASC","DT_INTER","DT_SAIDA")))
    vals <- unique(x_trim[!(is.na(x_trim) | x_trim == "")])
    n_uniq <- length(vals)
    ejemplo <- paste(head(vals, 5), collapse = "|")
  } else {
    n_miss <- sum(is.na(x))
    vals <- unique(x[!is.na(x)])
    n_uniq <- length(vals)
    ejemplo <- paste(head(vals, 5), collapse = "|")
  }
  data.table(
    col = col, clase = class(x)[1],
    n_miss = n_miss, pct_miss = round(100 * n_miss / nrow(dt), 2),
    n_uniq = n_uniq, ejemplo = substr(ejemplo, 1, 60)
  )
}))

cat("\n=== COLUMNAS 100% VACÍAS O CONSTANTES (n_uniq <= 1) ===\n")
print(aud[n_uniq <= 1], nrows = 100)

cat("\n=== COLUMNAS CON > 50% FALTANTES (y n_uniq > 1) ===\n")
print(aud[n_uniq > 1 & pct_miss > 50][order(-pct_miss)], nrows = 100)

cat("\n=== DIAG_PRINC ===\n")
print(dt[, .N, by = .(DIAG_PRINC = trimws(toupper(DIAG_PRINC)))][order(-N)])

cat("\n=== VARIABLES CATEGÓRICAS CLAVE ===\n")
for (v in c("SEXO","RACA_COR","CAR_INT","ESPEC","COMPLEX","GESTAO","FINANC","FAEC_TP","IDENT","MORTE","COD_IDADE","MARCA_UTI","MARCA_UCI","FONTE_ORC")) {
  if (v %in% names(dt)) {
    cat("\n--", v, "--\n")
    print(head(dt[, .N, by = v][order(-N)], 15))
  }
}

cat("\n=== NAT_JUR (top 20) ===\n")
print(head(dt[, .N, by = NAT_JUR][order(-N)], 20))

cat("\n=== COBRANCA (top 15) ===\n")
print(head(dt[, .N, by = COBRANCA][order(-N)], 15))

cat("\n=== PROC_REA (top 15) ===\n")
print(head(dt[, .N, by = PROC_REA][order(-N)], 15))

cat("\n=== EDAD (COD_IDADE x rango IDADE) ===\n")
print(dt[, .(N = .N, min_id = min(IDADE, na.rm=TRUE), med_id = median(IDADE, na.rm=TRUE), max_id = max(IDADE, na.rm=TRUE)), by = COD_IDADE])

cat("\n=== COHERENCIA DE FECHAS ===\n")
d_int <- ymd(dt$DT_INTER, quiet = TRUE)
d_sai <- ymd(dt$DT_SAIDA, quiet = TRUE)
diff_d <- as.numeric(d_sai - d_int)
cat("DT_INTER NA:", sum(is.na(d_int)), "| DT_SAIDA NA:", sum(is.na(d_sai)), "\n")
cat("Rango DT_INTER:", as.character(min(d_int, na.rm=TRUE)), "a", as.character(max(d_int, na.rm=TRUE)), "\n")
cat("Rango DT_SAIDA:", as.character(min(d_sai, na.rm=TRUE)), "a", as.character(max(d_sai, na.rm=TRUE)), "\n")
cat("DT_SAIDA < DT_INTER:", sum(diff_d < 0, na.rm=TRUE), "\n")
cat("DIAS_PERM < 0:", sum(dt$DIAS_PERM < 0, na.rm=TRUE), "| DIAS_PERM NA:", sum(is.na(dt$DIAS_PERM)), "\n")
cat("Exactamente diff == DIAS_PERM:", sum(diff_d == dt$DIAS_PERM, na.rm=TRUE),
    sprintf("(%.2f%%)", 100 * mean(diff_d == dt$DIAS_PERM, na.rm=TRUE)), "\n")
cat("Abs(diff - DIAS_PERM) > 0:", sum(diff_d != dt$DIAS_PERM, na.rm=TRUE),
    "| > 1 día:", sum(abs(diff_d - dt$DIAS_PERM) > 1, na.rm=TRUE), "\n")
if (sum(diff_d != dt$DIAS_PERM, na.rm=TRUE) > 0) {
  print(head(dt[diff_d != DIAS_PERM, .(N_AIH, IDENT, DT_INTER, DT_SAIDA, DIAS_PERM, diff_calc = diff_d[diff_d != DIAS_PERM], QT_DIARIAS, VAL_TOT)], 10))
}

cat("\n=== DUPLICADOS N_AIH ===\n")
dup_tab <- dt[, .N, by = N_AIH]
cat("N_AIH únicos:", nrow(dup_tab), "| Total filas:", nrow(dt), "| Filas excedentes:", nrow(dt) - nrow(dup_tab), "\n")
cat("Distribución de repeticiones de N_AIH:\n")
print(dup_tab[, .N, by = .(veces = N)][order(veces)])
n_aih_rep <- dup_tab[N > 1, N_AIH]
if (length(n_aih_rep) > 0) {
  sub_rep <- dt[N_AIH %in% n_aih_rep]
  cat("Por IDENT en N_AIH repetidos:\n")
  print(sub_rep[, .N, by = IDENT])
  cat("Duplicados exactos (N_AIH + DT_INTER + DT_SAIDA + VAL_TOT):",
      nrow(sub_rep) - uniqueN(sub_rep[, .(N_AIH, DT_INTER, DT_SAIDA, VAL_TOT)]), "\n")
  cat("Mismo N_AIH en distinto ANO_CMPT/MES_CMPT:",
      sub_rep[, uniqueN(paste0(ANO_CMPT, MES_CMPT)), by = N_AIH][V1 > 1, .N], "\n")
  print(head(sub_rep[order(N_AIH, ANO_CMPT, MES_CMPT), .(N_AIH, UF_ARCHIVO, ANO_CMPT, MES_CMPT, IDENT, DT_INTER, DT_SAIDA, DIAS_PERM, PROC_REA, VAL_TOT)], 20))
}

cat("\n=== VAL_TOT AUDITORÍA ===\n")
cat("NA:", sum(is.na(dt$VAL_TOT)), "| <=0:", sum(dt$VAL_TOT <= 0, na.rm=TRUE), "| ==0:", sum(dt$VAL_TOT == 0, na.rm=TRUE), "\n")
print(quantile(dt$VAL_TOT, probs = c(0, 0.001, 0.005, 0.01, 0.05, 0.1, 0.25, 0.5, 0.75, 0.9, 0.95, 0.99, 0.995, 0.999, 1), na.rm=TRUE))
cat("Casos VAL_TOT == 0 (top 10):\n")
print(head(dt[VAL_TOT == 0, .(N_AIH, UF_ARCHIVO, IDENT, CAR_INT, PROC_REA, DIAS_PERM, COBRANCA, FINANC, VAL_SH, VAL_SP, VAL_TOT)], 10))
cat("Casos VAL_TOT > 20,000:\n")
cat("Count > 20,000:", sum(dt$VAL_TOT > 20000, na.rm=TRUE), "| > 50,000:", sum(dt$VAL_TOT > 50000, na.rm=TRUE), "| > 100,000:", sum(dt$VAL_TOT > 100000, na.rm=TRUE), "\n")
print(head(dt[order(-VAL_TOT), .(N_AIH, UF_ARCHIVO, DIAG_PRINC, PROC_REA, DIAS_PERM, UTI_MES_TO, MORTE, VAL_SH, VAL_SP, VAL_UTI, VAL_TOT)], 15))

cat("\n=== VERIFICACIÓN PROXIES VAL_* ===\n")
cat("max |VAL_SH + VAL_SP - VAL_TOT|:", max(abs((dt$VAL_SH + dt$VAL_SP) - dt$VAL_TOT), na.rm=TRUE), "\n")
cat("pct |VAL_SH + VAL_SP - VAL_TOT| < 0.05:", round(100 * mean(abs((dt$VAL_SH + dt$VAL_SP) - dt$VAL_TOT) < 0.05, na.rm=TRUE), 4), "%\n")
val_cols <- grep("^VAL_|US_TOT|TOT_PT_SP", names(dt), value = TRUE)
for (vc in val_cols) {
  x <- dt[[vc]]
  n_nz <- sum(x != 0 & !is.na(x))
  r <- if (n_nz > 10 && sd(x, na.rm=TRUE) > 0) round(cor(x, dt$VAL_TOT, use="complete.obs"), 4) else NA
  cat(sprintf("  %-12s | non-zero: %7d (%5.2f%%) | cor(VAL_TOT): %s\n", vc, n_nz, 100*n_nz/nrow(dt), ifelse(is.na(r), "NA", sprintf("%.4f", r))))
}
