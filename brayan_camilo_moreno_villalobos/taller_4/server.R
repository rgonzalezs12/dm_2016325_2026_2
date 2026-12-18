# =======================================================================
# server.R - Lógica Reactiva · Comparador de Precios (Mascotas)
# =======================================================================
library(shiny)
library(dplyr)
library(DT)
library(glue)
library(promises)
library(future)
library(bslib)
library(highcharter)
library(plotly)
library(tidyr)
library(DBI)
library(RSQLite)

source("db.R")
source("texto.R")
plan(multisession, workers = min(2L, future::availableCores()))

# Carga única al arranque de los objetos precalculados (.rds) sin reconstruir en cada sesión
cargar_objetos_precalculados <- function() {
  if (!file.exists("indice_buscador.rds") || !file.exists("modelo_corrector.rds") || !file.exists("modelo_temas.rds")) {
    actualizar_objetos_texto()
  }
  list(
    indice = readRDS("indice_buscador.rds"),
    corrector = readRDS("modelo_corrector.rds"),
    temas = readRDS("modelo_temas.rds"),
    val3c = obtener_productos_validados_3_comercios(DB_PATH)
  )
}

OBJETOS_INICIALES <- cargar_objetos_precalculados()

server <- function(input, output, session) {

  trigger_actualizacion <- reactiveVal(0L)
  objetos_nlp <- reactiveVal(OBJETOS_INICIALES)
  forzar_consulta_original <- reactiveVal(FALSE)

  # Si el usuario cambia el texto de búsqueda, vuelve a activar la corrección ortográfica automática
  observeEvent(input$consulta_nl, {
    forzar_consulta_original(FALSE)
  }, ignoreInit = TRUE)

  observeEvent(input$btn_forzar_original, {
    forzar_consulta_original(TRUE)
  })
  observeEvent(input$btn_usar_correccion, {
    forzar_consulta_original(FALSE)
  })

  # Chips de búsquedas sugeridas
  observeEvent(input$ej_q1, { updateTextInput(session, "consulta_nl", value = "comida humeda gato 85 g") })
  observeEvent(input$ej_q2, { updateTextInput(session, "consulta_nl", value = "alimento cachoro razas pequenas") })
  observeEvent(input$ej_q3, { updateTextInput(session, "consulta_nl", value = "champu antipulgas perro") })
  observeEvent(input$ej_q4, { updateTextInput(session, "consulta_nl", value = "dog chow adulto cordero 2 kg") })

  # --- 1. BOTÓN DE ACTUALIZACIÓN (Actualización de precios + índice condicional) ---
  tarea_scraping <- ExtendedTask$new(function(modo_offline, max_paginas) {
    future_promise({
      source("db.R", local = TRUE)
      source("texto.R", local = TRUE)
      source("scraper.R", local = TRUE)

      con0 <- conectar_db(DB_PATH)
      n_antes <- dbGetQuery(con0, "SELECT COUNT(*) AS n FROM anuncios")$n
      dbDisconnect(con0)

      resumen <- ejecutar_pipeline(modo_ejecucion_offline = modo_offline, max_pag = max_paginas)

      con1 <- conectar_db(DB_PATH)
      n_despues <- dbGetQuery(con1, "SELECT COUNT(*) AS n FROM anuncios")$n
      dbDisconnect(con1)

      reconstruido <- FALSE
      if (n_despues > n_antes) {
        actualizar_objetos_texto(ruta_db = DB_PATH)
        reconstruido <- TRUE
      } else if (file.exists("indice_buscador.rds")) {
        idx_nuevo <- construir_indice_desde_sqlite(DB_PATH)
        if (file.exists("modelo_temas.rds")) {
          tm_obj <- readRDS("modelo_temas.rds")
          m_pos <- match(idx_nuevo$metadatos$id_anuncio, tm_obj$asignaciones$id_anuncio)
          idx_nuevo$metadatos$id_tema <- tm_obj$asignaciones$id_tema[m_pos]
          idx_nuevo$metadatos$tema_nombre <- tm_obj$asignaciones$nombre_tema[m_pos]
        }
        saveRDS(idx_nuevo, "indice_buscador.rds")
      }

      list(resumen = resumen, anuncios_nuevos = n_despues - n_antes, reconstruido = reconstruido)
    })
  }) |> bind_task_button("btn_actualizar")

  observeEvent(input$btn_actualizar, {
    modo <- isTRUE(input$modo_offline)
    showNotification(
      if (modo) "Actualizando precios desde copias locales..." else "Consultando precios en línea en segundo plano...",
      type = "warning", duration = 8
    )
    tarea_scraping$invoke(modo_offline = modo, max_paginas = 60)
  })

  observeEvent(tarea_scraping$status(), {
    estado_actual <- tarea_scraping$status()
    if (estado_actual == "success") {
      res_t <- tarea_scraping$result()
      objetos_nlp(cargar_objetos_precalculados())
      trigger_actualizacion(isolate(trigger_actualizacion()) + 1L)
      msg_extra <- if (isTRUE(res_t$reconstruido)) {
        sprintf(" Ingresaron %d productos nuevos y se actualizó el buscador.", res_t$anuncios_nuevos)
      } else {
        " Precios actualizados correctamente."
      }
      showNotification(paste0("¡Actualización completada!", msg_extra), type = "message", duration = 10)
    } else if (estado_actual == "error") {
      error_msg <- tarea_scraping$error()$message
      showNotification(
        paste("No se pudo completar la actualización:", error_msg, "| Activa 'Modo sin conexión' para usar los datos locales."),
        type = "error", duration = 12
      )
    }
  }, ignoreInit = TRUE)

  # --- 2. INICIALIZACIÓN DE SELECTORES Y FILTROS LATERALES ---
  observe({
    trigger_actualizacion()
    opts <- obtener_opciones_filtros()
    updateSelectizeInput(session, "filtro_tema", choices = opts$temas, server = TRUE)
    updateSelectizeInput(session, "filtro_marca", choices = opts$marcas, server = TRUE)
    updateCheckboxGroupInput(session, "filtro_mascota", choices = opts$mascotas, selected = opts$mascotas)

    df_ej <- obtener_ejecuciones()
    opciones_ej <- setNames(
      c("Todos", df_ej$id_ejecucion),
      c("Último precio disponible", paste0("Corte #", df_ej$id_ejecucion, " · ", df_ej$fecha_inicio, " (", df_ej$estado, ")"))
    )
    updateSelectInput(session, "filtro_ejecucion", choices = opciones_ej, selected = "Todos")

    if (nrow(df_ej) > 0) {
      opciones_comp <- setNames(
        df_ej$id_ejecucion,
        paste0("Corte #", df_ej$id_ejecucion, " (", df_ej$fecha_inicio, " · ", df_ej$anuncios_unicos, " productos)")
      )
      idx_comp <- which(df_ej$estado == "completa")
      if (length(idx_comp) >= 2) {
        sel_act <- df_ej$id_ejecucion[idx_comp[1]]
        sel_ant <- df_ej$id_ejecucion[idx_comp[2]]
      } else {
        sel_act <- df_ej$id_ejecucion[1]
        sel_ant <- if (nrow(df_ej) >= 2) df_ej$id_ejecucion[2] else df_ej$id_ejecucion[1]
      }
      updateSelectInput(session, "ejecucion_actual", choices = opciones_comp, selected = sel_act)
      updateSelectInput(session, "ejecucion_anterior", choices = opciones_comp, selected = sel_ant)
    }

    # Selectores unificados con los productos verificados en los 3 supermercados (sin MIXTO_ND)
    val3c <- objetos_nlp()$val3c
    opts_canasta <- obtener_opciones_canasta(val3c)
    op_can <- setNames(opts_canasta$id_homologado, opts_canasta$nombre_amigable)

    updateSelectInput(session, "producto_elegido", choices = op_can, selected = head(opts_canasta$id_homologado, 1))
    updateSelectInput(session, "prod_unitario_elegido", choices = op_can, selected = head(opts_canasta$id_homologado, 1))

    # Selector de equivalentes
    cat_emp <- obtener_catalogo_anuncios_emparejables()
    if (nrow(cat_emp) > 0) {
      op_emp <- setNames(cat_emp$id_anuncio, cat_emp$etiqueta)
      updateSelectizeInput(session, "anuncio_emparejamiento_sel", choices = op_emp, selected = cat_emp$id_anuncio[1], server = TRUE)
    }

    if (!is.null(val3c$grupos_3_comercios) && nrow(val3c$grupos_3_comercios) > 0) {
      g3 <- val3c$grupos_3_comercios
      op_v3 <- setNames(g3$id_grupo_validado, g3$nombre_amigable)
      updateSelectizeInput(session, "val3c_agregar_sel", choices = op_v3, server = TRUE)
    }

    sel_def_can <- head(opts_canasta$id_homologado, 3)
    updateSelectizeInput(session, "canasta_productos", choices = op_can, selected = sel_def_can, server = TRUE)
  })

  # --- 3. DATOS DEL CATÁLOGO CON VALIDACIÓN ESTRICTA Y BINDCACHE() ---
  datos_precios <- reactive({
    req(length(input$filtro_comercio) > 0)
    req(length(input$rango_fechas) == 2)
    req(input$filtro_ejecucion)

    val_txt <- validar_texto_busqueda(input$filtro_texto, max_len = 120L)
    if (!val_txt$valido && !is.null(val_txt$mensaje)) {
      showNotification(val_txt$mensaje, type = "warning", duration = 5)
    }

    obtener_precios_filtrados(
      comercios_seleccionados = input$filtro_comercio,
      marcas_sel = input$filtro_marca,
      mascotas_sel = input$filtro_mascota,
      texto_busqueda = val_txt$limpio,
      precio_min = input$filtro_precio[1],
      precio_max = input$filtro_precio[2],
      fecha_inicio = as.character(input$rango_fechas[1]),
      fecha_fin = as.character(input$rango_fechas[2]),
      ejecucion_sel = input$filtro_ejecucion,
      temas_sel = input$filtro_tema,
      solo_comparables = isTRUE(input$filtro_solo_comparables),
      solo_promociones = isTRUE(input$filtro_solo_promociones)
    )
  }) |> bindCache(
    trigger_actualizacion(),
    input$filtro_comercio,
    input$filtro_tema,
    input$filtro_marca,
    input$filtro_mascota,
    input$filtro_texto,
    input$filtro_precio,
    input$filtro_solo_comparables,
    input$filtro_solo_promociones,
    input$rango_fechas,
    input$filtro_ejecucion
  )

  # --- 4. PESTAÑA 1: INDICADORES (Alineados con los 17 productos verificados y catálogo limpio) ---
  output$tarjetas_indicadores <- renderUI({
    trigger_actualizacion()
    nlp_obj <- objetos_nlp()
    ind <- obtener_indicadores(productos_val3c = nlp_obj$val3c)
    n_temas <- nlp_obj$temas$k_optimo
    n_val3c <- if (!is.null(nlp_obj$val3c$resumen$productos_validada_3_comercios)) nlp_obj$val3c$resumen$productos_validada_3_comercios else 17L
    n_act2c <- if (!is.null(nlp_obj$val3c$resumen$productos_activos_al_menos_2)) nlp_obj$val3c$resumen$productos_activos_al_menos_2 else 211L

    tagList(
      layout_columns(
        col_widths = c(3, 3, 3, 3),
        value_box(
          title = "Productos Comparables",
          value = paste0(n_val3c, " verificados"),
          showcase = icon("tags"),
          theme = "primary",
          p(paste0("En los 3 supermercados · ", n_act2c, " en al menos 2 tiendas"), class = "small mb-0 fw-medium")
        ),
        value_box(
          title = "Supermercado Más Económico",
          value = ind$comercio_economico,
          showcase = icon("trophy"),
          theme = "success",
          p(ind$prom_economico, class = "small mb-0 fw-medium")
        ),
        value_box(
          title = "Ahorro Potencial Promedio",
          value = paste0(ind$ahorro_promedio, "%"),
          showcase = icon("piggy-bank"),
          theme = "info",
          p(paste0("Equivale a $", ind$ahorro_pesos, " COP por producto comparable"), class = "small mb-0 fw-medium")
        ),
        value_box(
          title = "Catálogo Analizado",
          value = paste0(format(nlp_obj$indice$metricas$n_documentos, big.mark = ".", decimal.mark = ","), " · ", n_temas, " categorías"),
          showcase = icon("layer-group"),
          theme = "secondary",
          p("Productos de mascotas en Éxito, Jumbo y Olímpica", class = "small mb-0 fw-medium")
        )
      ),
      br(),
      layout_columns(
        col_widths = c(4, 4, 4),
        value_box(
          title = "Precios Monitoreados",
          value = format(ind$n_historial, big.mark = ".", decimal.mark = ","),
          showcase = icon("chart-simple"),
          theme = "secondary",
          p(paste0("Historial sobre ", ind$n_anuncios_validos, " productos de mascotas"), class = "small mb-0 fw-medium")
        ),
        value_box(
          title = "Actualizaciones Registradas",
          value = ind$n_ejecuciones,
          showcase = icon("calendar-check"),
          theme = "warning",
          p(paste0("Seguimiento desde ", ind$primera_fecha), class = "small mb-0 fw-medium")
        ),
        value_box(
          title = "Última Actualización",
          value = ind$ultima_fecha,
          showcase = icon("clock"),
          theme = "dark",
          p(paste0("Estado del último corte: ", ind$estado_ultima_ej), class = "small mb-0 fw-medium")
        )
      ),
      br(),
      div(
        class = "card bg-white",
        div(
          class = "card-header fw-bold text-primary d-flex justify-content-between align-items-center",
          span(icon("arrow-trend-up", class = "me-2"), "Cambios de Precio Recientes en el Catálogo (Última consulta vs. anterior)"),
          span(class = "badge bg-light text-dark border", paste0("Corte: ", ind$ultima_fecha))
        ),
        div(
          class = "card-body py-3",
          fluidRow(
            column(4, class = "text-center border-end",
                   h3(class = "fw-bold text-danger mb-0", ind$subidas),
                   span(class = "text-muted small", icon("arrow-up"), " Subieron de precio")),
            column(4, class = "text-center border-end",
                   h3(class = "fw-bold text-success mb-0", ind$bajadas),
                   span(class = "text-muted small", icon("arrow-down"), " Bajaron de precio")),
            column(4, class = "text-center",
                   h3(class = "fw-bold text-secondary mb-0", ind$iguales),
                   span(class = "text-muted small", icon("minus"), " Sin variación"))
          )
        )
      )
    )
  })

  # --- 5. MÓDULO 1: BUSCADOR INTELIGENTE ---
  filtros_buscador_activos <- reactive({
    list(
      comercios = input$filtro_comercio,
      temas = input$filtro_tema,
      marcas = input$filtro_marca,
      especies = input$filtro_mascota,
      precio_min = input$filtro_precio[1],
      precio_max = input$filtro_precio[2],
      solo_comparables = isTRUE(input$filtro_solo_comparables),
      solo_promociones = isTRUE(input$filtro_solo_promociones)
    )
  })

  ejecutar_busqueda_segura <- function(estrategia_cod) {
    val_q <- validar_texto_busqueda(input$consulta_nl, max_len = 120L)
    nlp_obj <- objetos_nlp()
    usar_corr <- !isTRUE(forzar_consulta_original())

    res <- buscar_anuncios(
      consulta = val_q$limpio,
      indice = nlp_obj$indice,
      estrategia = estrategia_cod,
      top_k = as.integer(input$top_k_busqueda),
      modelo_corrector = nlp_obj$corrector,
      usar_correccion = usar_corr,
      filtros = filtros_buscador_activos()
    )
    res$validacion <- val_q
    res
  }

  busqueda_unica_reactiva <- reactive({
    req(input$estrategia_busqueda != "lado_a_lado")
    ejecutar_busqueda_segura(input$estrategia_busqueda)
  }) |> bindCache(
    trigger_actualizacion(),
    input$consulta_nl,
    input$estrategia_busqueda,
    input$top_k_busqueda,
    forzar_consulta_original(),
    filtros_buscador_activos()
  )

  busqueda_izq_reactiva <- reactive({
    req(input$estrategia_busqueda == "lado_a_lado")
    ejecutar_busqueda_segura(input$estrategia_izq)
  }) |> bindCache(
    trigger_actualizacion(),
    input$consulta_nl,
    input$estrategia_izq,
    input$top_k_busqueda,
    forzar_consulta_original(),
    filtros_buscador_activos()
  )

  busqueda_der_reactiva <- reactive({
    req(input$estrategia_busqueda == "lado_a_lado")
    ejecutar_busqueda_segura(input$estrategia_der)
  }) |> bindCache(
    trigger_actualizacion(),
    input$consulta_nl,
    input$estrategia_der,
    input$top_k_busqueda,
    forzar_consulta_original(),
    filtros_buscador_activos()
  )

  output$banner_correccion_busqueda <- renderUI({
    res_ref <- if (input$estrategia_busqueda == "lado_a_lado") busqueda_izq_reactiva() else busqueda_unica_reactiva()

    avisos <- list()
    if (!res_ref$validacion$valido && !is.null(res_ref$validacion$mensaje)) {
      avisos[[length(avisos) + 1L]] <- div(
        class = "alert alert-warning py-2 mb-2",
        icon("triangle-exclamation", class = "me-2"),
        res_ref$validacion$mensaje,
        " Se evaluaron los primeros 120 caracteres."
      )
    }

    if (isTRUE(res_ref$hubo_correccion)) {
      avisos[[length(avisos) + 1L]] <- div(
        class = "alert alert-info py-2 mb-2 d-flex justify-content-between align-items-center flex-wrap",
        div(
          icon("wand-magic-sparkles", class = "me-2"),
          "Se buscó: ", tags$strong(res_ref$consulta_efectiva),
          tags$span(class = "text-muted ms-2", paste0("(texto escrito: \"", res_ref$consulta_original, "\")"))
        ),
        actionLink(
          "btn_forzar_original",
          label = paste0("Buscar exactamente: \"", res_ref$consulta_original, "\""),
          class = "fw-bold text-primary"
        )
      )
    } else if (isTRUE(forzar_consulta_original()) && nchar(res_ref$consulta_original) > 0) {
      corr_check <- corregir_consulta(res_ref$consulta_original, objetos_nlp()$corrector)
      if (isTRUE(corr_check$hubo_correccion)) {
        avisos[[length(avisos) + 1L]] <- div(
          class = "alert alert-secondary py-2 mb-2 d-flex justify-content-between align-items-center flex-wrap",
          div(
            icon("keyboard", class = "me-2"),
            "Buscando literalmente: ", tags$strong(res_ref$consulta_original)
          ),
          actionLink(
            "btn_usar_correccion",
            label = paste0("Usar corrección sugerida: \"", corr_check$consulta_corregida, "\""),
            class = "fw-bold text-primary"
          )
        )
      }
    }

    if (length(avisos) == 0) return(NULL)
    tagList(avisos)
  })

  formatear_tabla_busqueda_dt <- function(res_obj, modo_compacto = FALSE) {
    tb <- res_obj$resultados
    if (nrow(tb) == 0) return(NULL)

    urls <- construir_url_anuncio(tb$comercio, tb$id_anuncio)
    tb$enlace_html <- ifelse(
      urls != "",
      paste0('<a href="', urls, '" target="_blank" class="fw-semibold">ver tienda</a>'),
      "N/D"
    )

    tb$comercio_badge <- sprintf(
      '<span class="badge" style="background-color:%s; color:%s;">%s</span>',
      color_comercio(tb$comercio),
      ifelse(tb$comercio == "Exito", "#1E293B", "#FFFFFF"),
      tb$comercio
    )

    tb$precio_fecha <- paste0(
      "$", format(round(tb$precio, 0), big.mark = ".", decimal.mark = ",", scientific = FALSE),
      '<br/><small class="text-muted">', substr(as.character(tb$fecha_consulta), 1, 10), "</small>"
    )

    tb$precio_unitario_html <- ifelse(
      !is.na(tb$precio_unidad_contenido) & !is.na(tb$unidad_precio_contenido),
      paste0(
        "$", format(tb$precio_unidad_contenido, big.mark = ".", decimal.mark = ",", nsmall = 2, trim = TRUE),
        " ", tb$unidad_precio_contenido,
        ifelse(tb$es_menor_precio_unitario, ' <span class="badge bg-success ms-1">★ Mejor precio/unidad</span>', "")
      ),
      '<span class="text-muted">Sin medida declarada</span>'
    )

    tb$flag_mejor <- ifelse(tb$es_menor_precio_unitario, "SI", "NO")

    if (modo_compacto) {
      df_show <- data.frame(
        Pos = tb$posicion,
        Puntaje = sprintf("%.3f", tb$puntaje),
        Comercio = tb$comercio_badge,
        Anuncio = tb$texto_original,
        Presentacion = ifelse(is.na(tb$presentacion_extraida), "N/D", tb$presentacion_extraida),
        Precio = tb$precio_fecha,
        Precio_Contenido = tb$precio_unitario_html,
        Enlace = tb$enlace_html,
        flag_mejor = tb$flag_mejor,
        stringsAsFactors = FALSE
      )
      col_nombres <- c("#", "Relevancia", "Supermercado", "Producto", "Presentación", "Último Precio", "Precio por Unidad", "Enlace", "flag_mejor")
      idx_hide <- 8L
    } else {
      df_show <- data.frame(
        Pos = tb$posicion,
        Puntaje = sprintf("%.4f", tb$puntaje),
        Comercio = tb$comercio_badge,
        Anuncio = tb$texto_original,
        Marca = ifelse(is.na(tb$marca_extraida), "Sin marca", tb$marca_extraida),
        Presentacion = ifelse(is.na(tb$presentacion_extraida), "N/D", tb$presentacion_extraida),
        Precio = tb$precio_fecha,
        Precio_Contenido = tb$precio_unitario_html,
        Enlace = tb$enlace_html,
        flag_mejor = tb$flag_mejor,
        stringsAsFactors = FALSE
      )
      col_nombres <- c("Posición", "Relevancia", "Supermercado", "Producto", "Marca", "Presentación", "Último Precio (Fecha)", "Precio por Unidad", "Enlace", "flag_mejor")
      idx_hide <- 9L
    }

    datatable(
      df_show,
      escape = FALSE,
      rownames = FALSE,
      selection = "single",
      colnames = col_nombres,
      options = list(
        dom = "t",
        paging = FALSE,
        ordering = FALSE,
        scrollX = TRUE,
        columnDefs = list(list(visible = FALSE, targets = idx_hide))
      )
    ) %>%
      formatStyle(
        "flag_mejor",
        target = "row",
        backgroundColor = styleEqual(c("SI", "NO"), c("#ECFDF5", "#FFFFFF")),
        fontWeight = styleEqual(c("SI", "NO"), c("600", "400"))
      )
  }

  etiqueta_estrategia <- function(cod) {
    switch(
      cod,
      "hibrido_bm25_atributos" = "Modo Inteligente (texto + marca y tamaño)",
      "bm25" = "Por relevancia de palabras (BM25)",
      "tfidf_coseno" = "Por similitud de texto (TF-IDF)",
      cod
    )
  }

  output$contenedor_resultados_busqueda <- renderUI({
    if (input$estrategia_busqueda != "lado_a_lado") {
      res <- busqueda_unica_reactiva()
      if (nrow(res$resultados) == 0) {
        return(div(
          class = "alert alert-light border text-center py-4",
          icon("circle-info", class = "fa-2x text-primary mb-2"),
          h5(class = "fw-bold mb-1", "Sin resultados para mostrar"),
          p(class = "text-muted mb-0", res$mensaje)
        ))
      }
      tagList(
        div(
          class = "d-flex justify-content-between align-items-center mb-2 flex-wrap",
          span(class = "fw-semibold text-primary", paste0("Modo activo: ", etiqueta_estrategia(res$estrategia))),
          span(class = "text-muted small", icon("hand-pointer"), " Haz clic en un producto para ver si tiene equivalentes en otros supermercados.")
        ),
        DTOutput("tabla_busqueda_unica")
      )
    } else {
      res_l <- busqueda_izq_reactiva()
      res_r <- busqueda_der_reactiva()
      if (nrow(res_l$resultados) == 0 && nrow(res_r$resultados) == 0) {
        return(div(
          class = "alert alert-light border text-center py-4",
          icon("circle-info", class = "fa-2x text-primary mb-2"),
          h5(class = "fw-bold mb-1", "Sin resultados en ambos modos"),
          p(class = "text-muted mb-0", res_l$mensaje)
        ))
      }
      layout_columns(
        col_widths = c(6, 6),
        div(
          class = "card p-2",
          h6(class = "fw-bold text-primary mb-2", paste0("A · ", etiqueta_estrategia(input$estrategia_izq))),
          if (nrow(res_l$resultados) == 0) p(class = "text-muted", res_l$mensaje) else DTOutput("tabla_busqueda_izq")
        ),
        div(
          class = "card p-2",
          h6(class = "fw-bold text-success mb-2", paste0("B · ", etiqueta_estrategia(input$estrategia_der))),
          if (nrow(res_r$resultados) == 0) p(class = "text-muted", res_r$mensaje) else DTOutput("tabla_busqueda_der")
        )
      )
    }
  })

  output$tabla_busqueda_unica <- renderDT({
    formatear_tabla_busqueda_dt(busqueda_unica_reactiva(), modo_compacto = FALSE)
  })
  output$tabla_busqueda_izq <- renderDT({
    formatear_tabla_busqueda_dt(busqueda_izq_reactiva(), modo_compacto = TRUE)
  })
  output$tabla_busqueda_der <- renderDT({
    formatear_tabla_busqueda_dt(busqueda_der_reactiva(), modo_compacto = TRUE)
  })

  # Al hacer clic en una fila del buscador, sincronizar con Productos Equivalentes
  observeEvent(input$tabla_busqueda_unica_rows_selected, {
    idx_fila <- input$tabla_busqueda_unica_rows_selected
    res <- busqueda_unica_reactiva()$resultados
    req(length(idx_fila) == 1, nrow(res) >= idx_fila)
    id_clic <- res$id_anuncio[idx_fila]

    det <- obtener_detalle_y_equivalentes_anuncio(id_clic, "Todos")
    if (nrow(det$equivalentes) > 0) {
      updateSelectizeInput(session, "anuncio_emparejamiento_sel", selected = id_clic)
      showNotification(
        sprintf("Este producto tiene %d equivalente(s) en otros supermercados. Abre la pestaña 'Productos Equivalentes' para compararlos.", nrow(det$equivalentes)),
        type = "message", duration = 6
      )
    } else {
      showNotification("Este producto no tiene un equivalente encontrado en los otros supermercados.", type = "warning", duration = 5)
    }
  })

  # --- 6. MÓDULO 2: PRODUCTOS EQUIVALENTES ---
  detalle_emparejamiento_reactivo <- reactive({
    req(input$anuncio_emparejamiento_sel)
    obtener_detalle_y_equivalentes_anuncio(input$anuncio_emparejamiento_sel, input$filtro_estado_emp)
  }) |> bindCache(
    trigger_actualizacion(),
    input$anuncio_emparejamiento_sel,
    input$filtro_estado_emp
  )

  output$tarjeta_anuncio_base_emp <- renderUI({
    det <- detalle_emparejamiento_reactivo()
    b <- det$base
    if (nrow(b) == 0) return(NULL)

    pres_b <- if (!is.na(b$contenido[1]) && !is.na(b$unidad[1])) paste0(round(b$contenido[1], 0), " ", b$unidad[1]) else "Sin medida"
    pu_b <- if (!is.na(b$precio_unidad_contenido[1])) paste0("$", format(b$precio_unidad_contenido[1], decimal.mark = ","), " ", b$unidad_precio_contenido[1]) else "N/D"
    url_b <- construir_url_anuncio(b$comercio[1], b$id_anuncio[1])

    div(
      class = "card mb-3 border-primary",
      div(
        class = "card-body py-2 d-flex justify-content-between align-items-center flex-wrap",
        div(
          span(
            class = "badge me-2",
            style = sprintf("background-color:%s; color:%s;", color_comercio(b$comercio[1]), ifelse(b$comercio[1] == "Exito", "#1E293B", "#FFFFFF")),
            b$comercio[1]
          ),
          tags$strong(b$texto_original[1]),
          tags$span(class = "text-muted ms-2", paste0("(", ifelse(is.na(b$marca_extraida[1]), "Sin marca", b$marca_extraida[1]), " · ", pres_b, ")"))
        ),
        div(
          tags$span(class = "fw-bold text-primary me-3", paste0("Precio: $", format(round(b$precio[1], 0), big.mark = ".", decimal.mark = ","))),
          tags$span(class = "text-muted me-3", paste0("Por unidad: ", pu_b)),
          if (url_b != "") tags$a(href = url_b, target = "_blank", "ver en tienda", class = "small fw-semibold")
        )
      )
    )
  })

  output$tabla_equivalentes_emp <- renderDT({
    det <- detalle_emparejamiento_reactivo()
    eq <- det$equivalentes
    b <- det$base

    if (nrow(eq) == 0) {
      return(datatable(
        data.frame(Mensaje = "No hay equivalentes para este producto con el filtro seleccionado."),
        rownames = FALSE, options = list(dom = "t")
      ))
    }

    precio_ref <- if (nrow(b) > 0 && !is.na(b$precio[1]) && b$precio[1] > 0) b$precio[1] else NA_real_
    urls <- construir_url_anuncio(eq$comercio_equiv, eq$id_anuncio_equiv)

    badge_com <- sprintf(
      '<span class="badge" style="background-color:%s; color:%s;">%s</span>',
      color_comercio(eq$comercio_equiv),
      ifelse(eq$comercio_equiv == "Exito", "#1E293B", "#FFFFFF"),
      eq$comercio_equiv
    )

    badge_est <- ifelse(
      eq$estado == "validada", '<span class="badge bg-success">validada</span>',
      ifelse(eq$estado == "propuesta", '<span class="badge bg-warning text-dark">propuesta</span>',
             '<span class="badge bg-danger">rechazada</span>')
    )

    pres_eq <- ifelse(!is.na(eq$contenido) & !is.na(eq$unidad), paste0(round(eq$contenido, 0), " ", eq$unidad), "N/D")
    pu_eq <- ifelse(
      !is.na(eq$precio_unidad_contenido) & !is.na(eq$unidad_precio_contenido),
      paste0("$", format(eq$precio_unidad_contenido, decimal.mark = ",", nsmall = 2, trim = TRUE), " ", eq$unidad_precio_contenido),
      "N/D"
    )
    diff_txt <- if (!is.na(precio_ref)) {
      pct <- round((eq$precio - precio_ref) / precio_ref * 100, 1)
      ifelse(pct < 0, sprintf('<span class="text-success fw-bold">%.1f%%</span>', pct),
             ifelse(pct > 0, sprintf('<span class="text-danger">+%.1f%%</span>', pct), "0.0%"))
    } else {
      rep("N/D", nrow(eq))
    }

    df_out <- data.frame(
      Comercio = badge_com,
      Anuncio_Equivalente = eq$texto_original,
      Marca_Presentacion = paste0(eq$marca, " · ", pres_eq),
      Coincidencia = sprintf("<b>%.0f%%</b> <small class='text-muted'>(%.2f)</small>", eq$puntaje * 100, eq$puntaje),
      Precio = paste0("$", format(round(eq$precio, 0), big.mark = ".", decimal.mark = ",")),
      Precio_Unitario = pu_eq,
      Dif_vs_Base = diff_txt,
      Estado = badge_est,
      Enlace = ifelse(urls != "", paste0('<a href="', urls, '" target="_blank">abrir</a>'), "N/D"),
      stringsAsFactors = FALSE
    )

    datatable(
      df_out,
      escape = FALSE,
      rownames = FALSE,
      colnames = c("Supermercado", "Producto Equivalente", "Marca · Presentación", "Coincidencia", "Último Precio", "Precio por Unidad", "Diferencia", "Estado", "Enlace"),
      options = list(dom = "t", paging = FALSE, scrollX = TRUE)
    )
  })

  output$tabla_resumen_val3c <- renderDT({
    val3c <- objetos_nlp()$val3c
    g3 <- val3c$grupos_3_comercios
    req(!is.null(g3), nrow(g3) > 0)

    an3 <- val3c$anuncios_3_comercios
    res_p <- an3 %>%
      group_by(id_grupo_validado, comercio) %>%
      summarise(p_min = min(precio, na.rm = TRUE), .groups = "drop") %>%
      tidyr::pivot_wider(names_from = comercio, values_from = p_min)

    tabla_v <- g3 %>%
      left_join(res_p, by = "id_grupo_validado") %>%
      mutate(Ahorro_Max = precio_max - precio_min) %>%
      select(nombre_amigable, Exito, Jumbo, Olimpica, Ahorro_Max)

    datatable(
      tabla_v,
      rownames = FALSE,
      colnames = c("Producto", "Éxito ($)", "Jumbo ($)", "Olímpica ($)", "Ahorro Máximo ($)"),
      options = list(pageLength = 6, scrollX = TRUE)
    ) %>%
      formatCurrency(c("Exito", "Jumbo", "Olimpica", "Ahorro_Max"), currency = "$", interval = 3, mark = ".", digits = 0)
  })

  observeEvent(input$btn_agregar_val3c_canasta, {
    sel_nuevos <- input$val3c_agregar_sel
    if (is.null(sel_nuevos) || length(sel_nuevos) == 0) {
      showNotification("Selecciona al menos un producto de la lista para agregarlo.", type = "warning")
      return()
    }
    actuales <- isolate(input$canasta_productos)
    combinados <- unique(c(actuales, sel_nuevos))
    updateSelectizeInput(session, "canasta_productos", selected = combinados)
    nav_select("navegacion_principal", "Canasta")
    showNotification(sprintf("Se agregaron %d producto(s) a la Canasta.", length(sel_nuevos)), type = "message")
  })

  observeEvent(input$btn_cargar_17_val3c_canasta, {
    g3 <- objetos_nlp()$val3c$grupos_3_comercios
    req(!is.null(g3), nrow(g3) > 0)
    updateSelectizeInput(session, "canasta_productos", selected = g3$id_grupo_validado)
    nav_select("navegacion_principal", "Canasta")
    showNotification("Se cargaron los 17 productos comparables en la Canasta.", type = "message")
  })

  # Botones rápidos dentro de Canasta
  observeEvent(input$btn_preset_17_t4, {
    opts_c <- obtener_opciones_canasta(objetos_nlp()$val3c)
    req(nrow(opts_c) > 0)
    updateSelectizeInput(session, "canasta_productos", selected = opts_c$id_homologado)
  })
  observeEvent(input$btn_preset_t2, {
    opts_c <- obtener_opciones_canasta(objetos_nlp()$val3c)
    req(nrow(opts_c) > 0)
    updateSelectizeInput(session, "canasta_productos", selected = head(opts_c$id_homologado, 5))
  })
  observeEvent(input$btn_limpiar_canasta, {
    updateSelectizeInput(session, "canasta_productos", selected = character(0))
  })

  # --- 7. MÓDULO 3: EXPLORACIÓN POR TEMAS (Ambos gráficos alineados fila a fila) ---
  datos_temas_filtrados <- reactive({
    nlp_obj <- objetos_nlp()
    meta <- nlp_obj$indice$metadatos
    res_t <- nlp_obj$temas

    keep <- rep(TRUE, nrow(meta))
    if (length(input$filtro_comercio) > 0) {
      keep <- keep & (meta$comercio %in% input$filtro_comercio)
    }
    if (!is.null(input$filtro_tema) && length(input$filtro_tema) > 0 && "tema_nombre" %in% names(meta)) {
      keep <- keep & (meta$tema_nombre %in% input$filtro_tema)
    }
    if (!is.null(input$filtro_marca) && length(input$filtro_marca) > 0) {
      keep <- keep & (!is.na(meta$marca_extraida) & meta$marca_extraida %in% input$filtro_marca)
    }
    if (isTRUE(input$filtro_solo_promociones) && "en_promocion" %in% names(meta)) {
      keep <- keep & (meta$en_promocion == 1)
    }
    meta_sub <- meta[keep, , drop = FALSE]
    list(meta = meta_sub, resumen_global = res_t$resumen_temas)
  }) |> bindCache(
    trigger_actualizacion(),
    input$filtro_comercio,
    input$filtro_tema,
    input$filtro_marca,
    input$filtro_solo_promociones
  )

  # Orden compartido entre ambos gráficos de Exploración por Temas
  orden_temas_activo <- reactive({
    dt_t <- datos_temas_filtrados()$meta
    validate(need(nrow(dt_t) > 0, "No hay productos para los filtros seleccionados."))
    dt_t %>%
      count(tema_nombre, name = "total_t") %>%
      arrange(total_t) %>%
      pull(tema_nombre)
  })

  output$plotly_temas_comercio <- renderPlotly({
    dt_t <- datos_temas_filtrados()$meta
    validate(need(nrow(dt_t) > 0, "No hay productos para los filtros seleccionados."))
    niveles <- orden_temas_activo()

    conteo <- dt_t %>%
      group_by(tema_nombre, comercio) %>%
      summarise(n = n(), .groups = "drop")

    tot_tema <- conteo %>%
      group_by(tema_nombre) %>%
      summarise(total_t = sum(n), .groups = "drop")

    conteo <- conteo %>%
      left_join(tot_tema, by = "tema_nombre") %>%
      mutate(
        pct = round(100 * n / pmax(total_t, 1), 1),
        tema_factor = factor(tema_nombre, levels = niveles)
      )

    es_prop <- identical(input$modo_grafico_temas, "proporcion")
    p <- plot_ly()
    for (com in intersect(c("Exito", "Jumbo", "Olimpica"), unique(conteo$comercio))) {
      sub_c <- conteo[conteo$comercio == com, , drop = FALSE]
      val_x <- if (es_prop) sub_c$pct else sub_c$n
      p <- p %>% add_trace(
        data = sub_c,
        y = ~tema_factor,
        x = val_x,
        type = "bar",
        orientation = "h",
        name = com,
        marker = list(color = PALETA_COMERCIOS[[com]]),
        hovertemplate = paste0(
          "<b>%{y}</b><br>Supermercado: ", com,
          "<br>Productos: ", sub_c$n, " (", sub_c$pct, "%)<extra></extra>"
        )
      )
    }

    p %>% layout(
      barmode = "stack",
      title = list(text = if (es_prop) "Participación por supermercado (%)" else "Cantidad de productos por categoría y supermercado", font = list(size = 14)),
      xaxis = list(title = if (es_prop) "Participación (%)" else "Número de productos"),
      yaxis = list(title = "", categoryorder = "array", categoryarray = niveles),
      legend = list(orientation = "h", y = -0.15),
      margin = list(l = 235, r = 20, t = 45, b = 55)
    )
  }) |> bindCache(
    trigger_actualizacion(),
    input$filtro_comercio,
    input$filtro_tema,
    input$filtro_marca,
    input$filtro_solo_promociones,
    input$modo_grafico_temas
  )

  output$plotly_temas_precios <- renderPlotly({
    dt_t <- datos_temas_filtrados()$meta
    dt_t <- dt_t[!is.na(dt_t$precio) & dt_t$precio > 0, , drop = FALSE]
    validate(need(nrow(dt_t) > 0, "Sin precios válidos para graficar."))
    niveles <- orden_temas_activo()

    est_p <- dt_t %>%
      group_by(tema_nombre) %>%
      summarise(
        n = n(),
        p25 = round(as.numeric(quantile(precio, 0.25)), 0),
        mediana = round(median(precio), 0),
        p75 = round(as.numeric(quantile(precio, 0.75)), 0),
        .groups = "drop"
      ) %>%
      mutate(tema_factor = factor(tema_nombre, levels = niveles)) %>%
      arrange(tema_factor)

    plot_ly(
      data = est_p,
      y = ~tema_factor,
      x = ~mediana,
      type = "bar",
      orientation = "h",
      marker = list(color = "#1E3A5F"),
      error_x = list(
        type = "data",
        symmetric = FALSE,
        array = est_p$p75 - est_p$mediana,
        arrayminus = est_p$mediana - est_p$p25,
        color = "#64748B"
      ),
      hovertemplate = paste0(
        "<b>%{y}</b><br>Precio típico: $%{x:,.0f} COP",
        "<br>Rango habitual (25%–75%): $", format(est_p$p25, big.mark = ".", decimal.mark = ","), " – $", format(est_p$p75, big.mark = ".", decimal.mark = ","),
        "<br>Productos: ", est_p$n, "<extra></extra>"
      )
    ) %>%
      layout(
        title = list(text = "Precio típico y rango habitual por categoría", font = list(size = 14)),
        xaxis = list(title = "Precio en COP ($)", tickprefix = "$"),
        yaxis = list(title = "", showticklabels = FALSE, categoryorder = "array", categoryarray = niveles),
        margin = list(l = 20, r = 25, t = 45, b = 55)
      )
  }) |> bindCache(
    trigger_actualizacion(),
    input$filtro_comercio,
    input$filtro_tema,
    input$filtro_marca,
    input$filtro_solo_promociones
  )

  output$tabla_resumen_temas <- renderDT({
    res_g <- datos_temas_filtrados()$resumen_global
    df_t <- res_g[, c(
      "nombre_tema", "n_anuncios", "n_exito", "n_jumbo", "n_olimpica",
      "precio_mediano", "terminos_representativos", "ejemplos_anuncios"
    )]
    datatable(
      df_t,
      rownames = FALSE,
      colnames = c(
        "Categoría / Tema", "Total", "Éxito", "Jumbo", "Olímpica",
        "Precio Típico", "Palabras Clave", "Ejemplos de Productos"
      ),
      options = list(pageLength = 10, scrollX = TRUE)
    ) %>%
      formatCurrency("precio_mediano", currency = "$", interval = 3, mark = ".", digits = 0)
  })

  # --- 8. TABLA ÚLTIMOS PRECIOS Y DESCARGA CSV ---
  output$tabla_precios <- renderDT({
    df <- datos_precios()
    names(df) <- tolower(names(df))

    if (nrow(df) == 0) {
      return(datatable(data.frame(Mensaje = "Ningún producto coincide con los filtros actuales."), rownames = FALSE))
    }

    urls <- construir_url_anuncio(df$comercio, df$id_anuncio)
    enlace <- ifelse(urls != "", paste0('<a href="', urls, '" target="_blank">ver tienda</a>'), "N/D")

    com_badge <- sprintf(
      '<span class="badge" style="background-color:%s; color:%s;">%s</span>',
      color_comercio(df$comercio),
      ifelse(df$comercio == "Exito", "#1E293B", "#FFFFFF"),
      df$comercio
    )

    pu_txt <- if ("precio_unidad_contenido" %in% names(df)) {
      ifelse(
        !is.na(df$precio_unidad_contenido) & !is.na(df$unidad_precio_contenido),
        paste0("$", format(df$precio_unidad_contenido, decimal.mark = ",", nsmall = 2, trim = TRUE), " ", df$unidad_precio_contenido),
        "N/D"
      )
    } else {
      paste0("$", format(df$precio_x_und, big.mark = ".", decimal.mark = ","))
    }

    disp_txt <- if ("estado_disponibilidad" %in% names(df)) {
      ifelse(
        df$estado_disponibilidad == "Disponible",
        '<span class="badge bg-success">Disponible</span>',
        '<span class="badge bg-secondary">No observado</span>'
      )
    } else {
      rep("Disponible", nrow(df))
    }

    promo_txt <- if ("en_promocion" %in% names(df)) {
      ifelse(df$en_promocion == 1, ' <span class="badge bg-warning text-dark">Oferta/Baja</span>', "")
    } else {
      ""
    }

    df_out <- data.frame(
      Comercio = com_badge,
      Marca = ifelse(is.na(df$marca), "Sin marca", df$marca),
      Descripcion = paste0(df$presentacion_original, promo_txt),
      Presentacion = df$presentacion_estandar,
      Tema = if ("tema_nombre" %in% names(df)) df$tema_nombre else "General",
      Precio = df$precio,
      Precio_Contenido = pu_txt,
      Disponibilidad = disp_txt,
      Fecha = gsub("T", " ", substr(as.character(df$fecha_consulta), 1, 16)),
      Enlace = enlace,
      stringsAsFactors = FALSE
    )

    datatable(
      df_out,
      options = list(pageLength = 10, scrollX = TRUE),
      escape = FALSE,
      rownames = FALSE,
      colnames = c("Supermercado", "Marca", "Producto", "Presentación", "Categoría / Tema", "Precio", "Precio por Unidad", "Disponibilidad", "Fecha", "Enlace")
    ) %>%
      formatCurrency("Precio", currency = "$", interval = 3, mark = ".", digits = 0)
  })

  output$btn_descargar_csv <- downloadHandler(
    filename = function() paste0("comparador_precios_", Sys.Date(), ".csv"),
    content = function(file) write.csv(datos_precios(), file, row.names = FALSE, fileEncoding = "UTF-8")
  )

  # --- 9. VARIACIONES DE MERCADO ---
  datos_cambios <- reactive({
    req(input$ejecucion_anterior, input$ejecucion_actual, length(input$filtro_comercio) > 0)
    df <- comparar_ejecuciones(
      id_anterior = input$ejecucion_anterior,
      id_actual = input$ejecucion_actual,
      comercios_seleccionados = input$filtro_comercio,
      solo_comparables = isTRUE(input$filtro_solo_comparables)
    )
    umbral <- as.numeric(input$umbral_cambio_pct)
    df[is.na(df$diff_pct) | abs(df$diff_pct) >= umbral, , drop = FALSE]
  }) |> bindCache(
    trigger_actualizacion(),
    input$ejecucion_anterior,
    input$ejecucion_actual,
    input$filtro_comercio,
    input$filtro_solo_comparables,
    input$umbral_cambio_pct
  )

  output$resumen_estados_ejecuciones <- renderUI({
    df_c <- datos_cambios()
    n_sub <- sum(df_c$estado_cambio == "Subió", na.rm = TRUE)
    n_baj <- sum(df_c$estado_cambio == "Bajó", na.rm = TRUE)
    n_sin <- sum(df_c$estado_cambio == "Sin cambio", na.rm = TRUE)
    n_nue <- sum(df_c$estado_cambio == "Nuevo", na.rm = TRUE)
    n_noo <- sum(df_c$estado_cambio == "No observado", na.rm = TRUE)

    div(
      class = "d-flex gap-2 flex-wrap mb-3",
      span(class = "badge bg-danger fs-6", paste0("Subió: ", n_sub)),
      span(class = "badge bg-success fs-6", paste0("Bajó: ", n_baj)),
      span(class = "badge bg-secondary fs-6", paste0("Sin cambio: ", n_sin)),
      span(class = "badge bg-info text-dark fs-6", paste0("Productos Nuevos: ", n_nue)),
      span(class = "badge bg-dark fs-6", paste0("No Observados: ", n_noo))
    )
  })

  output$tabla_cambios <- renderDT({
    df_cambios <- datos_cambios()
    cols_show <- intersect(
      c("comercio", "marca", "producto", "precio_viejo", "precio_nuevo", "diff_pesos", "diff_pct", "estado_cambio", "estado_disponibilidad"),
      names(df_cambios)
    )
    df_show <- df_cambios[, cols_show, drop = FALSE]

    datatable(
      df_show,
      options = list(pageLength = 10, scrollX = TRUE),
      rownames = FALSE,
      colnames = c(
        "Supermercado", "Marca", "Producto", "Precio Anterior",
        "Precio Reciente", "Variación ($)", "Variación (%)", "Cambio", "Disponibilidad"
      )
    ) %>%
      formatCurrency(c("precio_viejo", "precio_nuevo", "diff_pesos"), currency = "$", interval = 3, mark = ".", digits = 0) %>%
      formatStyle(
        "estado_cambio",
        target = "row",
        backgroundColor = styleEqual(
          c("Subió", "Bajó", "Sin cambio", "Nuevo", "No observado"),
          c("#ffe6e6", "#e6ffe6", "#ffffff", "#e6f4ff", "#f3f4f6")
        )
      )
  })

  # --- 10. GRÁFICOS DE EVOLUCIÓN, PRECIO UNITARIO, DISTRIBUCIÓN Y MARCAS ---
  output$grafico_evolucion <- renderHighchart({
    req(input$producto_elegido)
    df_hist <- obtener_historico_producto(
      input$producto_elegido,
      fecha_inicio = as.character(input$rango_fechas[1]),
      fecha_fin = as.character(input$rango_fechas[2]),
      productos_val3c = objetos_nlp()$val3c
    )
    req(nrow(df_hist) > 0)

    df_hist$precio <- as.numeric(df_hist$precio)
    texto_fecha <- gsub(" ", "T", substr(as.character(df_hist$fecha_consulta), 1, 19))
    df_hist$fecha_hora <- as.POSIXct(texto_fecha, format = "%Y-%m-%dT%H:%M:%S")
    df_hist$fecha_ts <- datetime_to_timestamp(df_hist$fecha_hora)
    df_hist <- df_hist[!is.na(df_hist$fecha_ts) & !is.na(df_hist$precio), , drop = FALSE]

    # Garantizar estrictamente 1 punto por supermercado y marca temporal (evita saltos verticales)
    df_hist <- df_hist %>%
      group_by(Comercio, fecha_ts) %>%
      summarise(precio = min(precio, na.rm = TRUE), .groups = "drop") %>%
      arrange(Comercio, fecha_ts)
    req(nrow(df_hist) > 0)

    coms_presentes <- sort(unique(df_hist$Comercio))
    colores_fijos <- color_comercio(coms_presentes)

    hchart(df_hist, type = "line", hcaes(x = fecha_ts, y = precio, group = Comercio)) %>%
      hc_title(text = "Evolución del precio por supermercado") %>%
      hc_plotOptions(
        line = list(
          step = "left",
          lineWidth = 2.5,
          marker = list(enabled = TRUE, radius = 3.5)
        )
      ) %>%
      hc_xAxis(type = "datetime", title = list(text = "Fecha de consulta")) %>%
      hc_yAxis(title = list(text = "Precio (COP)"), labels = list(format = "${value:,.0f}")) %>%
      hc_tooltip(
        shared = TRUE,
        xDateFormat = "%Y-%m-%d %H:%M",
        pointFormat = "<span style=\"color:{series.color}\">\u25CF</span> <b>{series.name}</b>: ${point.y:,.0f} COP<br/>"
      ) %>%
      hc_colors(colores_fijos)
  }) |> bindCache(trigger_actualizacion(), input$producto_elegido, input$rango_fechas)

  output$grafico_unitario <- renderHighchart({
    req(input$prod_unitario_elegido)
    df_unit <- obtener_ultimo_precio_unitario(
      input$prod_unitario_elegido,
      productos_val3c = objetos_nlp()$val3c
    )
    req(nrow(df_unit) > 0)

    df_unit$precio_u <- as.numeric(df_unit$precio_u)
    unidad_lbl <- if ("unidad_precio" %in% names(df_unit) && !is.na(df_unit$unidad_precio[1])) {
      as.character(df_unit$unidad_precio[1])
    } else {
      "COP/unidad"
    }

    df_unit <- df_unit %>%
      arrange(Comercio) %>%
      mutate(color_hex = color_comercio(Comercio))

    hchart(df_unit, type = "column", hcaes(x = Comercio, y = precio_u, color = color_hex)) %>%
      hc_title(text = paste0("Precio por unidad de contenido (", unidad_lbl, ")")) %>%
      hc_xAxis(title = list(text = "Supermercado")) %>%
      hc_yAxis(title = list(text = paste0("Precio unitario (", unidad_lbl, ")")), labels = list(format = "${value:,.2f}")) %>%
      hc_tooltip(pointFormat = paste0(
        "<b>{point.Comercio}</b>: ${point.precio_u:,.2f} ", unidad_lbl,
        "<br/>Precio etiqueta: ${point.precio_etiqueta:,.0f} COP"
      ))
  }) |> bindCache(trigger_actualizacion(), input$prod_unitario_elegido)

  output$grafico_distribucion <- renderHighchart({
    df_dist <- datos_precios()
    names(df_dist) <- tolower(names(df_dist))
    df_dist$Comercio <- as.character(df_dist$comercio)
    df_dist$precio <- as.numeric(df_dist$precio)
    df_dist <- df_dist[!is.na(df_dist$precio) & !is.na(df_dist$Comercio) & df_dist$precio > 0, ]
    req(nrow(df_dist) > 0)

    cajas <- df_dist %>%
      group_by(Comercio) %>%
      summarise(
        low = min(precio, na.rm = TRUE),
        q1 = as.numeric(quantile(precio, 0.25, na.rm = TRUE)),
        median = median(precio, na.rm = TRUE),
        q3 = as.numeric(quantile(precio, 0.75, na.rm = TRUE)),
        high = max(precio, na.rm = TRUE),
        .groups = "drop"
      ) %>%
      arrange(Comercio) %>%
      mutate(color = color_comercio(Comercio))

    highchart() %>%
      hc_chart(type = "boxplot") %>%
      hc_title(text = "Distribución de precios por supermercado") %>%
      hc_xAxis(categories = cajas$Comercio, title = list(text = "Supermercado")) %>%
      hc_yAxis(title = list(text = "Precio (COP)"), labels = list(format = "${value:,.0f}")) %>%
      hc_add_series(
        data = cajas,
        type = "boxplot",
        name = "Precio (COP)",
        hcaes(x = Comercio, low = low, q1 = q1, median = median, q3 = q3, high = high, color = color),
        colorByPoint = TRUE
      ) %>%
      hc_colors(cajas$color)
  })

  output$grafico_marcas <- renderHighchart({
    df_base <- datos_precios()
    req(nrow(df_base) > 0)
    names(df_base) <- tolower(names(df_base))
    df_marcas <- df_base %>%
      mutate(marca_limpia = ifelse(is.na(marca) | marca == "", "SIN MARCA", marca)) %>%
      group_by(marca_limpia) %>%
      summarise(cantidad = n_distinct(id_anuncio), .groups = "drop") %>%
      arrange(desc(cantidad)) %>%
      slice_head(n = 15)

    highchart() %>%
      hc_chart(type = "pie") %>%
      hc_title(text = "Top 15 marcas en los productos filtrados") %>%
      hc_add_series(
        data = df_marcas,
        type = "pie",
        name = "Productos",
        hcaes(name = marca_limpia, y = cantidad),
        innerSize = "58%",
        dataLabels = list(enabled = TRUE, format = "<b>{point.name}</b>: {point.percentage:.1f} %")
      )
  })

  # --- 11. CANASTA DE MERCADO ---
  output$ui_cantidades_canasta <- renderUI({
    req(input$canasta_productos)
    opts_can <- obtener_opciones_canasta(objetos_nlp()$val3c)

    inputs_lista <- lapply(input$canasta_productos, function(id_p) {
      nombre_p <- opts_can$nombre_amigable[opts_can$id_homologado == id_p][1]
      if (is.na(nombre_p)) nombre_p <- id_p
      numericInput(
        inputId = paste0("cant_", id_p),
        label = paste("Cantidad:", nombre_p),
        value = 1, min = 1, max = 50, step = 1
      )
    })

    tagList(
      strong("2. Define las cantidades por producto:"),
      br(), br(),
      inputs_lista
    )
  })

  calculo_canasta <- reactive({
    req(length(input$canasta_productos) > 0)
    trigger_actualizacion()

    ids <- as.character(input$canasta_productos)
    df_precios <- obtener_precios_canasta(ids, productos_val3c = objetos_nlp()$val3c)
    req(nrow(df_precios) > 0)
    names(df_precios) <- tolower(names(df_precios))

    cantidades <- vapply(ids, function(id_p) {
      val <- input[[paste0("cant_", id_p)]]
      if (is.null(val) || is.na(val) || val < 1) 1 else as.numeric(val)
    }, numeric(1))
    df_cant <- data.frame(id_homologado = ids, cantidad = as.numeric(cantidades), stringsAsFactors = FALSE)

    df_calc <- df_precios %>%
      mutate(comercio = as.character(comercio), precio = as.numeric(precio)) %>%
      inner_join(df_cant, by = "id_homologado") %>%
      mutate(subtotal = precio * cantidad)

    optimo_por_prod <- df_calc %>%
      group_by(id_homologado, producto, cantidad) %>%
      summarise(min_subtotal = min(subtotal, na.rm = TRUE), .groups = "drop")

    costo_minimo <- sum(optimo_por_prod$min_subtotal, na.rm = TRUE)

    todos_comercios <- c("Exito", "Jumbo", "Olimpica")
    n_req <- length(ids)

    lista_filas <- lapply(todos_comercios, function(com) {
      sub_com <- df_calc[df_calc$comercio == com, , drop = FALSE]
      n_encontrados <- length(unique(sub_com$id_homologado))

      if (n_encontrados < n_req) {
        data.frame(
          Comercio = com,
          Estado = paste0("Incompleta (Faltan ", n_req - n_encontrados, " de ", n_req, " producto(s))"),
          Total_COP = NA_real_,
          Ahorro_vs_Unico = NA_real_,
          stringsAsFactors = FALSE
        )
      } else {
        sub_unico <- sub_com %>%
          group_by(id_homologado) %>%
          summarise(sub_min = min(subtotal, na.rm = TRUE), .groups = "drop")

        total_com <- sum(sub_unico$sub_min, na.rm = TRUE)
        data.frame(
          Comercio = com,
          Estado = sprintf("Canasta completa (%d productos)", n_req),
          Total_COP = total_com,
          Ahorro_vs_Unico = total_com - costo_minimo,
          stringsAsFactors = FALSE
        )
      }
    })

    resumen_comercios <- do.call(rbind, lista_filas)
    resumen_comercios <- resumen_comercios[order(resumen_comercios$Total_COP, na.last = TRUE), , drop = FALSE]

    list(costo_minimo = costo_minimo, comercios = resumen_comercios, n_productos = n_req)
  })

  output$resumen_canasta_optima <- renderUI({
    res <- calculo_canasta()
    mejor_unico <- suppressWarnings(min(res$comercios$Total_COP, na.rm = TRUE))
    peor_unico  <- suppressWarnings(max(res$comercios$Total_COP, na.rm = TRUE))
    com_mejor   <- if (is.finite(mejor_unico)) res$comercios$Comercio[which.min(res$comercios$Total_COP)][1] else "N/A"
    ahorro_vs_mejor <- if (is.finite(mejor_unico)) mejor_unico - res$costo_minimo else 0
    ahorro_vs_peor  <- if (is.finite(peor_unico)) peor_unico - res$costo_minimo else 0

    div(
      class = "card bg-light mb-3 border-success",
      div(
        class = "card-body",
        h5(class = "card-title text-success fw-bold", sprintf("Mejor combinación comprando por separado (%d productos)", res$n_productos)),
        p(
          class = "card-text fs-4 mb-1",
          strong("Costo mínimo comprando por separado: "),
          paste0("$", format(round(res$costo_minimo, 0), big.mark = ".", decimal.mark = ",")), " COP"
        ),
        if (is.finite(mejor_unico)) {
          p(
            class = "text-muted mb-0",
            sprintf(
              "Mejor opción en un solo supermercado: %s ($%s COP · ahorras $%s comprando cada producto donde salga más barato, y hasta $%s frente al más costoso).",
              com_mejor,
              format(round(mejor_unico, 0), big.mark = ".", decimal.mark = ","),
              format(round(ahorro_vs_mejor, 0), big.mark = ".", decimal.mark = ","),
              format(round(ahorro_vs_peor, 0), big.mark = ".", decimal.mark = ",")
            )
          )
        }
      )
    )
  })

  output$tabla_canasta_comercios <- renderDT({
    res <- calculo_canasta()
    datatable(
      res$comercios,
      options = list(dom = "t", ordering = FALSE),
      rownames = FALSE,
      colnames = c("Supermercado", "Disponibilidad", "Costo Total (COP)", "Diferencia vs. Comprar por Separado (COP)")
    ) %>%
      formatCurrency(c("Total_COP", "Ahorro_vs_Unico"), currency = "$", interval = 3, mark = ".", digits = 0)
  })
}
