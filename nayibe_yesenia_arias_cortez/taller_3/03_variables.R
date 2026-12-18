# =============================================================================
# 03_variables.R · Taller 3 · Minería de Datos (2016325)
# Construcción de variables (sección 4.2) e identificación de variables proxy
# del costo (sección 4.3) para las internaciones por insuficiencia cardíaca (I50).
#
# Lee:     data/i50_limpio.parquet   (salida de 02_limpieza.R, sin proxies)
#          data/i50_proxies.parquet  (N_AIH, VAL_TOT y las 9 candidatas a proxy)
#          CNES-LT (camas por establecimiento, DATASUS) y población municipal
#          (IBGE, tabla 6579): se descargan una sola vez a data/externos/
# Escribe: data/i50_modelo.parquet   una fila por AIH: objetivo, partición
#                                    train/test y variables candidatas, SIN proxies
#          data/variables/*.csv      evidencia de proxies, conjuntos de variables
#                                    y tablas de soporte para el informe
#
# Pasos:
#   1. Partición train/test (antes de cualquier ajuste)
#   2. Variables del paciente, del tiempo y del lugar
#   3. Diagnósticos secundarios (presencia, capítulo CIE-10, comorbilidades)
#   4. Procedimiento, UCI y permanencia
#   5. Hospital: volumen y perfil (solo con train) + camas del CNES
#   6. Municipio: población del IBGE
#   7. Evidencia de las proxies del costo (relaciones exactas, correlaciones y
#      modelos con y sin cada variable, evaluados dentro de train)
#   8. Conjuntos de variables y guardado
#
# Uso (desde la carpeta taller_3/):  Rscript 03_variables.R
# Cada decisión está explicada en DECISIONES.md.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr, warn.conflicts = FALSE)
})

invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "es_ES.UTF-8")))
options(scipen = 999, width = 110)

SEMILLA   <- 2016325                 # código de la asignatura: semilla fija del taller
DIR_DATOS <- "data"
DIR_TAB   <- file.path(DIR_DATOS, "variables")
DIR_EXT   <- file.path(DIR_DATOS, "externos")
dir.create(DIR_TAB, showWarnings = FALSE, recursive = TRUE)
dir.create(file.path(DIR_EXT, "cnes_lt"), showWarnings = FALSE, recursive = TRUE)

UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
         "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
         "SE", "SP", "TO")

guardar <- function(df, nombre) data.table::fwrite(df, file.path(DIR_TAB, nombre))
titulo  <- function(x) cat("\n", strrep("=", 70), "\n", x, "\n", strrep("=", 70), "\n", sep = "")
pct     <- function(x) round(100 * mean(x, na.rm = TRUE), 2)
wape    <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)

# Agrupa en "Otros" los niveles con menos de `min_n` casos en train (así un modelo
# nunca encuentra en test un nivel que no vio al entrenar)
agrupar_raros <- function(x, en_train, min_n = 200, otros = "Otros") {
  x <- as.character(x)
  frec <- table(x[en_train])
  x[!x %in% names(frec)[frec >= min_n]] <- otros
  factor(x)
}

d <- read_parquet(file.path(DIR_DATOS, "i50_limpio.parquet"))
proxies <- read_parquet(file.path(DIR_DATOS, "i50_proxies.parquet"))
stopifnot(identical(d$N_AIH, proxies$N_AIH), !anyDuplicated(d$N_AIH))
cat("AIH en la base limpia:", nrow(d), "\n")

# =============================================================================
# 1. Partición train/test
# =============================================================================
titulo("1. Partición train/test (80/20, estratificada por decil de VAL_TOT)")

# La partición se fija aquí, antes de cualquier cálculo que use el costo o que se
# ajuste con los datos (perfiles de hospital, modelos de evidencia de proxies).
# Se estratifica por decil de VAL_TOT para que train y test tengan la misma
# distribución de costos, incluida la cola alta, que pesa mucho en el WAPE.
set.seed(SEMILLA)
decil <- dplyr::ntile(d$VAL_TOT, 10)
en_test <- logical(nrow(d))
for (k in 1:10) {
  idx <- which(decil == k)
  en_test[sample(idx, round(0.2 * length(idx)))] <- TRUE
}
d$particion <- factor(ifelse(en_test, "test", "train"), levels = c("train", "test"))
tr <- d$particion == "train"

