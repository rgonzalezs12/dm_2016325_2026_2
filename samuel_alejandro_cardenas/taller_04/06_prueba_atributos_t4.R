source("texto.R")

p1 <- extraer_presentacion_t4("Pack x 3 de 200 g")
stopifnot(p1$unidades_paquete == 3, p1$contenido_total == 600, p1$unidad == "g")

p2 <- extraer_presentacion_t4("Condones Today Long Action 6 Unds")
stopifnot(p2$unidades_paquete == 6, p2$contenido_total == 6, p2$unidad == "unidad")

p3 <- extraer_presentacion_t4("Gel Lubricante Durex 50ml")
stopifnot(p3$contenido_total == 50, p3$unidad == "ml")

p4 <- extraer_presentacion_t4("Condones Today Pague 6 Lleve 8 Unidades")
stopifnot(p4$unidades_paquete == 8, p4$contenido_total == 8)

marcas <- crear_diccionario_marcas(c("Durex", "Today", "K-Y"))
stopifnot(extraer_marca_texto("Condones Durex Real Feel 3 Unds", marcas) == "durex")
stopifnot(extraer_variante_t4("Condones Today Long Action 6 Unds") == "long action")

cat("Se aprobaron 6 comprobaciones iniciales de atributos.\n")
