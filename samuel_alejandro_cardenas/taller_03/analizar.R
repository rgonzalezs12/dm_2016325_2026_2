library(data.table)
library(xgboost)

dir.create("salidas", showWarnings = FALSE)
guardar <- function(x, nombre) fwrite(x, file.path("salidas", paste0(nombre, ".csv")))
grafico <- function(nombre, dibujar) {
  png(file.path("salidas", paste0(nombre, ".png")), 1100, 720, res = 125)
  on.exit(dev.off())
  dibujar()
}
regiones <- list(Norte = c("AC","AP","AM","PA","RO","RR","TO"),
  Nordeste = c("AL","BA","CE","MA","PB","PE","PI","RN","SE"),
  "Centro-Oeste" = c("DF","GO","MT","MS"), Sudeste = c("ES","MG","RJ","SP"),
  Sur = c("PR","RS","SC"))
region_uf <- setNames(rep(names(regiones), lengths(regiones)), unlist(regiones))
numero <- function(x) suppressWarnings(as.numeric(x))
codigo <- function(x) sub("^0+(?=[0-9])", "", trimws(x), perl = TRUE)
fecha <- function(x) as.Date(x, "%Y%m%d")
sumar <- function(x) sum(x, na.rm = TRUE)

cargar <- function() {
  calendario <- CJ(UF = sort(names(region_uf)), anio = 2024:2025, mes = 1:12)
  calendario[, competencia := sprintf("%d-%02d", anio, mes)]
  rutas <- with(calendario, file.path("datos", "N18", sprintf("%s_%d_%02d.csv.gz", UF, anio, mes)))
  calendario[, disponible := file.exists(rutas) & file.exists(paste0(rutas, ".n"))]
  if (!all(calendario$disponible)) {
    guardar(calendario, "cobertura")
    stop("Cobertura incompleta. Consulte salidas/cobertura.csv.")
  }
  partes <- vector("list", length(rutas))
  original <- legibles <- descartadas <- integer(length(rutas))
  for (i in seq_along(rutas)) {
    con <- gzfile(rutas[i], encoding = "UTF-8")
    lineas <- tryCatch(readLines(con, warn = FALSE), finally = close(con))
    # Los CSV de la descarga tienen un registro por línea. Antes de contar
    # separadores se sustituyen los campos entrecomillados completos.
    sin_comillas <- gsub('(^|,)"(?:[^"]|"")*"(?=,|$)', "\\1x", lineas, perl = TRUE)
    anchos <- 1L + nchar(sin_comillas) - nchar(gsub(",", "", sin_comillas, fixed = TRUE))
    buenas <- anchos == anchos[1] & !grepl(intToUtf8(34L), sin_comillas, fixed = TRUE)
    parte <- fread(text = paste0(paste(lineas[buenas], collapse = "\n"), "\n"),
                   colClasses = "character", na.strings = "", strip.white = TRUE)
    for (col in names(parte)) {
      vacias <- which(trimws(parte[[col]]) == "")
      if (length(vacias)) set(parte, vacias, col, NA_character_)
    }
    original[i] <- as.integer(readLines(paste0(rutas[i], ".n"), warn = FALSE)[1])
    legibles[i] <- nrow(parte)
    descartadas[i] <- sum(!buenas)
    stopifnot(original[i] > 0L, legibles[i] + descartadas[i] <= original[i],
      all(parte$UF_ARCHIVO == calendario$UF[i]),
      all(parte$COMPETENCIA == calendario$competencia[i]),
      all(startsWith(toupper(trimws(parte$DIAG_PRINC)), "N18")))
    partes[[i]] <- parte
  }
  calendario[, `:=`(RD = original, cohorte = legibles, filas_malformadas = descartadas)]
  guardar(calendario, "cobertura")
  rbindlist(partes, use.names = TRUE, fill = TRUE)
}

