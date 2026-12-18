source("texto.R")

ruta <- "datos_procesados/atributos_texto_t4.csv"
if (!file.exists(ruta)) stop("Ejecuta primero source('05_atributos_t4.R')")
if (!file.exists("datos_procesados/indice_buscador_t4.rds")) stop("Ejecuta primero source('03_buscador_t4.R')")

atributos <- read.csv(ruta, stringsAsFactors = FALSE, fileEncoding = "UTF-8")
modelo <- readRDS("datos_procesados/indice_buscador_t4.rds")
umbral <- 0.35
propuestos <- crear_pares_t4(modelo, atributos, umbral)
if (!nrow(propuestos)) stop("No se obtuvieron propuestas; revisa los atributos extraídos")

dir.create("datos_procesados", showWarnings = FALSE)
write.csv(propuestos, "datos_procesados/emparejamientos_propuestos_t4.csv", row.names = FALSE, na = "")

base <- if (file.exists("comparador_precios_taller2.sqlite")) {
  "comparador_precios_taller2.sqlite"
} else {
  "comparador_precios.sqlite"
}
if (!file.exists(base)) stop("No se encontró la base SQLite")
con <- DBI::dbConnect(RSQLite::SQLite(), base, flags = RSQLite::SQLITE_RO)
referencia <- tryCatch(
  DBI::dbGetQuery(con, "SELECT comercio, sku, id_comun FROM productos WHERE comparable = 1 AND id_comun IS NOT NULL AND id_comun <> ''"),
  finally = DBI::dbDisconnect(con)
)

clave_par <- function(comercio_a, sku_a, comercio_b, sku_b) {
  a <- paste(comercio_a, sku_a, sep = "|")
  b <- paste(comercio_b, sku_b, sep = "|")
  ifelse(a < b, paste(a, b, sep = "||"), paste(b, a, sep = "||"))
}

grupos <- split(referencia, referencia$id_comun)
pares_ref <- do.call(rbind, lapply(grupos, function(g) {
  if (nrow(g) < 2L) return(NULL)
  p <- t(utils::combn(seq_len(nrow(g)), 2L))
  data.frame(clave = clave_par(g$comercio[p[, 1]], g$sku[p[, 1]],
                                g$comercio[p[, 2]], g$sku[p[, 2]]),
             referencia = g$id_comun[p[, 1]], stringsAsFactors = FALSE)
}))
if (is.null(pares_ref)) stop("No hay pares conocidos para evaluar")
claves_ref <- unique(pares_ref$clave)
claves_propuestas <- clave_par(propuestos$comercio_a, propuestos$sku_a,
                              propuestos$comercio_b, propuestos$sku_b)
propuestos$es_referencia <- claves_propuestas %in% claves_ref
aciertos <- sum(claves_ref %in% claves_propuestas)
no_detectados <- pares_ref[!pares_ref$clave %in% claves_propuestas, , drop = FALSE]
write.csv(no_detectados, "datos_procesados/pares_referencia_no_detectados_t4.csv", row.names = FALSE)

otros <- propuestos[!propuestos$es_referencia, , drop = FALSE]
if (nrow(otros)) {
  altos <- head(order(-otros$puntaje), 10L)
  cerca <- head(order(abs(otros$puntaje - umbral)), 10L)
  seleccion <- unique(c(altos, cerca))
  restantes <- setdiff(seq_len(nrow(otros)), seleccion)
  if (length(restantes) && length(seleccion) < 30L) {
    set.seed(2026)
    seleccion <- c(seleccion, sample(restantes, min(30L - length(seleccion), length(restantes))))
  }
  revision <- otros[seleccion, , drop = FALSE]
  revision$revision_manual <- ""
  revision$observacion <- ""
} else {
  revision <- otros
  revision$revision_manual <- character(0)
  revision$observacion <- character(0)
}
write.csv(revision, "datos_procesados/pares_para_revision_t4.csv", row.names = FALSE, na = "")

cat("\nEMPAREJAMIENTO AUTOMATICO\n")
cat("Anuncios analizados:", nrow(modelo$corpus), "\n")
cat("Pares propuestos:", nrow(propuestos), "\n")
cat("Pares positivos conocidos recuperados:", aciertos, "de", length(claves_ref), "\n")
cat("Recall sobre pares conocidos:", round(aciertos / length(claves_ref), 3), "\n")
cat("Pares fuera de la referencia para revisar:", nrow(revision), "\n")
cat("Aún no se puede calcular la precisión real sin la revisión manual.\n\n")
print(utils::head(propuestos[, c("nombre_a", "nombre_b", "puntaje", "estado")], 10), row.names = FALSE)
cat("\nArchivos guardados en datos_procesados/\n")
