# Solución de los ejercicios de práctica en R

Fuente: PDF de Clase 13, sección final de ejercicios. Datos simulados con la receta original y semilla 42. Nivel de significación: 0.05. Las unidades monetarias no están especificadas en el enunciado.

## 1. Regresión simple

Modelo: ventas = beta0 + beta1 × publicidad + error.

| termino | estimacion | error_estandar | estadistico | p_valor | IC95_inf | IC95_sup |
| --- | --- | --- | --- | --- | --- | --- |
| (Intercept) | 26.468 | 3.4849 | 7.5949 | 7.9762e-12 | 19.566 | 33.369 |
| publicidad | 18.668 | 1.0255 | 18.204 | 4.634e-36 | 16.637 | 20.698 |

Una unidad adicional de publicidad se asocia con 18.668 unidades adicionales de ventas en promedio. R² = 0.7374: el modelo explica 73.7% de la variabilidad observada; queda 26.3% sin explicar. Es una medida de ajuste dentro de la muestra, no una garantía de buena predicción. Su utilidad comercial requiere comparar el error con una tolerancia de negocio.

![Ajuste simple](01_regresion_simple.png)

## 2. Regresión múltiple

Modelo: ventas = beta0 + beta1 × publicidad + beta2 × precio + error.

| termino | estimacion | error_estandar | estadistico | p_valor | IC95_inf | IC95_sup |
| --- | --- | --- | --- | --- | --- | --- |
| (Intercept) | 96.386 | 14.335 |  6.724 | 6.829e-10 | 67.997 | 124.77 |
| publicidad | 18.634 | 0.93476 | 19.934 | 1.9995e-39 | 16.782 | 20.485 |
| precio | -4.8972 | 0.97906 | -5.0019 | 2.0175e-06 | -6.8362 | -2.9582 |

| modelo | R2 | R2_ajustado | RSE |
| --- | --- | --- | --- |
| Simple | 0.73742 | 0.7352 | 8.3624 |
| Multiple | 0.78368 | 0.77998 | 7.6225 |

El R² ajustado cambia en 0.0448 al incluir precio. Cada pendiente describe una asociación manteniendo constante el otro predictor.

| variable | beta_estandarizado | delta_R2 | R2_parcial |
| --- | --- | --- | --- |
| publicidad | 0.85717 | 0.73469 | 0.77254 |
| precio | -0.21508 | 0.046258 | 0.17617 |

**publicidad aporta más** según la pérdida de R² al excluirla. Se reportan también R² parcial y pendientes estandarizadas. Comparar únicamente el tamaño de pendientes sin considerar las escalas puede ser engañoso.

## 3. Variable categórica

Referencia: Norte. Dummies: regionSur, regionEste y regionOeste; valen 1 si el registro pertenece a esa región y 0 en otro caso. En Norte las tres valen 0. El intercepto corresponde a Norte con publicidad y precio iguales a cero, fuera del rango observado.

| termino | estimacion | error_estandar | estadistico | p_valor | IC95_inf | IC95_sup |
| --- | --- | --- | --- | --- | --- | --- |
| (Intercept) | 99.386 | 14.546 | 6.8327 | 4.316e-10 | 70.571 |  128.2 |
| publicidad | 18.623 | 0.94471 | 19.713 | 1.5909e-38 | 16.751 | 20.494 |
| precio | -5.0908 | 0.98512 | -5.1678 | 1.0196e-06 | -7.0423 | -3.1393 |
| regionSur | -0.33431 | 1.9181 | -0.17429 | 0.86194 | -4.134 | 3.4654 |
| regionEste | 1.4898 | 1.8793 | 0.79273 | 0.42958 | -2.2331 | 5.2126 |
| regionOeste | -2.5226 | 2.0159 | -1.2513 | 0.21337 | -6.5162 | 1.4709 |

- **Sur vs. Norte:** diferencia ajustada de -0.334 unidades de ventas; IC95% [-4.134, 3.465]; p = 0.8619. No es significativa al nivel 0.05.
- **Este vs. Norte:** diferencia ajustada de 1.490 unidades de ventas; IC95% [-2.233, 5.213]; p = 0.4296. No es significativa al nivel 0.05.
- **Oeste vs. Norte:** diferencia ajustada de -2.523 unidades de ventas; IC95% [-6.516, 1.471]; p = 0.2134. No es significativa al nivel 0.05.

