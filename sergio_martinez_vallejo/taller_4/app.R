# =============================================================================
# app.R — Interfaz y Servidor de la Aplicación (Taller 2 + Taller 4)
# =============================================================================

library(shiny)
library(bslib)
library(highcharter)
library(DT)
library(dplyr)
library(DBI)
library(RSQLite)

# Cargamos módulos
source("texto.R")
source("busqueda.R")
source("db.R")
source("busqueda_app.R")

# ---- Interfaz de Usuario (UI) -----------------------------------------------
ui <- page_sidebar(
  title = "Comparador de Precios - D1, Carulla y Olímpica",
  theme = bs_theme(bootswatch = "flatly"),
  
  # Panel lateral (Filtros del Taller 2)
  sidebar = sidebar(
    title = "Filtros",
    selectInput("filtro_comercio", "Comercio:",
                choices = c("D1", "Carulla", "Olímpica"),
                selected = c("D1", "Carulla", "Olímpica"),
                multiple = TRUE),
    checkboxInput("filtro_comparable", "Solo productos comparables", value = FALSE),
    input_task_button("btn_actualizar", "Actualizar Precios (En vivo)", class = "btn-primary")
  ),
  
  # Contenido principal
  navset_card_tab(
    
    # Pestaña 1: Resumen
    nav_panel(
      "Resumen",
      layout_columns(
        value_box(
          title = "Total Productos",
          value = textOutput("kpi_productos"),
          showcase = bsicons::bs_icon("box-seam")
        ),
        value_box(
          title = "Última Actualización",
          value = textOutput("kpi_fecha"),
          showcase = bsicons::bs_icon("calendar-check")
        )
      ),
      card(
        card_header("Tabla de Productos (Últimos Precios)"),
        DTOutput("tabla_precios")
      )
    ),
    
    # Pestaña 2: Evolución
    nav_panel(
      "Evolución de Precios",
      card(
        card_header("Selecciona un producto para ver su historial"),
        selectInput("select_producto", "Producto:", choices = NULL),
        highchartOutput("grafico_evolucion")
      )
    ),
    
    # Pestaña 3: Canasta
    nav_panel(
      "Canasta",
      card(
        card_header("Arma tu canasta de 8 productos comparables"),
        p("Selecciona la cantidad para cada producto. Si un comercio no tiene todos los productos, no se mostrará un total incompleto."),
        uiOutput("ui_canasta_inputs"),
        hr(),
        h4("Resultados"),
        DTOutput("tabla_canasta_comercios"),
        br(),
        uiOutput("texto_ahorro")
      )
    ),
    
    # Pestaña 4: Análisis
    nav_panel(
      "Análisis",
      layout_columns(
        col_widths = c(6, 6),
        card(
          card_header("Distribución de precios por comercio"),
          highchartOutput("grafico_distribucion")
        ),
        card(
          card_header("Porcentaje de productos en promoción"),
          highchartOutput("grafico_promociones")
        )
      ),
      br(),
      card(
        card_header("Cambios de Precio entre las dos últimas ejecuciones"),
        p("Comparación de los mismos productos (mismo SKU) en el mismo comercio."),
        DTOutput("tabla_cambios")
      )
    ),
    
    # Pestaña 5: Buscador (Taller 4)
    nav_panel(
      "Buscador",
      card(
        card_header("Buscar anuncios por texto libre"),
        layout_columns(
          col_widths = c(6, 3, 3),
          textInput("q_busqueda", "¿Qué buscas?", placeholder = "ej. papel higienico familia 360"),
          selectInput("q_estrategia", "Estrategia",
                      choices = c("TF-IDF palabras (1-2 gramas)" = "palabras",
                                  "TF-IDF n-gramas de caracteres (3)" = "char"),
                      selected = "palabras"),
          selectInput("q_top", "Resultados", choices = c(5, 10, 20), selected = 10)
        ),
        actionButton("btn_buscar", "Buscar", class = "btn-primary"),
        uiOutput("q_correccion"),
        br(),
        DTOutput("tabla_busqueda")
      )
    ),
    
    # Pestaña 6: Emparejamiento (Taller 4)
    nav_panel(
      "Emparejamiento",
      card(
        card_header("Equivalencias propuestas entre comercios"),
        layout_columns(
          col_widths = c(6, 6),
          selectInput("emp_comercio", "Comercio", choices = c("Carulla", "D1", "Olímpica")),
          selectInput("emp_sku", "Anuncio (SKU)", choices = NULL)
        ),
        DTOutput("tabla_equivalentes")
      )
    ),
    
    # Pestaña 7: Temas (Taller 4)
    nav_panel(
      "Temas",
      card(
        card_header("Agrupación de la categoría por temas"),
        DTOutput("tabla_temas_resumen"),
        br(),
        highchartOutput("grafico_temas_comercio")
      )
    )
  )
)

