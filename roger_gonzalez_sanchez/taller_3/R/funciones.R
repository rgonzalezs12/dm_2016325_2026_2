# =============================================================================
# funciones.R
# Funciones auxiliares: conversión de tipos, decodificación de códigos del
# DATASUS, métricas de error, preparación de datos para los modelos y formato.
# Se carga desde 00_configuracion.R.
# =============================================================================

# ---- Conversión de tipos -------------------------------------------------------

# Convierte una columna a texto sin notación científica. Protege códigos largos
# (N_AIH, CNES, PROC_REA) si el lector los entrega como números.
a_texto <- function(x) {
  if (is.numeric(x)) {
    out <- trimws(formatC(as.double(x), format = "fg", digits = 15))
    out[is.na(x)] <- NA_character_
    return(out)
  }
  as.character(x)
}

# Los archivos del DATASUS vienen en latin1 y el texto libre puede traer bytes
# que no son UTF-8 válido. Se reinterpretan como latin1 y, si aún falla, se
# descartan los bytes inválidos.
limpiar_utf8 <- function(x) {
  x <- as.character(x)
  malo <- !is.na(x) & !validUTF8(x)
  if (any(malo)) {
    x[malo] <- iconv(x[malo], from = "latin1", to = "UTF-8", sub = "")
    resto <- !is.na(x) & !validUTF8(x)
    if (any(resto)) x[resto] <- iconv(x[resto], from = "UTF-8", to = "UTF-8", sub = "")
  }
  x
}

texto_vacio_a_na <- function(x) {
  x <- trimws(as.character(x))
  x[x == ""] <- NA_character_
  x
}

como_num <- function(x) suppressWarnings(as.numeric(texto_vacio_a_na(x)))

como_entero <- function(x) suppressWarnings(as.integer(round(como_num(x))))

# Fechas AAAAMMDD (también acepta AAAA-MM-DD).
como_fecha <- function(x) {
  x <- gsub("[^0-9]", "", as.character(x))
  x[is.na(x) | nchar(x) != 8] <- NA_character_
  as.Date(x, format = "%Y%m%d")
}

# Rellena con ceros a la izquierda (CNES = 7 dígitos, municipio = 6,
# procedimiento SIGTAP = 10).
norm_codigo <- function(x, ancho) {
  x <- texto_vacio_a_na(x)
  x <- sub("\\.0+$", "", x)
  stringr::str_pad(x, ancho, side = "left", pad = "0")
}

# Devuelve la columna si existe; si no, un vector NA del largo adecuado.
columna <- function(df, v) {
  if (v %in% names(df)) df[[v]] else rep(NA_character_, nrow(df))
}

# ---- Unidades federativas y regiones -------------------------------------------
# Los dos primeros dígitos del código IBGE del municipio identifican la UF.
TABLA_UF <- tibble::tribble(
  ~cod_uf, ~uf,  ~region,
  "11",    "RO", "Norte",
  "12",    "AC", "Norte",
  "13",    "AM", "Norte",
  "14",    "RR", "Norte",
  "15",    "PA", "Norte",
  "16",    "AP", "Norte",
  "17",    "TO", "Norte",
  "21",    "MA", "Nordeste",
  "22",    "PI", "Nordeste",
  "23",    "CE", "Nordeste",
  "24",    "RN", "Nordeste",
  "25",    "PB", "Nordeste",
  "26",    "PE", "Nordeste",
  "27",    "AL", "Nordeste",
  "28",    "SE", "Nordeste",
  "29",    "BA", "Nordeste",
  "31",    "MG", "Sudeste",
  "32",    "ES", "Sudeste",
  "33",    "RJ", "Sudeste",
  "35",    "SP", "Sudeste",
  "41",    "PR", "Sur",
  "42",    "SC", "Sur",
  "43",    "RS", "Sur",
  "50",    "MS", "Centro-Oeste",
  "51",    "MT", "Centro-Oeste",
  "52",    "GO", "Centro-Oeste",
  "53",    "DF", "Centro-Oeste"
)

uf_desde_municipio <- function(cod_mun) {
  TABLA_UF$uf[match(substr(cod_mun, 1, 2), TABLA_UF$cod_uf)]
}

region_desde_uf <- function(uf) TABLA_UF$region[match(uf, TABLA_UF$uf)]

