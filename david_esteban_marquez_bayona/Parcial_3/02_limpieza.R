# =============================================================================
# 02_limpieza.R — Calidad de datos y limpieza
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
# Entrada : data/k80_XX.parquet (uno por UF, generados por 01_descarga.R)
# Salida  : data_limpia/k80_limpio.parquet
# =============================================================================

library(arrow)
library(dplyr)
library(lubridate)

# -----------------------------------------------------------------------------
# 0. Lectura y codificación
#    Los campos de texto libre de DATASUS vienen en latin1; se pasan a UTF-8.
# -----------------------------------------------------------------------------
archivos <- list.files("data", pattern = "^k80_[A-Z]{2}\\.parquet$", full.names = TRUE)
length(archivos)                           # deben ser 27

k80 <- open_dataset(archivos) |>
  collect() |>
  mutate(across(where(is.character),
                ~ iconv(.x, from = "latin1", to = "UTF-8", sub = "")))

nrow(k80)

# -----------------------------------------------------------------------------
# 1. Cobertura: 27 UF y 24 meses
# -----------------------------------------------------------------------------
table(substr(k80$source, 3, 4))            # UF de cada archivo de origen
table(k80$ANO_CMPT, k80$MES_CMPT)          # meses de competencia

# -----------------------------------------------------------------------------
# 2. Diagnóstico de columnas
# -----------------------------------------------------------------------------
n_val <- sapply(k80, function(x) n_distinct(x[!is.na(x) & trimws(x) != ""]))
sort(n_val)                                # 0 = vacía, 1 = constante

vacias     <- names(n_val)[n_val == 0]
constantes <- names(n_val)[n_val == 1]
ids_admin  <- c("SEQUENCIA", "REMESSA", "CEP", "NASC", "CGC_HOSP", "CNPJ_MANT",
                "GESTOR_CPF", "UF_ZI", "source", "AUD_JUST", "SIS_JUST",
                "GESTOR_COD", "GESTOR_TP", "FONTE_ORC")
plan_fam   <- c("NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2",
                "CID_NOTIF", "GESTRISCO", "INSC_PN", "IND_VDRL")
proxies    <- c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES")

# % diligenciado de las variables de planificación familiar/gestación
# (cadenas de solo ceros, p. ej. "00" o "000000000000", cuentan como vacías)
round(100 * sapply(k80[plan_fam],
                   function(x) mean(!is.na(x) & !grepl("^0*$", trimws(x)))), 3)

# -----------------------------------------------------------------------------
# 3. Registros repetidos
#    Resultado: ningún N_AIH repetido; IDENT constante (todas AIH principales).
# -----------------------------------------------------------------------------
sum(duplicated(k80$N_AIH))
table(k80$IDENT)

# -----------------------------------------------------------------------------
# 4. Tipos, fechas y edad
# -----------------------------------------------------------------------------
d <- k80 |>
  mutate(
    across(c(VAL_TOT, all_of(proxies), IDADE, DIAS_PERM,
             UTI_MES_TO, UTI_INT_TO, QT_DIARIAS, DIAR_ACOM), as.numeric),
    DT_INTER = ymd(DT_INTER),
    DT_SAIDA = ymd(DT_SAIDA),
    NASC     = ymd(NASC),
    # Edad en años según la unidad de COD_IDADE (5 = IDADE años por encima de 100)
    edad_anios = case_when(COD_IDADE == "2" ~ IDADE / 365.25,
                           COD_IDADE == "3" ~ IDADE / 12,
                           COD_IDADE == "4" ~ IDADE,
                           COD_IDADE == "5" ~ 100 + IDADE),
    edad_nasc  = as.numeric(DT_INTER - NASC) / 365.25,
    dif_dias   = as.numeric(DT_SAIDA - DT_INTER)
  )

# Coherencia de fechas: DIAS_PERM = DT_SAIDA − DT_INTER en el 100 % de los casos
summary(d$dif_dias)
mean(d$dif_dias == d$DIAS_PERM, na.rm = TRUE)
sum(d$DT_SAIDA < d$DT_INTER, na.rm = TRUE)

# Coherencia de edad: IDADE coincide con NASC en el 100 % → el error está en NASC
mean(abs(d$edad_anios - d$edad_nasc) < 1, na.rm = TRUE)

# Edad no plausible:
#   - NASC igual a DT_INTER (0 días), casi siempre con colecistectomía:
#     fecha de nacimiento rellenada con la de internación.
#   - 110 años o más.
# Se marcan como faltantes, se imputan con la mediana y se deja un indicador.
d <- d |>
  mutate(edad_error = coalesce(NASC == DT_INTER, FALSE) | edad_anios >= 110,
         edad_anios = if_else(edad_error, NA_real_, edad_anios))

sum(d$edad_error)

med_edad <- median(d$edad_anios, na.rm = TRUE)
d <- d |>
  mutate(edad_imputada = is.na(edad_anios),
         edad_anios    = if_else(edad_imputada, med_edad, edad_anios))

# -----------------------------------------------------------------------------
# 5. Variable objetivo: nulos y extremos
#    - 1 registro con VAL_TOT = 0 → se elimina (una AIH pagada no vale cero).
#    - Extremos altos: estancias largas en UCI (UTI_MES_TO ≈ DIAS_PERM) → reales.
#    - Extremos bajos (< R$ 52): atención de urgencia sin cirugía (0301060xxx) → reales.
#    No se eliminan extremos; se documentan.
# -----------------------------------------------------------------------------
sum(is.na(d$VAL_TOT) | d$VAL_TOT <= 0)
quantile(d$VAL_TOT, c(0, .01, .25, .5, .75, .99, .999, 1), na.rm = TRUE)

d <- d |> filter(VAL_TOT > 0)

d |> slice_max(VAL_TOT, n = 15) |>
  select(VAL_TOT, PROC_REA, DIAS_PERM, UTI_MES_TO, MORTE, CAR_INT, edad_anios)

d |> filter(VAL_TOT < 52) |> count(PROC_REA, sort = TRUE)

# -----------------------------------------------------------------------------
# 6. Selección final de columnas
#    Se conservan N_AIH (identificador de fila, no entra al modelo) y las
#    proxies (se necesitan para la evidencia de la sección 4.3).
# -----------------------------------------------------------------------------
cols_fuera <- c(vacias, constantes, ids_admin, plan_fam,
                "edad_nasc", "dif_dias", "edad_error")

d <- d |> select(-any_of(cols_fuera))

dim(d)
names(d)

# Se guarda fuera de data/ para que open_dataset("data/") lea solo los crudos
dir.create("data_limpia", showWarnings = FALSE)
write_parquet(d, "data_limpia/k80_limpio.parquet")