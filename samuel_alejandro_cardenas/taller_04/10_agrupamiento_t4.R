ruta <- "datos_procesados/indice_buscador_t4.rds"
if (!file.exists(ruta)) stop("Primero ejecuta 03_buscador_t4.R")
if (!requireNamespace("Matrix", quietly = TRUE)) stop("Falta el paquete Matrix")

modelo <- readRDS(ruta)
corpus <- modelo$corpus
matriz <- modelo$palabras$matriz
vocabulario <- modelo$palabras$vocabulario

campos <- c("comercio", "sku", "nombre_original", "subcategoria_sitio", "ultimo_precio")
if (!all(campos %in% names(corpus))) stop("Faltan campos del corpus")
if (nrow(matriz) != nrow(corpus)) stop("El indice y el corpus no coinciden")
if (nrow(corpus) < 10) stop("El corpus es demasiado pequeno")

# LSA: la matriz TF-IDF permanece dispersa; se descompone su matriz de similitud.
similitud <- as.matrix(Matrix::tcrossprod(matriz))
similitud <- (similitud + t(similitud)) / 2
valores <- eigen(similitud, symmetric = TRUE)
utiles <- which(valores$values > 1e-8)
if (length(utiles) < 3) stop("No hay dimensiones suficientes para agrupar")
dimensiones <- min(15L, length(utiles))
columnas <- utiles[seq_len(dimensiones)]
coordenadas <- sweep(
  valores$vectors[, columnas, drop = FALSE], 2,
  sqrt(pmax(valores$values[columnas], 0)), `*`
)

# Silueta media sin paquetes adicionales.
distancias <- as.matrix(stats::dist(coordenadas))
silueta_media <- function(grupos, distancias) {
  etiquetas <- sort(unique(grupos))
  resultados <- numeric(length(grupos))
  for (i in seq_along(grupos)) {
    mismos <- which(grupos == grupos[i])
    mismos <- mismos[mismos != i]
    if (!length(mismos)) next
    a <- mean(distancias[i, mismos])
    otros <- etiquetas[etiquetas != grupos[i]]
    b <- min(vapply(otros, function(g) {
      mean(distancias[i, grupos == g])
    }, numeric(1)))
    if (max(a, b) > 0) resultados[i] <- (b - a) / max(a, b)
  }
  mean(resultados)
}

set.seed(20261212)
candidatos <- 3:min(8L, nrow(corpus) - 1L)
ajustes <- lapply(candidatos, function(k) {
  stats::kmeans(coordenadas, centers = k, nstart = 30, iter.max = 100)
})
reporte_k <- do.call(rbind, Map(function(k, ajuste) {
  data.frame(
    k = k,
    silueta = silueta_media(ajuste$cluster, distancias),
    grupo_menor = min(tabulate(ajuste$cluster, nbins = k)),
    grupo_mayor = max(tabulate(ajuste$cluster, nbins = k))
  )
}, candidatos, ajustes))

# Se prefieren soluciones sin grupos de menos de tres anuncios.
opciones <- which(reporte_k$grupo_menor >= 3)
if (!length(opciones)) opciones <- seq_len(nrow(reporte_k))
mejor <- opciones[which.max(reporte_k$silueta[opciones])]
k_final <- reporte_k$k[mejor]
ajuste_final <- ajustes[[mejor]]
grupos <- ajuste_final$cluster

# Los nombres se obtienen del texto; las subcategorias comerciales no entran al modelo.
resumen <- lapply(seq_len(k_final), function(g) {
  i <- which(grupos == g)
  j <- which(grupos != g)
  dentro <- as.numeric(Matrix::colMeans(matriz[i, , drop = FALSE]))
  fuera <- as.numeric(Matrix::colMeans(matriz[j, , drop = FALSE]))
  diferencias <- dentro - fuera
  terminos <- vocabulario[order(diferencias, decreasing = TRUE)]
  terminos <- terminos[nchar(terminos) >= 3 & !grepl("^[0-9.]+$", terminos)]
  destacados <- head(terminos, 5)
  nombre_grupo <- paste0("Grupo ", g, ": ", paste(head(destacados, 3), collapse = ", "))
  precios <- suppressWarnings(as.numeric(corpus$ultimo_precio[i]))
  precio_tipico <- if (any(is.finite(precios))) median(precios[is.finite(precios)]) else NA_real_
  data.frame(
    grupo = g,
    nombre = nombre_grupo,
    anuncios = length(i),
    terminos = paste(destacados, collapse = ", "),
    ejemplos = paste(head(corpus$nombre_original[i], 3), collapse = " | "),
    precio_mediano_cop = precio_tipico
  )
})
resumen <- do.call(rbind, resumen)
nombres <- resumen$nombre

asignaciones <- corpus[, campos, drop = FALSE]
asignaciones$grupo <- grupos
asignaciones$nombre_grupo <- nombres[grupos]

cruce <- as.data.frame(
  table(
    comercio = corpus$comercio,
    subcategoria_sitio = corpus$subcategoria_sitio,
    grupo = grupos
  ), stringsAsFactors = FALSE
)
cruce <- cruce[cruce$Freq > 0, , drop = FALSE]
names(cruce)[names(cruce) == "Freq"] <- "anuncios"

carpeta <- "datos_procesados"
dir.create(carpeta, recursive = TRUE, showWarnings = FALSE)
write.csv(reporte_k, file.path(carpeta, "seleccion_grupos_t4.csv"), row.names = FALSE)
write.csv(asignaciones, file.path(carpeta, "grupos_anuncios_t4.csv"), row.names = FALSE, fileEncoding = "UTF-8")
write.csv(resumen, file.path(carpeta, "resumen_grupos_t4.csv"), row.names = FALSE, fileEncoding = "UTF-8")
write.csv(cruce, file.path(carpeta, "grupos_vs_subcategorias_t4.csv"), row.names = FALSE, fileEncoding = "UTF-8")
saveRDS(
  list(k = k_final, dimensiones = dimensiones, grupos = grupos, nombres = nombres,
       centros = ajuste_final$centers, corpus = asignaciones, seleccion = reporte_k),
  file.path(carpeta, "modelo_grupos_t4.rds"), compress = "xz"
)

cat("\nAGRUPAMIENTO DE ANUNCIOS\n")
cat("Anuncios:", nrow(corpus), "\n")
cat("Representacion: TF-IDF + LSA de", dimensiones, "dimensiones\n")
print(reporte_k, row.names = FALSE, digits = 3)
cat("\nGrupos seleccionados:", k_final, "\n\n")
print(resumen[, c("grupo", "anuncios", "terminos", "precio_mediano_cop")],
      row.names = FALSE, right = FALSE)
cat("\nArchivos guardados en datos_procesados/\n")
