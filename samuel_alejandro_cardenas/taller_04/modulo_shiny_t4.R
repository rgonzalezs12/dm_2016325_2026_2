# Modulo visual del Taller 4. Reutiliza los objetos precalculados.
source('texto.R', local=TRUE)

ruta_indice_t4 <- file.path('datos_procesados','indice_buscador_t4.rds')
if (!file.exists(ruta_indice_t4)) {
  stop("Falta datos_procesados/indice_buscador_t4.rds. Ejecuta source('03_buscador_t4.R')")
}
modelo_inicial_t4 <- readRDS(ruta_indice_t4)

leer_archivo_t4 <- function(nombre) {
  ruta <- file.path('datos_procesados', nombre)
  if (!file.exists(ruta)) return(data.frame())
  utils::read.csv(ruta, stringsAsFactors=FALSE, fileEncoding='UTF-8-BOM', check.names=FALSE)
}

unir_revision_t4 <- function(pares, revision) {
  if (!nrow(pares)) return(pares)
  pares$estado_revision <- rep('Propuesta', nrow(pares))
  if ('es_referencia' %in% names(pares)) {
    es_ref <- tolower(trimws(as.character(pares$es_referencia))) %in% c('true', 't', '1')
    pares$estado_revision[es_ref] <- 'Referencia anterior'
  }
  if (!nrow(revision) || !all(c('comercio_a','sku_a','comercio_b','sku_b','revision_manual') %in% names(revision))) return(pares)
  clave <- function(a,sa,b,sb) {
    x <- paste(a,sa,sep='|'); y <- paste(b,sb,sep='|')
    ifelse(x < y,paste(x,y,sep='||'),paste(y,x,sep='||'))
  }
  claves <- clave(pares$comercio_a,pares$sku_a,pares$comercio_b,pares$sku_b)
  revisadas <- clave(revision$comercio_a,revision$sku_a,revision$comercio_b,revision$sku_b)
  i <- match(claves,revisadas)
  respuestas <- suppressWarnings(as.integer(revision$revision_manual[i]))
  pares$estado_revision[!is.na(respuestas) & respuestas==1] <- 'Confirmado en revisión asistida'
  pares$estado_revision[!is.na(respuestas) & respuestas==0] <- 'Rechazado en revisión asistida'
  pares
}

pestana_buscador_t4 <- function() {
  bslib::nav_panel('Buscador de texto',
    tags$p('Busca con tus palabras. Los resultados usan TF-IDF y los filtros laterales.'),
    bslib::layout_columns(
      textInput('consulta_t4','¿Qué producto buscas?',placeholder='Ej. condnoes durex caja 3'),
      selectInput('metodo_t4','Método',choices=c('TF-IDF de palabras'='palabras','TF-IDF de caracteres'='caracteres')),
      selectInput('n_t4','Resultados',choices=c(5,10,20),selected=10),
      col_widths=c(6,4,2)
    ),
    checkboxInput('corregir_t4','Corregir posibles errores de escritura',TRUE),
    textOutput('consulta_utilizada_t4'),
    DT::DTOutput('resultados_busqueda_t4'),
    tags$small('Se compara el precio por unidad solo cuando hay una medida válida. El precio corresponde a la última captura del anuncio.')
  )
}

pestana_equivalencias_t4 <- function() {
  bslib::nav_panel('Equivalencias automáticas',
    tags$p('Propuestas calculadas con similitud textual, marca, variante y presentación, sin usar SKU ni los emparejamientos manuales como entradas.'),
    selectInput('anuncio_emparejar_t4','Anuncio de referencia',choices=character(),width='100%'),
    sliderInput('umbral_t4','Similitud mínima',min=0.35,max=0.90,value=0.40,step=0.05),
    tags$div(style='margin-top:18px;margin-bottom:12px;min-height:100px;',
      shiny::uiOutput('aviso_equivalencias_t4'),
      DT::DTOutput('tabla_equivalencias_t4')
    ),
    tags$p(style='margin-top:14px;font-size:0.88em;',
      'Las equivalencias son propuestas automáticas. Las rechazadas se conservan como evidencia, pero no se consideran válidas.')
  )
}

