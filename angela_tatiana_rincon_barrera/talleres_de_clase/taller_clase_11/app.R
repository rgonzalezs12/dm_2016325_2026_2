# Clase 11: Shiny R para aplicaciones web interactivas
# Explorador Saber 11: ¿colegio o estrato?
# Requiere saber11.csv en la misma carpeta (se genera con generar_datos.R)

paquetes <- c("shiny", "bslib", "DT", "ggplot2")
faltantes <- paquetes[!vapply(paquetes, requireNamespace, logical(1), quietly = TRUE)]
if (length(faltantes) > 0) install.packages(faltantes)

library(shiny)
library(bslib)
library(DT)
library(ggplot2)

if (!file.exists("saber11.csv")) source("generar_datos.R")

saber <- read.csv("saber11.csv", encoding = "UTF-8")
saber$naturaleza <- factor(saber$naturaleza, levels = c("Oficial", "Privado"))
saber$zona <- factor(saber$zona, levels = c("Rural", "Urbana"))

departamentos <- sort(unique(saber$departamento))
predictores <- c("Estrato" = "estrato", "Naturaleza" = "naturaleza",
                 "Horas de estudio" = "horas_estudio", "Zona" = "zona",
                 "Departamento" = "departamento")

historial_vacio <- data.frame(
  escenario = integer(), predictores = character(), filtro = character(),
  coef_privado = numeric(), r2 = numeric(), n = integer()
)

# Interfaz ----------------------------------------------------------------

ui <- page_sidebar(
  title = "Saber 11: ¿colegio o estrato?",
  theme = bs_theme(version = 5, bootswatch = "flatly"),

  sidebar = sidebar(
    width = 280,
    selectInput("departamento", "Departamento",
                choices = c("Todos", departamentos)),
    checkboxGroupInput("naturaleza", "Naturaleza del colegio",
                       choices = c("Oficial", "Privado"),
                       selected = c("Oficial", "Privado")),
    sliderInput("estrato", "Estrato", min = 1, max = 6,
                value = c(1, 6), step = 1),
    radioButtons("zona", "Zona",
                 choices = c("Todas", "Urbana", "Rural"), selected = "Todas")
  ),

  navset_card_tab(
    nav_panel(
      "Explorar",
      layout_columns(
        col_widths = c(4, 8),
        card(card_header("Resumen del puntaje"), tableOutput("resumen")),
        card(card_header("Puntaje por naturaleza del colegio"),
             plotOutput("boxplot", height = "300px"))
      ),
      card(card_header("Datos filtrados"), DTOutput("tabla"))
    ),

    nav_panel(
      "Modelo",
      layout_columns(
        col_widths = c(4, 8),
        card(
          card_header("Regresión lineal del puntaje"),
          checkboxGroupInput("predictores", "Predictores",
                             choices = predictores,
                             selected = c("estrato", "naturaleza")),
          actionButton("ajustar", "Ajustar", class = "btn-primary"),
          actionButton("guardar", "Guardar en historial",
                       class = "btn-outline-secondary mt-2")
        ),
        card(
          card_header("Resultado"),
          textOutput("formula"),
          tableOutput("coeficientes"),
          textOutput("ajuste"),
          textOutput("aviso")
        )
      ),
      card(
        card_header("Historial de escenarios"),
        DTOutput("historial"),
        downloadButton("descargar", "Descargar CSV", class = "mt-2")
      )
    )
  )
)

# Servidor ----------------------------------------------------------------

