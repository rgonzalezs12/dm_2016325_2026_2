carpeta <- "datos_procesados"
ruta_pares <- file.path(carpeta, "emparejamientos_propuestos_t4.csv")
ruta_revision <- file.path(carpeta, "pares_revisados_t4.csv")

if (!file.exists(ruta_pares)) stop("Primero ejecuta 07_emparejamiento_t4.R")
if (!file.exists(ruta_revision)) stop("Falta datos_procesados/pares_revisados_t4.csv")

propuestas <- read.csv(ruta_pares, stringsAsFactors = FALSE, fileEncoding = "UTF-8-BOM")
revision <- read.csv(ruta_revision, stringsAsFactors = FALSE, fileEncoding = "UTF-8-BOM")

columnas_pares <- c("comercio_a", "sku_a", "comercio_b", "sku_b", "puntaje")
if (!all(columnas_pares %in% names(propuestas))) stop("Faltan columnas en las propuestas")
if (!all(c(columnas_pares, "revision_manual") %in% names(revision))) {
  stop("Faltan columnas en el archivo revisado")
}

clave_par <- function(comercio_a, sku_a, comercio_b, sku_b) {
  a <- paste(comercio_a, sku_a, sep = "|")
  b <- paste(comercio_b, sku_b, sep = "|")
  ifelse(a < b, paste(a, b, sep = "||"), paste(b, a, sep = "||"))
}

propuestas$clave <- with(propuestas, clave_par(comercio_a, sku_a, comercio_b, sku_b))
revision$clave <- with(revision, clave_par(comercio_a, sku_a, comercio_b, sku_b))

if (anyDuplicated(propuestas$clave) || anyDuplicated(revision$clave)) {
  stop("Hay pares repetidos en la evaluacion")
}
if (!all(revision$clave %in% propuestas$clave)) {
  stop("La revision contiene pares que no estan en las propuestas")
}

revision$revision_manual <- as.integer(as.character(revision$revision_manual))
if (anyNA(revision$revision_manual) ||
    !all(revision$revision_manual %in% c(0L, 1L))) {
  stop("La columna revision_manual solo puede contener 0 o 1")
}

base <- if (file.exists("comparador_precios_taller2.sqlite")) {
  "comparador_precios_taller2.sqlite"
} else {
  "comparador_precios.sqlite"
}
if (!file.exists(base)) stop("No se encontro la base SQLite")

con <- DBI::dbConnect(RSQLite::SQLite(), base, flags = RSQLite::SQLITE_RO)
referencia <- tryCatch(
  DBI::dbGetQuery(con, paste(
    "SELECT comercio, sku, id_comun FROM productos",
    "WHERE comparable = 1 AND id_comun IS NOT NULL AND id_comun <> ''"
  )),
  finally = DBI::dbDisconnect(con)
)

grupos <- split(referencia, referencia$id_comun)
pares_conocidos <- do.call(rbind, lapply(grupos, function(g) {
  if (nrow(g) < 2L) return(NULL)
  combinaciones <- t(combn(seq_len(nrow(g)), 2L))
  data.frame(clave = clave_par(
    g$comercio[combinaciones[, 1]], g$sku[combinaciones[, 1]],
    g$comercio[combinaciones[, 2]], g$sku[combinaciones[, 2]]
  ))
}))
if (is.null(pares_conocidos)) stop("No se encontraron pares de referencia")

claves_conocidas <- unique(pares_conocidos$clave)
aciertos <- sum(claves_conocidas %in% propuestas$clave)
positivos <- sum(revision$revision_manual == 1L)
negativos <- sum(revision$revision_manual == 0L)
precision_muestra <- positivos / nrow(revision)
recall_conocidos <- aciertos / length(claves_conocidas)
f1_aproximado <- if (precision_muestra + recall_conocidos == 0) 0 else {
  2 * precision_muestra * recall_conocidos / (precision_muestra + recall_conocidos)
}

resumen <- data.frame(
  indicador = c("Pares propuestos", "Pares conocidos", "Conocidos recuperados",
                "Pares revisados", "Equivalentes en revision", "Distintos en revision",
                "Precision en revision", "Recall en conocidos", "F1 aproximado"),
  valor = c(nrow(propuestas), length(claves_conocidas), aciertos,
            nrow(revision), positivos, negativos,
            precision_muestra, recall_conocidos, f1_aproximado)
)

umbrales <- c(0.35, 0.40, 0.45, 0.50, 0.60, 0.70, 0.80, 0.90)
comparacion <- do.call(rbind, lapply(umbrales, function(umbral) {
  seleccion <- propuestas[propuestas$puntaje >= umbral, , drop = FALSE]
  revisados <- revision[revision$puntaje >= umbral, , drop = FALSE]
  p <- if (nrow(revisados)) mean(revisados$revision_manual) else NA_real_
  r <- sum(claves_conocidas %in% seleccion$clave) / length(claves_conocidas)
  f <- if (is.na(p) || p + r == 0) NA_real_ else 2 * p * r / (p + r)
  data.frame(umbral = umbral, propuestas = nrow(seleccion),
             revisados = nrow(revisados), precision_revision = p,
             recall_conocidos = r, f1_aproximado = f)
}))

write.csv(resumen, file.path(carpeta, "metricas_emparejamiento_t4.csv"), row.names = FALSE)
write.csv(comparacion, file.path(carpeta, "umbrales_emparejamiento_t4.csv"), row.names = FALSE)

cat("\nEVALUACION DEL EMPAREJAMIENTO\n")
cat("Pares propuestos:", nrow(propuestas), "\n")
cat("Pares revisados:", nrow(revision), "\n")
cat("Correctos en la revision:", positivos, "\n")
cat("Incorrectos en la revision:", negativos, "\n")
cat(sprintf("Precision en la revision: %.2f%%\n", 100 * precision_muestra))
cat(sprintf("Recall sobre pares conocidos: %.2f%% (%d de %d)\n",
            100 * recall_conocidos, aciertos, length(claves_conocidas)))
cat(sprintf("F1 aproximado: %.2f%%\n", 100 * f1_aproximado))
cat("Nota: precision y recall proceden de conjuntos de evaluacion distintos;\n")
cat("el F1 es orientativo, no una medida global validada.\n")
cat("La clasificacion de los 30 pares fue asistida y debe describirse como tal.\n\n")
print(comparacion, row.names = FALSE, digits = 3)
cat("\nArchivos guardados en datos_procesados/\n")
