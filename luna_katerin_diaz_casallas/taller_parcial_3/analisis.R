# Funciones del análisis del Taller 3.

paquetes <- c("dplyr", "stringr", "lubridate", "ggplot2", "ranger", "xgboost", "kernelshap")
invisible(lapply(paquetes, library, character.only = TRUE))

leer_datos <- function(ruta = file.path("datos", "tripanosomiasis_sih_2024_2025.rds")) {
  if (!file.exists(ruta)) stop("Ejecute descargar_datos.R antes del informe.")
  readRDS("C:/Users/lunic/OneDrive/Documentos/Mineria de datos/dm_2016325_2026_2/luna_katerin_diaz_casallas/datos")
}

num <- function(x) suppressWarnings(as.numeric(gsub(",", ".", as.character(x))))

fecha <- function(x) {
  x <- as.character(x)
  out <- as.Date(x, format = "%Y-%m-%d")
  faltan <- is.na(out)
  out[faltan] <- as.Date(x[faltan], format = "%Y%m%d")
  out
}

preparar_datos <- function(x) {
  x <- as.data.frame(x)
  names(x) <- toupper(names(x))
  if (!"UF" %in% names(x)) {
    if ("MUNRESUF" %in% names(x)) {
      uf_bruta <- chartr(
        "ÁÉÍÓÚÂÊÔÃÕÇáéíóúâêôãõç",
        "AEIOUAEOAOCAEIOUAEOAOC",
        str_to_upper(str_trim(as.character(x$MUNRESUF)))
      )
      uf_bruta <- gsub(" ", "", uf_bruta, fixed = TRUE)
      mapa_uf <- c(
        ACRE = "AC", ALAGOAS = "AL", AMAPA = "AP", AMAZONAS = "AM",
        BAHIA = "BA", CEARA = "CE", "DISTRITOFEDERAL" = "DF",
        "ESPIRITOSANTO" = "ES", GOIAS = "GO", MARANHAO = "MA",
        "MATOGROSSO" = "MT", "MATOGROSSODOSUL" = "MS", "MINASGERAIS" = "MG",
        PARA = "PA", PARAIBA = "PB", PARANA = "PR", PERNAMBUCO = "PE",
        PIAUI = "PI", "RIODEJANEIRO" = "RJ", "RIOGRANDEDONORTE" = "RN",
        "RIOGRANDEDOSUL" = "RS", RONDONIA = "RO", RORAIMA = "RR",
        "SANTACATARINA" = "SC", "SAOPAULO" = "SP", SERGIPE = "SE",
        TOCANTINS = "TO"
      )
      x$UF <- unname(mapa_uf[uf_bruta])
      x$UF[is.na(x$UF)] <- "No informado"
    } else {
      x$UF <- "No informado"
    }
  }
  if (!"MUNIC_RES" %in% names(x)) x$MUNIC_RES <- NA_character_
  if (!"MUNIC_MOV" %in% names(x)) x$MUNIC_MOV <- NA_character_
  for (v in c("VAL_TOT", "IDADE", "DIAS_PERM", "UTI_MES_TO",
              "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT")) {
    if (v %in% names(x)) x[[v]] <- num(x[[v]])
  }
  x$fecha_ingreso <- fecha(x$DT_INTER)
  x$fecha_salida <- fecha(x$DT_SAIDA)
  x$anio <- as.integer(format(x$fecha_ingreso, "%Y"))
  x$mes <- as.integer(format(x$fecha_ingreso, "%m"))
  unidad_edad <- str_to_lower(as.character(x$COD_IDADE))
  x$edad_anios <- dplyr::case_when(
    unidad_edad %in% c("2", "dias", "día", "dias") ~ x$IDADE / 365.25,
    unidad_edad %in% c("3", "meses", "mês", "mes") ~ x$IDADE / 12,
    unidad_edad %in% c("4", "anos", "año", "anos") ~ x$IDADE,
    unidad_edad %in% c("5", "mais de 100 anos", "más de 100 años") ~ 101,
    TRUE ~ NA_real_
  )
  x$grupo_edad <- cut(x$edad_anios,
    breaks = c(-Inf, 1, 5, 18, 30, 45, 60, 75, Inf),
    labels = c("0-1", "2-5", "6-17", "18-29", "30-44", "45-59",
               "60-74", "75+"), right = TRUE
  )
  x$region <- dplyr::case_when(
    x$UF %in% c("AC", "AP", "AM", "PA", "RO", "RR", "TO") ~ "Norte",
    x$UF %in% c("AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE") ~ "Nordeste",
    x$UF %in% c("DF", "GO", "MT", "MS") ~ "Centro-Oeste",
    x$UF %in% c("ES", "MG", "RJ", "SP") ~ "Sudeste",
    x$UF %in% c("PR", "RS", "SC") ~ "Sul",
    TRUE ~ "No informado"
  )
  x$fuera_municipio <- as.integer(x$MUNIC_RES != x$MUNIC_MOV)
  x$uci <- as.integer(coalesce(num(x$UTI_MES_TO), 0) > 0 |
                        coalesce(num(x$VAL_UTI), 0) > 0 |
                        coalesce(num(x$VAL_UCI), 0) > 0)
  secundarios <- intersect(paste0("DIAGSEC", 1:9), names(x))
  x$diagnostico_secundario <- if (length(secundarios)) {
    as.integer(rowSums(!is.na(x[secundarios])) > 0)
  } else 0L
  x$capitulo_diag <- str_sub(as.character(x$DIAG_PRINC), 1, 1)
  x$dias_calculados <- as.numeric(x$fecha_salida - x$fecha_ingreso)
  x$incoherencia_dias <- as.integer(!is.na(x$DIAS_PERM) &
                                      !is.na(x$dias_calculados) &
                                      abs(x$DIAS_PERM - x$dias_calculados) > 1)
  x
}

