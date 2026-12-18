# Clase 13 - Solucion de los cinco ejercicios de practica.
# Ejecutar desde la raiz del proyecto: source("R/ejercicios.R", encoding="UTF-8")
# Solo utiliza paquetes incluidos en R. R >= 3.6.0.
resolver <- function() {
  if (getRversion() < "3.6.0") stop("Se necesita R >= 3.6.0")
  dir.create("resultados", showWarnings = FALSE)
  dir.create("datos", showWarnings = FALSE)
  alpha <- 0.05
  # Se fija tambien el algoritmo para reproducir sample() en R moderno.
  RNGkind("Mersenne-Twister", "Inversion", "Rejection")
  set.seed(42)
  n <- 120
  ventas <- data.frame(
    mes = rep(1:12, times = 10),
    publicidad = round(runif(n, min = 2.0, max = 4.5), 1),
    precio = round(runif(n, min = 13.0, max = 15.5), 1),
    region = sample(c("Norte", "Sur", "Este", "Oeste"), n, replace = TRUE),
    promo = sample(c(0L, 1L), n, replace = TRUE)
  )
  ventas$ventas <- round(100 + 18 * ventas$publicidad - 5 * ventas$precio +
                           rnorm(n, mean = 0, sd = 8))
  # Referencia explicita: Norte. Se fija el contraste tratamiento.
  ventas$region <- factor(ventas$region, levels = c("Norte", "Sur", "Este", "Oeste"))
  contrasts(ventas$region) <- contr.treatment(levels(ventas$region), base = 1)
  write.csv(ventas, "datos/ventas.csv", row.names = FALSE)

  guardar <- function(x, nombre) write.csv(x, file.path("resultados", nombre), row.names = FALSE)
  tabla_coef <- function(m) {
    a <- coef(summary(m))
    ic <- if (inherits(m, "glm")) {
      # IC de Wald al 95%; se explicita el metodo.
      cbind(coef(m) - qnorm(.975) * a[, 2], coef(m) + qnorm(.975) * a[, 2])
    } else confint(m)
    data.frame(termino = rownames(a), estimacion = a[, 1], error_estandar = a[, 2],
               estadistico = a[, 3], p_valor = a[, 4], IC95_inf = ic[, 1], IC95_sup = ic[, 2], row.names = NULL)
  }
  md_tabla <- function(x) {
    x[] <- lapply(x, function(z) if (is.numeric(z)) formatC(z, digits = 5, format = "g") else as.character(z))
    c(paste0("| ", paste(names(x), collapse = " | "), " |"),
      paste0("| ", paste(rep("---", ncol(x)), collapse = " | "), " |"),
      apply(x, 1, function(z) paste0("| ", paste(z, collapse = " | "), " |")), "")
  }
  png_grafico <- function(archivo, dibujo, ancho = 1500, alto = 1000) {
    png(file.path("resultados", archivo), width = ancho, height = alto, res = 150)
    on.exit(dev.off())
    force(dibujo)
  }

  # EJERCICIO 1: ventas = beta0 + beta1 * publicidad + error.
  m1 <- lm(ventas ~ publicidad, data = ventas)
  s1 <- summary(m1)
  t1 <- tabla_coef(m1)
  guardar(t1, "01_coeficientes_simple.csv")
  png_grafico("01_regresion_simple.png", {
    plot(ventas$publicidad, ventas$ventas, pch = 19, col = "#245C73",
         xlab = "Publicidad (unidades del enunciado)", ylab = "Ventas",
         main = "Ventas y publicidad: regresion simple")
    abline(m1, col = "#C25B30", lwd = 2)
  })

  # EJERCICIO 2: controlar por precio. No comparar solo pendientes crudas.
  m2 <- lm(ventas ~ publicidad + precio, data = ventas)
  s2 <- summary(m2)
  t2 <- tabla_coef(m2)
  guardar(t2, "02_coeficientes_multiple.csv")
  comparacion <- data.frame(modelo = c("Simple", "Multiple"),
    R2 = c(s1$r.squared, s2$r.squared),
    R2_ajustado = c(s1$adj.r.squared, s2$adj.r.squared),
    RSE = c(s1$sigma, s2$sigma))
  guardar(comparacion, "02_comparacion_modelos.csv")
  # Aporte unico: perdida de R2 al retirar cada predictor del modelo completo.
  reducidos <- list(lm(ventas ~ precio, data = ventas), m1)
  sse_full <- deviance(m2)
  importancia <- data.frame(variable = c("publicidad", "precio"),
    beta_estandarizado = coef(m2)[-1] * sapply(ventas[c("publicidad", "precio")], sd) / sd(ventas$ventas),
    delta_R2 = sapply(reducidos, function(m) s2$r.squared - summary(m)$r.squared),
    R2_parcial = sapply(reducidos, function(m) (deviance(m) - sse_full) / deviance(m)))
  guardar(importancia, "02_importancia.csv")
  mayor <- importancia$variable[which.max(importancia$delta_R2)]

  # EJERCICIO 3: tres dummies, porque hay cuatro regiones.
  m3 <- lm(ventas ~ publicidad + precio + region, data = ventas)
  t3 <- tabla_coef(m3)
  guardar(t3, "03_coeficientes_regiones.csv")
  guardar(data.frame(model.matrix(m3)), "03_matriz_diseno.csv")
  regional <- anova(m2, m3) # prueba F conjunta: las tres pendientes regionales = 0.
  p_region <- regional$`Pr(>F)`[2]
  guardar(data.frame(modelo = c("Sin region", "Con region"), regional, check.names = FALSE), "03_prueba_F_region.csv")
  detalle_region <- vapply(which(grepl("^region", t3$termino)), function(i) {
    sprintf("- **%s vs. Norte:** diferencia ajustada de %.3f unidades de ventas; IC95%% [%.3f, %.3f]; p = %.4f. %s al nivel 0.05.",
      sub("region", "", t3$termino[i]), t3$estimacion[i], t3$IC95_inf[i], t3$IC95_sup[i], t3$p_valor[i],
      if (t3$p_valor[i] < alpha) "Es significativa" else "No es significativa")
  }, character(1))

  # EJERCICIO 4: P(promo=1 | publicidad, precio).
  m4 <- glm(promo ~ publicidad + precio, family = binomial(link = "logit"), data = ventas)
  if (!m4$converged) stop("El modelo logistico no convergio")
  t4 <- tabla_coef(m4)
  t4$OR <- exp(t4$estimacion)
  t4$OR_IC95_inf <- exp(t4$IC95_inf)
  t4$OR_IC95_sup <- exp(t4$IC95_sup)
  guardar(t4, "04_logistica_OR.csv")
  ip <- match("precio", t4$termino)
  p_hat <- fitted(m4)
  # Efecto marginal promedio: derivada local, no cambio exacto por una unidad.
  ame <- mean(coef(m4)["precio"] * p_hat * (1 - p_hat))
  escenario <- data.frame(publicidad = mean(ventas$publicidad), precio = c(14, 15))
  escenario$prob_promo <- predict(m4, newdata = escenario, type = "response")
  guardar(escenario, "04_escenario_precio.csv")

  # EJERCICIO 5: los tres diagnosticos solicitados y Cook como complemento.
  png_grafico("05_diagnosticos_multiple.png", {
    par(mfrow = c(2, 2), mar = c(4.3, 4.3, 2.5, 1))
    plot(m2, which = c(1, 2, 3, 4))
  }, 1800, 1500)
  sw <- shapiro.test(residuals(m2))
  # Prueba n*R2 de varianza (version studentizada de Breusch-Pagan/Koenker).
  aux <- lm(I(residuals(m2)^2) ~ publicidad + precio, data = ventas)
  bp <- nrow(ventas) * summary(aux)$r.squared
  p_bp <- pchisq(bp, df = 2, lower.tail = FALSE)
  # Complemento para linealidad: prueba F conjunta de curvatura e interaccion.
  m_curvo <- lm(ventas ~ publicidad + precio + I(publicidad^2) + I(precio^2) + publicidad:precio, data = ventas)
  p_curva <- anova(m2, m_curvo)$`Pr(>F)`[2]
  diagnostico <- data.frame(prueba = c("Shapiro-Wilk", "Koenker nR2", "F curvatura e interaccion"),
    p_valor = c(sw$p.value, p_bp, p_curva))
  guardar(diagnostico, "05_pruebas_diagnostico.csv")
  guardar(data.frame(fila = seq_len(n), ajustado = fitted(m2), residuo = residuals(m2),
    Cook = cooks.distance(m2), alerta_Cook = cooks.distance(m2) > 4/n), "05_residuos.csv")

  # RESPUESTAS: se calculan a partir de los modelos; no se inventan resultados.
  conclusion1 <- sprintf(paste0("En estos 120 registros simulados, el modelo con publicidad y precio explica el %.1f%% de la variabilidad de las ventas (R² ajustado = %.3f), frente al %.1f%% del modelo simple. Manteniendo el precio constante, una unidad adicional de publicidad se asocia con un cambio de %.2f unidades en las ventas. Manteniendo la publicidad constante, una unidad adicional de precio se asocia con un cambio de %.2f unidades. La variable con mayor aporte único al ajuste es %s. Esto orienta el análisis comercial, pero no permite establecer causalidad ni recomendar un presupuesto óptimo con datos reales."),
    100*s2$r.squared, s2$adj.r.squared, 100*s1$r.squared, coef(m2)["publicidad"], coef(m2)["precio"], mayor)
  conclusion2 <- sprintf(paste0("Los diagnósticos estadísticos %s evidencia de curvatura (p = %.4f), %s evidencia de varianza no constante (p = %.4f) y %s evidencia contra la normalidad de los residuos (p = %.4f), usando un nivel de 0.05. Estas pruebas deben contrastarse con los gráficos: residuos sin patrón, escala-localización aproximadamente horizontal y Q-Q cercano a la recta. No rechazar una hipótesis no demuestra que se cumpla. Antes de aplicar el modelo al negocio se necesita validación con datos reales independientes y fuera de muestra; la simulación no permite asegurar el desempeño futuro ni justificar decisiones causales."),
    if (p_curva < alpha) "muestran" else "no muestran", p_curva,
    if (p_bp < alpha) "muestran" else "no muestran", p_bp,
    if (sw$p.value < alpha) "muestran" else "no muestran", sw$p.value)
  informe <- c("# Solución de los ejercicios de práctica en R", "",
    "Fuente: PDF de Clase 13, sección final de ejercicios. Datos simulados con la receta original y semilla 42. Nivel de significación: 0.05. Las unidades monetarias no están especificadas en el enunciado.", "",
    "## 1. Regresión simple", "", "Modelo: ventas = beta0 + beta1 × publicidad + error.", "", md_tabla(t1),
    sprintf("Una unidad adicional de publicidad se asocia con %.3f unidades adicionales de ventas en promedio. R² = %.4f: el modelo explica %.1f%% de la variabilidad observada; queda %.1f%% sin explicar. Es una medida de ajuste dentro de la muestra, no una garantía de buena predicción. Su utilidad comercial requiere comparar el error con una tolerancia de negocio.",
      coef(m1)[2], s1$r.squared, 100*s1$r.squared, 100*(1-s1$r.squared)), "", "![Ajuste simple](01_regresion_simple.png)", "",
    "## 2. Regresión múltiple", "", "Modelo: ventas = beta0 + beta1 × publicidad + beta2 × precio + error.", "", md_tabla(t2), md_tabla(comparacion),
    sprintf("El R² ajustado cambia en %.4f al incluir precio. Cada pendiente describe una asociación manteniendo constante el otro predictor.", s2$adj.r.squared-s1$adj.r.squared), "", md_tabla(importancia),
    sprintf("**%s aporta más** según la pérdida de R² al excluirla. Se reportan también R² parcial y pendientes estandarizadas. Comparar únicamente el tamaño de pendientes sin considerar las escalas puede ser engañoso.", mayor), "",
    "## 3. Variable categórica", "", "Referencia: Norte. Dummies: regionSur, regionEste y regionOeste; valen 1 si el registro pertenece a esa región y 0 en otro caso. En Norte las tres valen 0. El intercepto corresponde a Norte con publicidad y precio iguales a cero, fuera del rango observado.", "", md_tabla(t3), detalle_region, "",
    sprintf("Prueba F conjunta de region: p = %.4f. %s evidencia de diferencias regionales después de controlar publicidad y precio. Esta prueba evalúa el factor completo; las pruebas individuales comparan cada región con Norte y no incluyen ajuste por comparaciones múltiples.", p_region, if (p_region < alpha) "Hay" else "No hay suficiente"), "",
    "La generación de ventas no incluye región: cualquier diferencia muestral puede surgir por azar.", "",
    "## 4. Regresión logística", "", "logit[P(promo = 1)] = beta0 + beta1 × publicidad + beta2 × precio. OR = exp(beta); intervalos de Wald al 95%.", "", md_tabla(t4),
    sprintf("Por una unidad adicional de precio, manteniendo publicidad constante, los odds de promoción se multiplican por %.4f (cambio de %.2f%% en los odds). %s evidencia estadística de asociación a 0.05 (p = %.4f). Un OR no es un cambio porcentual en la probabilidad.", t4$OR[ip], 100*(t4$OR[ip]-1), if (t4$p_valor[ip] < alpha) "Hay" else "No hay suficiente", t4$p_valor[ip]), "",
    sprintf("El efecto marginal promedio local del precio es %.3f puntos porcentuales por unidad. Para un cambio finito de precio de 14 a 15, con publicidad fijada en su media, la probabilidad pasa de %.4f a %.4f (cambio de %.3f puntos porcentuales).", 100*ame, escenario$prob_promo[1], escenario$prob_promo[2], 100*diff(escenario$prob_promo)), "", md_tabla(escenario),
    "**Contexto:** promo se sorteó independientemente de publicidad y precio. No existe una relación poblacional incorporada en esta simulación. Los coeficientes muestrales no demuestran que la empresa aplique promociones por cambios de precio.", "",
    "## 5. Diagnóstico y comunicación", "", "![Diagnósticos](05_diagnosticos_multiple.png)", "", md_tabla(diagnostico),
    "- Residuos vs. ajustados: revisar curvatura o patrones; una nube centrada en cero es compatible con linealidad.",
    "- Q-Q: cercanía a la recta es compatible con normalidad; revisar especialmente las colas.",
    "- Escala-localización: una tendencia aproximadamente horizontal es compatible con homocedasticidad; un embudo sugiere heterocedasticidad.",
    "- Cook: 4/n es una alerta de influencia, no una regla para eliminar observaciones.", "",
    "La prueba de curvatura solo detecta los términos añadidos. La independencia proviene del diseño simulado y no se demuestra con estos gráficos. mes se repite y no identifica una serie temporal ordenada.", "",
    "### Conclusión para un informe de negocio (dos párrafos)", "", conclusion1, "", conclusion2)
  writeLines(enc2utf8(informe), "resultados/solucion.md", useBytes = TRUE)
  capture.output(list(simple = summary(m1), multiple = summary(m2), regiones = summary(m3),
                      prueba_regiones = regional, logistica = summary(m4), diagnosticos = diagnostico),
                 file = "resultados/salida_modelos.txt")
  capture.output(sessionInfo(), file = "resultados/sessionInfo.txt")
  # Comprobaciones basicas de los datos y del ajuste.
  stopifnot(nrow(ventas) == 120L, all(ventas$promo %in% c(0, 1)),
            ncol(model.matrix(m3)) == 6L, all(p_hat > 0 & p_hat < 1),
            s2$r.squared >= s1$r.squared - 1e-12)
  cat(paste(informe, collapse = "\n"), "\n")
  message("Resultados guardados en resultados/solucion.md")
  invisible(list(datos = ventas, simple = m1, multiple = m2, regiones = m3, logistica = m4))
}
modelos <- resolver()