part_resumen <- d %>% group_by(particion) %>%
  summarise(n = n(), media = mean(VAL_TOT), mediana = median(VAL_TOT),
            p99 = quantile(VAL_TOT, .99), suma = sum(VAL_TOT), .groups = "drop")
print(part_resumen)
guardar(part_resumen, "particion_resumen.csv")

# =============================================================================
# 2. Paciente, tiempo y lugar
# =============================================================================
titulo("2. Paciente, tiempo y lugar")

MESES <- c("ene", "feb", "mar", "abr", "may", "jun", "jul", "ago", "sep", "oct", "nov", "dic")
DIAS  <- c("dom", "lun", "mar", "mié", "jue", "vie", "sáb")   # as.POSIXlt()$wday: 0 = domingo

d <- d %>%
  mutate(
    grupo_edad = cut(edad_anos, c(-Inf, 18, 40, 60, 70, 80, 90, Inf), right = FALSE,
                     labels = c("0-17", "18-39", "40-59", "60-69", "70-79", "80-89", "90+")),
    anio_inter = as.integer(format(DT_INTER, "%Y")),
    mes_inter  = factor(MESES[as.integer(format(DT_INTER, "%m"))], levels = MESES),
    dia_semana_inter = factor(DIAS[as.POSIXlt(DT_INTER)$wday + 1],
                              levels = c("lun", "mar", "mié", "jue", "vie", "sáb", "dom")),
    fin_semana_inter = dia_semana_inter %in% c("sáb", "dom"),
    # Internación fuera del municipio (y del estado) de residencia
    fuera_municipio = MUNIC_RES != MUNIC_MOV,
    fuera_uf        = substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2),
    extranjero      = NACIONAL != "010",
    espec_g  = agrupar_raros(ESPEC, tr, otros = "Otras especialidades"),
    regct_g  = agrupar_raros(REGCT, tr, otros = "Otros regímenes sin crédito")
  )

cat("Grupos de edad:\n"); print(table(d$grupo_edad))
cat("Internación fuera del municipio de residencia:", pct(d$fuera_municipio), "%",
    "| fuera de la UF:", pct(d$fuera_uf), "%\n")
cat("Internaciones que empiezan en fin de semana:", pct(d$fin_semana_inter), "%\n")

# =============================================================================
# 3. Diagnósticos secundarios
# =============================================================================
titulo("3. Diagnósticos secundarios")

# Capítulo de la CIE-10 a partir de la letra y los dos primeros dígitos
capitulo_cie <- function(cid) {
  l <- substr(cid, 1, 1); n <- suppressWarnings(as.integer(substr(cid, 2, 3)))
  cap <- case_when(
    l %in% c("A", "B")             ~ "I Infecciosas y parasitarias",
    l == "C" | (l == "D" & n <= 48) ~ "II Neoplasias",
    l == "D"                        ~ "III Sangre e inmunidad",
    l == "E"                        ~ "IV Endocrinas y metabólicas",
    l == "F"                        ~ "V Mentales",
    l == "G"                        ~ "VI Sistema nervioso",
    l == "H" & n <= 59              ~ "VII Ojo",
    l == "H"                        ~ "VIII Oído",
    l == "I"                        ~ "IX Circulatorio",
    l == "J"                        ~ "X Respiratorio",
    l == "K"                        ~ "XI Digestivo",
    l == "L"                        ~ "XII Piel",
    l == "M"                        ~ "XIII Osteomuscular",
    l == "N"                        ~ "XIV Genitourinario",
    l == "O"                        ~ "XV Embarazo y parto",
    l == "P"                        ~ "XVI Perinatal",
    l == "Q"                        ~ "XVII Malformaciones",
    l == "R"                        ~ "XVIII Síntomas y signos",
    l %in% c("S", "T")             ~ "XIX Lesiones y envenenamientos",
    l %in% c("V", "W", "X", "Y")   ~ "XX Causas externas",
    l == "Z"                        ~ "XXI Contacto con servicios",
    l == "U"                        ~ "XXII Códigos especiales")
  cap[is.na(n)] <- NA
  cap
}
# Comorbilidades frecuentes en insuficiencia cardíaca (prefijo CIE-10 de 3 caracteres)
COMORB <- list(
  hipertension = sprintf("I%02d", 10:15), diabetes = sprintf("E%02d", 10:14),
  renal = sprintf("N%02d", 17:19), neumonia = sprintf("J%02d", 12:18),
  epoc = "J44", fibrilacion = "I48", shock = "R57", insuf_respiratoria = "J96",
  cardiopatia_isquemica = sprintf("I%02d", 20:25))

