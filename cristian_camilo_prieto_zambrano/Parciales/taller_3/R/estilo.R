# =============================================================================
# estilo.R
# Estilo común de las figuras del taller: tipografía, paleta y tema de ggplot2.
#
# Paleta (validada para daltonismo con todas las parejas posibles):
#   - Categórica: azul, naranja, aguamarina, en ese orden fijo. Nunca más de
#     tres colores de categoría en una misma figura; si hay más categorías,
#     se usa un solo color o se separa en paneles.
#   - Secuencial (magnitud): un solo tono, azul claro -> azul oscuro.
#   - Divergente (bajo / alto, resta / suma): azul <-> gris <-> rojo.
#   - Textos en grises neutros; el color se reserva para los datos.
# =============================================================================

library(ggplot2)

COL <- list(
  azul      = "#257de0",
  naranja   = "#f47230",
  agua      = "#00b894",
  rojo      = "#ec4647",
  gris_dato = "#b9b9b9",   # categorías de contexto (resaltar una, atenuar el resto)
  tinta     = "#191919",   # títulos y valores
  tinta2    = "#666666",   # ejes, leyendas, subtítulos
  rejilla   = "#e7e7e7",
  eje       = "#c2c2c2"
)
CATEGORICA  <- c(COL$azul, COL$naranja, COL$agua)
SECUENCIAL  <- c("#cce3fd", "#84b9f3", "#338ced", "#1b64be", "#0e3d7e")
DIVERGENTE  <- c(bajo = COL$azul, medio = "#d9d9d9", alto = COL$rojo)
ORDINAL     <- function(n) grDevices::colorRampPalette(c("#84b9f3", "#0e3d7e"))(n)

FUENTE_DATOS <- "Fuente: SIH-RD/DATASUS, internaciones por ACV (CIE-10 I60–I64) pagadas en 2024–2025."

# Tipografía: Segoe UI en Windows (vía ragg); si no está, la sans del sistema.
TIPO <- if (.Platform$OS.type == "windows") "Segoe UI" else "sans"

tema_taller <- function(base = 11, rejilla = c("y", "x", "ambas", "ninguna")) {
  rejilla <- match.arg(rejilla)
  t <- theme_minimal(base_size = base, base_family = TIPO) +
    theme(
      text               = element_text(color = COL$tinta2),
      plot.title         = element_text(color = COL$tinta, face = "bold",
                                        size = base + 3, margin = margin(b = 4)),
      plot.subtitle      = element_text(color = COL$tinta2, size = base,
                                        margin = margin(b = 12)),
      plot.caption       = element_text(color = COL$tinta2, size = base - 2.5,
                                        hjust = 0, margin = margin(t = 10)),
      plot.title.position   = "plot",
      plot.caption.position = "plot",
      plot.margin        = margin(14, 18, 10, 14),
      axis.title         = element_text(color = COL$tinta2, size = base - 1),
      axis.title.x       = element_text(margin = margin(t = 8)),
      axis.title.y       = element_text(margin = margin(r = 8)),
      axis.text          = element_text(color = COL$tinta2, size = base - 1.5),
      axis.ticks         = element_blank(),
      panel.grid.minor   = element_blank(),
      panel.grid.major   = element_line(color = COL$rejilla, linewidth = 0.3),
      legend.position    = "top",
      legend.justification = "left",
      legend.title       = element_text(color = COL$tinta2, size = base - 1),
      legend.text        = element_text(color = COL$tinta2, size = base - 1.5),
      legend.key.size    = unit(10, "pt"),
      legend.margin      = margin(0, 0, 0, 0),
      strip.text         = element_text(color = COL$tinta, face = "bold",
                                        size = base - 0.5, hjust = 0),
      panel.spacing      = unit(14, "pt"),
      plot.background    = element_rect(fill = "white", color = NA)
    )
  if (rejilla == "y")       t <- t + theme(panel.grid.major.x = element_blank())
  if (rejilla == "x")       t <- t + theme(panel.grid.major.y = element_blank())
  if (rejilla == "ninguna") t <- t + theme(panel.grid.major = element_blank())
  t
}
theme_set(tema_taller())

# Formatos de número en español
num_es  <- scales::label_number(big.mark = ".", decimal.mark = ",")
reales_es <- scales::label_number(prefix = "R$ ", big.mark = ".", decimal.mark = ",")
pct_es  <- function(x, d = 1) paste0(formatC(x, format = "f", digits = d,
                                             big.mark = ".", decimal.mark = ","), " %")

# Guarda con ragg (respeta la tipografía del sistema) si está instalado
guardar_fig <- function(g, nombre, ancho = 8, alto = 4.5, dpi = 200) {
  dir.create("figuras", showWarnings = FALSE)
  dispositivo <- if (requireNamespace("ragg", quietly = TRUE)) ragg::agg_png else "png"
  ggsave(file.path("figuras", nombre), g, width = ancho, height = alto, dpi = dpi,
         device = dispositivo, bg = "white")
}

# Nombres legibles de las variables del modelo
ETIQUETAS <- c(
  dias_uci = "Días de UCI", vol_hosp = "Volumen del hospital",
  proc_rea = "Procedimiento realizado", dias_perm = "Días de estancia",
  especialidad = "Especialidad de la cama", uf_hosp = "Estado (UF)",
  tipo_uci = "Tipo de UCI", complejidad = "Complejidad",
  nat_juridica = "Naturaleza jurídica", gestion = "Tipo de gestión",
  proc_solic = "Procedimiento solicitado", desenlace = "Desenlace",
  edad = "Edad", financiamiento = "Financiamiento",
  diag3 = "Tipo de ACV (CID-10)", mes_inter = "Mes de internación",
  n_diag_sec = "N.º de diagnósticos secundarios", dia_semana = "Día de la semana",
  raza_color = "Raza o color", fuera_municipio = "Fuera del municipio",
  cap_diag_sec1 = "Capítulo del diag. secundario",
  caracter_int = "Carácter de la internación", sexo = "Sexo",
  hta = "Hipertensión", diabetes = "Diabetes", fuera_uf = "Fuera del estado",
  fibrilacion = "Fibrilación auricular"
)
etiqueta <- function(v) ifelse(v %in% names(ETIQUETAS), ETIQUETAS[v], v)

# Eje de SHAP en escala multiplicativa: log(costo) -> "×factor"
eje_factor <- function(z) paste0("×", trimws(formatC(exp(z), format = "fg", digits = 3,
                                                     decimal.mark = ",")))
# Cortes "redondos" en escala multiplicativa, adaptados al rango de cada gráfico
BREAKS_FACTOR <- function(lims) {
  cand <- log(c(0.25, 0.33, 0.5, 0.67, 0.8, 1, 1.25, 1.5, 2, 3, 4, 6, 8, 12, 16))
  b <- cand[cand >= lims[1] - 1e-9 & cand <= lims[2] + 1e-9]
  if (length(b) > 7) b <- b[unique(round(seq(1, length(b), length.out = 7)))]
  if (!any(abs(b) < 1e-9) && lims[1] < 0 && lims[2] > 0) b <- sort(c(b, 0))
  b
}
