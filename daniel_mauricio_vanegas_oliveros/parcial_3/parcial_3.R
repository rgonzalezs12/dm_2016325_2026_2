## =============================================================================
## Taller 3 - Minería de Datos (2016325)
## Costo de las internaciones por epilepsia (CID-10 G40-G41) en el SUS, 2024-2025
##
## Este script contiene TODO el código del informe. El documento taller_3.qmd
## lo lee por bloques con knitr::read_chunk(): cada bloque empieza con una línea
## "## ---- nombre ----". Si se edita el código aquí, el .qmd queda actualizado.
##
## Se puede correr completo (Rscript taller_3.R) o por partes en RStudio.
## Ejecutar desde la carpeta taller_3/.
## =============================================================================
setwd(dirname(rstudioapi::getSourceEditorContext()$path))
## ---- configuracion ----
## TabPFN en la GPU (CUDA). Configuración previa, una sola vez:
## scripts/02_configurar_tabpfn.R (token, entorno r-tabpfn y PyTorch con CUDA).
## CORRER_TABPFN = TRUE: si no existen las predicciones guardadas, ajusta el
##   modelo en la GPU y las guarda en salidas/pred_tabpfn.csv; si ya existen,
##   solo las lee (así renderizar no recalcula TabPFN cada vez).
## REHACER_TABPFN = TRUE: fuerza un nuevo ajuste aunque el archivo exista.
CORRER_TABPFN  <- TRUE
REHACER_TABPFN <- FALSE
N_CONTEXTO_TABPFN <- 10000   # filas de entrenamiento usadas como contexto (8 GB VRAM)
LOTE_TABPFN <- 2000          # filas de prueba por lote de predicción
RUTA_PRED_TABPFN <- "salidas/pred_tabpfn.csv"
RUTA_INFO_TABPFN <- "salidas/tabpfn_info.csv"
AJUSTAR_TABPFN <- CORRER_TABPFN && (REHACER_TABPFN || file.exists(RUTA_PRED_TABPFN))
PYTORCH_CUDA_ALLOC_CONF = "expandable_segments:True"
if (AJUSTAR_TABPFN) {
  ## tabpfn se carga ANTES que xgboost y ranger: así PyTorch toma OpenMP
  ## primero y se evita el cierre inesperado de R descrito por el paquete.
  library(tabpfn)
  tabpfn_initialize()
  torch_py <- reticulate::import("torch")
  if (!torch_py$cuda$is_available()) {
    stop("PyTorch no detecta la GPU (CUDA). Revise el paso 3 de ",
         "scripts/02_configurar_tabpfn.R o deje CORRER_TABPFN <- FALSE.")
  }
  GPU_TABPFN <- torch_py$cuda$get_device_name(0L)
  message("TabPFN usará CUDA en: ", GPU_TABPFN)
}
suppressPackageStartupMessages({
  library(data.table)
  library(dplyr)
  library(tidyr)
  library(stringr)
  library(forcats)
  library(ggplot2)
  library(patchwork)
  library(plotly)
  library(sf)
  library(gamlss)
  library(gamlss.dist)
  library(xgboost)
  library(ranger)
  library(shapviz)
  library(knitr)
})

set.seed(2026)

RUTA_DATOS   <- "data/sih_epilepsia_G40_G41_2024_2025.csv"  # salida de scripts/01
RUTA_DICC    <- "diccionario_sih_rd.csv"
DIR_PROC     <- "data/procesados"     # no se sube al repositorio
DIR_SALIDAS  <- "salidas"             # predicciones de TabPFN y tablas livianas
CID_ESTUDIO  <- c("G40", "G41")
ANIOS        <- 2024:2025
PROP_PRUEBA  <- 0.20                  # proporción del conjunto de prueba
UMBRAL_SEL   <- 0.01                  # participación mínima en |SHAP| para seleccionar
N_SHAP       <- 5000                  # filas de prueba para los gráficos SHAP
USAR_GPU     <- FALSE                 # TRUE solo si xgboost se compiló con CUDA
N_HILOS      <- max(1, parallel::detectCores() - 1)
META_WAPE    <- 15

dir.create(DIR_PROC, recursive = TRUE, showWarnings = FALSE)
dir.create(DIR_SALIDAS, recursive = TRUE, showWarnings = FALSE)

## Paleta categórica validada (orden fijo) y estilo de gráficos
PALETA <- c("#257de0", "#f47230", "#00b894", "#f2a600",
            "#ee7fac", "#008a17", "#6a4ce2", "#ec4647")
AZUL   <- PALETA[1]
theme_set(theme_minimal(base_size = 11) +
            theme(panel.grid.minor = element_blank()))

## ---- funciones ----
a_chr <- function(x) {
  x <- trimws(as.character(x))
  x[x %in% c("", "NA", "NaN", "NULL")] <- NA
  x
}
a_num <- function(x) suppressWarnings(as.numeric(gsub(",", ".", a_chr(x))))
## Rellena con ceros a la izquierda (códigos que pudieron leerse como número)
rellenar <- function(x, n) {
  x <- a_chr(x)
  ifelse(is.na(x), NA, str_pad(x, n, side = "left", pad = "0"))
}
## Fechas en AAAAMMDD o AAAA-MM-DD
a_fecha <- function(x) {
  if (inherits(x, "Date")) return(x)
  x <- gsub("[^0-9]", "", a_chr(x))
  as.Date(x, format = "%Y%m%d")
}
min_fecha <- function(x) if (all(is.na(x))) as.Date(NA) else min(x, na.rm = TRUE)
max_fecha <- function(x) if (all(is.na(x))) as.Date(NA) else max(x, na.rm = TRUE)

## Formato de números para el texto (punto de miles, coma decimal)
fmt <- function(x, d = 0) format(round(x, d), big.mark = ".", decimal.mark = ",",
                                 nsmall = d, scientific = FALSE)
tabla <- function(df, digitos = 2, ...) {
  kable(df, digits = digitos, format.args = list(big.mark = ".", decimal.mark = ","), ...)
}

## Métricas de error
wape <- function(y, yhat) 100 * sum(abs(y - yhat)) / sum(y)
mae  <- function(y, yhat) mean(abs(y - yhat))
rmse <- function(y, yhat) sqrt(mean((y - yhat)^2))
metricas <- function(modelo, y, yhat) {
  tibble(Modelo = modelo,
         `WAPE (%)` = wape(y, yhat),
         `MAE (R$)` = mae(y, yhat),
         `RMSE (R$)` = rmse(y, yhat),
         `R² (log)` = cor(log(pmax(y, 1)), log(pmax(yhat, 1)))^2)
}

## Capítulo CID-10 a partir del código (letra + dos dígitos)
capitulo_cid <- function(cod) {
  cod <- a_chr(cod)
  l <- substr(cod, 1, 1)
  n <- suppressWarnings(as.integer(substr(cod, 2, 3)))
  case_when(
    is.na(cod) | !grepl("^[A-Z][0-9]{2}", cod) ~ NA_character_,
    l %in% c("A", "B")             ~ "I Infecciosas",
    l == "C" | (l == "D" & n < 50) ~ "II Neoplasias",
    l == "D"                       ~ "III Sangre e inmunidad",
    l == "E"                       ~ "IV Endocrinas y metabólicas",
    l == "F"                       ~ "V Trastornos mentales",
    l == "G"                       ~ "VI Sistema nervioso",
    l == "H"                       ~ "VII-VIII Ojo y oído",
    l == "I"                       ~ "IX Circulatorio",
    l == "J"                       ~ "X Respiratorio",
    l == "K"                       ~ "XI Digestivo",
    l == "L"                       ~ "XII Piel",
    l == "M"                       ~ "XIII Osteomuscular",
    l == "N"                       ~ "XIV Genitourinario",
    l == "O"                       ~ "XV Embarazo y parto",
    l == "P"                       ~ "XVI Perinatal",
    l == "Q"                       ~ "XVII Congénitas",
    l == "R"                       ~ "XVIII Síntomas y hallazgos",
    l %in% c("S", "T")             ~ "XIX Traumatismos",
    l %in% c("V", "W", "X", "Y")   ~ "XX Causas externas",
    l == "Z"                       ~ "XXI Factores de contacto",
    TRUE                           ~ "XXII Códigos especiales"
  )
}

## Tablas de decodificación (documentación SIH/DATASUS)
UF_IBGE <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
             "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
             "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
             "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
             "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
             "52" = "GO", "53" = "DF")
REGION_IBGE <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste",
                 "4" = "Sur", "5" = "Centro-Oeste")
LAB_SEXO <- c("1" = "Masculino", "3" = "Femenino")
LAB_RAZA <- c("01" = "Blanca", "02" = "Negra", "03" = "Parda",
              "04" = "Amarilla", "05" = "Indígena")
LAB_CARINT <- c("01" = "Electiva", "02" = "Urgencia",
                "03" = "Accidente o lesión", "04" = "Accidente o lesión",
                "05" = "Accidente o lesión", "06" = "Accidente o lesión")
LAB_ESPEC <- c("01" = "Quirúrgica", "02" = "Obstétrica", "03" = "Clínica",
               "04" = "Crónicos", "05" = "Psiquiatría", "06" = "Tisiología",
               "07" = "Pediátrica", "08" = "Rehabilitación")
LAB_COMPLEX <- c("01" = "Atención básica", "02" = "Media complejidad",
                 "03" = "Alta complejidad")