etiquetar <- function(x, mapa, ausentes = c("0", "99")) {
  x <- codigo(x)
  y <- unname(mapa[x])
  i <- is.na(y) & !is.na(x) & !x %in% ausentes
  y[i] <- paste("Código", x[i])
  y
}

limpiar <- function(d) {
  dic <- fread("diccionario_sih_rd.csv")
  calidad <- data.table(variable = names(d), faltantes = vapply(d, function(x) sum(is.na(x)), integer(1)),
    distintos = vapply(d, uniqueN, integer(1), na.rm = TRUE))
  ids <- strsplit("N_AIH CGC_HOSP CNES CEP CPF_AUT GESTOR_CPF CNPJ_MANT INSC_PN SEQUENCIA REMESSA NUM_PROC NASC", " ")[[1]]
  calidad[, `:=`(porcentaje_faltante = 100 * faltantes / nrow(d), vacia = distintos == 0,
    constante_observada = distintos == 1, identificador_o_dato_sensible = variable %in% ids)]
  guardar(merge(calidad, dic, by = "variable", all.x = TRUE, sort = FALSE), "calidad_columnas")
  qa <- c(filas_filtradas = nrow(d), duplicados_exactos = sum(duplicated(d)))
  d <- unique(d)
  d[, IDENT := codigo(IDENT)]
  guardar(d[, .(n = .N), by = IDENT], "tipo_aih")
  d <- d[IDENT == "1"]
  d[, AIH := codigo(N_AIH)]
  d[AIH == "0", AIH := NA_character_]
  qa["aih_sin_id"] <- sum(is.na(d$AIH))
  d <- d[!is.na(AIH)]
  repetida <- function(x) duplicated(x) | duplicated(x, fromLast = TRUE)
  qa["filas_con_aih_repetida"] <- sum(repetida(d$AIH))
  d[, ultima := max(COMPETENCIA), by = AIH]
  d <- d[COMPETENCIA == ultima]
  empate <- repetida(d$AIH)
  qa["filas_en_empates_ultima_competencia"] <- sum(empate)
  d <- d[!empate]
  d[, VAL_TOT := numero(VAL_TOT)]
  d[!is.finite(VAL_TOT), VAL_TOT := NA_real_]
  qa <- c(qa, costo_ausente = sum(is.na(d$VAL_TOT)), costo_negativo = sumar(d$VAL_TOT < 0),
          costo_cero_conservado = sumar(d$VAL_TOT == 0))
  d <- d[VAL_TOT >= 0]
  stopifnot(nrow(d) >= 10000)
  ingreso <- fecha(d$DT_INTER)
  duracion <- as.numeric(fecha(d$DT_SAIDA) - ingreso)
  dias <- numero(d$DIAS_PERM)
  qa <- c(qa, fechas_ausentes_o_invalidas = sum(is.na(duracion)),
    salida_anterior = sumar(duracion < 0),
    diferencia_estancia = sumar(duracion >= 0 & dias >= 0 & duracion != dias))
  edad <- numero(d$IDADE)
  unidad <- codigo(d$COD_IDADE)
  factores <- c("1" = 1/(24*365.25), "2" = 1/365.25, "3" = 1/12, "4" = 1)
  edad <- ifelse(unidad == "5", 100 + edad, edad * unname(factores[unidad]))
  edad[which(edad < 0 | edad > 125)] <- NA_real_
  municipio <- function(x) ifelse(grepl("^[1-5][0-9]{5}$", trimws(x)), trimws(x), NA_character_)
  res <- municipio(d$MUNIC_RES)
  mov <- municipio(d$MUNIC_MOV)
  uci <- numero(d$UTI_MES_TO)
  uci[which(uci < 0)] <- NA_real_
  secundarios <- intersect(c("DIAG_SECUN", paste0("DIAGSEC", 1:9)), names(d))
  inicial <- rep(NA_character_, nrow(d))
  for (col in secundarios) {
    x <- toupper(trimws(d[[col]]))
    i <- which(is.na(inicial) & grepl("^[A-Z][0-9]{2}", x))
    inicial[i] <- substr(x[i], 1, 1)
  }
  d[, `:=`(region = unname(region_uf[UF_ARCHIVO]), anio = substr(COMPETENCIA, 1, 4),
    estancia = ifelse(dias >= 0 & (is.na(duracion) | duracion >= 0), dias, NA_real_),
    mes_ingreso = format(ingreso, "%m"), dia_semana = format(ingreso, "%u"),
    edad_anios = edad, grupo_edad = cut(edad, c(0,5,18,40,60,80,126), right = FALSE,
      labels = c("0–4","5–17","18–39","40–59","60–79","80+")),
    sexo = etiquetar(SEXO, c("1"="Masculino","3"="Femenino"), c("0","9","99")),
    raza = etiquetar(RACA_COR, c("1"="Blanca","2"="Negra","3"="Parda","4"="Amarilla","5"="Indígena")),
    caracter = etiquetar(CAR_INT, setNames(c("Electiva","Urgencia","Accidente laboral",
      "Accidente de trayecto","Accidente vial","Otras lesiones o intoxicaciones"), 1:6)),
    especialidad = etiquetar(ESPEC, setNames(c("Cirugía","Obstetricia","Clínica","Crónicos",
      "Psiquiatría","Neumología","Pediatría","Rehabilitación","Hospital de día"), 1:9)),
    fuera_municipio = as.integer(res != mov), municipio_hospital = mov,
    hospital = ifelse(grepl("^0+$", trimws(CNES)), NA_character_, trimws(CNES)),
    dias_uci = uci, uso_uci = as.integer(uci > 0),
    desenlace = unname(c("0"="Sin óbito","1"="Óbito")[codigo(MORTE)]),
    tiene_secundario = as.integer(!is.na(inicial)), inicial_secundario = inicial,
    diagnostico = gsub(".", "", toupper(trimws(DIAG_PRINC)), fixed = TRUE))]
  d[, estancia_grupo := cut(estancia, c(-1,0,3,7,14,30,Inf),
    labels = c("0","1–3","4–7","8–14","15–30","31+"))]
  guardar(data.table(indicador = names(qa), conteo = as.integer(qa)), "limpieza")
  d
}

