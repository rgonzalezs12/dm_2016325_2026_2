# =============================================================================
# Taller 3 · 06 Interpretación del modelo final con SHAP
# -----------------------------------------------------------------------------
# Los valores SHAP se calculan con TreeSHAP exacto, que XGBoost trae incorporado
# (predict(..., predcontrib = TRUE)). Como las categóricas entran como columnas
# indicadoras, los SHAP de las indicadoras de una misma variable se suman: por
# la propiedad aditiva de SHAP, esa suma es la contribución de la variable
# original. Los gráficos se hacen con ggplot2.
#
# Entrada : resultados/modelo_final.rds
# Salidas : resultados/shap.rds y resultados/figuras/shap_*.png
# Uso:  Rscript R/06_shap.R
# =============================================================================

source("R/00_config.R")
source("R/funciones_modelo.R")
suppressPackageStartupMessages({ library(xgboost); library(ggplot2); library(scales) })
theme_set(theme_minimal(base_size = 11) + theme(plot.title.position = "plot",
                                                 panel.grid.minor = element_blank()))
reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
guardar <- function(p, nombre, w = 8, h = 5) ggsave(file.path(DIR_FIG, nombre), p, width = w, height = h, dpi = 150, bg = "white")

mf <- readRDS(file.path(DIR_RES, "modelo_final.rds"))
fit <- mf$fit
te <- as.data.table(mf$te)
x_te <- as.data.table(mf$x_te)
Xte <- mf$Xte

# Muestra de 5.000 internaciones de prueba (TreeSHAP es exacto pero costoso)
set.seed(SEMILLA)
i <- sort(sample(nrow(Xte), min(5000, nrow(Xte))))
# Se añaden la internación más cara y una de costo bajo para las explicaciones individuales
i_alto <- which.max(te$VAL_TOT)
i_bajo <- which.min(abs(te$VAL_TOT - quantile(te$VAL_TOT, 0.05)))
i <- sort(unique(c(i, i_alto, i_bajo)))

contrib <- predict(fit$modelo, xgb.DMatrix(Xte[i, , drop = FALSE]), predcontrib = TRUE)
# La columna del valor base se llama "BIAS" (xgboost 1.x) o es la última (3.x)
ib <- if ("BIAS" %in% colnames(contrib)) which(colnames(contrib) == "BIAS") else ncol(contrib)
bias <- contrib[1, ib]
contrib <- contrib[, -ib, drop = FALSE]
# Agregar columnas indicadoras a su variable original
var_de_col <- mf$var_de_col
if (is.null(var_de_col)) {
  # Respaldo: reconstruir el mapa por prefijo del nombre de la variable
  var_de_col <- sapply(colnames(Xte), function(cn) {
    v <- mf$vars[startsWith(cn, mf$vars)]; v[which.max(nchar(v))]
  })
}
S <- sapply(mf$vars, function(v) rowSums(contrib[, var_de_col == v, drop = FALSE]))
X <- x_te[i]
pred <- predict(fit$modelo, xgb.DMatrix(Xte[i, , drop = FALSE]))
res <- list(bias = bias, max_error_aditividad = max(abs(rowSums(S) + bias - pred)))
msg("Aditividad: máx |suma SHAP + base - predicción| = ", signif(res$max_error_aditividad, 3))

