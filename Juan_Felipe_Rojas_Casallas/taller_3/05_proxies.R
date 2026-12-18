# 05_proxies.R - particion entrenamiento/prueba y variables proxy del costo
# Juan Felipe Rojas - 2016325
#
# Una variable es proxy si contiene el costo, lo reconstruye o lo expresa en otra
# unidad. Para cada candidata se muestra: (1) la relacion exacta con VAL_TOT,
# (2) la correlacion y (3) el WAPE de un mismo modelo LightGBM con y sin la variable.
#
# Entrada: data/artrosis.rds
# Salida:  data/artrosis_modelo.rds (con la particion) y tablas proxy_* en resultados/
#
# Nota: el WAPE de la parte (3) se mide en validacion, no en prueba.

library(dplyr)
library(lightgbm)

guardar <- function(tabla, nombre) {
  write.csv(tabla, file.path("resultados", paste0(nombre, ".csv")), row.names = FALSE)
}
wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)

d <- readRDS("data/artrosis.rds")

# ---- particion 70/10/20 con semilla fija ----
# entrenamiento: para ajustar los modelos
# validacion: para comparar variables y modelos y escoger el numero de arboles
# prueba: no se toca hasta la evaluacion final de 06_modelos.R
set.seed(2016325)
azar <- runif(nrow(d))
d$conjunto <- ifelse(azar < 0.7, "entrenamiento", ifelse(azar < 0.8, "validacion", "prueba"))
en_entr <- d$conjunto == "entrenamiento"

# procedimiento solicitado: los 30 mas comunes en entrenamiento, el resto "Otro"
top_proc <- d %>% filter(conjunto == "entrenamiento") %>% count(proc_solic, sort = TRUE) %>%
  head(30) %>% pull(proc_solic)
d$proc_solic_g <- ifelse(d$proc_solic %in% top_proc, d$proc_solic, "Otro")

# variables del modelo (sin proxies). Las de texto se pasan a factor.
variables <- c(
  # paciente
  "edad", "sexo", "raza",
  # diagnostico
  "articulacion", "tipo_artrosis", "bilateral", "n_diag_sec", "cap_diag_sec",
  "hipertension", "diabetes", "obesidad",
  # internacion
  "car_int", "espec", "complejidad", "financiacion", "proc_solic_g", "dias_perm",
  "dias_uci", "uso_uci", "tipo_uci", "salida", "mes_inter", "dia_semana", "anio_ingreso",
  # hospital
  "nat_jur", "gestion", "tipo_unidad", "camas_total", "camas_uci", "vol_hosp", "uf", "region",
  # municipio
  "fuera_municipio", "fuera_estado", "pob_mun_res", "pob_mun_hosp")
# anio_ingreso (y no el año de la cuenta): en enero de 2025 cambio la tabla SIGTAP
# y el precio que se paga depende de la fecha de ingreso (ver 04_descriptivo.R)

# las de texto se pasan a factor. Las categorias con menos de 30 casos en
# entrenamiento se agrupan en "Otro", asi ningun modelo se encuentra en validacion
# o prueba una categoria que no vio (la regresion lineal falla con eso)
agrupar_raras <- function(x) {
  x <- as.character(x)
  x[is.na(x)] <- "Sin dato"
  conteo <- table(x[en_entr])
  x[!(x %in% names(conteo)[conteo >= 30])] <- "Otro"
  # si no quedo ningun "Otro" en entrenamiento, esos pocos casos van a la categoria mas comun
  if (!("Otro" %in% x[en_entr])) x[x == "Otro"] <- names(which.max(conteo))
  factor(x)
}
agrupadas <- data.frame()
for (v in variables) {
  if (is.character(d[[v]]) || is.logical(d[[v]])) {
    antes <- n_distinct(d[[v]])
    d[[v]] <- agrupar_raras(d[[v]])
    agrupadas <- rbind(agrupadas, data.frame(variable = v, categorias_antes = antes,
                                             categorias_modelo = nlevels(d[[v]]),
                                             casos_en_otro = sum(d[[v]] == "Otro")))
  }
}
guardar(agrupadas, "categorias_agrupadas")