describir <- function(d) {
  for (col in c("anio","COMPETENCIA","UF_ARCHIVO","region","sexo","grupo_edad","raza","caracter","especialidad")) {
    t <- d[, .(n = .N), by = col]
    guardar(t[order(-n)], paste0("frecuencia_", col))
  }
  for (col in c("UF_ARCHIVO","hospital","uso_uci","estancia_grupo","desenlace")) {
    t <- d[, .(n = .N, media = mean(VAL_TOT), mediana = median(VAL_TOT), total = sum(VAL_TOT)), by = col]
    guardar(t, paste0("costo_", col))
  }
  y <- d$VAL_TOT
  z <- (y - mean(y)) / sd(y)
  q <- quantile(y, c(.01,.25,.5,.75,.95,.99,.999))
  n <- length(y)
  resumen <- c(count = n, mean = mean(y), std = sd(y), min = min(y), q,
    max = max(y), asimetria = sum(z^3) * n / ((n-1)*(n-2)), n_sobre_p99 = sum(y > q[6]))
  guardar(data.table(estadistico = names(resumen), VAL_TOT = as.numeric(resumen)), "costos")
  variables <- c("edad_anios","estancia","uso_uci","sexo","raza","especialidad","caracter",
                 "hospital","fuera_municipio","desenlace","mes_ingreso")
  falt <- vapply(d[, ..variables], function(x) sum(is.na(x)), integer(1))
  guardar(data.table(variable = variables, faltantes = falt, porcentaje = 100 * falt/n), "faltantes_derivados")
  grafico("costos", function() hist(log1p(y), breaks = 65, col = "#146f79", border = "white",
    main = "Distribución del pago hospitalario", xlab = "log(1 + VAL_TOT en R$)", ylab = "Internaciones"))
}

