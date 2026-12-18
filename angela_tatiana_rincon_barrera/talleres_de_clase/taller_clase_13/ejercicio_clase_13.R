# Clase 13: Regresión lineal, múltiple y logística
# Ejercicios de práctica con datos simulados de ventas

# Datos ---------------------------------------------------------------------

set.seed(42)
n <- 120
ventas <- data.frame(
  mes        = rep(1:12, times = 10),
  publicidad = round(runif(n, min = 2.0, max = 4.5), 1),
  precio     = round(runif(n, min = 13.0, max = 15.5), 1),
  region     = sample(c("Norte", "Sur", "Este", "Oeste"), n, replace = TRUE),
  promo      = sample(c(0L, 1L), n, replace = TRUE)
)
ventas$ventas <- round(100 + 18 * ventas$publicidad - 5 * ventas$precio +
                         rnorm(n, mean = 0, sd = 8))

str(ventas)
summary(ventas[, c("ventas", "publicidad", "precio")])


# Ejercicio 1: regresión simple ----------------------------------------------

m1 <- lm(ventas ~ publicidad, data = ventas)
summary(m1)
confint(m1)

plot(ventas$publicidad, ventas$ventas, pch = 19, col = "grey40",
     xlab = "Gasto en publicidad", ylab = "Ventas",
     main = "Ventas según gasto en publicidad")
abline(m1, col = "firebrick", lwd = 2)

# Coeficiente de publicidad = 18,67 (IC 95 %: 16,64 a 20,70; p < 0,001):
# por cada unidad adicional de gasto en publicidad, las ventas aumentan en
# promedio 18,7 unidades.
# R^2 = 0,737: la publicidad sola explica cerca del 74 % de la variación de las
# ventas. Sí las explica bien, aunque queda un 26 % sin explicar y el error
# estándar residual es de 8,4 unidades.


# Ejercicio 2: regresión múltiple --------------------------------------------

m2 <- lm(ventas ~ publicidad + precio, data = ventas)
summary(m2)
confint(m2)

data.frame(
  modelo        = c("Simple (publicidad)", "Múltiple (publicidad + precio)"),
  r2_ajustado   = round(c(summary(m1)$adj.r.squared, summary(m2)$adj.r.squared), 3),
  error_residual = round(c(sigma(m1), sigma(m2)), 2)
)
anova(m1, m2)

# Coeficientes estandarizados: permiten comparar variables en distintas escalas
m2_est <- lm(scale(ventas) ~ scale(publicidad) + scale(precio), data = ventas)
round(coef(m2_est)[-1], 3)

# El R^2 ajustado sube de 0,735 a 0,780 y el error residual baja de 8,36 a 7,62.
# El precio es significativo (p < 0,001): manteniendo fija la publicidad, cada
# unidad adicional de precio reduce las ventas en 4,9 unidades. El coeficiente
# de publicidad casi no cambia (18,63), porque publicidad y precio no están
# correlacionados.
# La publicidad es la que más aporta: su coeficiente estandarizado es 0,86
# frente a -0,22 del precio, y por sí sola explica el 74 % de la variación,
# mientras que el precio añade unos 4,5 puntos de R^2 ajustado.


# Ejercicio 3: variable categórica --------------------------------------------

# region se convierte en factor con Norte como categoría de referencia;
# lm() crea automáticamente tres variables dummy (Sur, Este, Oeste).
ventas$region <- factor(ventas$region, levels = c("Norte", "Sur", "Este", "Oeste"))
table(ventas$region)
head(model.matrix(~ region, data = ventas))

m3 <- lm(ventas ~ publicidad + precio + region, data = ventas)
summary(m3)

# Prueba conjunta: ¿la región aporta algo al modelo del ejercicio 2?
anova(m2, m3)

# Cada coeficiente de región es la diferencia promedio en ventas frente a Norte,
# a igual publicidad y precio: Sur -0,33 (p = 0,86), Este +1,49 (p = 0,43) y
# Oeste -2,52 (p = 0,21). Ninguno es significativo, y la prueba F conjunta
# tampoco (F = 1,26, p = 0,29). El R^2 ajustado apenas cambia (de 0,780 a
# 0,781). No hay diferencia significativa en ventas
# entre regiones, lo que es coherente con que la región no participa en la
# generación de los datos.


