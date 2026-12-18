# 06_modelos.R - entrenamiento, evaluacion y comparacion de modelos
# Juan Felipe Rojas - 2016325
#
# Modelos:
#   1. Regresion lineal sobre log(VAL_TOT)
#   2. Arbol de decision (rpart) sobre log(VAL_TOT)
#   3. Random Forest (ranger) sobre log(VAL_TOT)
#   4. Boosting con LightGBM sobre log(VAL_TOT)
#   5. Boosting con LightGBM sobre VAL_TOT en reales
# Use LightGBM y no XGBoost porque en mi computador Windows bloquea la libreria de
# XGBoost (control de aplicaciones). Los dos son gradient boosting de arboles.
#
# La particion viene de 05_proxies.R: 70 % entrenamiento, 10 % validacion (para
# escoger el numero de arboles del boosting y el modelo final) y 20 % prueba, que
# solo se usa al final.
#
# Entrada: data/artrosis_modelo.rds (05_proxies.R)
# Salida:  resultados/comparacion_modelos.csv, resultados/modelo_final.txt, etc.

library(dplyr)
library(ggplot2)
library(scales)
library(rpart)
library(ranger)
library(lightgbm)

guardar <- function(tabla, nombre) {
  write.csv(tabla, file.path("resultados", paste0(nombre, ".csv")), row.names = FALSE)
}
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)

d <- readRDS("data/artrosis_modelo.rds")
variables <- readRDS("resultados/variables_modelo.rds")
categoricas <- variables[sapply(d[, variables], is.factor)]

entr <- d %>% filter(conjunto == "entrenamiento")
vali <- d %>% filter(conjunto == "validacion")
prue <- d %>% filter(conjunto == "prueba")

# lm, el arbol y el random forest no aceptan NA: las numericas se llenan con la
# mediana de entrenamiento (solo pasa en camas y poblacion, ver faltantes)
imputar <- function(df) {
  for (v in variables) {
    if (is.numeric(df[[v]])) df[[v]][is.na(df[[v]])] <- median(entr[[v]], na.rm = TRUE)
  }
  df$y <- log(df$VAL_TOT)
  df
}
entr_i <- imputar(entr)
vali_i <- imputar(vali)
prue_i <- imputar(prue)
formula <- as.formula(paste("y ~", paste(variables, collapse = " + ")))

pred_vali <- list()
pred_prue <- list()

# ---- 1. regresion lineal ----
m_lm <- lm(formula, data = entr_i)
pred_vali$lineal <- exp(predict(m_lm, vali_i))
pred_prue$lineal <- exp(predict(m_lm, prue_i))

# ---- 2. arbol de decision ----
m_arbol <- rpart(formula, data = entr_i, control = rpart.control(cp = 0.0005, minbucket = 30))
pred_vali$arbol <- exp(predict(m_arbol, vali_i))
pred_prue$arbol <- exp(predict(m_arbol, prue_i))

# ---- 3. random forest ----
m_rf <- ranger(formula, data = entr_i, num.trees = 300, min.node.size = 10,
               num.threads = 12, seed = 2016325)
pred_vali$random_forest <- exp(predict(m_rf, vali_i)$predictions)
pred_prue$random_forest <- exp(predict(m_rf, prue_i)$predictions)
rm(m_rf)
invisible(gc())

# ---- 4 y 5. boosting (LightGBM) ----
# los factores se pasan a numero con data.matrix y se le dice a LightGBM cuales
# columnas son categoricas
X_entr <- data.matrix(entr[, variables])
X_vali <- data.matrix(vali[, variables])
X_prue <- data.matrix(prue[, variables])
parametros <- list(objective = "regression", learning_rate = 0.05, num_leaves = 63,
                   min_data_in_leaf = 20, feature_fraction = 0.8, bagging_fraction = 0.8,
                   bagging_freq = 1, num_threads = 12, seed = 2016325, verbose = -1)

