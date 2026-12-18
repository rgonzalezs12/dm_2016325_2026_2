# =============================================================================
# 06_shap.R · Taller 3 · Minería de Datos (2016325)
# Interpretación del modelo final con valores SHAP (sección 4.6).
#
# Lee:     data/modelos/lgb_final.txt        modelo final (LightGBM L1, salida de 05)
#          data/modelos/insumos_shap.rds     variables y reglas de codificación de 05
#          data/modelos/te_hosp.parquet      codificación del hospital de cada AIH
#          data/modelos/predicciones_test.parquet  predicción final de test (control)
#          data/i50_modelo.parquet           predictores de cada AIH
# Escribe: data/shap/*.csv, data/shap/shap_muestra.parquet
#          figuras/06_*.png
#
# Qué hace:
#   1. Prepara las AIH de TEST con exactamente la misma codificación que usó 05 y
#      comprueba que el modelo reproduce la predicción guardada.
#   2. Calcula los valores SHAP exactos (TreeSHAP, predict(type = "contrib") de
#      LightGBM) de una muestra aleatoria de 5.000 AIH de test (semilla 2016325).
#      TreeSHAP tarda ~0,1 s por AIH con 4.442 árboles en un hilo: la muestra entera
#      de test (83.899) tardaría más de 2 horas y no cambiaría las conclusiones.
#   3. Importancia global (media de |SHAP|) por variable y por grupo de variables.
#   4. Beeswarm, gráficos de dependencia y explicación de una AIH cara y una barata.
#
# Por qué test y no train: se quiere explicar cómo se comporta el modelo con datos
# que no vio, que es como se usaría. Se explica el modelo, no se ajusta nada.
#
# Unidades: el modelo predice VAL_TOT en reales (pérdida L1), así que cada valor
# SHAP está en REALES: cuánto sube o baja esa variable la predicción de esa AIH
# respecto del valor base (la predicción promedio). Base + Σ SHAP = predicción.
#
# Uso (desde la carpeta taller_3/):  Rscript 06_shap.R            (~10 minutos)
#                                    Rscript 06_shap.R recalcular  (ignora la caché)
# Si ya existe data/shap/shap_muestra.parquet de la misma muestra, se reutiliza y
# el script solo rehace tablas y figuras (segundos).
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(data.table)
  library(lightgbm)
  library(ggplot2)
})

invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "es_ES.UTF-8")))
options(scipen = 999, width = 110)

SEMILLA   <- 2016325
N_MUESTRA <- as.integer(Sys.getenv("N_SHAP", "5000"))   # N_SHAP solo para pruebas rápidas
DIR_MOD   <- file.path("data", "modelos")
DIR_SHAP  <- file.path("data", "shap")
DIR_FIG   <- "figuras"
dir.create(DIR_SHAP, showWarnings = FALSE, recursive = TRUE)
dir.create(DIR_FIG, showWarnings = FALSE, recursive = TRUE)
RECALCULAR <- "recalcular" %in% commandArgs(trailingOnly = TRUE)

guardar <- function(df, nombre) fwrite(df, file.path(DIR_SHAP, nombre))
titulo  <- function(x) cat("\n", strrep("=", 70), "\n", x, "\n", strrep("=", 70), "\n", sep = "")
t_ini   <- Sys.time()

# =============================================================================
titulo("1. Datos de test con la codificación del modelo final")
# =============================================================================
ins    <- readRDS(file.path(DIR_MOD, "insumos_shap.rds"))
modelo <- lgb.load(file.path(DIR_MOD, "lgb_final.txt"))
VARS   <- ins$vars

test <- as.data.table(read_parquet("data/i50_modelo.parquet"))[particion == "test"]
te   <- as.data.table(read_parquet(file.path(DIR_MOD, "te_hosp.parquet")))[particion == "test"]
test <- merge(test, te[, .(N_AIH, te_hosp)], by = "N_AIH")
setorder(test, N_AIH)

# Igual que preparar_lgb() de 05_modelos.R: lógicas a 0/1 y factores a enteros con
# las reglas de train (si cambiara la codificación, la predicción no coincidiría).
preparar_lgb <- function(x) {
  x <- copy(x[, ..VARS])
  for (v in names(x)) if (is.logical(x[[v]])) set(x, j = v, value = as.integer(x[[v]]))
  as.matrix(lgb.convert_with_rules(x, rules = ins$reglas)$data)
}

