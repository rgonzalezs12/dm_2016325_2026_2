# Limpieza, deduplicación y construcción de variables para las internaciones
# con diagnóstico principal C50 (neoplasia maligna de la mama).
#
# Uso: desde taller_3/  ->  Rscript R/01_limpieza.R
# Entrada: data/raw/RD<UF><AA><MM>.dbc
# Salida:  data/procesado/c50.rds, data/procesado/cobertura.csv

suppressPackageStartupMessages({
  library(read.dbc)
  library(data.table)
})
source("R/utiles.R")

dir.create(ruta_datos("procesado"), recursive = TRUE, showWarnings = FALSE)

columnas <- c(
  "UF_ZI", "ANO_CMPT", "MES_CMPT", "ESPEC", "CGC_HOSP", "N_AIH", "IDENT",
  "MUNIC_RES", "NASC", "SEXO", "UTI_MES_TO", "MARCA_UTI", "UTI_INT_TO",
  "DIAR_ACOM", "QT_DIARIAS", "PROC_SOLIC", "PROC_REA", "VAL_TOT",
  "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "TOT_PT_SP",
  "DT_INTER", "DT_SAIDA", "DIAG_PRINC", "DIAG_SECUN", "COBRANCA",
  "NAT_JUR", "GESTAO", "MUNIC_MOV", "COD_IDADE", "IDADE", "DIAS_PERM",
  "MORTE", "CAR_INT", "CNES", "CNPJ_MANT", "INFEHOSP", "CID_ASSO",
  "CID_MORTE", "COMPLEX", "FINANC", "REGCT", "RACA_COR",
  paste0("DIAGSEC", 1:9), "FONTE_ORC"
)

archivos <- list.files("data/raw", pattern = "^RD[A-Z]{2}[0-9]{4}\\.dbc$",
                       full.names = TRUE)
if (length(archivos) == 0) stop("No hay archivos en data/raw; ejecute 00_descarga.R")

info <- data.table(
  archivo = archivos,
  uf = substr(basename(archivos), 3, 4),
  ano = 2000L + as.integer(substr(basename(archivos), 5, 6)),
  mes = as.integer(substr(basename(archivos), 7, 8))
)
setorder(info, uf, ano, mes)

leer_archivo <- function(i) {
  d <- tryCatch(read.dbc(info$archivo[i]), error = function(e) NULL)
  if (is.null(d)) {
    return(list(datos = NULL,
                cobertura = data.table(uf = info$uf[i], ano = info$ano[i],
                                       mes = info$mes[i], registros = NA_integer_,
                                       c50 = NA_integer_, estado = "error")))
  }
  n_total <- nrow(d)
  d <- as.data.table(d)
  d <- d[substr(as.character(DIAG_PRINC), 1, 3) == "C50"]
  n_c50 <- nrow(d)
  cob <- data.table(uf = info$uf[i], ano = info$ano[i], mes = info$mes[i],
                    registros = n_total, c50 = n_c50,
                    estado = if (n_c50 > 0) "ok" else "sin_c50")
  if (n_c50 == 0) return(list(datos = NULL, cobertura = cob))
  cols <- intersect(columnas, names(d))
  d <- d[, ..cols]
  d[, `:=`(archivo_uf = info$uf[i], archivo_ano = info$ano[i],
           archivo_mes = info$mes[i])]
  list(datos = d, cobertura = cob)
}

message("Leyendo ", nrow(info), " archivos...")
partes <- parallel::mclapply(seq_len(nrow(info)), leer_archivo, mc.cores = 6)
cobertura <- rbindlist(lapply(partes, `[[`, "cobertura"))
datos <- rbindlist(lapply(partes, `[[`, "datos"), fill = TRUE)
rm(partes); invisible(gc())

write.csv(cobertura, ruta_datos("procesado", "cobertura.csv"), row.names = FALSE)

# ---------------------------------------------------------------------------
# Tipos y variables derivadas
# ---------------------------------------------------------------------------
num <- function(x) suppressWarnings(as.numeric(as.character(x)))
chr <- function(x) as.character(x)

datos[, `:=`(
  uf_hosp = uf_de_codigo(MUNIC_MOV),
  uf_res = uf_de_codigo(MUNIC_RES),
  uf = uf_sigla_de_codigo(MUNIC_MOV),
  ano_comp = num(ANO_CMPT),
  mes_comp = num(MES_CMPT),
  idade = num(IDADE),
  cod_idade = num(COD_IDADE),
  dias_perm = num(DIAS_PERM),
  uti_dias = num(UTI_MES_TO),
  uci_dias = num(UTI_INT_TO),
  diar_acom = num(DIAR_ACOM),
  val_tot = num(VAL_TOT),
  val_sh = num(VAL_SH),
  val_sp = num(VAL_SP),
  val_uti = num(VAL_UTI),
  val_uci = num(VAL_UCI),
  us_tot = num(US_TOT),
  tot_pt_sp = num(TOT_PT_SP),
  morte = num(MORTE),
  infeccao = num(INFEHOSP),
  dt_inter = as.Date(chr(DT_INTER), format = "%Y%m%d"),
  dt_saida = as.Date(chr(DT_SAIDA), format = "%Y%m%d"),
  nasc = as.Date(chr(NASC), format = "%Y%m%d")
)]

