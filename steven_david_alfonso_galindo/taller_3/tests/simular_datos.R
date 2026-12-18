# =============================================================================
# Datos simulados con la estructura del SIH-RD, SOLO para probar que el código
# corre de punta a punta sin descargar nada. No se usan en el informe.
# Uso (desde la carpeta taller_3, en una copia aparte):
#   Rscript tests/simular_datos.R && Rscript R/02_limpieza.R && ...
# =============================================================================
source("R/00_config.R")
if (file.exists(ARCHIVO_BASE_CRUDA) && !isTRUE(as.logical(Sys.getenv("T3_SIMULAR", "FALSE")))) {
  stop("Ya existe datos/sih_crudo.rds y este script lo sobrescribiría. Córralo en una copia ",
       "aparte de la carpeta, o defina T3_SIMULAR=TRUE si de verdad quiere reemplazarlo.")
}
set.seed(1)
n <- 30000
uf_cod <- c(RO=11,AC=12,AM=13,RR=14,PA=15,AP=16,TO=17,MA=21,PI=22,CE=23,RN=24,PB=25,PE=26,AL=27,SE=28,BA=29,MG=31,ES=32,RJ=33,SP=35,PR=41,SC=42,RS=43,MS=50,MT=51,GO=52,DF=53)
uf <- sample(names(uf_cod), n, TRUE, prob = c(rep(1, 7), rep(2, 9), 6, 2, 5, 12, 4, 3, 4, rep(1.5, 4)))
mun <- sprintf("%02d%04d", uf_cod[uf], sample(1:30, n, TRUE))
cnes <- sprintf("%07d", as.integer(factor(paste(mun, sample(1:3, n, TRUE)))))
ano <- sample(2024:2025, n, TRUE); mes <- sample(1:12, n, TRUE)
dt_inter <- as.IDate(sprintf("%d-%02d-%02d", ano, mes, sample(1:28, n, TRUE))) - sample(0:10, n, TRUE)
dias <- rpois(n, 1.2) + rbinom(n, 15, .02)
uti <- ifelse(runif(n) < .02, rpois(n, 3) + 1, 0)
procs <- c("0407040129", "0407040102", "0407040110", "0407040064", "0303070102")  # códigos ficticios para la prueba
proc <- sample(procs, n, TRUE, prob = c(.45, .3, .1, .1, .05))
tarifa <- c(`0407040129` = 420, `0407040102` = 520, `0407040110` = 650, `0407040064` = 800, `0303070102` = 300)
val_sh <- round(tarifa[proc] * .7 + 50 * pmax(dias - 2, 0) + 1500 * uti + rnorm(n, 0, 10), 2)
val_sp <- round(tarifa[proc] * .3 + rnorm(n, 0, 5), 2)
val_tot <- val_sh + val_sp
val_tot[sample(n, 20)] <- 0
cod_idade <- ifelse(runif(n) < .03, sample(c("2", "3"), n, TRUE), "4")
idade <- ifelse(cod_idade == "4", pmin(99, round(rgamma(n, 4, .08))), sample(1:11, n, TRUE))
diag <- sample(c("E119", "E115", "E111", "E101", "E149", "E105", "E117"), n, TRUE, prob = c(.3, .2, .1, .1, .2, .05, .05))
base <- data.table(
  UF_ZI = mun, ANO_CMPT = as.character(ano), MES_CMPT = sprintf("%02d", mes), ESPEC = sample(c("01", "03", "07"), n, TRUE, c(.85, .1, .05)),
  CGC_HOSP = NA, N_AIH = sprintf("%013d", 1:n), IDENT = "1", CEP = "01000000", MUNIC_RES = ifelse(runif(n) < .8, mun, sprintf("%02d%04d", uf_cod[uf], 99)),
  NASC = format(dt_inter - round(idade * 365.25), "%Y%m%d"), SEXO = sample(c("1", "3"), n, TRUE, c(.8, .2)),
  UTI_MES_TO = as.character(uti), MARCA_UTI = ifelse(uti > 0, "75", "00"), UTI_INT_TO = "0", DIAR_ACOM = as.character(rpois(n, .3)),
  QT_DIARIAS = as.character(dias), PROC_SOLIC = ifelse(runif(n) < .9, proc, sample(procs, n, TRUE)), PROC_REA = proc,
  VAL_SH = as.character(val_sh), VAL_SP = as.character(val_sp), VAL_SADT = "0", VAL_RN = "0", VAL_ACOMP = "0", VAL_ORTP = "0",
  VAL_SANGUE = "0", VAL_SADTSR = "0", VAL_TRANSP = "0", VAL_OBSANG = "0", VAL_PED1AC = "0", VAL_TOT = as.character(val_tot),
  VAL_UTI = as.character(1500 * uti), US_TOT = as.character(round(val_tot / 5.4, 2)), DT_INTER = format(dt_inter, "%Y%m%d"),
  DT_SAIDA = format(dt_inter + dias, "%Y%m%d"), DIAG_PRINC = diag, DIAG_SECUN = ifelse(runif(n) < .1, "I10", "0000"),
  COBRANCA = sample(c("12", "11", "31", "41"), n, TRUE, c(.8, .15, .04, .01)), NATUREZA = "00",
  NAT_JUR = sample(c("1023", "3999", "2062"), n, TRUE), GESTAO = sample(c("1", "2"), n, TRUE), MUNIC_MOV = mun,
  COD_IDADE = cod_idade, IDADE = as.character(idade), DIAS_PERM = as.character(dias), MORTE = "0", NACIONAL = "010",
  CAR_INT = sample(c("01", "02"), n, TRUE, c(.85, .15)), INSTRU = NA, CNES = cnes, COMPLEX = "02", FINANC = "06",
  RACA_COR = sample(c("01", "03", "02", "99"), n, TRUE), TOT_PT_SP = as.character(round(val_sp * 2)),
  VAL_SH_FED = "0", VAL_SP_FED = "0", VAL_SH_GES = "0", VAL_SP_GES = "0", VAL_UCI = "0", MARCA_UCI = "00",
  DIAGSEC1 = NA, DIAGSEC2 = NA, SEQUENCIA = "1", REMESSA = "x",
  ARQ_UF = uf, ARQ_ANO = ano, ARQ_MES = mes)
