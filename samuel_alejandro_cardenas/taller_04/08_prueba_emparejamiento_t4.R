source("texto.R")

producto <- function(marca, variante, cantidad, total, unidad, tipo) {
  list(marca_extraida = marca, variante_extraida = variante,
       unidades_paquete = cantidad, contenido_total_extraido = total,
       unidad_extraida = unidad, tipo_t4 = tipo)
}

a <- producto("today", "long action", 6, 6, "unidad", "preservativo")
b <- producto("today", "long action", 6, 6, "unidad", "preservativo")
c <- producto("today", "long action", 3, 3, "unidad", "preservativo")
d <- producto("today", "triple pleasure", 6, 6, "unidad", "preservativo")
e <- producto("durex", "long action", 6, 6, "unidad", "preservativo")
f <- producto("today", NA_character_, 6, 6, "unidad", "preservativo")
g <- producto("today", "long action", 6, 6, "ml", "lubricante")
h <- producto(NA_character_, "long action", 6, 6, "unidad", "preservativo")

stopifnot(compatibles_t4(a, b))
stopifnot(!compatibles_t4(a, c))
stopifnot(!compatibles_t4(a, d))
stopifnot(!compatibles_t4(a, e))
stopifnot(!compatibles_t4(a, f))
stopifnot(!compatibles_t4(a, g))
stopifnot(!compatibles_t4(a, h))
stopifnot(tipo_producto_t4("Condones Today 6 Unds") == "preservativo")
stopifnot(tipo_producto_t4("Gel Lubricante Durex 50 ml") == "lubricante")

cat("Se aprobaron 9 comprobaciones iniciales de emparejamiento.\n")
