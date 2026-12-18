# Pruebas del Taller 4 (texto.R). Datos pequeños de ejemplo; no usan la base de la entrega.

test_that("la normalización quita HTML, tildes y mayúsculas y conserva números con unidad", {
  x <- "<p><strong>CREMA DENTAL</strong> Protección&nbsp;Anticaries <br/>1,5 L ✨</p>"
  expect_equal(normalizar_base(x), "crema dental proteccion anticaries 1500ml")
  expect_equal(limpiar_html("<div>Hola <b>mundo</b></div>"), "Hola mundo")
  expect_equal(normalizar_base("Cepillo X 3 Und"), "cepillo x 3und")
})

test_that("un paquete múltiple da el contenido total y el número de unidades", {
  r <- extraer_contenido_t4(normalizar_base("Pack x 3 de 200 g"), "Crema dental")
  expect_equal(r$n_unidades, 3L); expect_equal(r$contenido_unitario, 200); expect_equal(r$contenido_total, 600)
  expect_equal(r$unidad, "g")
  r2 <- extraer_contenido_t4(normalizar_base("Crema Dental Colgate 2 x 75 ml"), "Crema dental")
  expect_equal(r2$contenido_total, 150); expect_equal(r2$n_unidades, 2L)
  # Éxito: el número entre paréntesis al final es el total del empaque
  r3 <- extraer_contenido_t4(normalizar_base("Crema Dental COLGATE x3und (225 ml)"), "Crema dental", total_al_final = TRUE)
  expect_equal(r3$contenido_total, 225); expect_equal(r3$contenido_unitario, 75)
  # en cepillos el contenido es el número de unidades; un número de modelo no cuenta
  r4 <- extraer_contenido_t4(normalizar_base("Cepillo Oral B Io Series 4 X1 Und"), "Cepillo dental eléctrico")
  expect_equal(r4$n_unidades, 1L); expect_equal(r4$unidad, "und")
})

test_that("la corrección arregla una palabra mal escrita y no toca marcas ni números", {
  cp <- corpus_juguete(rep(c("Cepillo dental suave", "Enjuague bucal sin alcohol 500 ml", "Crema dental Sensodyne 75 ml"), 6),
                       comercios = "exito", marcas = c(NA, NA, "Sensodyne"))
  gaz <- construir_gazetteer(cp); voc <- vocabulario_correccion(cp$documento, gaz)
  expect_equal(corregir_consulta("cepiyo dentl", voc)$corregida, "cepillo dental")
  expect_equal(corregir_consulta("enguague", voc)$corregida, "enjuague")
  expect_equal(corregir_consulta("sensodyne 500", voc)$corregida, "sensodyne 500")   # marca y número intactos
  expect_length(corregir_consulta("sensodyne 500", voc)$cambios, 0)
})

test_that("en un corpus pequeño el documento con los términos de la consulta queda primero", {
  docs <- c("Cepillo dental eléctrico recargable", "Enjuague bucal menta sin alcohol 500 ml",
            "Crema dental blanqueadora 75 ml", "Seda dental con cera 50 m")
  bm <- modelo_bm25(docs); tf <- modelo_tfidf_car(docs, min_df = 1L, max_df_prop = 1)
  expect_equal(which.max(puntajes_bm25(bm, "enjuague sin alcohol")), 2L)
  expect_equal(which.max(puntajes_tfidf_car(tf, "enjuague sin alcohol")), 2L)
  expect_equal(which.max(puntajes_bm25(bm, "colutorio")), 2L)        # sinónimo del dominio
  obj <- list(anuncios = data.frame(anuncio_id = 1:4, precio_unitario = NA, unidad = NA), bm25 = bm, tfidf_car = tf,
              vocabulario = list(palabras = character(0), df = integer(0), protegidas = character(0)))
  expect_equal(buscar(obj, "   ")$estado, "vacia")
  expect_equal(buscar(obj, "zzzz qqqq", "bm25")$estado, "sin_resultados")
})

test_that("el emparejamiento rechaza dos anuncios casi idénticos con presentaciones distintas", {
  cp <- corpus_juguete(c("Shampoo Pantene Restauración x 400 ml", "SHAMPOO PANTENE PRO-V RESTAURACION 400ML",
                         "Shampoo Pantene Restauración 700 ml"),
                       comercios = c("a", "b", "b"), marcas = "Pantene")
  gaz <- construir_gazetteer(cp); at <- extraer_atributos(cp, gaz)
  W <- modelo_nombres(normalizar_base(cp$nombre), max_df_prop = 1)$W   # corpus de 3 anuncios: sin tope de df
  cand <- candidatos_pares(at, W, piso = 0)
  expect_equal(cand$motivo_rechazo[cand$anuncio_b == 3], "contenido distinto o desconocido")
  sel <- seleccionar_pares(cand, umbral = 0.3)
  expect_equal(nrow(sel), 1L); expect_equal(c(sel$anuncio_a, sel$anuncio_b), c(1L, 2L))
})

test_that("la ficha técnica no deja pasar identificadores y las marcas se unifican con Levenshtein", {
  f <- '{"ean": ["7702010631795"], "Referencia": ["CO01775A"], "Marca": ["ORAL B"], "Tipo de Cepillo": ["Manual"]}'
  txt <- ficha_descriptiva(f)
  expect_false(grepl("7702010631795|CO01775A", txt)); expect_true(grepl("ORAL B", txt))
  u <- unificar_marcas(c("loreal", "loreal paris", "l oreal", "sensodyne", "sensodine"), frec = c(5, 2, 1, 9, 1))
  expect_equal(length(unique(u$canonica[1:3])), 1L)
  expect_equal(u$canonica[5], "sensodyne")
})

test_that("las métricas del buscador y de los pares se calculan como en el enunciado", {
  m <- data.frame(consulta = rep(c("q1", "q2"), each = 5), estrategia = "bm25", posicion = rep(1:5, 2),
                  anuncio_id = 1:10, relevante = c(0, 1, 1, 0, 0, 0, 0, 0, 0, 0))
  r <- metricas_buscador(m)$resumen
  expect_equal(r$precision_5, (2 / 5 + 0) / 2); expect_equal(r$mrr_5, (1 / 2 + 0) / 2)
  p <- prf_pares(data.frame(anuncio_a = c(1, 3), anuncio_b = c(2, 4)), data.frame(anuncio_a = c(1, 5), anuncio_b = c(2, 6)), 1:6)
  expect_equal(c(p$precision, p$exhaustividad), c(0.5, 0.5))
})
