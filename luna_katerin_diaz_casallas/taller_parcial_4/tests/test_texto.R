source("../texto.R")

testthat::test_that("normaliza HTML, tildes y mayúsculas", {
  testthat::expect_equal(normalizar_texto("<b>Vitamina CÁ</b> 500 ML"), "vitamina ca 500 ml")
})

testthat::test_that("extrae una presentación múltiple", {
  x <- extraer_atributos_texto("Pack x 3 de 200 g")
  testthat::expect_equal(x$unidades_paquete, 3L)
  testthat::expect_equal(x$contenido_texto, 600)
  testthat::expect_equal(x$unidad_texto, "g")
})

testthat::test_that("corrige una palabra, pero conserva marca y número", {
  vocab <- c("champu", "pantene", "anticaspa")
  testthat::expect_equal(corregir_consulta("champu antikaspa", vocab), "champu anticaspa")
  testthat::expect_equal(corregir_consulta("pantene 500", vocab), "pantene 500")
})

testthat::test_that("TF-IDF prioriza el documento que contiene la consulta", {
  corpus <- data.frame(
    texto_normalizado = c("vitamina c natural", "shampoo anticaspa"),
    comercio = c("A", "B"), enlace = c("1", "2"),
    n_producto = c("uno", "dos"), precio = c(1, 2),
    fecha_extraccion = c("", ""), stringsAsFactors = FALSE
  )
  modelo <- crear_tfidf(corpus$texto_normalizado, min_df = 1)
  resultado <- rankear_anuncios("vitamina c", corpus, modelo, "tfidf")
  testthat::expect_equal(resultado$enlace[[1]], "1")
})

testthat::test_that("el emparejamiento rechaza presentaciones distintas", {
  corpus <- data.frame(
    comercio = c("CAFAM", "LA ALEMANA"),
    enlace = c("a", "b"),
    n_producto = c("Shampoo Pantene 400 ml", "Shampoo Pantene 700 ml"),
    texto_normalizado = c("shampoo pantene 400 ml", "shampoo pantene 700 ml"),
    precio = c(100, 120),
    fecha_extraccion = c("2026-01-01", "2026-01-01"),
    stringsAsFactors = FALSE
  )
  atributos <- I(list(
    extraer_atributos_texto(corpus$n_producto[[1]], marca_base = "pantene"),
    extraer_atributos_texto(corpus$n_producto[[2]], marca_base = "pantene")
  ))
  modelo <- crear_tfidf(corpus$texto_normalizado, min_df = 1)
  pares <- emparejar_anuncios(corpus, atributos, modelo, umbral = 0.1)
  testthat::expect_true(nrow(pares) >= 1)
  testthat::expect_true(all(pares$estado == "rechazada"))
})