entrenar_lgb <- function(y_entr, y_vali) {
  lgb.train(params = parametros,
            data = lgb.Dataset(X_entr, label = y_entr, categorical_feature = categoricas),
            valids = list(validacion = lgb.Dataset(X_vali, label = y_vali,
                                                   categorical_feature = categoricas)),
            nrounds = 5000, early_stopping_rounds = 100, verbose = -1)
}
m_lgb_log <- entrenar_lgb(log(entr$VAL_TOT), log(vali$VAL_TOT))
pred_vali$lgb_log <- exp(predict(m_lgb_log, X_vali))
pred_prue$lgb_log <- exp(predict(m_lgb_log, X_prue))

m_lgb_reales <- entrenar_lgb(entr$VAL_TOT, vali$VAL_TOT)
pred_vali$lgb_reales <- pmax(predict(m_lgb_reales, X_vali), 0)
pred_prue$lgb_reales <- pmax(predict(m_lgb_reales, X_prue), 0)

# ---- comparacion ----
nombres <- c(lineal = "Regresion lineal sobre log(costo)", arbol = "Arbol de decision sobre log(costo)",
             random_forest = "Random Forest sobre log(costo)", lgb_log = "LightGBM sobre log(costo)",
             lgb_reales = "LightGBM sobre el costo en reales")
y <- prue$VAL_TOT
comparacion <- bind_rows(lapply(names(pred_prue), function(m) {
  p <- pred_prue[[m]]
  data.frame(modelo = nombres[m],
             wape_validacion = wape(vali$VAL_TOT, pred_vali[[m]]),
             wape_prueba = wape(y, p),
             mae = mean(abs(y - p)),
             rmse = sqrt(mean((y - p)^2)),
             r2 = 1 - sum((y - p)^2) / sum((y - mean(y))^2))
}))
print(comparacion)
guardar(comparacion, "comparacion_modelos")

# el modelo final es el de menor WAPE en VALIDACION (no en prueba). Para SHAP se
# necesita uno de los LightGBM, si ganara otro uso el mejor LightGBM.
wape_vali <- sapply(names(pred_vali), function(m) wape(vali$VAL_TOT, pred_vali[[m]]))
final <- names(which.min(wape_vali))
final_lgb <- names(which.min(wape_vali[c("lgb_log", "lgb_reales")]))
cat("Mejor modelo en validacion:", final, "- modelo para SHAP:", final_lgb, "\n")
m_final <- if (final_lgb == "lgb_log") m_lgb_log else m_lgb_reales
lgb.save(m_final, "resultados/modelo_final.txt")
p_final <- pred_prue[[final_lgb]]

# intervalo de confianza del WAPE de prueba (bootstrap con 500 remuestras)
set.seed(2016325)
boot <- replicate(500, {
  i <- sample(length(y), replace = TRUE)
  wape(y[i], p_final[i])
})

# ---- error por grupos ----
prue$prediccion <- p_final
# tramos segun la posicion del costo real (percent_rank no falla con valores repetidos)
prue$tramo_costo <- cut(percent_rank(prue$VAL_TOT), c(-Inf, 0.25, 0.75, 0.95, Inf),
                        labels = c("25 % mas barato", "25-75 %", "75-95 %", "5 % mas caro"))
grupos <- c("articulacion", "uso_uci", "financiacion", "region", "anio_ingreso", "tramo_costo")
por_grupo <- bind_rows(lapply(grupos, function(g) {
  prue %>% group_by(nivel = as.character(.data[[g]])) %>%
    summarise(n = n(), wape = wape(VAL_TOT, prediccion),
              costo_real = sum(VAL_TOT), costo_predicho = sum(prediccion)) %>%
    mutate(grupo = g)
}))
guardar(por_grupo, "error_por_grupo")