# Edad homogénea en años (COD_IDADE: 2 días, 3 meses, 4 años, 5 más de 100).
datos[, idade_anos := fcase(
  cod_idade == 2, idade / 365.25,
  cod_idade == 3, idade / 12,
  cod_idade == 4, idade,
  cod_idade == 5, 100,
  default = NA_real_
)]
datos[, idade_nasc := as.numeric(dt_inter - nasc) / 365.25]
datos[, idade_final := fifelse(!is.na(idade_anos), idade_anos, idade_nasc)]
datos[, idade_final := pmin(pmax(idade_final, 0), 110)]

# Tiempo y geografía.
datos[, `:=`(
  ano = as.integer(format(dt_inter, "%Y")),
  mes = as.integer(format(dt_inter, "%m")),
  dia_semana = factor(weekdays(dt_inter),
                      levels = c("Monday", "Tuesday", "Wednesday", "Thursday",
                                 "Friday", "Saturday", "Sunday")),
  trimestre = as.integer((as.integer(format(dt_inter, "%m")) - 1) %/% 3 + 1),
  regiao = unname(regiones[uf])
)]
datos[, faixa_etaria := cut(
  idade_final,
  breaks = c(-Inf, 17, 39, 49, 59, 69, 79, Inf),
  labels = c("0-17", "18-39", "40-49", "50-59", "60-69", "70-79", "80+"),
  right = TRUE
)]

# Permanencia y coherencia de fechas.
datos[, permanencia_calc := as.numeric(dt_saida - dt_inter)]
datos[, fecha_coherente := !is.na(permanencia_calc) & !is.na(dias_perm) &
         permanencia_calc == dias_perm]
datos[, uti_coherente := !is.na(uti_dias) & !is.na(dias_perm) &
         uti_dias <= pmax(dias_perm, 1)]

# Procedimiento y diagnósticos secundarios.
datos[, `:=`(
  proc_rea = chr(PROC_REA),
  proc_solic = chr(PROC_SOLIC),
  proc_grupo = substr(chr(PROC_REA), 1, 2),
  proc_subgrupo = substr(chr(PROC_REA), 1, 4),
  cnes = chr(CNES),
  cgc_hosp = chr(CGC_HOSP),
  diag_princ = chr(DIAG_PRINC)
)]
diag_cols <- paste0("DIAGSEC", 1:9)
sec <- as.matrix(datos[, ..diag_cols])
sec_ok <- !is.na(sec) & sec != "" & sec != "0000" & sec != "0"
datos[, n_diag_sec := rowSums(sec_ok)]
datos[, cid_sec1 := apply(sec, 1, function(x) {
  x <- x[!is.na(x) & x != "" & x != "0000" & x != "0"]
  if (length(x) == 0) NA_character_ else x[1]
})]
datos[, cid_sec_cap := substr(cid_sec1, 1, 1)]

# Lugar de residencia frente al establecimiento.
datos[, `:=`(
  mesmo_municipio = chr(MUNIC_RES) == chr(MUNIC_MOV),
  mesma_uf = uf_res == uf_hosp
)]

# Etiquetas legibles para tablas y gráficos.
datos[, `:=`(
  sexo_lbl = etiquetar(SEXO, rotulos$sexo),
  raca_lbl = etiquetar(RACA_COR, rotulos$raca),
  car_int_lbl = etiquetar(CAR_INT, rotulos$car_int),
  complex_lbl = etiquetar(COMPLEX, rotulos$complex),
  espec_lbl = etiquetar(ESPEC, rotulos$espec),
  obito_lbl = etiquetar(MORTE, rotulos$morte)
)]

# ---------------------------------------------------------------------------
# Depuración
# ---------------------------------------------------------------------------
n0 <- nrow(datos)
datos <- datos[!is.na(val_tot) & val_tot > 0]
n1 <- nrow(datos)

# Una AIH puede repetirse en meses de competencia consecutivos; se conserva el
# registro de mayor valor y, en empate, el de salida más tardía.
setorder(datos, N_AIH, -val_tot, -dt_saida)
datos <- unique(datos, by = "N_AIH")
n2 <- nrow(datos)

datos[, `:=`(
  ano = as.integer(ano),
  mes = as.integer(mes),
  cnes = fifelse(is.na(cnes) | cnes == "", cgc_hosp, cnes)
)]

write.csv(data.table(registros_c50 = n0, valor_positivo = n1, unicos_aih = n2),
          ruta_datos("procesado", "depuracion.csv"), row.names = FALSE)
message(sprintf("Registros C50: %d; con valor positivo: %d; únicos por AIH: %d",
                n0, n1, n2))
saveRDS(datos, ruta_datos("procesado", "c50.rds"))
message("Guardado data/procesado/c50.rds")
