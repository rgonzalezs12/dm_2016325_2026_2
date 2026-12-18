set.seed(2024); n <- 400
ciudad  <- sample(c("Bogotá","Medellín","Cali","Barranquilla"),
                   n, TRUE, c(.35,.25,.25,.15))
edad    <- pmax(18, round(rnorm(n, 38, 12)))
ingreso <- rnorm(n, 2.5e6 + 4e4*edad, 6e5)
gasto   <- ingreso * runif(n, 0.3, 0.7)
compra  <- rbinom(n, 1, plogis(scale(gasto)[,1]*0.8 - 0.5))
riesgo  <- ciudad == "Cali" & edad > 42
ingreso[rbinom(n, 1, ifelse(riesgo, .55, .06)) == 1] <- NA
gasto[rbinom(n, 1, plogis(scale(gasto)[,1]*1.5 - 1)) == 1] <- NA
datos <- data.frame(ciudad, edad, ingreso, gasto, compra)