ds  <- as.matrix(d[, paste0("DIAGSEC", 1:9)])
tpd <- sapply(d[, paste0("TPDISEC", 1:9)], as.character)
invalidos <- !is.na(ds) & !grepl("^[A-Z][0-9]{2}", ds)
cat("Diagnósticos secundarios con formato inválido (pasan a NA):", sum(invalidos), "\n")
ds[invalidos] <- NA
ds3 <- substr(ds, 1, 3)

d$n_diag_sec   <- rowSums(!is.na(ds))
d$tiene_diag_sec <- d$n_diag_sec > 0
# El primer diagnóstico secundario registrado (no siempre está en la posición 1)
primero <- apply(ds, 1, function(f) f[!is.na(f)][1])
d$cap_diag_sec1 <- factor(ifelse(is.na(primero), "Sin diagnóstico secundario",
                                 capitulo_cie(primero)))
d$cap_diag_sec1 <- agrupar_raros(d$cap_diag_sec1, tr, otros = "Otros capítulos")
for (nm in names(COMORB))
  d[[paste0("dsec_", nm)]] <- rowSums(matrix(ds3 %in% COMORB[[nm]], nrow = nrow(ds))) > 0
# Algún diagnóstico secundario adquirido durante la internación (complicación)
d$dsec_adquirido <- rowSums(tpd == "Adquirido", na.rm = TRUE) > 0
rm(ds, ds3, tpd, primero)

cat("AIH con al menos un diagnóstico secundario:", pct(d$tiene_diag_sec), "%\n")
cat("Número de diagnósticos secundarios:\n"); print(table(d$n_diag_sec))
cat("Capítulo del primer diagnóstico secundario:\n"); print(sort(table(d$cap_diag_sec1), decreasing = TRUE))
tab_comorb <- data.frame(
  comorbilidad = c(names(COMORB), "adquirido"),
  pct_aih = sapply(c(paste0("dsec_", names(COMORB)), "dsec_adquirido"), function(v) pct(d[[v]])),
  mediana_val_tot_con = sapply(c(paste0("dsec_", names(COMORB)), "dsec_adquirido"),
                               function(v) median(d$VAL_TOT[d[[v]] & tr])),
  mediana_val_tot_sin = sapply(c(paste0("dsec_", names(COMORB)), "dsec_adquirido"),
                               function(v) median(d$VAL_TOT[!d[[v]] & tr])))
print(tab_comorb, row.names = FALSE)
guardar(tab_comorb, "comorbilidades.csv")

# =============================================================================
# 4. Procedimiento, UCI y permanencia
# =============================================================================
titulo("4. Procedimiento, UCI y permanencia")

# Grupo del procedimiento según la estructura de la tabla SIGTAP (2 primeros dígitos)
T_GRUPO_SIGTAP <- c("01" = "Promoción y prevención", "02" = "Diagnóstico",
                    "03" = "Procedimientos clínicos", "04" = "Procedimientos quirúrgicos",
                    "05" = "Trasplantes", "06" = "Medicamentos", "07" = "Órtesis y prótesis",
                    "08" = "Acciones complementarias")
# PROC_REA tiene cientos de códigos y el 92,8 % es uno solo (0303060212). Se dejan
# como categoría propia los procedimientos con al menos 200 AIH en train y el resto
# se agrupa por grupo SIGTAP, que conserva la diferencia clínica/quirúrgica.
lump_proc <- function(proc) {
  frec <- table(proc[tr])
  frecuentes <- names(frec)[frec >= 200]
  g <- ifelse(proc %in% frecuentes, proc, paste("Otros:", T_GRUPO_SIGTAP[substr(proc, 1, 2)]))
  agrupar_raros(g, tr, otros = "Otros procedimientos")   # grupos SIGTAP con muy pocas AIH
}
d <- d %>%
  mutate(
    proc_rea_g    = lump_proc(PROC_REA),
    proc_solic_g  = lump_proc(PROC_SOLIC),
    grupo_proc_rea = factor(T_GRUPO_SIGTAP[substr(PROC_REA, 1, 2)]),
    proc_quirurgico = substr(PROC_REA, 1, 2) == "04",
    proc_cambio   = PROC_SOLIC != PROC_REA,
    # UCI
    uso_uti   = UTI_MES_TO > 0,
    tipo_uti  = agrupar_raros(MARCA_UTI, tr, otros = "Otra UCI"),
    prop_dias_uti = ifelse(DIAS_PERM > 0, pmin(UTI_MES_TO / DIAS_PERM, 1), as.numeric(uso_uti)),
    # Permanencia
    estancia_cero = DIAS_PERM == 0,
    alta_complejidad = COMPLEX == "Alta complejidad",
    financ_faec = FINANC == "FAEC",
    cobranca_g  = agrupar_raros(cobranca_grupo, tr, otros = "Otro desenlace")
  )
