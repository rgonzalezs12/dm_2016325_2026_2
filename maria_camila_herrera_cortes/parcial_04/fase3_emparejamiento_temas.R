# fase3_emparejamiento_temas.R -- Taller 4, Fase 3. Ejecutar LÍNEA POR LÍNEA desde taller_4/ DESPUÉS de precalcular_taller4.R
source("db.R", encoding = "UTF-8"); source("texto.R", encoding = "UTF-8"); source("esquema_taller4.R", encoding = "UTF-8")
dir.create("fase3_salidas", showWarnings = FALSE)
escribir_csv <- function(x, f) { f <- file.path("fase3_salidas", f); con <- file(f, "wb"); writeBin(as.raw(c(0xEF, 0xBB, 0xBF)), con); close(con)
  suppressWarnings(write.table(x, f, sep = ",", row.names = FALSE, na = "", fileEncoding = "UTF-8", append = TRUE, qmethod = "double")); invisible(f) }

atr <- db_atributos_texto(); idx <- readRDS("objetos_t4/indice.rds")
corpus <- db_corpus_anuncios(); ref <- db_referencia_anuncios()          # ref: SOLO evaluación
ref$comercio <- corpus$comercio[match(ref$anuncio_id, corpus$anuncio_id)]

# 1) Todos los pares "mejor mutuo" (sin usar ean, producto_id ni SKU) -------------------------------------
pares <- emparejar_anuncios(atr, idx)
cat("Pares candidatos:", nrow(pares), "\n")

# 2) Curva de umbrales contra comparables y contra EAN -----------------------------------------------------
curva <- evaluar_umbrales(pares, ref, seq(0.2, 0.95, by = 0.05))
print(curva); escribir_csv(curva, "curva_umbral.csv")
cat("Pares de referencia: comparables =", curva$positivos_ref[curva$referencia == "comparables"][1],
    "| EAN =", curva$positivos_ref[curva$referencia == "ean"][1], "\n")
cat("Umbral con mayor F1 (comparables):", curva$umbral[curva$referencia == "comparables"][which.max(curva$f1[curva$referencia == "comparables"])], "\n")
# -> Elige UMBRAL_EMPAREJAMIENTO en texto.R (menor umbral con precisión alta), justifícalo con esta tabla y vuelve a correr precalcular_taller4.R

# 3) Aplicar a toda la categoría: productos en los 3 comercios y en >= 2 ------------------------------------
U <- UMBRAL_EMPAREJAMIENTO; pr <- pares[pares$puntaje >= U, ]
ids <- unique(c(pr$anuncio_a, pr$anuncio_b)); g <- setNames(seq_along(ids), ids)
raiz <- function(i) { while (g[i] != i) i <- g[i]; i }
for (k in seq_len(nrow(pr))) { a <- raiz(as.character(pr$anuncio_a[k])); b <- raiz(as.character(pr$anuncio_b[k])); if (a != b) g[b] <- g[a] }
comp <- vapply(ids, function(i) raiz(as.character(i)), 1L)
cm_por <- tapply(atr$comercio[match(ids, atr$anuncio_id)], comp, function(x) length(unique(x)))
es_ref <- tapply(!is.na(ref$producto_id[match(ids, ref$anuncio_id)]), comp, any)
cat(sprintf("Umbral %.2f: productos en los 3 comercios = %d (nuevos, sin los comparables = %d); en >= 2 comercios = %d\n",
            U, sum(cm_por == 3), sum(cm_por == 3 & !es_ref), sum(cm_por >= 2)))

