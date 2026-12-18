# =============================================================================
# crear_pares_revisados.R  -  Registro de la REVISION MANUAL de pares (Taller 4, 6.1)
# -----------------------------------------------------------------------------
# Genera pares_revisados.csv. Las decisiones de la seccion "B" y "C" se tomaron
# leyendo el nombre de cada par de anuncios (no hay otra evidencia: no se uso
# EAN, SKU ni INVIMA). Decisiones posibles:
#   validada  : es el mismo producto y presentacion
#   rechazada : NO es el mismo producto/presentacion
#   ambigua   : el texto no alcanza para decidir (el estado queda 'propuesta')
# Este script NO forma parte de la reconstruccion automatica: solo documenta las
# decisiones. La reconstruccion lee pares_revisados.csv.
#   Rscript crear_pares_revisados.R
# =============================================================================
suppressPackageStartupMessages({ library(DBI); library(RSQLite) })
con <- dbConnect(SQLite(), "comparador_precios.sqlite")
docs <- dbGetQuery(con, "SELECT d.id_anuncio, d.comercio, d.producto, d.duplicado_de,
                                v.id_comun
                         FROM documentos_texto d JOIN v_ultimo_precio v
                           ON v.comercio = d.comercio AND v.url = d.url")
nm <- function(id) docs$producto[match(id, docs$id_anuncio)]
cm <- function(id) docs$comercio[match(id, docs$id_anuncio)]
fila <- function(a, b, origen, decision, motivo, puntaje = NA) {
  data.frame(id_a = a, id_b = b, comercio_a = cm(a), producto_a = nm(a),
             comercio_b = cm(b), producto_b = nm(b), origen = origen,
             puntaje = puntaje, decision = decision, motivo = motivo,
             revisor = "Claude Code (revision asistida; verificar muestra)",
             stringsAsFactors = FALSE)
}

# ---- A. referencia: comparables de los talleres 1-2 (revisados uno a uno) ------
ok <- docs[!is.na(docs$id_comun), ]
A <- do.call(rbind, lapply(split(ok$id_anuncio, ok$id_comun), function(g) {
  cb <- t(combn(g, 2))
  do.call(rbind, lapply(seq_len(nrow(cb)), function(i)
    fila(cb[i, 1], cb[i, 2], "referencia_comparables", "validada",
         "mismo producto, marca, variante y contenido en el nombre")))
}))

# ---- B. propuestas del metodo que NO estan en la referencia -------------------
B <- function(a, b, d, m, o = "propuesta_auto") fila(a, b, o, d, m)
Bl <- list(
  B("91","251","validada","colonia Johnson's Sonrisas 200 ml en ambos"),
  B("31","129","validada","Johnson's Fuerza y Vitamina 750 ml"),
  B("45","205","validada","Muss Kids Rizos 400 ml"),
  B("23","400","validada","Refil = Repuesto de shampoo Johnson's Original 180 ml"),
  B("34","140","validada","Muss Kids Manzanilla 400 ml"),
  B("34","199","validada","Muss Kids Manzanilla 400 ml"),
  B("140","199","validada","Muss Kids Manzanilla 400 ml"),
  B("43","210","validada","Muss Kids Durazno 400 ml"),
  B("64","216","validada","Muss Baby Manzanilla y Seda 400 ml"),
  B("207","649","validada","Muss Baby Romero y Seda 400 ml"),
  B("41","130","validada","Johnson's cabello (pelo) oscuro 750 ml"),
  B("41","202","validada","Cabello oscuro 750; Exito escribe '750 gr' pero es shampoo (liquido)"),
  B("130","202","validada","Cabello oscuro 750; Exito escribe '750 gr' pero es shampoo (liquido)"),
  B("1","96","validada","Dove barra humectacion sensible: 3 unidades de 75 g"),
  B("99","167","validada","Johnson's antes de dormir 330 g (tripack = 330 g en total)"),
  B("14","168","validada","Johnson's avena 330 g (tripack); mismo producto que el comparable"),
  B("104","168","validada","Johnson's avena 330 g (tripack)"),
  B("4","165","validada","Johnson's original 330 g (tripack)"),
  B("98","165","validada","Johnson's original 330 g (tripack)"),
  B("16","107","validada","Baby Dove liquido enriquecida 200 ml"),
  B("2","106","validada","Baby Dove liquido sensible 200 ml"),
  B("101","521","validada","Baby Dove liquido sensible 400 ml"),
  B("11","105","validada","Baby Dove enriquecida 400 ml (Humectacion = Hidratacion en este anuncio)"),
  B("118","215","validada","Baby Soft cabello claro 750 ml (Exito agrega 'manzanilla', descriptor de la linea)"),
  B("12","261","validada","Johnson's derma protect 200 ml (Exito agrega 'nutritivo')"),
  B("75","152","validada","Crema Johnson's avena 800 ml (crema corporal = crema hidratante)"),
  B("74","153","validada","Crema Johnson's avena 400 ml (crema liquida = crema hidratante)"),
  B("175","654","rechazada","Jumbo ya tiene otro anuncio exacto (630) de 'cabeza a los pies'; este anuncio agrega 'manzanilla': otra referencia"),
  B("17","654","rechazada","igual que el anterior: 654 agrega 'manzanilla' y 630 es el equivalente exacto"),
  B("7","654","ambigua","'Manzanilla' vs 'De la cabeza a los pies Manzanilla': puede ser el mismo SKU; el texto no basta"),
  B("1","169","ambigua","225 g = 3 x 75 g, pero Exito no dice cuantas unidades trae", "cercano_umbral"),
  B("96","169","ambigua","225 g = 3 x 75 g, pero Exito no dice cuantas unidades trae", "cercano_umbral"),
  B("108","170","ambigua","225 g = 3 x 75 g, pero Exito no dice cuantas unidades trae", "cercano_umbral"),
  B("64","398","ambigua","Jumbo omite 'seda' en 'Muss Baby Manzanilla'; puede ser el mismo producto abreviado"),
  B("216","398","ambigua","Jumbo omite 'seda' en 'Muss Baby Manzanilla'; puede ser el mismo producto abreviado"),
  B("161","214","ambigua","Jumbo omite 'seda' en 'Muss Baby Manzanilla 750'; Exito si la incluye")
)
Bdf <- do.call(rbind, Bl)

# ---- C. pares con coseno alto que el metodo DESCARTO por las reglas ------------
# Se revisaron a mano los 30 de mayor coseno (>= 0.80) que no estan en la
# referencia: en todos, la presentacion o la variante difiere (tamano distinto,
# otra variante, otra marca u otro tipo de producto), asi que la descarta es
# correcta. Se registran como 'rechazada' con la regla que fallo.
source("texto.R", encoding = "UTF-8")
idx <- readRDS("objetos/indice_busqueda.rds")
pc <- pares_candidatos(idx, docs$comercio[match(idx$ids, docs$id_anuncio)])
rep_ <- function(id) ifelse(is.na(docs$duplicado_de[match(id, docs$id_anuncio)]), id,
                            docs$duplicado_de[match(id, docs$id_anuncio)])
en_ref <- function(a, b) { x <- docs$id_comun[match(a, docs$id_anuncio)]
                           y <- docs$id_comun[match(b, docs$id_anuncio)]; !is.na(x) & !is.na(y) & x == y }
dup <- !is.na(docs$duplicado_de[match(idx$ids, docs$id_anuncio)])
cand <- pc[!pc$reglas_ok & pc$coseno >= 0.80 & !dup[pc$i] & !dup[pc$j] &
             !en_ref(pc$id_a, pc$id_b), ]
cand <- head(cand[order(-cand$coseno), ], 30)
reglas <- c("marca", "tipo", "contenido", "unidades", "kit", "variante")
Cdf <- do.call(rbind, lapply(seq_len(nrow(cand)), function(r) {
  f <- reglas[!unlist(cand[r, reglas])]
  x <- fila(cand$id_a[r], cand$id_b[r], "descartado_por_reglas", "rechazada",
            paste("difiere:", paste(f, collapse = ", ")), round(cand$coseno[r], 3))
  x
}))
res <- rbind(A, Bdf, Cdf)
write.csv(res, "pares_revisados.csv", row.names = FALSE, fileEncoding = "UTF-8")
cat(nrow(A), "pares de referencia;", nrow(Bdf), "propuestas revisadas;", nrow(Cdf), "descartados revisados\n")
