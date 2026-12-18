# graficos.R - Gráficos de highcharter y formatos de números.
# Los gráficos de precio son series de tiempo: el eje horizontal muestra la
# fecha de cada ejecución del scraper y hay una serie (un color fijo) por comercio.
#
# v1.0

# ---- 1. Formatos (COP, punto de miles y coma decimal) ---------------------

fmt_cop <- function(x) {
  ifelse(is.na(x), "—", paste0("$ ", formatC(round(x), format = "d", big.mark = ".", decimal.mark = ",")))
}

fmt_pct <- function(x, digits = 1) {
  ifelse(is.na(x), "—",
         paste0(formatC(x, format = "f", digits = digits, big.mark = ".", decimal.mark = ","), " %"))
}

color_comercio <- function(comercio) {
  col <- COLORES[comercio]
  ifelse(is.na(col), "#555555", col)
}

# ---- 2. Series de tiempo --------------------------------------------------

# d: tabla con id_ejecucion, fecha_consulta, comercio y la columna "valor".
# Cada ejecución es un punto del eje horizontal (etiquetado con su fecha);
# si un comercio no tiene dato en una ejecución, queda un hueco.
hc_series_ejecuciones <- function(d, valor, titulo, y_titulo, subtitulo = NULL,
                                  decimales = 0) {
  ejec <- d[!duplicated(d$id_ejecucion), c("id_ejecucion", "fecha_consulta")]
  ejec <- ejec[order(ejec$id_ejecucion), ]
  etiquetas <- etiquetas_ejecucion(ejec)

  hc <- highcharter::highchart() |>
    highcharter::hc_chart(type = "line") |>
    highcharter::hc_title(text = titulo) |>
    highcharter::hc_xAxis(categories = as.list(etiquetas),
                          title = list(text = "Fecha de la ejecución")) |>
    highcharter::hc_yAxis(title = list(text = y_titulo)) |>
    highcharter::hc_plotOptions(series = list(marker = list(enabled = TRUE, radius = 5))) |>
    highcharter::hc_tooltip(shared = TRUE, valueDecimals = decimales) |>
    highcharter::hc_credits(enabled = FALSE)

  if (!is.null(subtitulo)) hc <- highcharter::hc_subtitle(hc, text = subtitulo)

  for (com in sort(unique(d$comercio))) {
    v <- d[d$comercio == com, ]
    y <- v[[valor]][match(ejec$id_ejecucion, v$id_ejecucion)]
    hc <- highcharter::hc_add_series(hc, name = com, data = as.list(y),
                                     color = unname(color_comercio(com)))
  }
  hc
}

# ---- 3. Distribución de precios por comercio ------------------------------

# Caja de precios por comercio (bigotes de Tukey) con los atípicos como puntos.
hc_distribucion_precios <- function(d, titulo, subtitulo = NULL) {
  comercios <- sort(unique(d$comercio))

  cajas <- lapply(comercios, function(com) {
    p <- d$precio[d$comercio == com]
    e <- grDevices::boxplot.stats(p)
    list(low = e$stats[1], q1 = e$stats[2], median = e$stats[3],
         q3 = e$stats[4], high = e$stats[5],
         color = unname(color_comercio(com)))
  })

  atipicos <- unlist(lapply(seq_along(comercios), function(i) {
    p <- d$precio[d$comercio == comercios[i]]
    lapply(grDevices::boxplot.stats(p)$out, function(y) list(x = i - 1, y = y))
  }), recursive = FALSE)

  hc <- highcharter::highchart() |>
    highcharter::hc_title(text = titulo) |>
    highcharter::hc_xAxis(categories = as.list(comercios)) |>
    highcharter::hc_yAxis(title = list(text = "Precio (COP)")) |>
    highcharter::hc_legend(enabled = FALSE) |>
    highcharter::hc_credits(enabled = FALSE) |>
    highcharter::hc_add_series(name = "Precio (COP)", type = "boxplot", data = cajas)

  if (!is.null(subtitulo)) hc <- highcharter::hc_subtitle(hc, text = subtitulo)
  if (length(atipicos) > 0) {
    hc <- highcharter::hc_add_series(hc, name = "Atípicos", type = "scatter",
                                     data = atipicos, color = "#6b7280",
                                     marker = list(radius = 3))
  }
  hc
}

