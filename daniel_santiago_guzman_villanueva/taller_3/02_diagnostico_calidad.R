# Taller 3 - Diagnóstico de calidad de datos (sección 4.1) y pista de proxies (4.3)
# On est deja en l'an 4027 ? Non ? Il manque encore un mois ? :c

library(dplyr)

base <- readRDS(file.path("datos", "sih_f30_f39.rds"))

# ---- 0. Codificación de texto --------------------------------------------
# Corregir formato de latin1 a UTF-8
invalidas <- sapply(base, function(x) if (is.character(x)) sum(!validUTF8(x)) else 0L)
cat("Columnas con texto UTF-8 inválido:\n")
print(invalidas[invalidas > 0])

base <- base %>%
  mutate(across(where(is.character), function(x) {
    mala <- !validUTF8(x)
    if (any(mala)) x[mala] <- iconv(x[mala], from = "latin1", to = "UTF-8", sub = "")
    x
  }))
cat("Inválidas tras la conversión:",
    sum(sapply(base, function(x) if (is.character(x)) sum(!validUTF8(x)) else 0L)), "\n")

# fetch_datasus(as_character = TRUE) deja TODO como texto. Se convierte a número
# o fecha donde corresponde.
vacio <- function(x) is.na(x) | trimws(x) == ""
num   <- function(x) suppressWarnings(as.numeric(x))

# ---- 1. Cobertura: 27 UF x 24 meses --------------------------------------
# (Los 648 archivos ya se verificaron en la descarga; aquí se ve cuántas
#  internaciones F30-F39 hay en cada combinación. Un 0 puede ser real.)
cobertura <- base %>% count(uf_archivo, anio_archivo, mes_archivo)
cat("Combinaciones UF-año-mes con al menos 1 registro:", nrow(cobertura), "de 648\n")
print(cobertura %>% count(anio_archivo, wt = n, name = "filas"))
print(base %>% count(uf_archivo, name = "filas") %>% arrange(filas), n = 27)

# ---- 2. Columnas vacías, constantes o identificadores --------------------
perfil <- tibble(
  variable   = names(base),
  pct_vacio  = sapply(base, function(x) round(100 * mean(vacio(x)), 1)),
  n_distinto = sapply(base, function(x) n_distinct(x[!vacio(x)]))
) %>%
  mutate(clase = case_when(
    pct_vacio == 100          ~ "vacía",
    n_distinto <= 1           ~ "constante",
    n_distinto > 0.5 * nrow(base) ~ "posible identificador",
    TRUE                      ~ "variable"
  ))
print(perfil %>% count(clase))
print(perfil %>% filter(clase != "variable"), n = Inf)
print(perfil %>% filter(clase == "variable", pct_vacio > 0) %>%
        arrange(desc(pct_vacio)), n = Inf)

# ---- 3. Edad a una sola unidad (años) ------------------------------------
print(count(base, COD_IDADE))
base <- base %>%
  mutate(
    idade_n   = num(IDADE),
    edad_anios = case_when(
      COD_IDADE == "4" ~ idade_n,
      COD_IDADE == "3" ~ idade_n / 12,
      COD_IDADE == "2" ~ idade_n / 365,
      COD_IDADE == "5" ~ 100 + idade_n,   # supuesto: IDADE = años por encima de 100
      TRUE ~ NA_real_
    )
  )
print(summary(base$edad_anios))
print(table(cut(base$edad_anios, c(-Inf, 0, 12, 17, 64, 100, Inf)), useNA = "ifany"))

# ---- 4. Fechas y días de permanencia -------------------------------------
base <- base %>%
  mutate(
    f_inter = as.Date(DT_INTER, "%Y%m%d"),
    f_saida = as.Date(DT_SAIDA, "%Y%m%d"),
    dias_perm_n = num(DIAS_PERM),
    dias_calc   = as.numeric(f_saida - f_inter)
  )
cat("Fechas no interpretables: inter =", sum(is.na(base$f_inter)),
    " saida =", sum(is.na(base$f_saida)), "\n")
cat("Salida anterior a ingreso:", sum(base$dias_calc < 0, na.rm = TRUE), "\n")
cat("DIAS_PERM == salida - ingreso:", mean(base$dias_perm_n == base$dias_calc, na.rm = TRUE), "\n")
print(table(diferencia = base$dias_perm_n - base$dias_calc, useNA = "ifany") %>%
        sort(decreasing = TRUE) %>% head(10))
print(summary(base$dias_perm_n))
print(range(base$f_inter, na.rm = TRUE))   # hay ingresos fuera de 2024-2025?
print(table(format(base$f_inter, "%Y"), useNA = "ifany"))

# ---- 5. Registros repetidos (N_AIH) --------------------------------------
cat("Filas:", nrow(base), " N_AIH distintos:", n_distinct(base$N_AIH), "\n")
print(count(base, IDENT))
rep <- base %>% count(N_AIH) %>% filter(n > 1)
cat("N_AIH repetidos:", nrow(rep), " filas implicadas:", sum(rep$n), "\n")
if (nrow(rep) > 0) {
  print(table(rep$n))
  # ¿los repetidos son filas idénticas, o difieren (p. ej. otro mes/costo)?
  ejemplo <- base %>% filter(N_AIH %in% head(rep$N_AIH, 5)) %>%
    arrange(N_AIH, f_inter) %>%
    select(N_AIH, IDENT, uf_archivo, anio_archivo, mes_archivo,
           DT_INTER, DT_SAIDA, DIAS_PERM, VAL_TOT)
  print(ejemplo, n = Inf)
  cat("Filas completamente idénticas:", sum(duplicated(base)), "\n")
}

# ---- 6. VAL_TOT: nulos y extremos ----------------------------------------
base <- base %>% mutate(val_tot = num(VAL_TOT))
cat("VAL_TOT NA:", sum(is.na(base$val_tot)),
    " = 0:", sum(base$val_tot == 0, na.rm = TRUE),
    " < 0:", sum(base$val_tot < 0, na.rm = TRUE), "\n")
print(quantile(base$val_tot, c(0, .01, .05, .25, .5, .75, .95, .99, .999, 1), na.rm = TRUE))
cat("Media:", mean(base$val_tot, na.rm = TRUE),
    " DE:", sd(base$val_tot, na.rm = TRUE), "\n")
print(base %>% arrange(desc(val_tot)) %>%
        select(val_tot, dias_perm_n, edad_anios, IDENT, uf_archivo) %>% head(10))

# ---- 7. Pista de proxies del costo ---------------------------------------
# Variables que contienen o reexpresan VAL_TOT: componentes de pago, dólares, ...
cands <- intersect(c("VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                     "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                     "QT_DIARIAS", "DIAS_PERM", "UTI_MES_TO", "DIAR_ACOM"),
                   names(base))
nums <- base %>% select(all_of(cands)) %>% mutate(across(everything(), num))
nums$VAL_TOT <- base$val_tot
print(round(cor(nums, use = "pairwise.complete.obs")[, "VAL_TOT"], 4))
if (all(c("VAL_SH", "VAL_SP") %in% cands)) {
  cat("Máx |VAL_TOT - (VAL_SH+VAL_SP)|:",
      max(abs(nums$VAL_TOT - nums$VAL_SH - nums$VAL_SP), na.rm = TRUE), "\n")
}
if ("US_TOT" %in% cands) {
  print(summary(nums$US_TOT / nums$VAL_TOT))   # cociente casi constante. tipo de cambio?
}

