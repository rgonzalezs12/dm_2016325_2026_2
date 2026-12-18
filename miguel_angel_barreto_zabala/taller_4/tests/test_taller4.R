# tests/test_taller4.R -- Pruebas unitarias del modulo NLP (Taller 4)
# Todas las pruebas unitarias usan datos sinteticos pequenos (sin depender de la base de entrega),
# mas una prueba de integracion liviana sobre las consultas y el servidor Shiny.

library(testthat)
library(tibble)
library(dplyr)

raiz <- if (file.exists("texto.R")) "." else ".."
source(file.path(raiz, "texto.R"), encoding = "UTF-8")

# ------------------------------------------------------------------------------
# 1. Normalizacion de texto con HTML, tildes, mayusculas y numero-unidad pegado
# ------------------------------------------------------------------------------
test_that("1. normalizar_texto limpia HTML, tildes, mayusculas y separa unidades", {
  crudo <- "<b>Shampoo Pantene&nbsp;PRO-V</b> Hidratación Intensiva 400mL (Edición Especial)!"
  limpio <- normalizar_texto(crudo, quitar_boilerplate = FALSE, quitar_stopwords = FALSE)
  expect_false(grepl("<[^>]+>", limpio))
  expect_false(grepl("[ÁÉÍÓÚáéíóúñÑ]", limpio))
  expect_equal(limpio, tolower(limpio))
  expect_true(grepl("\\b400 ml\\b", limpio))
  expect_true(grepl("shampoo pantene pro v hidratacion intensiva 400 ml edicion especial", limpio))
})

# ------------------------------------------------------------------------------
# 2. Extraccion de contenido y unidades en paquetes multiples y tabletas
# ------------------------------------------------------------------------------
test_that("2. extraer_contenido_y_unidades calcula correctamente paquetes multiples", {
  ejemplos <- c(
    "Pack x 3 de 200 g Galletas Integrales",
    "2 unidades de 400 g Avena en Hojuelas",
    "Acetaminofen Caja x 30 tabletas",
    "Freegen Prepack Gotas Oftalmicas Frasco 15+10Ml",
    "Lagrifresh Solucion Oftalmica 15 mL Pague 1 Lleve 2"
  )
  res <- extraer_contenido_y_unidades(ejemplos)

  expect_equal(res$contenido_valor_txt[1], 600)
  expect_equal(res$contenido_unidad_txt[1], "g")
  expect_equal(res$num_unidades_txt[1], 3L)

  expect_equal(res$contenido_valor_txt[2], 800)
  expect_equal(res$contenido_unidad_txt[2], "g")
  expect_equal(res$num_unidades_txt[2], 2L)

  expect_equal(res$contenido_valor_txt[3], 30)
  expect_equal(res$contenido_unidad_txt[3], "unidad")
  expect_equal(res$num_unidades_txt[3], 30L)

  expect_equal(res$contenido_valor_txt[4], 25)
  expect_equal(res$contenido_unidad_txt[4], "mL")
  expect_equal(res$num_unidades_txt[4], 2L)

  expect_equal(res$contenido_valor_txt[5], 30)
  expect_equal(res$contenido_unidad_txt[5], "mL")
  expect_equal(res$num_unidades_txt[5], 2L)
})

# ------------------------------------------------------------------------------
# 3. Correccion ortografica de consulta sin alterar palabras validas, marcas ni numeros
# ------------------------------------------------------------------------------
test_that("3. corregir_consulta corrige typos pero protege palabras validas, marcas y numeros", {
  vocab <- c("systane", "balance", "ultra", "gotas", "oftalmicas", "hialuronato", "sodico", "frasco", "ml", "10", "15")
  vfreq <- setNames(c(20, 10, 15, 50, 45, 18, 12, 60, 80, 30, 30), vocab)

  # Caso con errores de digitacion + numero y unidad
  c_typo <- corregir_consulta("sistan balanse 10 ml", vocab, vfreq)
  expect_true(c_typo$hubo_correccion)
  expect_equal(c_typo$corregida, "systane balance 10 ml")

  # Consulta valida: NO debe modificarse
  c_ok <- corregir_consulta("systane ultra 10 ml", vocab, vfreq)
  expect_false(c_ok$hubo_correccion)
  expect_equal(c_ok$corregida, "systane ultra 10 ml")

  # Consulta fuera de categoria con numeros: NO debe corromper palabras ni numeros
  c_fuera <- corregir_consulta("shampoo anticaspa 400 ml", vocab, vfreq)
  expect_false(c_fuera$hubo_correccion)
  expect_equal(c_fuera$corregida, "shampoo anticaspa 400 ml")
})

