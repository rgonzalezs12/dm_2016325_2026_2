# =============================================================================
# 02_limpieza.R · Taller 3 · Minería de Datos (2016325)
# Calidad de datos y limpieza (sección 4.1 del enunciado) de las internaciones
# por insuficiencia cardíaca (CID I50) del SIH-RD, 2024-2025.
#
# Lee:     data/raw_i50/*.parquet   (salida de 01_descarga.R, todo como texto)
#          data/log_descarga.csv
# Escribe: data/i50_limpio.parquet  una fila por internación (N_AIH), tipada y
#                                   decodificada, SIN las variables proxy del costo
#          data/i50_proxies.parquet N_AIH + VAL_TOT + candidatas a proxy, solo para
#                                   mostrar la evidencia en 03_variables
#          data/limpieza/*.csv      tablas de soporte para el informe
#
# Pasos:
#   1. Completitud: 27 UF x 24 meses (log deduplicado + conteo real de los Parquet)
#   2. Perfil de las 114 columnas y decisión: conservar, vacía/constante,
#      casi constante, identificador o proxy
#   3. Tipado y decodificación de las categóricas (tablas de DATASUS)
#   4. Edad en años a partir de IDADE y COD_IDADE (y control con NASC)
#   5. Coherencia de DT_INTER, DT_SAIDA y DIAS_PERM
#   6. N_AIH repetidos (AIH de larga permanencia, IDENT = 5): consolidación
#   7. VAL_TOT nulo y valores extremos
#   8. Guardar
#
# Uso (desde la carpeta taller_3/):  Rscript 02_limpieza.R
# Cada decisión está explicada en DECISIONES.md.
# =============================================================================

suppressPackageStartupMessages({
  library(arrow)
  library(dplyr, warn.conflicts = FALSE)
})

# Consola en UTF-8 (tildes legibles en la salida) y sin notación científica
invisible(suppressWarnings(Sys.setlocale("LC_CTYPE", "es_ES.UTF-8")))
options(scipen = 999, width = 100)

DIR_DATOS <- "data"
DIR_RAW   <- file.path(DIR_DATOS, "raw_i50")
DIR_TAB   <- file.path(DIR_DATOS, "limpieza")
dir.create(DIR_TAB, showWarnings = FALSE, recursive = TRUE)

UFS <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
         "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
         "SE", "SP", "TO")

guardar <- function(df, nombre) {
  data.table::fwrite(df, file.path(DIR_TAB, nombre))   # fwrite escribe siempre en UTF-8
}
titulo <- function(x) cat("\n", strrep("=", 70), "\n", x, "\n", strrep("=", 70), "\n", sep = "")

# Registro del flujo de filas (cuántas entran y salen en cada paso)
flujo <- data.frame(paso = character(), filas = integer(), aih = integer(),
                    nota = character())
anotar_flujo <- function(paso, df, nota = "") {
  flujo <<- rbind(flujo, data.frame(paso = paso, filas = nrow(df),
                                    aih = n_distinct(df$N_AIH), nota = nota))
}

# =============================================================================
# 1. Completitud: 27 UF x 24 meses
# =============================================================================
titulo("1. Completitud de la descarga")

# El log tiene una fila por intento; un UF-mes que falló y luego se reintentó
# aparece varias veces. Se conserva el último intento de cada UF-mes.
log_bruto <- read.csv(file.path(DIR_DATOS, "log_descarga.csv"), stringsAsFactors = FALSE)
log_final <- log_bruto %>%
  mutate(orden = row_number()) %>%
  group_by(uf, ano, mes) %>%
  slice_max(orden, n = 1) %>%
  ungroup() %>%
  select(-orden) %>%
  arrange(uf, ano, mes)

cat("Filas en el log (intentos):", nrow(log_bruto),
    "| UF-mes distintos:", nrow(log_final), "\n")
print(table(estado_ultimo_intento = log_final$estado))

esperado <- expand.grid(uf = UFS, ano = 2024:2025, mes = 1:12, stringsAsFactors = FALSE)
faltan_log <- anti_join(esperado, log_final %>% filter(estado == "ok"),
                        by = c("uf", "ano", "mes"))
archivos <- sprintf("RD_%s_%d_%02d.parquet", esperado$uf, esperado$ano, esperado$mes)
faltan_parquet <- archivos[!file.exists(file.path(DIR_RAW, archivos))]
cat("UF-mes sin 'ok' en el log:", nrow(faltan_log),
    "| Parquet faltantes:", length(faltan_parquet), "\n")