LAB_FINANC <- c("04" = "FAEC", "06" = "MAC")
LAB_SALIDA <- c("1" = "Alta", "2" = "Permanencia", "3" = "Transferencia",
                "4" = "Óbito", "5" = "Cierre administrativo")
LAB_NATJUR <- c("1" = "Administración pública", "2" = "Entidad empresarial",
                "3" = "Entidad sin ánimo de lucro", "4" = "Persona física",
                "5" = "Organización internacional")
decodificar <- function(x, tabla, otro = "Otro / sin información") {
  out <- unname(tabla[x])
  out[is.na(out)] <- otro
  out
}

## Gráficos plotly reutilizables
barras_plotly <- function(df, var, titulo, xlab = "", orden = TRUE, color = AZUL) {
  t <- df %>% count(.data[[var]], name = "n")
  if (orden) t <- t %>% arrange(desc(n))
  t[[var]] <- factor(t[[var]], levels = unique(t[[var]]))
  plot_ly(t, x = t[[var]], y = ~n, type = "bar",
          marker = list(color = color),
          hovertemplate = paste0("%{x}<br>Internaciones: %{y:,}<extra></extra>")) %>%
    layout(title = titulo, xaxis = list(title = xlab),
           yaxis = list(title = "Internaciones"))
}
torta_plotly <- function(df, var, titulo) {
  t <- df %>% count(.data[[var]], name = "n")
  plot_ly(t, labels = t[[var]], values = ~n, type = "pie", sort = FALSE,
          marker = list(colors = PALETA[seq_len(nrow(t))],
                        line = list(color = "#ffffff", width = 2)),
          textinfo = "label+percent",
          hovertemplate = "%{label}<br>%{value:,} internaciones<br>%{percent}<extra></extra>") %>%
    layout(title = titulo, showlegend = TRUE)
}
caja_plotly <- function(df, var, titulo, xlab = "") {
  plot_ly(df, x = df[[var]], y = ~VAL_TOT, type = "box",
          marker = list(color = AZUL, size = 3), line = list(color = AZUL),
          fillcolor = "rgba(37,125,224,0.25)", boxpoints = FALSE) %>%
    layout(title = titulo, xaxis = list(title = xlab),
           yaxis = list(title = "VAL_TOT (R$, escala log)", type = "log"))
}

## SHAP: gráficos de dependencia en bloques de 10 (una figura por bloque)
dependencia_bloque <- function(sv, vars, ncol = 2) {
  vars <- vars[!is.na(vars)]
  if (length(vars) == 0) return(invisible(NULL))
  g <- lapply(vars, function(v) {
    sv_dependence(sv, v = v, color_var = NULL, color = AZUL, alpha = 0.35) +
      labs(title = v)
  })
  wrap_plots(g, ncol = ncol)
}
bloques_de_10 <- function(vars) split(vars, ceiling(seq_along(vars) / 10))

## ---- lectura ----
## Se lee todo como texto: así no se pierden ceros a la izquierda en los códigos
## Los archivos de DATASUS vienen en Latin-1 (los textos libres, como
## AUD_JUST o SIS_JUST, tienen tildes del portugués). Se leen sin declarar
## codificación y lo que no sea UTF-8 válido se convierte desde Latin-1.
crudo <- fread(RUTA_DATOS, colClasses = "character", encoding = "unknown",
               showProgress = FALSE)
a_utf8 <- function(x) {
  malo <- !is.na(x) & !validUTF8(x)
  if (any(malo)) x[malo] <- iconv(x[malo], from = "latin1", to = "UTF-8")
  x
}
utf8_corregidos <- sapply(crudo, function(x) sum(!is.na(x) & !validUTF8(x)))
utf8_corregidos <- utf8_corregidos[utf8_corregidos > 0]
crudo[, (names(crudo)) := lapply(.SD, a_utf8)]
dicc  <- fread(RUTA_DICC, encoding = "UTF-8")
n_crudo <- nrow(crudo)
## Filtro por CID de respaldo
crudo <- crudo[substr(DIAG_PRINC, 1, 3) %in% CID_ESTUDIO]
n_cid <- nrow(crudo)

## ---- completitud ----
## Estado del hospital a partir de MUNIC_MOV (2 primeros dígitos IBGE) y
## competencia (ANO_CMPT, MES_CMPT)
completitud <- crudo[, .(
  uf  = unname(UF_IBGE[substr(rellenar(MUNIC_MOV, 6), 1, 2)]),
  competencia = sprintf("%s-%02d", a_chr(ANO_CMPT), as.integer(a_num(MES_CMPT)))
)][, .N, by = .(uf, competencia)]
rejilla <- CJ(uf = sort(unname(UF_IBGE)),
              competencia = sprintf("%d-%02d", rep(ANIOS, each = 12), 1:12))
completitud <- merge(rejilla, completitud, by = c("uf", "competencia"),
                     all.x = TRUE)
completitud[is.na(N), N := 0L]
n_celdas_vacias <- sum(completitud$N == 0)
n_uf_obs  <- uniqueN(completitud[N > 0, uf])
n_mes_obs <- uniqueN(completitud[N > 0, competencia])
fuera_ventana <- completitud[!competencia %in% rejilla$competencia]

## Si existe el registro de la descarga, se revisa también desde ahí
if (file.exists("data/registro_descarga.csv")) {
  registro_descarga <- fread("data/registro_descarga.csv")
  n_archivos_error  <- sum(registro_descarga$estado == "error")
} else {
  registro_descarga <- NULL
  n_archivos_error  <- NA
}

mapa_completitud <- plot_ly(
  completitud, x = ~competencia, y = ~uf, z = ~N, type = "heatmap",
  colors = c("#ffffff", "#9dc8f7", "#257de0", "#0e3d7e"),
  hovertemplate = "%{y} %{x}<br>Internaciones: %{z:,}<extra></extra>") %>%
  layout(title = "Internaciones por estado y mes de competencia",
         xaxis = list(title = "Competencia", tickangle = -45),
         yaxis = list(title = "", autorange = "reversed"))

## ---- completitud_mapa ----
## Mapa de completitud sobre la malla oficial de estados del IBGE, que se
## descarga con el paquete geobr (IPEA). Se guarda una copia local en
## data/procesados para no descargarla en cada corrida.

ruta_malla <- file.path(DIR_PROC, "malla_estados_brasil_2024.rds")
if (file.exists(ruta_malla)) {
  estados_sf <- readRDS(ruta_malla)
} else {
  estados_sf <- geobr::read_state(code_state = "all", year = 2024,
                                  simplified = TRUE, showProgress = FALSE)
  if (is.null(estados_sf)) {
    stop("No fue posible descargar la malla de estados con geobr. ",
         "Revise la conexión y vuelva a correr este bloque.")
  }
  saveRDS(estados_sf, ruta_malla)
}

## geobr puede mezclar POLYGON y MULTIPOLYGON (geometría genérica
## sfc_GEOMETRY), que ggplotly() no sabe dibujar: se lleva todo a MULTIPOLYGON
estados_sf <- sf::st_cast(sf::st_make_valid(estados_sf), "MULTIPOLYGON")

## Sigla del estado: abbrev_state si existe; si no, desde el código IBGE
estados_sf$sigla <- if ("abbrev_state" %in% names(estados_sf)) {
  as.character(estados_sf$abbrev_state)
} else {
  unname(UF_IBGE[as.character(estados_sf$code_state)])
}
estados_sf$nombre <- if ("name_state" %in% names(estados_sf)) {
  as.character(estados_sf$name_state)
} else estados_sf$sigla

resumen_uf <- completitud[, .(meses_con_datos = sum(N > 0),
                              internaciones = sum(N)), by = uf]
mapa_uf <- estados_sf %>%
  left_join(as.data.frame(resumen_uf), by = c("sigla" = "uf")) %>%
  mutate(meses_con_datos = coalesce(meses_con_datos, 0L),
         internaciones   = coalesce(internaciones, 0L),
         texto = paste0("<b>", nombre, " (", sigla, ")</b>",
                        "<br>Meses con internaciones: ", meses_con_datos, " de 24",
                        "<br>Internaciones: ", fmt(internaciones)))
mapa_uf$internaciones_mapa <- na_if(mapa_uf$internaciones, 0L)  # 0 sin color
n_uf_completos <- sum(mapa_uf$meses_con_datos == 24)
uf_sin_datos   <- mapa_uf$sigla[mapa_uf$internaciones == 0]


mapa_sf_plotly <- function(g) {
  ggplotly(g, tooltip = "text") %>%
    style(hoveron = "fills") %>%
    layout(xaxis = list(visible = FALSE), yaxis = list(visible = FALSE))
}
## Meses con datos: escala de un solo tono, de 0 (blanco) a 24 (azul oscuro)
g_mapa_meses <- ggplot(mapa_uf) +
  geom_sf(aes(fill = meses_con_datos, text = texto),
          color = "#ffffff", linewidth = 0.4) +
  scale_fill_gradient(low = "#f2f6fb", high = "#0e3d7e", limits = c(0, 24),
                      breaks = c(0, 6, 12, 18, 24), name = "Meses") +
  labs(title = "Meses de competencia con internaciones G40-G41, por estado") +
  theme_void(base_size = 11)
