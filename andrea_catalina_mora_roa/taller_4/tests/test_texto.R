# Pruebas del Taller 4 (texto.R). Usan ejemplos pequeños escritos aquí: nunca la base de la entrega.
# helper-base.R ya cargó los módulos del proyecto.

mini_corpus <- function() corpus_desde_texto(
  nombre = c("Ibuprofeno MK 400 Mg Caja x 10 Tabletas", "Ibuprofeno MK 400mg x 100 Tabletas", "Acetaminofén Genfar 500 Mg Caja x 100 Tabletas",
             "Diclofenaco Gel 1% MK Tubo x 50 g", "Voltaren Emulgel 1% x 50 g", "Voltaren Emulgel 1% x 100 g", "Dolex Niños 2+ Jarabe x 90 ml",
             "Naproxeno Genfar 250 Mg Caja x 10 Tabletas", "Aspirina 100 Mg x 28 Tabletas", "Acetaminofén MK 500 Mg x 16 Tabletas"),
  marca = c("Mk", "Mk", "Genfar", "Mk", "Voltaren", "Voltaren", "Dolex", "Genfar", "Aspirina", "Mk"),
  comercio = c("larebaja", "cafam", "locatel", "larebaja", "cafam", "locatel", "larebaja", "cafam", "locatel", "larebaja"))
mini_indice <- function() { d <- mini_corpus(); g <- construir_gazetteer(d); construir_indice(d, extraer_atributos(d, g), g) }

test_that("9. normaliza HTML, entidades, tildes, mayúsculas y unidades", {
  expect_equal(normalizar("<p><strong>ACETAMINOF&Eacute;N</strong>&nbsp;Niños</p>\n"), "acetaminofen ninos")
  expect_equal(normalizar_medidas(normalizar("Suero 1.000 ml")), "suero 1000ml")
  expect_equal(normalizar_medidas(normalizar("Jarabe 1,5 L")), "jarabe 1500ml")
  expect_true(all(c("500mg", "65mg", "10un") %in% tokenizar("Dolex Forte 500/65 mg X 10")[[1]]))
  # "sin" y los números no se pierden; las palabras vacías sí
  tk <- tokenizar("Pastillas sin azúcar para la garganta x 16")[[1]]
  expect_true(all(c("sinazucar", "16un") %in% tk)); expect_false("para" %in% tk)
  # el registro INVIMA y los códigos de barras no llegan al texto
  expect_false(grepl("[0-9]{6}", quitar_identificadores("Gel Registro Sanitario: 2021M-002615-R3 EAN 7702057612900")))
})

test_that("10. extrae el contenido de paquetes múltiples y promociones", {
  x <- contenido_texto(normalizar_medidas(normalizar(c(
    "Pack x 3 de 200 g", "2 unidades de 400 g", "Caja x 30 tabletas", "Pague 16 lleve 20 cápsulas", "Jarabe 150 mg / 5 ml x 100 ml",
    "12 Tabletas X 2Und", "Ibuprofeno 800g x 30 tabletas"))))
  expect_equal(x$contenido_total, c(600, 800, 30, 20, 100, 24, 30))
  expect_equal(x$unidad, c("g", "g", "unidad", "unidad", "mL", "unidad", "unidad"))
  expect_equal(x$n_unidades[1:3], c(3, 2, 30))
})

test_that("11. unifica las escrituras de una marca sin unir marcas distintas", {
  expect_gte(sim_lev("durafex", "duraflex"), UMBRAL_MARCA)
  expect_gte(sim_lev("athletics", "atletics"), UMBRAL_MARCA)
  expect_lt(sim_lev("dolofen", "diclofen"), UMBRAL_MARCA)
  a <- extraer_atributos(mini_corpus(), construir_gazetteer(mini_corpus()))
  expect_equal(a$marca[c(1, 3, 5, 7)], c("MK", "GENFAR", "VOLTAREN", "DOLEX"))
  expect_equal(a$concentracion[4], "1 %")
  expect_equal(a$poblacion[7], "edad2+nino")
})

test_that("12. corrige palabras mal escritas y respeta marcas, números y palabras de otra categoría", {
  v <- mini_indice()$corrector
  expect_equal(corregir_consulta("ibuprofno 400", v)$corregida, "ibuprofeno 400")
  expect_equal(corregir_consulta("voltarem gel", v)$corregida, "voltaren gel")
  expect_equal(corregir_consulta("tabeltas", v)$corregida, "tabletas")          # dos letras intercambiadas
  expect_false(corregir_consulta("Genfar", v)$cambio)
  expect_false(corregir_consulta("500 mg x 16", v)$cambio)
  expect_false(corregir_consulta("shampoo anticaspa", v)$cambio)
})

test_that("13. el documento con los términos de la consulta queda primero en las dos estrategias", {
  ix <- mini_indice()
  for (e in ESTRATEGIAS) {
    expect_equal(buscar(ix, "diclofenaco gel", e)$resultados$anuncio_id[1], 4)
    expect_equal(buscar(ix, "ibuprofeno 400 x 100 tabletas", e)$resultados$anuncio_id[1], 2)
    expect_equal(buscar(ix, "", e)$estado, "vacia")
    expect_equal(buscar(ix, "shampoo anticaspa 400 ml", e)$estado, "sin_resultados")   # 400 no basta
    expect_equal(buscar(ix, "ibuprofeno", e, permitidos = 1)$resultados$anuncio_id, 1)  # filtros del panel
  }
})

test_that("14. el emparejamiento acepta la misma presentación y rechaza otra casi idéntica", {
  d <- corpus_desde_texto(c("Shampoo Pantene Restauración x 400 ml", "SHAMPOO PANTENE RESTAURACION 400ML", "Shampoo Pantene Restauración 700 ml",
                            "Dolex Forte 500/65 mg x 10 Tabletas", "Dolex Avanzado 500 mg x 10 Tabletas"),
                          marca = c("Pantene", "Pantene", "Pantene", "Dolex", "Dolex"), comercio = c("larebaja", "cafam", "locatel", "larebaja", "cafam"))
  a <- extraer_atributos(d, construir_gazetteer(d)); p <- puntuar_pares(d, a)
  par <- paste(p$anuncio_a, p$anuncio_b)
  expect_true("1 2" %in% par); expect_gte(p$puntaje[par == "1 2"], UMBRAL_EMPAREJAR)
  expect_false(any(c("1 3", "2 3") %in% par))                                  # 400 ml frente a 700 ml
  expect_false("4 5" %in% par)                                                 # Forte frente a Avanzado
})

test_that("15. el más barato se señala por unidad de contenido, sin mezclar unidades", {
  x <- data.frame(relevante = c(TRUE, TRUE, TRUE, TRUE, FALSE), unidad = c("g", "g", "mL", "mL", "g"),
                  precio_unitario = c(1300, 900, 150, 120, 10), disponibilidad = c("disponible", "disponible", "disponible", "agotado", "disponible"))
  expect_equal(which(marcar_mas_barato(x)$mas_barato), c(2, 3))
})

test_that("16. Precision@5 y MRR@5", {
  expect_equal(precision_at(c(1, 0, 1, 0, 0)), 0.4)
  expect_equal(precision_at(c(1, 1)), 0.4)                                     # menos de 5 resultados
  expect_equal(rr_at(c(0, 1, 1, 0, 0)), 0.5)
  expect_equal(rr_at(c(0, 0, 0, 0, 0)), 0)
})
