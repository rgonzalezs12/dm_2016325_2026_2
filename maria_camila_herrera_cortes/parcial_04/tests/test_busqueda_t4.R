library(testthat)
if (!exists("buscar_anuncios", mode = "function")) source(file.path("..", "texto.R"), encoding = "UTF-8")

mini <- function() {
  d <- data.frame(anuncio_id = 1:6, comercio = c("exito", "jumbo", "exito", "jumbo", "exito", "jumbo"),
    nom = c("Esmalte Masglo gel evolution linda 13.5 ml", "Removedor Lander tradicional 55 ml", "Esmalte Vogue efecto gel 14 ml",
            "Cortauñas Freestyle grande", "Removedor Lander tradicional 75 ml", "Lima curva Freestyle manicure"),
    marca = c("Masglo", "Lander", "Vogue", "Freestyle", "Lander", "Freestyle"), sku_nom = NA, des = NA, ficha = NA, stringsAsFactors = FALSE)
  atr <- atributos_anuncios(d, construir_gazetteer(d$marca)); atr$comercio <- d$comercio
  list(d = d, atr = atr, idx = construir_indice(atr))
}

test_that("corrige una palabra mal escrita pero no una marca del corpus ni un número", {
  m <- mini()
  expect_equal(corregir_consulta("esmlate masglo", m$idx)$corregida, "esmalte masglo")
  expect_equal(corregir_consulta("vogue 14 ml", m$idx)$corregida, "vogue 14ml")      # marca y medida intactas
  expect_equal(corregir_consulta("esmalte 349", m$idx)$corregida, "esmalte 349")
})

test_that("el documento que contiene los términos de la consulta queda en primer lugar (3 estrategias)", {
  m <- mini()
  for (e in c("tfidf", "bm25", "chars")) {
    r <- buscar_anuncios("removedor lander 55 ml", m$idx, e, k = 3)$resultados
    expect_equal(r$anuncio_id[1], 2L)
  }
  expect_match(buscar_anuncios("", m$idx)$mensaje, "Escriba")
  expect_equal(nrow(buscar_anuncios("shampoo anticaspa", m$idx, "tfidf")$resultados), 0)
})

test_that("el emparejamiento rechaza anuncios casi idénticos con presentaciones distintas (400 ml vs 700 ml)", {
  d <- data.frame(anuncio_id = 1:3, comercio = c("exito", "jumbo", "jumbo"),
    nom = c("Removedor Lander tradicional 400 ml", "Removedor Lander tradicional 700 ml", "Removedor Lander tradicional x400ml"),
    marca = "Lander", sku_nom = NA, des = NA, ficha = NA, stringsAsFactors = FALSE)
  atr <- atributos_anuncios(d, construir_gazetteer(d$marca)); atr$comercio <- d$comercio
  p <- emparejar_anuncios(atr, construir_indice(atr))
  expect_false(any(p$anuncio_a == 1 & p$anuncio_b == 2))
  expect_true(any(p$anuncio_a == 1 & p$anuncio_b == 3))       # el de 400 ml sí empareja con el de 400 ml
})

test_that("el precio por unidad no mezcla unidades", {
  pu <- precio_unitario(c(14000, 5000, NA), c(14, 1, 5), c("ml", "und", "g"))
  expect_equal(pu$precio_unitario, c(1000, 5000, NA)); expect_equal(pu$unidad_unitario, c("mL", "unidad", NA))
})
