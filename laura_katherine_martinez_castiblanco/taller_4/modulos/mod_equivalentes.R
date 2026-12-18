# Pestaña 10 · Equivalentes de un anuncio en otros comercios (emparejamiento automático por texto)
equivalentes_ui <- function(id) {
  ns <- NS(id)
  tagList(
    aviso("Equivalentes propuestos por similitud de texto y reglas de marca, variante, contenido y unidades. Estado: propuesta, validada o rechazada (revisión manual).", "secondary"),
    layout_columns(col_widths = c(5, 7),
      tarjeta("Elija un anuncio",
              selectizeInput(ns("anuncio"), "Anuncio", choices = NULL, width = "100%", options = list(placeholder = "Escriba para buscar…")),
              uiOutput(ns("ficha")), checkboxInput(ns("rechazadas"), "Mostrar también las propuestas rechazadas", FALSE)),
      tarjeta("Equivalentes en otros comercios", DTOutput(ns("t_eq")))),
    tarjeta("Productos validados en 3 o más comercios (aparecen en la pestaña Canasta con la marca «auto»)", DTOutput(ns("t_grupos"))))
}
equivalentes_server <- function(id, version) {
  moduleServer(id, function(input, output, session) {
    lista <- reactive({ version(); db_anuncios_lista() }) |> bindCache(version())
    observeEvent(lista(), { l <- lista()
      updateSelectizeInput(session, "anuncio", choices = setNames(l$id_anuncio, paste0(l$producto_raw, " · ", l$comercio)), server = TRUE) })
    unitario <- function(d) {   # precio por unidad de contenido, sin mezclar unidades
      pu <- precio_unitario(d$precio_cop, d$contenido, ifelse(is.na(d$unidad), "x", d$unidad))
      data.frame(valor = round(precio_por_referencia(pu$precio_unitario, pu$unidad_base), 1), unidad = etiqueta_referencia(pu$unidad_base))
    }
    output$ficha <- renderUI({
      req(input$anuncio); d <- db_anuncio(input$anuncio); validate(need(nrow(d) > 0, "Anuncio no encontrado."))
      u <- unitario(d)
      tags$ul(class = "small mb-0", tags$li(tags$b(d$comercio), ": ", d$producto_raw),
              tags$li("Precio: ", fmt_cop(d$precio_cop), " (", fmt_fecha(d$fecha_hora_consulta), ")"),
              tags$li("Precio unitario: ", if (is.na(u$valor)) "—" else paste(fmt_num(u$valor, 1), u$unidad)))
    })
    output$t_eq <- renderDT({
      req(input$anuncio); d <- db_equivalentes(input$anuncio)
      if (!isTRUE(input$rechazadas)) d <- d[d$estado != "rechazada", , drop = FALSE]
      vacio(d, "Este anuncio no tiene equivalentes propuestos en otros comercios.")
      u <- unitario(d)
      t <- data.frame(Comercio = d$comercio, Anuncio = d$producto_raw, Puntaje = round(d$puntaje, 3), Estado = d$estado,
                      `Precio (COP)` = d$precio_cop, `Precio unitario` = u$valor, Unidad = u$unidad,
                      Enlace = ifelse(grepl("^https?://", d$url_producto),
                        sprintf("<a href='%s' target='_blank' rel='noopener noreferrer'>Ver anuncio</a>", htmltools::htmlEscape(d$url_producto)), "—"),
                      check.names = FALSE)
      datatable(t, rownames = FALSE, escape = setdiff(names(t), "Enlace"), class = "compact stripe",
                options = list(dom = "t", pageLength = 10, scrollX = TRUE, language = DT_ES)) |>
        formatCurrency("Precio (COP)", currency = "$ ", digits = 0, mark = ".", dec.mark = ",")
    })
    output$t_grupos <- renderDT({
      version(); d <- tryCatch(db_grupos_lista(), error = function(e) NULL)
      vacio(d, "Aún no hay productos con emparejamientos validados en 3 o más comercios (marque `correcto` en revision_pares.csv y reconstruya).")
      names(d) <- c("Grupo", "Producto", "Comercios", "Anuncios", "Comercios incluidos")
      datatable(d, rownames = FALSE, class = "compact stripe", options = list(pageLength = 10, language = DT_ES))
    })
  })
}
