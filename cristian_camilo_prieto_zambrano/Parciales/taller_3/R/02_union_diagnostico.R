# =============================================================================
# 02_union_diagnostico.R
# Taller 3 - Minería de Datos (2016325)
#
# 1. Verifica con el log que estén los 27 estados x 24 meses.
# 2. Une los 648 archivos de data/sih_acv/ en una sola tabla (todo como texto;
#    los tipos se asignan en la limpieza) y la guarda en data/acv_crudo.rds.
# 3. Hace un primer diagnóstico de calidad: perfil de columnas (vacías,
#    constantes, n.º de valores distintos), N_AIH repetidos, edad, fechas
#    y VAL_TOT. No modifica ni elimina nada: solo describe.
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   source("R/02_union_diagnostico.R")
# =============================================================================

library(dplyr)

dir_datos <- file.path("data", "sih_acv")

# --- 1. Completitud según el log ----------------------------------------------
log_desc <- read.csv(file.path("data", "log_descarga.csv"))
log_ok <- log_desc |>
  filter(estado == "completo") |>
  distinct(uf, ano, mes, .keep_all = TRUE)

cat("\n== Completitud ==\n")
cat("Archivos completos:", nrow(log_ok), "de 648\n")
cat("UF distintas:", n_distinct(log_ok$uf),
    "| meses distintos:", n_distinct(paste(log_ok$ano, log_ok$mes)), "\n")
cat("Archivos con 0 filas totales:", sum(log_ok$n_total == 0), "\n")
cat("Internaciones totales SIH-RD (todas las causas):",
    format(sum(log_ok$n_total), big.mark = ".", decimal.mark = ","), "\n")
cat("Internaciones con DIAG_PRINC I60-I64:",
    format(sum(log_ok$n_acv), big.mark = ".", decimal.mark = ","), "\n")
cat("N.º de columnas por archivo:\n")
print(table(log_ok$n_columnas))

# --- 2. Unión -----------------------------------------------------------------
archivos <- list.files(dir_datos, pattern = "\\.rds$", full.names = TRUE)
lista <- lapply(archivos, function(f) {
  d <- as.data.frame(readRDS(f))
  d[] <- lapply(d, as.character)          # evita conflictos de tipo al unir
  d$ARCHIVO <- sub("\\.rds$", "", basename(f))  # p. ej. RDAC202401
  d
})
acv <- bind_rows(lista)                   # columnas ausentes quedan como NA
rm(lista); gc(verbose = FALSE)

# Codificación: algunos campos de texto (p. ej. justificaciones) vienen en
# latin1. Se convierten a UTF-8 solo los valores que no son UTF-8 válido.
n_recodificados <- 0
for (v in names(acv)) {
  malos <- !is.na(acv[[v]]) & !validUTF8(acv[[v]])
  if (any(malos)) {
    acv[[v]][malos] <- iconv(acv[[v]][malos], from = "latin1", to = "UTF-8")
    n_recodificados <- n_recodificados + sum(malos)
    cat("Recodificados a UTF-8 en", v, ":", sum(malos), "valores\n")
  }
}

acv$UF_ARCHIVO  <- substr(acv$ARCHIVO, 3, 4)
acv$ANO_ARCHIVO <- as.integer(substr(acv$ARCHIVO, 5, 8))
acv$MES_ARCHIVO <- as.integer(substr(acv$ARCHIVO, 9, 10))

saveRDS(acv, file.path("data", "acv_crudo.rds"))
cat("\n== Unión ==\n")
cat("Filas:", format(nrow(acv), big.mark = ".", decimal.mark = ","), "| columnas:", ncol(acv), "\n")
print(table(acv$ANO_ARCHIVO))

# --- 3. Perfil de columnas ----------------------------------------------------
vacio <- function(x) is.na(x) | trimws(x) == ""
perfil <- data.frame(
  variable    = names(acv),
  pct_vacio   = sapply(acv, function(x) round(100 * mean(vacio(x)), 2)),
  n_distintos = sapply(acv, function(x) length(unique(x[!vacio(x)]))),
  ejemplo     = sapply(acv, function(x) {
    v <- unique(x[!vacio(x)]); paste(head(v, 3), collapse = " | ")
  }),
  row.names = NULL
)
perfil$tipo_problema <- with(perfil, ifelse(
  pct_vacio == 100, "vacía",
  ifelse(n_distintos == 1, "constante",
  ifelse(n_distintos > 0.9 * nrow(acv), "casi única (¿identificador?)", ""))))
perfil$pct_ceros <- sapply(acv, function(x) round(100 * mean(trimws(x) %in% c("0", "00", "0.00")), 2))

write.csv(perfil, file.path("data", "perfil_columnas.csv"), row.names = FALSE)
cat("\n== Columnas vacías, constantes o casi únicas ==\n")
print(perfil[perfil$tipo_problema != "", c("variable", "pct_vacio",
                                           "n_distintos", "tipo_problema")],
      row.names = FALSE)

# --- 4. Chequeos puntuales ----------------------------------------------------
cat("\n== N_AIH repetidos ==\n")
rep_aih <- acv |> count(N_AIH) |> filter(n > 1)
cat("N_AIH con más de un registro:", nrow(rep_aih),
    "| registros involucrados:", sum(rep_aih$n), "\n")
cat("Tipo de AIH (IDENT):\n"); print(table(acv$IDENT, useNA = "ifany"))

cat("\n== Edad ==\n")
cat("COD_IDADE:\n"); print(table(acv$COD_IDADE, useNA = "ifany"))

cat("\n== Fechas y permanencia ==\n")
dt_inter <- as.Date(acv$DT_INTER, "%Y%m%d")
dt_saida <- as.Date(acv$DT_SAIDA, "%Y%m%d")
dias_calc <- as.numeric(dt_saida - dt_inter)
dias_perm <- as.numeric(acv$DIAS_PERM)
cat("Fechas de internación no válidas:", sum(is.na(dt_inter)), "\n")
cat("Salida antes de la internación:", sum(dias_calc < 0, na.rm = TRUE), "\n")
cat("DIAS_PERM == DT_SAIDA - DT_INTER:",
    round(100 * mean(dias_calc == dias_perm, na.rm = TRUE), 2), "%\n")
cat("Rango de DT_INTER:", format(range(dt_inter, na.rm = TRUE)), "\n")

cat("\n== VAL_TOT ==\n")
val <- as.numeric(acv$VAL_TOT)
print(summary(val))
cat("Nulos o cero:", sum(is.na(val) | val == 0), "\n")
print(quantile(val, c(.01, .05, .5, .95, .99, .999), na.rm = TRUE))

cat("\n== Diagnóstico principal (3 caracteres) ==\n")
print(table(substr(acv$DIAG_PRINC, 1, 3)))