## Internaciones totales (escala log, para que SP no opaque al resto)
g_mapa_int <- ggplot(mapa_uf) +
  geom_sf(aes(fill = internaciones_mapa, text = texto),
          color = "#ffffff", linewidth = 0.4) +
  scale_fill_gradient(low = "#e3eefb", high = "#0e3d7e", trans = "log10",
                      na.value = "#f2f6fb", labels = function(x) fmt(x),
                      name = "Internaciones") +
  labs(title = "Internaciones G40-G41 por estado del hospital, 2024-2025") +
  theme_void(base_size = 11)
mapa_completitud_meses <- mapa_sf_plotly(g_mapa_meses)
mapa_completitud_int   <- mapa_sf_plotly(g_mapa_int)

## ---- calidad_columnas ----
calidad <- tibble(variable = names(crudo)) %>%
  mutate(
    pct_vacio = sapply(crudo, function(x) 100 * mean(is.na(a_chr(x)))),
    pct_cero  = sapply(crudo, function(x) {
      v <- a_chr(x); 100 * mean(!is.na(v) & grepl("^0+([.,]0+)?$", v))
    }),
    n_distintos = sapply(crudo, function(x) uniqueN(a_chr(x), na.rm = TRUE))
  ) %>%
  left_join(dicc %>% select(variable, grupo, descripcion), by = "variable")

IDENTIFICADORES <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "NASC",
                     "SEQUENCIA", "REMESSA", "GESTOR_CPF", "CPF_AUT",
                     "AUD_JUST", "SIS_JUST", "INSC_PN", "SEQ_AIH5",
                     "GESTOR_DT", "NUM_PROC")
PROXIES_CANDIDATAS <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                        "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                        "TOT_PT_SP", "QT_DIARIAS", "DIAR_ACOM")
NO_APLICA <- c("NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2", "GESTRISCO",
               "IND_VDRL", "CID_NOTIF", "CBOR", "CNAER", "VINCPREV", "ETNIA",
               "HOMONIMO", "NACIONAL")
GESTION <- c("UF_ZI", "ANO_CMPT", "MES_CMPT", "GESTOR_COD", "GESTOR_TP",
             "RUBRICA", "FONTE_ORC", "year", "month", "uf_source")

calidad <- calidad %>%
  mutate(decision = case_when(
    variable == "VAL_TOT"                    ~ "Variable objetivo",
    pct_vacio + pct_cero >= 99.5 | n_distintos <= 1 ~ "Eliminar: vacía o constante",
    variable %in% IDENTIFICADORES            ~ "Eliminar: identificador",
    variable %in% PROXIES_CANDIDATAS         ~ "Evaluar: posible proxy del costo",
    variable %in% NO_APLICA                  ~ "Eliminar: no aplica o casi vacía para epilepsia",
    variable %in% GESTION                    ~ "Eliminar: gestión o procesamiento",
    grepl("descontinuado", descripcion)      ~ "Eliminar: campo descontinuado",
    TRUE                                     ~ "Conservar o transformar"
  ))
resumen_calidad <- calidad %>% count(decision, name = "Variables")

## ---- limpieza ----
dt <- copy(crudo)
## 1. Tipos: códigos con su ancho, valores numéricos y fechas
dt[, `:=`(
  N_AIH      = a_chr(N_AIH),
  IDENT      = a_chr(IDENT),
  DIAG_PRINC = a_chr(DIAG_PRINC),
  MUNIC_RES  = rellenar(MUNIC_RES, 6),
  MUNIC_MOV  = rellenar(MUNIC_MOV, 6),
  CNES       = rellenar(CNES, 7),
  PROC_REA   = rellenar(PROC_REA, 10),
  PROC_SOLIC = rellenar(PROC_SOLIC, 10),
  ESPEC      = rellenar(ESPEC, 2),
  CAR_INT    = rellenar(CAR_INT, 2),
  RACA_COR   = rellenar(RACA_COR, 2),
  COMPLEX    = rellenar(COMPLEX, 2),
  FINANC     = rellenar(FINANC, 2),
  MARCA_UTI  = rellenar(MARCA_UTI, 2),
  COBRANCA   = rellenar(COBRANCA, 2),
  NAT_JUR    = a_chr(NAT_JUR),
  GESTAO     = a_chr(GESTAO),
  SEXO       = a_chr(SEXO),
  COD_IDADE  = a_chr(COD_IDADE),
  DT_INTER_d = a_fecha(DT_INTER),
  DT_SAIDA_d = a_fecha(DT_SAIDA),
  NASC_d     = a_fecha(NASC)
)]
cols_num <- intersect(c("VAL_TOT", "IDADE", "DIAS_PERM", "UTI_MES_TO",
                        "UTI_INT_TO", "MORTE", PROXIES_CANDIDATAS), names(dt))
dt[, (cols_num) := lapply(.SD, a_num), .SDcols = cols_num]

## 2. Registros repetidos
n_antes_dup  <- nrow(dt)
dt <- unique(dt)                                  # duplicados exactos
n_dup_exactos <- n_antes_dup - nrow(dt)
dt[, n_reg := .N, by = N_AIH]
tabla_repetidos <- dt[n_reg > 1, .(registros = .N,
                                   combinacion_IDENT = paste(sort(unique(IDENT)), collapse = "+")),
                      by = N_AIH][, .N, by = .(combinacion_IDENT)][order(-N)]
n_aih_repetidas <- uniqueN(dt[n_reg > 1, N_AIH])

## Una internación = una AIH: se suman los valores y los días de UCI de todos
## sus registros (p. ej. AIH de larga permanencia, IDENT 5) y se toman las
## características del registro principal (IDENT 1) o del más antiguo.
cols_suma <- intersect(c("VAL_TOT", "UTI_MES_TO", "UTI_INT_TO",
                         PROXIES_CANDIDATAS), names(dt))
sumas  <- dt[, lapply(.SD, sum, na.rm = TRUE), by = N_AIH, .SDcols = cols_suma]
fechas <- dt[, .(DT_INTER_d = min_fecha(DT_INTER_d),
                 DT_SAIDA_d = max_fecha(DT_SAIDA_d),
                 DIAS_PERM  = sum(DIAS_PERM, na.rm = TRUE),
                 n_registros = .N), by = N_AIH]
dt[, orden_ident := fifelse(IDENT == "1", 0L, 1L, na = 1L)]
setorder(dt, N_AIH, orden_ident, DT_INTER_d)
primero <- dt[!duplicated(N_AIH)]
primero[, c(cols_suma, "DT_INTER_d", "DT_SAIDA_d", "DIAS_PERM", "n_reg",
            "orden_ident") := NULL]
dt <- merge(merge(primero, sumas, by = "N_AIH"), fechas, by = "N_AIH")
n_internaciones <- nrow(dt)

## 3. Edad en años (IDADE + COD_IDADE) y contraste con la fecha de nacimiento
dt[, cod_edad := as.integer(a_num(COD_IDADE))]
dt[, edad := fcase(
  cod_edad == 1L, IDADE / (24 * 365.25),
  cod_edad == 2L, IDADE / 365.25,
  cod_edad == 3L, IDADE / 12,
  cod_edad == 4L, IDADE,
  cod_edad == 5L, 100 + IDADE,
  default = NA_real_)]
dt[, edad_nasc := as.numeric(DT_INTER_d - NASC_d) / 365.25]
dif_edad <- dt[!is.na(edad) & !is.na(edad_nasc), abs(edad - edad_nasc)]
pct_edad_coherente <- 100 * mean(dif_edad <= 1)
dt[is.na(edad) & !is.na(edad_nasc) & edad_nasc >= 0 & edad_nasc < 120,
   edad := edad_nasc]
dt[edad < 0 | edad > 120, edad := NA]

## 4. Fechas: duración calculada contra DIAS_PERM
dt[, dias := as.numeric(DT_SAIDA_d - DT_INTER_d)]
n_fecha_faltante <- dt[is.na(dias), .N]
n_dias_negativos <- dt[dias < 0, .N]
pct_dias_coincide <- dt[!is.na(dias), 100 * mean(dias == DIAS_PERM)]
pct_dias_difiere_1 <- dt[!is.na(dias), 100 * mean(abs(dias - DIAS_PERM) <= 1)]
n_inter_fuera <- dt[!is.na(DT_INTER_d) & !year(DT_INTER_d) %in% ANIOS, .N]

## 5. Exclusiones
##    a) costo nulo y duración calculada menor a 1 día (criterio del estudio)
##    b) fechas faltantes o salida anterior a la internación
excl_costo_cero <- dt[VAL_TOT == 0 & !is.na(dias) & dias < 1, .N]
excl_fechas     <- dt[is.na(dias) | dias < 0, .N]
dt <- dt[!(VAL_TOT == 0 & !is.na(dias) & dias < 1)]
dt <- dt[!is.na(dias) & dias >= 0]
dt <- dt[!is.na(VAL_TOT)]
n_final <- nrow(dt)
n_costo_cero_restante <- dt[VAL_TOT == 0, .N]
n_edad_na <- sum(is.na(dt$edad))

tabla_flujo <- tibble(
  Paso = c("Registros descargados (G40-G41)",
           "Duplicados exactos eliminados",
           "Internaciones (AIH únicas) tras consolidar registros",
           "Excluidas: VAL_TOT = 0 y duración < 1 día",
           "Excluidas: fechas faltantes o incoherentes",
           "Población de estudio"),
  Registros = c(n_cid, n_dup_exactos, n_internaciones,
                excl_costo_cero, excl_fechas, n_final))

