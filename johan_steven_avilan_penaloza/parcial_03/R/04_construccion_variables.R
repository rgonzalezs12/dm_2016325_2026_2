# =============================================================================
# 04_construccion_variables.R
# Decodificación de variables categóricas, variables derivadas e integración
# de fuentes externas (CNES e IBGE).
#
# Entrada : data/procesados/s82_limpio.rds
# Salida  : data/procesados/s82_variables.rds
# =============================================================================

source("R/00_setup.R")

dt   <- readRDS(file.path(DIR_PROC, "s82_limpio.rds"))
col  <- function(v) if (v %in% names(dt)) dt[[v]] else rep(NA_character_, nrow(dt))

# ---- Diagnóstico principal (subcategoría CIE-10) ------------------------------
SUBCAT_S82 <- c(
  S820 = "S82.0 Rótula",
  S821 = "S82.1 Epífisis superior de la tibia",
  S822 = "S82.2 Diáfisis de la tibia",
  S823 = "S82.3 Epífisis inferior de la tibia",
  S824 = "S82.4 Peroné solamente",
  S825 = "S82.5 Maléolo interno",
  S826 = "S82.6 Maléolo externo",
  S827 = "S82.7 Fracturas múltiples de la pierna",
  S828 = "S82.8 Otras partes de la pierna (bi/trimaleolar)",
  S829 = "S82.9 Pierna, parte no especificada"
)
dt[, subcategoria := fcoalesce(unname(SUBCAT_S82[DIAG_PRINC]), "S82 sin subcategoría")]

# ---- Paciente -----------------------------------------------------------------
dt[, sexo := fcase(SEXO == "1", "Masculino",
                   SEXO %in% c("2", "3"), "Femenino",
                   default = "Ignorado")]

dt[, raza := fcase(RACA_COR == "01", "Blanca",  RACA_COR == "02", "Negra",
                   RACA_COR == "03", "Parda",   RACA_COR == "04", "Amarilla",
                   RACA_COR == "05", "Indígena", default = "Sin información")]

dt[, grupo_edad := cut(edad_anios, c(-Inf, 14, 29, 44, 59, 74, Inf),
                       labels = c("0-14", "15-29", "30-44", "45-59", "60-74", "75+"))]

dt[, fuera_municipio := as.integer(MUNIC_RES != MUNIC_MOV)]
dt[, fuera_uf        := as.integer(substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2))]

# ---- Hospital y territorio ----------------------------------------------------
UF_COD <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
            "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
            "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
            "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
            "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
            "52" = "GO", "53" = "DF")
REGION <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste", "4" = "Sur",
            "5" = "Centro-Oeste")

dt[, uf_hosp := fcoalesce(unname(UF_COD[substr(MUNIC_MOV, 1, 2)]), UF_ARQ)]
dt[, region  := unname(REGION[substr(MUNIC_MOV, 1, 1)])]

# Naturaleza jurídica (primer dígito de NAT_JUR, tabla CONCLA)
dt[, naturaleza := fcase(substr(col("NAT_JUR"), 1, 1) == "1", "Pública",
                         substr(col("NAT_JUR"), 1, 1) == "2", "Privada empresarial",
                         substr(col("NAT_JUR"), 1, 1) == "3", "Sin fines de lucro (filantrópica)",
                         default = "Otra / sin dato")]
dt[, gestion := fcase(col("GESTAO") %in% c("E", "1"), "Estatal",
                      col("GESTAO") %in% c("M", "2"), "Municipal",
                      default = "Otra / sin dato")]

# ---- Internación --------------------------------------------------------------
dt[, caracter := fcase(
  CAR_INT == "01", "Electiva",
  CAR_INT == "02", "Urgencia",
  CAR_INT %in% c("03", "04"), "Accidente de trabajo / trayecto",
  CAR_INT == "05", "Accidente de tránsito",
  CAR_INT == "06", "Otras lesiones (agentes químicos/físicos)",
  default = "Sin dato")]