puntuar <- function(y, p) {
  stopifnot(sum(y) > 0)
  c(WAPE = 100 * sum(abs(y-p))/sum(y), MAE = mean(abs(y-p)),
    RMSE = sqrt(mean((y-p)^2)), R2 = 1 - sum((y-p)^2)/sum((y-mean(y))^2))
}
auditar <- function(d, valid) {
  campos <- unique(c(setdiff(grep("^VAL_", names(d), value = TRUE), "VAL_TOT"),
    intersect(c("US_TOT","TOT_PT_SP","QT_DIARIAS","DIAR_ACOM"), names(d)), "VAL_SH + VAL_SP"))
  obtener <- function(b, nom) if (nom == "VAL_SH + VAL_SP") numero(b$VAL_SH) + numero(b$VAL_SP) else numero(b[[nom]])
  filas <- lapply(campos, function(nom) {
    x <- obtener(d, nom)
    ok <- is.finite(x)
    distintos <- uniqueN(x[ok])
    correlacion <- if (distintos > 1L && sd(d$VAL_TOT[ok]) > 0) cor(x[ok], d$VAL_TOT[ok]) else NA_real_
    data.table(campo = nom, n = sum(ok), distintos, correlacion,
      igualdad_pct = 100 * mean(abs(x[ok] - d$VAL_TOT[ok]) <= .01), decision = "Excluir")
  })
  guardar(rbindlist(filas), "proxies")
  x <- obtener(valid, "VAL_SH + VAL_SP")
  ok <- is.finite(x)
  if (sum(ok) > 1 && sum(valid$VAL_TOT[ok]) > 0) {
    guardar(as.data.table(c(list(regla = "VAL_SH + VAL_SP", n = sum(ok)),
      as.list(puntuar(valid$VAL_TOT[ok], x[ok])))), "reconstruccion_proxy")
  }
}

NUM <- c("edad_anios","fuera_municipio","estancia","dias_uci","tiene_secundario")
CAT <- c("UF_ARCHIVO","hospital","municipio_hospital","sexo","caracter","especialidad",
         "mes_ingreso","dia_semana","diagnostico","inicial_secundario","PROC_SOLIC")
preparar <- function(train, eval, campos) {
  a <- b <- vector("list", length(campos))
  names(a) <- names(b) <- campos
  for (col in campos) {
    x <- train[[col]]
    y <- eval[[col]]
    if (col %in% CAT) {
      x[is.na(x)] <- "Sin dato"
      y[is.na(y)] <- "Sin dato"
      frecuencia <- table(x)
      comunes <- names(frecuencia)[frecuencia >= 20L]
      raras <- names(frecuencia)[frecuencia < 20L]
      codificar <- function(z) ifelse(z %in% raras, 0, match(z, comunes, nomatch = -1L))
      a[[col]] <- codificar(x)
      b[[col]] <- codificar(y)
    } else {
      med <- if (all(is.na(x))) 0 else median(x, na.rm = TRUE)
      a[[col]] <- replace(x, is.na(x), med)
      b[[col]] <- replace(y, is.na(y), med)
    }
  }
  list(train = as.matrix(as.data.frame(a)), eval = as.matrix(as.data.frame(b)))
}

ajustar <- function(x, y, config) {
  set.seed(2026)
  xgb.train(params = list(objective = config$objetivo, tree_method = "hist",
    max_depth = config$profundidad, eta = .07, nthread = 4L, seed = 2026L),
    data = xgb.DMatrix(x, label = y, nthread = 4L), nrounds = config$rondas, verbose = 0L)
}
prediccion <- function(modelo, x) pmax(0, predict(modelo, xgb.DMatrix(x, nthread = 4L)))
fila <- function(nombre, y, p, extra = list()) {
  as.data.table(c(extra, list(modelo = nombre), as.list(puntuar(y, p))))
}

