# Pestaña 9 · Buscador en lenguaje natural: BM25 e híbrida sobre índices precalculados (objetos/indice.rds)
buscador_ui <- function(id) {
  ns <- NS(id)
  tagList(
    layout_columns(col_widths = c(5, 2, 2, 3),
      textInput(ns("q"), "¿Qué busca?", placeholder = "p. ej. coca cola sin azucar 1.5 l", width = "100%"),
      selectInput(ns("n"), "Resultados", c(5, 10, 20), selected = 10),
      selectInput(ns("est"), "Estrategia", c("BM25" = "bm25", "Híbrida" = "hibrida", "Lado a lado" = "ambas")),
      selectInput(ns("tema"), "Tema", choices = c("Todos" = ""))),
    checkboxInput(ns("exacto"), "Buscar el texto original (sin corregir)", FALSE),
    uiOutput(ns("mensaje")), uiOutput(ns("resultados")))
}

buscador_server <- function(id, filtros, catalogos, version) {
  moduleServer(id, function(input, output, session) {
    datos <- reactive({
      version()
      db_buscador_datos()
    }) |> bindCache(version())
    indice <- reactive({ version(); readRDS(file.path("objetos", "indice.rds")) }) |> bindCache(version())  # no se reconstruye por búsqueda
    observeEvent(datos(), {
      tm <- sort(unique(na.omit(datos()$nombre_tema)))
      updateSelectInput(session, "tema", choices = c("Todos" = "", setNames(tm, tm)))
    })
    qd <- debounce(reactive(input$q), 400)

    permitidos <- reactive({
      d <- datos(); f <- filtros(); ok <- rep(TRUE, nrow(d))
      if (length(f$comercios))     ok <- ok & d$comercio %in% f$comercios
      if (length(f$subcategorias)) ok <- ok & d$subcategoria %in% f$subcategorias
      if (length(f$marcas))        ok <- ok & d$marca_estandarizada %in% f$marcas
      if (length(f$precio) == 2)   ok <- ok & d$precio_cop >= f$precio[1] & d$precio_cop <= f$precio[2]
      if (isTRUE(f$solo_promo))    ok <- ok & d$es_promocion %in% 1
      if (nzchar(input$tema))      ok <- ok & d$nombre_tema %in% input$tema
      d$id_anuncio[ok]
    })
    armar <- function(r, d) {
      x <- r$resultados; if (!nrow(x)) return(x)
      m <- d[match(x$id_anuncio, d$id_anuncio), ]
      u <- ifelse(m$unidad == "mL", "COP/L", ifelse(m$unidad == "g", "COP/kg", ifelse(m$unidad == "unidad", "COP/unidad", NA)))
      pu <- ifelse(m$unidad %in% c("mL", "g"), m$precio_cop / m$contenido * 1000, m$precio_cop / m$contenido)
      barato <- vapply(seq_along(pu), function(i) !is.na(pu[i]) && !is.na(u[i]) && pu[i] <= min(pu[which(u == u[i])], na.rm = TRUE), TRUE)
      data.frame(Pos = seq_len(nrow(x)), Puntaje = x$puntaje, Comercio = m$comercio, Anuncio = m$producto_raw,
                 Marca = m$marca, Contenido = ifelse(is.na(m$contenido), NA, paste(m$contenido, m$unidad)),
                 Unidades = m$unidades, `Precio (COP)` = m$precio_cop, Fecha = fmt_fecha(m$fecha_hora_consulta),
                 `Precio unitario` = round(pu, 1), Unidad = u, `Más barato` = ifelse(barato, "★", ""),
                 Enlace = ifelse(grepl("^https?://", m$url_producto),
                                 sprintf("<a href='%s' target='_blank' rel='noopener noreferrer'>Ver anuncio</a>", htmltools::htmlEscape(m$url_producto)), "—"),
                 check.names = FALSE)
    }
    bus <- reactive({
      q <- validar_texto(qd(), 80); req(nzchar(q))
      ests <- if (input$est == "ambas") c("bm25", "hibrida") else input$est
      lapply(setNames(ests, ests), function(e) {
        t0 <- Sys.time()
        r <- buscar(q, indice(), datos(), e, as.integer(input$n), !isTRUE(input$exacto), permitidos())
        r$ms <- round(1000 * as.numeric(difftime(Sys.time(), t0, units = "secs")))
        r$tabla <- armar(r, datos()); r })
    })

    output$mensaje <- renderUI({
      q <- validar_texto(qd(), 80)
      if (!nzchar(q)) return(aviso("Escriba lo que busca con sus propias palabras (marca, tipo, tamaño).", "info"))
      b <- bus(); r <- b[[1]]
      corr <- if (!isTRUE(input$exacto) && !identical(r$consulta, normalizar_texto(q))) paste0("Se buscó: «", r$consulta, "». ") else ""
      ms <- paste(vapply(names(b), function(e) sprintf("%s %d ms", toupper(e), b[[e]]$ms), ""), collapse = " · ")
      if (all(vapply(b, function(x) nrow(x$tabla) == 0, TRUE)))
        return(aviso(paste0(corr, "Ningún anuncio es relevante para esta consulta con los filtros actuales. Pruebe otras palabras."), "warning"))
      t <- b[[1]]$tabla; t <- t[t$`Más barato` == "★", , drop = FALSE]
      mejor <- lapply(seq_len(nrow(t)), function(i) tags$li(tags$b(t$Unidad[i]), ": ", fmt_num(t$`Precio unitario`[i], 1),
                      " en ", t$Comercio[i], " (", substr(t$Anuncio[i], 1, 50), ")"))
      tagList(aviso(paste0(corr, "Tiempo de respuesta: ", ms, "."), "secondary"),
              if (length(mejor)) div(class = "small mb-2", paste0("Menor precio por unidad entre los resultados", if (length(b) > 1) " de BM25" else "", " (sin mezclar unidades):"), tags$ul(mejor)))
    })
    output$resultados <- renderUI({
      req(nzchar(validar_texto(qd(), 80)))
      if (input$est == "ambas") layout_columns(col_widths = c(6, 6), tarjeta("BM25", DTOutput(session$ns("t1"))), tarjeta("Híbrida", DTOutput(session$ns("t2"))))
      else tarjeta("Resultados ordenados por relevancia", DTOutput(session$ns("t1")))
    })
    dibujar <- function(fijo = NULL) renderDT({
      e <- fijo %||% (if (input$est == "ambas") "bm25" else input$est)
      d <- bus()[[e]]$tabla; vacio(d, "Sin resultados relevantes.")
      if (input$est == "ambas")   # lado a lado: columnas esenciales para que quepan en media pantalla
        d <- d[, c("Pos", "Puntaje", "Comercio", "Anuncio", "Precio (COP)", "Precio unitario", "Unidad", "Más barato", "Enlace")]
      datatable(d, rownames = FALSE, escape = setdiff(names(d), "Enlace"), class = "compact stripe",
                options = list(pageLength = 20, dom = "t", scrollX = TRUE, language = DT_ES)) |>
        formatCurrency("Precio (COP)", currency = "$ ", digits = 0, mark = ".", dec.mark = ",")
    })
    output$t1 <- dibujar(); output$t2 <- dibujar("hibrida")
  })
}