dt[, especialidad := fcase(
  ESPEC == "01", "Quirúrgica", ESPEC == "03", "Clínica",
  ESPEC == "07", "Pediátrica", ESPEC == "02", "Obstétrica",
  default = "Otras")]

dt[, complejidad := fcase(col("COMPLEX") == "02", "Media",
                          col("COMPLEX") == "03", "Alta", default = "Otra / sin dato")]
dt[, financiacion := fcase(col("FINANC") == "04", "FAEC",
                           col("FINANC") == "06", "MAC",
                           default = "Otra / sin dato")]

# Procedimiento realizado (SIGTAP: GG SS FF PPP D)
dt[, proc_grupo    := substr(PROC_REA, 1, 2)]
dt[, proc_subgrupo := substr(PROC_REA, 1, 4)]
dt[, proc_forma    := substr(PROC_REA, 1, 6)]
dt[, cirugia       := as.integer(proc_grupo == "04")]
dt[, proc_cambio   := as.integer(PROC_SOLIC != PROC_REA)]
SUBGRUPO <- c("0408" = "Cirugía del sistema osteomuscular",
              "0415" = "Otras cirugías (múltiples / politraumatizado)",
              "0303" = "Tratamientos clínicos",
              "0308" = "Tratamiento de lesiones por causas externas")
dt[, proc_subgrupo_desc := fcoalesce(unname(SUBGRUPO[proc_subgrupo]),
                                     paste("Subgrupo", proc_subgrupo))]
dt[, proc_rea := agrupar_raros(PROC_REA, min_n = 30, otros = "Otros")]

# Estancia y UCI
dt[, dias_perm := DIAS_PERM]
# Diarias pagadas: cantidad (no dinero) de diarias que cubre la AIH
dt[, diarias_pagadas := fcoalesce(col("QT_DIARIAS") |> as.numeric(), DIAS_PERM)]
dt[, uci_dias  := fcoalesce(col("UTI_MES_TO") |> as.numeric(), 0)]
dt[, uci_intermedia_dias := fcoalesce(col("UTI_INT_TO") |> as.numeric(), 0)]
dt[, uso_uci   := as.integer(uci_dias > 0 |
                             !(fcoalesce(col("MARCA_UTI"), "00") %in% c("00", "0")))]
# Tipo de UCI (MARCA_UTI): 74-76 adulto, 77-79 infantil, 80-82 neonatal, 85-86 coronaria
dt[, tipo_uci := fcase(
  fcoalesce(col("MARCA_UTI"), "00") %in% c("00", "0"), "Sin UCI",
  col("MARCA_UTI") %in% c("74", "75", "76"), paste("UCI adulto", col("MARCA_UTI")),
  col("MARCA_UTI") %in% c("85", "86"), "UCI coronaria",
  default = "Otra UCI")]
dt[, diarias_acomp := fcoalesce(col("DIAR_ACOM") |> as.numeric(), 0)]

# Desenlace (COBRANCA, motivo de salida: primer dígito)
dt[, desenlace := fcase(
  substr(COBRANCA, 1, 1) == "1", "Alta",
  substr(COBRANCA, 1, 1) == "2", "Permanencia",
  substr(COBRANCA, 1, 1) == "3", "Transferencia",
  substr(COBRANCA, 1, 1) == "4", "Óbito",
  default = "Otro")]
dt[, obito := as.integer(fcoalesce(col("MORTE") == "1", FALSE) | desenlace == "Óbito")]

# Fechas
dt[, anio_inter := year(DT_INTER)]
dt[, mes_inter  := month(DT_INTER)]
dt[, dia_semana := factor(wday(DT_INTER), 1:7,
                          c("Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb"))]
dt[, fin_semana := as.integer(wday(DT_INTER) %in% c(1, 7))]
dt[, competencia := sprintf("%d-%02d", ANO_ARQ, MES_ARQ)]