DIAS_SEMANA <- c("Lunes", "Martes", "Miércoles", "Jueves", "Viernes",
                 "Sábado", "Domingo")

# ---- Decodificación (documentación SIH/DATASUS) --------------------------------
# Se compara como entero para que "01" y "1" den lo mismo.

decodificar_sexo <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Masculino",
            x %in% c(2L, 3L) ~ "Femenino",
            TRUE ~ "Ignorado")
}

decodificar_raza <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Blanca",
            x == 2L ~ "Negra",
            x == 3L ~ "Parda",
            x == 4L ~ "Amarilla",
            x == 5L ~ "Indígena",
            TRUE ~ "Sin información")
}

decodificar_car_int <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Electiva",
            x == 2L ~ "Urgencia",
            x == 3L ~ "Accidente en el lugar de trabajo",
            x == 4L ~ "Accidente en el trayecto al trabajo",
            x == 5L ~ "Otros accidentes de tránsito",
            x == 6L ~ "Otras lesiones o envenenamientos",
            TRUE ~ "Sin información")
}

decodificar_espec <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Quirúrgica",
            x == 2L ~ "Obstétrica",
            x == 3L ~ "Clínica",
            x == 4L ~ "Crónicos",
            x == 5L ~ "Psiquiatría",
            x == 6L ~ "Tisiología",
            x == 7L ~ "Pediátrica",
            x == 8L ~ "Rehabilitación",
            x == 9L ~ "Hospital día: quirúrgica",
            x == 10L ~ "Hospital día: sida",
            x == 11L ~ "Hospital día: fibrosis quística",
            x == 12L ~ "Hospital día: postrasplante",
            x == 13L ~ "Hospital día: geriatría",
            x == 14L ~ "Hospital día: salud mental",
            is.na(x) ~ "Sin información",
            TRUE ~ paste0("Otra (código ", x, ")"))
}

# Motivo de salida o permanencia: se agrupa por la decena del código
# (1x alta, 2x permanencia, 3x transferencia, 4x óbito, 5x cierre administrativo).
decodificar_cobranca <- function(x) {
  d <- como_entero(x) %/% 10L
  case_when(d == 1L ~ "Alta",
            d == 2L ~ "Permanencia",
            d == 3L ~ "Transferencia",
            d == 4L ~ "Óbito",
            d == 5L ~ "Cierre administrativo",
            is.na(d) ~ "Sin información",
            TRUE ~ "Otros")
}

decodificar_complex <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Atención básica",
            x == 2L ~ "Media complejidad",
            x == 3L ~ "Alta complejidad",
            TRUE ~ "Sin información")
}

decodificar_financ <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Atención básica (PAB)",
            x == 2L ~ "Asistencia farmacéutica",
            x == 4L ~ "FAEC",
            x == 5L ~ "Incentivo MAC",
            x == 6L ~ "Media y alta complejidad (MAC)",
            x == 7L ~ "Vigilancia en salud",
            TRUE ~ "Sin información")
}

# Naturaleza jurídica (tabla CONCLA): el primer dígito da el grupo.
decodificar_nat_jur <- function(x) {
  d <- substr(texto_vacio_a_na(x), 1, 1)
  case_when(d == "1" ~ "Administración pública",
            d == "2" ~ "Entidad empresarial",
            d == "3" ~ "Entidad sin fines de lucro",
            d == "4" ~ "Persona física",
            d == "5" ~ "Organización internacional",
            TRUE ~ "Sin información")
}

decodificar_ident <- function(x) {
  x <- como_entero(x)
  case_when(x == 1L ~ "Principal",
            x == 3L ~ "Continuación",
            x == 5L ~ "Larga permanencia",
            TRUE ~ "Otro o sin información")
}

# Tipo de unidad del CNES (TP_UNID).
decodificar_tipo_unidad <- function(x) {
  x <- norm_codigo(x, 2)
  case_when(x == "05" ~ "Hospital general",
            x == "07" ~ "Hospital especializado",
            x == "15" ~ "Unidad mixta",
            x == "62" ~ "Hospital día",
            is.na(x) ~ "Sin información en CNES",
            TRUE ~ paste0("Otro tipo (", x, ")"))
}

# Códigos sin tabla confiable: se conservan como categoría con su código.
codigo_como_categoria <- function(x, vacio = "Sin información") {
  x <- texto_vacio_a_na(x)
  ifelse(is.na(x), vacio, x)
}

