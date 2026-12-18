# tests/test_taller4.R - Pruebas del análisis de texto (Taller 4).
# Usan textos pequeños de ejemplo y bases temporales, nunca la base de la entrega.
#
# Ejecutar desde taller_4/ (corre también las del Taller 2):
#   Rscript -e 'testthat::test_dir("tests")'

library(testthat)
options(taller2.ejecutar = FALSE)
raiz <- if (file.exists("../texto.R")) ".." else "."
for (f in c("validacion.R", "scraper.R", "db.R", "sql_consult.R", "texto.R", "indice.R", "revision.R")) {
  source(file.path(raiz, f), encoding = "UTF-8", local = FALSE)
}

# Corpus de juguete: tres comercios inventados con los mismos productos.
corpus_ejemplo <- function() {
  t <- c("Cereal ZUCARITAS hojuelas de maíz azucaradas (610 gr)", "Cereal Zucaritas x610g",
         "Cereal ZUCARITAS hojuelas de maíz azucaradas (360 gr)",
         "Granola TOSH crunchy almendras (300 gr)", "Granola Tosh con trozos de almendras x300g",
         "Granola TOSH crunchy fresa (500 gr)", "Galletas OREO original x12und (432 gr)",
         "Galletas Oreo Original x432g", "Atún VAN CAMPS en agua natural (156 gr)",
         "Atún VAN CAMPS en aceite de oliva (156 gr)", "Ponqué CHOCORAMO x5und (325 gr)",
         "Ponque Chocoramo 5Und 65g c/u", "Ponqué CHOCORAMO Tajada (65 gr)",
         "Barra de cereal TOSH fresa sin azúcar (138 gr)", "Frutos secos LA ESPECIAL arándanos (450 gr)",
         "Maní con Arándanos La Especial x 450g")
  data.frame(id_anuncio = seq_along(t) + 100L,
             comercio = c("A", "B", "A", "A", "B", "A", "A", "B", "A", "A", "A", "B", "A", "A", "A", "B"),
             titulo = t,
             marca_sitio = c("ZUCARITAS", "Zucaritas", "ZUCARITAS", "TOSH", "Tosh", "TOSH", "OREO", "Oreo",
                             "VAN CAMPS", "VAN CAMPS", "CHOCORAMO", "Chocorramo", "CHOCORAMO", "TOSH",
                             "LA ESPECIAL", "LA Especial"), stringsAsFactors = FALSE)
}
modelo_ejemplo <- function() {
  # Con 16 textos no hay suficiente para 10 grupos: se prueban 3.
  construir_modelo(corpus_ejemplo(), archivo_nombres = "no_existe.csv", k = 3)
}
M <- modelo_ejemplo()
titulo_de <- function(id) M$anuncios$titulo[match(id, M$anuncios$id_anuncio)]

# ---- 1. Normalización -----------------------------------------------------

test_that("limpiar_texto quita HTML, tildes, mayúsculas y emojis", {
  expect_equal(limpiar_texto("<b>Maní</b> con&nbsp;ARÁNDANOS <br/>LA ESPECIAL \U0001F95C"),
               "mani con arandanos la especial")
  expect_equal(limpiar_texto("SööthGrain, Kellogg's & Co."), "soothgrain kelloggs co")
})

test_that("los números y las unidades se conservan y se unifican", {
  expect_equal(limpiar_texto("Leche 1.000 ml"), "leche 1000 ml")
  expect_equal(limpiar_texto("Jugo 1,5 L"), "jugo 1.5 l")
  expect_equal(limpiar_texto("Cereal x450grs"), "cereal x 450 g")
  expect_equal(limpiar_texto("Atún (110.5 gr)"), "atun 110.5 g")   # no es separador de miles
  expect_true(all(c("450", "450g") %in% tokenizar("Cereal x450grs")[[1]]))
})

test_that("las palabras que cambian el producto no se pierden", {
  expect_true("sinazucar" %in% tokenizar("Barra sin azúcar")[[1]])
  expect_false("sinazucar" %in% tokenizar("Barra con azúcar")[[1]])
  expect_equal(tokenizar("cacahuates")[[1]], tokenizar("maní")[[1]])   # tesauro
})

