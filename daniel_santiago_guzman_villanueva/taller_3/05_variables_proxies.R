# Taller 3 - Población de modelamiento, construcción de variables (4.2)
#            y evidencia de proxies (4.3)
# Entrada : datos/internaciones.rds   (salida de 04_limpieza.R)
# Salida  : datos/modelo_base.rds, salidas/flujo_modelo.csv,
#           salidas/proxies_evidencia.csv

# Quoi ? J'ai rien a dire

library(dplyr)
dir.create("salidas", showWarnings = FALSE)
vacio <- function(x) is.na(x) | !grepl("[^[:space:]]", x, useBytes = TRUE)

# ---- Parámetros de decisión --------------------------------------------------
ESPEC_SIN_VALOR <- "87"                       # leito de salud mental: AIH con valor 0
COD_PERMANENCIA <- c("21", "22", "23", "24", "25")  
EDAD_MIN        <- 1                          # años

d <- readRDS(file.path("datos", "internaciones.rds"))
flujo <- tibble(paso = "Internaciones consolidadas (04_limpieza.R)", n = nrow(d))

quitar <- function(d, cond, etiqueta) {
  n0 <- nrow(d)
  d <- d[!(cond %in% TRUE), ]
  flujo <<- bind_rows(flujo, tibble(paso = etiqueta, n = -(n0 - nrow(d))))
  d
}

# ---- 1. Población de modelamiento ------------------------------------------
d <- quitar(d, d$ESPEC == ESPEC_SIN_VALOR,
            "Excluidas: ESPEC 87 (AIH sin valor, costo no observado)")
d <- quitar(d, d$cobranca_final %in% COD_PERMANENCIA,
            "Excluidas: terminan en 'permanencia' (costo parcial/incompleto)")
d <- quitar(d, d$edad_anios < EDAD_MIN,
            "Excluidas: edad < 1 año (inconsistente con el diagnóstico)")
flujo <- bind_rows(flujo, tibble(paso = "Población de modelamiento", n = nrow(d)))
print(flujo)
write.csv(flujo, file.path("salidas", "flujo_modelo.csv"), row.names = FALSE)
cat("Costos en cero que quedan:", sum(d$val_tot == 0), "\n")

# ---- 2. Construcción de variables ------------------------------------------
uf_lookup <- c("11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
               "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
               "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
               "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
               "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
               "52" = "GO", "53" = "DF")
region_lookup <- c("1" = "Norte", "2" = "Nordeste", "3" = "Sudeste",
                   "4" = "Sul", "5" = "Centro-Oeste")
raza_lookup <- c("01" = "blanca", "02" = "negra", "03" = "parda",
                 "04" = "amarilla", "05" = "indigena", "99" = "sin informacion")

sec <- intersect(paste0("DIAGSEC", 1:5), names(d))
n_sec <- rowSums(sapply(d[sec], function(x) !vacio(x)))

d <- d %>%
  mutate(
    # lugar (según el municipio del HOSPITAL, código IBGE)
    uf_hosp   = unname(uf_lookup[substr(MUNIC_MOV, 1, 2)]),
    region    = unname(region_lookup[substr(MUNIC_MOV, 1, 1)]),
    # paciente
    sexo      = case_when(SEXO == "1" ~ "M", SEXO == "3" ~ "F", TRUE ~ "ignorado"),
    raza      = coalesce(unname(raza_lookup[RACA_COR]), "otro"),
    grupo_edad = cut(edad_anios, breaks = c(0, 12, 18, 30, 45, 60, Inf),
                     labels = c("<12", "12-17", "18-29", "30-44", "45-59", "60+"),
                     right = FALSE),
    # tiempo
    anio_ingreso = as.integer(format(f_inter, "%Y")),
    mes_ingreso  = as.integer(format(f_inter, "%m")),
    dia_semana   = as.integer(format(f_inter, "%u")),   # 1 = lunes ... 7 = domingo
    fin_semana   = dia_semana >= 6,
    # desplazamiento
    fuera_municipio = MUNIC_RES != MUNIC_MOV,
    fuera_uf        = substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2),
    # diagnóstico
    diag3         = substr(DIAG_PRINC, 1, 3),
    n_dx_sec      = n_sec,
    tiene_dx_sec  = n_sec > 0,
    letra_dx_sec  = if_else(!vacio(DIAGSEC1), substr(DIAGSEC1, 1, 1), "ninguno"),
    # UCI (solo indicador. días de UCI como candidato a proxy)
    uso_uci = uti_dias > 0
  ) %>%
  group_by(CNES) %>%
  mutate(n_int_hosp = n()) %>%      # tamaño del hospital en la muestra
  ungroup()

cat("\nControles de las variables nuevas:\n")
print(table(d$sexo)); print(table(d$raza)); print(table(d$region, useNA = "ifany"))
print(table(d$grupo_edad, useNA = "ifany"))
print(table(d$tiene_dx_sec)); print(table(d$uso_uci))
cat("uf_hosp sin asignar:", sum(is.na(d$uf_hosp)), "\n")

# ---- 3. Evidencia de proxies (4.3) -----------------------------------------
cand <- intersect(c("val_sh", "val_sp", "us_tot", "val_uti", "val_sh_fed",
                    "val_sp_fed", "val_sh_ges", "val_sp_ges", "dias_total",
                    "qt_diarias", "uti_dias"), names(d))
evidencia <- tibble(
  variable    = cand,
  correlacion = sapply(cand, function(v)
    suppressWarnings(cor(d[[v]], d$val_tot, use = "pairwise.complete.obs")))
) %>% arrange(desc(abs(correlacion)))
print(evidencia)
write.csv(evidencia, file.path("salidas", "proxies_evidencia.csv"), row.names = FALSE)

cat("\nVAL_TOT == VAL_SH + VAL_SP (±0.01):",
    mean(abs(d$val_tot - d$val_sh - d$val_sp) < 0.01), "\n")
cat("US_TOT / VAL_TOT:\n"); print(summary(d$us_tot / d$val_tot))
cat("\nDistribución de val_tot en la población de modelamiento:\n")
print(quantile(d$val_tot, c(0, .25, .5, .75, .95, .99, .999, 1)))
cat("Media:", mean(d$val_tot), " Mediana:", median(d$val_tot), "\n")

saveRDS(d, file.path("datos", "modelo_base.rds"))
cat("\nGuardado datos/modelo_base.rds:", nrow(d), "filas x", ncol(d), "columnas\n")