deduplicar_internaciones <- function(x) {
  # Se conserva la AIH principal; las continuaciones no son una nueva persona,
  # pero sí pueden representar una cuenta adicional. La regla es explícita.
  if (!all(c("N_AIH", "IDENT") %in% names(x))) return(x)
  x %>%
    mutate(.principal = str_to_lower(as.character(IDENT)) %in%
             c("1", "01", "principal")) %>%
    arrange(desc(.principal), desc(VAL_TOT)) %>%
    distinct(N_AIH, .keep_all = TRUE) %>%
    select(-.principal)
}

variables_modelo <- function(x) {
  candidatos <- c(
    "anio", "mes", "UF", "region", "ESPEC", "SEXO", "grupo_edad",
    "RACA_COR", "CAR_INT", "NAT_JUR", "GESTAO", "COMPLEX", "FINANC",
    "COBRANCA", "MORTE", "idade_anios", "DIAS_PERM", "QT_DIARIAS",
    "UTI_MES_TO", "uci", "fuera_municipio", "diagnostico_secundario",
    "capitulo_diag", "incoherencia_dias"
  )
  intersect(candidatos, names(x))
}

limpiar_modelo <- function(x) {
  vars <- c("VAL_TOT", variables_modelo(x))
  d <- x[, unique(vars), drop = FALSE]
  names(d) <- make.unique(names(d))
  d$VAL_TOT <- num(d$VAL_TOT)
  d <- d[is.finite(d$VAL_TOT) & d$VAL_TOT > 0, , drop = FALSE]
  for (v in setdiff(names(d), "VAL_TOT")) {
    if (is.character(d[[v]]) || is.factor(d[[v]])) {
      d[[v]] <- as.character(d[[v]])
      d[[v]][is.na(d[[v]]) | d[[v]] == ""] <- "No informado"
      d[[v]] <- as.factor(d[[v]])
    } else {
      d[[v]][!is.finite(d[[v]])] <- NA_real_
      d[[v]][is.na(d[[v]])] <- median(d[[v]], na.rm = TRUE)
    }
  }
  conserva <- vapply(d, function(z) {
    !is.factor(z) || nlevels(droplevels(z)) > 1
  }, logical(1))
  conserva["VAL_TOT"] <- TRUE
  d <- d[, names(d)[conserva], drop = FALSE]
  d <- d[, !duplicated(names(d)), drop = FALSE]
  d
}

wape <- function(y, pred) 100 * sum(abs(y - pred), na.rm = TRUE) /
  sum(y, na.rm = TRUE)

