# =============================================================================
# crear_referencia_atributos.R  -  Referencia revisada a mano para evaluar la
# extraccion de atributos (Taller 4, 4.2). Genera referencia_atributos.csv.
#  - 93 anuncios de los 31 productos comparables: marca, contenido, unidad y
#    variante se leyeron del nombre de cada anuncio (el id_comun solo sirvio de
#    ayuda para escribirlos y cada fila se reviso contra el nombre).
#  - 30 anuncios NO comparables elegidos al azar (semilla 2026): etiquetados
#    leyendo solo el nombre, SIN mirar la salida del extractor.
# Las etiquetas describen lo que dice el anuncio:
#   marca_clave: marca en minusculas sin espacios (NA si el nombre no la trae)
#   contenido_valor/unidad: total de la presentacion en mL, g o unidad
#   n_unidades: numero de unidades SOLO si el anuncio lo declara (NA si no)
#   variante: palabras que distinguen el producto (sabor, linea, etapa...), sin
#             marca, tipo de producto, tamano ni envase.
# =============================================================================
suppressPackageStartupMessages({ library(DBI); library(RSQLite) })
con <- dbConnect(SQLite(), "comparador_precios.sqlite")
d <- dbGetQuery(con, "SELECT d.id_anuncio, d.comercio, d.producto, v.id_comun
                      FROM documentos_texto d JOIN v_ultimo_precio v
                        ON v.comercio = d.comercio AND v.url = d.url")

# ---- 93 comparables (derivado de id_comun y revisado contra el nombre) --------
comp <- d[!is.na(d$id_comun), ]
rx <- "^([a-z]+)-([a-z-]+?)-([0-9]+)-(ml|g)-(.*)$"
mm <- regmatches(comp$id_comun, regexec(rx, comp$id_comun))
stopifnot(all(lengths(mm) == 6))
ref1 <- data.frame(
  id_anuncio = comp$id_anuncio, comercio = comp$comercio, producto = comp$producto,
  muestra = "comparable",
  marca_clave = ifelse(vapply(mm, `[`, "", 2) == "johnson", "johnsons", vapply(mm, `[`, "", 2)),
  contenido_valor = as.numeric(vapply(mm, `[`, "", 4)),
  contenido_unidad = vapply(mm, `[`, "", 5),
  n_unidades = ifelse(grepl("tripack", comp$producto, ignore.case = TRUE), 3L, NA_integer_),
  variante = gsub("-", " ", vapply(mm, `[`, "", 6)),
  stringsAsFactors = FALSE)

# ---- 30 no comparables (etiquetas manuales) -------------------------------------
m <- function(id, marca, valor, unidad, n, variante)
  data.frame(id_anuncio = as.character(id), marca_clave = marca, contenido_valor = valor,
             contenido_unidad = unidad, n_unidades = as.integer(n), variante = variante,
             stringsAsFactors = FALSE)
NAc <- NA_character_; NAn <- NA_real_
man <- rbind(
  m(7, "johnsons", 400, "ml", NA, "manzanilla"),
  m(19, "medihealth", 150, "g", NA, "alergibon delicada kids"),
  m(34, "muss", 400, "ml", NA, "kids manzanilla"),
  m(51, "blendit", 500, "ml", NA, "blend fabulous kids oscuro"),
  m(57, "cmscosmos", NAn, NAc, NA, "iron man kids marvel micelar"),
  m(59, "blendit", 1250, "ml", 3, "desenredante kids liso oscuro romero"),
  m(62, "suavinex", 300, "ml", NA, "kids"),
  m(63, "suavinex", 200, "ml", NA, "kids"),
  m(64, "muss", 400, "ml", NA, "manzanilla seda"),
  m(78, "pigeon", 200, "ml", NA, "agua base gel"),
  m(81, "sabrinacarpenter", 236.6, "ml", NA, "cherry"),
  m(96, "dove", 225, "g", 3, "barra humectacion sensible"),
  m(119, "babysoft", 750, "ml", NA, "cuidado delicado"),
  m(130, "johnsons", 750, "ml", NA, "oscuro"),
  m(138, "babysoft", 400, "ml", NA, "docil sin nudos"),
  m(164, NAc, 400, "ml", NA, "cremoso sin lagrimas"),
  m(165, "johnsons", 330, "g", NA, "original"),
  m(168, "johnsons", 330, "g", NA, "avena"),
  m(178, NAc, NAn, NAc, NA, "humectante miel avena"),
  m(181, "cerave", 237, "ml", NA, ""),
  m(205, "muss", 400, "ml", NA, "rizos kids"),
  m(218, "arrurru", 750, "ml", NA, "suaviza humecta"),
  m(226, "arrurru", 2, "unidad", 2, "original rosada jabon"),
  m(233, "arrurru", 2, "unidad", 2, "claro"),
  m(247, "personalchoice", 650, "ml", NA, ""),
  m(248, "personalchoice", 300, "ml", NA, "blue"),
  m(260, "johnsons", 180, "ml", NA, "glicerina"),
  m(395, "lander", 800, "ml", NA, ""),
  m(521, "dove", 400, "ml", NA, "humectacion sensible"),
  m(649, "muss", 400, "ml", NA, "romero seda"))
ref2 <- merge(d[, c("id_anuncio", "comercio", "producto")], man, by = "id_anuncio")
ref2$muestra <- "aleatoria"
ref2 <- ref2[, names(ref1)]
ref <- rbind(ref1, ref2)
ref$revisor <- "Claude Code (revision asistida; verificar muestra)"
write.csv(ref, "referencia_atributos.csv", row.names = FALSE, fileEncoding = "UTF-8", na = "")
cat(nrow(ref1), "comparables +", nrow(ref2), "aleatorios\n")