# ------------------------------------------------------------------------------
# 4. Corpus sintetico pequeno: documento relevante aparece primero en todas las estrategias
# ------------------------------------------------------------------------------
test_that("4. buscar_anuncios ubica el documento objetivo en posicion 1 en todas las estrategias", {
  corpus_toy <- tibble(
    id = 1:5,
    comercio = c("TiendaA", "TiendaB", "TiendaA", "TiendaC", "TiendaB"),
    nombre_original = c(
      "Systane Ultra Gotas Lubricantes Frasco 10 ml",
      "Optive Fusion Carboximetilcelulosa Frasco 15 ml",
      "Hylo Gel Hialuronato de Sodio 0.2% Frasco 10 ml",
      "Otirilin Gotas Oticas Analgesicas Frasco 13 ml",
      "Manzanilla Sophia Solucion Oftalmica Frasco 15 ml"
    ),
    marca_original = c("Alcon", "Abbvie", "Ursapharm", "Axon", "Sophia"),
    presentacion = NA_character_,
    descripcion_original = NA_character_
  )
  atr <- extraer_atributos_texto(corpus_toy)
  ind <- construir_indice_buscador(corpus_toy, atr)

  for (est in c("tfidf_coseno", "bm25", "hibrida")) {
    r <- buscar_anuncios("hylo gel hialuronato 10 ml", ind, estrategia = est, top_k = 5L)
    expect_true(nrow(r$resultados) >= 1, info = est)
    expect_equal(r$resultados$anuncio_id[1], 3L, info = est)
  }
})

# ------------------------------------------------------------------------------
# 5. Emparejamiento rechaza anuncios casi identicos con distinto tamano (400 ml vs 700 ml)
# ------------------------------------------------------------------------------
test_that("5. emparejar_productos_auto rechaza anuncios iguales con distinto tamano", {
  corpus_tam <- tibble(
    id = 1:3,
    comercio = c("ComercioA", "ComercioB", "ComercioC"),
    nombre_original = c(
      "Shampoo Pantene Hidratacion Extrema Frasco x 400 ml",
      "Shampoo Pantene Hidratacion Extrema Frasco x 700 ml",
      "Shampoo Pantene Hidratacion Extrema 400 ml"
    ),
    marca_original = c("Pantene", "Pantene", "Pantene"),
    presentacion = NA_character_,
    descripcion_original = NA_character_
  )
  pares <- emparejar_productos_auto(corpus_tam, umbral = 0.25)

  # Par (1, 2): 400 ml vs 700 ml DEBE ser rechazado
  hay_400_700 <- any((pares$anuncio_id_a == 1L & pares$anuncio_id_b == 2L) |
                     (pares$anuncio_id_a == 2L & pares$anuncio_id_b == 1L))
  expect_false(hay_400_700)

  # Par (1, 3): ambos 400 ml en comercios distintos SI debe emparejarse
  hay_400_400 <- any((pares$anuncio_id_a == 1L & pares$anuncio_id_b == 3L) |
                     (pares$anuncio_id_a == 3L & pares$anuncio_id_b == 1L))
  expect_true(hay_400_400)
})

# ------------------------------------------------------------------------------
# 6. Unificacion de marcas por distancia de Levenshtein
# ------------------------------------------------------------------------------
test_that("6. unificar_marcas_levenshtein unifica variantes de escritura sin colisionar marcas distintas", {
  entrada <- c("L'Oréal", "LOREAL", "loreal paris", "L'Oréal", "Alcon", "Abbvie")
  res <- unificar_marcas_levenshtein(entrada, umbral_sim = 0.85)
  expect_equal(length(unique(res[1:4])), 1L)
  expect_false(res[5] == res[6])
})