# Capítulo CIE-10 a partir del código (letra + dos dígitos).
capitulo_cid <- function(cod) {
  cod  <- toupper(substr(trimws(cod), 1, 3))
  letra <- substr(cod, 1, 1)
  num  <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  case_when(
    is.na(num) ~ NA_character_,
    letra %in% c("A", "B") ~ "I Infecciosas",
    letra == "C" | (letra == "D" & num <= 48) ~ "II Neoplasias",
    letra == "D" ~ "III Sangre e inmunidad",
    letra == "E" ~ "IV Endocrinas y metabólicas",
    letra == "F" ~ "V Mentales",
    letra == "G" ~ "VI Sistema nervioso",
    letra == "H" & num <= 59 ~ "VII Ojo",
    letra == "H" ~ "VIII Oído",
    letra == "I" ~ "IX Circulatorio",
    letra == "J" ~ "X Respiratorio",
    letra == "K" ~ "XI Digestivo",
    letra == "L" ~ "XII Piel",
    letra == "M" ~ "XIII Osteomuscular",
    letra == "N" ~ "XIV Genitourinario",
    letra == "O" ~ "XV Embarazo y parto",
    letra == "P" ~ "XVI Perinatal",
    letra == "Q" ~ "XVII Malformaciones congénitas",
    letra == "R" ~ "XVIII Síntomas y hallazgos anormales",
    letra %in% c("S", "T") ~ "XIX Traumatismos",
    letra %in% c("V", "W", "X", "Y") ~ "XX Causas externas",
    letra == "Z" ~ "XXI Factores que influyen en la salud",
    letra == "U" ~ "XXII Códigos especiales",
    TRUE ~ NA_character_
  )
}

es_cid_valido <- function(x) {
  !is.na(x) & grepl("^[A-Z][0-9]{2}", toupper(trimws(x)))
}

# ---- Estadísticos ----------------------------------------------------------------
asimetria <- function(x) {
  x <- x[!is.na(x)]
  mean((x - mean(x))^3) / sd(x)^3
}

curtosis_exceso <- function(x) {
  x <- x[!is.na(x)]
  mean((x - mean(x))^4) / sd(x)^4 - 3
}

# ---- Métricas de error -----------------------------------------------------------
wape  <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae   <- function(y, yhat) mean(abs(y - yhat))
rmse  <- function(y, yhat) sqrt(mean((y - yhat)^2))
r2    <- function(y, yhat) 1 - sum((y - yhat)^2) / sum((y - mean(y))^2)
mdape <- function(y, yhat) 100 * median(abs(y - yhat) / y)

metricas <- function(y, yhat, modelo) {
  tibble(modelo = modelo,
         WAPE = wape(y, yhat),
         MAE = mae(y, yhat),
         RMSE = rmse(y, yhat),
         R2 = r2(y, yhat),
         MdAPE = mdape(y, yhat))
}

# Intervalo bootstrap (percentil) del WAPE sobre el conjunto de prueba.
ic_bootstrap_wape <- function(y, yhat, B = 1000, semilla = SEMILLA) {
  set.seed(semilla)
  n <- length(y)
  w <- replicate(B, {
    i <- sample.int(n, n, replace = TRUE)
    wape(y[i], yhat[i])
  })
  unname(quantile(w, c(0.025, 0.975)))
}

# ---- Partición ----------------------------------------------------------------------
# La base de modelamiento está ordenada por N_AIH, así que la misma semilla da
# siempre la misma partición en 05_proxies.R, 07_modelos.R y 08_shap.R.
particion_test <- function(n, prop = 0.2, semilla = SEMILLA) {
  set.seed(semilla)
  sort(sample.int(n, size = round(prop * n)))
}

# Conserva las variables que existen y tienen más de un valor distinto.
features_utiles <- function(df, feats) {
  feats <- intersect(feats, names(df))
  feats[vapply(feats, function(v) dplyr::n_distinct(df[[v]], na.rm = TRUE) > 1,
               logical(1))]
}

# ---- Preparación para modelos ---------------------------------------------------

