# =======================================================================
# ui.R - Interfaz de Usuario Shiny · Comparador de Precios (Mascotas)
# =======================================================================
library(shiny)
library(DT)
library(bslib)
library(highcharter)
library(plotly)

tema_app <- bs_theme(
  version = 5,
  bootswatch = "zephyr",
  primary = "#1E3A5F",
  secondary = "#4A6FA5",
  success = "#198754",
  info = "#0DCAF0",
  warning = "#F59E0B",
  base_font = font_google("Inter"),
  heading_font = font_google("Plus Jakarta Sans"),
  "border-radius" = "0.6rem"
)

ui <- page_sidebar(
  title = div(
    style = "display: flex; align-items: center; gap: 10px; font-weight: 700;",
    icon("paw", class = "fa-lg"),
    span("Comparador de Precios · Mascotas (Éxito, Jumbo y Olímpica)")
  ),
  theme = tema_app,
  fillable = FALSE,

  tags$head(
    tags$style(HTML("
      .bslib-sidebar-layout > .sidebar {
        background-color: #F8FAFC;
        border-right: 1px solid #E2E8F0;
      }
      .nav-pills .nav-link {
        font-weight: 500;
        color: #334155;
        border-radius: 0.5rem;
        margin-right: 4px;
        margin-bottom: 4px;
      }
      .nav-pills .nav-link.active {
        background-color: #1E3A5F !important;
        color: #FFFFFF !important;
        box-shadow: 0 2px 6px rgba(30, 58, 95, 0.25);
      }
      .card {
        border: 1px solid #E2E8F0;
        box-shadow: 0 2px 8px rgba(15, 23, 42, 0.04);
      }
      .dot-comercio {
        display: inline-block;
        width: 11px;
        height: 11px;
        border-radius: 50%;
        margin-right: 5px;
      }
      .chip-ejemplo {
        font-size: 0.82rem;
        margin-right: 8px;
      }
    "))
  ),

  # --- BARRA LATERAL DE FILTROS ---
  sidebar = sidebar(
    width = 325,
    title = div(icon("sliders-h"), " Filtros"),

    textInput(
      "filtro_texto",
      "Buscar en el catálogo:",
      placeholder = "Ej: Dog Chow, Salmón, 1500..."
    ),

    checkboxGroupInput(
      "filtro_comercio",
      "Supermercados:",
      choiceNames = list(
        HTML('<span class="dot-comercio" style="background:#F5B700;"></span>Éxito'),
        HTML('<span class="dot-comercio" style="background:#2A9D8F;"></span>Jumbo'),
        HTML('<span class="dot-comercio" style="background:#D62828;"></span>Olímpica')
      ),
      choiceValues = list("Exito", "Jumbo", "Olimpica"),
      selected = c("Exito", "Jumbo", "Olimpica")
    ),

    selectizeInput(
      "filtro_tema",
      "Categoría / Tema:",
      choices = NULL,
      multiple = TRUE,
      options = list(placeholder = "Todas las categorías")
    ),

    selectizeInput(
      "filtro_marca",
      "Marca:",
      choices = NULL,
      multiple = TRUE,
      options = list(placeholder = "Todas las marcas")
    ),

    checkboxGroupInput(
      "filtro_mascota",
      "Mascota:",
      choices = NULL
    ),

    sliderInput(
      "filtro_precio",
      "Rango de precio ($ COP):",
      min = 0, max = 500000, value = c(0, 500000), step = 1000, pre = "$"
    ),

    div(
      class = "p-2 rounded bg-white border mb-2",
      checkboxInput(
        "filtro_solo_comparables",
        "Solo productos comparables",
        value = FALSE
      ),
      checkboxInput(
        "filtro_solo_promociones",
        "Solo ofertas y bajas de precio",
        value = FALSE
      ),
      tags$small(
        class = "text-muted d-block",
        style = "font-size: 0.75rem; line-height: 1.2;",
        "Incluye productos que bajaron de precio recientemente o con promociones (2x1, 3x2, lleve/pague)."
      )
    ),

    dateRangeInput(
      inputId = "rango_fechas",
      label = "Rango de fechas:",
      start = "2026-11-10",
      end = "2027-11-10",
      separator = " a ",
      language = "es",
      format = "yyyy-mm-dd"
    ),

    selectInput(
      inputId = "filtro_ejecucion",
      label = "Corte de precios:",
      choices = c("Último precio disponible" = "Todos"),
      selected = "Todos"
    ),

    hr(),
    div(
      class = "p-2 rounded bg-white border",
      h6(icon("rotate"), " Actualización de Precios", class = "fw-bold mb-1"),
      p(
        "Consulta los precios más recientes y actualiza el buscador automáticamente si aparecen productos nuevos.",
        class = "text-muted small mb-2"
      ),
      input_task_button("btn_actualizar", "Actualizar precios ahora", icon = icon("sync"), class = "btn-primary w-100"),
      input_switch("modo_offline", "Modo sin conexión (datos locales)", value = TRUE)
    )
  ),

  # --- CONTENIDO PRINCIPAL CON PESTAÑAS ---
  navset_card_pill(
    id = "navegacion_principal",

    # 1. Indicadores
    nav_panel(
      title = "Indicadores",
      icon = icon("gauge-high"),
      div(
        class = "p-2",
        h4("Resumen del Mercado de Mascotas", class = "fw-bold text-primary"),
        p("Panorama actualizado de precios, ahorros y disponibilidad en Éxito, Jumbo y Olímpica.", class = "text-muted"),
        uiOutput("tarjetas_indicadores")
      )
    ),

    # 2. Buscador Inteligente
    nav_panel(
      title = "Buscador Inteligente",
      icon = icon("magnifying-glass"),
      div(
        class = "p-2",
        h4("Buscador de Productos y Precios por Unidad", class = "fw-bold text-primary"),
        p(
          "Escribe lo que buscas con tus propias palabras —incluso con abreviaturas o errores de escritura— y compara el precio por gramo, mililitro o unidad entre supermercados.",
          class = "text-muted mb-2"
        ),
        div(
          class = "p-3 bg-light rounded border mb-3",
          fluidRow(
            column(
              6,
              textInput(
                "consulta_nl",
                "¿Qué producto buscas?",
                value = "comida humeda gato 85 g",
                placeholder = "Ej: champu antipulgas perro, alimento cachoro razas pequenas...",
                width = "100%"
              ),
              div(
                class = "mt-1",
                tags$span(class = "text-muted small me-2", "Búsquedas sugeridas:"),
                actionLink("ej_q1", "comida humeda gato 85 g", class = "chip-ejemplo"),
                actionLink("ej_q2", "alimento cachoro razas pequenas", class = "chip-ejemplo"),
                actionLink("ej_q3", "champu antipulgas perro", class = "chip-ejemplo"),
                actionLink("ej_q4", "dog chow adulto cordero 2 kg", class = "chip-ejemplo")
              )
            ),
            column(
              4,
              selectInput(
                "estrategia_busqueda",
                "Modo de búsqueda:",
                choices = c(
                  "Inteligente (texto + marca y tamaño · Recomendado)" = "hibrido_bm25_atributos",
                  "Por relevancia de palabras (BM25)" = "bm25",
                  "Por similitud de texto (TF-IDF)" = "tfidf_coseno",
                  "Comparar dos modos lado a lado" = "lado_a_lado"
                ),
                selected = "hibrido_bm25_atributos",
                width = "100%"
              )
            ),
            column(
              2,
              radioButtons(
                "top_k_busqueda",
                "Resultados:",
                choices = c("5" = 5, "10" = 10, "20" = 20),
                selected = 10,
                inline = TRUE
              )
            )
          ),
          conditionalPanel(
            condition = "input.estrategia_busqueda == 'lado_a_lado'",
            hr(class = "my-2"),
            fluidRow(
              column(
                6,
                selectInput(
                  "estrategia_izq",
                  "Modo A (Izquierda):",
                  choices = c(
                    "Por relevancia de palabras (BM25)" = "bm25",
                    "Por similitud de texto (TF-IDF)" = "tfidf_coseno",
                    "Inteligente (texto + marca y tamaño)" = "hibrido_bm25_atributos"
                  ),
                  selected = "tfidf_coseno",
                  width = "100%"
                )
              ),
              column(
                6,
                selectInput(
                  "estrategia_der",
                  "Modo B (Derecha):",
                  choices = c(
                    "Inteligente (texto + marca y tamaño)" = "hibrido_bm25_atributos",
                    "Por relevancia de palabras (BM25)" = "bm25",
                    "Por similitud de texto (TF-IDF)" = "tfidf_coseno"
                  ),
                  selected = "hibrido_bm25_atributos",
                  width = "100%"
                )
              )
            )
          )
        ),
        uiOutput("banner_correccion_busqueda"),
        uiOutput("contenedor_resultados_busqueda")
      )
    ),

    # 3. Productos Equivalentes (Emparejamiento entre comercios)
    nav_panel(
      title = "Productos Equivalentes",
      icon = icon("code-compare"),
      div(
        class = "p-2",
        h4("Comparador de Productos Equivalentes entre Supermercados", class = "fw-bold text-primary"),
        p(
          "Selecciona un producto (o haz clic en un resultado del buscador) para ver su equivalente exacto en los otros supermercados, su precio por unidad y su estado de verificación.",
          class = "text-muted"
        ),
        div(
          class = "p-3 bg-light rounded border mb-3",
          fluidRow(
            column(
              8,
              selectizeInput(
                "anuncio_emparejamiento_sel",
                "Selecciona un producto para comparar entre tiendas:",
                choices = NULL,
                width = "100%",
                options = list(placeholder = "Escribe una marca o producto de la lista...")
              )
            ),
            column(
              4,
              selectInput(
                "filtro_estado_emp",
                "Filtrar por estado:",
                choices = c(
                  "Todos los estados" = "Todos",
                  "Confirmados (validada)" = "validada",
                  "Por confirmar (propuesta)" = "propuesta",
                  "Descartados (rechazada)" = "rechazada"
                ),
                selected = "Todos",
                width = "100%"
              )
            )
          )
        ),
        uiOutput("tarjeta_anuncio_base_emp"),
        DTOutput("tabla_equivalentes_emp"),
        hr(),
        div(
          class = "card border-success mt-3",
          div(
            class = "card-header bg-success text-white fw-bold d-flex justify-content-between align-items-center",
            span(icon("cart-plus", class = "me-2"), "Productos Verificados en los 3 Supermercados (17 referencias listas para la Canasta)"),
            actionButton("btn_cargar_17_val3c_canasta", "Enviar los 17 a la Canasta", icon = icon("bolt"), class = "btn-light btn-sm fw-bold")
          ),
          div(
            class = "card-body",
            fluidRow(
              column(
                9,
                selectizeInput(
                  "val3c_agregar_sel",
                  "Elige los productos verificados que quieres agregar a tu Canasta:",
                  choices = NULL,
                  multiple = TRUE,
                  width = "100%",
                  options = list(placeholder = "Selecciona uno o varios productos...")
                )
              ),
              column(
                3,
                class = "d-flex align-items-end",
                actionButton("btn_agregar_val3c_canasta", "Agregar a Canasta", icon = icon("plus"), class = "btn-success w-100 mb-3")
              )
            ),
            DTOutput("tabla_resumen_val3c")
          )
        )
      )
    ),

    # 4. Exploración por Temas
    nav_panel(
      title = "Exploración por Temas",
      icon = icon("layer-group"),
      div(
        class = "p-2",
        h4("Categorías de Productos y Precios Típicos", class = "fw-bold text-primary"),
        p(
          "Explora cómo se agrupan los 2.342 productos de mascotas, qué supermercado tiene mayor variedad en cada categoría y cuál es su precio habitual.",
          class = "text-muted"
        ),
        fluidRow(
          column(
            5,
            radioButtons(
              "modo_grafico_temas",
              "Mostrar variedad por supermercado como:",
              choices = c("Cantidad de productos" = "conteo", "Participación en la categoría (%)" = "proporcion"),
              selected = "conteo",
              inline = TRUE
            )
          )
        ),
        layout_columns(
          col_widths = c(7, 5),
          div(
            class = "card p-2",
            plotlyOutput("plotly_temas_comercio", height = "460px")
          ),
          div(
            class = "card p-2",
            plotlyOutput("plotly_temas_precios", height = "460px")
          )
        ),
        br(),
        h5("Resumen de Categorías y Ejemplos de Productos", class = "fw-bold"),
        DTOutput("tabla_resumen_temas")
      )
    ),

    # 5. Canasta
    nav_panel(
      title = "Canasta",
      icon = icon("cart-shopping"),
      div(
        class = "p-2",
        h4("Simulador de Canasta de Mercado", class = "fw-bold text-primary"),
        p(
          "Todos los productos de esta lista están disponibles en Éxito, Jumbo y Olímpica. Elige tus productos, ajusta las cantidades y descubre si conviene comprar todo en una sola tienda o comprar cada producto por separado donde esté más barato.",
          class = "text-muted"
        ),
        div(
          class = "mb-2 d-flex gap-2 flex-wrap",
          actionButton("btn_preset_17_t4", "Cargar los 17 productos comparables", icon = icon("check-double"), class = "btn-outline-success btn-sm"),
          actionButton("btn_preset_t2", "Cargar canasta básica (5 productos)", icon = icon("box"), class = "btn-outline-primary btn-sm"),
          actionButton("btn_limpiar_canasta", "Limpiar canasta", icon = icon("trash"), class = "btn-outline-secondary btn-sm")
        ),
        fluidRow(
          column(
            6,
            div(
              class = "p-3 bg-light rounded border",
              selectizeInput(
                "canasta_productos",
                "1. Elige los productos de tu lista:",
                choices = NULL,
                multiple = TRUE,
                width = "100%",
                options = list(placeholder = "Selecciona uno o varios productos...")
              )
            )
          ),
          column(
            6,
            div(
              class = "p-3 bg-light rounded border",
              style = "max-height: 320px; overflow-y: auto;",
              uiOutput("ui_cantidades_canasta")
            )
          )
        ),
        hr(),
        uiOutput("resumen_canasta_optima"),
        br(),
        h5("Comparación comprando toda la canasta en un solo supermercado:", class = "fw-bold"),
        DTOutput("tabla_canasta_comercios"),
        br(),
        div(
          class = "alert alert-warning d-flex align-items-center",
          role = "alert",
          icon("exclamation-triangle", class = "me-2 fa-lg"),
          div(
            strong("Aviso: "),
            "Los valores corresponden a los precios de etiqueta de la última consulta y no incluyen costos de envío, montos mínimos de compra ni descuentos con medios de pago."
          )
        )
      )
    ),

    # 6. Evolución de Precios
    nav_panel(
      title = "Evolución de Precios",
      icon = icon("chart-line"),
      div(
        class = "p-2",
        h4("Evolución Histórica de Precios por Producto", class = "fw-bold text-primary"),
        p("Compara cómo ha cambiado el precio de un mismo producto a lo largo de las fechas monitoreadas en cada supermercado.", class = "text-muted"),
        fluidRow(
          column(6, selectInput("producto_elegido", "Selecciona un producto comparable:", choices = NULL, width = "100%"))
        ),
        highchartOutput("grafico_evolucion", height = "480px")
      )
    ),

    # 7. Precio Unitario
    nav_panel(
      title = "Precio Unitario",
      icon = icon("scale-balanced"),
      div(
        class = "p-2",
        h4("Comparación de Precio por Unidad de Contenido", class = "fw-bold text-primary"),
        p("Compara cuánto pagas por cada gramo, mililitro o unidad del mismo producto en cada supermercado.", class = "text-muted"),
        fluidRow(
          column(6, selectInput("prod_unitario_elegido", "Selecciona un producto comparable:", choices = NULL, width = "100%"))
        ),
        highchartOutput("grafico_unitario", height = "400px")
      )
    ),

    # 8. Distribución
    nav_panel(
      title = "Distribución",
      icon = icon("chart-bar"),
      div(
        class = "p-2",
        h4("Distribución de Precios por Supermercado", class = "fw-bold text-primary"),
        p("Comparación del rango y la mediana de precios de los productos mostrados según los filtros seleccionados.", class = "text-muted"),
        highchartOutput("grafico_distribucion", height = "480px")
      )
    ),

    # 9. Participación de Marcas
    nav_panel(
      title = "Participación de Marcas",
      icon = icon("chart-pie"),
      div(
        class = "p-2",
        h4("Marcas con Mayor Oferta (Top 15)", class = "fw-bold text-primary"),
        p("Participación de las principales marcas disponibles según los filtros seleccionados.", class = "text-muted"),
        highchartOutput("grafico_marcas", height = "480px")
      )
    ),

    # 10. Últimos Precios
    nav_panel(
      title = "Últimos Precios",
      icon = icon("table"),
      div(
        class = "p-2",
        fluidRow(
          column(8, h4("Catálogo de Precios Recientes y Disponibilidad", class = "fw-bold text-primary")),
          column(4, class = "text-end align-self-center", downloadButton("btn_descargar_csv", "Descargar CSV", class = "btn-success"))
        ),
        br(),
        DTOutput("tabla_precios")
      )
    ),

    # 11. Variaciones de Mercado
    nav_panel(
      title = "Variaciones de Mercado",
      icon = icon("arrow-trend-up"),
      div(
        class = "p-2",
        h4("Cambios de Precio, Productos Nuevos y Disponibilidad", class = "fw-bold text-primary"),
        p("Compara dos cortes de precios para ver qué productos subieron, bajaron, ingresaron como nuevos o dejaron de aparecer.", class = "text-muted"),
        div(
          class = "p-3 bg-light rounded border mb-3",
          fluidRow(
            column(4, selectInput("ejecucion_anterior", "Corte anterior (base):", choices = NULL, width = "100%")),
            column(4, selectInput("ejecucion_actual", "Corte reciente:", choices = NULL, width = "100%")),
            column(4, sliderInput("umbral_cambio_pct", "Cambio mínimo a mostrar (%):", min = 0, max = 50, value = 0, step = 1, post = "%", width = "100%"))
          )
        ),
        uiOutput("resumen_estados_ejecuciones"),
        DTOutput("tabla_cambios")
      )
    )
  )
)