# ------------------------------------------------------------------------------
# 7. Emparejamiento rechaza variantes distintas de la misma marca y tamano
# ------------------------------------------------------------------------------
test_that("7. emparejar_productos_auto rechaza variantes excluyentes con igual marca y tamano", {
  corpus_var <- tibble(
    id = 1:2,
    comercio = c("ComercioA", "ComercioB"),
    nombre_original = c(
      "Hylo Comod Gotas Oftalmicas Frasco 10 ml",
      "Hylo Gel Gotas Oftalmicas Frasco 10 ml"
    ),
    marca_original = c("Hylo", "Hylo"),
    presentacion = NA_character_,
    descripcion_original = NA_character_
  )
  pares <- emparejar_productos_auto(corpus_var, umbral = 0.20)
  expect_equal(nrow(pares), 0L)
})

# ------------------------------------------------------------------------------
# 8. Consultas vacias y fuera de categoria manejadas con mensajes claros
# ------------------------------------------------------------------------------
test_that("8. buscar_anuncios maneja consultas vacias y fuera de categoria sin error", {
  corpus_toy <- tibble(
    id = 1:2,
    comercio = c("A", "B"),
    nombre_original = c(
      "Systane Ultra Polietilenglicol 400 Frasco 10 ml",
      "Optive Fusion Carboximetilcelulosa Frasco 15 ml"
    ),
    marca_original = c("Alcon", "Abbvie"),
    presentacion = NA_character_,
    descripcion_original = NA_character_
  )
  atr <- extraer_atributos_texto(corpus_toy)
  ind <- construir_indice_buscador(corpus_toy, atr)

  r_vacia <- buscar_anuncios("   ", ind, estrategia = "hibrida")
  expect_equal(nrow(r_vacia$resultados), 0L)
  expect_true(nzchar(r_vacia$mensaje))

  r_fuera <- buscar_anuncios("shampoo anticaspa 400 ml", ind, estrategia = "hibrida")
  expect_equal(nrow(r_fuera$resultados), 0L)
  expect_true(grepl("No se encontraron", r_fuera$mensaje))
})

# ------------------------------------------------------------------------------
# 9. Validacion y rechazo interactivo de emparejamientos en SQLite sintetico
# ------------------------------------------------------------------------------
test_that("9. actualizar_estado_emparejamiento actualiza pares y estado de grupo en SQLite", {
  source(file.path(raiz, "db.R"), encoding = "UTF-8")
  con_mem <- DBI::dbConnect(RSQLite::SQLite(), ":memory:")
  on.exit(DBI::dbDisconnect(con_mem), add = TRUE)

  DBI::dbWriteTable(con_mem, "emparejamientos_auto", tibble(
    id = 1L, anuncio_id_a = 10L, anuncio_id_b = 20L,
    estado = "propuesta", notas_revision = NA_character_
  ))
  DBI::dbWriteTable(con_mem, "grupos_emparejados_auto", tibble(
    grupo_auto_id = c(1L, 1L), anuncio_id = c(10L, 20L), estado_grupo = c("propuesta", "propuesta")
  ))

  actualizar_estado_emparejamiento(con_mem, 1L, "validada", "Confirmado manualmente")
  st1 <- DBI::dbGetQuery(con_mem, "SELECT estado, notas_revision FROM emparejamientos_auto WHERE id = 1")
  g1  <- DBI::dbGetQuery(con_mem, "SELECT DISTINCT estado_grupo FROM grupos_emparejados_auto WHERE grupo_auto_id = 1")
  expect_equal(st1$estado, "validada")
  expect_equal(st1$notas_revision, "Confirmado manualmente")
  expect_equal(g1$estado_grupo, "validado")

  actualizar_estado_emparejamiento(con_mem, 1L, "rechazada", "Presentacion distinta")
  st2 <- DBI::dbGetQuery(con_mem, "SELECT estado FROM emparejamientos_auto WHERE id = 1")
  g2  <- DBI::dbGetQuery(con_mem, "SELECT DISTINCT estado_grupo FROM grupos_emparejados_auto WHERE grupo_auto_id = 1")
  expect_equal(st2$estado, "rechazada")
  expect_equal(g2$estado_grupo, "con_rechazos")
})