## 6. Valores extremos de VAL_TOT (se marcan, no se eliminan)
q_costo <- quantile(dt$VAL_TOT, c(0.25, 0.5, 0.75, 0.99, 0.999))
lim_iqr <- q_costo[3] + 3 * (q_costo[3] - q_costo[1])
n_extremos <- dt[VAL_TOT > lim_iqr, .N]
pct_costo_extremos <- 100 * dt[VAL_TOT > lim_iqr, sum(VAL_TOT)] / sum(dt$VAL_TOT)

## ---- variables ----
proc_principal <- function(x) substr(x, 1, 6)  # grupo+subgrupo+forma SIGTAP
dt[, `:=`(
  y_log        = log(pmax(VAL_TOT, 1)),     # costo nulo -> 1, evita log(0)
  sexo         = decodificar(SEXO, LAB_SEXO, "Ignorado"),
  raza         = decodificar(RACA_COR, LAB_RAZA, "Sin información"),
  uf           = decodificar(substr(MUNIC_MOV, 1, 2), UF_IBGE, NA),
  region       = decodificar(substr(MUNIC_MOV, 1, 1), REGION_IBGE, NA),
  anio_inter   = year(DT_INTER_d),
  mes_inter    = month(DT_INTER_d),
  dia_semana   = c("Dom", "Lun", "Mar", "Mié", "Jue", "Vie", "Sáb")[wday(DT_INTER_d)],
  fin_semana   = as.integer(wday(DT_INTER_d) %in% c(1, 7)),
  car_int      = decodificar(CAR_INT, LAB_CARINT),
  espec        = decodificar(ESPEC, LAB_ESPEC, "Hospital día u otras"),
  complejidad  = decodificar(COMPLEX, LAB_COMPLEX),
  financ       = decodificar(FINANC, LAB_FINANC),
  salida       = decodificar(substr(COBRANCA, 1, 1), LAB_SALIDA),
  muerte       = as.integer(MORTE == 1),
  nat_jur      = decodificar(substr(NAT_JUR, 1, 1), LAB_NATJUR),
  gestion      = paste0("Gestión ", fifelse(is.na(GESTAO), "NA", GESTAO)),
  cid4         = DIAG_PRINC,
  estado_mal_epileptico = as.integer(substr(DIAG_PRINC, 1, 3) == "G41"),
  dias_uci     = fifelse(is.na(UTI_MES_TO), 0, UTI_MES_TO),
  dias_uci_int = fifelse(is.na(UTI_INT_TO), 0, UTI_INT_TO),
  tipo_uci     = fifelse(is.na(MARCA_UTI) | MARCA_UTI %in% c("00", "99"),
                         "Sin UCI", paste0("UCI ", MARCA_UTI)),
  fuera_municipio = as.integer(MUNIC_RES != MUNIC_MOV),
  proc_rea     = PROC_REA,
  proc_grupo   = proc_principal(PROC_REA),
  proc_cambia  = as.integer(PROC_SOLIC != PROC_REA)
)]
dt[, uso_uci := as.integer(dias_uci > 0)]
dt[, log_dias := log1p(dias)]
dt[, grupo_edad := cut(edad, c(-Inf, 1, 5, 15, 30, 45, 60, 75, Inf), right = FALSE,
                       labels = c("<1", "1-4", "5-14", "15-29", "30-44",
                                  "45-59", "60-74", "75+"))]
dt[, desenlace := fcase(muerte == 1 | salida == "Óbito", "Óbito",
                        salida == "Transferencia", "Transferencia",
                        salida == "Alta", "Alta",
                        default = "Otro")]

## Diagnósticos secundarios
cols_dsec <- intersect(paste0("DIAGSEC", 1:9), names(dt))
valido_cid <- function(x) !is.na(x) & grepl("^[A-Z][0-9]{2}", x)
if (length(cols_dsec) > 0) {
  dt[, n_diagsec := Reduce(`+`, lapply(.SD, function(x) as.integer(valido_cid(a_chr(x))))),
     .SDcols = cols_dsec]
  dt[, cap_diagsec := capitulo_cid(a_chr(get(cols_dsec[1])))]
} else {
  dt[, `:=`(n_diagsec = 0L, cap_diagsec = NA_character_)]
}
if ("DIAG_SECUN" %in% names(dt)) {
  dt[n_diagsec == 0 & valido_cid(a_chr(DIAG_SECUN)),
     `:=`(n_diagsec = 1L, cap_diagsec = capitulo_cid(a_chr(DIAG_SECUN)))]
}
dt[, tiene_diagsec := as.integer(n_diagsec > 0)]
dt[is.na(cap_diagsec), cap_diagsec := "Sin diagnóstico secundario"]

## ---- particion ----
## Partición entrenamiento/prueba estratificada por deciles del costo.
## Todo lo que aprende de los datos (codificaciones, selección, ajustes) se
## calcula SOLO con entrenamiento.
n_hospitales <- uniqueN(dt$CNES)
dt[, id := .I]
dt[, estrato := cut(rank(VAL_TOT, ties.method = "first"), 10, labels = FALSE)]
id_prueba <- dt[, .(id = sample(id, round(PROP_PRUEBA * .N))), by = estrato]$id
dt[, conjunto := fifelse(id %in% id_prueba, "prueba", "entrenamiento")]
tr <- dt[conjunto == "entrenamiento"]
te <- dt[conjunto == "prueba"]

## Agrupación de categorías raras con base en entrenamiento
agrupar_raras <- function(x_tr, x_te, min_n = 30, otro = "Otros") {
  frec <- table(x_tr)
  keep <- names(frec)[frec >= min_n]
  f <- function(x) { x <- as.character(x); x[is.na(x) | !x %in% keep] <- otro; x }
  list(tr = f(x_tr), te = f(x_te))
}
for (v in c("proc_rea", "proc_grupo", "cid4", "tipo_uci", "cap_diagsec",
            "espec", "uf", "financ", "complejidad", "nat_jur", "gestion")) {
  a <- agrupar_raras(tr[[v]], te[[v]])
  set(tr, j = v, value = a$tr); set(te, j = v, value = a$te)
}

## Hospital (CNES): codificación por la media de log-costo fuera de pliegue
## (out-of-fold) en entrenamiento, con suavizamiento hacia la media global.
codif_objetivo <- function(clave_tr, y_tr, clave_te, k = 5, m = 20) {
  media_g <- mean(y_tr)
  suav <- function(cl, y) {
    d <- data.table(cl, y)[, .(s = sum(y), n = .N), by = cl]
    d[, te := (s + m * media_g) / (n + m)]
    d
  }
  pliegue <- sample(rep(seq_len(k), length.out = length(y_tr)))
  oof <- numeric(length(y_tr))
  for (f in seq_len(k)) {
    d <- suav(clave_tr[pliegue != f], y_tr[pliegue != f])
    oof[pliegue == f] <- d$te[match(clave_tr[pliegue == f], d$cl)]
  }
  oof[is.na(oof)] <- media_g
  d <- suav(clave_tr, y_tr)
  te <- d$te[match(clave_te, d$cl)]
  te[is.na(te)] <- media_g
  list(tr = oof, te = te)
}
cod_h <- codif_objetivo(tr$CNES, tr$y_log, te$CNES)
tr[, hosp_costo := cod_h$tr]; te[, hosp_costo := cod_h$te]
vol <- tr[, .N, by = CNES]
tr[, hosp_volumen := log1p(vol$N[match(CNES, vol$CNES)])]
te[, hosp_volumen := log1p(fcoalesce(vol$N[match(CNES, vol$CNES)], 0L))]

## Conjunto de variables candidatas (sin proxies)
## (muerte, fin_semana, estado_mal_epileptico y region quedan por fuera porque
## son combinaciones exactas de desenlace, dia_semana, cid4 y uf)
VARS_NUM <- c("edad", "log_dias", "dias_uci", "dias_uci_int", "mes_inter",
              "fuera_municipio", "proc_cambia", "n_diagsec", "hosp_costo",
              "hosp_volumen")
VARS_CAT <- c("sexo", "raza", "uf", "car_int", "espec", "complejidad",
              "financ", "proc_rea", "cid4", "tipo_uci", "cap_diagsec",
              "nat_jur", "gestion", "desenlace", "dia_semana")
## Se descartan las que quedaron constantes en entrenamiento
VARS_NUM <- VARS_NUM[sapply(VARS_NUM, function(v) uniqueN(tr[[v]]) > 1)]
VARS_CAT <- VARS_CAT[sapply(VARS_CAT, function(v) uniqueN(tr[[v]]) > 1)]
for (v in VARS_CAT) {
  niv <- names(sort(table(tr[[v]]), decreasing = TRUE))
  set(tr, j = v, value = factor(tr[[v]], levels = niv))
  x_te <- as.character(te[[v]])
  x_te[is.na(x_te) | !x_te %in% niv] <- niv[1]   # nivel no visto -> el más frecuente
  set(te, j = v, value = factor(x_te, levels = niv))
}
## Imputación simple de edad (mediana de entrenamiento)
med_edad <- median(tr$edad, na.rm = TRUE)
tr[is.na(edad), edad := med_edad]; te[is.na(edad), edad := med_edad]

## ---- desc_tiempo ----
g_anio <- barras_plotly(dt %>% mutate(anio = factor(anio_inter)), "anio",
                        "Internaciones por año de internación", "Año", orden = FALSE)
