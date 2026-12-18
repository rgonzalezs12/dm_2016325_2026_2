# Pruebas del emparejamiento entre comercios.
# Corpus pequeno escrito para la prueba (no son datos de la base).
raiz <- if (file.exists("../../texto.R")) "../.." else "."
source(file.path(raiz, "texto.R"), encoding = "UTF-8")

mini <- data.frame(
  id = 1:6,
  comercio = c("Éxito", "Farmatodo", "La Rebaja", "Farmatodo", "La Rebaja", "Éxito"),
  texto = c("Crema corporal NIVEA hidratacion express (400 ml)",
            "Crema Nivea Corporal Hidratacion Express x 400 ml",
            "CREMA NIVEA CORPORAL HIDRATACION EXPRESS FRASCO X 700 ML",
            "Crema Corporal Lubriderm UV15 x 200 ml",
            "CREMA CORPORAL LUBRIDERM FPS 15 FRASCO X 200 ML",
            "Crema corporal LUBRIDERM proteccion solar FPS 15 (200 ml)"),
  stringsAsFactors = FALSE)
gaz <- construir_gazetteer_marcas(c("NIVEA", "Lubriderm"))
idx <- construir_indice(mini$id, mini$texto)
atr <- extraer_atributos(data.frame(id_anuncio = mini$id, texto_doc = mini$texto, marca_original = NA), gaz)
idx$atributos <- atr
p <- proponer_pares(pares_candidatos(idx, mini$comercio), umbral = 0.6)
par <- function(a, b) p[(p$id_anuncio_a == a & p$id_anuncio_b == b) | (p$id_anuncio_a == b & p$id_anuncio_b == a), ]

test_that("el emparejamiento rechaza 400 ml contra 700 ml aunque el texto sea casi igual", {
  x <- par(2, 3)
  expect_gt(x$sim_texto, 0.6)
  expect_false(x$regla_contenido)
  expect_false(x$propuesto)
})

test_that("el mismo producto en dos comercios se propone", {
  expect_true(par(1, 2)$propuesto)
})

test_that("UV15, FPS 15 y proteccion solar FPS 15 son la misma variante", {
  expect_equal(par(4, 5)$sim_variante, 1)
  expect_equal(par(4, 6)$sim_variante, 1)
  expect_true(all(c(par(4, 5)$propuesto, par(4, 6)$propuesto, par(5, 6)$propuesto)))
})

test_that("marcas distintas nunca se emparejan y cada par queda entre comercios distintos", {
  expect_false(any(p$propuesto & !p$regla_marca))
  expect_true(all(p$comercio_a != p$comercio_b))
})

test_that("los grupos unen los pares propuestos", {
  g <- grupos_equivalentes(p)
  expect_equal(length(unique(g$id_grupo[g$id_anuncio %in% c(4, 5, 6)])), 1)
  expect_false(3 %in% g$id_anuncio)
})