modelar <- function(d) {
  train <- d[COMPETENCIA < "2025-01"]
  valid <- d[COMPETENCIA >= "2025-01" & COMPETENCIA <= "2025-06"]
  test <- d[COMPETENCIA >= "2025-07"]
  stopifnot(min(nrow(train), nrow(valid), nrow(test)) > 1L)
  desarrollo <- rbindlist(list(train, valid))
  auditar(desarrollo, valid)
  candidatos <- list("XGBoost absoluto" = list(objetivo = "reg:absoluteerror", profundidad = 8L, rondas = 350L),
                     "XGBoost absoluto profundo" = list(objetivo = "reg:absoluteerror", profundidad = 10L, rondas = 450L))
  cierre <- c(NUM, CAT)
  escenarios <- list(Cierre = cierre, "Ingreso aproximado" =
    setdiff(cierre, c("estancia","dias_uci","tiene_secundario","inicial_secundario")))
  validacion <- list()
  for (esc in names(escenarios)) {
    mat <- preparar(train, valid, escenarios[[esc]])
    y <- valid$VAL_TOT
    extra <- list(escenario = esc)
    validacion[[length(validacion)+1L]] <- fila("Mediana 2024", y, rep(median(train$VAL_TOT), length(y)), extra)
    # Modelo diferente de referencia, con regularización L2 e intercepto libre.
    xt <- scale(mat$train)
    centro <- attr(xt, "scaled:center")
    escala <- attr(xt, "scaled:scale")
    escala[escala == 0] <- 1
    xt <- cbind(1, scale(mat$train, center = centro, scale = escala))
    xv <- cbind(1, scale(mat$eval, center = centro, scale = escala))
    coef <- solve(crossprod(xt) + diag(c(0, rep(10, ncol(xt)-1))),
                  crossprod(xt, train$VAL_TOT))
    validacion[[length(validacion)+1L]] <- fila("Regresión ridge", y, pmax(0, as.vector(xv %*% coef)), extra)
    for (nom in names(candidatos)) {
      modelo <- ajustar(mat$train, train$VAL_TOT, candidatos[[nom]])
      validacion[[length(validacion)+1L]] <- fila(nom, y, prediccion(modelo, mat$eval), extra)
    }
  }
  v <- rbindlist(validacion)
  guardar(v, "validacion")
  ganador <- v[escenario == "Cierre" & modelo %in% names(candidatos)][order(WAPE), modelo][1]
  mat <- preparar(desarrollo, test, cierre)
  modelo <- ajustar(mat$train, desarrollo$VAL_TOT, candidatos[[ganador]])
  p <- prediccion(modelo, mat$eval)
  y <- test$VAL_TOT
  resultados <- rbind(fila(ganador, y, p),
    fila("Mediana de desarrollo", y, rep(median(desarrollo$VAL_TOT), length(y))))
  guardar(resultados, "prueba")
  mensual <- data.table(competencia = test$COMPETENCIA, y, p)
  guardar(mensual[, c(list(n = .N), as.list(puntuar(y, p))), by = competencia], "prueba_mensual")
  explicar(modelo, mat$eval, y, p)
  guardar(cbind(resultados[1], data.table(n = nrow(d), n_prueba = nrow(test),
    n_entrenamiento = nrow(train), n_validacion = nrow(valid), mediana = median(d$VAL_TOT),
    media = mean(d$VAL_TOT))), "resultados")
}

