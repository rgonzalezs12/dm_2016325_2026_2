# 03_limpieza.R - calidad de datos, limpieza y construccion de variables
# Juan Felipe Rojas - 2016325
#
# Entrada: data/sih_rd/ y data/log/ (01_descarga.R), data/aux/ (02_fuentes.R)
# Salida:  data/artrosis.rds (base limpia para el descriptivo y los modelos)
#          resultados/ (tablas que se muestran en el informe)

library(dplyr)

dir.create("resultados", showWarnings = FALSE)
guardar <- function(tabla, nombre) {
  write.csv(tabla, file.path("resultados", paste0(nombre, ".csv")), row.names = FALSE)
}
calidad <- list()  # aca voy guardando los conteos de cada revision

estados <- c("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
             "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
             "RS", "SC", "SE", "SP", "TO")

# ---- 1. completitud: 27 estados x 24 meses ----
log <- bind_rows(lapply(list.files("data/log", full.names = TRUE), read.csv))
todos <- expand.grid(uf = estados, anio = 2024:2025, mes = 1:12, stringsAsFactors = FALSE)
faltan <- anti_join(todos, log, by = c("uf", "anio", "mes"))
guardar(log %>% select(archivo, uf, anio, mes, filas, segundos, fecha_descarga) %>%
          arrange(uf, anio, mes), "completitud")
calidad$archivos <- nrow(log)
calidad$archivos_faltantes <- nrow(faltan)
calidad$internaciones_sih <- sum(log$filas)
cat("Archivos:", nrow(log), "de 648. Faltan:", nrow(faltan), "\n")

# ---- 2. poblacion de estudio: diagnostico principal M16 (cadera) o M17 (rodilla) ----
# cada archivo se lee y se deja solo lo de artrosis, asi nunca estan los 29 millones
# de filas en memoria. Leer 648 archivos uno por uno se demora ~20 min, entonces los
# leo en paralelo (8 nucleos). Despues se usa el archivo ya filtrado.
filtrar_artrosis <- function(f) {
  x <- readRDS(f)
  x <- x[substr(x$DIAG_PRINC, 1, 3) %in% c("M16", "M17"), ]
  # rep() porque hay meses de estados pequeños sin ninguna internacion por artrosis
  x$ARCHIVO <- rep(sub("\\.rds$", "", basename(f)), nrow(x))
  x
}
if (!file.exists("data/artrosis_crudo.rds") || nrow(faltan) > 0) {
  library(parallel)
  nucleos <- makeCluster(8)
  lista <- parLapply(nucleos, list.files("data/sih_rd", full.names = TRUE), filtrar_artrosis)
  stopCluster(nucleos)
  crudo <- bind_rows(lista)
  rm(lista)
  saveRDS(crudo, "data/artrosis_crudo.rds")
} else {
  crudo <- readRDS("data/artrosis_crudo.rds")
}
# los campos de texto libre (AUD_JUST, SIS_JUST) vienen en latin1, se pasan a UTF-8
for (v in names(crudo)) {
  if (is.character(crudo[[v]]) && !all(validUTF8(crudo[[v]]))) {
    crudo[[v]] <- iconv(crudo[[v]], from = "latin1", to = "UTF-8")
  }
}
calidad$filas_crudo <- nrow(crudo)
guardar(crudo %>% count(DIAG_PRINC, name = "internaciones"), "codigos_cid")

# ---- 3. columnas vacias, constantes e identificadores ----
vacio <- function(x) is.na(x) | trimws(x) == "" | grepl("^0+$", trimws(x))
dicc <- read.csv("diccionario_sih_rd.csv", encoding = "UTF-8")
perfil <- data.frame(
  variable = setdiff(names(crudo), "ARCHIVO"),
  pct_vacio = sapply(setdiff(names(crudo), "ARCHIVO"), function(v) round(100 * mean(vacio(crudo[[v]])), 1)),
  valores_distintos = sapply(setdiff(names(crudo), "ARCHIVO"), function(v) n_distinct(crudo[[v]])))
