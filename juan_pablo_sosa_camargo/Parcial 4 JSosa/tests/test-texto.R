# =============================================================================
# tests/test-texto.R  -  Pruebas del Taller 4 (modulo texto.R)
# Usan datos pequenos de ejemplo escritos aqui: no tocan la base de la entrega.
# =============================================================================
library(testthat)
if (!exists("normalizar_texto", mode = "function")) {
  base <- if (file.exists("texto.R")) "." else ".."
  source(file.path(base, "texto.R"), encoding = "UTF-8")
}

# ---- 1. normalizacion de un texto con HTML, tildes y mayusculas ---------------
test_that("la normalizacion quita HTML, tildes, mayusculas y unifica numeros y unidades", {
  x <- "<p>Shampoo <b>JOHNSON´S</b> Bebé &amp; Café 1.000 ML</p>"
  expect_equal(normalizar_texto(x), "shampoo johnsons bebe y cafe 1000 ml")
  # numero y unidad pegados se separan, coma decimal -> punto
  expect_equal(normalizar_texto("Aceite 1,5 L x400ml"), "aceite 1.5 l x 400 ml")
  # el texto original no se modifica (funcion pura)
  orig <- "Champú NIÑOS"
  invisible(normalizar_texto(orig))
  expect_equal(orig, "Champú NIÑOS")
  # las palabras que cambian el producto sobreviven a las stopwords revisadas
  tk <- tokenizar_texto(normalizar_texto("Shampoo SIN lagrimas para bebe"))
  expect_true("sin" %in% tk)
})

# ---- 2. contenido en paquete multiple -----------------------------------------
test_that("el contenido de un paquete multiple se multiplica y cuenta las unidades", {
  r <- extraer_contenido(normalizar_texto("Pack x 3 de 200 g"))
  expect_equal(r$valor, 600); expect_equal(r$unidad, "g"); expect_equal(r$n_unidades, 3L)
  r2 <- extraer_contenido(normalizar_texto("Jabón en barra 3 Unidades de 75gr"))
  expect_equal(r2$valor, 225); expect_equal(r2$n_unidades, 3L)
  r3 <- extraer_contenido(normalizar_texto("Jabón 75gr Caja x 3 und"))
  expect_equal(r3$valor, 225)
  r4 <- extraer_contenido(normalizar_texto("Vitamina caja x 30 tabletas"))
  expect_equal(r4$valor, 30); expect_equal(r4$unidad, "unidad")
  # un tripack declara el total: no se multiplica
  r5 <- extraer_contenido(normalizar_texto("Jabón Tripack x 330 gr"))
  expect_equal(r5$valor, 330); expect_equal(r5$n_unidades, 3L)
  # 1,5 L -> 1500 mL ; "280 ml x 280 ml" no se suma dos veces
  expect_equal(extraer_contenido(normalizar_texto("Aceite 1,5 L"))$valor, 1500)
  expect_equal(extraer_contenido(normalizar_texto("Frasco x 280 ml x 280ml"))$valor, 280)
})

# ---- 3. correccion de palabras mal escritas, sin tocar marcas ni numeros ------
test_that("la correccion arregla errores y no toca palabras validas, marcas ni numeros", {
  vocab <- table(c("shampoo", "manzanilla", "manzanilla", "johnsons", "original", "arrurru"))
  expect_equal(corregir_palabra("manzanila", vocab), "manzanilla")
  expect_equal(corregir_palabra("shampo", vocab), "shampoo")
  expect_equal(corregir_palabra("manzanlila", vocab), "manzanilla")   # transposicion
  expect_equal(corregir_palabra("original", vocab), "original")        # palabra valida
  expect_equal(corregir_palabra("400", vocab), "400")                   # numero
  expect_equal(corregir_palabra("400ml", vocab), "400ml")
  # una marca protegida que no esta en el vocabulario no se "corrige" a otra palabra
  expect_equal(corregir_palabra("muss", vocab, protegidas = "muss"), "muss")
  expect_equal(corregir_palabra("arruru", vocab, protegidas = "arrurru"), "arrurru")
  co <- corregir_consulta("shampo manzanila 400", vocab)
  expect_equal(co$corregida, "shampoo manzanilla 400")
})

# ---- corpus pequeno de ejemplo para busqueda y emparejamiento ------------------
.corpus_ejemplo <- function() {
  prod <- c("Shampoo Johnsons Manzanilla x 400 ml",
            "Shampoo Johnsons Original x 750 ml",
            "Crema Hidratante Johnsons Avena 200 ml",
            "Aceite Corporal Mustela 100 ml",
            "Jabón Líquido Dove Sensible 400 ml")
  com <- c("A", "A", "B", "B", "C")
  gaz <- construir_gazetteer(prod, c("Johnsons", "Johnsons", "Johnsons", "Mustela", "Dove"))
  A <- procesar_anuncios(prod, c("Johnsons", "Johnsons", "Johnsons", "Mustela", "Dove"), gaz)
  an <- data.frame(id_anuncio = as.character(1:5), comercio = com, url = paste0("u", 1:5),
                   producto = prod, stringsAsFactors = FALSE)
  list(idx = construir_indice(an, A, gaz), prod = prod, com = com, A = A, gaz = gaz)
}

