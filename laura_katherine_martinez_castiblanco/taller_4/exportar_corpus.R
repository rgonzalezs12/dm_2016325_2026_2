# exportar_corpus.R · Un registro por anuncio, con categoría del sitio y código de barras.
# Ejecutar desde la carpeta del proyecto (taller_4/). Solo LEE la base y raw/.
# OJO: gtin y ref_comparable son referencia para EVALUAR; nunca entrada del emparejamiento.
source("config.R", encoding = "UTF-8"); source("scraper.R", encoding = "UTF-8")

con <- dbConnect(SQLite(), CFG$db_path, flags = SQLITE_RO)
corpus <- dbGetQuery(con, "
  SELECT * FROM (
    SELECT id_obs, comercio, sku_comercio, producto_raw, texto_original_anuncio, marca_raw,
           marca_estandarizada, subcategoria, presentacion_raw, unidades, contenido_total_ml,
           precio_cop, fecha_hora_consulta, url_producto, archivo_raw,
           COUNT(*) OVER (PARTITION BY comercio, sku_comercio) AS n_obs,
           ROW_NUMBER() OVER (PARTITION BY comercio, sku_comercio
                              ORDER BY fecha_hora_consulta DESC) AS rn
    FROM v_obs_validas WHERE modo_ejecucion = 'online')
  WHERE rn = 1")
comp <- dbGetQuery(con, "SELECT comercio, sku_comercio,
  GROUP_CONCAT(DISTINCT clave_producto) AS ref_comparable
  FROM v_comparables GROUP BY comercio, sku_comercio")
excluidos <- dbGetQuery(con, "SELECT id_ejecucion, comercio, motivo, COUNT(*) AS n
  FROM descartes GROUP BY id_ejecucion, comercio, motivo")
dbDisconnect(con)

de_raw <- function(archivo) {
  out <- c(categoria_sitio = NA_character_, gtin = NA_character_)
  if (is.na(archivo) || !file.exists(archivo)) return(out)
  tryCatch({
    html <- leer_raw(archivo)
    bc <- as.character(breadcrumb_ficha(read_html(html)))
    if (length(bc) > 1) out[1] <- paste(head(bc, -1), collapse = " > ")  # el último es el producto
    p <- json_ld_productos(html)
    if (length(p)) {
      p <- p[[1]]
      out[2] <- chr_json(p[["gtin13"]] %||% p[["gtin"]] %||% p[["gtin12"]] %||% p[["gtin14"]] %||% p[["gtin8"]])
    }
    out
  }, error = function(e) out)
}

extra <- t(vapply(corpus$archivo_raw, de_raw, character(2)))
corpus$categoria_sitio <- unname(extra[, 1])
corpus$gtin <- unname(extra[, 2])
i <- which(corpus$comercio == "Supermercado Comunal" & is.na(corpus$gtin))
corpus$gtin[i] <- str_match(corpus$url_producto[i], "-(\\d{12,14})\\.html")[, 2]

corpus <- left_join(select(corpus, -rn), comp, by = c("comercio", "sku_comercio"))
write_csv(corpus, "corpus_export.csv.gz")
write_csv(excluidos, "excluidos_export.csv")

print(corpus |> group_by(comercio) |>
        summarise(anuncios = n(), con_categoria = sum(!is.na(categoria_sitio)),
                  con_gtin = sum(!is.na(gtin))))
cat("Base (MB):", round(file.size(CFG$db_path) / 1024^2, 1),
    "| corpus (MB):", round(file.size("corpus_export.csv.gz") / 1024^2, 2), "\n")
