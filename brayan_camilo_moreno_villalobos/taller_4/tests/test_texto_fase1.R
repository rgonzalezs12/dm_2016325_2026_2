library(testthat)

source("../texto.R", chdir = TRUE)

test_that("Fase 1.1: Normalización limpia HTML, tildes, mayúsculas y preserva unidades", {
  crudo <- "<div class='title'>Champú Anticaspa &amp; Salmón X 1.000 ML</div>"
  limpio <- normalizar_texto(crudo)

  expect_false(grepl("<|>", limpio))
  expect_false(grepl("[ÁÉÍÓÚáéíóúA-Z]", limpio))
  expect_true(grepl("\\bchampu\\b", limpio))
  expect_true(grepl("\\banticaspa\\b", limpio))
  expect_true(grepl("\\bsalmon\\b", limpio))
  expect_true(grepl("\\b1000ml\\b", limpio))

  # Verificar que modificadores críticos ("sin", "con", "para") se conservan
  mod_txt <- normalizar_texto("Snack SIN azúcar CON salmón PARA perro adulto")
  expect_true(grepl("\\bsin\\b", mod_txt))
  expect_true(grepl("\\bcon\\b", mod_txt))
  expect_true(grepl("\\bpara\\b", mod_txt))
})

test_that("Fase 1.2: Extracción de atributos calcula contenido total y unidades en paquetes múltiples", {
  ejemplos <- c(
    "Pack x 3 de 200 g Alimento Húmedo Chunky Pollo",
    "2 unidades de 400 g Comida Perro Pedigree Carne",
    "Caja x 30 tabletas Suplemento Mascotas",
    "Alimento para gatos Cat Chow adultos activos carne x1.5kg",
    "Alimento Chunky Delidog con trozos de pavo x100g"
  )
  res <- extraer_atributos_corpus(ejemplos)

  # "Pack x 3 de 200 g" -> 600 g y 3 unidades
  expect_equal(res$contenido[1], 600)
  expect_equal(res$unidad[1], "g")
  expect_equal(res$num_unidades[1], 3L)
  expect_equal(res$marca_extraida[1], "CHUNKY")

  # "2 unidades de 400 g" -> 800 g y 2 unidades
  expect_equal(res$contenido[2], 800)
  expect_equal(res$unidad[2], "g")
  expect_equal(res$num_unidades[2], 2L)
  expect_equal(res$marca_extraida[2], "PEDIGREE")

  # "Caja x 30 tabletas" -> 30 unidad y 30 unidades
  expect_equal(res$contenido[3], 30)
  expect_equal(res$unidad[3], "unidad")
  expect_equal(res$num_unidades[3], 30L)

  # Prefijo "x" pegado al número decimal o entero ("x1.5kg" -> 1500 g; "x100g" -> 100 g)
  expect_equal(res$contenido[4], 1500)
  expect_equal(res$unidad[4], "g")
  expect_equal(res$contenido[5], 100)
  expect_equal(res$unidad[5], "g")
})

test_that("Fase 1.3: Corrector ortográfico corrige erratas sin alterar marcas válidas ni números", {
  corpus_sintetico <- c(
    "Shampoo anticaspa para perro adulto 400 ml",
    "Shampoo anticaspa suave mascota 400 ml",
    "Alimento seco Chunky adulto salmon 1500 g",
    "Alimento seco Chunky cachorro pollo 1500 g",
    "Protector solar para mascotas 200 ml",
    "Protector solar hidratante perro 200 ml"
  )
  modelo <- construir_vocabulario_corrector(corpus_sintetico, min_df_vocab = 2L)

  r1 <- corregir_consulta("champu antikaspa chunky 400", modelo)
  expect_true(r1$hubo_correccion)
  expect_equal(r1$consulta_corregida, "champu anticaspa chunky 400")

  # Una consulta con marca válida y números bien escritos no se altera
  r2 <- corregir_consulta("chunky salmon 1500g", modelo)
  expect_false(r2$hubo_correccion)
  expect_equal(r2$consulta_corregida, "chunky salmon 1500g")
})
