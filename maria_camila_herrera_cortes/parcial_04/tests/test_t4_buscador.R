# tests/test_t4_buscador.R -- Taller 4, Sección F: pruebas unitarias del buscador y helpers
# Ejecutar con: testthat::test_file("tests/test_t4_buscador.R")

library(testthat)

# Cargar helpers desde la raíz del proyecto si existen
ruta_raiz <- if (file.exists("mod_buscador.R")) "." else ".."
if (file.exists(file.path(ruta_raiz, "mod_buscador.R"))) {
  source(file.path(ruta_raiz, "mod_buscador.R"), encoding = "UTF-8")
}

test_that("extraer_col_precio maneja precio_cop, precio y ausencia de columnas", {
  df1 <- data.frame(anuncio_id = 1:2, precio_cop = c(12000, 25000))
  expect_equal(extraer_col_precio(df1), c(12000, 25000))

  df2 <- data.frame(anuncio_id = 1:2, precio = c("15000", "30000"), stringsAsFactors = FALSE)
  expect_equal(extraer_col_precio(df2), c(15000, 30000))

  df3 <- data.frame(anuncio_id = 1:2)
  expect_true(all(is.na(extraer_col_precio(df3))))
  expect_equal(length(extraer_col_precio(df3)), 2L)

  expect_equal(extraer_col_precio(data.frame()), numeric(0))
  expect_equal(extraer_col_precio(NULL), numeric(0))
})

test_that("extraer_col_fecha maneja fecha_hora_consulta, fecha y ausencia de columnas", {
  df1 <- data.frame(anuncio_id = 1:2, fecha_hora_consulta = c("2026-12-10 08:00", "2026-12-11 09:00"))
  expect_equal(extraer_col_fecha(df1), c("2026-12-10 08:00", "2026-12-11 09:00"))

  df2 <- data.frame(anuncio_id = 1:2, fecha = c("2026-12-10", "2026-12-11"))
  expect_equal(extraer_col_fecha(df2), c("2026-12-10", "2026-12-11"))

  df3 <- data.frame(anuncio_id = 1:2)
  expect_true(all(is.na(extraer_col_fecha(df3))))
  expect_equal(extraer_col_fecha(NULL), character(0))
})

test_that("buscar_respaldo_indice encuentra coincidencias exactas y parciales", {
  atr_mock <- data.frame(
    anuncio_id = c(101L, 102L, 103L, 104L),
    nom = c(
      "Esmalte Masglo Gel Evolution",
      "Removedor Masglo 60 ml",
      "Base Fortalecedora Vogue",
      "Lima Profesional Doble Cara"
    ),
    marca = c("Masglo", "Masglo", "Vogue", "Genérica"),
    stringsAsFactors = FALSE
  )
  idx_mock <- list(
    anuncio_id = atr_mock$anuncio_id,
    texto_limpio = tolower(paste(atr_mock$nom, atr_mock$marca))
  )

  # Coincidencia exacta multi-token
  r1 <- buscar_respaldo_indice("esmalte masglo", idx_mock, atr_mock, k_num = 5L)
  expect_s3_class(r1, "data.frame")
  expect_equal(r1$anuncio_id[1], 101L)
  expect_true(r1$puntaje[1] > r1$puntaje[2])

  # Coincidencia parcial en escritura ("remove" -> "removedor")
  r2 <- buscar_respaldo_indice("remove", idx_mock, atr_mock, k_num = 5L)
  expect_s3_class(r2, "data.frame")
  expect_equal(r2$anuncio_id[1], 102L)

  # Sin coincidencias
  r3 <- buscar_respaldo_indice("shampoo", idx_mock, atr_mock, k_num = 5L)
  expect_null(r3)
})

test_that("buscar_respaldo_indice respeta k_num y entradas vacías", {
  atr_mock <- data.frame(
    anuncio_id = 1:5,
    nom = paste("Esmalte tono", 1:5),
    marca = rep("Masglo", 5),
    stringsAsFactors = FALSE
  )
  idx_mock <- list()

  r_k <- buscar_respaldo_indice("esmalte", idx_mock, atr_mock, k_num = 2L)
  expect_equal(nrow(r_k), 2L)

  expect_null(buscar_respaldo_indice("   ", idx_mock, atr_mock, k_num = 5L))
  expect_null(buscar_respaldo_indice("esmalte", NULL, atr_mock, k_num = 5L))
  expect_null(buscar_respaldo_indice("esmalte", idx_mock, atr_mock[0, ], k_num = 5L))
})

test_that("integración con buscar_anuncios si existen texto.R e indice.rds", {
  ruta_texto <- file.path(ruta_raiz, "texto.R")
  ruta_idx   <- file.path(ruta_raiz, "objetos_t4", "indice.rds")
  skip_if_not(file.exists(ruta_texto) && file.exists(ruta_idx), "texto.R o indice.rds no disponibles")

  source(ruta_texto, encoding = "UTF-8")
  idx <- readRDS(ruta_idx)

  for (est in c("bm25", "tfidf")) {
    r <- buscar_anuncios("esmalte masglo gel evolution", idx, est, k = 10)
    expect_type(r, "list")
    expect_true("resultados" %in% names(r))
    expect_s3_class(r$resultados, "data.frame")
    expect_true(nrow(r$resultados) > 0)
    expect_true(all(c("anuncio_id", "puntaje") %in% names(r$resultados)))
  }
})
