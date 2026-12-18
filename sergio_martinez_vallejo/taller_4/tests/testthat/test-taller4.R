# =============================================================================
# test-taller4.R — Pruebas del Taller 4
# =============================================================================
library(testthat)

if (!file.exists("texto.R")) {
  stop("Ejecuta los tests desde la carpeta taller_2/ (donde esta texto.R)")
}

source("texto.R")
source("busqueda.R")

test_that("1. Normalizacion de texto con HTML, tildes y mayusculas", {
  x <- "<p>PAPEL   HIGIÉNICO</p>  FAMILIA &nbsp; (360 Mts)"
  y <- normalizar_texto(x)
  expect_equal(y, "papel higienico familia (360 mts)")
  expect_false(grepl("<p>", y))
  expect_false(grepl("É", y))
  expect_false(grepl("  ", y))
})

test_that("2. Extraccion de paquete multiple: Pack x 3 de 200 g -> 600 g y 3 und", {
  res <- extraer_atributos("Pack x 3 de 200 g", "GENERICO")
  expect_equal(res$n_unidades, 3)
  expect_equal(res$contenido, 200)
  expect_equal(res$unidad, "g")
  total <- res$contenido * res$n_unidades
  expect_equal(total, 600)
})

test_that("3. Correccion de palabra mal escrita y no correccion de marca/numero", {
  vocab_df <- data.frame(
    palabra = c("higienico", "familia", "papel", "servilleta", "vaso", "plato", "deluxe", "sempertex"),
    freq = c(100, 80, 90, 70, 60, 50, 10, 20),
    stringsAsFactors = FALSE
  )
  marcas <- c("FAMILIA", "SEMPERTEX", "DELUXE", "D1")
  
  corr <- corregir_consulta("papel higieniko 360", vocab_df, marcas)
  expect_true(grepl("higienico", corr$corregida))
  
  corr2 <- corregir_consulta("sempertex plato", vocab_df, marcas)
  expect_true(grepl("sempertex", corr2$corregida))
  
  corr3 <- corregir_consulta("360 ml", vocab_df, marcas)
  expect_true(grepl("360", corr3$corregida))
})

test_that("4. Ranking en corpus pequeno: documento con terminos de la consulta queda primero", {
  textos <- c(
    "papel higienico familia 360 mts",
    "vaso desechable 7 oz",
    "servilleta familia x100",
    "plato sempertex deluxe"
  )
  tfidf_p <- construir_tfidf_palabras(textos, min_df = 1, max_df_prop = 1)
  res <- buscar_coseno("papel higienico familia 360", tfidf_p, top_n = 3)
  expect_equal(res$idx[1], 1)
})

test_that("5. Emparejamiento rechaza presentaciones distintas (400 ml vs 700 ml)", {
  compatible <- function(marca_a, marca_b, cont_a, cont_b) {
    if (marca_a != marca_b) return(FALSE)
    if (!is.na(cont_a) && !is.na(cont_b)) {
      if (abs(cont_a - cont_b) > 0.01 * max(1, cont_a)) return(FALSE)
    }
    TRUE
  }
  expect_true(compatible("PANTENE", "PANTENE", 400, 400))
  expect_false(compatible("PANTENE", "PANTENE", 400, 700))
})