stopifnot(nrow(faltan_log) == 0, length(faltan_parquet) == 0)

# Conteo real de filas en los Parquet, por archivo, contra lo que dice el log
conteo_real <- open_dataset(DIR_RAW) %>%
  count(UF_ARCHIVO, ANO_CMPT, MES_CMPT) %>%
  collect() %>%
  transmute(uf = UF_ARCHIVO, ano = as.integer(ANO_CMPT), mes = as.integer(MES_CMPT),
            filas_parquet = n)
completitud <- log_final %>%
  select(uf, ano, mes, filas_totales, filas_i50, fecha) %>%
  left_join(conteo_real, by = c("uf", "ano", "mes")) %>%
  mutate(coincide = filas_i50 == filas_parquet)
cat("UF-mes donde el log coincide con el Parquet:", sum(completitud$coincide, na.rm = TRUE),
    "de", nrow(completitud), "\n")
cat("Filas SIH-RD revisadas en total:", format(sum(completitud$filas_totales), big.mark = ".", decimal.mark = ","),
    "| filas I50:", format(sum(completitud$filas_i50), big.mark = ".", decimal.mark = ","), "\n")
stopifnot(all(completitud$coincide))
# Si algún archivo trajera filas de otra competencia, el conteo por UF-mes no cuadraría
stopifnot(nrow(conteo_real) == 648)

guardar(log_final, "log_descarga_ultimo_intento.csv")
guardar(completitud, "completitud_uf_mes.csv")

# =============================================================================
# 2. Perfil de columnas y decisión de cuáles se conservan
# =============================================================================
titulo("2. Perfil de las columnas")

# Se cargan los ~420 mil registros I50 (ya filtrados) en memoria: caben sin problema
# (unos cientos de MB) y el perfil necesita ver todas las columnas.
raw <- open_dataset(DIR_RAW) %>% collect() %>% as.data.frame()
anotar_flujo("Registros I50 descargados", raw)

# Valores que en DATASUS significan "sin dato"
es_vacio <- function(x) is.na(x) | trimws(x) %in% c("", "NA")

perfil <- data.frame(
  variable   = names(raw),
  pct_vacio  = sapply(raw, function(x) round(100 * mean(es_vacio(x)), 2)),
  n_distintos = sapply(raw, function(x) length(unique(x[!es_vacio(x)]))),
  valor_mas_frecuente = sapply(raw, function(x) {
    t <- sort(table(x, useNA = "ifany"), decreasing = TRUE); names(t)[1] }),
  pct_mas_frecuente = sapply(raw, function(x) {
    t <- sort(table(x, useNA = "ifany"), decreasing = TRUE); round(100 * t[[1]] / length(x), 3) }),
  stringsAsFactors = FALSE
)

# Listas fijas, justificadas en DECISIONES.md
IDENTIFICADORES <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
                     "SEQUENCIA", "REMESSA", "CEP", "AUD_JUST", "SIS_JUST",
                     "INSC_PN", "NUM_PROC")
PROXIES <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED",
             "VAL_SH_GES", "VAL_SP_GES", "US_TOT")
# Columnas que no son constantes pero no aportan a esta población:
NO_APLICA <- c(
  ETNIA    = "Detalle de RACA_COR = 05 (indígena); 99,9 % sin dato",
  FAEC_TP  = "Solo se llena si FINANC = 04 (FAEC); redundante con FINANC",
  NASC     = "Fecha de nacimiento: la edad sale de IDADE/COD_IDADE; se usa solo para controlar la edad",
  COD_IDADE = "Se consume al calcular la edad en años",
  UF_ARCHIVO = "Se renombra a 'uf' (UF del archivo = UF del hospital)"
)
# Diagnósticos secundarios: casi vacíos en las posiciones altas, pero se conservan
# para construir 'tiene diagnóstico secundario' y su capítulo en 03_variables.
DIAG_SEC <- c(paste0("DIAGSEC", 1:9), paste0("TPDISEC", 1:9))
# La meta es VAL_TOT: nunca se descarta
OBJETIVO <- "VAL_TOT"

UMBRAL_CASI_CONSTANTE <- 99.9   # % de filas con el mismo valor

