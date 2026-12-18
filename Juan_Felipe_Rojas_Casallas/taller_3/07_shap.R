# 07_shap.R - interpretacion del modelo final con valores SHAP
# Juan Felipe Rojas - 2016325
#
# LightGBM calcula los valores SHAP exactos de sus arboles (TreeSHAP) con
# predict(type = "contrib"). Devuelve una columna por variable con su aporte y una
# ultima columna con el valor base (la prediccion promedio). Base + aportes = prediccion.
# Los graficos se hacen con ggplot2.
#
# Si el modelo final esta en log, los SHAP estan en log del costo y se leen como
# efectos multiplicativos: un SHAP de 0,2 multiplica el costo por exp(0,2) = 1,22.
#
# Entrada: data/artrosis_modelo.rds, resultados/modelo_final.txt
# Salida:  graficos shap_* en resultados/figuras/ y tablas shap_* en resultados/

library(dplyr)
library(ggplot2)
library(scales)
library(lightgbm)

grafico <- function(g, nombre, ancho = 8, alto = 5) {
  ggsave(file.path("resultados/figuras", paste0(nombre, ".png")), g,
         width = ancho, height = alto, dpi = 120, bg = "white")
}
azul <- "#2E86AB"
rojo <- "#E07A5F"
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")

d <- readRDS("data/artrosis_modelo.rds")
variables <- readRDS("resultados/variables_modelo.rds")
resumen <- readRDS("resultados/resumen_modelos.rds")
m <- lgb.load("resultados/modelo_final.txt")
en_log <- resumen$final_lgb == "lgb_log"
unidad <- ifelse(en_log, "SHAP (log del costo)", "SHAP (R$)")

# ---- valores SHAP de todo el conjunto de prueba ----
prue <- d %>% filter(conjunto == "prueba")
X <- data.matrix(prue[, variables])
contrib <- predict(m, X, type = "contrib")
base <- contrib[1, ncol(contrib)]
shap <- contrib[, -ncol(contrib)]
colnames(shap) <- variables

# chequeo: base + suma de los SHAP tiene que dar la prediccion del modelo
diferencia <- max(abs(base + rowSums(shap) - predict(m, X)))
cat("Diferencia maxima entre base + SHAP y la prediccion:", diferencia, "\n")

# ---- importancia global ----
importancia <- sort(colMeans(abs(shap)), decreasing = TRUE)
tabla_imp <- data.frame(variable = names(importancia), media_abs_shap = importancia,
                        pct = 100 * importancia / sum(importancia))
write.csv(tabla_imp, "resultados/shap_importancia.csv", row.names = FALSE)

g <- ggplot(head(tabla_imp, 15), aes(x = reorder(variable, media_abs_shap), y = media_abs_shap)) +
  geom_col(fill = azul) +
  coord_flip() +
  labs(title = "Importancia global de las variables",
       subtitle = "Promedio del valor absoluto de SHAP en el conjunto de prueba",
       x = NULL, y = paste("Promedio de |", unidad, "|")) +
  theme_minimal()
grafico(g, "shap_importancia")

# ---- beeswarm ----
# cada punto es una internacion; el color es el valor de la variable de menor a
# mayor (percentil en las numericas). En las categoricas el color solo separa las
# categorias, en orden alfabetico (ej. FAEC azul y MAC rojo).
set.seed(2016325)
filas <- sample(nrow(prue), min(5000, nrow(prue)))
top <- head(names(importancia), 15)
abejas <- bind_rows(lapply(top, function(v) {
  x <- prue[[v]][filas]
  valor <- if (is.numeric(x)) percent_rank(x) else (as.numeric(x) - 1) / max(nlevels(x) - 1, 1)
  data.frame(variable = v, shap = shap[filas, v], valor = valor)
}))
abejas$variable <- factor(abejas$variable, levels = rev(top))
g <- ggplot(abejas, aes(x = shap, y = variable, color = valor)) +
  geom_vline(xintercept = 0, color = "grey50") +
  geom_jitter(height = 0.25, width = 0, size = 0.6, alpha = 0.5) +
  scale_color_gradient(low = azul, high = rojo, na.value = "grey70", breaks = c(0, 1),
                       labels = c("Bajo", "Alto"), name = "Valor de\nla variable") +
  labs(title = "Beeswarm: efecto de cada variable en cada internacion",
       subtitle = "Muestra de 5.000 internaciones del conjunto de prueba",
       x = unidad, y = NULL) +
  theme_minimal()
