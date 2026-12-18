library(data.table)

# 1. Cargar la población filtrada (L00-L08)
dt <- as.data.table(readRDS("data/processed/sih_L00_L08.rds"))

# 2. Convertir a numérico las variables de valor, edad y días
cols_num <- c("VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
              "IDADE", "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM")
for (v in cols_num) dt[, (v) := as.numeric(get(v))]

# 3. Eliminar columnas vacías, constantes, identificadores o no utilizables
#    (los proxies de costo se tratan después, en la sección 4.3)
eliminar <- c("UTI_MES_IN","UTI_MES_AN","UTI_MES_AL","UTI_INT_IN","UTI_INT_AN",
              "UTI_INT_AL","UTI_INT_TO","VAL_SADT","VAL_RN","VAL_ACOMP","VAL_ORTP",
              "VAL_SANGUE","VAL_SADTSR","VAL_TRANSP","VAL_OBSANG","VAL_PED1AC",
              "DIAG_SECUN","NATUREZA","RUBRICA","NUM_PROC","TOT_PT_SP","CPF_AUT",
              "NUM_FILHOS","INSTRU","CONTRACEP1","CONTRACEP2","GESTRISCO","SEQ_AIH5",
              "GESTOR_DT","INFEHOSP","CID_ASSO","CID_MORTE","CID_NOTIF",
              "DIAGSEC2","DIAGSEC3","DIAGSEC4","DIAGSEC5","DIAGSEC6","DIAGSEC7",
              "DIAGSEC8","DIAGSEC9","AUD_JUST","SIS_JUST","FAEC_TP","FONTE_ORC",
              "CEP","CGC_HOSP","CNPJ_MANT","GESTOR_CPF","SEQUENCIA","REMESSA",
              "INSC_PN","HOMONIMO","CBOR","CNAER","ETNIA","GESTOR_COD","GESTOR_TP",
              "VINCPREV","REGCT","IND_VDRL","MARCA_UTI","MARCA_UCI","COMPLEX")
dt[, (intersect(eliminar, names(dt))) := NULL]

# 4. Unificar internaciones (un registro por N_AIH)
princ <- dt[IDENT == "1"]
cont  <- dt[IDENT == "5"]

# Descartar continuaciones huérfanas (sin IDENT 1) y las que cobran
# exactamente lo mismo que el principal (duplicados de cobro)
cont <- cont[princ[, .(N_AIH, VAL_TOT_P = VAL_TOT)],
             on = "N_AIH", nomatch = 0][VAL_TOT != VAL_TOT_P][, VAL_TOT_P := NULL]

resumen_cont <- cont[, .(VAL_TOT_CONT = sum(VAL_TOT),
                         DIAS_CONT    = sum(DIAS_PERM),
                         N_CONT       = .N), by = N_AIH]

int <- merge(princ, resumen_cont, by = "N_AIH", all.x = TRUE)
int[is.na(VAL_TOT_CONT), `:=`(VAL_TOT_CONT = 0, DIAS_CONT = 0, N_CONT = 0)]
int[, VAL_TOTAL  := VAL_TOT + VAL_TOT_CONT]
int[, DIAS_TOTAL := DIAS_PERM + DIAS_CONT]

# 5. Eliminar costos de cero (no representan internaciones pagadas)
n_cero <- int[VAL_TOTAL == 0, .N]
int <- int[VAL_TOTAL > 0]

# 6. Fechas y edad en años
int[, fecha_ingreso := as.Date(as.character(DT_INTER), "%Y%m%d")]
int[, fecha_salida  := as.Date(as.character(DT_SAIDA),  "%Y%m%d")]
int[, edad_anos := fcase(COD_IDADE == 4, IDADE,
                         COD_IDADE == 3, IDADE / 12,
                         COD_IDADE == 2, IDADE / 365.25,
                         COD_IDADE == 5, 100 + IDADE,
                         default = NA_real_)]

dir.create("data/processed", recursive = TRUE, showWarnings = FALSE)
saveRDS(int, "data/processed/internaciones.rds")

cat("Internaciones finales:", nrow(int), "\n")
cat("Costos cero eliminados:", n_cero, "\n")
cat("Con continuación:", int[N_CONT > 0, .N], "\n")
summary(int$VAL_TOTAL)