# ---- validacion en el tiempo (por fecha de ingreso) ----
# (a) entreno con los ingresos de 2024 y pruebo con los de 2025: en enero de 2025
#     cambio la tabla SIGTAP, asi que esto muestra que pasa si el modelo no ha visto
#     los precios nuevos
# (b) entreno con los ingresos hasta junio de 2025 y pruebo con los de julio a
#     diciembre de 2025: es el uso real, predecir el semestre siguiente con la tabla
#     vigente
temporal <- function(entreno, pruebo, vars) {
  y_e <- if (final_lgb == "lgb_log") log(entreno$VAL_TOT) else entreno$VAL_TOT
  m_t <- lgb.train(params = parametros,
                   data = lgb.Dataset(data.matrix(entreno[, vars]), label = y_e,
                                      categorical_feature = intersect(categoricas, vars)),
                   nrounds = m_final$best_iter, verbose = -1)
  p_t <- predict(m_t, data.matrix(pruebo[, vars]))
  p_t <- if (final_lgb == "lgb_log") exp(p_t) else pmax(p_t, 0)
  wape(pruebo$VAL_TOT, p_t)
}
ingreso_2025 <- d$dt_inter >= as.Date("2025-01-01")
segundo_sem <- d$dt_inter >= as.Date("2025-07-01")
wape_2024_2025 <- temporal(d[!ingreso_2025, ], d[ingreso_2025, ], setdiff(variables, "anio_ingreso"))
wape_semestre <- temporal(d[!segundo_sem, ], d[segundo_sem, ], variables)

resumen <- list(mejor_validacion = nombres[final], final = nombres[final_lgb], final_lgb = final_lgb,
                wape_prueba = wape(y, p_final), ic95 = quantile(boot, c(0.025, 0.975)),
                wape_2024_2025 = wape_2024_2025, wape_semestre = wape_semestre,
                n_entrenamiento = nrow(entr), n_validacion = nrow(vali), n_prueba = nrow(prue),
                n_antes_2025 = sum(!ingreso_2025), n_2025 = sum(ingreso_2025),
                n_segundo_sem = sum(segundo_sem), arboles = m_final$best_iter,
                costo_real_prueba = sum(y), costo_predicho_prueba = sum(p_final))
saveRDS(resumen, "resultados/resumen_modelos.rds")
saveRDS(prue %>% select(VAL_TOT, prediccion, articulacion, uso_uci, financiacion, anio_ingreso),
        "data/predicciones_prueba.rds")

# ---- grafico: costo real frente a costo predicho en prueba ----
limite <- quantile(prue$VAL_TOT, 0.995)
prue$ingreso <- ifelse(prue$anio_ingreso == "2025", "Ingreso en 2025", "Ingreso antes de 2025")
g <- ggplot(prue, aes(VAL_TOT, prediccion, color = ingreso)) +
  geom_point(alpha = 0.2, size = 0.7) +
  geom_abline(slope = 1, intercept = 0, linetype = "dashed") +
  scale_color_manual(values = c("Ingreso antes de 2025" = "#2E86AB", "Ingreso en 2025" = "#E07A5F"),
                     name = NULL) +
  scale_x_continuous(labels = reales) + scale_y_continuous(labels = reales) +
  coord_cartesian(xlim = c(0, limite), ylim = c(0, limite)) +
  labs(title = "Costo real frente a costo predicho (conjunto de prueba)",
       subtitle = "La linea punteada es la prediccion perfecta (hasta el percentil 99,5)",
       x = "Costo real (VAL_TOT)", y = "Costo predicho") +
  theme_minimal() + theme(legend.position = "bottom")
ggsave("resultados/figuras/real_vs_predicho.png", g, width = 7, height = 5.5, dpi = 120, bg = "white")
cat(sprintf("WAPE prueba = %.2f %% (IC95 %.2f - %.2f)\n",
            resumen$wape_prueba, resumen$ic95[1], resumen$ic95[2]))
cat(sprintf("Temporal: 2024 -> 2025 = %.2f %%; hasta jun-2025 -> jul-dic 2025 = %.2f %%\n",
            wape_2024_2025, wape_semestre))
