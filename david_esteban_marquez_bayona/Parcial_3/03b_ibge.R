# =============================================================================
# 03b_ibge.R — Integración de fuentes: características del municipio (IBGE)
# Taller 3 · Minería de Datos · Colelitiasis (CIE-10 K80) · SIH-RD 2024–2025
#
# Descarga del SIDRA/IBGE (paquete sidrar):
#   - Tabla 6579: población residente estimada por municipio (1 de julio).
#   - Tabla 5938: PIB de los municipios a precios corrientes (base 2010).
#     La tabla no trae el PIB per cápita; se calcula como PIB / población del
#     mismo año.
# Cruza esos datos con el municipio de residencia (MUNIC_RES) y el del hospital
# (MUNIC_MOV). En el SIH los códigos tienen 6 dígitos; el IBGE usa 7 (el último
# es dígito verificador), así que el cruce se hace con los 6 primeros.
#
# Entrada : data_limpia/k80_variables.parquet (generado por 03_variables.R)
# Salida  : data/ibge_municipios.parquet          (descarga; no se sube)
#           data_limpia/k80_ibge.parquet           (variables IBGE por N_AIH)
#           resultados/descriptivo/ibge_*.csv, ibge_costo_tamano.png
#
# No modifica k80_variables.parquet: los modelos de 05 y 05b no cambian. El
# efecto de estas variables sobre el modelo se mide aparte en 05c_ibge.R.
# Requiere: install.packages("sidrar") (o renv::install("sidrar"); renv::snapshot())
# =============================================================================

library(sidrar)
library(arrow)
library(dplyr)
library(ggplot2)

dir.create("data", showWarnings = FALSE)
dir.create("resultados/descriptivo", recursive = TRUE, showWarnings = FALSE)

ANIO_POB <- "2024"   # población: punto medio del periodo 2024–2025
ANIO_PIB <- "2021"   # PIB municipal: año disponible en la serie base 2010 (tabla 5938);
                     # la población de ese mismo año se usa para el per cápita

# Capitales estatales, con el nombre tal como lo devuelve el SIDRA ("Nombre - UF")
capitales <- c("Porto Velho - RO", "Rio Branco - AC", "Manaus - AM", "Boa Vista - RR",
               "Belém - PA", "Macapá - AP", "Palmas - TO", "São Luís - MA",
               "Teresina - PI", "Fortaleza - CE", "Natal - RN", "João Pessoa - PB",
               "Recife - PE", "Maceió - AL", "Aracaju - SE", "Salvador - BA",
               "Belo Horizonte - MG", "Vitória - ES", "Rio de Janeiro - RJ",
               "São Paulo - SP", "Curitiba - PR", "Florianópolis - SC",
               "Porto Alegre - RS", "Campo Grande - MS", "Cuiabá - MT",
               "Goiânia - GO", "Brasília - DF")

# -----------------------------------------------------------------------------
# 1. Descarga (solo si no existe ya)
# -----------------------------------------------------------------------------
archivo_ibge <- "data/ibge_municipios.parquet"

if (!file.exists(archivo_ibge)) {
  leer_sidra <- function(api) {
    x <- get_sidra(api = api)
    if (is.null(x) || nrow(x) < 5000)
      stop("La consulta al SIDRA devolvió muy pocas filas: ", api)
    x
  }

  pob <- leer_sidra(sprintf("/t/6579/n6/all/v/all/p/%s,%s", ANIO_PIB, ANIO_POB))
  # Solo la variable 37 (PIB a precios corrientes): con v/all la consulta pide
  # ~256 mil valores y el SIDRA rechaza más de 100 mil por llamada.
  pib <- leer_sidra(sprintf("/t/5938/n6/all/v/37/p/%s", ANIO_PIB)) |>
    filter(grepl("^Produto Interno Bruto a preços correntes", `Variável`))

  stopifnot(n_distinct(pib$`Variável`) == 1,
            all(pib$`Unidade de Medida` == "Mil Reais"))

  pob_act <- pob |> filter(Ano == ANIO_POB) |>
    select(cod7 = `Município (Código)`, nombre = `Município`, pob = Valor)
  pob_pib <- pob |> filter(Ano == ANIO_PIB) |>
    select(cod7 = `Município (Código)`, pob_anio_pib = Valor)
  pib_mun <- pib |>
    select(cod7 = `Município (Código)`, pib_mil = Valor)

  mun <- pob_act |>
    left_join(pob_pib, by = "cod7") |>
    left_join(pib_mun, by = "cod7") |>
    mutate(cod6    = substr(cod7, 1, 6),
           pib_pc  = 1000 * pib_mil / pob_anio_pib,     # reales por habitante
           capital = nombre %in% capitales)

  stopifnot(sum(mun$capital) == 27, !anyDuplicated(mun$cod6))
  write_parquet(mun, archivo_ibge)
}

mun <- read_parquet(archivo_ibge)
nrow(mun)                                  # ≈ 5.570 municipios
summary(mun$pob)
summary(mun$pib_pc)                        # NA en municipios creados después de ANIO_PIB

# -----------------------------------------------------------------------------
# 2. Cruce con las internaciones
# -----------------------------------------------------------------------------
v <- read_parquet("data_limpia/k80_variables.parquet",
                  col_select = c("N_AIH", "VAL_TOT", "MUNIC_RES", "MUNIC_MOV",
                                 "fuera_municipio", "uso_uci", "caracter"))

