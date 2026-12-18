options(stringsAsFactors = FALSE, scipen = 999)
PROJECT_ROOT <- normalizePath(getwd(), winslash = "/", mustWork = TRUE)
DIR_DATA <- file.path(PROJECT_ROOT, "data")
DIR_CACHE <- file.path(DIR_DATA, "cache")
DIR_INTERMEDIATE <- file.path(DIR_DATA, "intermediate")
DIR_OUTPUTS <- file.path(PROJECT_ROOT, "outputs")
DIR_TABLES <- file.path(DIR_OUTPUTS, "tablas")
DIR_PLOTS <- file.path(DIR_OUTPUTS, "graficos")
YEARS <- 2024:2025
MONTHS <- 1:12
UFS <- c("AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG","PA","PB","PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO")
SEPSIS_PATTERN <- "^A4[01]"
TARGET <- "VAL_TOT"
PROXY_VARS <- c("VAL_SH","VAL_SP","VAL_SADT","VAL_RN","VAL_ACOMP","VAL_ORTP","VAL_SANGUE","VAL_SADTSR","VAL_TRANSP","VAL_OBSANG","VAL_PED1AC","VAL_UTI","VAL_UCI","VAL_SH_FED","VAL_SP_FED","VAL_SH_GES","VAL_SP_GES","US_TOT")
PROCEDURE_PROXY_VARS <- c("PROC_SOLIC","PROC_REA","TOT_PT_SP","COMPLEX","FINANC","FAEC_TP")
for (p in c(DIR_CACHE, DIR_INTERMEDIATE, DIR_TABLES, DIR_PLOTS)) dir.create(p, recursive=TRUE, showWarnings=FALSE)