explicar <- function(modelo, x, y, p) {
  set.seed(2026)
  muestra <- sample.int(length(y), min(600L, length(y)))
  casos <- order(y)[1L + floor(c(.99,.10) * (length(y)-1L))]
  eval <- x[c(muestra, casos), , drop = FALSE]
  dm <- xgb.DMatrix(eval, nthread = 4L)
  valores <- predict(modelo, dm, predcontrib = TRUE)
  pred_raw <- predict(modelo, dm)
  stopifnot(max(abs(rowSums(valores) - pred_raw)) < .5)
  v <- valores[seq_along(muestra), seq_len(ncol(x)), drop = FALSE]
  importancia <- sort(setNames(colMeans(abs(v)), colnames(x)), decreasing = TRUE)
  guardar(data.table(variable = names(importancia), media_abs_SHAP = unname(importancia)), "shap_importancia")
  mejores <- rev(head(names(importancia), 12))
  grafico("shap_global", function() {
    par(mar = c(5,13,4,2))
    barplot(importancia[mejores], horiz = TRUE, las = 1, col = "#146f79",
      main = "Importancia global", xlab = "Promedio de |SHAP| en R$")
  })
  grafico("shap_beeswarm", function() {
    par(mar = c(5,13,4,2))
    plot(NA, xlim = range(v[, mejores]), ylim = c(.5, length(mejores)+.5),
      yaxt = "n", ylab = "", xlab = "Contribución SHAP en R$", main = "Distribución de contribuciones")
    axis(2, seq_along(mejores), mejores, las = 1)
    abline(v = 0, col = "gray55")
    for (i in seq_along(mejores)) {
      nombre <- mejores[i]
      points(v[, nombre], jitter(rep(i, nrow(v)), amount = .23), pch = 16, cex = .55,
        col = adjustcolor("#146f79", alpha.f = .35))
    }
  })
  dependencias <- head(names(importancia)[names(importancia) %in% NUM], 2)
  for (i in seq_along(dependencias)) {
    nombre <- dependencias[i]
    grafico(paste0("shap_dependencia_", i), function() {
      plot(x[muestra, nombre], v[, nombre], pch = 16, cex = .62,
        col = adjustcolor("#146f79", alpha.f = .45), xlab = nombre,
        main = paste("Dependencia SHAP:", nombre), ylab = "Contribución en R$")
      abline(h = 0, col = "gray55")
    })
  }
  etiquetas <- c("alto","bajo")
  resumen <- vector("list", 2)
  for (i in seq_along(casos)) {
    j <- length(muestra)+i
    contrib <- setNames(valores[j, seq_len(ncol(x))], colnames(x))
    base <- valores[j, ncol(x)+1L]
    grandes <- head(order(abs(contrib), decreasing = TRUE), 8)
    mostrar <- c(contrib[grandes], "Otros" = sum(contrib[-grandes]))
    pasos <- c(base, base+cumsum(mostrar))
    grafico(paste0("shap_", etiquetas[i]), function() {
      par(mar = c(5,13,4,2))
      posiciones <- rev(seq_along(mostrar))
      plot(NA, xlim = range(pasos, 0), ylim = c(.5, length(mostrar)+.5), yaxt = "n",
        ylab = "", xlab = "Predicción acumulada en R$",
        main = sprintf("Costo %s | base %.2f | estimado %.2f", etiquetas[i], base, p[casos[i]]))
      axis(2, posiciones, names(mostrar), las = 1)
      rect(pmin(head(pasos,-1),tail(pasos,-1)), posiciones-.3,
           pmax(head(pasos,-1),tail(pasos,-1)), posiciones+.3,
           col = ifelse(mostrar >= 0, "#146f79", "#bc5b42"), border = NA)
    })
    resumen[[i]] <- data.table(caso = etiquetas[i], observado = y[casos[i]],
      predicho = p[casos[i]], base = base, principales_aportes_en_R =
      paste(sprintf("%s (%+.2f)", names(contrib)[grandes[1:3]], contrib[grandes[1:3]]), collapse = ", "))
  }
  guardar(rbindlist(resumen), "shap_casos")
}

message("Verificando 648 particiones")
d <- limpiar(cargar())
message("Cohorte: ", nrow(d), ". Generando estadísticas y ajustando modelos.")
describir(d)
modelar(d)
message("Análisis terminado. Consulte la carpeta salidas.")
