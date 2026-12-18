# f3_emparejamiento.R ---------------------------------------------------------
# Fase 3: evaluacion del emparejamiento automatico entre comercios.
#   - curva de precision, recall y F1 por umbral contra la correspondencia
#     manual del Taller 1 (solo referencia), con y sin reglas de atributos
#   - errores al umbral vigente
#   - aplicacion a toda la categoria (productos en 2 y en 3 comercios)
#   - hoja de revision manual de pares fuera de la referencia
#     (revision/pares_revisados.csv; no se sobrescribe si existe)
#   - precision estimada con la revision manual, cuando esta llena
# Requiere objetos/indice_busqueda.rds (scripts/construir_objetos.R).

source("texto.R", encoding = "UTF-8")
RUTA_BD <- "comparador_precios.sqlite"
RUTA_HOJA <- "revision/pares_revisados.csv"
indice <- readRDS(file.path("objetos", "indice_busqueda.rds"))
con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
docs <- documentos_corpus(con)
DBI::dbDisconnect(con)
stopifnot(identical(docs$id_anuncio, indice$ids))

p <- pares_candidatos(indice, docs$comercio)
cat("== Pares candidatos (anuncios de comercios distintos) ==\n")
cat("Pares:", nrow(p), "| misma marca:", sum(p$regla_marca),
    "| mismo contenido:", sum(p$regla_contenido), "| cumplen las tres reglas:", sum(p$cumple_reglas), "\n")
cat("Anuncios sin marca o sin contenido (no se pueden emparejar):",
    sum(is.na(indice$atributos$marca) | is.na(indice$atributos$cantidad_total)), "\n")

ev <- evaluar_emparejamiento(p, docs$ref_id_producto, docs$id_anuncio)
cat("\n== Curva por umbral (referencia: ", ev$positivos, " pares positivos de ",
    ev$pares_universo, " pares entre los anuncios comparables) ==\n", sep = "")
print(ev$curva, row.names = FALSE)
dir.create("informe", showWarnings = FALSE)
utils::write.csv(ev$curva, "informe/f3_curva_umbral.csv", row.names = FALSE, fileEncoding = "UTF-8")

cr <- ev$curva[ev$curva$metodo == "texto + variante + reglas" & !is.na(ev$curva$f1), ]
mejor <- cr[cr$f1 == max(cr$f1), ]
cat("\nMejor F1 con reglas:", max(cr$f1), "% en umbrales", paste(mejor$umbral, collapse = ", "), "\n")
cat("Umbral vigente (UMBRAL_EMPAREJAMIENTO en texto.R):", UMBRAL_EMPAREJAMIENTO, "\n")

p <- proponer_pares(p, UMBRAL_EMPAREJAMIENTO)
ref <- setNames(docs$ref_id_producto, docs$id_anuncio)
ra <- ref[as.character(p$id_anuncio_a)]; rb <- ref[as.character(p$id_anuncio_b)]
en_ref <- !is.na(ra) & !is.na(rb)
texto <- setNames(docs$texto_doc, docs$id_anuncio)
mostrar <- function(ix, titulo) {
  cat("\n--", titulo, "(", length(ix), ") --\n")
  if (length(ix) == 0) return(invisible())
  print(data.frame(a = p$id_anuncio_a[ix], b = p$id_anuncio_b[ix], puntaje = p$puntaje[ix],
                   texto = p$sim_texto[ix], variante = p$sim_variante[ix],
                   marca = p$regla_marca[ix], contenido = p$regla_contenido[ix],
                   texto_a = substr(texto[as.character(p$id_anuncio_a[ix])], 1, 45),
                   texto_b = substr(texto[as.character(p$id_anuncio_b[ix])], 1, 45)), row.names = FALSE)
}
cat("\n== Errores en la referencia al umbral vigente ==")
mostrar(which(en_ref & p$propuesto & ra != rb), "Falsos positivos")
mostrar(which(en_ref & !p$propuesto & ra == rb), "Falsos negativos")

cat("\n== Aplicacion a toda la categoria (umbral", UMBRAL_EMPAREJAMIENTO, ") ==\n")
g <- grupos_equivalentes(p)
g$comercio <- docs$comercio[match(g$id_anuncio, docs$id_anuncio)]
g$en_ref <- !is.na(ref[as.character(g$id_anuncio)])
n_com <- tapply(g$comercio, g$id_grupo, function(z) length(unique(z)))
nuevo <- tapply(!g$en_ref, g$id_grupo, all)
cat("Pares propuestos:", sum(p$propuesto), "| fuera de la referencia:", sum(p$propuesto & !en_ref), "\n")
cat("Productos (grupos) en 3 comercios:", sum(n_com == 3), "| en 2 o mas:", length(n_com), "\n")
cat("De ellos, sin ningun anuncio de la referencia (productos nuevos): en 3 comercios",
    sum(n_com == 3 & nuevo), "| en 2 o mas", sum(nuevo), "\n")
grupos_txt <- lapply(split(g$id_anuncio, g$id_grupo), function(ids) paste(substr(texto[as.character(ids)], 1, 70), collapse = " | "))
cat("\nGrupos nuevos (sin anuncios de la referencia):\n")
for (k in names(grupos_txt)[nuevo]) cat(" ", k, ":", grupos_txt[[k]], "\n")

if (!file.exists(RUTA_HOJA)) {
  dir.create("revision", showWarnings = FALSE)
  hoja <- crear_hoja_pares(p, docs, UMBRAL_EMPAREJAMIENTO)
  utils::write.csv(hoja, RUTA_HOJA, row.names = FALSE, fileEncoding = "UTF-8", na = "")
  cat("\nHoja de revision creada:", RUTA_HOJA, "(", nrow(hoja), "pares:",
      sum(hoja$tipo == "puntaje_alto"), "de puntaje alto,", sum(hoja$tipo == "cerca_umbral"), "cerca del umbral,",
      sum(hoja$tipo == "rechazado_por_regla"), "rechazados por regla )\n")
} else {
  r <- utils::read.csv(RUTA_HOJA, encoding = "UTF-8", stringsAsFactors = FALSE)
  rv <- r[!is.na(r$mismo_producto), ]
  cat("\n== Revision manual de pares fuera de la referencia ==\n")
  cat("Pares en la hoja:", nrow(r), "| revisados:", nrow(rv), "\n")
  if (nrow(rv) > 0) {
    pp <- rv[rv$propuesto == 1, ]
    if (nrow(pp) > 0) cat("Precision estimada de los pares propuestos:",
                          round(100 * mean(pp$mismo_producto == 1), 1), "% (", sum(pp$mismo_producto == 1), "de", nrow(pp), ")\n")
    np <- rv[rv$propuesto == 0, ]
    print(table(tipo = rv$tipo, mismo_producto = rv$mismo_producto))
    if (nrow(np) > 0) cat("Pares NO propuestos que si eran el mismo producto:",
                          sum(np$mismo_producto == 1), "de", nrow(np), "\n")
  }
}