cat("Niveles de proc_rea_g:\n"); print(sort(table(d$proc_rea_g), decreasing = TRUE))
cat("Procedimiento realizado distinto del solicitado:", pct(d$proc_cambio), "%\n")
cat("Uso de UCI:", pct(d$uso_uti), "% | tipos:\n"); print(table(d$tipo_uti))
cat("Estancias de 0 días:", pct(d$estancia_cero), "%\n")

# =============================================================================
# 5. Hospital
# =============================================================================
titulo("5. Hospital: perfil con train y camas del CNES")

# 5a. Perfil del hospital calculado SOLO con train (volumen de I50 y uso de UCI).
# No usa el costo. El % de UCI se suaviza hacia la media nacional (m = 20 AIH)
# para que un hospital con pocas internaciones no tenga un 0 % o 100 % ruidoso.
p_uti_global <- mean(d$uso_uti[tr]); M_SUAV <- 20
perfil_hosp <- d[tr, ] %>% group_by(CNES) %>%
  summarise(n_train = n(), uti_train = sum(uso_uti), .groups = "drop") %>%
  mutate(hosp_aih_anio = n_train / 0.8 / 2,       # AIH I50 por año, reescalado a la base completa
         hosp_pct_uti  = 100 * (uti_train + M_SUAV * p_uti_global) / (n_train + M_SUAV))
d <- d %>% left_join(select(perfil_hosp, CNES, hosp_aih_anio, hosp_pct_uti), by = "CNES") %>%
  mutate(hosp_aih_anio = coalesce(hosp_aih_anio, 0),          # hospital sin AIH en train
         hosp_pct_uti  = coalesce(hosp_pct_uti, 100 * p_uti_global))
cat("Hospitales (CNES):", n_distinct(d$CNES), "| sin AIH en train:",
    sum(!unique(d$CNES) %in% perfil_hosp$CNES), "\n")

# 5b. Camas del hospital: CNES-LT (leitos) de diciembre de 2024, mitad del periodo.
# Se baja una vez por UF y se guarda en data/externos/cnes_lt/ (se retoma si se corta).
CNES_ANO <- 2024; CNES_MES <- 12
CODLEITO_UTI <- c(as.character(74:86), "51", "52")   # UTI adulto/infantil/neonatal/quemados/coronaria (+ UTI COVID)
T_TP_UNID <- c("05" = "Hospital general", "07" = "Hospital especializado",
               "15" = "Unidad mixta", "20" = "Urgencias general",
               "21" = "Urgencias especializada", "62" = "Hospital día")
for (uf in UFS) {
  archivo <- file.path(DIR_EXT, "cnes_lt", sprintf("LT_%s_%d%02d.parquet", uf, CNES_ANO, CNES_MES))
  if (file.exists(archivo)) next
  for (intento in 1:3) {
    lt <- tryCatch(suppressMessages(microdatasus::fetch_datasus(
      year_start = CNES_ANO, month_start = CNES_MES, year_end = CNES_ANO, month_end = CNES_MES,
      uf = uf, information_system = "CNES-LT")), error = function(e) NULL)
    if (!is.null(lt) && nrow(lt) > 0) break
    Sys.sleep(5 * intento)
  }
  if (is.null(lt)) stop("No se pudo descargar CNES-LT de ", uf, ". Vuelva a ejecutar el script.")
  lt <- lt %>% transmute(across(c(CNES, CODUFMUN, TP_UNID, TP_LEITO, CODLEITO), as.character),
                         across(c(QT_EXIST, QT_SUS), ~ as.numeric(as.character(.x))))
  write_parquet(lt, archivo)
  cat("  CNES-LT", uf, ":", nrow(lt), "filas\n")
}
camas <- open_dataset(file.path(DIR_EXT, "cnes_lt")) %>% collect() %>%
  group_by(CNES) %>%
  summarise(camas_sus     = sum(QT_SUS, na.rm = TRUE),
            camas_total   = sum(QT_EXIST, na.rm = TRUE),
            camas_uti_sus = sum(QT_SUS[CODLEITO %in% CODLEITO_UTI], na.rm = TRUE),
            tp_unid = first(TP_UNID), .groups = "drop") %>%
  mutate(tipo_establecimiento = factor(coalesce(T_TP_UNID[tp_unid], "Otro tipo")))