server <- function(input, output, session) {

  # Un solo filtro que alimenta todas las salidas
  datos_filtrados <- reactive({
    validate(need(length(input$naturaleza) > 0,
                  "Seleccione al menos un tipo de colegio (oficial o privado)."))
    d <- saber
    if (input$departamento != "Todos") d <- d[d$departamento == input$departamento, ]
    d <- d[d$naturaleza %in% input$naturaleza, ]
    d <- d[d$estrato >= input$estrato[1] & d$estrato <= input$estrato[2], ]
    if (input$zona != "Todas") d <- d[d$zona == input$zona, ]
    validate(need(nrow(d) > 0,
                  "Ningún estudiante cumple los filtros. Por ejemplo, no hay colegios rurales de estrato 5 o 6."))
    d
  })

  descripcion_filtro <- reactive({
    paste0(input$departamento,
           " | ", paste(input$naturaleza, collapse = "+"),
           " | estrato ", input$estrato[1], "-", input$estrato[2],
           " | zona ", input$zona)
  })

  # Explorar ---------------------------------------------------------------

  output$resumen <- renderTable({
    d <- datos_filtrados()
    data.frame(
      Medida = c("n", "Media", "Mediana", "Mínimo", "Máximo"),
      Valor = c(format(nrow(d), big.mark = "."),
                format(round(c(mean(d$puntaje), median(d$puntaje)), 1), nsmall = 1, decimal.mark = ","),
                min(d$puntaje), max(d$puntaje))
    )
  })

  output$boxplot <- renderPlot({
    d <- datos_filtrados()
    ggplot(d, aes(x = naturaleza, y = puntaje, fill = naturaleza)) +
      geom_boxplot(alpha = 0.7, show.legend = FALSE) +
      stat_summary(fun = mean, geom = "point", shape = 18, size = 3, show.legend = FALSE) +
      scale_fill_manual(values = c(Oficial = "#2c7fb8", Privado = "#f03b20")) +
      labs(x = NULL, y = "Puntaje global", caption = "El rombo indica la media") +
      theme_minimal(base_size = 13)
  }, res = 96)

  output$tabla <- renderDT({
    datatable(datos_filtrados(), rownames = FALSE,
              options = list(pageLength = 10, scrollX = TRUE,
                             language = list(url = "https://cdn.datatables.net/plug-ins/1.13.6/i18n/es-ES.json")))
  })

  # Modelo: solo se ajusta al presionar "Ajustar"
  modelo <- eventReactive(input$ajustar, {
    d <- datos_filtrados()
    pred <- input$predictores
    validate(need(length(pred) > 0, "Seleccione al menos un predictor."))

    # Un predictor categórico con un solo nivel hace fallar lm()
    categoricos <- intersect(pred, c("naturaleza", "zona", "departamento"))
    un_nivel <- categoricos[vapply(categoricos,
                                   function(v) length(unique(d[[v]])) < 2,
                                   logical(1))]
    if (length(un_nivel) > 0) {
      showNotification(
        paste0("Se quitó del modelo: ", paste(un_nivel, collapse = ", "),
               " (solo tiene un valor con los filtros actuales)."),
        type = "warning", duration = 8)
      pred <- setdiff(pred, un_nivel)
    }
    validate(need(length(pred) > 0,
                  "Ningún predictor varía con los filtros actuales; cambie los filtros o los predictores."))

    formula <- reformulate(pred, response = "puntaje")
    m <- lm(formula, data = d)
    descartadas <- nrow(d) - nobs(m)
    if (descartadas > 0) {
      showNotification(
        paste(descartadas, "filas sin datos fueron descartadas por lm()."),
        type = "message", duration = 8)
    }
    coefs <- coef(m)
    list(modelo = m, formula = formula, predictores = pred,
         filtro = descripcion_filtro(), descartadas = descartadas,
         coef_privado = if ("naturalezaPrivado" %in% names(coefs))
           unname(coefs["naturalezaPrivado"]) else NA_real_,
         r2 = summary(m)$r.squared, n = nobs(m))
  })

  output$formula <- renderText({
    res <- modelo()
    paste("Modelo:", deparse(res$formula), "| Filtro:", res$filtro)
  })

  output$coeficientes <- renderTable({
    s <- summary(modelo()$modelo)$coefficients
    data.frame(Término = rownames(s), Coeficiente = s[, 1],
               `Error estándar` = s[, 2], `Valor p` = s[, 4],
               check.names = FALSE)
  }, digits = 3)

  output$ajuste <- renderText({
    res <- modelo()
    sprintf("R² = %.3f   |   n usado = %d", res$r2, res$n)
  })

  output$aviso <- renderText({
    res <- modelo()
    if (res$descartadas > 0)
      paste0("Aviso: lm() descartó ", res$descartadas,
             " filas con datos faltantes en los predictores.")
    else ""
  })

  # Historial --------------------------------------------------------------

  valores <- reactiveValues(historial = historial_vacio)

  observeEvent(input$guardar, {
    res <- tryCatch(modelo(), error = function(e) NULL)
    if (is.null(res)) {
      showNotification("Primero ajuste un modelo válido con el botón Ajustar.",
                       type = "error")
      return()
    }
    fila <- data.frame(
      escenario = nrow(valores$historial) + 1L,
      predictores = paste(res$predictores, collapse = " + "),
      filtro = res$filtro,
      coef_privado = round(res$coef_privado, 2),
      r2 = round(res$r2, 3),
      n = as.integer(res$n)
    )
    valores$historial <- rbind(valores$historial, fila)
    showNotification("Escenario guardado en el historial.", type = "message")
  })

  output$historial <- renderDT({
    datatable(valores$historial, rownames = FALSE,
              colnames = c("Escenario", "Predictores", "Filtro",
                           "Coef. privado", "R²", "n"),
              options = list(dom = "t", pageLength = 50))
  })

  output$descargar <- downloadHandler(
    filename = function() paste0("historial_escenarios_", Sys.Date(), ".csv"),
    content = function(file) {
      write.csv(valores$historial, file, row.names = FALSE, fileEncoding = "UTF-8")
    }
  )
}

shinyApp(ui, server)
