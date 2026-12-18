for (f in c("config.R", "scraper.R", "comparables.R", "texto.R")) source(file.path("..", f), local = TRUE, encoding = "UTF-8")
test_that("normaliza HTML, tildes, mayúsculas y medidas", {
  expect_equal(normalizar_texto("<p>CHAMPÚ <b>Anticaspa</b> 1,5 L</p>"), "champu anticaspa 1500ml")
})
test_that("extrae el contenido total de paquetes múltiples", {
  a <- extraer_atributos(c("Pack x 3 de 200 g", "Soda x12und 300ml (3600 ml)", "AGUA*300 ML*12 UD."))
  expect_equal(a$contenido, c(600, 3600, 3600))
  expect_equal(a$unidades, c(3L, 12L, 12L))
})
test_that("los códigos no pasan al texto", {
  expect_false(grepl("070847036463", limpiar_descripcion("Referencia: 070847036463 Bebida")))
})
test_that("corrige errores sin tocar marcas ni números", {
  f <- table(c("gaseosa", "monsters"))
  expect_equal(corregir_consulta("gazeosa monster 500ml", f, "monster"), "gaseosa monster 500ml")
})
test_that("el documento con los términos de la consulta queda primero", {
  n <- c("Gaseosa cola 400 ml", "Agua con gas 600 ml", "Jugo de mora 1 L")
  at <- cbind(id_anuncio = c("a", "b", "c"), marca = NA_character_, extraer_atributos(n))
  idx <- construir_indice(at$id_anuncio, normalizar_texto(n), min_df = 1)
  for (e in c("bm25", "hibrida")) expect_equal(buscar("jugo mora", idx, at, e)$resultados$id_anuncio[1], "c")
})
test_that("el emparejamiento rechaza presentaciones distintas", {
  n <- c("Shampoo Pantene 400 ml", "Shampoo Pantene 700 ml", "SHAMPOO PANTENE 400ML")
  at <- cbind(id_anuncio = c("A|1", "B|2", "B|3"), marca = "pantene", extraer_atributos(n), variante = "BASE")
  expect_equal(emparejar(puntuar_pares(at, n), 0.2)$b, "B|3")
})
test_that("variantes: se tolera omitir gas pero no sin azúcar", {
  expect_equal(diag(variantes_compatibles(c("SIN_GAS", "SIN_AZUCAR"), c("BASE", "BASE"))), c(TRUE, FALSE))
  expect_false(variantes_compatibles("CON_GAS", "SIN_GAS")[1, 1])   # contradicción: no se empareja
})