# ---- 2. Extracción de atributos -------------------------------------------

test_that("extraer_contenido lee paquetes múltiples", {
  x <- extraer_contenido(c(
    "Pack x 3 de 200 g", "2 unidades de 400 g", "Caja x 30 tabletas",
    "Ponque Chocoramo 5Und 65g c/u", "Galletas x12und (432 gr)", "Atún x 160g x 4und",
    "Barra Fibra x6 Und x23 grs", "Maíz Tierno 2 X 190g", "Galletas Noel x 500 gr x 5 Tacos",
    "Galletas Oreo 2 Packs x12und x432g c-u"))
  expect_equal(x$contenido_total, c(600, 800, 30, 325, 432, 640, 138, 380, 500, 864))
  expect_equal(x$unidades_paquete, c(3, 2, 30, 5, 12, 4, 6, 2, 5, 24))
  expect_equal(x$unidad_medida[3], "unidad")
})

test_that("extraer_contenido normaliza litros y kilos, y no inventa datos", {
  x <- extraer_contenido(c("Aceite 1,5 L", "Arroz 2 kg", "Barra de Cereal Chocolate",
                           "Barra K 11gr de proteína arándanos x4und (200 gr)"))
  expect_equal(x$contenido_total, c(1500, 2000, NA, 200))
  expect_equal(x$unidad_medida, c("mL", "g", NA, "g"))
})

test_that("el gazetteer une variantes de una marca y separa marcas distintas", {
  g <- construir_gazetteer(c("LOREAL", "L'Oréal", "Loreall", "VITAL", "VITAO", "CHOCORAMO", "Chocorramo"))
  canon <- function(m) g$marca[match(limpiar_texto(m), g$alias)]
  expect_equal(canon("Loreall"), canon("L'Oréal"))
  expect_equal(canon("Chocorramo"), "chocoramo")
  expect_false(canon("Vital") == canon("Vitao"))      # similitud 0,80 < 0,85
})

# ---- 3. Corrección de la consulta -----------------------------------------

test_that("se corrige una palabra mal escrita, pero no marcas, números ni otras palabras", {
  corr <- function(q) corregir_consulta(q, M$vocab_correccion)$corregida
  expect_equal(corr("granolla"), "granola")
  expect_equal(corr("galetas orignal"), "galletas original")
  expect_equal(corr("tosh 300 g"), "tosh 300 g")
  expect_equal(corr("zucaritas 610"), "zucaritas 610")
  expect_equal(corr("cerveza"), "cerveza")
  expect_false(corregir_consulta("granola tosh", M$vocab_correccion)$cambio)
  expect_true(corregir_consulta("granolla", M$vocab_correccion)$cambio)
})

# ---- 4. Buscador ----------------------------------------------------------

test_that("el documento con los términos de la consulta queda primero en las dos estrategias", {
  for (e in ESTRATEGIAS) {
    expect_equal(titulo_de(buscar("atun en aceite de oliva", M, e)$id_anuncio[1]),
                 "Atún VAN CAMPS en aceite de oliva (156 gr)", info = e)
    expect_equal(titulo_de(buscar("granola fresa 500 g", M, e)$id_anuncio[1]),
                 "Granola TOSH crunchy fresa (500 gr)", info = e)
  }
})

test_that("consulta vacía, solo números o de otra categoría no devuelve resultados", {
  for (e in ESTRATEGIAS) for (q in c("", "   ", "450", "champú anticaspa 400", "pañitos húmedos")) {
    expect_equal(nrow(buscar(q, M, e)), 0, info = paste(e, q))
  }
})

test_that("buscar respeta el número de resultados y el filtro", {
  expect_equal(nrow(buscar("tosh", M, "bm25", n = 2)), 2)
  ids_b <- M$anuncios$id_anuncio[M$anuncios$comercio == "B"]
  expect_true(all(buscar("cereal zucaritas", M, "bm25", filtro = ids_b)$id_anuncio %in% ids_b))
})

