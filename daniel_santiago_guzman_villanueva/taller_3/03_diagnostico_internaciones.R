# Taller 3 - Diagnóstico 2

library(dplyr)
num <- function(x) suppressWarnings(as.numeric(x))

cols <- c("N_AIH", "IDENT", "uf_archivo", "anio_archivo", "mes_archivo",
          "DT_INTER", "DT_SAIDA", "DIAS_PERM", "QT_DIARIAS", "VAL_TOT",
          "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_SH_FED", "VAL_SP_FED",
          "VAL_SH_GES", "VAL_SP_GES", "US_TOT", "UTI_MES_TO", "COBRANCA",
          "ESPEC", "CNES", "NASC", "SEXO", "MUNIC_RES", "DIAG_PRINC",
          "PROC_REA", "CAR_INT")

base <- readRDS(file.path("datos", "sih_f30_f39.rds")) %>%
  select(any_of(cols)) %>%
  mutate(
    across(any_of(c("DIAS_PERM", "QT_DIARIAS", "VAL_TOT", "VAL_SH", "VAL_SP",
                    "VAL_UTI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES",
                    "VAL_SP_GES", "US_TOT", "UTI_MES_TO")), num),
    f_inter = as.Date(DT_INTER, "%Y%m%d"),
    f_saida = as.Date(DT_SAIDA, "%Y%m%d")
  )

# ---- A. ¿Los ingresos anteriores a 2024 son continuaciones (IDENT 5)? -----
cat("\n== A. IDENT según año de ingreso ==\n")
print(table(IDENT = base$IDENT, anio_ingreso = format(base$f_inter, "%Y")))

# ---- B. Una fila por N_AIH: ¿suman los tramos la internación completa? ----
por_aih <- base %>%
  group_by(N_AIH) %>%
  summarise(
    filas = n(), n_ident1 = sum(IDENT == "1"),
    inicio = min(f_inter), fin = max(f_saida),
    dias_suma = sum(DIAS_PERM, na.rm = TRUE),
    dias_calendario = as.numeric(max(f_saida) - min(f_inter)),
    costo_suma = sum(VAL_TOT, na.rm = TRUE),
    n_sexo = n_distinct(SEXO), n_nasc = n_distinct(NASC),
    n_cnes = n_distinct(CNES), n_diag = n_distinct(DIAG_PRINC),
    n_uf = n_distinct(uf_archivo), n_ingreso = n_distinct(f_inter),
    .groups = "drop"
  )

cat("\n== B. Estructura por N_AIH ==\n")
print(table(n_ident1 = por_aih$n_ident1))                 # 0 = sin fila de inicio
cat("N_AIH sin fila IDENT 1 (empezaron antes de 2024):",
    sum(por_aih$n_ident1 == 0), "\n")
multi <- por_aih %>% filter(filas > 1, n_ident1 == 1)
cat("N_AIH con varias filas y un IDENT 1:", nrow(multi), "\n")
cat("  sum(DIAS_PERM) == fin - inicio:", mean(multi$dias_suma == multi$dias_calendario), "\n")
cat("Proporción de N_AIH cuyo atributo cambia entre filas (debería ser ~0):\n")
print(round(sapply(por_aih %>% select(n_sexo:n_ingreso), function(x) mean(x > 1)), 4))

# ---- C. Costos en cero ------------------------------------------------------
base <- base %>% mutate(cero = VAL_TOT == 0)
cat("\n== C. VAL_TOT = 0 ==\n")
print(table(IDENT = base$IDENT, cero = base$cero))
print(summary(base$DIAS_PERM[base$cero]))
hosp <- base %>% group_by(CNES) %>%
  summarise(n = n(), ceros = sum(cero), .groups = "drop")
cat("Hospitales con TODAS sus filas en cero:", sum(hosp$ceros == hosp$n),
    "(filas:", sum(hosp$n[hosp$ceros == hosp$n]), ")\n")
cat("Hospitales con ceros y no-ceros:", sum(hosp$ceros > 0 & hosp$ceros < hosp$n), "\n")
cat("N_AIH cuyo costo total sumado es 0:", sum(por_aih$costo_suma == 0), "\n")
print(base %>% count(COBRANCA, cero) %>% tidyr::pivot_wider(
  names_from = cero, values_from = n, values_fill = 0), n = 30)

# ---- D. Cómo terminan las internaciones (¿siguen abiertas en dic. 2025?) --
ultima <- base %>% arrange(N_AIH, f_saida) %>%
  group_by(N_AIH) %>% slice_tail(n = 1) %>% ungroup()
cat("\n== D. COBRANCA de la última fila de cada N_AIH ==\n")
print(count(ultima, COBRANCA, sort = TRUE), n = 30)
cat("Última salida en dic-2025:", sum(ultima$f_saida >= as.Date("2025-12-01")), "\n")

# ---- E. Proxies: ¿qué completa VAL_TOT? ------------------------------------
cat("\n== E. Proxies ==\n")
res <- base$VAL_TOT - base$VAL_SH - base$VAL_SP
cat("VAL_TOT == VAL_SH + VAL_SP (±0.01):", mean(abs(res) < 0.01), "\n")
print(summary(res[abs(res) >= 0.01]))
cat("VAL_TOT == VAL_SH + VAL_SP + VAL_UTI (±0.01):",
    mean(abs(res - base$VAL_UTI) < 0.01), "\n")
cat("QT_DIARIAS == DIAS_PERM:", mean(base$QT_DIARIAS == base$DIAS_PERM, na.rm = TRUE), "\n")
cat("Costo por día de permanencia:\n")
print(summary((base$VAL_TOT / base$DIAS_PERM)[base$VAL_TOT > 0 & base$DIAS_PERM > 0]))
cat("US_TOT / VAL_TOT por mes de salida (¿tipo de cambio?):\n")
print(base %>% filter(VAL_TOT > 0) %>%
        mutate(r = US_TOT / VAL_TOT, mes = format(f_saida, "%Y-%m")) %>%
        group_by(mes) %>% summarise(media = mean(r), de = sd(r), .groups = "drop"),
      n = 30)

# ---- F. Los costos más altos: ¿qué los explica? ----------------------------
cat("\n== F. Top 10 de costo ==\n")
print(base %>% arrange(desc(VAL_TOT)) %>%
        select(VAL_TOT, DIAS_PERM, UTI_MES_TO, VAL_UTI, ESPEC, PROC_REA, CAR_INT, IDENT) %>%
        head(10))