g_mes <- dt %>%
  mutate(mes = format(DT_INTER_d, "%Y-%m")) %>%
  filter(year(DT_INTER_d) %in% ANIOS) %>%
  count(mes) %>%
  plot_ly(x = ~mes, y = ~n, type = "scatter", mode = "lines+markers",
          line = list(color = AZUL, width = 2), marker = list(color = AZUL, size = 8),
          hovertemplate = "%{x}<br>Internaciones: %{y:,}<extra></extra>") %>%
  layout(title = "Internaciones por mes de internación",
         xaxis = list(title = "Mes", tickangle = -45),
         yaxis = list(title = "Internaciones", rangemode = "tozero"))

## ---- desc_geografia ----
g_region <- barras_plotly(dt, "region", "Internaciones por región", "Región")
g_uf <- barras_plotly(dt, "uf", "Internaciones por estado (UF del hospital)", "UF")

## ---- mapa_costo_uf ----
## Costo medio por estado sobre la malla de Brasil, con la población de estudio
## ya limpia (una fila por AIH). Se agrega como un valor más del shapefile.
costo_uf <- dt[!is.na(uf), .(n_costo = .N,
                             costo_medio = mean(VAL_TOT),
                             costo_mediano = median(VAL_TOT),
                             costo_total_mill = sum(VAL_TOT) / 1e6), by = uf]
mapa_uf <- mapa_uf %>%
  select(-any_of(c("n_costo", "costo_medio", "costo_mediano", "costo_total_mill"))) %>%
  left_join(as.data.frame(costo_uf), by = c("sigla" = "uf")) %>%
  mutate(texto_costo = if_else(
    is.na(costo_medio),
    paste0("<b>", nombre, " (", sigla, ")</b><br>Sin internaciones en la población de estudio"),
    paste0("<b>", nombre, " (", sigla, ")</b>",
           "<br>Costo medio: R$ ", fmt(costo_medio, 2),
           "<br>Costo mediano: R$ ", fmt(costo_mediano, 2),
           "<br>Internaciones: ", fmt(n_costo),
           "<br>Costo total: R$ ", fmt(costo_total_mill, 2), " millones")))
uf_costo_max <- costo_uf[which.max(costo_medio)]
uf_costo_min <- costo_uf[which.min(costo_medio)]
g_mapa_costo <- ggplot(mapa_uf) +
  geom_sf(aes(fill = costo_medio, text = texto_costo),
          color = "#ffffff", linewidth = 0.4) +
  scale_fill_gradient(low = "#e3eefb", high = "#0e3d7e", na.value = "#f2f6fb",
                      labels = function(x) paste0("R$ ", fmt(x)),
                      name = "Costo medio") +
  labs(title = "Costo medio de una internación por epilepsia, por estado del hospital") +
  theme_void(base_size = 11)
mapa_costo_uf <- mapa_sf_plotly(g_mapa_costo)

## ---- desc_costo ----
resumen_costo <- dt %>% summarise(
  n = n(), Media = mean(VAL_TOT), Mediana = median(VAL_TOT),
  `Desv. estándar` = sd(VAL_TOT), `Coef. variación` = sd(VAL_TOT) / mean(VAL_TOT),
  Mínimo = min(VAL_TOT), P25 = quantile(VAL_TOT, .25), P75 = quantile(VAL_TOT, .75),
  P99 = quantile(VAL_TOT, .99), Máximo = max(VAL_TOT),
  Asimetría = mean((VAL_TOT - mean(VAL_TOT))^3) / sd(VAL_TOT)^3,
  Curtosis = mean((VAL_TOT - mean(VAL_TOT))^4) / sd(VAL_TOT)^4)
costo_total_mill <- sum(dt$VAL_TOT) / 1e6

g_hist <- plot_ly(dt, x = ~VAL_TOT, type = "histogram", nbinsx = 80,
                  marker = list(color = AZUL, line = list(color = "#ffffff", width = 1)),
                  hovertemplate = "R$ %{x}<br>Internaciones: %{y:,}<extra></extra>") %>%
  layout(title = "Distribución de VAL_TOT", xaxis = list(title = "VAL_TOT (R$)"),
         yaxis = list(title = "Internaciones"))
g_hist_log <- plot_ly(dt, x = ~y_log, type = "histogram", nbinsx = 60,
                      marker = list(color = AZUL, line = list(color = "#ffffff", width = 1)),
                      hovertemplate = "log(R$) %{x}<br>Internaciones: %{y:,}<extra></extra>") %>%
  layout(title = "Distribución de log(VAL_TOT)", xaxis = list(title = "log(VAL_TOT)"),
         yaxis = list(title = "Internaciones"))

## Tortas de nulidad: días de internación y costo
g_torta_dias <- torta_plotly(
  dt %>% mutate(dias_cat = case_when(dias == 0 ~ "0 días (misma fecha)",
                                     dias == 1 ~ "1 día",
                                     TRUE      ~ "2 o más días")),
  "dias_cat", "Duración calculada (DT_SAIDA - DT_INTER)")
g_torta_perm <- torta_plotly(
  dt %>% mutate(perm_cat = if_else(is.na(DIAS_PERM) | DIAS_PERM == 0,
                                   "DIAS_PERM nulo o cero", "DIAS_PERM > 0")),
  "perm_cat", "Nulidad de DIAS_PERM")
g_torta_costo <- torta_plotly(
  dt %>% mutate(costo_cat = if_else(VAL_TOT == 0, "VAL_TOT = 0", "VAL_TOT > 0")),
  "costo_cat", "Internaciones con costo nulo")

## ---- desc_paciente ----
g_sexo  <- torta_plotly(dt, "sexo", "Sexo")
g_raza  <- barras_plotly(dt, "raza", "Raza o color", "")
g_edad  <- plot_ly(dt, x = ~edad, type = "histogram", nbinsx = 50,
                   marker = list(color = AZUL, line = list(color = "#ffffff", width = 1)),
                   hovertemplate = "Edad %{x}<br>Internaciones: %{y:,}<extra></extra>") %>%
  layout(title = "Edad en años", xaxis = list(title = "Edad (años)"),
         yaxis = list(title = "Internaciones"))
g_carint <- torta_plotly(dt, "car_int", "Carácter de la internación")
g_espec  <- barras_plotly(dt, "espec", "Especialidad de la cama", "")

## ---- desc_costo_grupos ----
g_c_uf     <- caja_plotly(dt %>% mutate(uf = fct_reorder(uf, VAL_TOT, median)),
                          "uf", "Costo por estado", "UF")
g_c_uci    <- caja_plotly(dt %>% mutate(uci = if_else(uso_uci == 1, "Con UCI", "Sin UCI")),
                          "uci", "Costo según uso de UCI")
g_c_des    <- caja_plotly(dt, "desenlace", "Costo según desenlace")
g_c_cid    <- caja_plotly(dt %>% mutate(cid = if_else(estado_mal_epileptico == 1,
                                                      "G41 Estado de mal epiléptico",
                                                      "G40 Epilepsia")),
                          "cid", "Costo según subgrupo CID")
muestra_disp <- dt[sample(.N, min(.N, 8000))]
g_c_dias <- plot_ly(muestra_disp, x = ~dias + 0.5, y = ~VAL_TOT, type = "scattergl",
                    mode = "markers",
                    marker = list(color = AZUL, size = 5, opacity = 0.35),
                    hovertemplate = "Días: %{customdata}<br>R$ %{y:,.0f}<extra></extra>",
                    customdata = ~dias) %>%
  layout(title = "Costo frente a días de permanencia (muestra de 8.000)",
         xaxis = list(title = "Días + 0,5 (escala log)", type = "log"),
         yaxis = list(title = "VAL_TOT (R$, escala log)", type = "log"))
top_hosp <- dt[, .(n = .N, mediana = median(VAL_TOT), total = sum(VAL_TOT)),
               by = .(CNES, uf)][order(-total)] |> head(15)
g_c_hosp <- plot_ly(top_hosp, x = ~reorder(paste(CNES, uf), total), y = ~total / 1e3,
                    type = "bar", marker = list(color = AZUL),
                    hovertemplate = "CNES %{x}<br>R$ %{y:,.0f} mil<extra></extra>") %>%
  layout(title = "Los 15 hospitales con mayor costo total",
         xaxis = list(title = "CNES y UF", tickangle = -45),
         yaxis = list(title = "Costo total (miles de R$)"))
cuota_top15 <- 100 * sum(top_hosp$total) / sum(dt$VAL_TOT)

## ---- desc_faltantes ----
faltantes <- tibble(
  variable = c("edad", "raza", "sexo", "DIAGSEC1", "PROC_SOLIC", "MARCA_UTI",
               "CNES", "MUNIC_RES"),
  pct = c(100 * mean(is.na(dt$edad)),
          100 * mean(dt$raza == "Sin información"),
          100 * mean(dt$sexo == "Ignorado"),
          100 * mean(dt$n_diagsec == 0),
          100 * mean(is.na(dt$PROC_SOLIC)),
          100 * mean(is.na(dt$MARCA_UTI)),
          100 * mean(is.na(dt$CNES)),
          100 * mean(is.na(dt$MUNIC_RES))))
