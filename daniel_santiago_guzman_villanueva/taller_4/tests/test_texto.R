# Pruebas del módulo de texto (Taller 4). Datos pequeños escritos aquí; no
# usan la base de la entrega.
source("../texto.R", encoding = "UTF-8")

corpus_mini <- data.frame(
  doc_id = paste0("d", 1:6),
  comercio = c("locatel", "farmatodo", "colsubsidio", "locatel", "farmatodo", "colsubsidio"),
  nombre = c("Solución Renu Fresh Multipropósito Frasco x 355 ml",
             "Solucion Renufresh Multiproposito Frasco X 355ML",
             "Renu Fresh Solución Multiproposito FRASCO X 120 ML",
             "Gafas Foster Grant Ken Gun +2.50",
             "Gafas De Lectura KEN GUN 250 Para Hombre FOSTER GRANT Caja x 1",
             "Opti-Free Puremoist Solución Desinfectante FRASCO X 300 ML"),
  marca_original = c("Renu", "RENU", "BAUSCH", "Foster Grant", "Foster Grant", "ALCON"),
  presentacion = NA_character_,
  stringsAsFactors = FALSE
)

test_that("normaliza HTML, entidades, tildes, mayúsculas y borra identificadores", {
  x <- "<p>SOLUCI&Oacute;N <b>Multipropósito</b></p> EAN: 7702057707767 Registro Sanitario: 2014DM-0011209"
  expect_equal(normalizar_texto(x), "solucion multiproposito")
  expect_equal(normalizar_texto("Gafas  LECTURA +2.50"), "gafas lectura gradp2.5")
})

test_that("extrae el contenido total de un paquete múltiple", {
  m <- extraer_medidas(normalizar_texto("Pack x 3 de 200 g"))
  expect_equal(m$contenido, 600)
  expect_equal(m$n_unidades, 3)
  expect_equal(m$unidad, "g")
  m2 <- extraer_medidas(normalizar_texto("Lente de Contacto Acuvue Caja x 30 und"))
  expect_equal(c(m2$contenido, m2$n_unidades, m2$unidad), c("30", "30", "und"))
  m3 <- extraer_medidas(normalizar_texto("Solución x 1,5 L"))
  expect_equal(m3$contenido, 1500)
})

test_that("corrige una palabra mal escrita y no corrige marcas ni números", {
  tok <- tokenizar(corpus_mini$nombre, stopwords = FALSE, raiz = FALSE)
  voc <- vocabulario(tok)
  c1 <- corregir_consulta("solucoin renu", voc, marcas = "renu")
  expect_true(c1$cambio)
  expect_equal(c1$corregida, "solucion renu")
  c2 <- corregir_consulta("renu 355", voc, marcas = "renu")
  expect_false(c2$cambio)
  c3 <- corregir_consulta("biotrue 120", voc, marcas = c("renu", "biotrue"))
  expect_false(c3$cambio)                 # marca del gazetteer: no se toca
  expect_equal(c3$corregida, "biotrue 120")
})

test_that("el documento con los términos de la consulta queda primero", {
  gaz <- construir_gazetteer(corpus_mini$marca_original)
  prot <- unique(unlist(strsplit(gaz$variante, " ")))
  tok <- con_bigramas(tokenizar(corpus_mini$nombre, protegidas = prot))
  tf <- ajustar_tfidf(tok, min_df = 1, max_df_prop = 1)
  modelo <- list(tfidf = tf, bm25 = ajustar_bm25(tf$conteos), protegidas = prot, gaz = gaz,
                 atributos = extraer_atributos(corpus_mini, gaz))
  q <- normalizar_texto("opti free puremoist")
  for (e in c("tfidf", "bm25", "hibrida")) {
    r <- buscar(modelo, q, e, n = 3)
    expect_equal(r$doc[1], 6)
  }
  expect_equal(nrow(buscar(modelo, normalizar_texto("protector solar"), "bm25")), 0)
})

test_that("el emparejamiento rechaza anuncios casi idénticos con presentaciones distintas", {
  gaz <- construir_gazetteer(corpus_mini$marca_original)
  a <- extraer_atributos(corpus_mini, gaz)
  a$comercio <- corpus_mini$comercio
  X <- ajustar_tfidf(ngramas_caracteres(normalizar_texto(corpus_mini$nombre)), 1, 1)$X
  e <- emparejar(tcrossprod(X), a, umbral = 0.3)
  par <- function(i, j) any((e$propuestos$i == i & e$propuestos$j == j) |
                              (e$propuestos$i == j & e$propuestos$j == i))
  expect_true(par(1, 2))                       # Renu 355 ml en dos comercios
  expect_false(par(1, 3))                      # 355 ml frente a 120 ml
  expect_equal(e$candidatos$motivo_rechazo[e$candidatos$i == 1 & e$candidatos$j == 3], "contenido")
  expect_true(par(4, 5))                       # +2.50 escrito como "+2.50" y como "250"
})

test_that("el gazetteer une variantes de escritura de una marca con Levenshtein", {
  g <- construir_gazetteer(c("Foster Grant", "FOSTER GRANT", "Foster Gran", "Renu", "Renu Fresh"))
  expect_equal(g$marca[g$variante == "foster gran"], "foster grant")
  expect_equal(g$marca[g$variante == "renu fresh"], "renu")
})