# ---- Diagnósticos secundarios ---------------------------------------------------
cols_sec <- intersect(c(paste0("DIAGSEC", 1:9), "DIAG_SECUN", "CID_ASSO"), names(dt))
sec <- as.matrix(dt[, ..cols_sec])
sec[is.na(sec) | sec %in% c("0000", "")] <- NA

dt[, n_diag_sec := rowSums(!is.na(sec[, intersect(paste0("DIAGSEC", 1:9), cols_sec), drop = FALSE]))]

capitulo_cie <- function(cod) {
  l <- substr(cod, 1, 1); n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  fcase(l %in% c("A", "B"), "I Infecciosas",
        l == "C" | (l == "D" & n <= 48), "II Neoplasias",
        l == "E", "IV Endocrinas", l == "F", "V Mentales", l == "G", "VI Nervioso",
        l == "I", "IX Circulatorio", l == "J", "X Respiratorio", l == "K", "XI Digestivo",
        l == "L", "XII Piel", l == "M", "XIII Osteomuscular", l == "N", "XIV Genitourinario",
        l %in% c("S", "T"), "XIX Traumatismos", l %in% c("V", "W", "X", "Y"), "XX Causas externas",
        l == "Z", "XXI Factores de salud", !is.na(l), "Otros capítulos",
        default = "Sin diagnóstico secundario")
}
dt[, diag_sec_capitulo := capitulo_cie(fcoalesce(col("DIAGSEC1"), col("DIAG_SECUN")))]

# Mecanismo del trauma: primer código de causa externa (V01-Y98) registrado
causa_ext <- apply(sec, 1, function(r) {
  x <- r[!is.na(r) & substr(r, 1, 1) %in% c("V", "W", "X", "Y")]
  if (length(x)) x[1] else NA_character_
})
ce_l <- substr(causa_ext, 1, 1); ce_n <- suppressWarnings(as.integer(substr(causa_ext, 2, 3)))
dt[, mecanismo := fcase(
  is.na(causa_ext), "No registrado",
  ce_l == "V", "Accidente de transporte",
  ce_l == "W" & ce_n <= 19, "Caída",
  ce_l == "X" & ce_n >= 85 | ce_l == "Y" & ce_n <= 9, "Agresión",
  default = "Otra causa externa")]

# Otro traumatismo (S/T) además de la fractura de pierna: proxy de politrauma
otro_trauma <- apply(sec, 1, function(r) any(substr(r, 1, 1) %in% c("S", "T") &
                                               substr(r, 1, 3) != "S82", na.rm = TRUE))
dt[, politrauma := as.integer(otro_trauma)]

# ---- Detalle de procedimientos y materiales (SIH-SP) ------------------------------
# Solo CANTIDADES y CÓDIGOS, nunca valores en reales. Grupos SIGTAP:
#   04 = procedimientos quirúrgicos; 07 = órtesis, prótesis y materiales
#   especiales (OPME: placas, tornillos, clavos, fijadores).
archivos_sp <- list.files(file.path("data", "raw_sp_s82"), pattern = "^SP_.*\\.rds$",
                          full.names = TRUE)