perfil$decision <- with(perfil, case_when(
  variable == OBJETIVO                 ~ "objetivo",
  variable == "N_AIH"                  ~ "llave (no es predictor)",
  variable %in% PROXIES                ~ "proxy candidata (va a i50_proxies)",
  variable == "IDENT"                  ~ "usar para consolidar N_AIH y luego eliminar",
  variable %in% IDENTIFICADORES        ~ "eliminar: identificador/administrativo",
  n_distintos <= 1                     ~ "eliminar: vacía o constante",
  variable %in% DIAG_SEC               ~ "conservar (diagnósticos secundarios)",
  variable %in% names(NO_APLICA)       ~ "eliminar: no aplica/redundante",
  pct_mas_frecuente >= UMBRAL_CASI_CONSTANTE ~ "eliminar: casi constante",
  TRUE                                 ~ "conservar"
))
perfil$motivo <- ifelse(perfil$variable %in% names(NO_APLICA),
                        NO_APLICA[perfil$variable], "")
rownames(perfil) <- NULL

cat("Decisión por columna (114 columnas):\n")
print(table(perfil$decision))
cat("\nEliminadas por vacías o constantes:\n")
print(perfil$variable[perfil$decision == "eliminar: vacía o constante"])
cat("\nEliminadas por casi constantes (>=", UMBRAL_CASI_CONSTANTE, "% un solo valor):\n")
print(perfil[perfil$decision == "eliminar: casi constante",
             c("variable", "valor_mas_frecuente", "pct_mas_frecuente")])
guardar(perfil, "perfil_columnas.csv")

# =============================================================================
# 3. Tipado y decodificación
# =============================================================================
titulo("3. Tipado y decodificación")

num <- function(x) suppressWarnings(as.numeric(x))
fecha <- function(x) as.Date(x, format = "%Y%m%d")
# Recodifica con una tabla con nombres; lo que no está en la tabla queda NA y se informa
decodificar <- function(x, tabla, var) {
  x <- trimws(x)
  sin_codigo <- setdiff(unique(x[!es_vacio(x)]), names(tabla))
  if (length(sin_codigo) > 0)
    cat("  ", var, ": códigos sin etiqueta ->", paste(sin_codigo, collapse = ", "), "\n")
  factor(unname(tabla[x]), levels = unique(tabla))
}

# --- Tablas de códigos (documentación del SIH/DATASUS, las mismas que usa
#     microdatasus::process_sih, traducidas) -----------------------------------
T_SEXO <- c("1" = "Masculino", "2" = "Femenino", "3" = "Femenino")   # 0 y 9 = ignorado -> NA
T_RACA <- c("01" = "Blanca", "02" = "Negra", "03" = "Parda", "04" = "Amarilla",
            "05" = "Indígena")                                       # 99 = sin información -> NA
T_CAR_INT <- c("01" = "Electiva", "02" = "Urgencia",
               "03" = "Accidente de trabajo", "04" = "Accidente de trayecto al trabajo",
               "05" = "Otro accidente de tránsito", "06" = "Otras lesiones o envenenamientos")
T_ESPEC <- c("01" = "Quirúrgica", "02" = "Obstétrica", "03" = "Clínica",
             "04" = "Crónicos", "05" = "Psiquiatría", "06" = "Neumología sanitaria",
             "07" = "Pediátrica", "08" = "Rehabilitación",
             "09" = "Hospital día: quirúrgica", "10" = "Hospital día: sida",
             "11" = "Hospital día: fibrosis quística",
             "12" = "Hospital día: postrasplante", "13" = "Hospital día: geriatría",
             "14" = "Hospital día: salud mental", "87" = "Salud mental (clínica)")
T_IDENT <- c("1" = "Principal", "3" = "Continuación", "5" = "Larga permanencia")
T_COMPLEX <- c("01" = "Atención básica", "02" = "Media complejidad", "03" = "Alta complejidad")
T_FINANC <- c("01" = "Atención básica (PAB)", "02" = "Asistencia farmacéutica",
              "04" = "FAEC", "05" = "Incentivo MAC", "06" = "Media y alta complejidad (MAC)",
              "07" = "Vigilancia en salud")