Prueba F conjunta de region: p = 0.2926. No hay suficiente evidencia de diferencias regionales después de controlar publicidad y precio. Esta prueba evalúa el factor completo; las pruebas individuales comparan cada región con Norte y no incluyen ajuste por comparaciones múltiples.

La generación de ventas no incluye región: cualquier diferencia muestral puede surgir por azar.

## 4. Regresión logística

logit[P(promo = 1)] = beta0 + beta1 × publicidad + beta2 × precio. OR = exp(beta); intervalos de Wald al 95%.

| termino | estimacion | error_estandar | estadistico | p_valor | IC95_inf | IC95_sup | OR | OR_IC95_inf | OR_IC95_sup |
| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |
| (Intercept) | 5.3747 | 3.8183 | 1.4076 | 0.15925 | -2.1091 | 12.858 | 215.86 | 0.12135 | 3.84e+05 |
| publicidad | 0.055335 | 0.24751 | 0.22357 | 0.82309 | -0.42977 | 0.54044 | 1.0569 | 0.65066 | 1.7168 |
| precio | -0.38993 | 0.26113 | -1.4932 | 0.13537 | -0.90174 | 0.12187 | 0.6771 | 0.40586 | 1.1296 |

Por una unidad adicional de precio, manteniendo publicidad constante, los odds de promoción se multiplican por 0.6771 (cambio de -32.29% en los odds). No hay suficiente evidencia estadística de asociación a 0.05 (p = 0.1354). Un OR no es un cambio porcentual en la probabilidad.

El efecto marginal promedio local del precio es -9.561 puntos porcentuales por unidad. Para un cambio finito de precio de 14 a 15, con publicidad fijada en su media, la probabilidad pasa de 0.5248 a 0.4278 (cambio de -9.695 puntos porcentuales).

| publicidad | precio | prob_promo |
| --- | --- | --- |
| 3.3158 |     14 | 0.52475 |
| 3.3158 |     15 | 0.4278 |

**Contexto:** promo se sorteó independientemente de publicidad y precio. No existe una relación poblacional incorporada en esta simulación. Los coeficientes muestrales no demuestran que la empresa aplique promociones por cambios de precio.

## 5. Diagnóstico y comunicación

![Diagnósticos](05_diagnosticos_multiple.png)

| prueba | p_valor |
| --- | --- |
| Shapiro-Wilk | 0.94466 |
| Koenker nR2 | 0.080028 |
| F curvatura e interaccion | 0.82555 |

- Residuos vs. ajustados: revisar curvatura o patrones; una nube centrada en cero es compatible con linealidad.
- Q-Q: cercanía a la recta es compatible con normalidad; revisar especialmente las colas.
- Escala-localización: una tendencia aproximadamente horizontal es compatible con homocedasticidad; un embudo sugiere heterocedasticidad.
- Cook: 4/n es una alerta de influencia, no una regla para eliminar observaciones.

La prueba de curvatura solo detecta los términos añadidos. La independencia proviene del diseño simulado y no se demuestra con estos gráficos. mes se repite y no identifica una serie temporal ordenada.

### Conclusión para un informe de negocio (dos párrafos)

En estos 120 registros simulados, el modelo con publicidad y precio explica el 78.4% de la variabilidad de las ventas (R² ajustado = 0.780), frente al 73.7% del modelo simple. Manteniendo el precio constante, una unidad adicional de publicidad se asocia con un cambio de 18.63 unidades en las ventas. Manteniendo la publicidad constante, una unidad adicional de precio se asocia con un cambio de -4.90 unidades. La variable con mayor aporte único al ajuste es publicidad. Esto orienta el análisis comercial, pero no permite establecer causalidad ni recomendar un presupuesto óptimo con datos reales.

Los diagnósticos estadísticos no muestran evidencia de curvatura (p = 0.8256), no muestran evidencia de varianza no constante (p = 0.0800) y no muestran evidencia contra la normalidad de los residuos (p = 0.9447), usando un nivel de 0.05. Estas pruebas deben contrastarse con los gráficos: residuos sin patrón, escala-localización aproximadamente horizontal y Q-Q cercano a la recta. No rechazar una hipótesis no demuestra que se cumpla. Antes de aplicar el modelo al negocio se necesita validación con datos reales independientes y fuera de muestra; la simulación no permite asegurar el desempeño futuro ni justificar decisiones causales.