test_that("BM25 coincide con la fórmula calculada a mano", {
  toks <- list(c("a", "b"), c("a", "a", "c"), c("c"))
  m <- ajustar_bm25(toks, k1 = 1.2, b = 0.75)
  idf <- log(1 + (3 - 2 + 0.5) / (2 + 0.5))           # "a" está en 2 de 3
  f <- 2; K <- 1.2 * (1 - 0.75 + 0.75 * 3 / 2)        # documento 2: largo 3, medio 2
  expect_equal(unname(m$W[2, "a"]), idf * f * 2.2 / (f + K))
})

test_that("el más barato se elige dentro de cada unidad de medida", {
  expect_equal(marcar_mas_barato(c(10, 5, 900, 800, NA), c("g", "g", "unidad", "unidad", "g")),
               c(FALSE, TRUE, FALSE, TRUE, FALSE))
  ids <- M$anuncios$id_anuncio
  ok <- cumple_consulta("granola tosh almendras 300 g", M, ids)
  expect_equal(sort(titulo_de(ids[ok])), sort(c("Granola TOSH crunchy almendras (300 gr)",
                                                "Granola Tosh con trozos de almendras x300g")))
})

# ---- 5. Emparejamiento ----------------------------------------------------

fila <- function(titulo, marca) {
  extraer_atributos(titulo, marca, M$gazetteer)
}

test_that("el emparejamiento rechaza anuncios casi idénticos de otra presentación", {
  r <- function(a, b, m) motivo_rechazo(fila(a, m), fila(b, m))
  expect_equal(r("Shampoo Tosh Restauración 400 ml", "Shampoo Tosh Restauración 700 ml", "TOSH"), "contenido distinto")
  expect_equal(r("Granola TOSH fresa (500 gr)", "Granola TOSH chocolate (500 gr)", "TOSH"), "variante distinta")
  expect_equal(r("Galletas OREO x6und (432 gr)", "Galletas OREO x12und (432 gr)", "OREO"), "unidades distintas")
  expect_true(is.na(r("Ponqué CHOCORAMO x5und (325 gr)", "Ponque Chocoramo 5Und 65g c/u", "CHOCORAMO")))
})

test_that("emparejar encuentra los cinco pares del ejemplo y ninguno más", {
  p <- emparejar(M$atributos, M$car$X)
  pares <- paste(titulo_de(p$id_a), titulo_de(p$id_b), sep = " | ")
  expect_setequal(pares, c(
    "Cereal ZUCARITAS hojuelas de maíz azucaradas (610 gr) | Cereal Zucaritas x610g",
    "Granola TOSH crunchy almendras (300 gr) | Granola Tosh con trozos de almendras x300g",
    "Galletas OREO original x12und (432 gr) | Galletas Oreo Original x432g",
    "Ponqué CHOCORAMO x5und (325 gr) | Ponque Chocoramo 5Und 65g c/u",
    "Frutos secos LA ESPECIAL arándanos (450 gr) | Maní con Arándanos La Especial x 450g"))
})

test_that("el método no recibe códigos ni correspondencias", {
  prohibidos <- c("ean", "codigo_sitio", "id_presentacion", "comparable", "enlace")
  expect_false(any(prohibidos %in% names(M$atributos)))
  cuerpo <- paste(unlist(lapply(c("emparejar", "puntuar_pares", "mejores_mutuos", "motivo_rechazo"),
                                function(f) deparse(get(f)))), collapse = " ")
  for (c in prohibidos) expect_false(grepl(c, cuerpo, fixed = TRUE), info = c)
})

test_that("precisión, exhaustividad y F1 se calculan bien", {
  com <- c("1" = "A", "2" = "B", "3" = "A", "4" = "B", "5" = "B", "6" = "A")
  ref <- data.frame(id_a = c(1, 3), id_b = c(2, 4))
  # 1-2 acierta, 3-5 falla (la pareja era 4) y 5-6 no se puede juzgar.
  prop <- data.frame(id_a = c(1, 3, 5), id_b = c(2, 5, 6))
  e <- evaluar_pares(prop, ref, com)
  expect_equal(c(e$VP, e$FP, e$FN), c(1, 1, 1))
  expect_equal(c(e$precision, e$recall, e$F1), c(0.5, 0.5, 0.5))
})