# Muestra aleatoria de test, reproducible
set.seed(SEMILLA)
idx  <- sort(sample(nrow(test), N_MUESTRA))
mues <- test[idx]
X    <- preparar_lgb(mues)

# Control: la predicción de este modelo es la que 05 guardó para test
pred_05 <- as.data.table(read_parquet(file.path(DIR_MOD, "predicciones_test.parquet")))
p_cruda <- predict(modelo, X)
dif <- max(abs(pmax(p_cruda, 1) - pred_05$pred_final[match(mues$N_AIH, pred_05$N_AIH)]))
cat("Muestra:", N_MUESTRA, "AIH de test · diferencia máxima con la predicción de 05:",
    signif(dif, 3), "R$\n")
stopifnot(dif < 0.01)
wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)
cat("WAPE del modelo final en la muestra:", round(wape(mues$VAL_TOT, pmax(p_cruda, 1)), 2),
    "% (en todo test: 12,01 %)\n")

# =============================================================================
titulo("2. Valores SHAP (TreeSHAP exacto de LightGBM)")
# =============================================================================
f_cache <- file.path(DIR_SHAP, "shap_muestra.parquet")
usar_cache <- FALSE
if (file.exists(f_cache) && !RECALCULAR) {
  cache <- as.data.table(read_parquet(f_cache))
  usar_cache <- identical(cache$N_AIH, mues$N_AIH)
}
if (usar_cache) {
  cat("Se reutilizan los SHAP guardados en", f_cache, "\n")
  S    <- as.matrix(cache[, ..VARS])
  base <- cache$base[1]
} else {
  cat("Calculando SHAP de", N_MUESTRA, "AIH (unos 10 minutos)...\n")
  t0 <- Sys.time()
  contrib <- predict(modelo, X, type = "contrib")   # columnas: variables + término base
  cat("Tiempo:", round(as.numeric(difftime(Sys.time(), t0, units = "mins")), 1), "min\n")
  S    <- contrib[, seq_along(VARS), drop = FALSE]
  colnames(S) <- VARS
  base <- contrib[1, ncol(contrib)]
  write_parquet(cbind(data.table(N_AIH = mues$N_AIH, base = contrib[, ncol(contrib)]),
                      as.data.table(S)), f_cache)
}
# Propiedad de SHAP: base + suma de contribuciones = predicción del modelo
stopifnot(max(abs(base + rowSums(S) - p_cruda)) < 1e-4)
cat("Valor base (predicción promedio del modelo):", round(base, 2), "R$\n")
cat("Comprobado: base + Σ SHAP = predicción en las", N_MUESTRA, "AIH\n")

# =============================================================================
titulo("3. Importancia global")
# =============================================================================
# Grupos de variables para hablar de conceptos y no de 58 columnas
GRUPOS <- list(
  "UCI"                     = c("UTI_MES_TO", "uso_uti", "tipo_uti", "prop_dias_uti"),
  "Permanencia"             = c("DIAS_PERM", "estancia_cero", "larga_permanencia"),
  "Procedimiento realizado" = c("proc_rea_g", "grupo_proc_rea", "proc_quirurgico", "proc_cambio",
                                "COMPLEX", "alta_complejidad", "FINANC"),
  "Desenlace"               = c("cobranca_g"),
  "Hospital"                = c("te_hosp", "hosp_aih_anio", "hosp_pct_uti", "camas_sus",
                                "camas_uti_sus", "hosp_tiene_uti", "tipo_establecimiento",
                                "nat_jur_grupo", "GESTAO", "GESTOR_TP", "regct_g"),
  "Ingreso (solicitud y diagnóstico)" = c("proc_solic_g", "espec_g", "CAR_INT", "DIAG_PRINC"),
  "Comorbilidades"          = c("n_diag_sec", "tiene_diag_sec", "cap_diag_sec1", "dsec_adquirido",
                                grep("^dsec_", VARS, value = TRUE)),
  "Paciente"                = c("SEXO", "edad_anos", "grupo_edad", "RACA_COR", "extranjero"),
  "Lugar y tiempo"          = c("uf", "region", "anio_inter", "mes_inter", "dia_semana_inter",
                                "fin_semana_inter", "fuera_municipio", "fuera_uf",
                                "pob_mun_res", "pob_mun_hosp")
)
grupo_de <- setNames(rep(names(GRUPOS), lengths(GRUPOS)), unlist(GRUPOS))
grupo_de <- grupo_de[!duplicated(names(grupo_de))]
stopifnot(all(VARS %in% names(grupo_de)))

