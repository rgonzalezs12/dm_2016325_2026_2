# =============================================================================
# 01b_fuentes_adicionales.R — Características del hospital (CNES) y del
# municipio (IBGE)
# -----------------------------------------------------------------------------
# - CNES-LT (camas) de junio de 2025, mitad del periodo de estudio: total de
#   camas existentes y camas SUS por establecimiento, y camas de UCI
#   (TP_LEITO = 3 "complementar" con CODLEITO de tipo UTI).
# - CNES-ST (establecimientos) de junio de 2025: tipo de unidad (TP_UNID),
#   esfera administrativa y naturaleza jurídica.
# - IBGE, Censo 2022: población residente por municipio (tabla SIDRA 4709).
#
# Uso:  Rscript R/01b_fuentes_adicionales.R     (desde la carpeta parcial 3 JSosa/)
# =============================================================================

suppressPackageStartupMessages({
  library(microdatasus)
  library(data.table)
  library(jsonlite)
})
options(timeout = 900)

UFS <- c("AC","AL","AM","AP","BA","CE","DF","ES","GO","MA","MG","MS","MT",
         "PA","PB","PE","PI","PR","RJ","RN","RO","RR","RS","SC","SE","SP","TO")
dir.create("data/aux", recursive = TRUE, showWarnings = FALSE)

# Códigos de cama de UCI en el CNES (adulto, pediátrica, neonatal, quemados,
# coronaria y UCI COVID-19)
COD_UCI <- c(51, 52, 61, 62, 63, 74:86, 92:96)

bajar <- function(sis, uf, ano = 2025, mes = 6, vars = NULL) {
  for (i in 1:4) {
    r <- tryCatch(suppressMessages(
      fetch_datasus(ano, mes, ano, mes, uf = uf, information_system = sis,
                    vars = vars, timeout = 900, quiet = TRUE)),
      error = function(e) NULL)
    if (!is.null(r) && nrow(r) > 0) return(as.data.table(r))
    Sys.sleep(10 * i)
  }
  warning("No se pudo descargar ", sis, " ", uf); NULL
}

# --- CNES-LT: camas ----------------------------------------------------------
f_lt <- "data/aux/cnes_camas.rds"
if (!file.exists(f_lt)) {
  lt <- rbindlist(lapply(UFS, function(uf) {
    cat("CNES-LT", uf, "\n")
    d <- bajar("CNES-LT", uf, vars = c("CNES", "TP_LEITO", "CODLEITO",
                                       "QT_EXIST", "QT_SUS"))
    if (is.null(d)) return(NULL)
    d[, `:=`(QT_EXIST = as.numeric(QT_EXIST), QT_SUS = as.numeric(QT_SUS),
             CODLEITO = as.numeric(CODLEITO))]
    d[, .(camas_total = sum(QT_EXIST, na.rm = TRUE),
          camas_sus   = sum(QT_SUS, na.rm = TRUE),
          camas_uci   = sum(QT_EXIST[CODLEITO %in% COD_UCI], na.rm = TRUE)),
      by = CNES]
  }))
  lt <- lt[, lapply(.SD, sum), by = CNES]
  saveRDS(lt, f_lt)
}

# --- CNES-ST: establecimientos -----------------------------------------------
f_st <- "data/aux/cnes_establecimientos.rds"
if (!file.exists(f_st)) {
  st <- rbindlist(lapply(UFS, function(uf) {
    cat("CNES-ST", uf, "\n")
    d <- bajar("CNES-ST", uf, vars = c("CNES", "CODUFMUN", "TP_UNID",
                                       "ESFERA_A", "NAT_JUR", "TPGESTAO"))
    d
  }), fill = TRUE)
  st <- unique(st, by = "CNES")
  saveRDS(st, f_st)
}

# --- IBGE: población municipal (Censo 2022) ----------------------------------
f_pop <- "data/aux/ibge_poblacion_2022.rds"
if (!file.exists(f_pop)) {
  url <- paste0("https://servicodados.ibge.gov.br/api/v3/agregados/4709/",
                "periodos/2022/variaveis/93?localidades=N6%5Ball%5D")
  js <- fromJSON(url, simplifyVector = FALSE)
  series <- js[[1]]$resultados[[1]]$series
  pop <- rbindlist(lapply(series, function(s)
    data.table(cod_mun7 = s$localidade$id,
               nombre_mun = s$localidade$nome,
               poblacion = as.numeric(s$serie[["2022"]]))))
  # El SIH usa el código de municipio de 6 dígitos (sin dígito verificador)
  pop[, cod_mun6 := substr(cod_mun7, 1, 6)]
  saveRDS(pop, f_pop)
}

cat("Fuentes adicionales listas.\n")
