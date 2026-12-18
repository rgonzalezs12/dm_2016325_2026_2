# Taller 3 - Limpieza y consolidación por internación (secciones 4.1 y 4.3)
# Entrada : datos/sih_f30_f39.rds        (una fila = una factura mensual)
# Salida  : datos/internaciones.rds      (una fila = una internación = un N_AIH)
#           salidas/columnas_descartadas.csv, salidas/flujo_datos.csv

# Est-ce que Mariah Carey a ete deja degele ?

library(dplyr)
dir.create("salidas", showWarnings = FALSE)

num <- function(x) suppressWarnings(as.numeric(x))
# useBytes = TRUE evita el error de texto UTF-8 inválido en campos de texto libre
vacio <- function(x) is.na(x) | !grepl("[^[:space:]]", x, useBytes = TRUE)

raw <- readRDS(file.path("datos", "sih_f30_f39.rds"))
flujo <- tibble(paso = "Filas descargadas (F30-F39, archivos 2024-2025)", n = nrow(raw))

# ---- 1. Columnas a descartar ------------------------------------------------
perfil <- tibble(
  variable   = names(raw),
  pct_vacio  = sapply(raw, function(x) 100 * mean(vacio(x))),
  n_distinto = sapply(raw, function(x) n_distinct(x[!vacio(x)]))
)
# Identificadores administrativos o texto libre
manual <- c("AUD_JUST", "SIS_JUST", "CGC_HOSP", "CNPJ_MANT",
            "SEQUENCIA", "REMESSA", "CEP")
descartar <- perfil %>%
  mutate(motivo = case_when(
    pct_vacio >= 99.9     ~ "casi vacía (>= 99,9 %)",
    n_distinto <= 1       ~ "constante",
    variable %in% manual  ~ "identificador administrativo o texto libre",
    TRUE                  ~ NA_character_
  )) %>%
  filter(!is.na(motivo), variable != "N_AIH")      # N_AIH se conserva como llave
write.csv(descartar, file.path("salidas", "columnas_descartadas.csv"), row.names = FALSE)
cat("Columnas descartadas:", nrow(descartar), "de", ncol(raw), "\n")
print(count(descartar, motivo))

x <- raw %>% select(-any_of(descartar$variable))
rm(raw); invisible(gc())

# ---- 2. Tipos: números y fechas --------------------------------------------
cols_num <- intersect(
  c("DIAS_PERM", "QT_DIARIAS", "VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI",
    "US_TOT", "UTI_MES_TO", "DIAR_ACOM", "VAL_SH_FED", "VAL_SP_FED",
    "VAL_SH_GES", "VAL_SP_GES", "MORTE", "IDADE"),
  names(x))
x <- x %>%
  mutate(across(all_of(cols_num), num),
         f_inter = as.Date(DT_INTER, "%Y%m%d"),
         f_saida = as.Date(DT_SAIDA, "%Y%m%d"),
         f_nasc  = as.Date(NASC, "%Y%m%d"))

# ---- 3. Edad en años -------------------------------------------------------
# COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = más de 100 años 
# IDADE = años por encima de 100? Se contrasta con la fecha de nacimiento.
x <- x %>%
  mutate(
    edad_idade = case_when(
      COD_IDADE == "4" ~ IDADE,
      COD_IDADE == "3" ~ IDADE / 12,
      COD_IDADE == "2" ~ IDADE / 365,
      COD_IDADE == "5" ~ 100 + IDADE,
      TRUE ~ NA_real_),
    edad_nasc = floor(as.numeric(f_inter - f_nasc) / 365.25)
  )
cat("\nRegistros con edad atípica (COD_IDADE != 4 o edad > 110):\n")
print(x %>% filter(COD_IDADE != "4" | edad_idade > 110) %>%
        select(COD_IDADE, IDADE, edad_idade, NASC, DT_INTER, edad_nasc), n = Inf)
cat("Filas donde edad (IDADE) y edad (NASC) difieren en más de 1 año:",
    sum(abs(x$edad_idade - x$edad_nasc) > 1, na.rm = TRUE), "\n")
# Decisión: una edad > 110 años se considera error de captura -> NA
x <- x %>% mutate(edad_anios = if_else(edad_idade > 110, NA_real_, edad_idade))

