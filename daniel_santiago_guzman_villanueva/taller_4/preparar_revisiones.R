# =============================================================================
# preparar_revisiones.R — Taller 4
# Genera las PLANTILLAS que el estudiante llena a mano. No llena nada.
#   revision_atributos.csv : comparables + 30 anuncios no comparables al azar,
#                            con lo que extrajeron las reglas y columnas *_ref
#                            vacías para la referencia revisada a mano.
#   revision_pares.csv     : >= 30 pares propuestos que no están en la referencia
#                            de comparables (puntaje alto, cerca del umbral y
#                            desacuerdos con el EAN), columna `correcto` vacía.
# El EAN se usa aquí solo para ESCOGER qué pares revisar (desacuerdos), nunca
# como entrada del método.
# =============================================================================
suppressPackageStartupMessages({ library(DBI); library(RSQLite) })
source("texto.R", encoding = "UTF-8")
set.seed(2016325)

m <- readRDS("modelo_texto.rds")
con <- dbConnect(RSQLite::SQLite(), "comparador_precios.sqlite")
an <- dbGetQuery(con, "SELECT comercio, sku, ean, ean_alt, comparable, id_producto
                       FROM anuncios WHERE en_categoria = 1")
dbDisconnect(con)
k <- match(m$corpus$doc_id, paste(an$comercio, an$sku, sep = ":"))
an <- an[k, ]

# ---- referencia EAN (solo evaluación) ---------------------------------------
norm_ean <- function(x) { x <- gsub("\\D", "", x); x <- sub("^0+", "", x); ifelse(nchar(x) < 8, NA, x) }
codigos <- lapply(seq_len(nrow(an)), function(z) {
  c <- c(an$ean[z], strsplit(ifelse(is.na(an$ean_alt[z]), "", an$ean_alt[z]), "\\|")[[1]])
  c <- norm_ean(c); c <- c[!is.na(c)]
  if (identical(an$ean[z], "7703197050089")) c <- c(c, "7702057707767")  # equivalencia manual T2
  c
})
df <- data.frame(doc = rep(seq_along(codigos), lengths(codigos)), cod = unlist(codigos))
ref <- merge(df, df, by = "cod")
ref <- ref[ref$doc.x < ref$doc.y & m$corpus$comercio[ref$doc.x] != m$corpus$comercio[ref$doc.y], ]
ref_ean <- unique(data.frame(i = ref$doc.x, j = ref$doc.y))
saveRDS(ref_ean, "referencia_ean.rds")

# ---- plantilla de atributos ---------------------------------------------------
a <- m$atributos
comp <- which(an$comparable == 1)
otros <- sample(setdiff(seq_len(nrow(a)), comp), 30)
sel <- c(comp, otros)
plant <- data.frame(
  grupo = c(rep("comparable", length(comp)), rep("muestra_aleatoria", 30)),
  comercio = m$corpus$comercio[sel], sku = m$corpus$sku[sel], nombre = m$corpus$nombre[sel],
  marca = a$marca[sel], contenido = a$contenido[sel], unidad = a$unidad[sel],
  n_unidades = a$n_unidades[sel], variante = a$variante[sel],
  marca_ref = "", contenido_ref = "", unidad_ref = "", n_unidades_ref = "", variante_ref = "",
  stringsAsFactors = FALSE)
write.csv(plant, "revision_atributos.csv", row.names = FALSE, fileEncoding = "UTF-8", na = "")

# ---- plantilla de pares ---------------------------------------------------------
clave <- function(i, j) paste(pmin(i, j), pmax(i, j))
p <- m$emparejamiento$propuestos
comp_pares <- local({
  idx <- split(which(an$comparable == 1), an$id_producto[an$comparable == 1])
  do.call(rbind, lapply(idx, function(v) if (length(v) > 1) t(combn(v, 2)) else NULL))
})
fuera <- p[!(clave(p$i, p$j) %in% clave(comp_pares[, 1], comp_pares[, 2])), ]
fuera$en_ean <- clave(fuera$i, fuera$j) %in% clave(ref_ean$i, ref_ean$j)
u <- m$umbral
altos   <- head(fuera[order(-fuera$puntaje), ], 12)
cerca   <- fuera[abs(fuera$puntaje - u) <= 0.10, ]
cerca   <- cerca[sample(nrow(cerca), min(12, nrow(cerca))), ]
desac   <- fuera[!fuera$en_ean, ]
# pares EAN que el método NO propuso (el otro tipo de desacuerdo)
no_prop <- ref_ean[!(clave(ref_ean$i, ref_ean$j) %in% clave(p$i, p$j)), ]
no_prop <- no_prop[sample(nrow(no_prop), min(8, nrow(no_prop))), ]
cand <- m$emparejamiento$candidatos
no_prop$puntaje <- cand$puntaje[match(clave(no_prop$i, no_prop$j), clave(cand$i, cand$j))]
no_prop$motivo_rechazo <- cand$motivo_rechazo[match(clave(no_prop$i, no_prop$j), clave(cand$i, cand$j))]

rev <- unique(rbind(
  data.frame(tipo = "puntaje alto", altos[, c("i", "j", "puntaje")], propuesto = TRUE),
  data.frame(tipo = "cerca del umbral", cerca[, c("i", "j", "puntaje")], propuesto = TRUE),
  data.frame(tipo = "propuesto, EAN distinto", desac[, c("i", "j", "puntaje")], propuesto = TRUE),
  data.frame(tipo = "EAN igual, no propuesto", no_prop[, c("i", "j", "puntaje")], propuesto = FALSE)
))
rev <- rev[!duplicated(clave(rev$i, rev$j)), ]
# completar con propuestos al azar hasta tener al menos 32 propuestos
faltan <- 32 - sum(rev$propuesto)
resto <- fuera[!(clave(fuera$i, fuera$j) %in% clave(rev$i, rev$j)), ]
if (faltan > 0 && nrow(resto) > 0) {
  extra <- resto[sample(nrow(resto), min(faltan, nrow(resto))), ]
  rev <- rbind(rev, data.frame(tipo = "propuesto al azar", extra[, c("i", "j", "puntaje")], propuesto = TRUE))
}
pares <- data.frame(
  tipo = rev$tipo, propuesto_por_metodo = rev$propuesto, puntaje = round(rev$puntaje, 3),
  comercio_a = m$corpus$comercio[rev$i], sku_a = m$corpus$sku[rev$i], nombre_a = m$corpus$nombre[rev$i],
  comercio_b = m$corpus$comercio[rev$j], sku_b = m$corpus$sku[rev$j], nombre_b = m$corpus$nombre[rev$j],
  url_a = m$corpus$url[rev$i], url_b = m$corpus$url[rev$j],
  correcto = "", comentario = "", stringsAsFactors = FALSE)
write.csv(pares, "revision_pares.csv", row.names = FALSE, fileEncoding = "UTF-8", na = "")
message(nrow(plant), " anuncios en revision_atributos.csv; ", nrow(pares), " pares en revision_pares.csv (",
        sum(pares$propuesto_por_metodo), " propuestos fuera de comparables)")