T_GESTAO <- c("1" = "Municipal", "2" = "Estatal")
T_MARCA_UTI <- c("00" = "No usó UCI", "01" = "Más de un tipo de UCI",
                 "74" = "UCI adulto tipo I", "75" = "UCI adulto tipo II",
                 "76" = "UCI adulto tipo III", "77" = "UCI infantil tipo I",
                 "78" = "UCI infantil tipo II", "79" = "UCI infantil tipo III",
                 "80" = "UCI neonatal tipo I", "81" = "UCI neonatal tipo II",
                 "82" = "UCI neonatal tipo III", "83" = "UCI de quemados",
                 "85" = "UCI coronaria tipo II", "86" = "UCI coronaria tipo III",
                 "99" = "UCI donante")
T_COBRANCA <- c(
  "11" = "Alta curado", "12" = "Alta mejorado", "14" = "Alta a pedido",
  "15" = "Alta con retorno para seguimiento", "16" = "Alta por evasión",
  "18" = "Alta por otros motivos",
  "21" = "Permanencia por la propia enfermedad", "22" = "Permanencia por intercurrencia",
  "23" = "Permanencia por imposibilidad sociofamiliar",
  "24" = "Permanencia por donación (donante vivo)",
  "25" = "Permanencia por donación (donante fallecido)",
  "26" = "Permanencia por cambio de procedimiento", "27" = "Permanencia por reoperación",
  "28" = "Permanencia por otros motivos",
  "31" = "Transferencia a otro establecimiento",
  "32" = "Transferencia a internación domiciliaria",
  "41" = "Óbito con DO del médico asistente", "42" = "Óbito con DO del IML",
  "43" = "Óbito con DO del SVO",
  "51" = "Cierre administrativo",
  "61" = "Alta de madre y recién nacido", "62" = "Alta de madre, permanece el recién nacido")
T_COBRANCA_GRUPO <- c("1" = "Alta", "2" = "Permanencia (cierra la AIH)",
                      "3" = "Transferencia", "4" = "Óbito", "5" = "Cierre administrativo",
                      "6" = "Alta obstétrica")
T_REGCT <- c("0000" = "Sin régimen especial",
             "7102" = "Sin crédito en media complejidad hospitalaria",
             "7104" = "Sin crédito en alta complejidad hospitalaria",
             "7106" = "Sin crédito total (excluye FAEC)",
             "7109" = "Sin crédito total (MEC, hospital universitario)",
             "7110" = "Sin crédito total (estructura del Ministerio de Salud)",
             "7112" = "Sin crédito total (Red Sarah)",
             "7113" = "Sin crédito total (otros federales)")
# Naturaleza jurídica (tabla CONCLA/IBGE): el primer dígito da el grupo
T_NAT_GRUPO <- c("1" = "Administración pública", "2" = "Entidad empresarial",
                 "3" = "Entidad sin fines de lucro", "4" = "Persona física",
                 "5" = "Organización internacional")
T_DIAG <- c("I500" = "I50.0 Insuficiencia cardíaca congestiva",
            "I501" = "I50.1 Insuficiencia ventricular izquierda",
            "I509" = "I50.9 Insuficiencia cardíaca no especificada",
            "I50"  = "I50 sin subcategoría")
T_TPDISEC <- c("1" = "Preexistente", "2" = "Adquirido")             # 0 = sin dato -> NA
REGIONES <- c(AC = "Norte", AM = "Norte", AP = "Norte", PA = "Norte", RO = "Norte",
              RR = "Norte", TO = "Norte",
              AL = "Nordeste", BA = "Nordeste", CE = "Nordeste", MA = "Nordeste",
              PB = "Nordeste", PE = "Nordeste", PI = "Nordeste", RN = "Nordeste",
              SE = "Nordeste",
              DF = "Centro-Oeste", GO = "Centro-Oeste", MS = "Centro-Oeste",
              MT = "Centro-Oeste",
              ES = "Sudeste", MG = "Sudeste", RJ = "Sudeste", SP = "Sudeste",
              PR = "Sur", RS = "Sur", SC = "Sur")