# Para lm y ranger: factores con niveles raros agrupados en "Otros", faltantes
# como "Desconocido" y numéricas faltantes imputadas con la mediana de
# entrenamiento. 'ref' guarda lo aprendido en entrenamiento para aplicarlo igual
# en prueba.
preparar_tabular <- function(df, features, categoricas, ref = NULL,
                             max_niveles = 30, min_n = 30) {
  X <- as.data.frame(df[, features, drop = FALSE])
  cats <- intersect(features, categoricas)
  nums <- setdiff(features, cats)

  if (is.null(ref)) {
    ref <- list(niveles = list(), medianas = list())
    for (v in cats) {
      x <- as.character(X[[v]])
      x[is.na(x) | x == ""] <- "Desconocido"
      frec <- sort(table(x), decreasing = TRUE)
      top <- head(names(frec)[frec >= min_n], max_niveles)
      if (length(top) == 0) top <- names(frec)[1]
      resto <- setdiff(names(frec), top)
      ref$niveles[[v]] <- if (length(resto) > 0) c(top, "Otros") else top
    }
    for (v in nums) {
      m <- suppressWarnings(median(as.numeric(X[[v]]), na.rm = TRUE))
      ref$medianas[[v]] <- if (is.finite(m)) m else 0
    }
  }

  for (v in cats) {
    x <- as.character(X[[v]])
    x[is.na(x) | x == ""] <- "Desconocido"
    niv <- ref$niveles[[v]]
    fuera <- !(x %in% niv)
    # Niveles no vistos: van a "Otros" o, si no existe, al nivel más frecuente.
    x[fuera] <- if ("Otros" %in% niv) "Otros" else niv[1]
    X[[v]] <- factor(x, levels = niv)
  }
  for (v in nums) {
    x <- as.numeric(X[[v]])
    x[is.na(x)] <- ref$medianas[[v]]
    X[[v]] <- x
  }
  list(X = X, ref = ref)
}

# Para LightGBM: matriz numérica; las categóricas pasan a enteros 0, 1, 2...
# según los niveles vistos en entrenamiento (los no vistos quedan NA).
preparar_lgb <- function(df, features, categoricas, niveles = NULL) {
  X <- as.data.frame(df[, features, drop = FALSE])
  cats <- intersect(features, categoricas)
  if (is.null(niveles)) {
    niveles <- lapply(cats, function(v) sort(unique(as.character(X[[v]][!is.na(X[[v]])]))))
    names(niveles) <- cats
  }
  for (v in cats) X[[v]] <- match(as.character(X[[v]]), niveles[[v]]) - 1L
  for (v in setdiff(features, cats)) X[[v]] <- as.numeric(X[[v]])
  M <- as.matrix(X)
  storage.mode(M) <- "double"
  list(X = M, niveles = niveles, categoricas = cats)
}

# Hiperparámetros base de LightGBM. Objetivo L1: minimiza el error absoluto, que
# es exactamente el numerador del WAPE.
PARAMS_LGB_BASE <- list(
  objective = "regression_l1",
  metric = "l1",
  learning_rate = 0.05,
  num_leaves = 63L,
  min_data_in_leaf = 50L,
  feature_fraction = 0.8,
  bagging_fraction = 0.8,
  bagging_freq = 1L,
  lambda_l2 = 1,
  cat_smooth = 10,
  cat_l2 = 10,
  max_cat_to_onehot = 8L,
  verbose = -1L
)

ajustar_lgb <- function(Xtr, ytr, cats, params, nrounds = 5000L,
                        Xva = NULL, yva = NULL, parada_temprana = 200L) {
  params$num_threads <- N_HILOS
  params$seed <- SEMILLA
  if (length(cats) == 0) cats <- NULL
  dtr <- lightgbm::lgb.Dataset(data = Xtr, label = ytr,
                               categorical_feature = cats,
                               free_raw_data = FALSE)
  if (!is.null(Xva)) {
    dva <- lightgbm::lgb.Dataset.create.valid(dtr, data = Xva, label = yva)
    lightgbm::lgb.train(params = params, data = dtr, nrounds = nrounds,
                        valids = list(validacion = dva),
                        early_stopping_rounds = parada_temprana,
                        verbose = -1L)
  } else {
    lightgbm::lgb.train(params = params, data = dtr, nrounds = nrounds,
                        verbose = -1L)
  }
}

predecir_lgb <- function(modelo, X) pmax(predict(modelo, X), 0)

# ---- Modelos (entrenar en 'train', predecir en 'test') --------------------------