if (length(archivos_sp) > 0) {
  sp <- rbindlist(lapply(archivos_sp, readRDS), fill = TRUE)
  sp[, `:=`(N_AIH = trimws(SP_NAIH), cod = trimws(SP_ATOPROF),
            qtd = fcoalesce(suppressWarnings(as.numeric(SP_QTD_ATO)), 1))]
  sp_aih <- sp[, .(
    n_proc_sp     = uniqueN(cod),                               # procedimientos/actos distintos
    n_cirugias_sp = uniqueN(cod[startsWith(cod, "04")]),        # cirugías distintas
    n_opme        = sum(qtd[startsWith(cod, "07")]),            # unidades de material
    n_tipos_opme  = uniqueN(cod[startsWith(cod, "07")]),        # tipos de material
    opme_principal = { o <- cod[startsWith(cod, "07")]; q <- qtd[startsWith(cod, "07")]
                       if (length(o)) o[which.max(q)] else "Sin OPME" }
  ), by = N_AIH]
  dt <- merge(dt, sp_aih, by = "N_AIH", all.x = TRUE, sort = FALSE)
  # AIH sin filas en SP pero cuyo archivo SP sí se descargó: cero materiales.
  # Si el archivo SP de su UF-mes no existe, se deja NA (faltante).
  sp_ok <- sub("^SP_(.*)\\.rds$", "\\1", basename(archivos_sp))       # "UF_AAAAMM"
  dt[, sp_disponible := sprintf("%s_%d%02d", UF_ARQ, ANO_ARQ, MES_ARQ) %in% sp_ok]
  dt[is.na(n_proc_sp) & sp_disponible,
     `:=`(n_proc_sp = 0, n_cirugias_sp = 0, n_opme = 0, n_tipos_opme = 0,
          opme_principal = "Sin OPME")]
  dt[, opme_principal := agrupar_raros(opme_principal, min_n = 30, otros = "Otro OPME")]
  dt[, con_sp := N_AIH %in% sp_aih$N_AIH]
  rm(sp, sp_aih)
} else {
  dt[, c("n_proc_sp", "n_cirugias_sp", "n_opme", "n_tipos_opme") := NA_real_]
  dt[, `:=`(opme_principal = NA_character_, con_sp = FALSE)]
}

# ---- Fuentes externas -----------------------------------------------------------
f_camas <- file.path(DIR_EXT, "cnes_camas.rds")
f_estab <- file.path(DIR_EXT, "cnes_estab.rds")
f_pob   <- file.path(DIR_EXT, "ibge_poblacion.rds")

if (file.exists(f_camas)) {
  dt <- merge(dt, readRDS(f_camas), by = "CNES", all.x = TRUE, sort = FALSE)
} else dt[, c("camas_total", "camas_sus", "camas_uci") := NA_real_]

if (file.exists(f_estab)) {
  dt <- merge(dt, readRDS(f_estab), by = "CNES", all.x = TRUE, sort = FALSE)
  dt[, tipo_estab := fcase(TP_UNID == "05", "Hospital general",
                           TP_UNID == "07", "Hospital especializado",
                           TP_UNID == "15", "Unidad mixta",
                           TP_UNID == "62", "Hospital día",
                           default = "Otro / sin dato")]
} else dt[, tipo_estab := "Otro / sin dato"]

if (file.exists(f_pob)) {
  pob <- readRDS(f_pob)[, .(cod_mun6, poblacion)]
  dt <- merge(dt, setnames(copy(pob), c("MUNIC_MOV", "pob_mun_hosp")),
              by = "MUNIC_MOV", all.x = TRUE, sort = FALSE)
  dt <- merge(dt, setnames(copy(pob), c("MUNIC_RES", "pob_mun_res")),
              by = "MUNIC_RES", all.x = TRUE, sort = FALSE)
} else dt[, c("pob_mun_hosp", "pob_mun_res") := NA_real_]

# Volumen del hospital: internaciones S82 en el periodo (no usa el costo)
dt[, volumen_hosp := .N, by = CNES]
dt[, pct_cirugia_hosp := mean(cirugia, na.rm = TRUE), by = CNES]

resumen_ext <- list(
  pct_con_sp    = dt[, round(100 * mean(con_sp), 1)],
  pct_con_camas = dt[, round(100 * mean(!is.na(camas_total)), 1)],
  pct_con_pob   = dt[, round(100 * mean(!is.na(pob_mun_hosp)), 1)],
  fuente_pob    = if (file.exists(f_pob)) attr(readRDS(f_pob), "fuente") else NA
)
saveRDS(resumen_ext, file.path(DIR_OUT, "resumen_fuentes_externas.rds"))

saveRDS(dt, file.path(DIR_PROC, "s82_variables.rds"))
message("Variables construidas: ", ncol(dt), " columnas.")
