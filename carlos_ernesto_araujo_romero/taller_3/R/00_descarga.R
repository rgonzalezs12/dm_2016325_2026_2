# Descarga de microdatos SIH-RD (Brasil, 2024-2025).
# Fuente: DATASUS, ftp://ftp.datasus.gov.br/dissemin/publicos/SIHSUS/200801_/Dados
# El servidor de este entorno solo alcanza el FTP de DATASUS (puerto 21); el
# puerto 443 hacia esa IP está bloqueado, por eso se descarga por FTP.
#
# Uso: desde taller_3/  ->  Rscript R/00_descarga.R
# Salida: data/raw/RD<UF><AA><MM>.dbc y data/raw/manifest.csv

ufs <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
         "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
         "RS", "SC", "SE", "SP", "TO")
anos <- 2024:2025
meses <- 1:12

base_url <- "ftp://ftp.datasus.gov.br/dissemin/publicos/SIHSUS/200801_/Dados"
destino <- "data/raw"
dir.create(destino, recursive = TRUE, showWarnings = FALSE)
options(timeout = 1800)

arquivo <- function(uf, ano, mes) {
  sprintf("RD%s%02d%02d.dbc", uf, ano %% 100, mes)
}

baixar <- function(uf, ano, mes) {
  nome <- arquivo(uf, ano, mes)
  saida <- file.path(destino, nome)
  if (file.exists(saida) && file.size(saida) > 1e5) {
    return(data.frame(uf = uf, ano = ano, mes = mes, arquivo = nome,
                      bytes = file.size(saida), estado = "ya_existia"))
  }
  url <- paste0(base_url, "/", nome)
  parcial <- paste0(saida, ".part")
  estado <- "falla"
  for (intento in 1:5) {
    ok <- tryCatch({
      utils::download.file(url, parcial, mode = "wb", method = "curl",
                           quiet = TRUE)
      TRUE
    }, error = function(e) FALSE, warning = function(w) FALSE)
    if (ok && file.exists(parcial) && file.size(parcial) > 1e5) {
      file.rename(parcial, saida)
      estado <- "ok"
      break
    }
    Sys.sleep(3 * intento)
  }
  if (file.exists(parcial)) unlink(parcial)
  data.frame(uf = uf, ano = ano, mes = mes, arquivo = nome,
             bytes = if (file.exists(saida)) file.size(saida) else NA_real_,
             estado = estado)
}

grade <- expand.grid(uf = ufs, ano = anos, mes = meses,
                     stringsAsFactors = FALSE)
grade <- grade[order(grade$uf, grade$ano, grade$mes), ]

message(sprintf("Descargando %d archivos con 20 conexiones...", nrow(grade)))
t0 <- Sys.time()
resultados <- parallel::mclapply(
  seq_len(nrow(grade)),
  function(i) baixar(grade$uf[i], grade$ano[i], grade$mes[i]),
  mc.cores = 20
)
manifiesto <- do.call(rbind, resultados)
manifiesto$mb <- round(manifiesto$bytes / 1e6, 2)
utils::write.csv(manifiesto, file.path(destino, "manifest.csv"),
                 row.names = FALSE)

message(sprintf("Listo en %.1f min: %d ok, %d fallas, %.2f GB",
                as.numeric(difftime(Sys.time(), t0, units = "mins")),
                sum(manifiesto$estado %in% c("ok", "ya_existia")),
                sum(manifiesto$estado == "falla"),
                sum(manifiesto$bytes, na.rm = TRUE) / 1e9))
if (any(manifiesto$estado == "falla")) {
  print(manifiesto[manifiesto$estado == "falla", c("uf", "ano", "mes")])
  quit(status = 1)
}