# Nombres legibles para las figuras
ETIQ <- c(
  UTI_MES_TO = "Días de UCI", uso_uti = "Usó UCI", tipo_uti = "Tipo de UCI",
  prop_dias_uti = "% de la estancia en UCI", DIAS_PERM = "Días de permanencia",
  estancia_cero = "Estancia de 0 días", larga_permanencia = "Larga permanencia",
  proc_rea_g = "Procedimiento realizado", grupo_proc_rea = "Grupo del procedimiento",
  proc_quirurgico = "Procedimiento quirúrgico", proc_cambio = "Cambió el procedimiento",
  COMPLEX = "Complejidad", alta_complejidad = "Alta complejidad", FINANC = "Financiamiento",
  cobranca_g = "Desenlace", te_hosp = "Hospital (costo típico)",
  hosp_aih_anio = "Volumen I50 del hospital", hosp_pct_uti = "% AIH con UCI del hospital",
  camas_sus = "Camas SUS", camas_uti_sus = "Camas UCI SUS", hosp_tiene_uti = "Hospital con UCI",
  tipo_establecimiento = "Tipo de establecimiento", nat_jur_grupo = "Naturaleza jurídica",
  GESTAO = "Gestión", GESTOR_TP = "Tipo de gestor", regct_g = "Régimen contractual",
  proc_solic_g = "Procedimiento solicitado", espec_g = "Especialidad de la cama",
  CAR_INT = "Carácter de la internación", DIAG_PRINC = "Diagnóstico principal",
  n_diag_sec = "Nº diagnósticos secundarios", tiene_diag_sec = "Tiene diag. secundario",
  cap_diag_sec1 = "Capítulo del diag. secundario", dsec_adquirido = "Diag. adquirido",
  SEXO = "Sexo", edad_anos = "Edad", grupo_edad = "Grupo de edad", RACA_COR = "Raza o color",
  extranjero = "Extranjero", uf = "Estado (UF)", region = "Región",
  anio_inter = "Año de internación", mes_inter = "Mes de internación",
  dia_semana_inter = "Día de la semana", fin_semana_inter = "Fin de semana",
  fuera_municipio = "Fuera del municipio", fuera_uf = "Fuera del estado",
  pob_mun_res = "Población municipio residencia", pob_mun_hosp = "Población municipio hospital",
  dsec_hipertension = "Hipertensión", dsec_diabetes = "Diabetes", dsec_renal = "Enf. renal",
  dsec_neumonia = "Neumonía", dsec_epoc = "EPOC", dsec_fibrilacion = "Fibrilación auricular",
  dsec_shock = "Choque", dsec_insuf_respiratoria = "Insuf. respiratoria",
  dsec_cardiopatia_isquemica = "Cardiopatía isquémica")
etiq <- function(v) ifelse(v %in% names(ETIQ), ETIQ[v], v)

abs_media <- colMeans(abs(S))
imp <- data.table(variable = VARS, etiqueta = etiq(VARS), grupo = grupo_de[VARS],
                  shap_abs_medio = abs_media,
                  pct_importancia = 100 * abs_media / sum(abs_media))
setorder(imp, -shap_abs_medio)
imp[, ranking := .I]
guardar(imp, "importancia_global.csv")
print(imp[1:20, .(ranking, variable, grupo, shap_abs_medio = round(shap_abs_medio, 1),
                  pct = round(pct_importancia, 1))])