# ---- 6. Base: validación y canasta ampliada -------------------------------

# Base temporal con el mismo producto en los tres comercios (no es comparable).
base_con_texto <- function() {
  ruta <- tempfile(fileext = ".sqlite")
  con <- abrir_con(ruta); crear_esquema(con); sembrar_presentaciones(con)
  id <- obtener_o_crear_ejecucion(con, "2", "offline")$id
  nuevo <- function(com, tit, precio, marca, g, u = 1) preparar_observaciones(tibble::tibble(
    titulo = tit, precio_texto = "x", precio = precio, precio_previo_texto = NA_character_,
    precio_previo = NA_real_, marca_producto = marca, tiene_descuento = FALSE, descuento_pct = NA_real_,
    consulta = "cereales", pagina = com, hora_consulta = "2026-11-01T10:00:00-0500",
    pagina_consulta = "https://ejemplo.test", gramos = g, unidades = u))
  d <- corpus_ejemplo()
  insertar_observaciones(con, do.call(rbind, lapply(seq_len(nrow(d)), function(i)
    nuevo(if (d$comercio[i] == "A") "Carulla" else "Jumbo", d$titulo[i], 1000 + i, d$marca_sitio[i], NA))), id)
  insertar_observaciones(con, rbind(
    nuevo("Exito", "Galletas OREO original x12und (432 gr)", 900, "OREO", 432, 12),
    nuevo("Exito", "Pañitos húmedos PEQUENIN (80 und)", 500, "PEQUENIN", NA, 80)), id)
  cerrar_con(con)
  list(ruta = ruta, id = id)
}

test_that("un producto nuevo entra a la canasta solo cuando se validan los tres comercios", {
  b <- base_con_texto()
  modelo <- tempfile(fileext = ".rds")
  r <- reconstruir_texto(b$ruta, modelo, archivo_nombres = "no_existe.csv", k = 3)
  expect_equal(r$excluidos, 1)                       # los pañitos no son de la categoría
  expect_equal(r$productos_canasta_ampliada, 0)      # todo es propuesta

  con <- abrir_con(b$ruta); on.exit(cerrar_con(con))
  p <- db_pares(con); p <- p[grepl("OREO", p$titulo_a, ignore.case = TRUE), ]
  expect_true(all(p$estado == "propuesta"))
  for (i in seq_len(nrow(p))) decidir_par(con, p$id_a[i], p$id_b[i], "validada")
  a <- db_productos_auto(con)
  expect_equal(nrow(a), 1)

  tot <- db_canasta(con, b$id, a$id_producto, 2)
  expect_equal(tot$total_cop[tot$comercio == "Exito"], 1800)
  expect_false(anyNA(tot$total_cop))
  ult <- db_canasta(con, 0, a$id_producto, 1)        # último precio observado
  expect_equal(min(ult$total_cop), 900)

  # Las decisiones sobreviven a una reconstrucción, y un rechazo saca el producto.
  expect_equal(reconstruir_texto(b$ruta, modelo, archivo_nombres = "no_existe.csv", k = 3)$productos_canasta_ampliada, 1)
  decidir_par(con, p$id_a[1], p$id_b[1], "rechazada")
  expect_equal(nrow(db_productos_auto(con)), 0)
})

test_that("reconstruir conserva los id y no modifica el texto original", {
  b <- base_con_texto(); modelo <- tempfile(fileext = ".rds")
  leer <- function(sql) { con <- abrir_con(b$ruta); on.exit(cerrar_con(con)); consultar(con, sql) }
  t0 <- leer("SELECT id_obs, titulo, precio FROM productos ORDER BY id_obs")
  reconstruir_texto(b$ruta, modelo, "no_existe.csv", 3)
  a1 <- leer("SELECT id_anuncio, titulo FROM anuncios ORDER BY id_anuncio")
  reconstruir_texto(b$ruta, modelo, "no_existe.csv", 3)
  expect_equal(leer("SELECT id_anuncio, titulo FROM anuncios ORDER BY id_anuncio"), a1)
  expect_equal(leer("SELECT id_obs, titulo, precio FROM productos ORDER BY id_obs"), t0)
})