g_falt_cols <- calidad %>%
  filter(pct_vacio > 0) %>%
  arrange(pct_vacio) %>%
  mutate(variable = factor(variable, levels = variable)) %>%
  plot_ly(x = ~pct_vacio, y = ~variable, type = "bar", orientation = "h",
          marker = list(color = AZUL),
          hovertemplate = "%{y}: %{x:.1f}% vacío<extra></extra>") %>%
  layout(title = "Porcentaje de valores vacíos por columna (base descargada)",
         xaxis = list(title = "% vacío", range = c(0, 100)),
         yaxis = list(title = "", tickfont = list(size = 9)), height = 1100)
g_falt_mod <- faltantes %>% arrange(pct) %>%
  mutate(variable = factor(variable, levels = variable)) %>%
  plot_ly(x = ~pct, y = ~variable, type = "bar", orientation = "h",
          marker = list(color = AZUL),
          hovertemplate = "%{y}: %{x:.2f}%<extra></extra>") %>%
  layout(title = "Faltantes o sin información en variables del modelo",
         xaxis = list(title = "%"), yaxis = list(title = ""))

## ---- shap_lm ----
## Modelo de regresión normal sobre log(costo). Para un modelo lineal, los
## valores SHAP (intervencionales, con el entrenamiento como fondo) son
## exactamente los términos centrados beta_j * (x_j - media(x_j)), que entrega
## predict(type = "terms"); para factores se suma por variable.
shap_lineal <- function(modelo, datos, vars) {
  S <- predict(modelo, newdata = datos, type = "terms")
  base <- attr(S, "constant")
  S <- as.matrix(S)[, vars, drop = FALSE]
  shapviz(S, X = as.data.frame(datos)[, vars, drop = FALSE], baseline = base)
}
VARS_LM <- c(VARS_NUM, VARS_CAT)
f_lm <- reformulate(VARS_LM, response = "y_log")
lm_simple <- lm(f_lm, data = tr)
pred_lm_te <- exp(predict(lm_simple, newdata = te))
n_coef_alias <- sum(is.na(coef(lm_simple)))   # coeficientes no estimables
idx_shap <- sample(nrow(te), min(N_SHAP, nrow(te)))
sv_lm <- shap_lineal(lm_simple, te[idx_shap], VARS_LM)
imp_lm <- sort(colMeans(abs(get_shap_values(sv_lm))), decreasing = TRUE)
part_lm <- imp_lm / sum(imp_lm)
orden_lm <- names(imp_lm)
r2_lm <- summary(lm_simple)$r.squared
wape_lm <- wape(te$VAL_TOT, pred_lm_te)

## ---- shap_lm_global ----
sv_importance(sv_lm, kind = "bar", fill = AZUL, max_display = 20) +
  labs(title = "Regresión log-normal: importancia global (media |SHAP|, escala log)")

## ---- shap_lm_beeswarm ----
sv_importance(sv_lm, kind = "beeswarm", max_display = 20) +
  labs(title = "Regresión log-normal: beeswarm")

## ---- shap_lm_dep_1 ----
bl_lm <- bloques_de_10(orden_lm)
dependencia_bloque(sv_lm, bl_lm[[1]])

## ---- shap_lm_dep_2 ----
if (length(bl_lm) >= 2) dependencia_bloque(sv_lm, bl_lm[[2]])

## ---- shap_lm_dep_3 ----
if (length(bl_lm) >= 3) dependencia_bloque(sv_lm, bl_lm[[3]])

## ---- proxies ----
prox <- intersect(PROXIES_CANDIDATAS, names(tr))
prox <- prox[sapply(prox, function(v) sum(tr[[v]] != 0, na.rm = TRUE) > 0)]

## a) Relación exacta: suma de componentes y conversión a dólares
comp <- intersect(c("VAL_SH", "VAL_SP"), prox)
pct_suma_exacta <- if (length(comp) == 2) {
  100 * mean(abs(tr$VAL_SH + tr$VAL_SP - tr$VAL_TOT) < 0.01)
} else NA
comp_fed <- intersect(c("VAL_SH", "VAL_SP", "VAL_SH_FED", "VAL_SP_FED",
                        "VAL_SH_GES", "VAL_SP_GES"), prox)
pct_suma_exacta_fed <- if (length(comp_fed) > 0) {
  100 * mean(abs(rowSums(as.matrix(tr[, ..comp_fed]), na.rm = TRUE) - tr$VAL_TOT) < 0.01)
} else NA
tasa_usd <- if ("US_TOT" %in% prox) tr[VAL_TOT > 0 & US_TOT > 0, VAL_TOT / US_TOT] else NA
cv_tasa <- if (length(tasa_usd) > 1) sd(tasa_usd) / mean(tasa_usd) else NA

## b) Correlación de Spearman con VAL_TOT y con días (para cantidades)
evid <- tibble(variable = prox) %>%
  rowwise() %>%
  mutate(
    `Spearman con VAL_TOT` = cor(tr[[variable]], tr$VAL_TOT, method = "spearman",
                                 use = "complete.obs"),
    `Spearman con días` = cor(tr[[variable]], tr$dias, method = "spearman",
                              use = "complete.obs"),
    `% filas ≠ 0` = 100 * mean(tr[[variable]] != 0, na.rm = TRUE)
  ) %>% ungroup()

## c) Modelo con y sin cada proxy (misma regresión log-normal + la proxy)
wape_sin <- wape_lm
evid$`WAPE con la proxy (%)` <- sapply(prox, function(v) {
  f <- update(f_lm, as.formula(paste0(". ~ . + log1p(", v, ")")))
  m <- lm(f, data = tr)
  wape(te$VAL_TOT, exp(predict(m, newdata = te)))
})
evid$`WAPE sin proxies (%)` <- wape_sin

## d) Peso en SHAP de las proxies en un modelo que las incluye todas
tr_p <- copy(tr); te_p <- copy(te)
for (v in prox) {
  set(tr_p, j = paste0("lp_", v), value = log1p(pmax(tr_p[[v]], 0)))
  set(te_p, j = paste0("lp_", v), value = log1p(pmax(te_p[[v]], 0)))
}
VARS_LM_P <- c(VARS_LM, paste0("lp_", prox))
lm_proxy <- lm(reformulate(VARS_LM_P, response = "y_log"), data = tr_p)
VARS_LM_P <- intersect(VARS_LM_P, attr(terms(lm_proxy), "term.labels"))
sv_lm_p <- shap_lineal(lm_proxy, te_p[idx_shap], VARS_LM_P)
imp_p <- colMeans(abs(get_shap_values(sv_lm_p)))
part_proxy_shap <- 100 * sum(imp_p[grepl("^lp_", names(imp_p))]) / sum(imp_p)
wape_con_todas <- wape(te$VAL_TOT, exp(predict(lm_proxy, newdata = te_p)))
evid$`% de |SHAP| (modelo con todas)` <- sapply(prox, function(v) {
  k <- paste0("lp_", v)
  if (k %in% names(imp_p)) 100 * imp_p[[k]] / sum(imp_p) else NA
})

## Decisión: todas se eliminan; son valores monetarios que componen o
## re-expresan VAL_TOT, o cantidades facturadas (diarias pagadas).
evid$Decisión <- "Eliminar"
tabla_proxies <- evid

## e) PROC_REA frente a PROC_SOLIC: procedimiento realizado vs. solicitado
f_solic <- update(f_lm, . ~ . - proc_rea + proc_solic)
a_sol <- agrupar_raras(tr$PROC_SOLIC, te$PROC_SOLIC)
niv_sol <- union(names(sort(table(a_sol$tr), decreasing = TRUE)), "Otros")
tr[, proc_solic := factor(a_sol$tr, levels = niv_sol)]
te[, proc_solic := factor(a_sol$te, levels = niv_sol)]
lm_solic <- lm(f_solic, data = tr)
wape_solic <- wape(te$VAL_TOT, exp(predict(lm_solic, newdata = te)))

## ---- proxies_grafico ----
sv_importance(sv_lm_p, kind = "bar", fill = AZUL, max_display = 15) +
  labs(title = "Regresión log-normal con proxies: media |SHAP|")

## ---- seleccion ----
## Selección de variables: se conservan las que aportan al menos UMBRAL_SEL de
## la suma de |SHAP| en la regresión log-normal sin proxies.
tabla_sel <- tibble(variable = names(part_lm), participacion = 100 * part_lm) %>%
  mutate(seleccionada = participacion >= 100 * UMBRAL_SEL)
VARS_SEL <- tabla_sel$variable[tabla_sel$seleccionada]
VARS_SEL_NUM <- intersect(VARS_SEL, VARS_NUM)
VARS_SEL_CAT <- intersect(VARS_SEL, VARS_CAT)

## ---- gamlss_ajuste ----
## Modelo GAMLSS sobre log(costo) con distribución Johnson SU (JSU):
## mu con suavizadores P-spline para las numéricas, sigma con las 4 variables
## más importantes, nu (asimetría) y tau (curtosis) constantes.
## Las variables binarias o de pocos valores entran lineales.
pocos_valores <- sapply(VARS_SEL_NUM, function(v) uniqueN(tr[[v]]) <= 10)
term_mu <- c(ifelse(pocos_valores, VARS_SEL_NUM, paste0("pb(", VARS_SEL_NUM, ")")),
             VARS_SEL_CAT)
term_sigma <- head(intersect(orden_lm, VARS_SEL), 4)
f_mu    <- reformulate(term_mu, response = "y_log")
f_sigma <- reformulate(term_sigma)
datos_g <- as.data.frame(tr[, c("y_log", VARS_SEL), with = FALSE])
datos_g_te <- as.data.frame(te[, VARS_SEL, with = FALSE])