# ---- Importancia global ---------------------------------------------------------------
imp <- data.table(variable = colnames(S), media_abs = colMeans(abs(S)))[order(-media_abs)]
res$importancia <- imp
etiquetas <- c(
  proc_rea = "Procedimiento realizado", DIAS_PERM = "Días de permanencia", dias_uti = "Días de UTI",
  uso_uti = "Uso de UTI", edad = "Edad", uf_hosp = "Estado del hospital", region = "Región",
  caracter = "Carácter (electiva/urgencia)", espec_cama = "Especialidad de la cama",
  desenlace = "Desenlace", complejidad = "Complejidad", financ = "Financiación",
  proc_sol = "Procedimiento solicitado", proc_cambio = "Procedimiento cambió", cid_sub = "Subcategoría CID",
  tipo_dm = "Tipo de diabetes", complic_dm = "Complicación (CID)", complic_aguda = "Complicación aguda (coma/cetoacidosis)",
  complic_circ = "Complicación circulatoria periférica",
  n_diag_sec = "N.º diagnósticos secundarios", cap_diag_sec = "Capítulo diag. secundario",
  nat_jur = "Naturaleza jurídica hospital", gestion = "Gestión", tipo_unidad = "Tipo de establecimiento",
  camas_total = "Camas del hospital", camas_uti = "Camas UTI del hospital", hosp_tiene_uti = "Hospital con UTI",
  vol_hosp = "Volumen del hospital (enfermedad)", pob_mun_res = "Población municipio residencia",
  pob_mun_hosp = "Población municipio hospital", fuera_municipio = "Fuera del municipio de residencia",
  fuera_uf = "Fuera del estado de residencia", mes = "Mes", dia_semana = "Día de la semana",
  fin_semana = "Ingreso en fin de semana", sexo = "Sexo", raza = "Raza o color",
  n_registros_aih = "Registros de la AIH")
lbl <- function(v) ifelse(v %in% names(etiquetas), etiquetas[v], v)
TOP <- 15
top_vars <- head(imp$variable, TOP)

p <- ggplot(head(imp, TOP), aes(media_abs, reorder(lbl(variable), media_abs))) +
  geom_col(fill = "#2b6cb0") + scale_x_continuous(labels = reales) +
  labs(x = "Promedio de |SHAP| (R$ de impacto en la predicción)", y = NULL,
       title = "Importancia global de las variables (SHAP)")
guardar(p, "shap_importancia.png", h = 5.5)

# ---- Beeswarm ---------------------------------------------------------------------------
valor_norm <- function(x) {
  if (is.numeric(x)) { r <- frank(x, na.last = "keep", ties.method = "average"); (r - 1) / max(1, max(r, na.rm = TRUE) - 1) }
  else rep(NA_real_, length(x))
}
bee <- rbindlist(lapply(head(imp$variable, 12), function(v) {
  data.table(variable = lbl(v), shap = S[, v], valor = valor_norm(X[[v]]))
}))
bee[, variable := factor(variable, levels = rev(lbl(head(imp$variable, 12))))]
set.seed(1)
p <- ggplot(bee, aes(shap, variable, color = valor)) +
  geom_vline(xintercept = 0, color = "grey70") +
  geom_jitter(height = 0.28, width = 0, size = .6, alpha = .6) +
  scale_color_gradient(low = "#3b82f6", high = "#e11d48", na.value = "grey60",
                       breaks = c(0, 1), labels = c("bajo", "alto"),
                       name = "Valor de la variable\n(gris = categórica)") +
  scale_x_continuous(labels = reales) +
  labs(x = "Valor SHAP (R$ que suma o resta a la predicción)", y = NULL,
       title = "Beeswarm: efecto de cada variable en cada internación")
guardar(p, "shap_beeswarm.png", h = 6)

