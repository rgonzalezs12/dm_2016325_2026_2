# Pruebas del indice, la correccion de consultas y la busqueda.
# Corpus pequeno escrito para la prueba (no son datos de la base).
raiz <- if (file.exists("../../texto.R")) "../.." else "."
source(file.path(raiz, "texto.R"), encoding = "UTF-8")

mini <- data.frame(
  id = c(11L, 12L, 13L, 14L, 15L, 16L),
  texto = c("Crema Corporal Lubriderm Humectacion Diaria x 400 ml",
            "Crema Corporal Lubriderm Reparacion Intensiva x 400 ml",
            "Crema Nivea Corporal Reafirmante Q10 x 400 ml",
            "Aceite corporal BIOOIL para cicatrices y estrias (60 ml)",
            "Crema Corporal Lubriderm Humectacion Diaria x 946 ml",
            "Exfoliante Corporal Ozu Almendras Avena Menta 230ml"),
  stringsAsFactors = FALSE)
idx <- construir_indice(mini$id, mini$texto, marcas_tokens = c("lubriderm", "nivea", "biooil", "ozu"))

test_that("el indice es disperso y tiene un documento por anuncio", {
  expect_s4_class(idx$palabras$X, "sparseMatrix")
  expect_equal(nrow(idx$palabras$X), 6)
  expect_equal(nrow(idx$char$X), 6)
  expect_true(all(idx$diagnostico$pct_no_cero < 100))
})

test_that("en un corpus pequeno la busqueda pone primero el anuncio correcto", {
  for (e in c("palabras", "bm25", "char")) {
    r <- buscar("lubriderm humectacion diaria 400 ml", idx, estrategia = e, n = 5)
    expect_equal(r$id_anuncio[1], 11L, info = e)
    expect_true(all(diff(r$puntaje) <= 0), info = e)
  }
  expect_equal(buscar("aceite bio oil cicatrices", idx, "bm25")$id_anuncio[1], 14L)
})

test_that("la correccion arregla palabras mal escritas y respeta marcas, numeros y palabras validas", {
  expect_equal(corregir_consulta("lubriderm humectasion", idx)$corregida, "lubriderm humectacion")
  expect_equal(corregir_consulta("crema lubrderm", idx)$corregida, "crema lubriderm")
  sin_cambio <- corregir_consulta("lubriderm 400 ml crema barata", idx)
  expect_false(sin_cambio$hubo_cambios)
  expect_equal(sin_cambio$corregida, "lubriderm 400ml crema barata")
  expect_false(corregir_consulta("ozu", idx)$hubo_cambios)
  # una palabra valida fuera del corpus no se cambia por otra parecida
  expect_false(corregir_consulta("cepillo dental", idx)$hubo_cambios)
})

test_that("consulta vacia, sin resultados y filtros de la app", {
  expect_match(attr(buscar("  ", idx), "mensaje"), "Escriba")
  r <- buscar("cepillo dental", idx, "bm25")
  expect_equal(nrow(r), 0); expect_match(attr(r, "mensaje"), "No hay")
  r <- buscar("lubriderm", idx, "bm25", ids = c(12L, 15L))
  expect_setequal(r$id_anuncio, c(12L, 15L))
  r <- buscar("lubriderm humectacion diaria", idx, "bm25", corregir = FALSE)
  expect_null(attr(r, "correccion"))
})

test_that("el mas barato por medida no mezcla ml con g", {
  m <- marcar_mas_barato(precio = c(40000, 30000, 10000, 9000),
                         cantidad_total = c(400, 200, 100, 60), medida = c("ml", "ml", "g", "ml"))
  expect_equal(m$precio_unitario, c(100, 150, 100, 150))
  expect_equal(m$mas_barato_por_medida, c(TRUE, FALSE, TRUE, FALSE))
})