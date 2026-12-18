# Pruebas del módulo de texto del Taller 4. Usan datos pequeños de ejemplo,
# nunca la base de la entrega.

test_that("la normalización elimina HTML, tildes y mayúsculas", {
  expect_equal(limpiar_html("<p>Chocolatina&nbsp;JET</p>"), "Chocolatina JET")
  expect_equal(normalizar_texto("<b>Chocolatina</b> JET (500 gr)"), "chocolatina jet 500 gr")
  expect_equal(normalizar_texto("Gomitas TRULULÚ ácidas"), "gomitas trululu acidas")
  expect_false(grepl("<", normalizar_texto("<div>Chocolate</div>")))
})

test_that("el contenido de un paquete múltiple se multiplica", {
  r <- extraer_contenido("Pack x 3 de 200 g")
  expect_equal(r$total, 600)
  expect_equal(r$unidad, "g")
  expect_equal(r$unidades, 3)

  r2 <- extraer_contenido("Chocolatina 12x80g")
  expect_equal(r2$total, 960)
  expect_equal(r2$unidades, 12)

  r3 <- extraer_contenido("Caja x 30 tabletas")
  expect_equal(r3$total, 30)
  expect_equal(r3$unidad, "unidad")
})

test_that("la consulta se corrige sin tocar marcas ni números", {
  vocab <- c("chocolate", "corona", "gomitas", "trululu", "chicle", "trident")
  df <- setNames(rep(10L, length(vocab)), vocab)
  marcas <- c("CORONA", "TRIDENT", "TRULULU")

  corregida <- corregir_consulta("choclate corona", vocab, df, marcas)
  expect_equal(corregida$corregida, "chocolate corona")
  expect_true(corregida$aplicada)

  intacta <- corregir_consulta("corona 500", vocab, df, marcas)
  expect_equal(intacta$corregida, "corona 500")
  expect_false(intacta$aplicada)
})

test_that("el documento con los términos de la consulta queda primero", {
  docs <- data.frame(
    id_documento = c("a", "b", "c"),
    id_comercio = c("carulla", "jumbo", "olimpica"),
    comercio = c("Carulla", "Jumbo", "Olímpica"),
    nombre_limpio = c("chocolate corona 500 g", "gomitas trululu 100 g",
                      "chicles trident menta"),
    contenido_total = c(500, 100, 16),
    unidad_normalizada = c("g", "g", "g"),
    precio_cop = c(10000, 5000, 3000),
    precio_por_unidad = c(20, 50, 187.5),
    fecha_consulta = rep("2026-11-12T00:00:00-05:00", 3),
    url_producto = rep("", 3),
    marca = c("CORONA", "TRULULU", "TRIDENT"),
    stringsAsFactors = FALSE
  )
  tokens <- tokenizar(docs$nombre_limpio, ngramas = c(1, 2))
  tfidf <- construir_tfidf(tokens, min_df = 1, max_df = 1)
  tfidf$mat <- normalizar_filas(tfidf$mat)
  bm25 <- construir_bm25(tokens, tfidf$vocab)
  caracteres <- construir_tfidf_caracteres(docs$nombre_limpio, n = 3:5,
                                           min_df = 1, max_df = 1)
  caracteres$mat <- normalizar_filas(caracteres$mat)
  objetos <- list(docs = docs, tfidf = tfidf, bm25 = bm25,
                  tfidf_caracteres = caracteres,
                  gazetteer = construir_gazetteer(docs$marca))
  res <- buscar("chocolate corona", objetos, "tfidf", n = 3, corregir = FALSE)
  expect_equal(res$resultados$id_documento[1], "a")
  expect_gt(res$resultados$puntaje[1], 0)
})

test_that("el emparejamiento rechaza presentaciones de distinto tamaño", {
  docs <- data.frame(
    id_documento = c("a", "b"),
    id_comercio = c("carulla", "jumbo"),
    nombre_limpio = c("chocolate corona 400 ml", "chocolate corona 700 ml"),
    marca = c("CORONA", "CORONA"),
    contenido_total = c(400, 700),
    contenido_unidad = c("ml", "ml"),
    contenido_unidades = c(NA_integer_, NA_integer_),
    variante = c(NA_character_, NA_character_),
    stringsAsFactors = FALSE
  )
  tokens <- tokenizar(docs$nombre_limpio, ngramas = 1)
  mat <- construir_tfidf(tokens, min_df = 1, max_df = 1)
  mat$mat <- normalizar_filas(mat$mat)
  pares <- emparejar_documentos(docs, mat$mat, umbral = 0.50)
  expect_equal(nrow(pares), 0)
})

test_that("el buscador avisa cuando la consulta está vacía", {
  res <- buscar("   ", list(), "tfidf", n = 5)
  expect_equal(nrow(res$resultados), 0)
  expect_match(res$mensaje, "Escriba")
})