d <- raw %>%
  transmute(
    N_AIH,
    # --- Gestión / tiempo
    uf          = factor(UF_ARCHIVO, levels = UFS),
    region      = factor(REGIONES[UF_ARCHIVO],
                         levels = c("Norte", "Nordeste", "Centro-Oeste", "Sudeste", "Sur")),
    ANO_CMPT    = as.integer(ANO_CMPT),
    MES_CMPT    = as.integer(MES_CMPT),
    UF_ZI, GESTOR_COD,
    GESTOR_TP   = factor(GESTOR_TP),     # sin tabla oficial de etiquetas: se deja el código
    IDENT_cod   = IDENT,
    IDENT       = decodificar(IDENT, T_IDENT, "IDENT"),
    # --- Paciente
    SEXO        = decodificar(SEXO, T_SEXO, "SEXO"),
    RACA_COR    = decodificar(RACA_COR, T_RACA, "RACA_COR"),
    COD_IDADE, IDADE = num(IDADE), NASC = fecha(NASC),
    NACIONAL, MUNIC_RES,
    # --- Hospital
    CNES, MUNIC_MOV,
    NAT_JUR,
    nat_jur_grupo = decodificar(substr(NAT_JUR, 1, 1), T_NAT_GRUPO, "NAT_JUR (grupo)"),
    GESTAO      = decodificar(GESTAO, T_GESTAO, "GESTAO"),
    REGCT       = decodificar(REGCT, T_REGCT, "REGCT"),
    # --- Internación
    DIAG_PRINC  = decodificar(DIAG_PRINC, T_DIAG, "DIAG_PRINC"),
    CAR_INT     = decodificar(CAR_INT, T_CAR_INT, "CAR_INT"),
    ESPEC       = decodificar(ESPEC, T_ESPEC, "ESPEC"),
    PROC_SOLIC, PROC_REA,
    COMPLEX     = decodificar(COMPLEX, T_COMPLEX, "COMPLEX"),
    FINANC      = decodificar(FINANC, T_FINANC, "FINANC"),
    DT_INTER    = fecha(DT_INTER), DT_SAIDA = fecha(DT_SAIDA),
    DIAS_PERM   = num(DIAS_PERM), QT_DIARIAS = num(QT_DIARIAS),
    DIAR_ACOM   = num(DIAR_ACOM),
    UTI_MES_TO  = num(UTI_MES_TO),
    MARCA_UTI   = decodificar(MARCA_UTI, T_MARCA_UTI, "MARCA_UTI"),
    # --- Desenlace (se conocen al final; su uso se decide en 03_variables)
    COBRANCA_cod = COBRANCA,
    COBRANCA    = decodificar(COBRANCA, T_COBRANCA, "COBRANCA"),
    cobranca_grupo = decodificar(substr(COBRANCA_cod, 1, 1), T_COBRANCA_GRUPO, "COBRANCA (grupo)"),
    MORTE       = MORTE == "1",
    # --- Diagnósticos secundarios (texto; "0000" o vacío = sin diagnóstico)
    across(all_of(paste0("DIAGSEC", 1:9)),
           ~ ifelse(es_vacio(.x) | trimws(.x) %in% c("0000", "0"), NA_character_, trimws(.x))),
    across(all_of(paste0("TPDISEC", 1:9)),
           ~ decodificar(ifelse(.x == "0", NA, .x), T_TPDISEC, cur_column())),
    # --- Objetivo y proxies (las proxies se separan en el paso 8)
    VAL_TOT     = num(VAL_TOT),
    across(all_of(PROXIES), num)
  )

# Control: las variables "conservar" del perfil están todas en d (salvo las consumidas)
conservadas <- perfil$variable[perfil$decision %in% c("conservar", "conservar (diagnósticos secundarios)")]
cat("Variables 'conservar' que no llegaron a la base tipada:",
    paste(setdiff(conservadas, names(d)), collapse = ", "), "\n")

# =============================================================================
# 4. Edad en años
# =============================================================================
titulo("4. Edad en años")

# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = centenas (edad = 100 + IDADE)
d <- d %>%
  mutate(edad_anos = case_when(
    COD_IDADE == "2" ~ IDADE / 365.25,
    COD_IDADE == "3" ~ IDADE / 12,
    COD_IDADE == "4" ~ IDADE,
    COD_IDADE == "5" ~ 100 + IDADE,
    TRUE ~ NA_real_))

print(d %>% group_by(COD_IDADE) %>%
        summarise(n = n(), min = min(IDADE), max = max(IDADE),
                  edad_min = round(min(edad_anos), 2), edad_max = round(max(edad_anos), 2)))

# Control con la fecha de nacimiento: edad cumplida a la fecha de internación
edad_nasc <- as.numeric(format(d$DT_INTER, "%Y")) - as.numeric(format(d$NASC, "%Y")) -
  (format(d$DT_INTER, "%m%d") < format(d$NASC, "%m%d"))
