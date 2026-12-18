# precalcular_taller4.R -- reconstruye con UN SOLO COMANDO todos los objetos del Taller 4 a partir de la base:
#   Rscript precalcular_taller4.R        (desde la carpeta taller_4/)
# Genera: tabla atributos_texto, objetos_t4/indice.rds (TF-IDF, BM25 y n-gramas; matrices dispersas),
#         tabla emparejamientos_auto (propuestas) y objetos_t4/temas.rds. La app NO recalcula nada por consulta.
# Cuando el botón "Actualizar precios" agrega anuncios, la app vuelve a llamar precalcular_taller4() (segundos).

source("db.R", encoding = "UTF-8"); source("texto.R", encoding = "UTF-8"); source("esquema_taller4.R", encoding = "UTF-8")
K_TEMAS <- 8        # número de temas: se elige en fase3_emparejamiento_temas.R (silueta + interpretabilidad)

precalcular_taller4 <- function(ruta_db = DB_RUTA, dir_out = "objetos_t4", umbral = UMBRAL_EMPAREJAMIENTO, k_temas = K_TEMAS) {
  dir.create(dir_out, showWarnings = FALSE)
  t0 <- Sys.time()
  migrar_esquema_t4(ruta_db)
  corpus <- db_corpus_anuncios(ruta_db)
  gaz <- construir_gazetteer(corpus$marca)
  atr <- atributos_anuncios(corpus, gaz)
  guardar_atributos_texto(ruta_db, atr)
  idx <- construir_indice(atr)
  saveRDS(idx, file.path(dir_out, "indice.rds"), compress = "xz")
  atr$comercio <- corpus$comercio[match(atr$anuncio_id, corpus$anuncio_id)]
  pares <- emparejar_anuncios(atr, idx)
  n_par <- guardar_emparejamientos(ruta_db, pares, METODO_EMPAREJAMIENTO, umbral)
  tm <- temas_lsa_kmeans(idx, ks = k_temas, nstart = 10)
  grupo <- tm$modelos[[as.character(k_temas)]]$cluster
  saveRDS(data.frame(anuncio_id = idx$anuncio_id, tema = grupo), file.path(dir_out, "temas.rds"))
  message(sprintf("Listo en %.0f s: %d anuncios, %d pares propuestos, %d temas. Archivos en %s/ (%.1f MB)",
                  as.numeric(difftime(Sys.time(), t0, units = "secs")), nrow(atr), n_par, k_temas, dir_out,
                  sum(file.size(list.files(dir_out, full.names = TRUE))) / 1e6))
  invisible(list(indice = idx, pares = pares))
}

if (sys.nframe() == 0) precalcular_taller4()    # se ejecuta solo si se corre con Rscript