identificadores <- c("N_AIH", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF", "CEP",
                     "NASC", "SEQUENCIA", "REMESSA", "NUM_PROC", "INSC_PN", "SEQ_AIH5",
                     "AUD_JUST", "SIS_JUST")
perfil <- perfil %>%
  left_join(dicc %>% select(variable, descripcion), by = "variable") %>%
  mutate(tipo = case_when(variable %in% identificadores ~ "Identificador o dato de gestion",
                          pct_vacio >= 99 ~ "Vacia (99% o mas vacia o en cero)",
                          valores_distintos == 1 ~ "Constante",
                          TRUE ~ "Con informacion"))
guardar(perfil %>% arrange(tipo, desc(pct_vacio)), "perfil_columnas")
calidad$columnas_tipo <- table(perfil$tipo)

# ---- 4. pasar a numero las columnas numericas ----
numericas <- c("IDADE", "DIAS_PERM", "QT_DIARIAS", "UTI_MES_TO", "UTI_INT_TO", "DIAR_ACOM",
               "VAL_SH", "VAL_SP", "VAL_TOT", "VAL_UTI", "US_TOT", "VAL_SH_FED",
               "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI", "VAL_SADT", "VAL_RN",
               "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP",
               "VAL_OBSANG", "VAL_PED1AC", "ANO_CMPT", "MES_CMPT")
d <- crudo %>% mutate(across(any_of(numericas), as.numeric))
rm(crudo)

# ---- 5. registros repetidos ----
calidad$duplicados_exactos <- sum(duplicated(d %>% select(-ARCHIVO)))
d <- d[!duplicated(d %>% select(-ARCHIVO)), ]

repetidas <- d %>% count(N_AIH) %>% filter(n > 1)
calidad$aih_repetidas <- nrow(repetidas)
calidad$filas_aih_repetidas <- sum(repetidas$n)
calidad$ident_repetidas <- table(d$IDENT[d$N_AIH %in% repetidas$N_AIH])
guardar(d %>% filter(N_AIH %in% repetidas$N_AIH) %>%
          select(N_AIH, IDENT, ANO_CMPT, MES_CMPT, DT_INTER, DT_SAIDA, DIAS_PERM, VAL_TOT, PROC_REA) %>%
          arrange(N_AIH, ANO_CMPT, MES_CMPT) %>% head(10), "ejemplos_aih_repetidas")

# una internacion = un N_AIH. Si una AIH sale en varios meses (larga permanencia o
# cobros que se reprocesan), el costo de la internacion es lo que se pago en total,
# entonces se suman los valores y se deja el resto de datos del registro principal.
d <- d %>%
  arrange(N_AIH, IDENT, ANO_CMPT, MES_CMPT) %>%
  group_by(N_AIH) %>%
  mutate(across(c(VAL_TOT, VAL_SH, VAL_SP, VAL_UTI, US_TOT, VAL_SH_FED, VAL_SP_FED,
                  VAL_SH_GES, VAL_SP_GES, UTI_MES_TO, QT_DIARIAS, DIAR_ACOM),
                ~ sum(.x, na.rm = TRUE)),
         DT_SAIDA = max(DT_SAIDA),
         n_registros = n()) %>%
  slice(1) %>%
  ungroup()
calidad$filas_sin_repetidos <- nrow(d)

# ---- 6. edad en años con IDADE y COD_IDADE ----
# COD_IDADE: 2 = dias, 3 = meses, 4 = años, 5 = mas de 100 años (IDADE + 100)
calidad$cod_idade <- table(d$COD_IDADE, useNA = "ifany")
d <- d %>% mutate(edad = case_when(COD_IDADE == "2" ~ IDADE / 365.25,
                                   COD_IDADE == "3" ~ IDADE / 12,
                                   COD_IDADE == "4" ~ IDADE,
                                   COD_IDADE == "5" ~ 100 + IDADE,
                                   TRUE ~ NA_real_))
# comparo con la edad calculada con la fecha de nacimiento
d <- d %>% mutate(dt_inter = as.Date(DT_INTER, "%Y%m%d"),
                  dt_saida = as.Date(DT_SAIDA, "%Y%m%d"),
                  edad_nasc = as.numeric(dt_inter - as.Date(NASC, "%Y%m%d")) / 365.25)