# ---- 4. Tablas y gráficos del Taller 4 ------------------------------------

# Precio por contenido en la unidad que se entiende: COP por 100 g o 100 mL, o
# COP por unidad. Nunca se mezclan unidades distintas.
fmt_unitario <- function(x, unidad) {
  ifelse(is.na(x) | is.na(unidad), "—",
         ifelse(unidad == "unidad", paste(fmt_cop(x), "por unidad"),
                paste(fmt_cop(100 * x), "por 100", unidad)))
}

fmt_presentacion <- function(contenido, unidad, n) {
  base <- ifelse(is.na(contenido), "—",
                 paste(format(contenido, trim = TRUE, drop0trailing = TRUE, decimal.mark = ","), unidad))
  ifelse(!is.na(n) & n > 1 & unidad %in% c("g", "mL"), paste0(base, " (", n, " und)"), base)
}

opciones_dt <- function(filas = 20, ...) {
  list(pageLength = filas, scrollX = TRUE, dom = if (filas >= 20) "t" else "ftip",
       language = list(url = "//cdn.datatables.net/plug-ins/1.10.11/i18n/Spanish.json"), ...)
}

enlace_html <- function(url, texto = "Ver anuncio") {
  ok <- !is.na(url) & grepl("^https://", url)
  ifelse(ok, paste0('<a href="', htmltools::htmlEscape(url, attribute = TRUE),
                    '" target="_blank" rel="noopener">', texto, "</a>"), "—")
}

# Estilo común: precios sin partir en dos líneas y la opción más barata en verde.
# La última columna ("barato") solo sirve para el color y no se muestra.
dt_con_barato <- function(t, seleccion) {
  sin_partir <- which(names(t) %in% c("Precio", "Fecha", "Precio por contenido", "Presentación", "Enlace")) - 1
  DT::datatable(t, rownames = FALSE, selection = seleccion, class = "table table-hover table-sm",
                escape = setdiff(names(t), "Enlace"),
                options = opciones_dt(20, columnDefs = list(
                  list(visible = FALSE, targets = ncol(t) - 1),
                  list(className = "text-nowrap", targets = sin_partir)))) |>
    DT::formatRound("Puntaje", 3, mark = ".", dec.mark = ",") |>
    DT::formatStyle(names(t), valueColumns = "barato",
                    backgroundColor = DT::styleEqual(TRUE, "#d1fae5"),
                    fontWeight = DT::styleEqual(TRUE, "bold"))
}

tabla_resultados <- function(d) {
  t <- data.frame(
    `#` = d$posicion, Puntaje = d$puntaje, Comercio = d$comercio, Anuncio = d$titulo,
    Marca = d$marca, `Presentación` = fmt_presentacion(d$contenido_total, d$unidad_medida, d$unidades_paquete),
    Precio = fmt_cop(d$precio), Fecha = d$fecha_consulta,
    `Precio por contenido` = fmt_unitario(d$precio_unitario, d$unidad_medida),
    Enlace = enlace_html(d$enlace), barato = d$mas_barato, check.names = FALSE)
  dt_con_barato(t, "single")
}

tabla_equivalentes <- function(d) {
  t <- data.frame(
    Comercio = d$comercio, Anuncio = d$titulo, Puntaje = d$puntaje, Estado = d$estado,
    Marca = d$marca, Variante = variante_legible(d$variante),
    `Presentación` = fmt_presentacion(d$contenido_total, d$unidad_medida, d$unidades_paquete),
    Precio = fmt_cop(d$precio), Fecha = d$fecha_consulta,
    `Precio por contenido` = fmt_unitario(d$precio_unitario, d$unidad_medida),
    Enlace = enlace_html(d$enlace), barato = d$mas_barato, check.names = FALSE)
  dt_con_barato(t, "none")
}