# 4) Pares para tu revisión manual (>= 30, fuera de la referencia de comparables) ------------------------------
set.seed(20261217)
pr$clave_cmp <- !is.na(ref$producto_id[match(pr$anuncio_a, ref$anuncio_id)]) & ref$producto_id[match(pr$anuncio_a, ref$anuncio_id)] %in% ref$producto_id[match(pr$anuncio_b, ref$anuncio_id)]
cand <- pares[!(paste(pares$anuncio_a, pares$anuncio_b) %in% paste(pr$anuncio_a, pr$anuncio_b)[pr$clave_cmp]), ]
ean <- function(id) sub("^0+", "", gsub("\\D", "", ref$ean[match(id, ref$anuncio_id)]))
cand$ean_a <- ean(cand$anuncio_a); cand$ean_b <- ean(cand$anuncio_b)
alto <- cand[cand$puntaje >= U, ]; alto <- alto[order(-alto$puntaje), ]
s_alto <- alto[sample(seq_len(min(nrow(alto), 40)), min(12, nrow(alto))), ]; s_alto$tipo_muestra <- "puntaje_alto"
cerca <- cand[order(abs(cand$puntaje - U)), ][seq_len(min(12, nrow(cand))), ]; cerca$tipo_muestra <- "cerca_del_umbral"
disc <- cand[!is.na(cand$ean_a) & !is.na(cand$ean_b) & nzchar(cand$ean_a) & nzchar(cand$ean_b) & cand$ean_a != cand$ean_b & cand$puntaje >= U, ]
disc <- disc[head(seq_len(nrow(disc)), 8), ]; if (nrow(disc)) disc$tipo_muestra <- "metodo_si_EAN_no"
rev <- rbind(s_alto, cerca, disc); rev <- rev[!duplicated(paste(rev$anuncio_a, rev$anuncio_b)), ]
nm <- function(id, campo) corpus[[campo]][match(id, corpus$anuncio_id)]
ct <- function(id) { i <- match(id, atr$anuncio_id); ifelse(is.na(atr$contenido_total[i]), "", paste(atr$contenido_unitario[i], atr$unidad[i], "x", atr$n_unidades[i])) }
sal <- data.frame(tipo_muestra = rev$tipo_muestra, anuncio_a = rev$anuncio_a, anuncio_b = rev$anuncio_b,
  comercio_a = rev$comercio_a, comercio_b = rev$comercio_b, nombre_a = nm(rev$anuncio_a, "nom"), nombre_b = nm(rev$anuncio_b, "nom"),
  puntaje = rev$puntaje, contenido_a = ct(rev$anuncio_a), contenido_b = ct(rev$anuncio_b), ean_a = rev$ean_a, ean_b = rev$ean_b,
  url_a = nm(rev$anuncio_a, "url"), url_b = nm(rev$anuncio_b, "url"), mismo_producto = "", comentario = "", stringsAsFactors = FALSE)
escribir_csv(sal, "pares_para_revisar.csv"); cat("Pares a revisar:", nrow(sal), "\n")
# Cuando termines: aplicar_revision_pares(DB_RUTA, "fase3_salidas/pares_para_revisar.csv")   (1 = validada, 0 = rechazada)

# 5) Temas: LSA + k-means ----------------------------------------------------------------------------------------
tm <- temas_lsa_kmeans(idx, k_lsa = 40, ks = 4:12)
print(tm$ks); escribir_csv(tm$ks, "temas_silueta_por_k.csv")
K <- tm$ks$k[which.max(tm$ks$silueta)]; cat("K con mayor silueta:", K, " (usa K_TEMAS en precalcular_taller4.R; decide también por interpretabilidad)\n")
grupo <- tm$modelos[[as.character(K)]]$cluster
ds <- describir_temas(idx, grupo)
res <- do.call(rbind, lapply(ds, function(d) data.frame(tema = d$tema, anuncios = d$n, terminos = paste(d$terminos, collapse = ", "),
  ejemplos = paste(corpus$nom[match(d$ejemplos, corpus$anuncio_id)], collapse = " | "), nombre = "", stringsAsFactors = FALSE)))
print(res[, 1:3]); escribir_csv(res, "temas_descripcion.csv")      # <- escribe el nombre de cada tema en la columna 'nombre'
cat_corta <- sub("^/(.*)/$", "\\1", atr$cat); cat_corta <- vapply(strsplit(cat_corta, "/"), function(x) paste(tail(x, 2), collapse = "/"), "")
cruz <- table(tema = grupo[match(atr$anuncio_id, idx$anuncio_id)], comercio_categoria = paste(atr$comercio, cat_corta, sep = " | "))
cruz_df <- as.data.frame.matrix(cruz); cruz_df <- cbind(tema = rownames(cruz_df), cruz_df)
print(cruz); escribir_csv(cruz_df, "temas_vs_categorias_comercios.csv")