# 1) Línea base: mediana del costo según el procedimiento realizado.
modelo_mediana_proc <- function(train, test) {
  tab <- train |>
    group_by(proc_rea) |>
    summarise(pred = median(VAL_TOT), .groups = "drop")
  pred <- tab$pred[match(test$proc_rea, tab$proc_rea)]
  pred[is.na(pred)] <- median(train$VAL_TOT)
  list(modelo = tab, pred = pred)
}

# 2) Regresión lineal sobre log(VAL_TOT).
VARS_LOG1P_LM <- c("estancia_dias", "dias_uci", "dias_ui", "volumen_hosp",
                   "camas_total", "camas_complementarias", "n_diag_sec")

modelo_lm <- function(train, test, features, categoricas) {
  ptr <- preparar_tabular(train, features, categoricas, max_niveles = 30, min_n = 30)
  pte <- preparar_tabular(test, features, categoricas, ref = ptr$ref)
  Xtr <- ptr$X
  Xte <- pte$X
  for (v in intersect(VARS_LOG1P_LM, names(Xtr))) {
    Xtr[[v]] <- log1p(pmax(Xtr[[v]], 0))
    Xte[[v]] <- log1p(pmax(Xte[[v]], 0))
  }
  utiles <- names(Xtr)[vapply(Xtr, function(col) {
    if (is.factor(col)) nlevels(droplevels(col)) > 1 else isTRUE(stats::var(col) > 0)
  }, logical(1))]
  datos_tr <- data.frame(y = log(train$VAL_TOT), Xtr[, utiles, drop = FALSE])
  fit <- stats::lm(y ~ ., data = datos_tr)
  # Advertencia posible si hay columnas colineales: R usa coeficiente 0 para ellas.
  pred <- suppressWarnings(stats::predict(fit, newdata = Xte[, utiles, drop = FALSE]))
  list(modelo = fit, pred = exp(pred))
}

# 3) Random Forest sobre log(VAL_TOT).
modelo_rf <- function(train, test, features, categoricas, num_arboles = 300) {
  ptr <- preparar_tabular(train, features, categoricas, max_niveles = 1000, min_n = 5)
  pte <- preparar_tabular(test, features, categoricas, ref = ptr$ref)
  fit <- ranger::ranger(x = ptr$X, y = log(train$VAL_TOT),
                        num.trees = num_arboles, min.node.size = 5,
                        respect.unordered.factors = "order",
                        num.threads = N_HILOS, seed = SEMILLA)
  pred <- exp(predict(fit, data = pte$X, num.threads = N_HILOS)$predictions)
  list(modelo = fit, pred = pred)
}

# 4) LightGBM con número de árboles fijo.
modelo_lgb <- function(train, test, features, categoricas, params, nrounds) {
  ptr <- preparar_lgb(train, features, categoricas)
  pte <- preparar_lgb(test, features, categoricas, niveles = ptr$niveles)
  fit <- ajustar_lgb(ptr$X, train$VAL_TOT, ptr$categoricas, params, nrounds = nrounds)
  list(modelo = fit, pred = predecir_lgb(fit, pte$X), niveles = ptr$niveles)
}

# ---- Formato y salida ----------------------------------------------------------------
fmt_num <- function(x, d = 0) {
  formatC(x, format = "f", digits = d, big.mark = ".", decimal.mark = ",")
}
fmt_pct <- function(x, d = 1) paste0(fmt_num(x, d), " %")
fmt_rs  <- function(x, d = 0) paste0("R$ ", fmt_num(x, d))

eje_rs  <- scales::label_number(big.mark = ".", decimal.mark = ",", prefix = "R$ ")
eje_num <- scales::label_number(big.mark = ".", decimal.mark = ",")

tema_taller <- function() {
  theme_minimal(base_size = 11) +
    theme(plot.title = element_text(face = "bold"),
          plot.title.position = "plot",
          panel.grid.minor = element_blank(),
          legend.position = "bottom")
}

guardar_fig <- function(p, nombre, ancho = 8, alto = 5) {
  ggsave(file.path(DIR_FIG, paste0(nombre, ".png")), p,
         width = ancho, height = alto, dpi = 150, bg = "white")
  invisible(p)
}

guardar_tab <- function(df, nombre) {
  readr::write_csv(df, file.path(DIR_TAB, paste0(nombre, ".csv")))
  invisible(df)
}

guardar_resumen <- function(x, nombre) {
  saveRDS(x, file.path(DIR_RES, paste0(nombre, ".rds")))
  invisible(x)
}