i_res  <- match(substr(v$MUNIC_RES, 1, 6), mun$cod6)
i_hosp <- match(substr(v$MUNIC_MOV, 1, 6), mun$cod6)

cobertura <- tibble(
  campo        = c("MUNIC_RES (residencia)", "MUNIC_MOV (hospital)"),
  pct_cruzado  = round(100 * c(mean(!is.na(i_res)), mean(!is.na(i_hosp))), 2),
  n_sin_cruce  = c(sum(is.na(i_res)), sum(is.na(i_hosp)))
)
cobertura
write.csv(cobertura, "resultados/descriptivo/ibge_cobertura.csv", row.names = FALSE)

# Códigos sin cruce más frecuentes (p. ej. municipio ignorado o códigos antiguos)
head(sort(table(v$MUNIC_RES[is.na(i_res)]), decreasing = TRUE), 10)

tamano <- function(p) cut(p, breaks = c(-Inf, 20e3, 100e3, 500e3, Inf), right = FALSE,
                          labels = c("< 20 mil", "20–100 mil", "100–500 mil", "≥ 500 mil"))

ib <- tibble(
  N_AIH        = v$N_AIH,
  pob_res      = mun$pob[i_res],
  pob_hosp     = mun$pob[i_hosp],
  pib_pc_res   = mun$pib_pc[i_res],
  capital_res  = mun$capital[i_res],
  capital_hosp = mun$capital[i_hosp]
) |>
  mutate(tam_mun_res  = tamano(pob_res),
         tam_mun_hosp = tamano(pob_hosp))

write_parquet(ib, "data_limpia/k80_ibge.parquet")

# -----------------------------------------------------------------------------
# 3. Descriptivo: costo y desplazamiento según el municipio
# -----------------------------------------------------------------------------
d <- bind_cols(v, select(ib, -N_AIH))

resumen <- function(df, grupo) df |>
  group_by(grupo = {{ grupo }}) |>
  summarise(n              = n(),
            pct            = NA_real_,
            costo_medio    = round(mean(VAL_TOT), 0),
            costo_mediano  = round(median(VAL_TOT), 0),
            pct_fuera_mun  = round(100 * mean(fuera_municipio, na.rm = TRUE), 1),
            pct_urgencia   = round(100 * mean(caracter == "Urgencia"), 1),
            pct_uci        = round(100 * mean(uso_uci), 1),
            .groups = "drop") |>
  mutate(grupo = as.character(grupo),
         pct   = round(100 * n / sum(n), 1))

tab_res  <- resumen(d, tam_mun_res)
tab_hosp <- resumen(d, tam_mun_hosp)
tab_cap  <- resumen(d, if_else(capital_hosp, "Hospital en capital", "Hospital fuera de capital"))
tab_pib  <- d |>
  mutate(quintil_pib_pc = paste0("Q", ntile(pib_pc_res, 5))) |>
  resumen(quintil_pib_pc)                 # "QNA" = municipio sin PIB

tab_res; tab_hosp; tab_cap; tab_pib

write.csv(tab_res,  "resultados/descriptivo/ibge_costo_tamano_res.csv",  row.names = FALSE)
write.csv(tab_hosp, "resultados/descriptivo/ibge_costo_tamano_hosp.csv", row.names = FALSE)
write.csv(tab_cap,  "resultados/descriptivo/ibge_costo_capital.csv",     row.names = FALSE)
write.csv(tab_pib,  "resultados/descriptivo/ibge_costo_pib_quintil.csv", row.names = FALSE)

# Correlación de Spearman con el costo
correl <- tibble(
  variable = c("Población del municipio de residencia",
               "Población del municipio del hospital",
               "PIB per cápita del municipio de residencia"),
  spearman = round(c(
    cor(d$pob_res,    d$VAL_TOT, method = "spearman", use = "complete.obs"),
    cor(d$pob_hosp,   d$VAL_TOT, method = "spearman", use = "complete.obs"),
    cor(d$pib_pc_res, d$VAL_TOT, method = "spearman", use = "complete.obs")), 3)
)
correl
write.csv(correl, "resultados/descriptivo/ibge_correlaciones.csv", row.names = FALSE)

# Gráfico: costo medio y mediano por tamaño del municipio (residencia y hospital)
graf <- bind_rows(mutate(tab_res,  municipio = "De residencia"),
                  mutate(tab_hosp, municipio = "Del hospital")) |>
  filter(!is.na(grupo), grupo != "NA") |>
  mutate(grupo = factor(grupo, levels = levels(ib$tam_mun_res))) |>
  tidyr::pivot_longer(c(costo_medio, costo_mediano), names_to = "medida",
                      values_to = "costo") |>
  mutate(medida = if_else(medida == "costo_medio", "Media", "Mediana"))

g <- ggplot(graf, aes(grupo, costo, fill = medida)) +
  geom_col(position = "dodge") +
  facet_wrap(~ municipio) +
  scale_y_continuous(labels = scales::label_number(big.mark = ".", decimal.mark = ",")) +
  labs(x = "Población del municipio (IBGE)", y = "Costo por internación (R$)", fill = NULL,
       title = "Costo de la internación según el tamaño del municipio") +
  theme_minimal() +
  theme(legend.position = "bottom")
ggsave("resultados/descriptivo/ibge_costo_tamano.png", g, width = 9, height = 5, dpi = 150)
