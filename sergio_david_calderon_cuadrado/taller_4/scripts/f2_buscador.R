# f2_buscador.R ---------------------------------------------------------------
# Fase 2: diagnostico de las representaciones, efecto del filtro de frecuencia,
# ejemplos de correccion de consultas, comparacion de estrategias y tiempos de
# respuesta. Lee objetos/indice_busqueda.rds (correr antes construir_objetos.R).

source("texto.R", encoding = "UTF-8")
RUTA_BD <- "comparador_precios.sqlite"
indice <- readRDS(file.path("objetos", "indice_busqueda.rds"))
con <- DBI::dbConnect(RSQLite::SQLite(), RUTA_BD, flags = RSQLite::SQLITE_RO)
docs <- documentos_corpus(con)
DBI::dbDisconnect(con)

cat("== Representaciones (min_df = 1) ==\n")
print(indice$diagnostico, row.names = FALSE)

cat("\n== Efecto del filtro de frecuencia documental (min_df) ==\n")
filtro <- do.call(rbind, lapply(1:3, function(m) {
  ix <- construir_indice(docs$id_anuncio, docs$texto_doc, min_df = m)
  ix$diagnostico
}))
print(filtro, row.names = FALSE)

cat("\n== Terminos con mayor IDF y menor IDF (palabras) ==\n")
idf <- sort(indice$palabras$idf)
cat("Menor IDF (aparecen en mas anuncios):", paste(head(names(idf), 12), collapse = ", "), "\n")
cat("Terminos que aparecen en un solo anuncio:", sum(idf == max(idf)), "de", length(idf), "\n")

cat("\n== Correccion de consultas ==\n")
ejemplos_corr <- c("lubriderm humectasion diaria", "crema nivea reafirmnte", "aceite de almendas",
                   "eucerin 400 ml", "crema corporal barata", "exfoliante lmar spa")
for (q in ejemplos_corr) {
  cc <- corregir_consulta(q, indice)
  cat(sprintf("%-32s -> %s\n", q, if (cc$hubo_cambios) cc$corregida else "(sin cambios)"))
}

cat("\n== Comparacion de estrategias (top 5) ==\n")
consultas <- c("lubriderm humectacion diaria", "crema nivea 400 ml", "lubrderm reparacion",
               "aceite de almendras", "bloqueador solar", "cepillo dental")
nombre <- setNames(docs$nombre_original, docs$id_anuncio)
for (q in consultas) {
  cat("\nConsulta:", q, "\n")
  for (e in ESTRATEGIAS) {
    r <- buscar(q, indice, e, n = 5)
    cat(" ", names(ESTRATEGIAS)[ESTRATEGIAS == e], "| se busco:", attr(r, "consulta_usada"), "\n")
    if (nrow(r) == 0) { cat("    ", attr(r, "mensaje"), "\n"); next }
    for (k in seq_len(nrow(r)))
      cat(sprintf("    %d. [%d] %.3f  %s\n", r$posicion[k], r$id_anuncio[k], r$puntaje[k],
                  substr(nombre[as.character(r$id_anuncio[k])], 1, 70)))
  }
}

cat("\n== Tiempo de respuesta (100 busquedas por estrategia, ms por consulta) ==\n")
tiempos <- sapply(ESTRATEGIAS, function(e) {
  t <- system.time(for (i in 1:100) buscar(consultas[(i %% length(consultas)) + 1], indice, e, n = 10))
  round(1000 * t[["elapsed"]] / 100, 2)
})
print(data.frame(estrategia = names(ESTRATEGIAS), ms_por_consulta = tiempos), row.names = FALSE)
