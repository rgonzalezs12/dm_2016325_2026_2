# =============================================================================
# 01_descarga.R
# Taller 3 - Minería de Datos (2016325)
#
# Descarga el SIH-RD (AIH reducida) de DATASUS para las 27 UF de Brasil,
# de enero de 2024 a diciembre de 2025 (648 archivos), con microdatasus.
# De cada archivo conserva solo las internaciones por ACV
# (DIAG_PRINC en I60-I64) y guarda un .rds por UF-mes en data/sih_acv/.
#
# - Reanudable: si se interrumpe, al volver a ejecutarlo omite los archivos
#   que ya existen y reintenta los que fallaron.
# - Registra en data/log_descarga.csv el total de filas de cada archivo
#   (para verificar los 27 estados x 24 meses) y cuántas son ACV.
# - Los datos NO se suben al repositorio (data/ está en .gitignore).
#
# Ejecutar con el directorio de trabajo en taller_3/:
#   Rscript R/01_descarga.R
# =============================================================================

options(timeout = 1200)  # el FTP de DATASUS es lento; 20 min por archivo

if (!requireNamespace("microdatasus", quietly = TRUE)) {
  stop("Falta microdatasus. Instálelo con: ",
       "remotes::install_github('rfsaldanha/microdatasus')")
}
library(microdatasus)

# --- Parámetros ---------------------------------------------------------------
UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
         "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
         "RS", "SC", "SE", "SP", "TO")
ANOS  <- 2024:2025
MESES <- 1:12
CID_ACV <- c("I60", "I61", "I62", "I63", "I64")  # CIE-10: enfermedad cerebrovascular aguda
INTENTOS <- 3

dir_datos   <- file.path("data", "sih_acv")
archivo_log <- file.path("data", "log_descarga.csv")
dir.create(dir_datos, recursive = TRUE, showWarnings = FALSE)

# --- Funciones ----------------------------------------------------------------
registrar <- function(uf, ano, mes, n_total, n_acv, n_columnas, estado,
                      segundos, mensaje = "") {
  fila <- data.frame(
    uf = uf, ano = ano, mes = mes,
    n_total = n_total, n_acv = n_acv, n_columnas = n_columnas,
    estado = estado, segundos = round(as.numeric(segundos)),
    fecha = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    mensaje = gsub("[\r\n,\"]", " ", mensaje)
  )
  existe <- file.exists(archivo_log)
  write.table(fila, archivo_log, sep = ",", row.names = FALSE,
              col.names = !existe, append = existe)
}

descargar_uf_mes <- function(uf, ano, mes) {
  destino <- file.path(dir_datos, sprintf("RD%s%04d%02d.rds", uf, ano, mes))
  if (file.exists(destino)) return("existente")

  for (i in seq_len(INTENTOS)) {
    inicio <- Sys.time()
    res <- tryCatch(
      fetch_datasus(year_start = ano, month_start = mes,
                    year_end = ano, month_end = mes,
                    uf = uf, information_system = "SIH-RD"),
      error = function(e) e
    )
    segundos <- difftime(Sys.time(), inicio, units = "secs")

    if (!inherits(res, "error") && is.data.frame(res) && nrow(res) > 0) {
      res <- as.data.frame(res)  # por si microdatasus devuelve tibble o data.table
      acv <- res[substr(res$DIAG_PRINC, 1, 3) %in% CID_ACV, , drop = FALSE]
      saveRDS(acv, destino)
      registrar(uf, ano, mes, nrow(res), nrow(acv), ncol(res),
                "completo", segundos)
      rm(res, acv); gc(verbose = FALSE)
      return("completo")
    }

    msg <- if (inherits(res, "error")) conditionMessage(res) else "0 filas"
    message(sprintf("  intento %d/%d fallido (%s)", i, INTENTOS, msg))
    if (i == INTENTOS) {
      registrar(uf, ano, mes, NA, NA, NA, "fallido", segundos, msg)
      return("fallido")
    }
    Sys.sleep(30 * i)  # espera creciente antes de reintentar
  }
}

# --- Ejecución ----------------------------------------------------------------
tareas <- expand.grid(mes = MESES, ano = ANOS, uf = UFS,
                      stringsAsFactors = FALSE)
cat(sprintf("Inicio: %s | %d archivos por revisar\n",
            format(Sys.time()), nrow(tareas)))

for (k in seq_len(nrow(tareas))) {
  t <- tareas[k, ]
  cat(sprintf("[%3d/%d] %s %d-%02d ... ", k, nrow(tareas), t$uf, t$ano, t$mes))
  estado <- descargar_uf_mes(t$uf, t$ano, t$mes)
  cat(estado, "\n")
}

# --- Resumen ------------------------------------------------------------------
esperados  <- sprintf("RD%s%04d%02d.rds", tareas$uf, tareas$ano, tareas$mes)
presentes  <- esperados %in% list.files(dir_datos)
cat(sprintf("\nFin: %s | %d de %d archivos presentes\n",
            format(Sys.time()), sum(presentes), length(esperados)))
if (any(!presentes)) {
  cat("Faltan (vuelva a ejecutar el script para reintentarlos):\n")
  print(esperados[!presentes])
}
