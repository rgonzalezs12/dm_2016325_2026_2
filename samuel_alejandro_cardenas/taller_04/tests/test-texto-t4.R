raices_t4 <- c(".", "..", "../..")
raiz_t4 <- raices_t4[vapply(raices_t4, function(p) {
  file.exists(file.path(p, "texto.R"))
}, logical(1))][1L]
if (is.na(raiz_t4)) stop("No se encontró texto.R en el proyecto")
source(file.path(raiz_t4, "texto.R"), local = TRUE)

testthat::test_that("T4: normaliza HTML, tildes y mayusculas", {
  resultado <- normalizar_texto("<p>GEL ÍNTIMO DÚREX 50 ML</p>")
  testthat::expect_equal(resultado, "gel intimo durex 50 ml")
})

testthat::test_that("T4: reconoce paquetes y calcula contenido total", {
  p <- extraer_presentacion_t4("Pack x 3 de 200 g")
  testthat::expect_equal(p$unidades_paquete, 3)
  testthat::expect_equal(p$tamano_por_unidad, 200)
  testthat::expect_equal(p$contenido_total, 600)
  testthat::expect_identical(p$unidad, "g")
})

testthat::test_that("T4: corrige errores y conserva marcas y numeros", {
  corpus_prueba <- data.frame(
    texto_normalizado = c(
      "condones today lubricado 6 unidad",
      "condones durex clasico 3 unidad",
      "condones today real feel 6 unidad"
    ),
    marca_original = c("today", "durex", "today"),
    stringsAsFactors = FALSE
  )
  corregida <- corregir_consulta_t4("condonez durex 6", corpus_prueba)
  testthat::expect_equal(corregida, "condones durex 6")
  testthat::expect_equal(corregir_consulta_t4("today 3", corpus_prueba), "today 3")
})

testthat::test_that("T4: el documento relevante aparece primero en TF-IDF", {
  textos <- c(
    "condones today 6 unidad",
    "gel lubricante durex 50 ml",
    "prueba embarazo digital"
  )
  corpus_prueba <- data.frame(
    comercio = c("Cafam", "Locatel", "Cruz Verde"),
    nombre_original = textos,
    texto_normalizado = textos,
    stringsAsFactors = FALSE
  )
  modelo <- list(
    corpus = corpus_prueba,
    palabras = crear_indice_tfidf(textos, metodo = "palabras")
  )
  resultado <- buscar_tfidf(modelo, "gel lubricante durex", metodo = "palabras", n = 3)
  testthat::expect_true(nrow(resultado) >= 1L)
  testthat::expect_equal(resultado$nombre_original[[1L]], "gel lubricante durex 50 ml")
  testthat::expect_equal(resultado$posicion[[1L]], 1L)
})

testthat::test_that("T4: no empareja presentaciones de 400 y 700 ml", {
  p <- function(contenido) {
    list(marca_extraida = "durex", variante_extraida = "natural",
         unidades_paquete = 1, unidad_extraida = "ml",
         contenido_total_extraido = contenido, tipo_t4 = "lubricante")
  }
  testthat::expect_false(compatibles_t4(p(400), p(700)))
  testthat::expect_true(compatibles_t4(p(400), p(400)))
})