# Número de anuncios de cada grupo, apilado por comercio.
hc_composicion_grupos <- function(d) {
  orden <- names(sort(table(d$grupo), decreasing = TRUE))
  hc <- highcharter::highchart() |>
    highcharter::hc_chart(type = "bar") |>
    highcharter::hc_xAxis(categories = as.list(orden)) |>
    highcharter::hc_yAxis(title = list(text = "Número de anuncios"), reversedStacks = FALSE) |>
    highcharter::hc_plotOptions(series = list(stacking = "normal")) |>
    highcharter::hc_tooltip(shared = TRUE) |>
    highcharter::hc_credits(enabled = FALSE)
  for (com in sort(unique(d$comercio))) {
    n <- as.integer(table(factor(d$grupo[d$comercio == com], levels = orden)))
    hc <- highcharter::hc_add_series(hc, name = com, data = as.list(n), color = unname(color_comercio(com)))
  }
  hc
}

# Mediana del precio por 100 g de cada grupo y comercio (solo lo que se vende en
# gramos, para no mezclar unidades).
hc_precio_grupos <- function(d) {
  d <- d[d$unidad_medida %in% "g" & !is.na(d$precio_unitario), ]
  med <- tapply(100 * d$precio_unitario, d$grupo, stats::median)
  orden <- names(sort(med, decreasing = TRUE))
  hc <- highcharter::highchart() |>
    highcharter::hc_chart(type = "bar") |>
    highcharter::hc_xAxis(categories = as.list(orden)) |>
    highcharter::hc_yAxis(title = list(text = "Mediana del precio (COP por 100 g)")) |>
    highcharter::hc_tooltip(shared = TRUE, valueDecimals = 0) |>
    highcharter::hc_credits(enabled = FALSE)
  for (com in sort(unique(d$comercio))) {
    x <- d[d$comercio == com, ]
    m <- tapply(100 * x$precio_unitario, factor(x$grupo, levels = orden), stats::median)
    hc <- highcharter::hc_add_series(hc, name = com, color = unname(color_comercio(com)),
                                     data = lapply(unname(m), function(v) if (is.na(v)) NULL else v))
  }
  hc
}

# Tabla cruzada grupo x subcategoría como mapa de calor.
hc_cruce_grupos <- function(d) {
  g <- sort(unique(d$grupo)); s <- sort(unique(d$subcategoria))
  x <- as.data.frame(table(g = factor(d$grupo, g), s = factor(d$subcategoria, s)))
  celdas <- lapply(seq_len(nrow(x)), function(i) list(x = as.integer(x$s[i]) - 1, y = as.integer(x$g[i]) - 1,
                                                      value = if (x$Freq[i] == 0) NULL else x$Freq[i]))
  highcharter::highchart() |>
    highcharter::hc_chart(type = "heatmap") |>
    highcharter::hc_xAxis(categories = as.list(gsub("_", " ", s)), title = list(text = "Subcategoría con la que el comercio devolvió el anuncio")) |>
    highcharter::hc_yAxis(categories = as.list(g), title = list(text = ""), reversed = TRUE) |>
    highcharter::hc_colorAxis(min = 0, minColor = "#eff6ff", maxColor = "#1d4ed8") |>
    highcharter::hc_legend(enabled = FALSE) |>
    highcharter::hc_tooltip(headerFormat = "", pointFormat = "<b>{point.value}</b> anuncios") |>
    highcharter::hc_credits(enabled = FALSE) |>
    highcharter::hc_add_series(name = "Anuncios", data = celdas, borderWidth = 1, borderColor = "#ffffff",
                               nullColor = "#f8fafc", dataLabels = list(enabled = TRUE))
}