# ---- Servidor (Lógica) -------------------------------------------------------
server <- function(input, output, session) {
  
  con <- conectar_db()
  onStop(function() dbDisconnect(con))
  
  # Objetos precalculados del Taller 4 (se cargan una vez)
  objetos_t4 <- cargar_objetos_t4()
  
  # =========================================================================
  # MÓDULO 2: Tarea asíncrona para el botón de Actualizar
  # =========================================================================
  tarea_scraper <- ExtendedTask$new(function() {
    future_promise({
      source("scraper.R", local = TRUE)
      resumen <- ejecutar_recoleccion(offline = TRUE, id_ejecucion = "20261116T180941")
      return(resumen)
    })
  }) |> bind_task_button("btn_actualizar")
  
  observeEvent(input$btn_actualizar, {
    tarea_scraper$invoke()
  })
  
  observeEvent(tarea_scraper$status(), {
    if (tarea_scraper$status() == "success") {
      resumen <- tarea_scraper$result()
      showModal(modalDialog(
        title = "¡Actualización Completada!",
        p("Aquí está el resumen de la recolección:"),
        renderTable(resumen),
        easyClose = TRUE,
        footer = modalButton("Cerrar")
      ))
    } else if (tarea_scraper$status() == "error") {
      showNotification("Hubo un error al intentar actualizar. Revisa la consola.", type = "error")
    }
  })
  
  # =========================================================================
  # TALLER 2: Lógica existente
  # =========================================================================
  observe({
    df_prod <- obtener_productos_comparables(con)
    opciones <- setNames(df_prod$id_producto, df_prod$nombre_std)
    updateSelectInput(session, "select_producto", choices = opciones)
  })
  
  datos_tabla <- reactive({
    obtener_ultimos_precios(
      con,
      comercios_filtro = input$filtro_comercio,
      solo_comparables = input$filtro_comparable
    )
  })
  
  output$kpi_productos <- renderText({
    nrow(datos_tabla())
  })
  
  output$kpi_fecha <- renderText({
    fecha <- max(datos_tabla()$fecha_hora_consulta)
    substr(fecha, 1, 10)
  })
  
  output$tabla_precios <- renderDT({
    datatable(
      datos_tabla() |> select(comercio, nombre_original, precio, disponible, fecha_hora_consulta),
      options = list(pageLength = 10, scrollX = TRUE),
      rownames = FALSE
    )
  })
  
  output$grafico_evolucion <- renderHighchart({
    req(input$select_producto)
    df_graf <- obtener_evolucion_precio(con, input$select_producto)
    if (nrow(df_graf) == 0) return(highchart() |> hc_title(text = "Sin datos"))
    df_graf$fecha_hora_consulta <- as.POSIXct(df_graf$fecha_hora_consulta, format = "%Y-%m-%dT%H:%M:%S", tz = "America/Bogota")
    hchart(df_graf, "line", hcaes(x = fecha_hora_consulta, y = precio, group = comercio)) |>
      hc_title(text = "Historial de Precios") |>
      hc_yAxis(title = list(text = "Precio (COP)"))
  })
  
  # ---- Canasta ----
  output$ui_canasta_inputs <- renderUI({
    df_prod <- obtener_productos_comparables(con)
    inputs <- lapply(seq_len(nrow(df_prod)), function(i) {
      numericInput(
        inputId = paste0("cant_", df_prod$id_producto[i]),
        label = df_prod$nombre_std[i],
        value = 1, min = 0, step = 1
      )
    })
    layout_columns(col_widths = c(4, 4, 4), !!!inputs)
  })
  
  datos_canasta <- reactive({
    df_prod <- obtener_productos_comparables(con)
    cantidades <- c()
    for (id in df_prod$id_producto) {
      val <- input[[paste0("cant_", id)]]
      if (!is.null(val) && val > 0) {
        cantidades[id] <- val
      }
    }
    if (length(cantidades) == 0) return(NULL)
    calcular_canasta(con, cantidades)
  })
  
  output$tabla_canasta_comercios <- renderDT({
    res <- datos_canasta()
    req(res)
    df_mostrar <- res$resumen_comercios
    df_mostrar$costo_total <- ifelse(
      is.na(df_mostrar$costo_total),
      "Faltan productos",
      paste0("$ ", format(df_mostrar$costo_total, big.mark = ".", decimal.mark = ",", nsmall = 0))
    )
    datatable(df_mostrar,
              options = list(dom = 't', ordering = FALSE),
              rownames = FALSE,
              colnames = c("Comercio", "Costo Total", "¿Tiene todo?"))
  })
  
  output$texto_ahorro <- renderUI({
    res <- datos_canasta()
    req(res)
    completos <- res$resumen_comercios[res$resumen_comercios$completo == TRUE, ]
    if (nrow(completos) > 0) {
      mejor_comercio <- completos[which.min(completos$costo_total), ]
      ahorro <- mejor_comercio$costo_total - res$costo_minimo
      tagList(
        h5(strong(paste("El lugar más barato para comprar todo:", mejor_comercio$comercio))),
        p(paste0("Costo total en un solo comercio: $ ", format(mejor_comercio$costo_total, big.mark = "."))),
        h5(strong(paste("Costo mínimo comprando en diferentes comercios: $ ", format(res$costo_minimo, big.mark = ".")))),
        p(strong(paste0("¡Ahorro comprando inteligentemente: $ ", format(ahorro, big.mark = "."))), style = "color: #2e7d32;")
      )
    } else {
      p("Ningún comercio tiene todos los productos seleccionados en este momento.", style = "color: red;")
    }
  })
  
  # ---- Gráficos y Cambios de Precio (Taller 2) ----
  output$grafico_distribucion <- renderHighchart({
    df <- obtener_distribucion_precios(con)
    df <- df |> filter(!is.na(precio), precio > 0)
    req(nrow(df) > 0)
    hchart(df, "scatter", hcaes(x = comercio, y = precio, group = comercio)) |>
      hc_title(text = "Distribución de Precios (COP)") |>
      hc_yAxis(title = list(text = "Precio (COP)")) |>
      hc_xAxis(title = list(text = "Comercio")) |>
      hc_colors(c("#007bff", "#28a745", "#ffc107")) |>
      hc_tooltip(pointFormat = "<b>{point.comercio}</b><br/>Precio: ${point.y:,.0f} COP")
  })
  
  output$grafico_promociones <- renderHighchart({
    df <- obtener_promociones_por_comercio(con)
    req(nrow(df) > 0)
    df$sin_promocion <- df$total_productos - df$en_promocion
    df_long <- data.frame(
      comercio = rep(df$comercio, 2),
      tipo = c(rep("En promoción", nrow(df)), rep("Sin promoción", nrow(df))),
      cantidad = c(df$en_promocion, df$sin_promocion)
    )
    hchart(df_long, "column", hcaes(x = comercio, y = cantidad, group = tipo)) |>
      hc_title(text = "Productos en promoción vs. regulares") |>
      hc_yAxis(title = list(text = "Cantidad de productos")) |>
      hc_colors(c("#2e7d32", "#9e9e9e"))
  })
  
  output$tabla_cambios <- renderDT({
    df <- obtener_cambios_recientes(con)
    if (nrow(df) == 0) {
      return(datatable(data.frame(Mensaje = "No hay dos ejecuciones en fechas distintas para comparar.")))
    }
    df$precio_anterior <- paste0("$ ", format(df$precio_anterior, big.mark = ".", decimal.mark = ","))
    df$precio_actual <- paste0("$ ", format(df$precio_actual, big.mark = ".", decimal.mark = ","))
    df$tendencia <- ifelse(df$diferencia_absoluta > 0, "🔺 Subió",
                           ifelse(df$diferencia_absoluta < 0, "🔻 Bajó", "➖ Igual"))
    df_mostrar <- df |>
      select(comercio, nombre_original, precio_anterior, precio_actual, tendencia, diferencia_pct) |>
      rename(
        Comercio = comercio,
        Producto = nombre_original,
        Anterior = precio_anterior,
        Actual = precio_actual,
        Cambio = tendencia,
        `% Variación` = diferencia_pct
      )
    datatable(df_mostrar,
              options = list(pageLength = 10, scrollX = TRUE),
              rownames = FALSE,
              caption = "Cambios ordenados por diferencia absoluta (de mayor a menor)")
  })
  
  # =========================================================================
  # TALLER 4: Buscador, Emparejamiento y Temas
  # =========================================================================
  
  # ---- Buscador ----
  observeEvent(input$btn_buscar, {
    if (is.null(input$q_busqueda) || trimws(input$q_busqueda) == "") {
      showNotification("Escribe una consulta para buscar.", type = "warning")
      return()
    }
    withProgress(message = "Buscando...", {
      res <- buscar_anuncios(
        consulta = input$q_busqueda,
        estrategia = input$q_estrategia,
        top_n = as.integer(input$q_top),
        objetos = objetos_t4
      )
      corr <- corregir_consulta(input$q_busqueda,
                                objetos_t4$busqueda$vocab,
                                objetos_t4$busqueda$marcas)
      output$q_correccion <- renderUI({
        if (length(corr$cambios) > 0) {
          div(class = "alert alert-info",
              paste("Se buscó:", corr$corregida, " | cambios:", paste(corr$cambios, collapse = "; ")))
        } else {
          NULL
        }
      })
      output$tabla_busqueda <- renderDT({
        if (nrow(res) == 0) {
          return(datatable(data.frame(Mensaje = "No se encontraron resultados relevantes.")))
        }
        df <- res %>%
          mutate(Precio = paste0("$ ", format(ultimo_precio, big.mark = ".")),
                 `Precio/unidad` = ifelse(is.na(precio_unitario), "",
                                          paste0("$ ", format(precio_unitario, big.mark = "."), " ", etiqueta_unidad)),
                 Mas_barato = ifelse(es_mas_barato, "★", "")) %>%
          select(posicion, puntaje, comercio, nombre_original, marca_canonica,
                 contenido, unidad, n_unidades, Precio, `Precio/unidad`, Mas_barato, url)
        datatable(df, escape = FALSE,
                  options = list(pageLength = 10, scrollX = TRUE),
                  rownames = FALSE,
                  colnames = c("Pos", "Puntaje", "Comercio", "Nombre", "Marca",
                               "Contenido", "Unidad", "N und", "Precio", "Precio/unidad", "★", "Enlace"))
      })
    })
  })
  
  # ---- Emparejamiento ----
  observe({
    req(input$emp_comercio)
    con2 <- conectar_db()
    skus <- dbGetQuery(con2, "SELECT sku, nombre_original FROM t4_corpus WHERE comercio = ?",
                       params = list(input$emp_comercio))
    dbDisconnect(con2)
    opciones <- setNames(skus$sku, paste0(skus$sku, " - ", substr(skus$nombre_original, 1, 60)))
    updateSelectInput(session, "emp_sku", choices = opciones)
  })
  
  output$tabla_equivalentes <- renderDT({
    req(input$emp_comercio, input$emp_sku)
    res <- obtener_equivalentes(input$emp_comercio, input$emp_sku)
    if (nrow(res) == 0) {
      return(datatable(data.frame(Mensaje = "Sin equivalentes propuestos para este anuncio.")))
    }
    datatable(res, options = list(pageLength = 10, scrollX = TRUE), rownames = FALSE)
  })
  
  # ---- Temas ----
  output$tabla_temas_resumen <- renderDT({
    df <- obtener_temas_resumen()
    datatable(df, options = list(pageLength = 10), rownames = FALSE)
  })
  
  output$grafico_temas_comercio <- renderHighchart({
    df <- obtener_temas_por_comercio()
    if (nrow(df) == 0) return(highchart() |> hc_title(text = "Sin datos"))
    hchart(df, "column", hcaes(x = tema_nombre, y = n, group = comercio)) |>
      hc_title(text = "Composición de temas por comercio") |>
      hc_yAxis(title = list(text = "Anuncios"))
  })
}

# Ejecutar la app
shinyApp(ui, server)