d <- d %>% left_join(select(camas, -tp_unid), by = "CNES") %>%
  mutate(cnes_encontrado = !is.na(camas_sus),
         hosp_tiene_uti  = camas_uti_sus > 0,
         tipo_establecimiento = factor(ifelse(cnes_encontrado,
                                              as.character(tipo_establecimiento), "Sin dato CNES")))
cat("AIH cuyo hospital aparece en el CNES-LT de", sprintf("%d-%02d:", CNES_ANO, CNES_MES),
    pct(d$cnes_encontrado), "% (hospitales:",
    sum(unique(d$CNES) %in% camas$CNES), "de", n_distinct(d$CNES), ")\n")
print(summary(d[, c("camas_sus", "camas_uti_sus")]))
print(table(d$tipo_establecimiento))

# =============================================================================
# 6. Municipio: población (IBGE)
# =============================================================================
titulo("6. Municipio: población estimada 2024 (IBGE, tabla 6579)")

arch_pob <- file.path(DIR_EXT, "pob_municipios_2024.csv")
if (!file.exists(arch_pob)) {
  url <- paste0("https://servicodados.ibge.gov.br/api/v3/agregados/6579/periodos/2024/",
                "variaveis/9324?localidades=N6%5Ball%5D")
  js <- jsonlite::fromJSON(url, simplifyVector = FALSE)
  series <- js[[1]]$resultados[[1]]$series
  pob <- data.frame(cod_ibge = vapply(series, function(s) s$localidade$id, ""),
                    municipio = vapply(series, function(s) s$localidade$nome, ""),
                    poblacion = as.numeric(vapply(series, function(s) s$serie[["2024"]], "")))
  data.table::fwrite(pob, arch_pob)
}
pob <- read.csv(arch_pob, colClasses = c(cod_ibge = "character")) %>%
  mutate(cod6 = substr(cod_ibge, 1, 6))          # el SIH usa el código de 6 dígitos (sin verificador)
cat("Municipios con población:", nrow(pob), "\n")
d <- d %>%
  left_join(select(pob, MUNIC_RES = cod6, pob_mun_res = poblacion), by = "MUNIC_RES") %>%
  left_join(select(pob, MUNIC_MOV = cod6, pob_mun_hosp = poblacion), by = "MUNIC_MOV")
cat("AIH sin población del municipio de residencia:", sum(is.na(d$pob_mun_res)),
    "| del municipio del hospital:", sum(is.na(d$pob_mun_hosp)), "\n")
if (any(is.na(d$pob_mun_res)))
  print(head(sort(table(d$MUNIC_RES[is.na(d$pob_mun_res)]), decreasing = TRUE), 10))

# =============================================================================
# 7. Evidencia de las variables proxy del costo
# =============================================================================
titulo("7. Evidencia de las variables proxy")

x <- bind_cols(d, select(proxies, -N_AIH, -VAL_TOT))
DINERO <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED",
            "VAL_SH_GES", "VAL_SP_GES", "US_TOT")

# 7a. Relaciones exactas (tolerancia de 1 centavo)
tasa <- x$VAL_TOT / x$US_TOT
tarifa_uti <- ifelse(x$UTI_MES_TO > 0, x$VAL_UTI / x$UTI_MES_TO, NA)
tarifa_modal <- x %>% mutate(t = round(tarifa_uti, 2)) %>% filter(!is.na(t)) %>%
  count(MARCA_UTI, t) %>% group_by(MARCA_UTI) %>% slice_max(n, n = 1, with_ties = FALSE) %>%
  ungroup() %>% select(MARCA_UTI, tarifa = t)