base[COBRANCA == "41", MORTE := "1"]
base[sample(n, 15), DT_SAIDA := format(as.IDate(DT_INTER, format = "%Y%m%d") - 2L, "%Y%m%d")]
base[sample(n, 200), DIAS_PERM := "7"]
# duplicados: 30 copias exactas y 20 AIH en dos competencias
d1 <- base[sample(n, 30)]; d2 <- base[sample(n, 20)][, `:=`(MES_CMPT = "12", VAL_SH = "100", VAL_SP = "0", VAL_TOT = "100", IDENT = "5")]
base <- rbind(base, d1, d2)
saveRDS(base, ARCHIVO_BASE_CRUDA)
fwrite(CJ(uf = UFS, anio = ANIOS, mes = MESES)[, `:=`(descargado = TRUE, n_total_archivo = 1000L, n_enfermedad = 40L, n_columnas = 113L)], ARCHIVO_LOG_DESCARGA)
hosp <- unique(data.table(CNES = cnes))[, `:=`(TP_UNID = sample(c("05", "07", "62"), .N, TRUE), NAT_JUR = "1023", ESFERA_A = NA,
                                                camas_total = rpois(.N, 80), camas_sus = rpois(.N, 60), camas_uti = rpois(.N, 3))]
saveRDS(hosp, file.path(DIR_AUX, "hospitales_cnes.rds"))
saveRDS(data.table(MUNIC = unique(c(mun, base$MUNIC_RES)), poblacion = 1e5), file.path(DIR_AUX, "poblacion_ibge_2024.rds"))
saveRDS(data.table(PROC = procs, proc_nombre = c("HERNIORRAFIA INGUINAL (UNILATERAL)", "HERNIOPLASTIA INGUINAL / CRURAL (UNILATERAL)",
                                                "HERNIOPLASTIA INGUINAL (BILATERAL)", "HERNIOPLASTIA RECIDIVANTE", "TRATAMENTO CLINICO")),
        file.path(DIR_AUX, "sigtap_procedimientos.rds"))
message("Datos simulados listos: ", nrow(base), " filas")