pestana_grupos_t4 <- function() {
  bslib::nav_panel('Grupos de productos',
    tags$p('Agrupación de los anuncios con TF-IDF, LSA y K-means. Las categorías comerciales no se usaron para crear los grupos.'),
    selectInput('grupo_elegido_t4','Grupo',choices='Todos'),
    bslib::layout_columns(
      bslib::card(bslib::card_header('Composición por comercio'),highcharter::highchartOutput('grafico_grupos_t4',height='360px')),
      bslib::card(bslib::card_header('Resumen de grupos'),DT::DTOutput('resumen_grupos_ui_t4')),
      col_widths=c(6,6)
    ),
    bslib::card(bslib::card_header('Anuncios del grupo'),DT::DTOutput('anuncios_grupos_ui_t4')),
    bslib::card(bslib::card_header('Comparación con subcategorías de cada tienda'),DT::DTOutput('cruce_grupos_ui_t4'))
  )
}

servidor_t4 <- function(input, output, session, version_datos) {
  modelo_t4 <- shiny::reactiveVal(modelo_inicial_t4)
  shiny::observeEvent(version_datos(), {
    if (file.exists(ruta_indice_t4)) {
      modelo_t4(readRDS(ruta_indice_t4))
      pares_t4(unir_revision_t4(leer_archivo_t4('emparejamientos_propuestos_t4.csv'),
                               leer_archivo_t4('pares_revisados_t4.csv')))
      resumen_t4(leer_archivo_t4('resumen_grupos_t4.csv'))
      grupos_t4(leer_archivo_t4('grupos_anuncios_t4.csv'))
      cruce_t4(leer_archivo_t4('grupos_vs_subcategorias_t4.csv'))
    }
  }, ignoreInit=TRUE)
  pares_t4 <- shiny::reactiveVal(unir_revision_t4(
    leer_archivo_t4('emparejamientos_propuestos_t4.csv'),
    leer_archivo_t4('pares_revisados_t4.csv')))
  resumen_t4 <- shiny::reactiveVal(leer_archivo_t4('resumen_grupos_t4.csv'))
  grupos_t4 <- shiny::reactiveVal(leer_archivo_t4('grupos_anuncios_t4.csv'))
  cruce_t4 <- shiny::reactiveVal(leer_archivo_t4('grupos_vs_subcategorias_t4.csv'))

  # Solo se ofrecen anuncios con al menos una propuesta al umbral elegido.
  shiny::observe({
    p <- pares_t4()
    umbral <- suppressWarnings(as.numeric(input$umbral_t4))
    if (length(umbral)!=1L || !is.finite(umbral)) umbral <- 0.40
    claves_validas <- character()
    if (nrow(p)) {
      p <- p[!is.na(p$puntaje) & p$puntaje >= umbral,,drop=FALSE]
      claves_validas <- unique(c(paste(p$comercio_a,p$sku_a,sep='|'),
                                paste(p$comercio_b,p$sku_b,sep='|')))
    }
    x <- modelo_t4()$corpus
    claves <- paste(x$comercio,x$sku,sep='|')
    idx <- which(claves %in% claves_validas)
    opciones <- stats::setNames(claves[idx],paste0(x$comercio[idx],' | ',x$nombre_original[idx]))
    actual <- shiny::isolate(input$anuncio_emparejar_t4)
    if (length(opciones)) {
      if (length(actual)!=1L || is.na(actual) || !actual %in% opciones) {
        actual <- if ('Cafam|2413' %in% opciones) 'Cafam|2413' else unname(opciones[[1]])
      }
      shiny::updateSelectInput(session,'anuncio_emparejar_t4',choices=opciones,selected=actual)
    } else {
      shiny::updateSelectInput(session,'anuncio_emparejar_t4',choices=character(),selected=character())
    }
  })
  shiny::observe({
    g <- resumen_t4()
    if (nrow(g)) shiny::updateSelectInput(session,'grupo_elegido_t4',choices=c('Todos'='',stats::setNames(as.character(g$grupo),g$nombre)))
  })

  busqueda_t4 <- shiny::reactive({
    consulta <- trimws(input$consulta_t4 %||% '')
    if (!nzchar(consulta)) return(list(datos=data.frame(),usada='',original=''))
    shiny::validate(shiny::need(nchar(consulta)<=160,'Escribe una consulta de máximo 160 caracteres.'))
    m <- modelo_t4()
    cor <- if (isTRUE(input$corregir_t4)) corregir_consulta_t4(consulta,m$corpus) else normalizar_texto(consulta)[1]
    metodo <- input$metodo_t4 %||% 'palabras'
    puntajes <- puntaje_tfidf(m[[metodo]],cor)
    f <- list(
      comercios=input$comercios,
      subcategoria=input$subcategoria %||% '', marca=input$marca %||% '',
      minimo=input$precio[[1]],maximo=input$precio[[2]],
      desde=as.character(input$fechas[[1]]),hasta=as.character(input$fechas[[2]]),
      promocion=isTRUE(input$promos), comparables=isTRUE(input$solo_comparables), texto=''
    )
    permitidos <- datos_filtrados_sql(f)
    seleccionables <- paste(permitidos$comercio,permitidos$sku,sep='|')
    corpus <- m$corpus
    idx <- which(puntajes>0 & paste(corpus$comercio,corpus$sku,sep='|') %in% seleccionables)
    idx <- head(idx[order(-puntajes[idx],corpus$comercio[idx],corpus$nombre_original[idx])],as.integer(input$n_t4))
    d <- corpus[idx,,drop=FALSE]
    d$posicion <- seq_along(idx)
    d$puntaje <- round(puntajes[idx],4)
    cols <- c('posicion','puntaje','comercio','nombre_original','marca_original',
              'ultimo_precio','ultima_fecha','precio_unitario','unidad_normalizada','url')
    d <- d[,intersect(cols,names(d)),drop=FALSE]
    if (nrow(d) && all(c('precio_unitario','unidad_normalizada') %in% names(d))) {
      d$menor_precio_unitario <- ''
      for (u in unique(d$unidad_normalizada)) {
        if (is.na(u) || !nzchar(u)) next
        validos <- which(d$unidad_normalizada==u & is.finite(d$precio_unitario) & d$precio_unitario>0)
        if (length(validos)) d$menor_precio_unitario[validos[which.min(d$precio_unitario[validos])]] <- 'Menor dentro de la unidad'
      }
    }
    list(datos=d,usada=cor,original=normalizar_texto(consulta)[1])
  })

  output$consulta_utilizada_t4 <- shiny::renderText({
    b <- busqueda_t4()
    if (!nzchar(b$usada)) return('Escribe una consulta para ver el ranking.')
    if (identical(b$usada,b$original)) paste('Se buscó:',b$usada)
    else paste('Se buscó:',b$usada,'| Texto original:',b$original,
               '— desmarca la corrección para buscarlo sin cambios.')
  })
  output$resultados_busqueda_t4 <- DT::renderDT({
    b <- busqueda_t4()
    shiny::validate(shiny::need(nzchar(b$usada),'Escribe un producto para comenzar.'),
                    shiny::need(nrow(b$datos)>0,'No se encontraron anuncios relevantes con estos filtros.'))
    DT::datatable(b$datos,rownames=FALSE,options=list(pageLength=10,scrollX=TRUE))
  })

  equivalencias_filtradas_t4 <- shiny::reactive({
    pares <- pares_t4()
    elegido <- input$anuncio_emparejar_t4
    if (!nrow(pares) || length(elegido)!=1L || is.na(elegido) || !nzchar(elegido)) return(data.frame())
    umbral <- suppressWarnings(as.numeric(input$umbral_t4))
    if (length(umbral)!=1L || !is.finite(umbral)) umbral <- 0.40
    a <- paste(pares$comercio_a,pares$sku_a,sep='|')
    b <- paste(pares$comercio_b,pares$sku_b,sep='|')
    mantener <- (a==elegido | b==elegido) & !is.na(pares$puntaje) & pares$puntaje >= umbral
    mantener[is.na(mantener)] <- FALSE
    pares[mantener,,drop=FALSE]
  })

  output$aviso_equivalencias_t4 <- shiny::renderUI({
    if (!nrow(pares_t4())) {
      return(tags$p('No se encontraron propuestas precalculadas. Ejecuta el script de emparejamiento.'))
    }
    elegido <- input$anuncio_emparejar_t4
    if (length(elegido)!=1L || is.na(elegido) || !nzchar(elegido)) {
      return(tags$p('No hay anuncios con propuestas para este umbral.'))
    }
    if (!nrow(equivalencias_filtradas_t4())) {
      return(tags$p('Este anuncio no tiene equivalencias propuestas con la similitud elegida.'))
    }
    NULL
  })

  output$tabla_equivalencias_t4 <- DT::renderDT({
    z <- equivalencias_filtradas_t4()
    if (!nrow(z)) return(NULL)
    elegido <- input$anuncio_emparejar_t4
    de_a <- paste(z$comercio_a,z$sku_a,sep='|') == elegido
    z$comercio_equivalente <- ifelse(de_a,z$comercio_b,z$comercio_a)
    z$anuncio_equivalente <- ifelse(de_a,z$nombre_b,z$nombre_a)
    sku_equivalente <- ifelse(de_a,z$sku_b,z$sku_a)
    corpus <- modelo_t4()$corpus
    pos <- match(paste(z$comercio_equivalente,sku_equivalente,sep='|'),
                 paste(corpus$comercio,corpus$sku,sep='|'))
    z$precio_cop <- corpus$ultimo_precio[pos]
    z$precio_unitario <- corpus$precio_unitario[pos]
    z$unidad_precio <- corpus$unidad_normalizada[pos]
    salida <- z[,c('comercio_equivalente','anuncio_equivalente','puntaje',
                   'precio_cop','precio_unitario','unidad_precio','estado_revision'),drop=FALSE]
    DT::datatable(salida,rownames=FALSE,options=list(pageLength=10,scrollX=TRUE))
  })

  output$resumen_grupos_ui_t4 <- DT::renderDT({
    d <- resumen_t4(); shiny::validate(shiny::need(nrow(d)>0,'Faltan los grupos precalculados.'))
    d <- d[,intersect(c('grupo','nombre','anuncios','precio_mediano_cop'),names(d)),drop=FALSE]
    DT::datatable(d,rownames=FALSE,options=list(dom='t',scrollX=TRUE))
  })
  output$anuncios_grupos_ui_t4 <- DT::renderDT({
    d <- grupos_t4(); shiny::validate(shiny::need(nrow(d)>0,'Sin asignaciones de grupos.'))
    if (nzchar(input$grupo_elegido_t4 %||% '')) d <- d[as.character(d$grupo)==input$grupo_elegido_t4,,drop=FALSE]
    DT::datatable(d,rownames=FALSE,options=list(pageLength=10,scrollX=TRUE))
  })
  output$cruce_grupos_ui_t4 <- DT::renderDT({
    d <- cruce_t4(); shiny::validate(shiny::need(nrow(d)>0,'Sin comparación de subcategorías.'))
    if (nzchar(input$grupo_elegido_t4 %||% '')) d <- d[as.character(d$grupo)==input$grupo_elegido_t4,,drop=FALSE]
    DT::datatable(d,rownames=FALSE,options=list(pageLength=10,scrollX=TRUE))
  })
  output$grafico_grupos_t4 <- highcharter::renderHighchart({
    d <- grupos_t4()
    shiny::validate(shiny::need(nrow(d) > 0, 'Sin datos de grupos.'))
    shiny::validate(shiny::need(all(c('grupo', 'comercio') %in% names(d)),
                                'Faltan los campos de grupo o comercio.'))

    grupos <- suppressWarnings(as.integer(as.character(d$grupo)))
    comercios <- trimws(as.character(d$comercio))
    validos <- !is.na(grupos) & !is.na(comercios) & nzchar(comercios)
    shiny::validate(shiny::need(any(validos), 'No se encontraron anuncios agrupados.'))
    grupos <- grupos[validos]
    comercios <- comercios[validos]
    niveles_g <- sort(unique(grupos))
    niveles_c <- sort(unique(comercios))
    conteos <- table(factor(grupos, levels = niveles_g),
                     factor(comercios, levels = niveles_c))

    graf <- highcharter::highchart() |>
      highcharter::hc_chart(type = 'column') |>
      highcharter::hc_title(text = 'Anuncios por grupo y comercio') |>
      highcharter::hc_xAxis(categories = paste('Grupo', niveles_g),
                           title = list(text = 'Grupo')) |>
      highcharter::hc_yAxis(min = 0, title = list(text = 'Número de anuncios'),
                           allowDecimals = FALSE) |>
      highcharter::hc_plotOptions(column = list(stacking = 'normal'),
                                 series = list(animation = FALSE)) |>
      highcharter::hc_tooltip(shared = TRUE)

    for (com in niveles_c) {
      valores <- unname(as.numeric(conteos[, com]))
      graf <- highcharter::hc_add_series(graf, name = com,
                                         data = valores, type = 'column')
    }
    graf
  })

  shiny::observeEvent(version_datos(), {
    if (version_datos()<1L) return()
    tryCatch({
      source('13_reconstruir_t4.R',local=TRUE)
      modelo_t4(readRDS(ruta_indice_t4))
      pares_t4(unir_revision_t4(leer_archivo_t4('emparejamientos_propuestos_t4.csv'),
                                leer_archivo_t4('pares_revisados_t4.csv')))
      resumen_t4(leer_archivo_t4('resumen_grupos_t4.csv'))
      grupos_t4(leer_archivo_t4('grupos_anuncios_t4.csv'))
      cruce_t4(leer_archivo_t4('grupos_vs_subcategorias_t4.csv'))
      shiny::showNotification('Modelos de texto actualizados con los datos nuevos.',type='message')
    },error=function(e) {
      shiny::showNotification(paste('No se pudo actualizar el índice de texto:',conditionMessage(e)),type='warning',duration=NULL)
    })
  },ignoreInit=TRUE)
}