# ---- 4. buscador: el documento con los terminos queda de primero --------------
test_that("en un corpus pequeno el documento con los terminos de la consulta queda primero", {
  w <- .corpus_ejemplo()
  for (e in names(ESTRATEGIAS)) {
    r <- buscar_anuncios("shampoo manzanilla 400 ml", w$idx, e, k = 3)
    expect_equal(r$resultados$id_anuncio[1], "1", info = e)
  }
  # sinonimo: "champu" encuentra "shampoo"; un error de digitacion se corrige
  expect_equal(buscar_anuncios("champu manzanilla", w$idx, "tfidf")$resultados$id_anuncio[1], "1")
  r <- buscar_anuncios("shampo manzanila", w$idx, "bm25")
  expect_equal(r$resultados$id_anuncio[1], "1")
  expect_true(nrow(r$cambios) >= 1)
  # consulta vacia o sin palabras conocidas: mensaje claro y ningun resultado
  expect_equal(nrow(buscar_anuncios("   ", w$idx)$resultados), 0)
  expect_false(is.null(buscar_anuncios("", w$idx)$mensaje))
  r2 <- buscar_anuncios("panales etapa 3", w$idx)
  expect_equal(nrow(r2$resultados), 0); expect_false(is.null(r2$mensaje))
})

# ---- 5. emparejamiento: casi identicos con presentaciones distintas -----------
test_that("el emparejamiento rechaza anuncios casi identicos con presentaciones distintas", {
  prod <- c("Shampoo Pantene Restauración x 400 ml",
            "SHAMPOO PANTENE PRO-V RESTAURACION 400ML",
            "Shampoo Pantene Restauración 700 ml")
  com <- c("A", "B", "B")
  marcas <- rep("Pantene", 3)
  gaz <- construir_gazetteer(prod, marcas)
  A <- procesar_anuncios(prod, marcas, gaz)
  an <- data.frame(id_anuncio = as.character(1:3), comercio = com, url = c("a", "b", "c"),
                   producto = prod, stringsAsFactors = FALSE)
  idx <- construir_indice(an, A, gaz)
  pc <- pares_candidatos(idx, com)
  # el texto de 400 ml y 700 ml es casi igual...
  p_400_700 <- pc[pc$id_a == "1" & pc$id_b == "3", ]
  expect_gt(p_400_700$coseno, 0.5)
  # ...pero la regla de contenido lo rechaza
  expect_false(p_400_700$contenido); expect_false(p_400_700$reglas_ok)
  sel <- seleccionar_pares(pc, umbral = 0.4, com)
  expect_true(any(sel$id_a == "1" & sel$id_b == "2"))
  expect_false(any(sel$id_a == "1" & sel$id_b == "3"))
  # solo con texto (sin reglas) el error SI ocurre: las reglas aportan
  sel_txt <- seleccionar_pares(pc, umbral = 0.4, com, usar_reglas = FALSE)
  expect_true(any(sel_txt$id_a == "1" & sel_txt$id_b == "3"))
})

# ---- extras: metricas de ranking y de pares ----------------------------------
test_that("Precision@5, MRR@5 y metricas de pares se calculan bien", {
  expect_equal(precision_at_k(c(1, 0, 1, 0, 0)), 0.4)
  expect_equal(precision_at_k(c(1, 1)), 0.4)              # faltantes cuentan como 0
  expect_equal(rr_at_k(c(0, 0, 1, 1, 0)), 1 / 3)
  expect_equal(rr_at_k(c(0, 0, 0, 0, 0)), 0)
  ref <- data.frame(id_a = c("1", "2", "3"), id_b = c("4", "5", "6"))
  prop <- data.frame(id_a = c("1", "2", "7"), id_b = c("4", "5", "8"))
  m <- metricas_pares(prop, ref)
  expect_equal(c(m$tp, m$fp, m$fn), c(2, 1, 1))
  expect_equal(m$f1, 2 / 3, tolerance = 1e-6)
})

test_that("el precio por unidad no mezcla unidades y respeta los faltantes", {
  expect_equal(precio_unitario(20000, 400, "ml"), 50)
  expect_true(is.na(precio_unitario(20000, NA, NA)))
  expect_equal(etiqueta_unitaria("ml"), "COP/ml")
})