# ---- 7. Correcciones al Taller 2 ------------------------------------------

test_that("el selector de Jumbo lee la versión vieja y la nueva de la página", {
  for (pref in c("jumbo-ds-ProductCardstyles", "jumbo-ds-commerce-ProductCard-ProductCardstyles-x")) {
    arch <- file.path(tempdir(), "Jumbo_cereales9.html")
    writeLines(sprintf('<html><body><a href="/cereal-zucaritas-x610g/p"><img src="https://x/arquivos/ids/1/7702103123565-1.jpg?v=1">
      <div class="%1$s-1szk4ok"><p class="%1$s-1szk4om">Zucaritas</p><h3 class="%1$s-1szk4ol">Cereal Zucaritas x610g</h3>
      <span class="%1$s-1szk4on">$ 28.990</span><span class="%1$s-1szk4oo"></span></div></a></body></html>', pref), arch)
    d <- extraer_desde_html(arch, "Jumbo", "cereales", "2026-11-14T10:00:00-0500")
    expect_equal(d$titulo, "Cereal Zucaritas x610g")
    expect_equal(d$precio, 28990)
    expect_equal(d$enlace, "https://www.jumbocolombia.com/cereal-zucaritas-x610g/p")
    expect_equal(d$ean, "7702103123565")
    expect_false(d$tiene_descuento)
    expect_equal(nrow(preparar_observaciones(d)), 1)
  }
})

test_that("el tablero no ofrece ejecuciones sin observaciones", {
  b <- base_con_texto(); con <- abrir_con(b$ruta); on.exit(cerrar_con(con))
  finalizar_ejecucion(con, b$id, "completa")
  obtener_o_crear_ejecucion(con, "3", "online")      # vacía
  expect_equal(db_ejecuciones(con)$id_ejecucion, b$id)
  expect_equal(nrow(db_ejecuciones(con, solo_con_datos = FALSE)), 2)
})

# ---- 8. Archivos de revisión ----------------------------------------------

test_that("leer_revision acepta archivos guardados por Excel en español", {
  d <- tempfile(); dir.create(d)
  x <- 'id_a;id_b;nota;decision\n1;2;"Maní, ponqué";validada\n3;4;;\n'
  con <- file(file.path(d, "utf8.csv"), "wb"); writeBin(c(as.raw(c(0xEF, 0xBB, 0xBF)), charToRaw(enc2utf8(x))), con); close(con)
  con <- file(file.path(d, "ansi.csv"), "wb"); writeBin(iconv(x, "UTF-8", "windows-1252", toRaw = TRUE)[[1]], con); close(con)
  for (f in c("utf8.csv", "ansi.csv")) {
    r <- leer_revision(f, d)
    expect_equal(names(r), c("id_a", "id_b", "nota", "decision"), info = f)
    expect_equal(enc2utf8(r$nota[1]), "Maní, ponqué", info = f)
    expect_equal(r$decision, c("validada", NA), info = f)
  }
})

test_that("Precision@5 y MRR@5 cuentan los puestos vacíos como no relevantes", {
  d <- data.frame(consulta = "q", estrategia = "bm25", posicion = 1:3, id_anuncio = 1:3,
                  sugerencia = 1L, relevante = c(0L, 1L, NA))
  m <- metricas_buscador(d, "q")
  b <- m[m$estrategia == "bm25", ]; h <- m[m$estrategia == "hibrida", ]
  expect_equal(b$P5, 2 / 5)      # la marca del estudiante manda; si falta, la sugerencia
  expect_equal(b$RR5, 1 / 2)
  expect_equal(c(h$P5, h$RR5), c(0, 0))
})
