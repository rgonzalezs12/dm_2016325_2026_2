library(testthat)
if (!exists("normalizar_texto", mode = "function")) source(file.path("..", "texto.R"), encoding = "UTF-8")

atr1 <- function(nom, marca = "X") {
  d <- data.frame(anuncio_id = 1L, nom = nom, sku_nom = NA, marca = marca, des = NA, ficha = NA, stringsAsFactors = FALSE)
  atributos_anuncios(d, construir_gazetteer(marca))
}

test_that("normaliza HTML, emojis, tildes y mayúsculas", {
  expect_equal(normalizar_texto("<p>Esmalte&nbsp;<b>VITÚ</b> Uñas \U0001F600</p>"), "esmalte vitu unas")
})

test_that("las presentaciones se canonizan sin perder número ni unidad", {
  expect_equal(normalizar_texto("Esmalte x13 5ml"), "esmalte 13.5ml")
  expect_equal(normalizar_texto("Shampoo 1,5 L"), "shampoo 1500ml")
  expect_equal(normalizar_texto("Removedor 1.000 ml"), "removedor 1000ml")
  expect_equal(normalizar_texto("Esmalte (14  ml)"), "esmalte 14ml")
})

test_that("'sin acetona' no se confunde con 'con acetona' y 'cortauñas' se escribe de una sola forma", {
  expect_true("sin_acetona" %in% tokenizar(normalizar_texto("Removedor sin acetona"))[[1]])
  expect_false(identical(normalizar_texto("Removedor sin acetona"), normalizar_texto("Removedor con acetona")))
  expect_equal(normalizar_texto("Corta Uña Grande"), normalizar_texto("Cortauñas grande"))
})

test_that("extrae contenido en paquetes múltiples", {
  a <- atr1("Pack x 3 de 200 g")
  expect_equal(c(a$contenido_unitario, a$n_unidades, a$contenido_total), c(200, 3, 600)); expect_equal(a$unidad, "g")
  b <- atr1("2 unidades de 400 g"); expect_equal(b$contenido_total, 800)
  d <- atr1("Esmalte Vitú 10 Free Tono 9 x8ml"); expect_equal(c(d$contenido_total, d$n_unidades), c(8, 1)); expect_equal(d$tono, "9")
})

test_that("las variantes de escritura de una marca se unifican y marcas distintas no", {
  g <- construir_gazetteer(c("L'Oréal", "LOREAL", "Loreal", "Vogue", "Vouge", "Masglo", rep("Belier", 20), rep("Belimar", 20)))
  t <- setNames(g$tabla$marca_clave, g$tabla$clave)
  expect_equal(length(unique(t[c("loreal")])), 1)
  expect_equal(unname(t["vouge"]), "vogue")
  expect_false(t["belier"] == t["belimar"])
})


