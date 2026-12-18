# test_texto.R - pruebas del procesamiento de texto (taller 4)
# Juan Felipe Rojas - 2016325
# usan datos pequenos de ejemplo, no la base

library(testthat)

source(file.path("..", "texto.R"), local = TRUE)

## normalizacion
test_that("normalizar_texto quita html, tildes y mayusculas", {
  x <- "<p>Repelente <b>NIÑOS</b> Ácaros &amp; Más</p>"
  expect_equal(normalizar_texto(x), "repelente ninos acaros mas")
  expect_equal(normalizar_texto("Insecticida 1,5 L"), "insecticida 1500ml")
  expect_equal(normalizar_texto(NA), "")
})

test_that("los numeros y unidades no se pierden al tokenizar", {
  tok <- tokenizar(normalizar_texto("Repelente para niños x 120 ml"))[[1]]
  expect_true("120ml" %in% tok)
  expect_true("nino" %in% tok)
  expect_false("para" %in% tok)
  # "sin" no es stopword porque cambia el producto
  expect_true("sin" %in% tokenizar("repelente sin olor")[[1]])
})

## atributos
test_that("Pack x 3 de 200 g da 600 g y 3 unidades", {
  r <- extraer_contenido_pack(normalizar_texto("Pack x 3 de 200 g"))
  expect_equal(r$contenido_valor, 600)
  expect_equal(r$contenido_unidad, "g")
  expect_equal(r$n_unidades, 3)
  # si el tamano ya es el total no se multiplica
  r2 <- extraer_contenido_pack(normalizar_texto("Insecticida Aerosol x3 RAID 855 ml"))
  expect_equal(r2$contenido_valor, 855)
  expect_equal(r2$n_unidades, 3)
})

## correccion de la consulta
test_that("el corrector arregla una palabra mal escrita pero no marcas ni numeros", {
  vocab <- data.frame(termino = c("repelente", "insecticida", "nopikes", "400ml"),
                      df = c(50, 40, 2, 10))
  res <- corregir_consulta(c("repelnte", "nopikex", "500ml"), vocab, marcas = "nopikex")
  expect_equal(res[1], "repelente")
  expect_equal(res[2], "nopikex")   # es marca, aunque "nopikes" esta a distancia 1
  expect_equal(res[3], "500ml")     # tiene numero
})

## buscador
test_that("en un corpus pequeno el documento que corresponde queda primero", {
  docs <- c("Repelente spray niños Stay Off 120 ml",
            "Insecticida aerosol mata voladores Raid 400 ml",
            "Crema repelente family Bacterion 120 g")
  ind <- construir_indice(tokenizar(normalizar_texto(docs)), min_df_bigrama = 1)
  q <- tokenizar(normalizar_texto("insecticida para voladores"))[[1]]
  expect_equal(rankear(q, ind, "bm25")$fila[1], 2)
  expect_equal(rankear(q, ind, "tfidf")$fila[1], 2)
  q2 <- tokenizar(normalizar_texto("crema repelente"))[[1]]
  expect_equal(rankear(q2, ind, "tfidf")$fila[1], 3)
})

test_that("una consulta vacia da mensaje y no resultados", {
  r <- buscar("   ", obj = list())
  expect_null(r$resultados)
  expect_match(r$mensaje, "Escriba")
})

## emparejamiento
test_that("las reglas rechazan 400 ml contra 700 ml", {
  a <- data.frame(marca = "raid", contenido_valor = 400, contenido_unidad = "ml",
                  n_unidades = 1, variante = "volador", forma = "spray")
  b <- a
  b$contenido_valor <- 700
  expect_false(reglas_ok(a, b))
  b$contenido_valor <- 400
  expect_true(reglas_ok(a, b))
  b$variante <- "rastrero"
  expect_false(reglas_ok(a, b))
})

test_that("contenido_compatible no mezcla unidades con ml", {
  expect_false(contenido_compatible(3, "unidad", 3, "ml"))
  expect_true(contenido_compatible(120, "g", 120, "ml"))
  expect_true(contenido_compatible(NA, NA, 400, "ml"))
})
