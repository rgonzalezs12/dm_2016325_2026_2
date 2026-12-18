# Generacion de datos - Cooperativa de Robledo
set.seed(2026)
n <- 1000
historial <- sample(c("bueno", "regular", "malo"), n, replace = TRUE, prob = c(.55, .30, .15))
empleo <- sample(c("formal", "informal"), n, replace = TRUE, prob = c(.60, .40))
estrato <- sample(1:6, n, replace = TRUE, prob = c(.18, .32, .28, .13, .06, .03))
ingreso <- round(exp(rnorm(n, log(1.2 + 0.5 * estrato), 0.35)), 2)
monto <- round(runif(n, 1, 25), 1)
edad <- sample(20:70, n, replace = TRUE)
antiguedad <- pmin(edad - 18, rpois(n, 6))
cod_asesor <- sample(1:60, n, replace = TRUE)

carga <- monto / (12 * ingreso)
z <- -3.0 + 2.2 * (historial == "malo") + 1.0 * (historial == "regular") + 
     1.0 * (empleo == "informal") + 3.0 * (carga > 0.5) + 
     0.8 * (edad < 26) - 0.10 * antiguedad
mora <- ifelse(runif(n) < plogis(z), "Si", "No")

cooperativa <- data.frame(ingreso, monto, edad, antiguedad, estrato, empleo, historial, cod_asesor, mora)

# Asegurar que la carpeta data exista
if (!dir.exists("data")) {
  dir.create("data")
}
write.csv(cooperativa, "data/cooperativa.csv", row.names = FALSE)
print("Datos generados correctamente en data/cooperativa.csv")