dif_edad <- floor(d$edad_anos) - edad_nasc
control_edad <- data.frame(
  diferencia = c("0 años", "1 año", "más de 1 año", "sin NASC"),
  n = c(sum(dif_edad == 0, na.rm = TRUE), sum(abs(dif_edad) == 1, na.rm = TRUE),
        sum(abs(dif_edad) > 1, na.rm = TRUE), sum(is.na(dif_edad))))
cat("Edad calculada vs edad según NASC y DT_INTER:\n"); print(control_edad)
guardar(control_edad, "control_edad.csv")
cat("Edades < 18 años (población pediátrica):", sum(d$edad_anos < 18),
    "| edades > 105 años:", sum(d$edad_anos > 105), "\n")
d <- d %>% select(-COD_IDADE, -IDADE, -NASC)

# =============================================================================
# 5. Coherencia de fechas y permanencia
# =============================================================================
titulo("5. Coherencia DT_INTER, DT_SAIDA y DIAS_PERM")

# Último día del mes de competencia (el alta debería ser anterior o igual)
ini_mes_cmpt <- as.Date(sprintf("%d-%02d-01", d$ANO_CMPT, d$MES_CMPT))
fin_mes_cmpt <- as.Date(format(ini_mes_cmpt + 32, "%Y-%m-01")) - 1

dias_calc <- as.numeric(d$DT_SAIDA - d$DT_INTER)
coherencia <- data.frame(
  control = c("DT_INTER vacía o inválida", "DT_SAIDA vacía o inválida",
              "DT_SAIDA anterior a DT_INTER",
              "DIAS_PERM = DT_SAIDA - DT_INTER",
              "DIAS_PERM distinto (todas las filas)",
              "DIAS_PERM distinto en AIH principal (IDENT = 1)",
              "DT_SAIDA posterior al mes de competencia",
              "DT_INTER en 2023", "DT_INTER antes de 2023"),
  n = c(sum(is.na(d$DT_INTER)), sum(is.na(d$DT_SAIDA)),
        sum(dias_calc < 0, na.rm = TRUE),
        sum(d$DIAS_PERM == dias_calc, na.rm = TRUE),
        sum(d$DIAS_PERM != dias_calc, na.rm = TRUE),
        sum(d$DIAS_PERM != dias_calc & d$IDENT_cod == "1", na.rm = TRUE),
        sum(d$DT_SAIDA > fin_mes_cmpt, na.rm = TRUE),
        sum(format(d$DT_INTER, "%Y") == "2023"),
        sum(d$DT_INTER < as.Date("2023-01-01"))))
print(coherencia)
cat("\nDIAS_PERM - (DT_SAIDA - DT_INTER) según IDENT:\n")
print(table(IDENT = d$IDENT, diferencia = pmax(pmin(d$DIAS_PERM - dias_calc, 1), -5)))
cat("\nDT_INTER por año:\n"); print(table(format(d$DT_INTER, "%Y")))
guardar(coherencia, "coherencia_fechas.csv")

# Bandera: internación que empezó antes del periodo (se conserva, ver DECISIONES.md)
d <- d %>% mutate(inter_antes_2024 = DT_INTER < as.Date("2024-01-01"))

# =============================================================================
# 6. N_AIH repetidos
# =============================================================================
titulo("6. N_AIH repetidos")

rep_aih <- d %>% group_by(N_AIH) %>% filter(n() > 1) %>% ungroup()
cat("Filas con N_AIH repetido:", nrow(rep_aih), "| AIH distintas:", n_distinct(rep_aih$N_AIH), "\n")
cat("IDENT de esas filas:\n"); print(table(rep_aih$IDENT))
cat("Filas idénticas en todas las columnas:", sum(duplicated(raw)), "\n")
resumen_rep <- rep_aih %>%
  group_by(N_AIH) %>%
  summarise(uf = first(uf), registros = n(),
            tiene_principal = any(IDENT_cod == "1"),
            dt_inter = min(DT_INTER), dt_saida_final = max(DT_SAIDA),
            val_tot_suma = sum(VAL_TOT), .groups = "drop")
cat("AIH repetidas con y sin su registro principal (IDENT = 1) en 2024-2025:\n")
print(table(tiene_principal = resumen_rep$tiene_principal))
guardar(resumen_rep, "aih_repetidas.csv")