grafico(g, "shap_beeswarm", alto = 6)

# ---- dependencia: las 2 numericas y las 2 categoricas mas importantes ----
numericas <- variables[sapply(prue[, variables], is.numeric)]
dep_num <- head(names(importancia)[names(importancia) %in% numericas], 2)
dep_cat <- head(names(importancia)[!names(importancia) %in% numericas], 2)

# para el procedimiento muestro el codigo y el comienzo del nombre SIGTAP
nombres_proc <- prue %>% distinct(proc_solic, nombre_solic)
etiquetar <- function(v, x) {
  x <- as.character(x)
  if (v != "proc_solic_g") return(x)
  nombre <- nombres_proc$nombre_solic[match(x, nombres_proc$proc_solic)]
  ifelse(x == "Otro", "Otro", paste(x, substr(nombre, 1, 50)))
}

for (v in dep_num) {
  datos <- data.frame(x = prue[[v]][filas], shap = shap[filas, v],
                      articulacion = prue$articulacion[filas])
  # hasta el percentil 99 de la variable, para que unos pocos valores muy grandes no
  # aplasten el grafico
  datos <- datos %>% filter(x <= quantile(x, 0.99, na.rm = TRUE))
  g <- ggplot(datos, aes(x = x, y = shap, color = articulacion)) +
    geom_hline(yintercept = 0, color = "grey50") +
    geom_jitter(width = 0.2, height = 0, size = 0.8, alpha = 0.4) +
    scale_color_manual(values = c(Cadera = azul, Rodilla = rojo), name = NULL) +
    scale_x_continuous(labels = label_number(big.mark = ".", decimal.mark = ",")) +
    labs(title = paste("Dependencia SHAP:", v), subtitle = "Hasta el percentil 99 de la variable",
         x = v, y = unidad) +
    theme_minimal()
  grafico(g, paste0("shap_dep_", v), ancho = 7, alto = 4.5)
}

for (v in dep_cat) {
  datos <- data.frame(x = etiquetar(v, prue[[v]]), shap = shap[, v])
  # solo las 15 categorias mas frecuentes para que se pueda leer
  frecuentes <- names(sort(table(datos$x), decreasing = TRUE))[1:min(15, n_distinct(datos$x))]
  datos <- datos %>% filter(x %in% frecuentes)
  g <- ggplot(datos, aes(x = reorder(x, shap, median), y = shap)) +
    geom_hline(yintercept = 0, color = "grey50") +
    geom_boxplot(fill = azul, alpha = 0.5, outlier.size = 0.5) +
    coord_flip() +
    labs(title = paste("Dependencia SHAP:", v), x = NULL, y = unidad) +
    theme_minimal()
  grafico(g, paste0("shap_dep_", v), ancho = 10, alto = 5)
}

# ---- explicaciones individuales: un caso de costo alto y uno de costo bajo ----
# alto: el caso mas cercano al percentil 99 del costo; bajo: el mas cercano al percentil 1
# (no tomo el maximo ni el minimo porque suelen ser registros rarisimos)
alto <- which.min(abs(prue$VAL_TOT - quantile(prue$VAL_TOT, 0.99)))
bajo <- which.min(abs(prue$VAL_TOT - quantile(prue$VAL_TOT, 0.01)))
prediccion <- function(i) if (en_log) exp(base + sum(shap[i, ])) else max(base + sum(shap[i, ]), 0)

texto_valor <- function(v, i) {
  x <- prue[[v]][i]
  if (is.numeric(x)) format(round(x, 1), big.mark = ".", decimal.mark = ",") else etiquetar(v, x)
}