ctrl <- gamlss.control(n.cyc = 200, trace = F)

# se toma una muestra de datos para que funcione el modelo, toma demasiado tiempo.
train = sample(1:nrow(datos_g), replace = F, size = 5000)

## El modelo heterocedástico es necesario pero no convergió.
# g_jsu <- gamlss(f_mu, sigma.formula = ~1, family = JSU(), data = datos_g[train,], method = RS(), control = ctrl)
# g_no <- gamlss(f_mu, sigma.formula = f_sigma, family = NO(), data = datos_g[train,],method = mixed(10, 200), control = ctrl)

# save(g_jsu, file = "Modelo JSU Homocedastico.RData")
# save(g_no, file = "Modelo Normal.RData")

## Referencia: el mismo predictor con distribución normal (regresión log-normal)

load("Modelo JSU Homocedastico.RData")
load("Modelo Normal.RData")

tabla_gaic <- tibble(
  Modelo = c("GAMLSS normal (NO)", "GAMLSS Johnson SU (JSU)"),
  `Grados de libertad` = c(g_no$df.fit, g_jsu$df.fit),
  `Deviance global` = c(deviance(g_no), deviance(g_jsu)),
  AIC = c(GAIC(g_no, k = 2), GAIC(g_jsu, k = 2)),
  BIC = c(GAIC(g_no, k = log(nrow(datos_g))), GAIC(g_jsu, k = log(nrow(datos_g)))))

## Predicción: la mediana de la distribución ajustada, que es la que minimiza
## el error absoluto (y por tanto el WAPE). Por ser log una función monótona,
## la mediana de log(costo) transformada con exp es la mediana del costo.
par_jsu <- predictAll(g_jsu, newdata = datos_g_te, data = datos_g[train,], type = "response")
pred_jsu_te <- exp(qJSU(0.5, mu = par_jsu$mu, sigma = par_jsu$sigma,
                        nu = par_jsu$nu, tau = par_jsu$tau))
par_no <- predictAll(g_no, newdata = datos_g_te, data = datos_g[train,], type = "response")
pred_no_te <- exp(par_no$mu)
## Calibración de la distribución completa: proporción de internaciones de
## prueba que caen dentro del intervalo predictivo del 80 % (percentiles 10-90).
## Una distribución bien especificada debería cubrir cerca del 80 %.
cobertura <- function(lo, hi, y) 100 * mean(y >= lo & y <= hi)
q_jsu <- sapply(c(0.1, 0.9), function(p) exp(qJSU(p, mu = par_jsu$mu,
                                                  sigma = par_jsu$sigma, nu = par_jsu$nu, tau = par_jsu$tau)))
q_no  <- sapply(c(0.1, 0.9), function(p) exp(qNO(p, mu = par_no$mu, sigma = par_no$sigma)))
cobertura_80_jsu <- cobertura(q_jsu[, 1], q_jsu[, 2], te$VAL_TOT)
cobertura_80_no  <- cobertura(q_no[, 1], q_no[, 2], te$VAL_TOT)
ancho_80_jsu <- median(q_jsu[, 2] - q_jsu[, 1])
ancho_80_no  <- median(q_no[, 2] - q_no[, 1])
coef_nu  <- fitted(g_jsu, "nu")[1]
coef_tau <- fitted(g_jsu, "tau")[1]

## ---- gamlss_diag_resumen ----
plot(g_jsu)

## ---- gamlss_diag_worm ----
wp(g_jsu, ylim.all = 1.5)
title("Worm plot de los residuales cuantílicos (JSU)")


## ---- gamlss_diag_dtop ----
dtop(g_jsu)

## ---- gamlss_diag_no ----
wp(g_no, ylim.all = 1.5)
title("Worm plot del modelo normal (NO), para comparar")

## ---- gamlss_terminos ----
term.plot(g_jsu, what = "mu", pages = 1, ask = FALSE, ylim = "free")

## ---- gamlss_resumen ----
resid_q <- resid(g_jsu)
estad_resid <- tibble(
  Estadístico = c("Media", "Varianza", "Coef. asimetría", "Coef. curtosis",
                  "Filliben (correlación QQ)"),
  JSU = c(mean(resid_q), var(resid_q),
          mean((resid_q - mean(resid_q))^3) / sd(resid_q)^3,
          mean((resid_q - mean(resid_q))^4) / sd(resid_q)^4,
          cor(sort(resid_q), qnorm(ppoints(length(resid_q))))),
  Normal = with(list(r = resid(g_no)), c(mean(r), var(r),
                                         mean((r - mean(r))^3) / sd(r)^3,
                                         mean((r - mean(r))^4) / sd(r)^4,
                                         cor(sort(r), qnorm(ppoints(length(r)))))))


## ---- matriz_arboles ----
## Para los modelos de árboles (XGBoost, Random Forest) y TabPFN se usa una
## matriz numérica: cada categórica se codifica como un entero ordenado según la
## media de log-costo de cada nivel en entrenamiento (una columna por variable,
## de modo que SHAP queda por variable y no por cada dummy).
VARS_ARB <- c(VARS_NUM, VARS_CAT)
orden_niveles <- lapply(setNames(VARS_CAT, VARS_CAT), function(v) {
  tr[, .(m = mean(y_log)), by = v][order(m)][[v]] |> as.character()
})
a_matriz <- function(d) {
  X <- as.data.frame(d[, VARS_ARB, with = FALSE])
  for (v in VARS_CAT) X[[v]] <- match(as.character(X[[v]]), orden_niveles[[v]], nomatch = 0L)
  X[] <- lapply(X, as.numeric)
  as.matrix(X)
}
X_tr <- a_matriz(tr); X_te <- a_matriz(te)

## ---- xgboost ----
d_tr <- xgb.DMatrix(X_tr, label = tr$y_log)
d_te <- xgb.DMatrix(X_te, label = te$y_log)
rejilla_xgb <- expand.grid(max_depth = c(4, 6, 8), min_child_weight = c(1, 10),
                           eta = 0.05)
mejor_iter <- function(cv) {
  b <- cv$best_iteration
  if (is.null(b)) b <- cv$early_stop$best_iteration
  if (is.null(b)) b <- which.min(cv$evaluation_log$test_mae_mean)
  b
}
param_base <- list(objective = "reg:squarederror", eval_metric = "mae",
                   subsample = 0.8, colsample_bytree = 0.8,
                   tree_method = "hist", nthread = N_HILOS)

if (USAR_GPU) param_base$device <- "cuda"
cv_res <- lapply(seq_len(nrow(rejilla_xgb)), function(i) {
  p <- c(param_base, as.list(rejilla_xgb[i, ]))
  cv <- xgb.cv(params = p, data = d_tr, nrounds = 3000, nfold = 5,
               early_stopping_rounds = 100, verbose = 0)
  it <- mejor_iter(cv)
  tibble(i = i, iter = it, mae_cv = cv$evaluation_log$test_mae_mean[it])
})
cv_res <- bind_rows(cv_res) %>% bind_cols(rejilla_xgb)
mejor <- cv_res %>% slice_min(mae_cv, n = 1, with_ties = FALSE)
param_xgb <- c(param_base, as.list(rejilla_xgb[mejor$i, ]))
xgb_final <- xgb.train(params = param_xgb, data = d_tr, nrounds = mejor$iter,
                       verbose = 0)
pred_xgb_te <- exp(predict(xgb_final, d_te))

## ---- random_forest ----
rf <- ranger(x = X_tr, y = tr$y_log, num.trees = 500, min.node.size = 5,
             importance = "none", num.threads = N_HILOS, seed = 2026)
pred_rf_te <- exp(predict(rf, data = X_te, num.threads = N_HILOS)$predictions)

## ---- tabpfn ----
## TabPFN (paquete tabpfn de R, que usa la librería de Python por debajo) sobre
## log(costo), con la misma partición y las mismas variables que XGBoost.
## Las categóricas (codificadas como enteros) se le indican como categóricas.
ruta_tabpfn <- RUTA_PRED_TABPFN
if (AJUSTAR_TABPFN) {
  if (Sys.getenv("TABPFN_TOKEN") == "") {
    stop("Falta TABPFN_TOKEN: ver scripts/02_configurar_tabpfn.R (paso 1).")
  }
  idx_cat0 <- as.list(as.integer(which(VARS_ARB %in% VARS_CAT) - 1L))  # base 0
  t0_tab <- Sys.time()
  set.seed(2026)
  tab_mod <- tab_pfn(
    x = as.data.frame(X_tr), y = tr$y_log,
    num_estimators = 4L,
    training_set_limit = N_CONTEXTO_TABPFN,   # muestra estratificada por cuartiles
    control = control_tab_pfn(device = "cuda",
                              random_state = 2026L,
                              memory_saving_mode = TRUE,
                              categorical_features_indices = idx_cat0)
  )
  print(tab_mod)
  ## Predicción por lotes; se pide la mediana (cuantil 0,5), que minimiza el
  ## error absoluto, como en el GAMLSS. Se libera la memoria de la GPU entre lotes.
  lotes <- split(seq_len(nrow(X_te)), ceiling(seq_len(nrow(X_te)) / LOTE_TABPFN))
  pred_log_tab <- unlist(lapply(lotes, function(ii) {
    pr <- predict(tab_mod, as.data.frame(X_te[ii, , drop = FALSE]),
                  type = "quantile", quantile_levels = 0.5)
    torch_py$cuda$empty_cache()
    as.matrix(pr$.pred_quantile)[, 1]
  }))
  tiempo_tabpfn <- as.numeric(difftime(Sys.time(), t0_tab, units = "mins"))
  fwrite(data.table(id = te$id, pred_tabpfn = exp(pred_log_tab)), ruta_tabpfn)
  fwrite(data.table(gpu = GPU_TABPFN, version = as.character(tab_mod$version),
                    contexto = min(N_CONTEXTO_TABPFN, nrow(X_tr)),
                    minutos = round(tiempo_tabpfn, 2)), RUTA_INFO_TABPFN)
  message(sprintf("TabPFN: %.1f min | WAPE %.2f %%", tiempo_tabpfn,
                  wape(te$VAL_TOT, exp(pred_log_tab))))
}