# Por grupo: suma de las contribuciones de sus variables en cada AIH (SHAP es aditivo)
S_grupo <- sapply(names(GRUPOS), function(g) rowSums(S[, intersect(GRUPOS[[g]], VARS), drop = FALSE]))
imp_g <- data.table(grupo = colnames(S_grupo), shap_abs_medio = colMeans(abs(S_grupo)))
imp_g[, pct_importancia := 100 * shap_abs_medio / sum(shap_abs_medio)]
setorder(imp_g, -shap_abs_medio)
guardar(imp_g, "importancia_grupos.csv")
cat("\nImportancia por grupo de variables:\n"); print(imp_g[, lapply(.SD, function(z) if (is.numeric(z)) round(z, 1) else z)])

# =============================================================================
titulo("4. La UCI y la tarifa diaria: pendiente de los SHAP por día de UCI")
# =============================================================================
# Si el modelo aprende la tarifa diaria, la suma de los SHAP de las variables de UCI
# debe crecer cerca de la tarifa por cada día adicional (R$ 600 adulto II, etc.).
uci <- data.table(tipo_uti = mues$tipo_uti, dias_uti = mues$UTI_MES_TO,
                  shap_uci = S_grupo[, "UCI"])
pend <- uci[dias_uti > 0, {
  if (.N >= 30) {
    f <- lm(shap_uci ~ dias_uti)
    list(n = .N, r_por_dia = unname(coef(f)[2]), r2 = summary(f)$r.squared)
  } else list(n = .N, r_por_dia = NA_real_, r2 = NA_real_)
}, by = tipo_uti][order(-n)]
tarifa <- fread(file.path("data", "variables", "proxies_tarifa_uti.csv"))
pend[, tarifa_diaria := tarifa$tarifa[match(as.character(tipo_uti), tarifa$MARCA_UTI)]]
guardar(pend, "uci_pendiente_por_dia.csv")
print(pend)
pct_uci <- imp_g[grupo == "UCI", pct_importancia]
cat(sprintf("\nLa UCI explica el %.1f %% de la importancia total (media de |SHAP|)\n", pct_uci))

# =============================================================================
titulo("5. Casos individuales: una AIH de costo alto y una de costo bajo")
# =============================================================================
# Regla fija, sin mirar el resultado: entre las AIH de la muestra con error < 5 %,
# la más cercana al percentil 99 del costo (alto) y al percentil 10 (bajo).
mues[, pred := pmax(p_cruda, 1)]
mues[, err_pct := 100 * abs(VAL_TOT - pred) / VAL_TOT]
q <- quantile(test$VAL_TOT, c(0.10, 0.99))
bien <- mues[err_pct < 5]
caso_alto <- bien[which.min(abs(VAL_TOT - q[2]))]$N_AIH
caso_bajo <- bien[which.min(abs(VAL_TOT - q[1]))]$N_AIH

valor_txt <- function(v, x) {
  z <- x[[v]]
  # te_hosp está en log: se muestra como costo típico del hospital en reales
  if (v == "te_hosp") return(paste0("R$ ", formatC(exp(z), format = "d", big.mark = ".", decimal.mark = ",")))
  if (is.logical(z)) return(ifelse(z, "sí", "no"))
  if (is.numeric(z)) return(formatC(z, format = "fg", digits = 4, big.mark = ".", decimal.mark = ","))
  as.character(z)
}
explicar <- function(n_aih, nombre) {
  i  <- which(mues$N_AIH == n_aih)
  fi <- mues[i]
  ex <- data.table(variable = VARS, etiqueta = etiq(VARS), shap = S[i, ],
                   valor = vapply(VARS, valor_txt, character(1), x = fi))
  ex <- ex[order(-abs(shap))]
  guardar(ex, paste0("caso_", nombre, ".csv"))
  cat(sprintf("\nCaso %s · AIH %s · %s, %s · %s · VAL_TOT R$ %.2f · predicho R$ %.2f\n",
              nombre, n_aih, fi$uf, as.character(fi$grupo_edad), as.character(fi$cobranca_g),
              fi$VAL_TOT, fi$pred))
  print(ex[1:10, .(etiqueta, valor, shap = round(shap, 1))])
  list(i = i, ex = ex, fila = fi)
}
alto <- explicar(caso_alto, "alto")
bajo <- explicar(caso_bajo, "bajo")
resumen_casos <- rbindlist(lapply(list(alto = alto, bajo = bajo), function(z)
  data.table(N_AIH = z$fila$N_AIH, uf = z$fila$uf, edad = z$fila$edad_anos,
             sexo = as.character(z$fila$SEXO), dias = z$fila$DIAS_PERM,
             dias_uti = z$fila$UTI_MES_TO, tipo_uti = as.character(z$fila$tipo_uti),
             procedimiento = as.character(z$fila$proc_rea_g),
             desenlace = as.character(z$fila$cobranca_g),
             VAL_TOT = z$fila$VAL_TOT, predicho = z$fila$pred, base = base)), idcol = "caso")
