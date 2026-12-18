# Forma grupos de tres comercios solo con pares revisados como equivalentes.
crear_equivalencias_triples_t4 <- function(propuestas, atributos, corpus) {
  vacio <- data.frame(grupo_id=character(), comercio=character(), sku=character(),
                      nombre=character(), estado_revision=character(), stringsAsFactors=FALSE)
  columnas <- c('comercio_a','sku_a','comercio_b','sku_b','revision_manual')
  if (!nrow(propuestas) || !all(columnas %in% names(propuestas))) return(vacio)
  aprobados <- propuestas[!is.na(propuestas$revision_manual) &
                            propuestas$revision_manual == 1L, , drop=FALSE]
  if (!nrow(aprobados)) return(vacio)
  clave <- function(comercio, sku) paste(comercio, sku, sep='|')
  a <- clave(aprobados$comercio_a, aprobados$sku_a)
  b <- clave(aprobados$comercio_b, aprobados$sku_b)
  nodos <- sort(unique(c(a,b)))
  pendientes <- nodos
  componentes <- list()
  while (length(pendientes)) {
    cola <- pendientes[[1L]]
    visitados <- character()
    while (length(cola)) {
      actual <- cola[[1L]]
      cola <- cola[-1L]
      if (actual %in% visitados) next
      visitados <- c(visitados,actual)
      vecinos <- c(b[a==actual],a[b==actual])
      cola <- c(cola,setdiff(vecinos,visitados))
    }
    componentes[[length(componentes)+1L]] <- sort(unique(visitados))
    pendientes <- setdiff(pendientes,visitados)
  }
  claves_atributos <- clave(atributos$comercio,atributos$sku)
  claves_corpus <- clave(corpus$comercio,corpus$sku)
  salida <- list()
  for (grupo in componentes) {
    if (length(grupo)!=3L) next
    pos <- match(grupo,claves_atributos)
    info <- atributos[pos,,drop=FALSE]
    if (anyNA(pos) || !setequal(info$comercio,c('Cafam','Locatel','Cruz Verde'))) next
    medidas <- suppressWarnings(as.numeric(info$contenido_total_extraido))
    cantidades <- suppressWarnings(as.numeric(info$unidades_paquete))
    norm <- function(z) ifelse(is.na(z),'',tolower(trimws(as.character(z))))
    iguales <- function(z) length(unique(norm(z))) == 1L
    if (any(!is.finite(medidas)) || any(!is.finite(cantidades)) ||
        length(unique(medidas)) != 1L || length(unique(cantidades)) != 1L ||
        !iguales(info$marca_extraida) || !iguales(info$variante_extraida) ||
        !iguales(info$unidad_extraida) ||
        any(!nzchar(norm(info$marca_extraida))) ||
        any(!nzchar(norm(info$unidad_extraida)))) next
    nombres <- corpus$nombre_original[match(grupo,claves_corpus)]
    if (anyNA(nombres)) next
    salida[[length(salida)+1L]] <- data.frame(
      grupo_id=paste0('t4_',sprintf('%03d',length(salida)+1L)),
      comercio=info$comercio,sku=as.character(info$sku),nombre=nombres,
      estado_revision='Revisión asistida (1)',stringsAsFactors=FALSE)
  }
  if (!length(salida)) return(vacio)
  resultado <- do.call(rbind,salida)
  stopifnot(!anyDuplicated(clave(resultado$comercio,resultado$sku)),
            all(table(resultado$grupo_id)==3L))
  resultado
}