x <- x %>% left_join(tarifa_modal, by = "MARCA_UTI")
rel <- data.frame(
  relacion = c("VAL_TOT = VAL_SH + VAL_SP",
               "VAL_TOT = VAL_SH + VAL_SP + VAL_UCI",
               "VAL_UTI <= VAL_SH (la UCI va dentro de los servicios hospitalarios)",
               "VAL_TOT / US_TOT entre 4,5 y 6,5 (tasa de cambio R$/US$)",
               "VAL_SH_FED, VAL_SP_FED, VAL_SH_GES, VAL_SP_GES distintos de 0",
               "VAL_UCI distinto de 0",
               "VAL_UTI > 0 si y solo si UTI_MES_TO > 0",
               "VAL_UTI = UTI_MES_TO x tarifa diaria modal del tipo de UCI (AIH con UCI)",
               "QT_DIARIAS + UTI_MES_TO = DIAS_PERM",
               "MORTE = (cobranca_grupo == Óbito)"),
  pct_aih = c(pct(abs(x$VAL_TOT - x$VAL_SH - x$VAL_SP) < 0.01),
              pct(abs(x$VAL_TOT - x$VAL_SH - x$VAL_SP - x$VAL_UCI) < 0.01),
              pct(x$VAL_UTI <= x$VAL_SH + 0.01),
              pct(tasa > 4.5 & tasa < 6.5),
              pct(x$VAL_SH_FED != 0 | x$VAL_SP_FED != 0 | x$VAL_SH_GES != 0 | x$VAL_SP_GES != 0),
              pct(x$VAL_UCI != 0),
              pct((x$VAL_UTI > 0) == (x$UTI_MES_TO > 0)),
              pct(abs(x$VAL_UTI - x$UTI_MES_TO * x$tarifa)[x$uso_uti] < 0.01),
              pct(x$QT_DIARIAS + x$UTI_MES_TO == x$DIAS_PERM),
              pct(x$MORTE == (x$cobranca_grupo == "Óbito"))))
print(rel, row.names = FALSE)
guardar(rel, "proxies_relaciones_exactas.csv")
cat("\nTarifa diaria de UCI más frecuente por tipo (R$ = VAL_UTI / UTI_MES_TO):\n")
print(tarifa_modal)
guardar(tarifa_modal, "proxies_tarifa_uti.csv")
cat("\nVAL_TOT / US_TOT por año de competencia (es la tasa de cambio):\n")
print(x %>% group_by(ANO_CMPT) %>%
        summarise(min = min(tasa), mediana = median(tasa), max = max(tasa), .groups = "drop"))

# 7b. Correlación de cada candidata con VAL_TOT (Pearson y Spearman), en train
CANDIDATAS_NUM <- c(DINERO, "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO")
cor_tab <- data.frame(
  variable = CANDIDATAS_NUM,
  pct_distinto_de_0 = sapply(CANDIDATAS_NUM, function(v) pct(x[[v]][tr] != 0)),
  pearson  = sapply(CANDIDATAS_NUM, function(v)
    suppressWarnings(cor(x[[v]][tr], x$VAL_TOT[tr]))),
  spearman = sapply(CANDIDATAS_NUM, function(v)
    suppressWarnings(cor(x[[v]][tr], x$VAL_TOT[tr], method = "spearman"))))
cor_tab[, 3:4] <- round(cor_tab[, 3:4], 3)
print(cor_tab, row.names = FALSE)
guardar(cor_tab, "proxies_correlaciones.csv")

# 7c. Modelo con y sin cada variable. Regresión lineal de log(VAL_TOT), ajustada en
# el 80 % de train y evaluada (WAPE en reales) en el 20 % restante de train: el test
# no se toca. La predicción es exp(ŷ), la mediana condicional, que es lo que
# minimiza un error absoluto como el WAPE. No es el modelo final (eso es
# 05_modelos): sirve para medir cuánto "regala" cada variable sobre una base que
# solo tiene información disponible al ingreso.
set.seed(SEMILLA)
idx_tr  <- which(tr)
idx_val <- sample(idx_tr, round(0.2 * length(idx_tr)))
idx_aj  <- setdiff(idx_tr, idx_val)