guardar(resumen_casos, "casos_resumen.csv")

# =============================================================================
titulo("6. Figuras")
# =============================================================================
reales <- scales::label_number(prefix = "R$ ", big.mark = ".", decimal.mark = ",", accuracy = 1)
AZUL <- "#2a78d6"; NARANJA <- "#eb6834"; GRIS <- "#9aa0a6"
theme_set(theme_minimal(base_size = 11) +
            theme(panel.grid.minor = element_blank(), plot.title = element_text(face = "bold"),
                  plot.title.position = "plot", legend.position = "top",
                  plot.caption = element_text(color = "grey40", hjust = 0)))
guardar_fig <- function(p, nombre, ancho = 8, alto = 5)
  ggsave(file.path(DIR_FIG, nombre), p, width = ancho, height = alto, dpi = 150,
         device = ragg::agg_png, bg = "white")
pie <- sprintf("Valores SHAP de %s AIH de test (muestra aleatoria, semilla %d). En reales.",
               format(N_MUESTRA, big.mark = ".", decimal.mark = ","), SEMILLA)
TOP <- 15

# 6a. Importancia global (top 15) y por grupo
ti <- imp[1:TOP]
ti[, etiqueta := factor(etiqueta, levels = rev(etiqueta))]
p <- ggplot(ti, aes(shap_abs_medio, etiqueta, fill = grupo)) +
  geom_col(width = 0.7) +
  geom_text(aes(label = reales(shap_abs_medio)), hjust = -0.15, size = 3) +
  scale_x_continuous(labels = reales, expand = expansion(mult = c(0, 0.15))) +
  scale_fill_brewer(palette = "Set2", name = NULL) +
  labs(title = "Importancia global: cuánto mueve cada variable la predicción, en promedio",
       subtitle = "Media del valor absoluto de SHAP (R$ por internación), 15 variables más importantes",
       x = "Media de |SHAP| (R$)", y = NULL, caption = pie) +
  theme(legend.position = "right")
guardar_fig(p, "06_importancia_global.png", 9, 5.5)

ig <- copy(imp_g)
ig[, grupo := factor(grupo, levels = rev(grupo))]
p <- ggplot(ig, aes(pct_importancia, grupo)) +
  geom_col(fill = AZUL, width = 0.65) +
  geom_text(aes(label = sprintf("%.1f %%", pct_importancia)), hjust = -0.15, size = 3.2) +
  scale_x_continuous(expand = expansion(mult = c(0, 0.15))) +
  labs(title = "Importancia por grupo de variables",
       subtitle = "SHAP sumado dentro de cada grupo; % de la media de |SHAP| total",
       x = "% de la importancia", y = NULL, caption = pie)
guardar_fig(p, "06_importancia_grupos.png", 8, 4.5)