entrenar_modelos <- function(d) {
  # Partición temporal: nunca se usa 2025 para ajustar.
  train <- d[d$anio < 2025, , drop = FALSE]
  test <- d[d$anio == 2025, , drop = FALSE]
  if (nrow(train) < 100 || nrow(test) < 100) {
    set.seed(2026)
    idx <- sample(seq_len(nrow(d)), floor(.8 * nrow(d)))
    train <- d[idx, , drop = FALSE]
    test <- d[-idx, , drop = FALSE]
  }
  factores <- setdiff(names(train)[vapply(train, is.factor, logical(1))], "VAL_TOT")
  constantes <- factores[vapply(train[factores], function(z) nlevels(droplevels(z)) < 2,
                                logical(1))]
  if (length(constantes)) {
    train <- train[, setdiff(names(train), constantes), drop = FALSE]
    test <- test[, setdiff(names(test), constantes), drop = FALSE]
  }
  factores <- setdiff(names(train)[vapply(train, is.factor, logical(1))], "VAL_TOT")
  for (v in factores) {
    niveles <- levels(droplevels(train[[v]]))
    fallback <- if ("No informado" %in% niveles) "No informado" else niveles[[1]]
    valores_test <- as.character(test[[v]])
    valores_test[!valores_test %in% niveles] <- fallback
    train[[v]] <- factor(as.character(train[[v]]), levels = niveles)
    test[[v]] <- factor(valores_test, levels = niveles)
  }
  form <- as.formula(paste("VAL_TOT ~", paste(setdiff(names(train), "VAL_TOT"), collapse = " + ")))
  set.seed(2026)
  rf <- ranger(form, data = train, num.trees = 800, mtry = max(2, floor(sqrt(ncol(train) - 1))),
               min.node.size = 3, importance = "permutation", respect.unordered.factors = "order")
  pred_rf <- pmax(0, predict(rf, test)$predictions)
  base <- suppressWarnings(lm(log1p(VAL_TOT) ~ ., data = train))
  pred_lm <- pmax(0, suppressWarnings(expm1(predict(base, newdata = test))))
  xgb_train <- model.matrix(~ . - VAL_TOT - 1, data = train)
  xgb_test <- model.matrix(~ . - VAL_TOT - 1, data = test)
  faltantes <- setdiff(colnames(xgb_train), colnames(xgb_test))
  if (length(faltantes)) {
    xgb_test <- cbind(
      xgb_test,
      matrix(0, nrow(xgb_test), length(faltantes),
             dimnames = list(NULL, faltantes))
    )
  }
  xgb_test <- xgb_test[, colnames(xgb_train), drop = FALSE]
  xgb <- xgboost::xgboost(
    x = xgb_train, y = train$VAL_TOT,
    nrounds = 800, max_depth = 3,
    subsample = 0.9, colsample_bytree = 0.9,
    learning_rate = 0.03, objective = "reg:absoluteerror",
    seed = 2026, verbosity = 0
  )
  pred_xgb <- pmax(0, predict(xgb, xgb_test))
  lista <- list(train = train, test = test, formula = form, rf = rf, lm = base,
                xgb = xgb, pred_rf = pred_rf, pred_lm = pred_lm,
                pred_xgb = pred_xgb)
  lista$metricas <- data.frame(
    modelo = c("XGBoost absoluto", "Random Forest", "Regresión log-lineal"),
    WAPE = c(wape(test$VAL_TOT, pred_xgb), wape(test$VAL_TOT, pred_rf),
             wape(test$VAL_TOT, pred_lm)),
    MAE = c(mean(abs(test$VAL_TOT - pred_xgb)),
            mean(abs(test$VAL_TOT - pred_rf)),
            mean(abs(test$VAL_TOT - pred_lm)))
  )
  lista
}

crear_graficos_shap <- function(modelos, carpeta = "figuras") {
  dir.create(carpeta, showWarnings = FALSE)
  x <- modelos$train[, setdiff(names(modelos$train), "VAL_TOT"), drop = FALSE]
  n <- min(250, nrow(x))
  set.seed(2026)
  x <- x[sample(seq_len(nrow(x)), n), , drop = FALSE]
  pred_fun <- function(object, newdata) predict(object, data = newdata)$predictions
  resultado <- kernelshap::kernelshap(
    modelos$rf, X = x, bg_X = x[sample(seq_len(nrow(x)), min(30, nrow(x))), ],
    pred_fun = pred_fun, m = 30, seed = 2026, verbose = FALSE
  )
  s <- resultado$S
  importancia <- sort(colMeans(abs(s), na.rm = TRUE), decreasing = TRUE)
  png(file.path(carpeta, "shap_importancia.png"), 900, 600)
  par(mar = c(5, 11, 4, 2))
  barplot(head(importancia, 15), horiz = TRUE, las = 1, col = "#2a78d6",
          main = "Importancia global SHAP", xlab = "media(|SHAP|)")
  dev.off()
  top <- names(head(importancia, 15))
  png(file.path(carpeta, "shap_beeswarm.png"), 900, 700)
  imp_top <- head(importancia, 15)
  par(mar = c(5, 11, 4, 2))
  plot(imp_top, seq_along(imp_top), type = "n", yaxt = "n",
       xlab = "Importancia media absoluta", ylab = "", main = "Resumen SHAP")
  axis(2, at = seq_along(imp_top), labels = top, las = 1)
  points(imp_top, seq_along(imp_top), pch = 19, col = "#eb6834")
  dev.off()
  for (v in head(top, 2)) {
    png(file.path(carpeta, paste0("shap_dependencia_", v, ".png")), 900, 600)
    plot(x[[v]], s[, v], pch = 16, col = rgb(.16, .47, .84, .25),
         xlab = v, ylab = "SHAP", main = paste("Dependencia SHAP:", v))
    abline(h = 0, lty = 2)
    dev.off()
  }
  list(shap = s, importancia = importancia, muestra = x)
}

