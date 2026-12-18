set.seed(2026)
niveles <- c("Excelente", "Bueno", "Regular")
p <- matrix(c(.28, .12, .04,
              .05, .22, .08,
              .01, .04, .16), nrow = 3, byrow = TRUE)
conteos <- rmultinom(1, size = 200, prob = p)
evaluacion <- matrix(conteos, nrow = 3,
  dimnames = list(Presencial = niveles, Virtual = niveles))
addmargins(evaluacion)