BASE_INGRESO <- c("SEXO", "grupo_edad", "CAR_INT", "espec_g", "DIAG_PRINC", "proc_solic_g",
                  "uf", "nat_jur_grupo", "GESTAO", "fuera_municipio", "n_diag_sec",
                  "dsec_renal", "dsec_shock", "dsec_insuf_respiratoria",
                  "hosp_aih_anio", "hosp_pct_uti")
x <- x %>% mutate(
  l_VAL_SH = log1p(VAL_SH), l_VAL_SP = log1p(VAL_SP), l_VAL_UTI = log1p(VAL_UTI),
  l_VAL_UCI = log1p(VAL_UCI), l_VAL_SH_FED = log1p(VAL_SH_FED), l_VAL_SP_FED = log1p(VAL_SP_FED),
  l_VAL_SH_GES = log1p(VAL_SH_GES), l_VAL_SP_GES = log1p(VAL_SP_GES), l_US_TOT = log(US_TOT),
  l_DIAS_PERM = log1p(DIAS_PERM), l_QT_DIARIAS = log1p(QT_DIARIAS),
  l_DIAR_ACOM = log1p(DIAR_ACOM), l_UTI_MES_TO = log1p(UTI_MES_TO))

evaluar <- function(vars, nombre) {
  f <- reformulate(vars, response = "log(VAL_TOT)")
  m <- lm(f, data = x[idx_aj, ])
  pred <- exp(predict(m, newdata = x[idx_val, ]))
  y <- x$VAL_TOT[idx_val]
  data.frame(modelo = nombre,
             wape_validacion = round(wape(y, pred), 2),
             r2_log_validacion = round(cor(log(y), log(pred))^2, 4))
}
# Variable que se agrega a la base -> término del modelo
AGREGAR <- c(
  VAL_SH = "l_VAL_SH", VAL_SP = "l_VAL_SP", VAL_UTI = "l_VAL_UTI", VAL_UCI = "l_VAL_UCI",
  VAL_SH_FED = "l_VAL_SH_FED", VAL_SP_FED = "l_VAL_SP_FED", VAL_SH_GES = "l_VAL_SH_GES",
  VAL_SP_GES = "l_VAL_SP_GES", US_TOT = "l_US_TOT",
  DIAS_PERM = "l_DIAS_PERM", QT_DIARIAS = "l_QT_DIARIAS", DIAR_ACOM = "l_DIAR_ACOM",
  UTI_MES_TO = "l_UTI_MES_TO", "UTI_MES_TO + tipo de UCI" = "l_UTI_MES_TO + tipo_uti",
  PROC_REA = "proc_rea_g", COMPLEX = "COMPLEX", MORTE = "MORTE", COBRANCA = "cobranca_g")
BASE_ALTA <- c(BASE_INGRESO, "l_DIAS_PERM", "l_UTI_MES_TO", "tipo_uti", "proc_rea_g",
               "COMPLEX", "cobranca_g")

ev <- evaluar(BASE_INGRESO, "Base: solo información de ingreso")
for (nm in names(AGREGAR))
  ev <- rbind(ev, evaluar(c(BASE_INGRESO, AGREGAR[[nm]]), paste("Base +", nm)))
ev <- rbind(ev,
            evaluar(BASE_ALTA, "Al alta, sin proxies de dinero"),
            evaluar(c(BASE_ALTA, "l_US_TOT"), "Al alta + US_TOT"),
            evaluar(c(BASE_ALTA, "l_VAL_SH", "l_VAL_SP"), "Al alta + VAL_SH + VAL_SP"))
ev$mejora_wape_vs_base <- round(ev$wape_validacion[1] - ev$wape_validacion, 2)
print(ev, row.names = FALSE)
guardar(ev, "proxies_modelo_con_sin.csv")

# 7d. Decisión por variable (la justificación completa está en DECISIONES.md)
decision <- data.frame(
  variable = c(DINERO, "VAL_* descontinuados (9)", "QT_DIARIAS", "DIAR_ACOM", "DIAS_PERM",
               "UTI_MES_TO", "MARCA_UTI", "PROC_REA", "COMPLEX", "MORTE", "COBRANCA"),
  tipo = c(rep("Dinero: componente del costo", 8), "Dinero: el costo en dólares",
           "Dinero: vacíos (0 en todas las AIH)", "Cantidad facturada", "Cantidad facturada",
           "Uso (desenlace)", "Uso (desenlace)", "Uso (desenlace)", "Lo realizado",
           "Lo realizado", "Desenlace", "Desenlace"),
  decision = c(rep("Excluir", 10), "Excluir", "Excluir",
               "Conservar (conjunto al alta)", "Conservar (conjunto al alta)",
               "Conservar (conjunto al alta)", "Conservar agrupado (conjunto al alta)",
               "Conservar (conjunto al alta)", "Excluir (redundante)",
               "Conservar agrupado (conjunto al alta)"))