calidad$edad_na <- sum(is.na(d$edad))
calidad$edad_difiere_nasc <- sum(abs(d$edad - d$edad_nasc) > 1.5, na.rm = TRUE)
calidad$menores_18 <- sum(d$edad < 18, na.rm = TRUE)

# ---- 7. fechas y dias de permanencia ----
d <- d %>% mutate(dias_fechas = as.numeric(dt_saida - dt_inter))
calidad$fechas_invalidas <- sum(is.na(d$dt_inter) | is.na(d$dt_saida))
calidad$salida_antes_ingreso <- sum(d$dias_fechas < 0, na.rm = TRUE)
calidad$dias_perm_distinto <- sum(d$dias_fechas != d$DIAS_PERM, na.rm = TRUE)
calidad$dif_dias <- table(pmin(pmax(d$DIAS_PERM - d$dias_fechas, -3), 3), useNA = "ifany")
calidad$ingreso_antes_2023 <- sum(d$dt_inter < as.Date("2023-01-01"), na.rm = TRUE)
calidad$ingreso_2023 <- sum(format(d$dt_inter, "%Y") == "2023", na.rm = TRUE)
calidad$uci_mas_que_estancia <- sum(d$UTI_MES_TO > d$DIAS_PERM + 1, na.rm = TRUE)
calidad$uci_mas_1_dia <- sum(d$UTI_MES_TO == d$DIAS_PERM + 1, na.rm = TRUE)

# se quitan las fechas invalidas, la salida antes del ingreso y los ingresos de
# antes de 2023. Revisando, el unico ingreso de antes de 2023 es de 2012: un paciente
# en cuidados prolongados (AIH de larga permanencia) que seguia hospitalizado en 2024.
# No se puede comparar con las demas internaciones, que duran pocos dias.
d <- d %>% filter(!is.na(dt_inter), !is.na(dt_saida), dias_fechas >= 0,
                  dt_inter >= as.Date("2023-01-01"))
# para las AIH que venian en varios registros la estancia se saca con las fechas
d <- d %>% mutate(DIAS_PERM = ifelse(n_registros > 1, dias_fechas, DIAS_PERM))
calidad$filas_fechas_ok <- nrow(d)

# ---- 8. costos nulos y extremos ----
calidad$costo_cero <- sum(is.na(d$VAL_TOT) | d$VAL_TOT <= 0)
d <- d %>% filter(!is.na(VAL_TOT), VAL_TOT > 0)
q <- quantile(d$VAL_TOT, c(0.25, 0.75))
limite <- q[2] + 3 * (q[2] - q[1])
d <- d %>% mutate(extremo = VAL_TOT > limite)
calidad$limite_extremo <- limite
calidad$n_extremos <- sum(d$extremo)
calidad$pct_costo_extremos <- 100 * sum(d$VAL_TOT[d$extremo]) / sum(d$VAL_TOT)
# los extremos NO se quitan: son internaciones reales (UCI, complicaciones,
# revisiones de protesis) y el modelo tiene que aprender a predecirlas
calidad$filas_finales <- nrow(d)

# ---- 9. construccion de variables ----
uf_cod <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA", "16" = "AP",
            "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE", "24" = "RN", "25" = "PB",
            "26" = "PE", "27" = "AL", "28" = "SE", "29" = "BA", "31" = "MG", "32" = "ES",
            "33" = "RJ", "35" = "SP", "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS",
            "51" = "MT", "52" = "GO", "53" = "DF")
region_cod <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste", "4" = "Sur", "5" = "Centro-Oeste")
raza_cod <- c("01" = "Blanca", "02" = "Negra", "03" = "Parda", "04" = "Amarilla", "05" = "Indigena")
car_cod <- c("01" = "Electiva", "02" = "Urgencia")
espec_cod <- c("01" = "Quirurgica", "02" = "Obstetrica", "03" = "Clinica", "04" = "Cronica",
               "05" = "Psiquiatria", "07" = "Pediatrica", "08" = "Rehabilitacion",
               "09" = "Hospital dia quirurgico", "13" = "Hospital dia geriatria")
