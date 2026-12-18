# Utilidades compartidas: rutas, códigos, métricas y estilo de los gráficos.

suppressPackageStartupMessages({
  library(data.table)
  library(ggplot2)
})

ruta_datos <- function(...) file.path("data", ...)
ruta_salida <- function(...) file.path("output", ...)

# WAPE: error porcentual ponderado por el costo observado.
wape <- function(real, predicho) {
  ok <- is.finite(real) & is.finite(predicho)
  100 * sum(abs(real[ok] - predicho[ok])) / sum(real[ok])
}

# Error absoluto medio y R2 para acompañar el WAPE.
mae <- function(real, predicho) mean(abs(real - predicho), na.rm = TRUE)
r2 <- function(real, predicho) {
  ss_res <- sum((real - predicho)^2, na.rm = TRUE)
  ss_tot <- sum((real - mean(real, na.rm = TRUE))^2, na.rm = TRUE)
  1 - ss_res / ss_tot
}

# Regiones de Brasil por unidad federativa.
regiones <- c(
  AC = "Norte", AP = "Norte", AM = "Norte", PA = "Norte", RO = "Norte",
  RR = "Norte", TO = "Norte",
  AL = "Nordeste", BA = "Nordeste", CE = "Nordeste", MA = "Nordeste",
  PB = "Nordeste", PE = "Nordeste", PI = "Nordeste", RN = "Nordeste",
  SE = "Nordeste",
  DF = "Centro-Oeste", GO = "Centro-Oeste", MT = "Centro-Oeste",
  MS = "Centro-Oeste",
  ES = "Sudeste", MG = "Sudeste", RJ = "Sudeste", SP = "Sudeste",
  PR = "Sul", RS = "Sul", SC = "Sul"
)

uf_de_codigo <- function(codigo) {
  # El código IBGE de municipio tiene 6 o 7 dígitos; los dos primeros son la UF.
  substr(as.character(codigo), 1, 2)
}

codigos_uf <- c(
  "11" = "RO", "12" = "AC", "13" = "AM", "14" = "RR", "15" = "PA",
  "16" = "AP", "17" = "TO", "21" = "MA", "22" = "PI", "23" = "CE",
  "24" = "RN", "25" = "PB", "26" = "PE", "27" = "AL", "28" = "SE",
  "29" = "BA", "31" = "MG", "32" = "ES", "33" = "RJ", "35" = "SP",
  "41" = "PR", "42" = "SC", "43" = "RS", "50" = "MS", "51" = "MT",
  "52" = "GO", "53" = "DF"
)

uf_sigla_de_codigo <- function(codigo) {
  unname(codigos_uf[uf_de_codigo(codigo)])
}

# Códigos oficiales del SIH.
rotulos <- list(
  sexo = c("1" = "Masculino", "3" = "Femenino", "0" = "Ignorado", "9" = "Ignorado"),
  raca = c("01" = "Blanca", "02" = "Negra", "03" = "Parda", "04" = "Amarilla",
           "05" = "Indígena", "99" = "Sin información"),
  car_int = c("01" = "Electiva", "02" = "Urgencia", "03" = "Accidente",
              "04" = "Otros", "05" = "Otros", "06" = "Otros", "07" = "Otros",
              "08" = "Otros", "09" = "Otros"),
  complex = c("01" = "Media", "02" = "Media", "03" = "Alta"),
  morte = c("0" = "Vivo", "1" = "Óbito"),
  espec = c("01" = "Cirúrgica", "02" = "Obstétrica", "03" = "Clínica",
            "04" = "Pediátrica", "05" = "Crónica", "06" = "Psiquiátrica",
            "07" = "Rehabilitación", "08" = "Otros", "09" = "Otros")
)

etiquetar <- function(x, tabla) {
  x <- as.character(x)
  out <- unname(tabla[x])
  out[is.na(out)] <- "Sin información"
  out
}

tema_taller <- function(base_size = 11) {
  theme_minimal(base_size = base_size) +
    theme(
      plot.title = element_text(face = "bold", size = base_size + 1),
      plot.subtitle = element_text(colour = "grey35"),
      panel.grid.minor = element_blank(),
      legend.position = "bottom",
      plot.caption = element_text(colour = "grey45", hjust = 0)
    )
}

paleta <- c("#1B4F72", "#2E86C1", "#48C9B0", "#F4D03F", "#E67E22",
            "#C0392B", "#7D3C98", "#5D6D7E")

guardar_fig <- function(grafico, nombre, ancho = 8, alto = 5) {
  dir.create(ruta_salida("figuras"), recursive = TRUE, showWarnings = FALSE)
  ggsave(ruta_salida("figuras", nombre), grafico, width = ancho, height = alto,
         dpi = 150, bg = "white")
  invisible(grafico)
}

guardar_tabla <- function(tabla, nombre) {
  dir.create(ruta_salida("tablas"), recursive = TRUE, showWarnings = FALSE)
  utils::write.csv(tabla, ruta_salida("tablas", nombre), row.names = FALSE)
  invisible(tabla)
}