print(decision, row.names = FALSE)
guardar(decision, "proxies_decision.csv")
rm(x)

# =============================================================================
# 8. Conjuntos de variables y guardado
# =============================================================================
titulo("8. Conjuntos de variables y guardado")

# Dos conjuntos de predictores, para comparar en 05_modelos:
#  - "ingreso": lo que se sabe cuando el paciente entra (paciente, hospital,
#    municipio, procedimiento solicitado). Sirve para anticipar el costo.
#  - "alta": ingreso + lo que pasó en la internación (días, UCI, procedimiento
#    realizado, desenlace). Sirve para estimar el costo de una AIH ya cerrada
#    (presupuesto, auditoría de cobros atípicos).
# Ninguno incluye variables en dinero. CNES se guarda solo como identificador
# (para la codificación por hospital que se ajusta en 05_modelos con train).
VARS_INGRESO <- c(
  # paciente
  "SEXO", "edad_anos", "grupo_edad", "RACA_COR", "extranjero",
  # tiempo y lugar
  "uf", "region", "anio_inter", "mes_inter", "dia_semana_inter", "fin_semana_inter",
  "fuera_municipio", "fuera_uf", "pob_mun_res", "pob_mun_hosp",
  # internación al ingreso
  "DIAG_PRINC", "CAR_INT", "espec_g", "proc_solic_g",
  # comorbilidades (diagnósticos secundarios)
  "n_diag_sec", "tiene_diag_sec", "cap_diag_sec1", paste0("dsec_", names(COMORB)),
  # hospital
  "nat_jur_grupo", "GESTAO", "GESTOR_TP", "regct_g", "hosp_aih_anio", "hosp_pct_uti",
  "camas_sus", "camas_uti_sus", "hosp_tiene_uti", "tipo_establecimiento")
VARS_ALTA <- c(VARS_INGRESO,
  "DIAS_PERM", "estancia_cero", "UTI_MES_TO", "uso_uti", "tipo_uti", "prop_dias_uti",
  "proc_rea_g", "grupo_proc_rea", "proc_quirurgico", "proc_cambio", "COMPLEX",
  "alta_complejidad", "FINANC", "cobranca_g", "dsec_adquirido",
  "larga_permanencia")

conjuntos <- data.frame(variable = VARS_ALTA,
                        conjunto = ifelse(VARS_ALTA %in% VARS_INGRESO, "ingreso", "alta"))
guardar(conjuntos, "conjuntos_variables.csv")

modelo <- d %>%
  select(N_AIH, particion, CNES, DT_INTER, VAL_TOT, all_of(VARS_ALTA)) %>%
  mutate(log_val_tot = log(VAL_TOT), .after = VAL_TOT)

# Garantías: ninguna proxy de dinero ni variable derivada del objetivo entra como predictor
PROHIBIDAS <- c(DINERO, "QT_DIARIAS", "DIAR_ACOM", "MORTE", "val_tot_extremo")
stopifnot(!any(PROHIBIDAS %in% names(modelo)), !anyDuplicated(modelo$N_AIH))

faltantes <- data.frame(variable = names(modelo),
                        n_na = sapply(modelo, function(v) sum(is.na(v)))) %>%
  filter(n_na > 0) %>% mutate(pct_na = round(100 * n_na / nrow(modelo), 2))
cat("Variables con faltantes en la base de modelo:\n"); print(faltantes, row.names = FALSE)
guardar(faltantes, "faltantes_modelo.csv")

write_parquet(modelo, file.path(DIR_DATOS, "i50_modelo.parquet"))
cat("Guardado data/i50_modelo.parquet:", nrow(modelo), "AIH x", ncol(modelo), "columnas\n")
cat("Predictores: ingreso =", length(VARS_INGRESO), "| alta =", length(VARS_ALTA), "\n")