# Una AIH de larga permanencia se cobra por partes: el registro principal
# (IDENT = 1) y una continuación (IDENT = 5) por cada mes de competencia adicional.
# Cada parte trae el valor y los días de ese tramo. El costo final de la
# internación es la suma de las partes, así que se consolida en una fila:
#   - valores, diarias y días de UCI: suma de los tramos
#   - DT_INTER: la más antigua; DT_SAIDA: la última; DIAS_PERM se recalcula
#   - paciente, hospital y procedimiento: del registro principal
#   - desenlace (COBRANCA, MORTE) y competencia: del último tramo
# Las AIH cuyo registro principal es de 2023 (fuera de la descarga) quedan con el
# costo incompleto y se excluyen.
SUMAR <- c("VAL_TOT", PROXIES, "QT_DIARIAS", "DIAR_ACOM", "UTI_MES_TO")
DEL_ULTIMO <- c("COBRANCA_cod", "COBRANCA", "cobranca_grupo", "MORTE", "ANO_CMPT", "MES_CMPT")

# (se buscan en toda la base: también hay AIH con un único tramo IDENT = 5)
aih_sin_principal <- d %>% group_by(N_AIH) %>%
  summarise(principal = any(IDENT_cod == "1"), .groups = "drop") %>%
  filter(!principal) %>% pull(N_AIH)
cat("AIH sin registro principal en 2024-2025 (se excluyen):", length(aih_sin_principal), "\n")
d <- d %>% filter(!N_AIH %in% aih_sin_principal)
anotar_flujo("Sin AIH cuyo registro principal es de 2023", d,
             paste(length(aih_sin_principal), "AIH con solo tramos de continuación"))

consolidadas <- rep_aih %>%
  filter(!N_AIH %in% aih_sin_principal) %>%
  mutate(es_principal = IDENT_cod == "1") %>%
  group_by(N_AIH) %>%
  arrange(DT_SAIDA, ANO_CMPT, MES_CMPT, .by_group = TRUE) %>%
  summarise(
    across(all_of(SUMAR), sum),
    across(all_of(DEL_ULTIMO), last),
    DT_INTER = min(DT_INTER), DT_SAIDA = max(DT_SAIDA),
    registros_aih = n(),
    across(!any_of(c(SUMAR, DEL_ULTIMO, "DT_INTER", "DT_SAIDA", "es_principal")),
           ~ .x[es_principal][1]),
    .groups = "drop") %>%
  mutate(DIAS_PERM = as.numeric(DT_SAIDA - DT_INTER))

d <- d %>%
  filter(!N_AIH %in% resumen_rep$N_AIH) %>%
  mutate(registros_aih = 1L) %>%
  bind_rows(consolidadas) %>%
  mutate(larga_permanencia = registros_aih > 1) %>%
  arrange(uf, ANO_CMPT, MES_CMPT, N_AIH)

anotar_flujo("Una fila por AIH (tramos consolidados)", d,
             paste(nrow(consolidadas), "AIH de larga permanencia consolidadas"))
stopifnot(!any(duplicated(d$N_AIH)))
cat("Filas tras consolidar:", nrow(d), "| N_AIH únicos:", n_distinct(d$N_AIH), "\n")
cat("Coherencia DIAS_PERM tras consolidar:",
    sum(d$DIAS_PERM == as.numeric(d$DT_SAIDA - d$DT_INTER)), "de", nrow(d), "\n")

# =============================================================================
# 7. VAL_TOT: nulos y extremos
# =============================================================================
titulo("7. VAL_TOT: nulos y valores extremos")

cat("VAL_TOT NA:", sum(is.na(d$VAL_TOT)), "| VAL_TOT = 0:", sum(d$VAL_TOT == 0, na.rm = TRUE),
    "| VAL_TOT < 0:", sum(d$VAL_TOT < 0, na.rm = TRUE), "\n")
print(d %>% filter(VAL_TOT == 0) %>%
        select(N_AIH, uf, DT_INTER, DT_SAIDA, DIAS_PERM, PROC_REA, COBRANCA, VAL_SH, VAL_SP))

# Las AIH con costo cero no informan el costo que se quiere predecir: se excluyen
d <- d %>% filter(!is.na(VAL_TOT), VAL_TOT > 0)
anotar_flujo("Sin VAL_TOT nulo o igual a cero", d)

