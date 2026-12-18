# Ejecutar desde esta carpeta: shiny::runApp()
library(shiny)
library(bslib)
library(DT)
library(ggplot2)
if (!file.exists("saber11.csv")) source("generar_datos.R", encoding="UTF-8")
datos <- read.csv("saber11.csv",fileEncoding="UTF-8")
ui <- page_sidebar(
  title="Saber 11: ¿colegio o estrato?", theme=bs_theme(bootswatch="flatly"),
  sidebar=sidebar(
    selectInput("departamento","Departamento",c("Todos",sort(unique(datos$departamento)))),
    checkboxGroupInput("naturaleza","Naturaleza",c("Oficial","Privado"),selected=c("Oficial","Privado")),
    sliderInput("estrato","Estrato",1,6,c(1,6)),
    radioButtons("zona","Zona",c("Todas","Urbana","Rural")),
    helpText("Datos simulados. Las asociaciones no demuestran causalidad.")),
  navset_card_tab(
    nav_panel("Explorar",verbatimTextOutput("resumen"),plotOutput("grafico"),DTOutput("tabla")),
    nav_panel("Modelo",
      checkboxGroupInput("predictores","Predictores",c("estrato","naturaleza","horas_estudio","zona"),
                         selected=c("estrato","naturaleza")),
      actionButton("ajustar","Ajustar"),actionButton("guardar","Guardar escenario"),
      verbatimTextOutput("modelo_info"),DTOutput("coeficientes"),
      DTOutput("historial"),downloadButton("descargar","Descargar historial"))))
server <- function(input,output,session) {
  datos_filtrados <- reactive({
    validate(need(length(input$naturaleza)>0,"Selecciona al menos una naturaleza."))
    d <- datos[datos$naturaleza %in% input$naturaleza & datos$estrato>=input$estrato[1] &
                 datos$estrato<=input$estrato[2],]
    if(input$departamento!="Todos") d <- d[d$departamento==input$departamento,]
    if(input$zona!="Todas") d <- d[d$zona==input$zona,]
    validate(need(nrow(d)>0,"No hay estudiantes con esta combinación de filtros."))
    d
  })
  output$resumen <- renderPrint({
    d <- datos_filtrados()
    cat(sprintf("n = %d | media = %.2f | mediana = %.2f\n",nrow(d),mean(d$puntaje),median(d$puntaje)))
    print(aggregate(puntaje~naturaleza,d,function(z)c(n=length(z),media=mean(z),mediana=median(z))))
  })
  output$grafico <- renderPlot({ggplot(datos_filtrados(),aes(naturaleza,puntaje,fill=naturaleza))+
      geom_boxplot()+theme_minimal()+labs(x="Naturaleza",y="Puntaje")})
  output$tabla <- renderDT(datos_filtrados(),options=list(pageLength=8))
  modelo <- eventReactive(input$ajustar,{
    d <- datos_filtrados(); preds <- input$predictores
    validate(need(length(preds)>0,"Selecciona al menos un predictor."))
    usados <- d[complete.cases(d[c("puntaje",preds)]),]
    validate(need(nrow(usados)>length(preds)+1,"No hay suficientes observaciones completas."))
    sin_variacion <- preds[vapply(usados[preds],function(x)length(unique(x))<2,logical(1))]
    validate(need(length(sin_variacion)==0,paste("Retira los predictores sin variación:",paste(sin_variacion,collapse=", "))))
    m <- lm(reformulate(preds,"puntaje"),data=usados)
    descartados <- nrow(d)-nobs(m)
    showNotification(sprintf("Se descartaron %d filas con valores faltantes.",descartados),type="message")
    filtro <- paste(input$departamento,paste(input$naturaleza,collapse="/"),
                    paste(input$estrato,collapse="-"),input$zona,sep="; ")
    list(m=m,predictores=preds,filtro=filtro,descartados=descartados)
  })
  output$modelo_info <- renderPrint({z <- modelo(); cat("Filtro al ajustar:",z$filtro,
      "\nPredictores:",paste(z$predictores,collapse=", "),"\nn =",nobs(z$m),
      "| R² =",round(summary(z$m)$r.squared,4),"| Filas descartadas =",z$descartados,
      "\nEl modelo se actualiza únicamente al pulsar Ajustar.")})
  output$coeficientes <- renderDT({z <- coef(summary(modelo()$m));
    data.frame(termino=rownames(z),z,check.names=FALSE)},rownames=FALSE)
  historial <- reactiveValues(datos=data.frame())
  observeEvent(input$guardar,{
    z <- modelo(); b <- coef(z$m)["naturalezaPrivado"]
    fila <- data.frame(predictores=paste(z$predictores,collapse=" + "),filtro=z$filtro,
                       privado=unname(b),R2=summary(z$m)$r.squared,n=nobs(z$m))
    historial$datos <- rbind(historial$datos,fila)
    showNotification("Escenario guardado.")
  })
  output$historial <- renderDT(historial$datos,rownames=FALSE)
  output$descargar <- downloadHandler(filename=function()"escenarios.csv",
    content=function(file)write.csv(historial$datos,file,row.names=FALSE))
}
shinyApp(ui,server)
