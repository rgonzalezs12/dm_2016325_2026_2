# Rscript construir_objetos.R · Reconstruye las tablas de texto a partir de la base y raw/
for (f in c("config.R", "scraper.R", "comparables.R", "texto.R")) source(f, encoding = "UTF-8")
con <- dbConnect(SQLite(), CFG$db_path)
d <- dbGetQuery(con, "SELECT * FROM (SELECT comercio, sku_comercio, producto_raw, texto_original_anuncio, marca_raw,
  marca_estandarizada, url_producto, archivo_raw, ROW_NUMBER() OVER (PARTITION BY comercio, sku_comercio
  ORDER BY fecha_hora_consulta DESC) AS rn FROM v_obs_validas WHERE modo_ejecucion = 'online') WHERE rn = 1")
d$id_anuncio <- paste(d$comercio, d$sku_comercio, sep = "|")
r <- t(mapply(datos_raw, d$archivo_raw, d$comercio, d$url_producto))
d$categoria_sitio <- unname(r[, 1]); ean <- unname(r[, 2])
# ruta completa no se guarda: se excluye por la sección del sitio (cosméticos y lácteos)
bc <- vapply(d$archivo_raw, function(a) if (file.exists(a)) paste(breadcrumb_ficha(read_html(leer_raw(a))), collapse = " > ") else "", "")
d$excluido <- as.integer(grepl("^(belleza|salud y belleza|l.cteos)", bc, ignore.case = TRUE))

desc <- limpiar_descripcion(stri_replace_all_fixed(d$texto_original_anuncio, d$producto_raw, " "))
d$texto_doc <- trimws(paste(d$producto_raw, desc))
d$texto_norm <- normalizar_texto(d$texto_doc)

# En Éxito/Carulla la marca va en MAYÚSCULAS dentro del nombre (p. ej. "Néctar SPRIMI2 pera")
caps <- ifelse(d$comercio %in% c("Éxito", "Carulla"), stri_extract_first_regex(d$producto_raw,
  "\\b[A-ZÁÉÍÓÚÑ][A-ZÁÉÍÓÚÑ0-9'%]+(?: [A-ZÁÉÍÓÚÑ][A-ZÁÉÍÓÚÑ0-9'%]+)*"), NA)
gaz <- construir_gazetteer(c(d$marca_raw, d$marca_estandarizada, caps))
at <- cbind(id_anuncio = d$id_anuncio, marca = extraer_marca(d$producto_raw, gaz, d$marca_raw),
            extraer_atributos(d$producto_raw), variante = clave_variante(normalizar_texto(d$producto_raw)))
comp <- dbGetQuery(con, "SELECT DISTINCT comercio || '|' || sku_comercio AS id_anuncio, clave_producto FROM v_comparables")
comp <- comp[!duplicated(comp$id_anuncio), ]

dbWriteTable(con, "corpus_anuncios", d[d$excluido == 0, c("id_anuncio","comercio","producto_raw","categoria_sitio","texto_doc","texto_norm")], overwrite = TRUE)
dbWriteTable(con, "atributos_texto", at[d$excluido == 0, ], overwrite = TRUE)
# Referencia SOLO para evaluar: va en tabla aparte
dbWriteTable(con, "referencia_emparejamiento", data.frame(id_anuncio = d$id_anuncio, ean = ean,
             clave_comparable = comp$clave_producto[match(d$id_anuncio, comp$id_anuncio)]), overwrite = TRUE)
dbDisconnect(con)

dir.create("objetos", showWarnings = FALSE)
voc <- function(tk) length(unique(unlist(tk)))
crudo <- strsplit(d$texto_doc, "\\s+")
efecto <- data.frame(paso = c("crudo", "normalizado", "sin stopwords", "con stemming"),
  vocabulario = c(voc(crudo), voc(tokenizar(d$texto_norm, FALSE, FALSE)),
                  voc(tokenizar(d$texto_norm, TRUE, FALSE)), voc(tokenizar(d$texto_norm))))
write.csv(efecto, "objetos/efecto_vocabulario.csv", row.names = FALSE)

if (!file.exists("revision_atributos.csv")) {   # nunca sobrescribe su revisión manual
  set.seed(2026)
  ok <- d$excluido == 0
  es_comp <- d$id_anuncio %in% comp$id_anuncio
  ids <- c(d$id_anuncio[ok & es_comp], sample(d$id_anuncio[ok & !es_comp], 30))
  rv <- at[match(ids, at$id_anuncio), ]
  rv <- cbind(nombre = d$producto_raw[match(ids, d$id_anuncio)], rv,
              marca_ok = "", contenido_ok = "", unidades_ok = "", variante_ok = "")
  write.csv(rv, "revision_atributos.csv", row.names = FALSE, fileEncoding = "UTF-8")
}
print(efecto)
print(table(d$comercio, excluido = d$excluido))
print(data.frame(con_categoria = tapply(!is.na(d$categoria_sitio), d$comercio, sum),
                 con_ean = tapply(!is.na(ean), d$comercio, sum)))
cat("EAN presentes en 2 o más comercios:", sum(tapply(d$comercio[!is.na(ean)], sub("^0+", "", ean[!is.na(ean)]),
    function(x) length(unique(x))) > 1), "\n")

# Índice del buscador (la app solo lo lee)
ok <- d$excluido == 0
idx <- construir_indice(d$id_anuncio[ok], d$texto_norm[ok])
saveRDS(idx, "objetos/indice.rds")
for (n in c("bm25", "tfidf_c")) cat(n, ": dimensión", dim(idx[[n]]), "| % no cero",
    round(100 * Matrix::nnzero(idx[[n]]) / prod(dim(idx[[n]])), 3), "\n")

source("emparejamiento.R", encoding = "UTF-8")
source("temas.R", encoding = "UTF-8")