complex_cod <- c("02" = "Media", "03" = "Alta")
financ_cod <- c("04" = "FAEC", "06" = "MAC")
gestion_cod <- c("1" = "Estatal", "2" = "Municipal")
natjur_cod <- c("1" = "Publico", "2" = "Privado (empresa)", "3" = "Sin animo de lucro")
salida_cod <- c("1" = "Alta", "2" = "Permanencia", "3" = "Transferencia", "4" = "Muerte",
                "5" = "Cierre administrativo")
uci_cod <- c("74" = "UCI adulto I", "75" = "UCI adulto II", "76" = "UCI adulto III",
             "85" = "UCI coronaria", "86" = "UCI coronaria")
tipo_unidad_cod <- c("05" = "Hospital general", "07" = "Hospital especializado",
                     "15" = "Unidad mixta", "62" = "Hospital dia")
decodificar <- function(x, codigos, otro = "Otro") {
  y <- unname(codigos[as.character(x)])
  ifelse(is.na(y), otro, y)
}

# capitulo CIE-10 del diagnostico secundario (por la letra y el numero)
capitulo <- function(cid) {
  letra <- substr(cid, 1, 1)
  num <- suppressWarnings(as.numeric(substr(cid, 2, 3)))
  case_when(is.na(cid) | cid == "" ~ "Sin diagnostico secundario",
            letra %in% c("A", "B") ~ "I Infecciosas",
            letra == "C" | (letra == "D" & num < 50) ~ "II Tumores",
            letra == "D" ~ "III Sangre",
            letra == "E" ~ "IV Endocrinas y metabolicas",
            letra == "F" ~ "V Mentales",
            letra == "G" ~ "VI Sistema nervioso",
            letra == "H" ~ "VII-VIII Ojo y oido",
            letra == "I" ~ "IX Circulatorio",
            letra == "J" ~ "X Respiratorio",
            letra == "K" ~ "XI Digestivo",
            letra == "L" ~ "XII Piel",
            letra == "M" ~ "XIII Osteomuscular",
            letra == "N" ~ "XIV Genitourinario",
            letra %in% c("S", "T") ~ "XIX Traumatismos",
            letra == "Z" ~ "XXI Factores de salud",
            TRUE ~ "Otros")
}

sigtap <- readRDS("data/aux/sigtap_procedimientos.rds")
sec <- paste0("DIAGSEC", 1:9)

