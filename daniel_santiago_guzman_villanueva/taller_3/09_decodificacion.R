# 09_decodificacion.R
# 1) Lista las columnas con texto UTF-8 inválido


library(dplyr)
library(microdatasus)

dir.create("salidas/tablas", recursive = TRUE, showWarnings = FALSE)
raw <- readRDS("datos/sih_f30_f39.rds")

# ---- 1) Columnas con UTF-8 inválido -----------------------------------------
inval <- names(raw)[vapply(
  raw,
  function(x) is.character(x) && any(!validUTF8(x), na.rm = TRUE),
  logical(1)
)]
cat("\nColumnas con texto inválido (", length(inval), "):\n", sep = "")
print(inval)
writeLines(inval, "salidas/tablas/columnas_utf8_invalido.txt")

# Se convierten de latin1 a UTF-8 para que process_sih() no falle
for (v in inval) {
  x   <- raw[[v]]
  bad <- !is.na(x) & !validUTF8(x)
  x[bad] <- iconv(x[bad], from = "latin1", to = "UTF-8")
  raw[[v]] <- x
}

# ---- 2) Decodificación con process_sih() ------------------------------------
extra <- intersect(c("uf_archivo", "anio_archivo", "mes_archivo"), names(raw))
proc  <- process_sih(raw[, setdiff(names(raw), extra)], municipality_data = FALSE)
stopifnot(nrow(proc) == nrow(raw))   # mismas filas, mismo orden

decod <- function(v) {
  tibble(codigo = raw[[v]], etiqueta = as.character(proc[[v]])) |>
    count(codigo, etiqueta, name = "n", sort = TRUE) |>
    mutate(pct = round(100 * n / sum(n), 2))
}

for (v in c("ESPEC", "COBRANCA", "NAT_JUR", "GESTAO")) {
  t <- decod(v)
  cat("\n==", v, "==\n")
  print(head(t, 25), n = 25)
  write.csv(t, file.path("salidas/tablas", paste0("decod_", v, ".csv")),
            row.names = FALSE)
}