# 6b. Beeswarm (top 15). Color = valor de la variable escalado entre su p5 y su p95
# (rojo alto, azul bajo); las categóricas sin orden van en gris. Se escala por valor
# y no por rango porque muchas variables tienen un 0 muy frecuente (sin UCI).
bee <- rbindlist(lapply(as.character(imp$variable[1:TOP]), function(v) {
  z <- mues[[v]]
  color <- NA_real_
  if (is.numeric(z) || is.logical(z)) {
    z <- as.numeric(z)
    lim <- quantile(z, c(0.05, 0.95), na.rm = TRUE)
    if (lim[2] <= lim[1]) lim <- range(z, na.rm = TRUE)
    color <- pmin(pmax((z - lim[1]) / (lim[2] - lim[1]), 0), 1)
  }
  data.table(variable = v, etiqueta = etiq(v), shap = S[, v], color = color)
}))
bee[, etiqueta := factor(etiqueta, levels = rev(etiq(imp$variable[1:TOP])))]
set.seed(SEMILLA)
bee[, y := as.numeric(etiqueta) + runif(.N, -0.35, 0.35)]
p <- ggplot(bee, aes(shap, y, color = color)) +
  geom_vline(xintercept = 0, color = "grey50") +
  geom_point(size = 0.5, alpha = 0.5) +
  scale_x_continuous(trans = scales::pseudo_log_trans(sigma = 50, base = 10),
                     breaks = c(-10000, -1000, -100, 0, 100, 1000, 10000), labels = reales) +
  scale_y_continuous(breaks = seq_len(TOP), labels = levels(bee$etiqueta)) +
  scale_color_gradient(low = AZUL, high = "#d62728", na.value = GRIS,
                       name = "Valor de la variable", breaks = c(0, 1),
                       labels = c("bajo", "alto")) +
  labs(title = "Beeswarm: efecto de cada variable en cada internación",
       subtitle = "Cada punto es una AIH; a la derecha, la variable sube el costo predicho. Gris: categórica sin orden",
       x = "Valor SHAP (R$, escala pseudo-logarítmica)", y = NULL, caption = pie) +
  theme(legend.position = "right")
guardar_fig(p, "06_beeswarm.png", 9.5, 6.5)

# 6c. Dependencia: días de UCI (color: tipo de UCI). Se grafica el SHAP del grupo UCI,
# porque días y tipo se reparten el efecto entre varias columnas.
top_tipos <- uci[dias_uti > 0, .N, by = tipo_uti][order(-N)][1:3, as.character(tipo_uti)]
uci[, tipo_g := fifelse(dias_uti == 0, "No usó UCI",
                        fifelse(as.character(tipo_uti) %in% top_tipos, as.character(tipo_uti), "Otra UCI"))]
p <- ggplot(uci[dias_uti <= quantile(dias_uti[dias_uti > 0], 0.99)],
            aes(dias_uti, shap_uci, color = tipo_g)) +
  geom_hline(yintercept = 0, color = "grey50") +
  geom_jitter(width = 0.25, height = 0, size = 0.8, alpha = 0.5) +
  geom_smooth(data = uci[dias_uti > 0 & tipo_g != "Otra UCI" & dias_uti <= 30],
              method = "lm", se = FALSE, linewidth = 0.8) +
  scale_y_continuous(labels = reales) +
  scale_color_brewer(palette = "Dark2", name = NULL) +
  labs(title = "Dependencia: días de UCI",
       subtitle = "SHAP de las variables de UCI (días, tipo, uso, % de la estancia) según los días en UCI",
       x = "Días de UCI (UTI_MES_TO)", y = "SHAP de la UCI (R$)", caption = pie)
guardar_fig(p, "06_dependencia_uci.png", 8.5, 5.5)

# 6d. Dependencia: días de permanencia (color: usó UCI)
dp <- data.table(dias = mues$DIAS_PERM, shap = S[, "DIAS_PERM"],
                 uci = fifelse(mues$uso_uti, "Con UCI", "Sin UCI"))
p <- ggplot(dp[dias <= quantile(dias, 0.99)], aes(dias, shap, color = uci)) +
  geom_hline(yintercept = 0, color = "grey50") +
  geom_jitter(width = 0.25, height = 0, size = 0.8, alpha = 0.45) +
  scale_y_continuous(labels = reales) +
  scale_color_manual(values = c("Con UCI" = NARANJA, "Sin UCI" = AZUL), name = NULL) +
  labs(title = "Dependencia: días de permanencia",
       subtitle = "SHAP de DIAS_PERM; el color muestra la interacción con el uso de UCI",
       x = "Días de permanencia (DIAS_PERM)", y = "SHAP (R$)", caption = pie)
guardar_fig(p, "06_dependencia_dias.png", 8.5, 5.5)

# 6e. Dependencia: hospital (te_hosp, costo típico del hospital en log) y edad
dh <- data.table(te = exp(mues$te_hosp), shap = S_grupo[, "Hospital"],
                 hosp_uti = fifelse(is.na(mues$hosp_tiene_uti), "Sin dato CNES",
                                    fifelse(mues$hosp_tiene_uti, "Hospital con UCI", "Hospital sin UCI")))