# ---- 4. De factura mensual a internación -----------------------------------
# Cada N_AIH tiene a lo sumo UNA fila IDENT 1 (ingreso) y filas IDENT 5
# (continuaciones mensuales). Costo y días se SUMAN; los atributos del
# paciente, hospital y diagnóstico se toman de la fila de ingreso.
tramos <- x %>%
  arrange(N_AIH, f_saida) %>%
  group_by(N_AIH) %>%
  summarise(
    n_tramos   = n(),
    fin        = max(f_saida),
    dias_total = sum(DIAS_PERM, na.rm = TRUE),
    qt_diarias = sum(QT_DIARIAS, na.rm = TRUE),
    uti_dias   = sum(UTI_MES_TO, na.rm = TRUE),
    val_tot    = sum(VAL_TOT, na.rm = TRUE),
    val_sh     = sum(VAL_SH, na.rm = TRUE),
    val_sp     = sum(VAL_SP, na.rm = TRUE),
    val_uti    = sum(VAL_UTI, na.rm = TRUE),
    us_tot     = sum(US_TOT, na.rm = TRUE),
    val_sh_fed = sum(VAL_SH_FED, na.rm = TRUE),
    val_sp_fed = sum(VAL_SP_FED, na.rm = TRUE),
    val_sh_ges = sum(VAL_SH_GES, na.rm = TRUE),
    val_sp_ges = sum(VAL_SP_GES, na.rm = TRUE),
    morte      = suppressWarnings(max(MORTE, na.rm = TRUE)),
    cobranca_final = last(COBRANCA),
    .groups = "drop"
  )

ingreso <- x %>%
  filter(IDENT == "1") %>%
  select(-any_of(c("IDENT", "DIAS_PERM", "QT_DIARIAS", "VAL_TOT", "VAL_SH",
                   "VAL_SP", "VAL_UTI", "US_TOT", "UTI_MES_TO", "MORTE",
                   "COBRANCA", "DT_SAIDA", "f_saida", "VAL_SH_FED",
                   "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "IDADE",
                   "edad_idade", "edad_nasc", "f_nasc")))
stopifnot(!anyDuplicated(ingreso$N_AIH))

# N_AIH sin fila de ingreso (su primer tramo se procesó antes de 2024)
# se excluyen. no se puede reconstruir su costo total ni sus atributos.
sin_ingreso <- tramos %>% anti_join(ingreso, by = "N_AIH")
internaciones <- ingreso %>% inner_join(tramos, by = "N_AIH")

flujo <- bind_rows(
  flujo,
  tibble(paso = "N_AIH distintos (internaciones)", n = n_distinct(x$N_AIH)),
  tibble(paso = "Excluidas: sin fila de ingreso (IDENT 1)", n = -nrow(sin_ingreso)),
  tibble(paso = "Internaciones consolidadas", n = nrow(internaciones)))
print(flujo)
write.csv(flujo, file.path("salidas", "flujo_datos.csv"), row.names = FALSE)

# ---- 5. Coherencia de fechas y días ----------------------------------------
internaciones <- internaciones %>%
  mutate(dias_calendario = as.numeric(fin - f_inter),
         dias_incoherentes = dias_total != dias_calendario)
cat("\nInternaciones con sum(DIAS_PERM) != fin - ingreso:",
    sum(internaciones$dias_incoherentes), "\n")
cat("Internaciones multi-tramo:", sum(internaciones$n_tramos > 1), "\n")

# Posible censura a la derecha: internaciones que terminan en dic-2025
internaciones <- internaciones %>% mutate(posible_abierta = fin >= as.Date("2025-12-01"))
cat("\nÚltimo tramo en dic-2025 (posiblemente aún abiertas), por COBRANCA final:\n")
print(table(cobranca_final = internaciones$cobranca_final,
            dic2025 = internaciones$posible_abierta))

# ---- 6. Costo: ceros y extremos --------------------------------------------
internaciones <- internaciones %>% mutate(cero = val_tot == 0)
cat("\nInternaciones con costo total 0:", sum(internaciones$cero),
    sprintf("(%.1f %%)\n", 100 * mean(internaciones$cero)))
cat("Cuantiles de val_tot (todas):\n")
print(quantile(internaciones$val_tot, c(0, .25, .5, .75, .95, .99, .999, 1)))
cat("Cuantiles de val_tot (solo > 0):\n")
print(quantile(internaciones$val_tot[!internaciones$cero],
               c(0, .25, .5, .75, .95, .99, .999, 1)))

# Donde se concentran los ceros? (para decidir su tratamiento)
resumen_cero <- function(var) {
  internaciones %>%
    group_by(.data[[var]]) %>%
    summarise(n = n(), pct_cero = round(100 * mean(cero), 1), .groups = "drop") %>%
    arrange(desc(n))
}
for (v in c("NAT_JUR", "GESTAO", "ESPEC", "CAR_INT")) {
  if (v %in% names(internaciones)) { cat("\nCeros por", v, "\n"); print(resumen_cero(v), n = 15) }
}
cat("\nCeros por estado (archivo)\n")
print(resumen_cero("uf_archivo"), n = 27)

saveRDS(internaciones, file.path("datos", "internaciones.rds"))
cat("\nGuardado datos/internaciones.rds:", nrow(internaciones), "filas x",
    ncol(internaciones), "columnas\n")