info_tabpfn <- if (file.exists(RUTA_INFO_TABPFN)) fread(RUTA_INFO_TABPFN) else NULL
hay_tabpfn <- file.exists(ruta_tabpfn)
if (hay_tabpfn) {
  p_tab <- fread(ruta_tabpfn)
  pred_tab_te <- p_tab$pred_tabpfn[match(te$id, p_tab$id)]
  hay_tabpfn <- !anyNA(pred_tab_te)
}

## ---- comparacion ----
tabla_modelos <- bind_rows(
  metricas("Regresión log-normal (lm, todas las variables)", te$VAL_TOT, pred_lm_te),
  metricas("GAMLSS normal (NO), variables seleccionadas", te$VAL_TOT, pred_no_te),
  metricas("GAMLSS Johnson SU (JSU), variables seleccionadas", te$VAL_TOT, pred_jsu_te),
  metricas("Random Forest (ranger)", te$VAL_TOT, pred_rf_te),
  metricas("XGBoost", te$VAL_TOT, pred_xgb_te),
  if (hay_tabpfn) metricas("TabPFN (GPU)", te$VAL_TOT, pred_tab_te)
) %>% arrange(`WAPE (%)`)
## Línea base sin modelo: predecir la mediana de entrenamiento para todos
wape_base <- wape(te$VAL_TOT, rep(median(tr$VAL_TOT), nrow(te)))
mejor_modelo <- tabla_modelos$Modelo[1]
wape_mejor <- tabla_modelos$`WAPE (%)`[1]
wape_xgb <- wape(te$VAL_TOT, pred_xgb_te)
wape_jsu <- wape(te$VAL_TOT, pred_jsu_te)

g_comp <- tabla_modelos %>%
  mutate(Modelo = factor(Modelo, levels = rev(Modelo))) %>%
  plot_ly(x = ~`WAPE (%)`, y = ~Modelo, type = "bar", orientation = "h",
          marker = list(color = AZUL),
          hovertemplate = "%{y}<br>WAPE: %{x:.2f}%<extra></extra>") %>%
  layout(title = "WAPE en el conjunto de prueba",
         xaxis = list(title = "WAPE (%)", rangemode = "tozero"),
         yaxis = list(title = ""),
         shapes = list(list(type = "line", x0 = META_WAPE, x1 = META_WAPE,
                            y0 = -0.5, y1 = nrow(tabla_modelos) - 0.5,
                            line = list(color = "#666666", dash = "dash"))),
         annotations = list(list(x = META_WAPE, y = nrow(tabla_modelos) - 0.5,
                                 text = "Meta 15 %", showarrow = FALSE,
                                 yanchor = "bottom", font = list(color = "#666666"))))

## ---- confiabilidad ----
## Intervalo bootstrap del WAPE (XGBoost) remuestreando el conjunto de prueba
B <- 1000
wape_boot <- replicate(B, {
  i <- sample(nrow(te), replace = TRUE)
  wape(te$VAL_TOT[i], pred_xgb_te[i])
})
ic_wape <- quantile(wape_boot, c(0.025, 0.975))
## WAPE por subgrupos
te_eval <- te[, .(region, uso_uci, desenlace, estado_mal_epileptico,
                  VAL_TOT, pred = pred_xgb_te)]
wape_grupos <- bind_rows(
  te_eval[, .(Grupo = "Región", Nivel = as.character(region), n = .N,
              `WAPE (%)` = wape(VAL_TOT, pred)), by = region][, region := NULL],
  te_eval[, .(Grupo = "Uso de UCI", Nivel = fifelse(uso_uci == 1, "Con UCI", "Sin UCI"),
              n = .N, `WAPE (%)` = wape(VAL_TOT, pred)), by = uso_uci][, uso_uci := NULL],
  te_eval[, .(Grupo = "Desenlace", Nivel = as.character(desenlace), n = .N,
              `WAPE (%)` = wape(VAL_TOT, pred)), by = desenlace][, desenlace := NULL],
  te_eval[, .(Grupo = "CID", Nivel = fifelse(estado_mal_epileptico == 1, "G41", "G40"),
              n = .N, `WAPE (%)` = wape(VAL_TOT, pred)),
          by = estado_mal_epileptico][, estado_mal_epileptico := NULL]
) %>% arrange(Grupo, desc(n))
muestra_obs <- data.table(obs = te$VAL_TOT, pred = pred_xgb_te)[sample(.N, min(.N, 6000))]
g_obs_pred <- plot_ly(muestra_obs, x = ~obs, y = ~pred, type = "scattergl",
                      mode = "markers",
                      marker = list(color = AZUL, size = 5, opacity = 0.35),
                      hovertemplate = "Observado R$ %{x:,.0f}<br>Predicho R$ %{y:,.0f}<extra></extra>") %>%
  add_lines(x = range(muestra_obs$obs), y = range(muestra_obs$obs),
            line = list(color = "#666666", dash = "dash", width = 2),
            inherit = FALSE, hoverinfo = "skip", showlegend = FALSE) %>%
  layout(title = "XGBoost: costo observado frente a predicho (prueba)",
         xaxis = list(title = "Observado (R$, log)", type = "log"),
         yaxis = list(title = "Predicho (R$, log)", type = "log"), showlegend = FALSE)

## ---- shap_final ----
## SHAP exacto para árboles (TreeSHAP) con el propio xgboost; se muestran los
## valores originales de las categóricas en lugar de sus códigos.
idx_f <- sample(nrow(te), min(N_SHAP, nrow(te)))
X_mostrar <- as.data.frame(te[idx_f, VARS_ARB, with = FALSE])
sv_xgb <- shapviz(xgb_final, X_pred = X_te[idx_f, , drop = FALSE], X = X_mostrar)
imp_xgb <- sort(colMeans(abs(get_shap_values(sv_xgb))), decreasing = TRUE)
orden_xgb <- names(imp_xgb)
part_xgb <- 100 * imp_xgb / sum(imp_xgb)

## Casos individuales: uno de costo alto (percentil 99) y uno bajo (percentil 5)
obs_f <- te$VAL_TOT[idx_f]
i_alto <- which.min(abs(obs_f - quantile(obs_f, 0.99)))
i_bajo <- which.min(abs(obs_f - quantile(obs_f, 0.05)))
caso_alto <- list(obs = obs_f[i_alto], pred = pred_xgb_te[idx_f][i_alto])
caso_bajo <- list(obs = obs_f[i_bajo], pred = pred_xgb_te[idx_f][i_bajo])

## ---- shap_final_global ----
sv_importance(sv_xgb, kind = "bar", fill = AZUL, max_display = 20) +
  labs(title = "XGBoost: importancia global (media |SHAP|, escala log)")

## ---- shap_final_beeswarm ----
sv_importance(sv_xgb, kind = "beeswarm", max_display = 20) +
  labs(title = "XGBoost: beeswarm")

## ---- shap_final_dep_1 ----
bl_xgb <- bloques_de_10(orden_xgb)
dependencia_bloque(sv_xgb, bl_xgb[[1]])

## ---- shap_final_dep_2 ----
if (length(bl_xgb) >= 2) dependencia_bloque(sv_xgb, bl_xgb[[2]])

## ---- shap_final_dep_3 ----
if (length(bl_xgb) >= 3) dependencia_bloque(sv_xgb, bl_xgb[[3]])

## ---- shap_final_alto ----
sv_waterfall(sv_xgb, row_id = i_alto, max_display = 12, fill_colors = c("#ec4647", "#257de0")) +
  labs(title = sprintf("Internación de costo alto: observado R$ %s, predicho R$ %s",
                       fmt(caso_alto$obs),
                       fmt(caso_alto$pred)))

## ---- shap_final_bajo ----
sv_waterfall(sv_xgb, row_id = i_bajo, max_display = 12, fill_colors = c("#ec4647", "#257de0")) +
  labs(title = sprintf("Internación de costo bajo: observado R$ %s, predicho R$ %s",
                       fmt(caso_bajo$obs),
                       fmt(caso_bajo$pred)))

## ---- guardar ----
## Objetos livianos para revisar sin volver a correr todo
saveRDS(list(tabla_modelos = tabla_modelos, tabla_proxies = tabla_proxies,
             tabla_sel = tabla_sel, tabla_gaic = tabla_gaic,
             wape_grupos = wape_grupos, ic_wape = ic_wape,
             importancia_xgb = part_xgb),
        file.path(DIR_SALIDAS, "resultados_resumen.rds"))