# tabla con las 10 variables que mas pesan en cada caso
casos <- bind_rows(lapply(c(alto, bajo), function(i) {
  orden <- order(abs(shap[i, ]), decreasing = TRUE)[1:10]
  data.frame(caso = ifelse(i == alto, "Costo alto", "Costo bajo"),
             variable = variables[orden],
             valor = sapply(variables[orden], texto_valor, i = i),
             shap = shap[i, orden],
             efecto = if (en_log) exp(shap[i, orden]) else shap[i, orden])
}))
write.csv(casos, "resultados/shap_casos.csv", row.names = FALSE)

individuales <- data.frame(
  caso = c("Costo alto", "Costo bajo"),
  costo_real = prue$VAL_TOT[c(alto, bajo)],
  costo_predicho = c(prediccion(alto), prediccion(bajo)),
  articulacion = prue$articulacion[c(alto, bajo)],
  procedimiento = prue$nombre_solic[c(alto, bajo)],
  dias_perm = prue$dias_perm[c(alto, bajo)],
  dias_uci = prue$dias_uci[c(alto, bajo)],
  financiacion = prue$financiacion[c(alto, bajo)],
  edad = prue$edad[c(alto, bajo)],
  uf = prue$uf[c(alto, bajo)])
write.csv(individuales, "resultados/shap_individuales.csv", row.names = FALSE)

# grafico de cascada: parte del valor base y cada barra suma o resta el aporte de
# una variable hasta llegar a la prediccion
cascada <- function(i, titulo) {
  orden <- order(abs(shap[i, ]), decreasing = TRUE)[1:10]
  df <- data.frame(etiqueta = c(paste(variables[orden], "=", sapply(variables[orden], texto_valor, i = i)),
                                paste("otras", length(variables) - 10, "variables")),
                   aporte = c(shap[i, orden], sum(shap[i, -orden])))
  df$fin <- base + cumsum(df$aporte)
  df$inicio <- df$fin - df$aporte
  df$pos <- rev(seq_len(nrow(df)))
  df$sentido <- ifelse(df$aporte > 0, "Sube el costo", "Baja el costo")
  g <- ggplot(df) +
    geom_rect(aes(xmin = inicio, xmax = fin, ymin = pos - 0.4, ymax = pos + 0.4, fill = sentido)) +
    geom_vline(xintercept = base, linetype = "dashed", color = "grey40") +
    geom_vline(xintercept = base + sum(shap[i, ]), color = "grey20") +
    scale_y_continuous(breaks = df$pos, labels = substr(df$etiqueta, 1, 45)) +
    scale_fill_manual(values = c("Sube el costo" = rojo, "Baja el costo" = azul), name = NULL) +
    labs(title = titulo,
         subtitle = sprintf("Real: %s | Predicho: %s (linea continua)\nValor base: %s (linea punteada)",
                            reales(prue$VAL_TOT[i]), reales(prediccion(i)),
                            reales(if (en_log) exp(base) else base)),
         x = ifelse(en_log, "Costo predicho (escala logaritmica)", "Costo predicho (R$)"), y = NULL) +
    theme_minimal() +
    theme(legend.position = "bottom")
  if (en_log) {
    marcas <- c(100, 250, 500, 1000, 2500, 5000, 10000, 25000, 50000, 100000)
    g <- g + scale_x_continuous(breaks = log(marcas), labels = reales(marcas))
  } else {
    g <- g + scale_x_continuous(labels = reales)
  }
  g
}
grafico(cascada(alto, "Explicacion de una internacion de costo alto"), "shap_caso_alto",
        ancho = 9)
grafico(cascada(bajo, "Explicacion de una internacion de costo bajo"), "shap_caso_bajo",
        ancho = 9)

saveRDS(list(importancia = importancia, base = base, en_log = en_log, diferencia = diferencia,
             dep_num = dep_num, dep_cat = dep_cat, n = nrow(prue)),
        "resultados/shap_resumen.rds")
cat("SHAP listo\n")