# ---- Dependencia ------------------------------------------------------------------------
dep_num <- head(intersect(imp$variable, names(Filter(is.numeric, X))), 3)
for (v in dep_num) {
  dd <- data.table(x = X[[v]], shap = S[, v])
  p <- ggplot(dd, aes(x, shap)) + geom_hline(yintercept = 0, color = "grey70") +
    geom_jitter(width = if (uniqueN(dd$x) < 50) 0.2 else 0, height = 0, alpha = .3, size = .8, color = "#2b6cb0") +
    geom_smooth(se = FALSE, color = "#e11d48", method = "loess", formula = y ~ x, span = .5) +
    scale_y_continuous(labels = reales) +
    labs(x = lbl(v), y = "SHAP (R$)", title = paste("Dependencia:", lbl(v)))
  if (v %in% c("DIAS_PERM", "dias_uti")) p <- p + coord_cartesian(xlim = c(0, quantile(dd$x, .995, na.rm = TRUE)))
  guardar(p, paste0("shap_dep_", v, ".png"), h = 3.8)
}
dep_cat <- head(intersect(imp$variable, names(Filter(is.factor, X))), 2)
for (v in dep_cat) {
  dd <- data.table(x = X[[v]], shap = S[, v])
  if (v %in% c("proc_rea", "proc_sol")) {
    nom <- unique(te[, .(proc_rea, proc_nombre)])
    nom <- nom[!is.na(proc_nombre)]
    dd[, x := as.character(x)]
    dd <- merge(dd, nom, by.x = "x", by.y = "proc_rea", all.x = TRUE, sort = FALSE)
    dd[!is.na(proc_nombre), x := paste0(x, " ", substr(proc_nombre, 1, 40))]
  }
  top_niv <- dd[, .N, by = x][order(-N)][1:min(12, .N), x]
  p <- ggplot(dd[x %in% top_niv], aes(shap, reorder(factor(x), shap, median))) +
    geom_vline(xintercept = 0, color = "grey70") +
    geom_boxplot(outlier.size = .4, outlier.alpha = .3, fill = "#cfe0f3") +
    scale_x_continuous(labels = reales) +
    labs(x = "SHAP (R$)", y = NULL, title = paste("Dependencia:", lbl(v), "(12 niveles más frecuentes)"))
  guardar(p, paste0("shap_dep_", v, ".png"), w = 9, h = 4.5)
}
res$dep_num <- dep_num; res$dep_cat <- dep_cat

# ---- Explicaciones individuales (cascada) ---------------------------------------------
cascada <- function(fila_te, titulo) {
  k <- match(fila_te, i)
  s <- S[k, ]
  val <- sapply(names(s), function(v) { x <- X[[v]][k]; if (is.numeric(x)) format(round(x, 1), big.mark = ".") else as.character(x) })
  d <- data.table(variable = names(s), shap = s, valor = val)[order(-abs(shap))]
  top <- d[1:8]; resto <- d[-(1:8)]
  top <- rbind(top, data.table(variable = "otras", shap = sum(resto$shap), valor = ""))
  top[, etiqueta := ifelse(variable == "otras", sprintf("Otras %d variables", nrow(resto)),
                           paste0(lbl(variable), " = ", valor))]
  top[, fin := bias + cumsum(shap)][, inicio := fin - shap]
  top[, pos := rev(seq_len(.N))]
  p <- ggplot(top) +
    geom_rect(aes(xmin = inicio, xmax = fin, ymin = pos - .4, ymax = pos + .4, fill = shap > 0)) +
    geom_text(aes(x = pmax(inicio, fin), y = pos, label = paste0(ifelse(shap > 0, "+", "-"), reales(abs(shap)))),
              hjust = -0.1, size = 3) +
    geom_vline(xintercept = bias, linetype = 2, color = "grey50") +
    scale_y_continuous(breaks = top$pos, labels = top$etiqueta) +
    scale_x_continuous(labels = reales, expand = expansion(mult = c(.05, .2))) +
    scale_fill_manual(values = c(`TRUE` = "#e11d48", `FALSE` = "#3b82f6"), guide = "none") +
    labs(x = sprintf("Base (promedio) %s → predicción %s · costo real %s",
                     reales(bias), reales(bias + sum(s)), reales(te$VAL_TOT[fila_te])),
         y = NULL, title = titulo)
  list(plot = p, tabla = top)
}
c_alto <- cascada(i_alto, "Internación de costo alto")
c_bajo <- cascada(i_bajo, "Internación de costo bajo")
guardar(c_alto$plot, "shap_caso_alto.png", w = 9, h = 4.2)
guardar(c_bajo$plot, "shap_caso_bajo.png", w = 9, h = 4.2)
res$caso_alto <- list(datos = te[i_alto], tabla = c_alto$tabla)
res$caso_bajo <- list(datos = te[i_bajo], tabla = c_bajo$tabla)

res$importancia[, etiqueta := lbl(variable)]
saveRDS(res, file.path(DIR_RES, "shap.rds"))
msg("SHAP listo.")
