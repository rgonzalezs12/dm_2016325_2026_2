library(testthat)

source("../texto.R", chdir = TRUE)

test_that("Fase 2 (Buscador): Documento relevante queda en top-1 en corpus sintético pequeño", {
  df_mini <- data.frame(
    id_anuncio = paste0("sint_", 1:5),
    comercio = c("Exito", "Jumbo", "Olimpica", "Exito", "Jumbo"),
    texto_original = c(
      "Arena sanitaria para gatos Mirringo aroma lavanda 10 kg",
      "Shampoo antipulgas Canamor para perro adulto x 400 ml",
      "Alimento seco Chunky perro cachorro pollo y arroz 1500 g",
      "Comida humeda Felix gato adulto atun en salsa 85 g",
      "Juguete pelota maciza de goma para perros medianos"
    ),
    precio = c(32000, 18500, 24000, 3900, 15000),
    fecha_consulta = rep("2026-11-15T06:00:00-0500", 5),
    stringsAsFactors = FALSE
  )

  idx_mini <- construir_indice_buscador(df_mini, min_df = 1L, min_df_bigrama = 1L)

  # Verificar que la matriz construida se mantiene en formato disperso (dgCMatrix)
  expect_s4_class(idx_mini$M_tf, "dgCMatrix")
  expect_s4_class(idx_mini$W_tfidf, "dgCMatrix")
  expect_s4_class(idx_mini$W_bm25, "dgCMatrix")

  # El documento con los términos de la consulta queda en primera posición en todas las estrategias
  for (est in c("tfidf_coseno", "bm25", "hibrido_bm25_atributos")) {
    res <- buscar_anuncios("champu antipulgas perro 400", idx_mini, estrategia = est, top_k = 5L)
    expect_gt(nrow(res$resultados), 0)
    expect_equal(res$resultados$id_anuncio[1], "sint_2")
    expect_equal(res$resultados$posicion[1], 1L)
  }

  # Consulta vacía devuelve mensaje claro y 0 filas
  res_vacia <- buscar_anuncios("   ", idx_mini, estrategia = "bm25")
  expect_equal(nrow(res_vacia$resultados), 0L)
  expect_true(!is.null(res_vacia$mensaje) && nchar(res_vacia$mensaje) > 0)
})

test_that("Fase 3 (Emparejamiento): Rechaza presentaciones o variantes distintas y acepta equivalentes", {
  df_pares_test <- data.frame(
    id_anuncio = c("A_400", "B_400", "B_700", "A_POLLO", "B_CORDERO"),
    comercio = c("Exito", "Jumbo", "Jumbo", "Exito", "Olimpica"),
    texto_original = c(
      "Shampoo Canamor Restauración para perros x 400 ml",
      "SHAMPOO CANAMOR PRO RESTAURACION PERROS 400ML",
      "Shampoo Canamor Restauración para perros 700 ml",
      "Comida humeda Dog Chow perro adulto sabor pollo 85 g",
      "Comida humeda Dog Chow perro adulto sabor cordero 85 g"
    ),
    stringsAsFactors = FALSE
  )

  emp <- emparejar_anuncios_comercios(df_pares_test, umbral = 0.35)

  # Debe aceptar el par equivalente de 400 mL entre Exito y Jumbo
  expect_true(any(emp$id_anuncio_1 == "A_400" & emp$id_anuncio_2 == "B_400"))

  # Debe RECHAZAR estrictamente 400 mL vs 700 mL aunque el texto sea casi idéntico
  expect_false(any(
    (emp$id_anuncio_1 == "A_400" & emp$id_anuncio_2 == "B_700") |
    (emp$id_anuncio_1 == "B_700" & emp$id_anuncio_2 == "A_400")
  ))

  # Debe RECHAZAR sabores distintos (pollo vs cordero) aunque compartan marca y 85 g
  expect_false(any(
    (emp$id_anuncio_1 == "A_POLLO" & emp$id_anuncio_2 == "B_CORDERO") |
    (emp$id_anuncio_1 == "B_CORDERO" & emp$id_anuncio_2 == "A_POLLO")
  ))
})