v <- d$VAL_TOT
q <- quantile(v, c(.25, .75))
lv <- log(v); ql <- quantile(lv, c(.25, .75))
lim_tukey   <- q[2] + 3 * diff(q)        # valla "lejana" de Tukey en reales
lim_log_sup <- exp(ql[2] + 3 * diff(ql)) # misma valla sobre log(VAL_TOT)
lim_log_inf <- exp(ql[1] - 3 * diff(ql))
asimetria <- mean((v - mean(v))^3) / sd(v)^3

resumen_val <- data.frame(
  medida = c("n", "media", "desv. estándar", "coef. variación (%)", "mínimo",
             "p1", "p5", "p25", "mediana", "p75", "p95", "p99", "p99,9", "máximo",
             "asimetría", "asimetría de log(VAL_TOT)",
             "valla Tukey Q3+3·IQR (R$)", "n por encima de la valla Tukey",
             "valla Tukey sobre log: superior (R$)", "n por encima (log)",
             "valla Tukey sobre log: inferior (R$)", "n por debajo (log)",
             "suma de VAL_TOT (R$)", "% de la suma en el 1 % más caro"),
  valor = c(length(v), mean(v), sd(v), 100 * sd(v) / mean(v), min(v),
            quantile(v, c(.01, .05, .25, .5, .75, .95, .99, .999)), max(v),
            asimetria, mean((lv - mean(lv))^3) / sd(lv)^3,
            lim_tukey, sum(v > lim_tukey),
            lim_log_sup, sum(v > lim_log_sup), lim_log_inf, sum(v < lim_log_inf),
            sum(v), 100 * sum(v[v > quantile(v, .99)]) / sum(v)))
resumen_val$valor <- round(resumen_val$valor, 2)
print(resumen_val)
guardar(resumen_val, "resumen_val_tot.csv")

# Qué hay en las colas
cat("\nCola baja (VAL_TOT < p1): permanencia y desenlace\n")
print(d %>% filter(VAL_TOT < quantile(v, .01)) %>%
        summarise(n = n(), dias_mediana = median(DIAS_PERM),
                  pct_0_dias = 100 * mean(DIAS_PERM == 0),
                  pct_obito = 100 * mean(MORTE), pct_transferencia =
                    100 * mean(cobranca_grupo == "Transferencia", na.rm = TRUE)))
cat("Procedimientos más frecuentes en la cola baja:\n")
print(head(sort(table(d$PROC_REA[d$VAL_TOT < quantile(v, .01)]), decreasing = TRUE), 5))
cat("\nCola alta (VAL_TOT > p99): permanencia, UCI y complejidad\n")
print(d %>% filter(VAL_TOT > quantile(v, .99)) %>%
        summarise(n = n(), dias_mediana = median(DIAS_PERM),
                  pct_uci = 100 * mean(UTI_MES_TO > 0),
                  pct_alta_complejidad = 100 * mean(COMPLEX == "Alta complejidad")))

# Se conservan los extremos (son costos reales pagados) y se marcan
d <- d %>% mutate(val_tot_extremo = VAL_TOT > lim_log_sup | VAL_TOT < lim_log_inf)

# =============================================================================
# 8. Guardar
# =============================================================================
titulo("8. Guardar")

proxies <- d %>% select(N_AIH, VAL_TOT, all_of(PROXIES))
# IDENT ya no aporta: tras consolidar todas las filas son la AIH principal
# (lo resume la bandera larga_permanencia)
limpio  <- d %>% select(-all_of(PROXIES), -IDENT_cod, -IDENT)

# Garantía: ninguna proxy en la base limpia
stopifnot(!any(PROXIES %in% names(limpio)))

write_parquet(limpio,  file.path(DIR_DATOS, "i50_limpio.parquet"))
write_parquet(proxies, file.path(DIR_DATOS, "i50_proxies.parquet"))
guardar(flujo, "flujo_registros.csv")

cat("Flujo de registros:\n"); print(flujo)
cat("\ni50_limpio.parquet:", nrow(limpio), "filas x", ncol(limpio), "columnas\n")
cat("i50_proxies.parquet:", nrow(proxies), "filas x", ncol(proxies), "columnas\n")
cat("Columnas de la base limpia:\n"); print(names(limpio))
cat("\nFaltantes en la base limpia (% de filas, solo columnas con alguno):\n")
falt <- sort(round(100 * colMeans(is.na(limpio)), 2), decreasing = TRUE)
print(falt[falt > 0])