p <- ggplot(dh, aes(te, shap, color = hosp_uti)) +
  geom_hline(yintercept = 0, color = "grey50") +
  geom_point(size = 0.8, alpha = 0.45) +
  scale_x_log10(labels = reales) +
  scale_y_continuous(labels = reales) +
  scale_color_manual(values = c("Hospital con UCI" = NARANJA, "Hospital sin UCI" = AZUL,
                                "Sin dato CNES" = GRIS), name = NULL) +
  labs(title = "Dependencia: el hospital",
       subtitle = "SHAP de todas las variables del hospital según su costo típico (media geométrica suavizada, train)",
       x = "Costo típico del hospital (exp(te_hosp), escala log)", y = "SHAP del hospital (R$)",
       caption = pie)
guardar_fig(p, "06_dependencia_hospital.png", 8.5, 5.5)

de <- data.table(edad = mues$edad_anos, shap = S[, "edad_anos"] + S[, "grupo_edad"])
p <- ggplot(de, aes(edad, shap)) +
  geom_hline(yintercept = 0, color = "grey50") +
  geom_point(size = 0.7, alpha = 0.35, color = AZUL) +
  geom_smooth(method = "loess", se = FALSE, color = NARANJA, linewidth = 0.8) +
  scale_y_continuous(labels = reales) +
  labs(title = "Dependencia: edad",
       subtitle = "SHAP de la edad (años y grupo de edad): efecto pequeño frente a la UCI o los días",
       x = "Edad (años)", y = "SHAP (R$)", caption = pie)
guardar_fig(p, "06_dependencia_edad.png", 8, 5)

# 6f. Cascada (waterfall) de los dos casos: 10 variables con mayor |SHAP| y el resto
cascada <- function(caso, nombre, titulo_fig) {
  ex <- copy(caso$ex)
  top <- ex[1:10]
  resto <- ex[-(1:10), sum(shap)]
  d <- rbind(top[, .(etiqueta = paste0(etiqueta, " = ", valor), shap)],
             data.table(etiqueta = sprintf("Otras %d variables", nrow(ex) - 10), shap = resto))
  d[, fin := base + cumsum(shap)]
  d[, ini := fin - shap]
  d[, pos := rev(seq_len(.N))]
  d[, signo := fifelse(shap >= 0, "Sube", "Baja")]
  f <- caso$fila
  p <- ggplot(d) +
    geom_rect(aes(xmin = pmin(ini, fin), xmax = pmax(ini, fin), ymin = pos - 0.4, ymax = pos + 0.4,
                  fill = signo)) +
    geom_text(aes(x = pmax(ini, fin), y = pos, label = paste0(ifelse(shap >= 0, "+", "−"), formatC(abs(shap), format = "d", big.mark = ".", decimal.mark = ","))), hjust = -0.1, size = 3) +
    geom_vline(xintercept = base, linetype = "dashed", color = "grey40") +
    geom_vline(xintercept = f$pred, color = "grey20") +
    scale_y_continuous(breaks = d$pos, labels = d$etiqueta) +
    scale_x_continuous(labels = reales, expand = expansion(mult = c(0.05, 0.15))) +
    scale_fill_manual(values = c("Sube" = "#d62728", "Baja" = AZUL), name = NULL) +
    labs(title = titulo_fig,
         subtitle = sprintf("Base (promedio) %s → predicho %s · observado %s · %s, %s años, %s",
                            reales(base), reales(f$pred), reales(f$VAL_TOT), f$uf,
                            round(f$edad_anos), as.character(f$cobranca_g)),
         x = "Costo predicho acumulado (R$)", y = NULL,
         caption = "Línea discontinua: valor base. Línea continua: predicción final.") +
    theme(legend.position = "none")
  guardar_fig(p, paste0("06_caso_", nombre, ".png"), 9.5, 5.5)
}
cascada(alto, "alto", "Explicación individual: una internación de costo alto")
cascada(bajo, "bajo", "Explicación individual: una internación de costo bajo")

cat("\nFiguras: figuras/06_*.png · Tablas: data/shap/*.csv\n")
cat("Tiempo total:", round(as.numeric(difftime(Sys.time(), t_ini, units = "mins")), 1), "min\n")