# Ejercicio 4: regresión logística ---------------------------------------------

m4 <- glm(promo ~ publicidad + precio, data = ventas, family = binomial)
summary(m4)

# Odds ratios con intervalos de confianza de Wald
round(exp(cbind(OR = coef(m4), confint.default(m4))), 3)

# Probabilidad estimada de promoción para precios bajos y altos (publicidad media)
nuevos <- data.frame(publicidad = mean(ventas$publicidad), precio = c(13.5, 15))
round(predict(m4, newdata = nuevos, type = "response"), 3)

# Con publicidad media, la probabilidad estimada de promoción pasa de 0,57 con
# precio 13,5 a 0,43 con precio 15.
# OR del precio = 0,68 (IC 95 %: 0,41 a 1,13; p = 0,14): cada unidad adicional
# de precio multiplica las odds de aplicar una promoción por 0,68, es decir,
# las reduce en cerca de 32 %. Sin embargo, el intervalo incluye el 1 y el
# efecto no es significativo. La publicidad tampoco lo es (OR = 1,06, p = 0,82).
# Con estos datos no hay evidencia de que el precio o la publicidad cambien la
# probabilidad de una promoción, lo que es coherente con que promo se simuló al
# azar, sin relación con las demás variables.


# Ejercicio 5: diagnóstico y comunicación ---------------------------------------

par(mfrow = c(1, 3))
plot(m2, which = 1)  # residuales vs. ajustados: linealidad
plot(m2, which = 2)  # Q-Q de residuales: normalidad
plot(m2, which = 3)  # escala-localización: homocedasticidad
par(mfrow = c(1, 1))

# Pruebas de apoyo
shapiro.test(residuals(m2))
# Breusch-Pagan con R base: regresión de los residuales al cuadrado sobre los predictores
aux <- lm(residuals(m2)^2 ~ publicidad + precio, data = ventas)
bp <- n * summary(aux)$r.squared
c(estadistico_BP = bp, p = pchisq(bp, df = 2, lower.tail = FALSE))

# Linealidad: los residuales se distribuyen alrededor de cero sin patrón curvo.
# Normalidad: los puntos del Q-Q siguen la diagonal y Shapiro-Wilk no la
# rechaza (W = 0,995, p = 0,94).
# Homocedasticidad: la línea de escala-localización sube un poco en los
# valores ajustados más bajos, donde hay pocas observaciones, y luego se
# estabiliza. Breusch-Pagan no rechaza la varianza constante al 5 %
# (BP = 5,05, p = 0,08), aunque el valor está cerca del límite. Los tres
# supuestos se cumplen razonablemente; la homocedasticidad conviene vigilarla
# si se agregan más datos.

# Conclusión para el informe de negocio:
#
# El gasto en publicidad es el principal motor de las ventas. Por cada unidad
# adicional invertida en publicidad, las ventas aumentan en promedio cerca de
# 19 unidades, y esta variable por sí sola explica alrededor del 74 % de las
# diferencias de ventas entre meses. El precio también influye, en sentido
# contrario: cada unidad de aumento en el precio reduce las ventas en unas
# 5 unidades. Juntos, publicidad y precio explican el 78 % de la variación de
# las ventas, con un error típico de pronóstico de unas 8 unidades.
#
# No encontramos diferencias de ventas entre regiones una vez se tienen en
# cuenta la publicidad y el precio, y ninguna de las dos variables anticipa
# cuándo se aplica una promoción. El modelo cumple los supuestos estadísticos,
# por lo que sus estimaciones son confiables para planear presupuestos dentro
# del rango observado (publicidad entre 2 y 4,5 y precio entre 13 y 15,5). La
# recomendación es priorizar la inversión en publicidad y evaluar con cuidado
# los aumentos de precio, recordando que se trata de asociaciones observadas y
# no de efectos causales comprobados.