# si una variable quedo con un solo valor en entrenamiento no aporta nada y se quita
constantes <- variables[sapply(variables, function(v) n_distinct(d[[v]][en_entr], na.rm = TRUE) < 2)]
if (length(constantes) > 0) cat("Variables constantes que se quitan:", constantes, "\n")
variables <- setdiff(variables, constantes)

# WAPE de un LightGBM rapido (log del costo, 300 arboles): se usa para comparar
# conjuntos de variables, aqui y en la parte (3) de los proxies
wape_lgb <- function(vars, entreno, evalua) {
  categoricas <- vars[sapply(entreno[, vars], is.factor)]
  dtr <- lgb.Dataset(data.matrix(entreno[, vars]), label = log(entreno$VAL_TOT),
                     categorical_feature = categoricas)
  m <- lgb.train(params = list(objective = "regression", learning_rate = 0.1, num_leaves = 63,
                               feature_fraction = 0.8, bagging_fraction = 0.8, bagging_freq = 1,
                               num_threads = 8, seed = 2016325, verbose = -1),
                 data = dtr, nrounds = 300, verbose = -1)
  wape(evalua$VAL_TOT, exp(predict(m, data.matrix(evalua[, vars]))))
}

# ---- mes de ingreso: sirve para predecir hacia adelante? ----
# en una particion al azar el modelo ve todos los meses, pero en la practica se
# predicen internaciones de meses que todavia no han pasado. Por eso tambien entreno
# con las de entrenamiento que entraron antes de julio de 2025 y mido en las de
# validacion que entraron de julio a diciembre de 2025 (prueba sigue sin tocarse).
entr <- d %>% filter(conjunto == "entrenamiento")
vali <- d %>% filter(conjunto == "validacion")
entr_antes <- entr %>% filter(dt_inter < as.Date("2025-07-01"))
vali_despues <- vali %>% filter(dt_inter >= as.Date("2025-07-01"))
sin_mes <- setdiff(variables, "mes_inter")
prueba_mes <- data.frame(
  modelo = c("Con mes_inter", "Sin mes_inter"),
  wape_validacion = c(wape_lgb(variables, entr, vali), wape_lgb(sin_mes, entr, vali)),
  wape_jul_dic_2025 = c(wape_lgb(variables, entr_antes, vali_despues),
                        wape_lgb(sin_mes, entr_antes, vali_despues)))
print(prueba_mes)
guardar(prueba_mes, "prueba_mes_inter")
variables <- sin_mes

saveRDS(d, "data/artrosis_modelo.rds")
saveRDS(variables, "resultados/variables_modelo.rds")

# ---- (1) relaciones exactas ----
complementos <- d$VAL_SH_FED + d$VAL_SP_FED + d$VAL_SH_GES + d$VAL_SP_GES
relaciones <- data.frame(
  relacion = c("VAL_TOT = VAL_SH + VAL_SP",
               "VAL_TOT = VAL_SH + VAL_SP + complementos (VAL_SH_FED, VAL_SP_FED, VAL_SH_GES, VAL_SP_GES)",
               "VAL_UTI esta dentro de VAL_SH (VAL_UTI <= VAL_SH)",
               "VAL_UTI > 0 solo si hay dias de UCI",
               "VAL_TOT / US_TOT igual dentro de cada mes (cv del cociente menor a 0,1 %)",
               "QT_DIARIAS = DIAS_PERM",
               "PROC_SOLIC = PROC_REA",
               "Hay complemento federal solo si la financiacion es FAEC"),
  pct_cumple = c(
    100 * mean(abs(d$VAL_TOT - d$VAL_SH - d$VAL_SP) < 0.01),
    100 * mean(abs(d$VAL_TOT - d$VAL_SH - d$VAL_SP - complementos) < 0.01),
    100 * mean(d$VAL_UTI <= d$VAL_SH + 0.01),
    100 * mean(d$dias_uci[d$VAL_UTI > 0] > 0),
    100 * mean(tapply(d$VAL_TOT / d$US_TOT, paste(d$anio, d$MES_CMPT),
                      function(r) sd(r) / mean(r)) < 0.001, na.rm = TRUE),
    100 * mean(d$QT_DIARIAS == d$DIAS_PERM),
    100 * mean(d$PROC_SOLIC == d$PROC_REA),
    100 * mean(d$financiacion[d$VAL_SH_FED + d$VAL_SP_FED > 0] == "FAEC")))
