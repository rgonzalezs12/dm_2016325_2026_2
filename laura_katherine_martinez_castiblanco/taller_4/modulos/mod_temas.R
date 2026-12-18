# Pestaña 11 · Temas de la categoría (LSA + K-means sobre el texto) frente a las subcategorías de cada comercio
temas_ui <- function(id) {
  ns <- NS(id)
  tagList(
    aviso("Los temas se descubrieron solo con el texto de los anuncios, sin usar las categorías de los sitios.", "secondary"),
    layout_columns(col_widths = c(6, 6),
      tarjeta("Composición de cada tema por comercio (anuncios)", highchartOutput(ns("g_comp"), height = "380px")),
      tarjeta("Precio típico por litro de cada tema (mediana, COP/L)", highchartOutput(ns("g_precio"), height = "380px"),
              ayuda = "Solo anuncios con contenido en mL; no se mezclan unidades.")),
    layout_columns(col_widths = c(7, 5),
      tarjeta("¿Cómo clasifica cada comercio sus productos? (filas: categoría del sitio; columnas: tema)",
              selectInput(ns("cm"), "Comercio", choices = NULL, width = "260px"), DTOutput(ns("t_cruce"))),
      tarjeta("Los temas", DTOutput(ns("t_temas")))))
}
temas_server <- function(id, filtros, version) {
  moduleServer(id, function(input, output, session) {
    comp <- reactive({ version(); db_temas_composicion() }) |> bindCache(version())
    prec <- reactive({ version(); db_temas_precio() }) |> bindCache(version())
    cruce <- reactive({ version(); db_temas_cruce() }) |> bindCache(version())
    sel <- function(d) { cm <- filtros()$comercios; if (length(cm)) d[d$comercio %in% cm, , drop = FALSE] else d }
    observeEvent(cruce(), { cm <- sort(unique(cruce()$comercio)); updateSelectInput(session, "cm", choices = cm) })
    grafico <- function(d, valor, tipo, apilado = FALSE) {
      d <- sel(d); vacio(d); temas <- sort(unique(d$tema))
      hc <- highchart() |> hc_chart(type = tipo) |> hc_xAxis(categories = temas)
      for (cm in sort(unique(d$comercio))) {
        y <- vapply(temas, function(t) { v <- d[[valor]][d$tema == t & d$comercio == cm]; if (length(v)) v[1] else NA_real_ }, numeric(1))
        hc <- hc |> hc_add_series(name = cm, data = unname(y), color = color_de(cm))
      }
      if (apilado) hc <- hc |> hc_plotOptions(series = list(stacking = "normal"))
      hc |> hc_tooltip(shared = TRUE, valueDecimals = 0)
    }
    output$g_comp <- renderHighchart(grafico(comp(), "n", "bar", TRUE) |> hc_base("Anuncios"))
    output$g_precio <- renderHighchart(grafico(prec(), "mediana_cop_l", "column") |> hc_base("COP por litro"))
    output$t_cruce <- renderDT({
      req(input$cm); d <- cruce(); d <- d[d$comercio == input$cm, ]; vacio(d)
      m <- as.data.frame.matrix(xtabs(n ~ categoria_sitio + tema, d))
      datatable(cbind(`Categoría del sitio` = rownames(m), m), rownames = FALSE, class = "compact stripe",
                options = list(dom = "t", pageLength = 15, scrollX = TRUE, language = DT_ES))
    })
    output$t_temas <- renderDT({
      f <- file.path("objetos", "descripcion_temas.csv"); vacio(if (file.exists(f)) data.frame(x = 1) else NULL, "Falta objetos/descripcion_temas.csv (ejecute construir_objetos.R).")
      d <- read.csv(f, fileEncoding = "UTF-8"); d <- d[, c("nombre", "n", "terminos", "ejemplos")]
      names(d) <- c("Tema", "Anuncios", "Términos", "Ejemplos")
      datatable(d, rownames = FALSE, class = "compact stripe", options = list(dom = "t", pageLength = 10, scrollX = TRUE, language = DT_ES))
    })
  })
}