d <- d %>% mutate(
  articulacion = ifelse(substr(DIAG_PRINC, 1, 3) == "M16", "Cadera", "Rodilla"),
  cuarto = substr(DIAG_PRINC, 4, 4),
  bilateral = cuarto %in% c("0", "2", "4", "6"),
  tipo_artrosis = case_when(cuarto %in% c("0", "1") ~ "Primaria",
                            articulacion == "Cadera" & cuarto %in% c("2", "3") ~ "Displasica",
                            articulacion == "Cadera" & cuarto %in% c("4", "5") ~ "Postraumatica",
                            articulacion == "Rodilla" & cuarto %in% c("2", "3") ~ "Postraumatica",
                            cuarto %in% c("4", "5", "6", "7") ~ "Secundaria",
                            TRUE ~ "No especificada"),
  sexo = case_when(SEXO == "1" ~ "Hombre", SEXO %in% c("2", "3") ~ "Mujer", TRUE ~ "Ignorado"),
  grupo_edad = cut(edad, c(-Inf, 40, 50, 60, 70, 80, Inf), right = FALSE,
                   labels = c("<40", "40-49", "50-59", "60-69", "70-79", "80+")),
  raza = decodificar(RACA_COR, raza_cod, "Sin informacion"),
  car_int = decodificar(CAR_INT, car_cod),
  espec = decodificar(ESPEC, espec_cod),
  complejidad = decodificar(COMPLEX, complex_cod),
  financiacion = decodificar(FINANC, financ_cod),
  gestion = decodificar(GESTAO, gestion_cod),
  nat_jur = decodificar(substr(NAT_JUR, 1, 1), natjur_cod),
  salida = decodificar(substr(COBRANCA, 1, 1), salida_cod),
  muerte = MORTE == "1",
  uf = decodificar(substr(MUNIC_MOV, 1, 2), uf_cod),
  region = decodificar(substr(MUNIC_MOV, 1, 1), region_cod),
  fuera_municipio = MUNIC_RES != MUNIC_MOV,
  fuera_estado = substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2),
  anio = ANO_CMPT,
  # año de ingreso: define con que tabla SIGTAP se paga (cambio en enero de 2025)
  anio_ingreso = format(dt_inter, "%Y"),
  mes_inter = as.numeric(format(dt_inter, "%m")),
  dia_semana = factor(format(dt_inter, "%u"), levels = 1:7,
                      labels = c("lun", "mar", "mie", "jue", "vie", "sab", "dom")),
  dias_perm = DIAS_PERM,
  dias_uci = UTI_MES_TO,
  uso_uci = UTI_MES_TO > 0 | !(MARCA_UTI %in% c("00", "", NA)),
  tipo_uci = ifelse(uso_uci, decodificar(MARCA_UTI, uci_cod, "Otra UCI"), "Sin UCI"),
  diarias_acomp = DIAR_ACOM,
  proc_solic = PROC_SOLIC,
  proc_cambio = PROC_SOLIC != PROC_REA,
  n_diag_sec = rowSums(!sapply(pick(all_of(sec)), vacio)),
  tiene_diag_sec = n_diag_sec > 0,
  cap_diag_sec = capitulo(ifelse(vacio(DIAGSEC1), NA, DIAGSEC1)),
  hipertension = apply(sapply(pick(all_of(sec)), function(x) substr(x, 1, 3) %in% sprintf("I%d", 10:15)), 1, any),
  diabetes = apply(sapply(pick(all_of(sec)), function(x) substr(x, 1, 3) %in% sprintf("E%d", 10:14)), 1, any),
  obesidad = apply(sapply(pick(all_of(sec)), function(x) substr(x, 1, 3) == "E66"), 1, any))

# nombre del procedimiento (SIGTAP)
d <- d %>% left_join(sigtap %>% rename(proc_solic = proc, nombre_solic = nombre_proc), by = "proc_solic")

# volumen de cirugias de artrosis del hospital en los dos años (experiencia)
d <- d %>% group_by(CNES) %>% mutate(vol_hosp = n()) %>% ungroup()

# hospital: camas y tipo de unidad del CNES
camas <- readRDS("data/aux/cnes_camas.rds") %>% group_by(CNES) %>%
  summarise(across(everything(), sum))
tipo <- readRDS("data/aux/cnes_tipo.rds") %>% distinct(CNES, .keep_all = TRUE)
d <- d %>% left_join(camas, by = "CNES") %>%
  left_join(tipo %>% select(CNES, TP_UNID), by = "CNES") %>%
  mutate(tipo_unidad = ifelse(is.na(TP_UNID), "Sin dato", decodificar(TP_UNID, tipo_unidad_cod)),
         hosp_con_uci = camas_uci > 0)

# municipio: poblacion IBGE 2024 (de residencia y del hospital)
pob <- readRDS("data/aux/ibge_poblacion.rds")
d <- d %>%
  left_join(pob %>% select(cod_mun6, pob_mun_res = poblacion), by = c("MUNIC_RES" = "cod_mun6")) %>%
  left_join(pob %>% select(cod_mun6, pob_mun_hosp = poblacion), by = c("MUNIC_MOV" = "cod_mun6"))

calidad$sin_cnes_camas <- sum(is.na(d$camas_total))
calidad$sin_pob_res <- sum(is.na(d$pob_mun_res))

saveRDS(d, "data/artrosis.rds")
saveRDS(calidad, "resultados/calidad.rds")
cat("Base final:", nrow(d), "internaciones\n")
print(calidad[sapply(calidad, length) == 1])