guardar(relaciones, "proxy_relaciones")

# cuanto pesa el complemento federal
guardar(d %>% group_by(financiacion) %>%
          summarise(n = n(), pct = 100 * n() / nrow(d),
                    con_complemento = 100 * mean(VAL_SH_FED + VAL_SP_FED > 0),
                    costo_mediano = median(VAL_TOT), complemento_medio = mean(VAL_SH_FED + VAL_SP_FED)),
        "proxy_financiacion")

# ---- (2) correlaciones con VAL_TOT ----
candidatas <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES",
                "VAL_SP_GES", "US_TOT", "QT_DIARIAS", "DIAR_ACOM", "dias_perm", "dias_uci",
                "edad", "camas_total", "vol_hosp")
correlaciones <- bind_rows(lapply(candidatas, function(v) {
  x <- as.numeric(d[[v]])
  ok <- !is.na(x)
  varia <- isTRUE(sd(x[ok]) > 0)  # si la variable es constante no hay correlacion
  data.frame(variable = v, pct_distinto_de_cero = 100 * mean(x[ok] != 0),
             pearson = if (varia) cor(x[ok], d$VAL_TOT[ok]) else NA,
             spearman = if (varia) cor(x[ok], d$VAL_TOT[ok], method = "spearman") else NA)
})) %>% arrange(desc(abs(pearson)))
guardar(correlaciones, "proxy_correlaciones")

# ---- (3) mismo LightGBM con y sin cada variable ----
# se entrena con entrenamiento y se mide en validacion (prueba sigue sin tocarse)
d$proc_rea_g <- factor(ifelse(d$PROC_REA %in% top_proc, d$PROC_REA, "Otro"))
entr <- d %>% filter(conjunto == "entrenamiento")
vali <- d %>% filter(conjunto == "validacion")
probar <- function(vars) wape_lgb(vars, entr, vali)

pruebas <- list(
  "Modelo base (sin proxies)" = variables,
  "+ PROC_REA (procedimiento realizado)" = c(variables, "proc_rea_g"),
  "+ QT_DIARIAS (diarias cobradas)" = c(variables, "QT_DIARIAS"),
  "+ DIAR_ACOM (diarias de acompanante)" = c(variables, "DIAR_ACOM"),
  "+ VAL_UTI (valor de la UCI)" = c(variables, "VAL_UTI"),
  "+ VAL_SP (servicios profesionales)" = c(variables, "VAL_SP"),
  "+ VAL_SH (servicios hospitalarios)" = c(variables, "VAL_SH"),
  "+ complementos federales (VAL_SH_FED, VAL_SP_FED)" = c(variables, "VAL_SH_FED", "VAL_SP_FED"),
  "+ US_TOT (costo en dolares)" = c(variables, "US_TOT"),
  "+ todos los valores" = c(variables, "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_SH_FED", "VAL_SP_FED", "US_TOT"),
  "Base sin financiacion (FINANC)" = setdiff(variables, "financiacion"),
  "Base sin dias de estancia ni de UCI" = setdiff(variables, c("dias_perm", "dias_uci", "uso_uci", "tipo_uci")))

con_sin <- data.frame(conjunto = names(pruebas),
                      wape_validacion = sapply(pruebas, probar), row.names = NULL)
print(con_sin)
guardar(con_sin, "proxy_con_sin")
cat("Proxies listo\n")
