# empaquetar_base.R
# source("empaquetar_base.R")
source("config.R")
b <- readRDS(file.path(CFG3$dir_datos, "base_modelo_final.rds"))

# Columnas CRUDAS que 04_modelamiento.R::preparar() lee de base_modelo_final.rds
vars_modelo <- c(
  "VAL_TOT", "CNES",                                   # objetivo y partición
  "edad", "sexo", "raza", "caracter", "uf", "region", "mes_cmpt",
  "DIAG_PRINC", "MUNIC_RES", "MUNIC_MOV",              # ingreso
  "NAT_JUR", "GESTAO", "ESPEC", "REGCT", "GESTOR_TP",
  "log_n_uti", "tiene_uti_cap", "log_n_camas",         # hospital
  "DIAS_PERM", "usa_uti", "dias_uti", "MARCA_UTI", "muerte",
  "QT_DIARIAS", "DIAR_ACOM", "IDENT", "COBRANCA",      # estancia
  paste0("DIAGSEC", 1:9),                              # dx secundarios
  "PROC_REA", "PROC_SOLIC", "FINANC", "COMPLEX"        # procedimiento
)
# Opcionales para el descriptivo del Rmd (ajusta según lo que use)
vars_desc <- intersect(c("ano", "mes", "n_uti", "n_camas_tot"), names(b))

faltan <- setdiff(vars_modelo, names(b))
if (length(faltan))
  stop("No existen en base_modelo_final.rds: ", paste(faltan, collapse = ", "))

b_ligera <- b[, c(vars_modelo, vars_desc)]   # sin filtrar ni reordenar filas
out <- file.path(CFG3$dir_datos, "taller_3_data.rds")
saveRDS(b_ligera, out, compress = "xz")