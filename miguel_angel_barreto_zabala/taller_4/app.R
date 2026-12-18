# app.R -- Aplicacion Shiny del Comparador de Precios (Talleres 2 y 4, Mineria de Datos)
# Conserva 100% de las funcionalidades del Taller 2 (actualizacion sin bloqueo, cache,
# consultas parametrizadas, 4 graficos, tabla, cambios de precio y canasta) y amplia la
# aplicacion con los tres modulos de NLP del Taller 4:
#   1) Buscador en lenguaje natural (TF-IDF coseno, BM25, Hibrida + correccion ortografica)
#   2) Emparejamiento automatico entre comercios (integrado con la Canasta ampliada)
#   3) Agrupacion tematica por texto (LSA + clustering esferico)

suppressPackageStartupMessages({
  library(shiny)
  library(bslib)
  library(highcharter)
  library(DT)
  library(promises)
  library(future)
  library(dplyr)
  library(htmltools)
})

source("db.R")
source("validacion.R")
source("texto.R")

DB_PATH      <- "comparador_precios.sqlite"
NLP_RDS_PATH <- "objetos_nlp.rds"
RAW_DIR      <- "raw"

COLORES_COMERCIO <- c(
  "Farmatodo"         = "#1b9e77",
  "Colsubsidio"       = "#d95f02",
  "Farmacias Pasteur" = "#7570b3"
)

tryCatch(plan(multisession, workers = 1), error = function(e) plan(sequential))

# ------------------------------------------------------------------ utilidades UI
fmt_cop <- function(x, con_unidad = TRUE) {
  ifelse(
    is.na(x),
    "Sin dato",
    paste0(
      "$ ",
      format(round(x), big.mark = ".", decimal.mark = ",", trim = TRUE, scientific = FALSE),
      if (con_unidad) " COP" else ""
    )
  )
}

fmt_num <- function(x, dec = 1) {
  ifelse(
    is.na(x),
    "Sin dato",
    format(round(x, dec), big.mark = ".", decimal.mark = ",", nsmall = dec, trim = TRUE)
  )
}

limpiar_ansi <- function(x) {
  gsub("\033\\[[0-9;]*m", "", as.character(x))
}

fechas_raw_disponibles <- function(raw_dir = RAW_DIR) {
  if (!dir.exists(raw_dir)) return(character())
  comercios_dirs <- list.dirs(raw_dir, recursive = FALSE, full.names = TRUE)
  fechas <- unique(unlist(lapply(comercios_dirs, function(d) {
    sub_dirs <- list.dirs(d, recursive = FALSE, full.names = FALSE)
    sub_dirs[vapply(file.path(d, sub_dirs), function(p) {
      length(list.files(p, pattern = "\\.json\\.gz$")) > 0
    }, logical(1))]
  })))
  sort(fechas, decreasing = TRUE)
}

correr_recoleccion <- function(modo, fecha_dir = NULL, db = DB_PATH) {
  tryCatch({
    source("scraper.R")
    res <- if (identical(modo, "offline")) {
      recolectar_todo(db = db, offline = TRUE, fecha_dir = fecha_dir)
    } else {
      recolectar_todo(db = db, offline = FALSE)
    }
    if (any(res$estado %in% c("completa", "parcial"))) {
      tryCatch(asignar_comparables(db), error = function(e) NULL)
      tryCatch({
        source("reconstruir_nlp.R")
        reconstruir_pipeline_nlp(db_path = db, rds_path = NLP_RDS_PATH, verbose = FALSE)
      }, error = function(e) NULL)
    }
    list(ok = TRUE, modo = modo, fecha_dir = fecha_dir, resumen = res)
  }, error = function(e) {
    list(ok = FALSE, modo = modo, fecha_dir = fecha_dir, error = limpiar_ansi(conditionMessage(e)))
  })
}

# Cargar representaciones vectoriales dispersas precalculadas UNA sola vez al iniciar la app
OBJETOS_NLP_INIT <- if (file.exists(NLP_RDS_PATH)) readRDS(NLP_RDS_PATH) else NULL

# Lectura inicial para poblar controles del sidebar sin abrir una conexion permanente global
init_data <- local({
  con0 <- abrir_db(DB_PATH)
  on.exit(cerrar_db(con0), add = TRUE)
  list(
    opc         = opciones_filtros(con0),
    canasta_cat = catalogo_canasta_ampliada(con0),
    anuncios    = catalogo_anuncios_selector(con0),
    temas       = if ("temas_resumen" %in% DBI::dbListTables(con0)) {
      DBI::dbGetQuery(con0, "SELECT tema_id, tema_nombre FROM temas_resumen ORDER BY tema_id")
    } else {
      data.frame(tema_id = integer(), tema_nombre = character())
    }
  )
})
init_opc <- init_data$opc

choices_corridas <- if (nrow(init_opc$corridas) > 0) {
  setNames(init_opc$corridas$corrida, init_opc$corridas$etiqueta)
} else {
  character()
}
pmin_init <- if (length(init_opc$precio) >= 1 && !is.na(init_opc$precio["min"])) {
  floor(as.numeric(init_opc$precio["min"]) / 1000) * 1000
} else 0
pmax_init <- if (length(init_opc$precio) >= 2 && !is.na(init_opc$precio["max"])) {
  ceiling(as.numeric(init_opc$precio["max"]) / 1000) * 1000
} else 200000
choices_productos <- if (nrow(init_opc$productos) > 0) {
  setNames(init_opc$productos$id, init_opc$productos$nombre)
} else {
  character()
}
choices_canasta <- if (nrow(init_data$canasta_cat) > 0) {
  setNames(init_data$canasta_cat$clave, init_data$canasta_cat$nombre)
} else {
  character()
}
choices_temas_nlp <- if (nrow(init_data$temas) > 0) init_data$temas$tema_nombre else character()
choices_anuncios_emp <- if (nrow(init_data$anuncios) > 0) {
  etiq <- paste0(
    ifelse(init_data$anuncios$tiene_emp == 1, "★ ", ""),
    "[", init_data$anuncios$comercio, "] ",
    init_data$anuncios$nombre_original,
    ifelse(nzchar(init_data$anuncios$presentacion), paste0(" (", init_data$anuncios$presentacion, ")"), "")
  )
  setNames(init_data$anuncios$anuncio_id, etiq)
} else {
  character()
}

# Cargar tablas ligeras de evaluacion UNA sola vez al iniciar la app (para pestanas de evaluacion)
leer_csv_seguro <- function(path) {
  if (file.exists(path)) {
    tryCatch(readr::read_csv(path, show_col_types = FALSE), error = function(e) tibble::tibble())
  } else {
    tibble::tibble()
  }
}

EVAL_BUSCADOR_RES <- leer_csv_seguro("output/tablas/metricas_buscador_resumen.csv")
EVAL_BUSCADOR_Q   <- leer_csv_seguro("output/tablas/metricas_buscador_por_consulta.csv")
EVAL_BUSCADOR_RAW <- leer_csv_seguro("evaluacion_consultas.csv")
EVAL_ATR_MANUAL   <- leer_csv_seguro("referencia_atributos_manual.csv")
EVAL_INVIMA_RECH  <- leer_csv_seguro("output/tablas/desacuerdos_invima_revisados.csv")
EVAL_CURVA_EMP    <- if (!is.null(OBJETOS_NLP_INIT$curva_umbrales)) OBJETOS_NLP_INIT$curva_umbrales else leer_csv_seguro("output/tablas/curva_umbrales_emparejamiento.csv")
EVAL_AUD_NORM     <- if (!is.null(OBJETOS_NLP_INIT$aud_norm)) OBJETOS_NLP_INIT$aud_norm else leer_csv_seguro("output/tablas/auditoria_normalizacion.csv")
EVAL_TEMAS_K      <- if (!is.null(OBJETOS_NLP_INIT$temas_eval_k)) OBJETOS_NLP_INIT$temas_eval_k else leer_csv_seguro("output/tablas/temas_eval_k.csv")
EVAL_TEMAS_INFO   <- if (!is.null(OBJETOS_NLP_INIT$temas_info)) OBJETOS_NLP_INIT$temas_info else leer_csv_seguro("output/tablas/temas_resumen.csv")
EVAL_BENCH_T      <- if (!is.null(OBJETOS_NLP_INIT$bench_tiempos)) OBJETOS_NLP_INIT$bench_tiempos else leer_csv_seguro("output/tablas/benchmark_tiempos_buscador.csv")
EVAL_RESUMEN_REP  <- if (!is.null(OBJETOS_NLP_INIT$indice$resumen_rep)) OBJETOS_NLP_INIT$indice$resumen_rep else leer_csv_seguro("output/tablas/resumen_representaciones.csv")

# Etiqueta corta legible para ejes de graficas de temas (el nombre completo aparece en tooltip y tabla)
etiqueta_tema_corta <- function(x) {
  dplyr::case_when(
    grepl("polietilenglicol", x, ignore.case = TRUE) ~ "Polietilenglicol (Systane)",
    grepl("Pague 1 Lleve 2", x, ignore.case = TRUE)  ~ "Promos Pague 1 Lleve 2 / Packs",
    grepl("Sophia Ofteno", x, ignore.case = TRUE)    ~ "Línea Sophia Ofteno",
    grepl("carboximetilcelulosa", x, ignore.case = TRUE) ~ "Sin conservantes (PF) y CMC",
    grepl("hialuronato", x, ignore.case = TRUE)      ~ "Hialuronato de sodio (Hialtears)",
    grepl("oticas|óticas", x, ignore.case = TRUE)    ~ "Lágrimas básicas y gotas óticas",
    grepl("multidosis", x, ignore.case = TRUE)       ~ "Multidosis (Optive, Hylo, Refresh)",
    TRUE ~ ifelse(nchar(x) > 36, paste0(substr(x, 1, 33), "..."), x)
  )
}

# ------------------------------------------------------------------ interfaz (bslib)
ui <- page_navbar(
  title = "Comparador de precios | Ocular y Ótico",
  id = "nav_principal",
  fillable = FALSE,
  theme = bs_theme(
    version = 5,
    bootswatch = "flatly",
    primary = "#1b9e77",
    secondary = "#7570b3"
  ),
  header = tags$head(tags$style(HTML("
    /* Permitir desplazamiento vertical comodo y evitar tarjetas aplastadas */
    .bslib-page-navbar > .tab-content,
    .bslib-sidebar-layout > .main {
      overflow-y: auto !important;
      padding-bottom: 2.2rem !important;
    }
    .card {
      margin-bottom: 1.15rem !important;
      overflow: visible !important;
    }
    .card-body {
      overflow: visible !important;
    }
    .card-header .shiny-input-container {
      margin-bottom: 0 !important;
    }
    /* Recuadros KPI (value_box) mas compactos para dar prioridad a tablas y graficas */
    .bslib-value-box {
      min-height: 82px !important;
      margin-bottom: 0.4rem !important;
    }
    .bslib-value-box .card-body {
      padding: 0.65rem 0.9rem !important;
    }
    .bslib-value-box .value-box-title {
      font-size: 0.80rem !important;
      margin-bottom: 0.15rem !important;
      opacity: 0.92;
    }
    .bslib-value-box .value-box-value {
      font-size: 1.32rem !important;
      line-height: 1.2 !important;
      margin-bottom: 0.15rem !important;
    }
    .bslib-value-box .value-box-showcase {
      font-size: 1.45rem !important;
      max-width: 52px !important;
      padding: 0.5rem !important;
    }
    .bslib-value-box p.small {
      font-size: 0.74rem !important;
      line-height: 1.25 !important;
    }
    /* Mejor espaciado y legibilidad en tablas */
    table.dataTable {
      width: 100% !important;
      font-size: 0.89rem;
    }
    .shiny-html-output table.table {
      margin-bottom: 0 !important;
      font-size: 0.94rem;
    }
  "))),
  sidebar = sidebar(
    width = 300,
    title = "Filtros de consulta",
    selectInput(
      "corrida",
      "Ejecución (corrida completa)",
      choices = choices_corridas,
      selected = if (length(choices_corridas)) choices_corridas[1] else NULL
    ),
    selectizeInput(
      "comercios",
      "Comercios",
      choices = init_opc$comercios,
      selected = init_opc$comercios,
      multiple = TRUE,
      options = list(placeholder = "Todos los comercios")
    ),
    selectizeInput(
      "subcategorias",
      "Subcategoría",
      choices = init_opc$subcategorias,
      selected = character(),
      multiple = TRUE,
      options = list(placeholder = "Todas las subcategorías")
    ),
    selectizeInput(
      "marcas",
      "Marca",
      choices = init_opc$marcas,
      selected = character(),
      multiple = TRUE,
      options = list(placeholder = "Todas las marcas")
    ),
    selectizeInput(
      "temas_nlp",
      "Tema descubierto (NLP)",
      choices = choices_temas_nlp,
      selected = character(),
      multiple = TRUE,
      options = list(placeholder = "Todos los temas NLP")
    ),
    sliderInput(
      "precio",
      "Rango de precio (COP)",
      min = pmin_init,
      max = pmax_init,
      value = c(pmin_init, pmax_init),
      step = 1000,
      pre = "$",
      sep = "."
    ),
    checkboxInput("solo_promo", "Solo productos en promoción", value = FALSE),
    checkboxInput("solo_comp", "Solo productos comparables (12)", value = FALSE),
    textInput(
      "texto",
      "Buscar en nombre o descripción",
      value = "",
      placeholder = "Ej. systane, hialuronato..."
    ),
    uiOutput("aviso_busqueda"),
    actionButton("btn_limpiar", "Limpiar filtros", class = "btn-outline-secondary btn-sm w-100 mt-1"),
    hr(),
    div(
      class = "small text-muted",
      strong("Moneda:"), " COP (pesos colombianos).", br(),
      strong("Unidades:"), " mL o g según envase.", br(),
      uiOutput("badge_fecha_datos")
    )
  ),

  # 1) Dashboard (Resumen, 4 graficos y Tabla de productos del Taller 2)
  nav_panel(
    title = "Dashboard",
    icon = icon("chart-column"),
    uiOutput("banner_contexto"),
    navset_card_underline(
      id = "sub_dashboard",
      nav_panel(
        title = "Resumen y gráficos",
        icon = icon("chart-line"),
        div(
          class = "pt-2",
          layout_column_wrap(
            width = 1 / 3,
            fill = FALSE,
            value_box(
              title = "Productos incluidos (corrida)",
              value = textOutput("vb_productos"),
              p(textOutput("vb_productos_sub", inline = TRUE), class = "small mb-0"),
              showcase = icon("capsules"),
              theme = "primary"
            ),
            value_box(
              title = "Mediana del precio (COP)",
              value = textOutput("vb_mediana"),
              p(textOutput("vb_mediana_sub", inline = TRUE), class = "small mb-0"),
              showcase = icon("tag"),
              theme = "info"
            ),
            value_box(
              title = "Ahorro máximo entre comercios",
              value = textOutput("vb_ahorro"),
              p(textOutput("vb_ahorro_sub", inline = TRUE), class = "small mb-0"),
              showcase = icon("piggy-bank"),
              theme = "success"
            ),
            value_box(
              title = "Productos en promoción (%)",
              value = textOutput("vb_promo"),
              p(textOutput("vb_promo_sub", inline = TRUE), class = "small mb-0"),
              showcase = icon("percent"),
              theme = "warning"
            ),
            value_box(
              title = "Cambios de precio recientes",
              value = textOutput("vb_cambios"),
              p("Entre las 2 últimas corridas completas", class = "small mb-0"),
              showcase = icon("arrows-up-down"),
              theme = "secondary"
            ),
            value_box(
              title = "Última ejecución y observaciones",
              value = textOutput("vb_ultima"),
              p(textOutput("vb_obs_sub", inline = TRUE), class = "small mb-0"),
              showcase = icon("clock"),
              theme = "light"
            )
          ),
          layout_column_wrap(
            width = 1 / 2,
            fill = FALSE,
            gap = "1.1rem",
            card(
              full_screen = TRUE,
              fill = FALSE,
              card_header(
                div(
                  class = "d-flex justify-content-between align-items-center flex-wrap gap-2",
                  span("1. Evolución del precio de un producto comparable (COP)"),
                  div(
                    style = "min-width: 220px;",
                    selectInput(
                      "prod_evol",
                      label = NULL,
                      choices = choices_productos,
                      selected = if (length(choices_productos)) choices_productos[1] else NULL,
                      width = "100%"
                    )
                  )
                )
              ),
              card_body(highchartOutput("graf_evolucion", height = "410px"))
            ),
            card(
              full_screen = TRUE,
              fill = FALSE,
              card_header(
                div(
                  class = "d-flex justify-content-between align-items-center flex-wrap gap-2",
                  span("2. Precio por unidad de contenido entre comercios (COP/unidad)"),
                  div(
                    style = "min-width: 110px;",
                    selectInput("unidad_comp", label = NULL, choices = "mL", selected = "mL", width = "100%")
                  )
                )
              ),
              card_body(highchartOutput("graf_unitario", height = "450px"))
            ),
            card(
              full_screen = TRUE,
              fill = FALSE,
              card_header("3. Distribución de precios de la categoría por comercio (COP)"),
              card_body(highchartOutput("graf_distribucion", height = "390px"))
            ),
            card(
              full_screen = TRUE,
              fill = FALSE,
              card_header("4. Ahorro potencial (%) por presentación comparable"),
              card_body(highchartOutput("graf_ahorro", height = "450px"))
            )
          ),
          card(
            fill = FALSE,
            class = "mt-2",
            card_header("Mediana del precio por subcategoría (COP)"),
            card_body(tableOutput("tabla_mediana_subcat"))
          )
        )
      ),
      nav_panel(
        title = "Tabla de productos filtrados",
        icon = icon("table"),
        div(
          class = "pt-2",
          card(
            fill = FALSE,
            card_header(
              div(
                class = "d-flex justify-content-between align-items-center flex-wrap gap-2",
                span(textOutput("resumen_tabla_txt", inline = TRUE)),
                downloadButton("descargar_csv", "Descargar CSV filtrado", class = "btn-primary btn-sm")
              )
            ),
            card_body(
              uiOutput("alerta_tabla_vacia"),
              DTOutput("tabla_productos")
            )
          )
        )
      )
    )
  ),

  # 2) Buscador en lenguaje natural (Taller 4 - NLP)
  nav_panel(
    title = "Buscador inteligente",
    icon = icon("magnifying-glass"),
    navset_card_underline(
      id = "sub_buscador",
      # Sub-pestana A: Buscador en vivo
      nav_panel(
        title = "Buscador en vivo",
        icon = icon("search"),
        div(
          class = "pt-2",
          layout_columns(
            col_widths = c(6, 4, 2),
            textInput(
              "q_nlp",
              "Escribe tu consulta en lenguaje natural",
              value = "",
              width = "100%",
              placeholder = "Ej.: systane ultra 10 ml, lagrimas sin preservantes, sistan balanse, gotas para oido..."
            ),
            selectInput(
              "est_nlp",
              "Estrategia de recuperación",
              choices = c(
                "Híbrida (BM25 + char n-grams + atributos)" = "hibrida",
                "BM25 (Okapi unigramas)"                    = "bm25",
                "TF-IDF coseno (palabras + bigramas)"       = "tfidf_coseno",
                "Comparar las 3 estrategias lado a lado"    = "comparar"
              ),
              selected = "hibrida",
              width = "100%"
            ),
            selectInput(
              "topk_nlp",
              "Top-K",
              choices = c("5" = 5, "10" = 10, "20" = 20),
              selected = 10,
              width = "100%"
            )
          ),
          div(
            class = "d-flex flex-wrap align-items-center gap-2 mt-1 mb-2 small",
            span(class = "text-muted fw-semibold", "Consultas rápidas:"),
            actionLink("q_ej_1", "systane ultra gotas 10 ml", class = "badge text-bg-light border text-decoration-none p-2"),
            actionLink("q_ej_2", "lagrimas sin preservantes", class = "badge text-bg-light border text-decoration-none p-2"),
            actionLink("q_ej_3", "sistan balanse 10 ml", class = "badge text-bg-light border text-decoration-none p-2"),
            actionLink("q_ej_4", "gotas para oido", class = "badge text-bg-light border text-decoration-none p-2"),
            actionLink("q_ej_5", "shampoo anticaspa 400 ml", class = "badge text-bg-light border text-decoration-none p-2"),
            actionLink("q_ej_clear", "Limpiar consulta", class = "ms-auto text-secondary")
          ),
          uiOutput("banner_buscador_nlp"),
          div(class = "mt-3", uiOutput("destacado_barato_nlp")),
          uiOutput("resultados_buscador_ui")
        )
      ),
      # Sub-pestana B: Evaluacion del buscador y comparacion de estrategias
      nav_panel(
        title = "Evaluación del buscador",
        icon = icon("chart-bar"),
        div(
          class = "pt-2",
          div(
            class = "alert alert-light border py-2 mb-3 small",
            icon("circle-info"),
            strong(" Guía de métricas (@5): "),
            strong("Precision@5"), " mide qué fracción del top 5 es relevante; ",
            strong("MRR@5"), " (Mean Reciprocal Rank) mide qué tan arriba aparece el primer resultado relevante (1,00 = puesto #1); ",
            strong("nDCG@5"), " premia ubicar resultados relevantes en las primeras posiciones. ",
            "Evaluación manual sobre ", strong("10 consultas"), " (9 dentro de la categoría + 1 fuera de categoría)."
          ),
          layout_column_wrap(
            width = 1 / 3,
            fill = FALSE,
            value_box("Mejor estrategia: Híbrida", "P@5 = 0,733 | MRR = 0,926", p("nDCG@5 = 0,944 | 0 falsos positivos fuera de cat.", class = "small mb-0"), theme = "success", showcase = icon("trophy")),
            value_box("TF-IDF coseno (pal + big)", "P@5 = 0,444 | MRR = 0,667", p("nDCG@5 = 0,640 | 2 falsos positivos fuera de cat.", class = "small mb-0"), theme = "info", showcase = icon("font")),
            value_box("BM25 Okapi (unigramas)", "P@5 = 0,400 | MRR = 0,667", p("nDCG@5 = 0,658 | 2 falsos positivos fuera de cat.", class = "small mb-0"), theme = "secondary", showcase = icon("sliders"))
          ),
          card(
            fill = FALSE,
            class = "mt-2",
            card_header("0. Diferencias metodológicas entre las estrategias implementadas"),
            card_body(DTOutput("tabla_metodos_buscador"))
          ),
          card(
            fill = FALSE,
            card_header("1. Comparación global de estrategias: Precision@5, MRR@5 y nDCG@5"),
            card_body(highchartOutput("graf_eval_buscador", height = "370px"))
          ),
          card(
            fill = FALSE,
            card_header("2. Tabla cuantitativa por consulta: Precision@5 y MRR@5 (Híbrida vs TF-IDF vs BM25)"),
            card_body(DTOutput("tabla_eval_por_consulta"))
          ),
          card(
            fill = FALSE,
            card_header("3. Comparación visual por consulta (Precision@5)"),
            card_body(highchartOutput("graf_eval_buscador_q", height = "420px"))
          ),
          card(
            fill = FALSE,
            card_header("4. Ejemplos explícitos de resultados incorrectos y diagnóstico de fallos"),
            card_body(
              p(class = "small text-muted mb-2",
                "Casos reales del top 5 evaluados con relevante = 0 que explican por qué la estrategia Híbrida supera a TF-IDF y BM25, y cuál es el límite actual del sistema:"),
              DTOutput("tabla_errores_buscador")
            )
          ),
          card(
            fill = FALSE,
            card_header("5. Registro completo de juicios manuales (evaluacion_consultas.csv)"),
            card_body(DTOutput("tabla_eval_consultas"))
          )
        )
      ),
      # Sub-pestana C: Procesamiento de texto y evaluacion individual de atributos
      nav_panel(
        title = "Extracción de atributos (n = 73)",
        icon = icon("tags"),
        div(
          class = "pt-2",
          div(
            class = "alert alert-light border py-2 mb-3 small",
            icon("check-circle"),
            strong(" Evaluación individual contra referencia manual: "),
            "Se evaluaron por separado ", strong("Marca, Contenido, Unidad, Número de unidades y Variante"),
            " sobre ", strong("73 anuncios"), " (todos los 38 comparables del Taller 2 + muestra aleatoria de 35 no comparables). ",
            "Las reglas de multipacks recuperaron el contenido en ", strong("216/217 anuncios"),
            " (vs. 176/217 en Taller 2) sin sobrescribir columnas originales."
          ),
          card(
            fill = FALSE,
            card_header("Exactitud individual por atributo (n = 73 anuncios revisados manualmente)"),
            card_body(DTOutput("tabla_resumen_atributos"))
          ),
          card(
            fill = FALSE,
            card_header("Impacto de cada paso de normalización sobre el vocabulario (217 anuncios incluidos)"),
            card_body(DTOutput("tabla_aud_norm"))
          ),
          card(
            fill = FALSE,
            card_header("Muestra de referencia revisada manualmente (referencia_atributos_manual.csv)"),
            card_body(DTOutput("tabla_ref_atributos"))
          )
        )
      )
    )
  ),

  # 3) Comparacion automatica entre comercios (Taller 4 - NLP)
  nav_panel(
    title = "Comparación automática",
    icon = icon("link"),
    div(
      class = "alert alert-light border mb-2 py-2 small",
      icon("shield-halved"),
      strong(" Integridad metodológica: "),
      "Emparejamiento basado únicamente en texto normalizado y atributos extraídos (marca, variante, contenido, unidad y n.° de unidades). ",
      strong("Nunca se usan SKU, INVIMA, EAN, producto_id ni comparable como entradas.")
    ),
    layout_column_wrap(
      width = 1 / 4,
      fill = FALSE,
      value_box("Pares activos", textOutput("vb_emp_pares"), p("39 ref. T2 + 85 nuevos (umbral >= 0,30)", class = "small mb-0"), theme = "primary", showcase = icon("link")),
      value_box("Productos en 3 comercios", textOutput("vb_emp_3com"), p("12 del Taller 2 + 15 nuevos validados", class = "small mb-0"), theme = "success", showcase = icon("boxes-stacked")),
      value_box("Ref. Taller 2 (40 pares)", "F1 = 0,987", p("Precisión 100% | Recall 97,5% (39/40)", class = "small mb-0"), theme = "info", showcase = icon("bullseye")),
      value_box("Pares nuevos revisados (85)", textOutput("vb_emp_prec"), p("85 revisados manualmente fuera de ref. (mín. 30) | 85 validados, 0 rechazados", class = "small mb-0"), theme = "secondary", showcase = icon("check-double"))
    ),
    div(
      class = "mt-2",
      navset_card_underline(
        id = "sub_emparejamiento",
        # Sub-pestana A: Explorar equivalentes y validar/rechazar en vivo
        nav_panel(
          title = "Explorar y validar pares",
          icon = icon("check-to-slot"),
          div(
            class = "pt-2",
            card(
              fill = FALSE,
              card_header("1. Consultar equivalentes detectados para un anuncio"),
              card_body(
                selectizeInput(
                  "anuncio_emp",
                  "Selecciona un anuncio (★ indica que tiene equivalentes detectados)",
                  choices = choices_anuncios_emp,
                  selected = if (length(choices_anuncios_emp)) choices_anuncios_emp[1] else NULL,
                  width = "100%"
                ),
                uiOutput("ficha_anuncio_emp"),
                DTOutput("tabla_equivalentes_emp")
              )
            ),
            card(
              fill = FALSE,
              card_header("2. Validar, rechazar o marcar como dudoso un par emparejado (persiste en SQLite)"),
              card_body(
                layout_columns(
                  col_widths = c(7, 5),
                  selectizeInput(
                    "par_validar_sel",
                    "Selecciona el par a revisar",
                    choices = character(),
                    width = "100%"
                  ),
                  textInput(
                    "nota_validar_par",
                    "Observación de revisión (opcional)",
                    value = "",
                    placeholder = "Ej.: Misma marca, variante y 10 mL verificados...",
                    width = "100%"
                  )
                ),
                div(
                  class = "d-flex flex-wrap gap-2 mt-1",
                  actionButton("btn_par_validar",  "Validar par",                    icon = icon("check"),    class = "btn-success btn-sm"),
                  actionButton("btn_par_dudoso",   "Marcar como dudoso / propuesta", icon = icon("question"), class = "btn-warning btn-sm"),
                  actionButton("btn_par_rechazar", "Rechazar par",                   icon = icon("xmark"),    class = "btn-danger btn-sm")
                ),
                uiOutput("aviso_validacion_par")
              )
            )
          )
        ),
        # Sub-pestana B: Panel de auditoria de emparejamientos (Ref. T2 vs Pares nuevos)
        nav_panel(
          title = "Auditoría de emparejamientos",
          icon = icon("clipboard-check"),
          div(
            class = "pt-2",
            card(
              fill = FALSE,
              card_header("Separación explícita: Evaluación sobre referencia Taller 2 vs Pares nuevos revisados manualmente"),
              card_body(DTOutput("tabla_resumen_auditoria_emp"))
            ),
            card(
              fill = FALSE,
              card_header(
                div(
                  class = "d-flex justify-content-between align-items-center flex-wrap gap-2",
                  span("Panel de auditoría: revisión individual de todos los pares propuestos y su estado"),
                  selectInput(
                    "filtro_auditoria_pares",
                    label = NULL,
                    choices = c(
                      "Todos los pares (124)" = "todos",
                      "Solo pares nuevos fuera de referencia (85)" = "nuevos",
                      "Solo pares en referencia Taller 2 (39)" = "ref_t2",
                      "Estado: Validada" = "validada",
                      "Estado: Propuesta / Dudoso" = "propuesta",
                      "Estado: Rechazada" = "rechazada"
                    ),
                    selected = "nuevos",
                    width = "330px"
                  )
                )
              ),
              card_body(DTOutput("tabla_auditoria_pares"))
            )
          )
        ),
        # Sub-pestana C: Grupos comparables descubiertos
        nav_panel(
          title = "Grupos comparables (2 y 3 comercios)",
          icon = icon("boxes-stacked"),
          div(
            class = "pt-2",
            div(
              class = "d-flex justify-content-between align-items-center flex-wrap gap-2 mb-3",
              span(class = "small text-muted",
                   "Los productos validados en los 3 comercios quedan disponibles automáticamente en la pestaña Precios y canasta."),
              selectInput(
                "filtro_grupos_emp",
                label = NULL,
                choices = c(
                  "Todos los grupos emparejados" = "todos",
                  "Solo nuevos en 3 comercios (disponibles en Canasta)" = "nuevos3",
                  "Solo nuevos en 2 comercios" = "nuevos2",
                  "Referencia Taller 2 (12 productos)" = "ref_t2"
                ),
                selected = "nuevos3",
                width = "360px"
              )
            ),
            DTOutput("tabla_grupos_emp")
          )
        ),
        # Sub-pestana D: Evaluacion visual (curva F1, correctos/incorrectos/dudosos y desacuerdos INVIMA)
        nav_panel(
          title = "Curva F1 y desacuerdos INVIMA",
          icon = icon("chart-line"),
          div(
            class = "pt-2",
            div(
              class = "alert alert-light border py-2 mb-3 small",
              icon("circle-info"),
              strong(" Interpretación de métricas: "),
              strong("Precisión"), " = proporción de pares propuestos que son verdaderos; ",
              strong("Recall"), " = proporción de pares verdaderos recuperados; ",
              strong("F1"), " = media armónica entre ambas. Con umbral ", strong("0,30"),
              " se logra F1 = 0,987 (39/40 pares de referencia y 0 falsos positivos)."
            ),
            card(
              fill = FALSE,
              card_header("Curva Precisión, Recall y F1 según umbral de similitud textual"),
              card_body(highchartOutput("graf_curva_emp", height = "380px"))
            ),
            card(
              fill = FALSE,
              card_header("Distribución de pares revisados: Validados vs Propuestos/Dudosos vs Rechazados (incluye auditoría INVIMA)"),
              card_body(highchartOutput("graf_estado_pares", height = "340px"))
            ),
            card(
              fill = FALSE,
              card_header("Auditoría de desacuerdos con INVIMA: 11 pares con mismo INVIMA rechazados correctamente"),
              card_body(
                p(class = "small text-muted mb-2",
                  "Demuestra por qué el registro INVIMA no puede usarse como entrada ni verdad terreno automática: un mismo registro sanitario agrupa variantes distintas (ej. 4 presentaciones de Hylo) o frascos sencillos junto a multipacks."),
                DTOutput("tabla_invima_rechazados")
              )
            )
          )
        )
      )
    )
  ),

  # 4) Analisis de temas (Taller 4 - NLP)
  nav_panel(
    title = "Análisis de temas",
    icon = icon("diagram-project"),
    div(
      class = "alert alert-light border mb-2 py-2 small",
      icon("layer-group"),
      strong(" Agrupación no supervisada por texto: "),
      "Descubierta con LSA disperso (12 dimensiones) + clustering esférico (", strong("k = 7"),
      ", silueta media = ", strong("0,420"), ") ",
      strong("sin usar categoria_sitio ni subcategoria de los comercios"),
      ". También puedes filtrar toda la tabla de productos por tema desde el panel lateral."
    ),
    navset_card_underline(
      id = "sub_temas",
      # Sub-pestana A: Tabla cruzada explicita Temas NLP vs Subcategorias (protagonismo principal)
      nav_panel(
        title = "Tabla cruzada (Tema × Subcategoría)",
        icon = icon("table-cells"),
        div(
          class = "pt-2",
          div(
            class = "alert alert-info py-2 mb-3 small",
            icon("arrows-left-right"),
            strong(" Análisis de diferencias entre clasificaciones de los comercios: "),
            tags$ul(
              class = "mb-0 mt-1",
              tags$li(strong("Farmacias Pasteur vs. Colsubsidio/Farmatodo: "),
                      "Pasteur clasifica 36 anuncios como 'Oftálmico' (21 de ellos dentro de líneas multidosis como Optive/Hylo/Refresh) que Colsubsidio y Farmatodo clasifican como 'Lágrima artificial', además de mantener dos rutas de sitio distintas tras su migración de catálogo."),
              tags$li(strong("Colsubsidio: "),
                      "Agrupa los 86 anuncios (incluso su producto ótico) bajo una sola ruta web ('/Salud Visual/Soluciones y gotas/'), sin separar promociones 2x1 ni principios activos."),
              tags$li(strong("Farmatodo: "),
                      "Es la única cadena que separa explícitamente las gotas óticas en droguería (5 de los 6 anuncios óticos del corpus) frente a 'Cuidado de la vista'. El clustering NLP descubre 7 grupos coherentes por principio activo y formato promocional con independencia de estas discrepancias.")
            )
          ),
          card(
            fill = FALSE,
            card_header("1. Mapa de calor: Temas descubiertos (NLP) × Comercio y Subcategoría original"),
            card_body(highchartOutput("graf_cruce_temas_subcat", height = "420px"))
          ),
          card(
            fill = FALSE,
            card_header("2. Matriz cruzada completa (Tema NLP × Comercio y Subcategoría)"),
            card_body(DTOutput("tabla_cruzada_temas"))
          ),
          card(
            fill = FALSE,
            card_header("3. Desglose tabular: Tema NLP | Comercio | Subcategoría original | Cantidad"),
            card_body(DTOutput("tabla_cruzada_larga"))
          )
        )
      ),
      # Sub-pestana B: Graficos por comercio y precio
      nav_panel(
        title = "Gráficos por comercio y precio",
        icon = icon("chart-column"),
        div(
          class = "pt-2",
          card(
            full_screen = TRUE,
            fill = FALSE,
            card_header("Composición de los temas descubiertos por comercio"),
            card_body(highchartOutput("graf_temas_comercio", height = "420px"))
          ),
          card(
            full_screen = TRUE,
            fill = FALSE,
            card_header("Precio típico (mediana COP) por tema descubierto"),
            card_body(highchartOutput("graf_temas_precio", height = "410px"))
          )
        )
      ),
      # Sub-pestana C: Justificacion de k=7, terminos representativos, ejemplos y explorador
      nav_panel(
        title = "Justificación de k = 7 y ejemplos",
        icon = icon("list-check"),
        div(
          class = "pt-2",
          card(
            fill = FALSE,
            card_header("Justificación del número de temas (k = 3 a 8): silueta media coseno"),
            card_body(
              p(class = "small text-muted mb-2",
                "La silueta coseno (rango -1 a 1) mide qué tan compacto y separado es cada grupo. Se eligió ",
                strong("k = 7 (silueta media = 0,420)"),
                " porque maximiza la cohesión manteniendo ", strong("0 grupos con silueta media negativa"),
                " y tamaños equilibrados (17 a 84 anuncios); a partir de k = 8 aparece un grupo con silueta negativa."),
              highchartOutput("graf_silueta_k", height = "330px")
            )
          ),
          card(
            fill = FALSE,
            card_header("Términos más representativos, ejemplos de productos y precios por tema"),
            card_body(DTOutput("tabla_temas_resumen"))
          ),
          card(
            fill = FALSE,
            card_header(
              div(
                class = "d-flex justify-content-between align-items-center flex-wrap gap-2",
                span("Explorar todos los anuncios de un tema"),
                selectInput(
                  "tema_detalle",
                  label = NULL,
                  choices = choices_temas_nlp,
                  selected = if (length(choices_temas_nlp)) choices_temas_nlp[1] else NULL,
                  width = "420px"
                )
              )
            ),
            card_body(DTOutput("tabla_anuncios_tema"))
          )
        )
      )
    )
  ),

  # 5) Evolucion de precios y canasta (Canasta ampliada + Cambios de precio del Taller 2)
  nav_panel(
    title = "Precios y canasta",
    icon = icon("basket-shopping"),
    navset_card_underline(
      id = "sub_precios_canasta",
      nav_panel(
        title = "Canasta de compra (27 productos)",
        icon = icon("basket-shopping"),
        div(
          class = "pt-2",
          div(
            class = "alert alert-warning mb-3",
            role = "alert",
            icon("triangle-exclamation"),
            strong(" Advertencia importante: "),
            "El costo de la canasta se calcula únicamente con los precios de la ejecución seleccionada y ",
            strong("no incluye costos de envío, montos mínimos de compra ni condiciones particulares de las promociones.")
          ),
          layout_columns(
            col_widths = c(4, 8),
            card(
              fill = FALSE,
              card_header("Armar canasta de productos comparables"),
              card_body(
                selectInput(
                  "corrida_canasta",
                  "Ejecución para cotizar (COP)",
                  choices = choices_corridas,
                  selected = if (length(choices_corridas)) choices_corridas[1] else NULL
                ),
                selectizeInput(
                  "canasta_prods",
                  "Productos comparables (12 Taller 2 + 15 nuevos validados por NLP)",
                  choices = choices_canasta,
                  selected = head(unname(choices_canasta), 3),
                  multiple = TRUE,
                  options = list(placeholder = "Selecciona al menos un producto...")
                ),
                p(class = "small text-muted mb-2",
                  "Los productos marcados con ", strong("[Nuevo NLP]"),
                  " fueron descubiertos automáticamente por similitud textual y validados en los 3 comercios."),
                uiOutput("canasta_cantidades_ui")
              )
            ),
            div(
              layout_column_wrap(
                width = 1 / 3,
                fill = FALSE,
                value_box("Costo mínimo (por producto)", textOutput("vb_canasta_min"), theme = "success", showcase = icon("coins")),
                value_box("Mejor comercio único completo", textOutput("vb_canasta_unico"), theme = "info", showcase = icon("store")),
                value_box("Ahorro comprando óptimo", textOutput("vb_canasta_ahorro"), theme = "primary", showcase = icon("piggy-bank"))
              ),
              card(
                fill = FALSE,
                card_header("Costo total de la canasta por comercio (COP)"),
                card_body(
                  uiOutput("canasta_faltantes_ui"),
                  tableOutput("tabla_canasta_comercios")
                )
              ),
              card(
                fill = FALSE,
                card_header("Compra óptima producto por producto (con empates)"),
                card_body(tableOutput("tabla_canasta_minimo"))
              )
            )
          )
        )
      ),
      nav_panel(
        title = "Cambios de precio entre ejecuciones",
        icon = icon("arrow-trend-up"),
        div(
          class = "pt-2",
          card(
            fill = FALSE,
            card_header("Comparación entre dos ejecuciones (mismo anuncio en el mismo comercio)"),
            card_body(
              layout_column_wrap(
                width = 1 / 4,
                selectInput(
                  "corrida_ant",
                  "Ejecución anterior",
                  choices = choices_corridas,
                  selected = if (length(choices_corridas) >= 2) choices_corridas[2] else choices_corridas[1]
                ),
                selectInput(
                  "corrida_nue",
                  "Ejecución nueva",
                  choices = choices_corridas,
                  selected = if (length(choices_corridas)) choices_corridas[1] else NULL
                ),
                sliderInput(
                  "umbral_cambio",
                  "Umbral variación grande (%)",
                  min = 1, max = 30, value = 5, step = 1, post = "%"
                ),
                selectInput(
                  "filtro_tipo_cambio",
                  "Filtrar por tipo de cambio",
                  choices = c(
                    "Todos" = "todos",
                    "Subió" = "subio",
                    "Bajó" = "bajo",
                    "Nuevo" = "nuevo",
                    "Dejó de observarse" = "dejo de observarse",
                    "Sin cambio" = "igual"
                  ),
                  selected = "todos"
                )
              ),
              checkboxInput("solo_var_grandes", "Mostrar solo variaciones mayores o iguales al umbral", FALSE)
            )
          ),
          layout_column_wrap(
            width = 1 / 5,
            fill = FALSE,
            value_box("Subieron", textOutput("vb_subieron"), theme = "danger", showcase = icon("arrow-up")),
            value_box("Bajaron", textOutput("vb_bajaron"), theme = "success", showcase = icon("arrow-down")),
            value_box("Nuevos", textOutput("vb_nuevos"), theme = "info", showcase = icon("plus")),
            value_box("No observados", textOutput("vb_no_obs"), theme = "warning", showcase = icon("eye-slash")),
            value_box("Variaciones >= umbral", textOutput("vb_grandes"), theme = "primary", showcase = icon("bolt"))
          ),
          card(
            fill = FALSE,
            card_header("Detalle de cambios de precio (COP y %)"),
            card_body(DTOutput("tabla_cambios"))
          )
        )
      )
    )
  ),

  # 6) Administracion, rendimiento computacional NLP y actualizacion de datos
  nav_panel(
    title = "Administración y NLP",
    icon = icon("sliders"),
    navset_card_underline(
      id = "sub_admin",
      nav_panel(
        title = "Rendimiento computacional NLP",
        icon = icon("microchip"),
        div(
          class = "pt-2",
          div(
            class = "alert alert-light border py-2 mb-3 small",
            icon("bolt"),
            strong(" Arquitectura precalculada: "),
            "El buscador NO reconstruye vocabularios ni matrices en cada consulta. Todas las matrices dispersas (",
            code("Matrix::dgCMatrix"), ") se cargan una sola vez desde ", code("objetos_nlp.rds"),
            " al iniciar la aplicación y se reconstruyen en un solo comando mediante ", code("Rscript --vanilla reconstruir_nlp.R"), "."
          ),
          layout_column_wrap(
            width = 1 / 3,
            fill = FALSE,
            value_box("Anuncios indexados", textOutput("vb_perf_docs"), p("Incluidos en matrices dispersas (de 288 totales)", class = "small mb-0"), theme = "primary", showcase = icon("database")),
            value_box("Tiempo promedio búsqueda", textOutput("vb_perf_tiempo"), p("Estrategia Híbrida / BM25 / TF-IDF", class = "small mb-0"), theme = "success", showcase = icon("stopwatch")),
            value_box("Vocabulario unigramas", textOutput("vb_perf_vocab"), p("Tras limpieza HTML, INVIMA y stopwords", class = "small mb-0"), theme = "info", showcase = icon("book")),
            value_box("Tamaño objetos_nlp.rds", textOutput("vb_perf_rds"), p("Índices dispersos comprimidos (xz)", class = "small mb-0"), theme = "secondary", showcase = icon("file-zipper")),
            value_box("Tamaño base SQLite", textOutput("vb_perf_db"), p("Tablas Taller 2 + tablas NLP Taller 4", class = "small mb-0"), theme = "light", showcase = icon("hard-drive")),
            value_box("Última reconstrucción NLP", textOutput("vb_perf_fecha"), p("Fecha/hora registrada en objetos_nlp.rds", class = "small mb-0"), theme = "warning", showcase = icon("clock"))
          ),
          card(
            fill = FALSE,
            class = "mt-2",
            card_header("Dimensiones, vocabulario y dispersión de las 3 matrices precalculadas (dgCMatrix)"),
            card_body(DTOutput("tabla_perf_matrices"))
          ),
          card(
            fill = FALSE,
            card_header("Benchmark de tiempos de respuesta por estrategia (ms sobre 5 consultas típicas)"),
            card_body(DTOutput("tabla_perf_tiempos"))
          )
        )
      ),
      nav_panel(
        title = "Actualización y estado de datos",
        icon = icon("rotate"),
        div(
          class = "pt-2",
          layout_columns(
            col_widths = c(6, 6),
            card(
              fill = FALSE,
              card_header("Actualización en línea (web scraping)"),
              card_body(
                p("Ejecuta el módulo ", code("scraper.R"), " sin bloquear la interfaz, valida cada observación con ",
                  code("validacion.R"), ", inserta en una transacción por comercio solo las observaciones nuevas y reconstruye automáticamente los índices NLP (",
                  code("reconstruir_nlp.R"), ")."),
                p(class = "small text-muted",
                  "Nota: si la aplicación corre en un servidor en la nube (por ejemplo shinyapps.io), algunos comercios ",
                  "pueden bloquear peticiones o faltar la clave ", code("FARMATODO_ALGOLIA_KEY"),
                  ". En ese caso, la falla se reporta por comercio y puedes usar el modo sin conexión."),
                input_task_button("btn_actualizar", "Actualizar precios en línea", icon = icon("sync"), class = "btn-primary")
              )
            ),
            card(
              fill = FALSE,
              card_header("Modo sin conexión (reprocesar copias de raw/)"),
              card_body(
                p("Reprocesa los JSON originales guardados en ", code("raw/"),
                  " sin consultar los sitios web. Si la fecha ya existe en la base, no duplica observaciones."),
                selectInput("fecha_raw", "Fecha disponible en raw/", choices = fechas_raw_disponibles()),
                input_task_button("btn_offline", "Reprocesar desde raw/", icon = icon("folder-open"), class = "btn-secondary")
              )
            )
          ),
          uiOutput("resultado_actualizacion_ui"),
          card(
            fill = FALSE,
            card_header("Resumen de cambios en la última corrida"),
            card_body(tableOutput("tabla_resumen_act"))
          ),
          card(
            fill = FALSE,
            card_header("Estado actual de la última ejecución por comercio"),
            card_body(tableOutput("tabla_ultima_ejecucion"))
          )
        )
      )
    )
  )
)

# ------------------------------------------------------------------ servidor
server <- function(input, output, session) {
  # Conexion controlada por sesion (se cierra al finalizar la sesion)
  con <- abrir_db(DB_PATH)
  session$onSessionEnded(function() cerrar_db(con))

  rv <- reactiveValues(
    version = 1L,
    ultimo_msg = NULL,
    nlp = OBJETOS_NLP_INIT,
    usar_original_nlp = FALSE,
    aviso_par = NULL
  )

  # Tareas asincronas sin bloqueo (ExtendedTask + promises + future)
  tarea_online <- ExtendedTask$new(function() {
    future_promise(correr_recoleccion("online", NULL, DB_PATH))
  }) |> bind_task_button("btn_actualizar")

  tarea_offline <- ExtendedTask$new(function(fecha_dir) {
    future_promise(correr_recoleccion("offline", fecha_dir, DB_PATH))
  }) |> bind_task_button("btn_offline")

  observeEvent(input$btn_actualizar, {
    tarea_online$invoke()
  })

  observeEvent(input$btn_offline, {
    req(input$fecha_raw)
    tarea_offline$invoke(input$fecha_raw)
  })

  procesar_fin_tarea <- function(res) {
    rv$ultimo_msg <- res
    if (file.exists(NLP_RDS_PATH)) {
      tryCatch({ rv$nlp <- readRDS(NLP_RDS_PATH) }, error = function(e) NULL)
    }
    rv$version <- rv$version + 1L
    opc <- opciones_filtros(con)
    ch_cor <- if (nrow(opc$corridas) > 0) setNames(opc$corridas$corrida, opc$corridas$etiqueta) else character()
    if (length(ch_cor) > 0) {
      updateSelectInput(session, "corrida", choices = ch_cor, selected = ch_cor[1])
      updateSelectInput(session, "corrida_nue", choices = ch_cor, selected = ch_cor[1])
      updateSelectInput(session, "corrida_ant", choices = ch_cor,
                        selected = if (length(ch_cor) >= 2) ch_cor[2] else ch_cor[1])
      updateSelectInput(session, "corrida_canasta", choices = ch_cor, selected = ch_cor[1])
    }
    updateSelectInput(session, "fecha_raw", choices = fechas_raw_disponibles())
  }

  observeEvent(tarea_online$result(), {
    procesar_fin_tarea(tarea_online$result())
  })

  observeEvent(tarea_offline$result(), {
    procesar_fin_tarea(tarea_offline$result())
  })

  # Limpiar filtros
  observeEvent(input$btn_limpiar, {
    opc <- opciones_filtros(con)
    updateSelectizeInput(session, "comercios", selected = opc$comercios)
    updateSelectizeInput(session, "subcategorias", selected = character())
    updateSelectizeInput(session, "marcas", selected = character())
    updateSelectizeInput(session, "temas_nlp", selected = character())
    updateSliderInput(session, "precio", value = c(pmin_init, pmax_init))
    updateCheckboxInput(session, "solo_promo", value = FALSE)
    updateCheckboxInput(session, "solo_comp", value = FALSE)
    updateTextInput(session, "texto", value = "")
  })

  # Validacion visual de entrada de texto libre
  output$aviso_busqueda <- renderUI({
    txt <- input$texto %||% ""
    limpio <- validar_busqueda(txt)
    if (nchar(trimws(txt)) > LONGITUD_MAX_BUSQUEDA) {
      div(class = "small text-warning mt-1",
          sprintf("Búsqueda recortada a %d caracteres.", LONGITUD_MAX_BUSQUEDA))
    } else if (!identical(trimws(txt), limpio) && nzchar(trimws(txt))) {
      div(class = "small text-warning mt-1",
          "Se ignoraron caracteres especiales no permitidos en la búsqueda.")
    }
  })

  # Etiqueta de fecha de corrida activa
  corrida_meta <- reactive({
    rv$version
    df <- corridas_disponibles(con)
    sel <- input$corrida
    if (is.null(sel) || !nzchar(sel) || nrow(df) == 0) return(NULL)
    df[df$corrida == sel, , drop = FALSE]
  })

  output$badge_fecha_datos <- renderUI({
    m <- corrida_meta()
    if (is.null(m) || nrow(m) == 0) return(span("Sin ejecuciones completas."))
    span(strong("Fecha de los datos: "), substr(m$inicio[1], 1, 16))
  })

  output$banner_contexto <- renderUI({
    m <- corrida_meta()
    fecha_txt <- if (!is.null(m) && nrow(m) > 0) paste0(substr(m$inicio[1], 1, 10), " ", substr(m$inicio[1], 12, 16), " (-05:00)") else "N/D"
    div(
      class = "alert alert-light border d-flex justify-content-between align-items-center flex-wrap gap-2 py-2 mb-3",
      span(
        icon("calendar-day"),
        strong(" Ejecución mostrada: "), fecha_txt,
        " | ", strong("Moneda: "), "COP",
        " | ", strong("Unidades: "), "mL / g"
      ),
      span(
        class = "small",
        span(style = paste0("color:", COLORES_COMERCIO["Farmatodo"], "; font-weight:600;"), "● Farmatodo  "),
        span(style = paste0("color:", COLORES_COMERCIO["Colsubsidio"], "; font-weight:600;"), "● Colsubsidio  "),
        span(style = paste0("color:", COLORES_COMERCIO["Farmacias Pasteur"], "; font-weight:600;"), "● Farmacias Pasteur")
      )
    )
  })

  # ---------------- Reactivos con cache (bindCache + rv$version) ----------------
  ind_reactivo <- reactive({
    req(input$corrida)
    indicadores(con, input$corrida)
  }) |> bindCache(rv$version, input$corrida, cache = "app")

  mediana_subcat_reactivo <- reactive({
    req(input$corrida)
    mediana_por_subcategoria(con, input$corrida)
  }) |> bindCache(rv$version, input$corrida, cache = "app")

  ahorro_reactivo <- reactive({
    req(input$corrida)
    ahorro_comparables(con, input$corrida)
  }) |> bindCache(rv$version, input$corrida, cache = "app")

  datos_filtrados <- reactive({
    req(input$corrida)
    pmin_val <- if (!is.null(input$precio) && length(input$precio) == 2) input$precio[1] else NULL
    pmax_val <- if (!is.null(input$precio) && length(input$precio) == 2) input$precio[2] else NULL
    df <- productos_filtrados(
      con = con,
      corrida = input$corrida,
      comercios = input$comercios,
      subcategorias = input$subcategorias,
      marcas = input$marcas,
      pmin = pmin_val,
      pmax = pmax_val,
      solo_promo = isTRUE(input$solo_promo),
      solo_comparables = isTRUE(input$solo_comp),
      texto = input$texto %||% ""
    )
    if (length(input$temas_nlp) > 0 && tiene_tablas_nlp(con) && nrow(df) > 0) {
      claves_tema <- DBI::dbGetQuery(
        con,
        paste0("SELECT c.nombre || '||' || a.nombre_original AS k
                FROM temas_anuncios t
                JOIN anuncios a ON a.id = t.anuncio_id
                JOIN comercios c ON c.id = a.comercio_id
                WHERE t.tema_nombre IN (", marcadores(length(input$temas_nlp)), ")"),
        params = as.list(input$temas_nlp)
      )$k
      df <- df[paste0(df$comercio, "||", df$producto) %in% claves_tema, , drop = FALSE]
    }
    df
  }) |> bindCache(
    rv$version, input$corrida, input$comercios, input$subcategorias, input$marcas,
    input$temas_nlp, input$precio, input$solo_promo, input$solo_comp,
    validar_busqueda(input$texto %||% ""),
    cache = "app"
  )

  # Actualizar unidades disponibles para Grafico 2 sin mezclar unidades
  observeEvent(list(rv$version, input$corrida), {
    req(input$corrida)
    uns <- unidades_comparables(con, input$corrida)
    if (length(uns) > 0) {
      sel <- if (!is.null(input$unidad_comp) && input$unidad_comp %in% uns) input$unidad_comp else uns[1]
      updateSelectInput(session, "unidad_comp", choices = uns, selected = sel)
    }
  })

  # ---------------- Indicadores (6 value boxes) ----------------
  output$vb_productos <- renderText({
    ind <- ind_reactivo()
    paste(ind$productos, "productos")
  })
  output$vb_productos_sub <- renderText({
    pc <- ind_reactivo()$por_comercio
    if (nrow(pc) == 0) return("Sin registros")
    paste(sprintf("%s: %d", pc$comercio, pc$productos), collapse = " | ")
  })
  output$vb_mediana <- renderText({
    fmt_cop(ind_reactivo()$mediana)
  })
  output$vb_mediana_sub <- renderText({
    paste("Corrida:", input$corrida)
  })
  output$vb_ahorro <- renderText({
    a <- ind_reactivo()$ahorro_max_pct
    if (is.na(a)) "Sin dato" else paste0(fmt_num(a, 1), " %")
  })
  output$vb_ahorro_sub <- renderText({
    p <- ind_reactivo()$ahorro_max_prod
    if (is.na(p)) "No disponible" else paste("Máx. en", p)
  })
  output$vb_promo <- renderText({
    p <- ind_reactivo()$pct_promocion
    if (is.na(p)) "Sin dato" else paste0(fmt_num(p, 1), " %")
  })
  output$vb_promo_sub <- renderText({
    pc <- ind_reactivo()$por_comercio
    paste(sum(pc$en_promocion, na.rm = TRUE), "en promoción en esta corrida")
  })
  output$vb_cambios <- renderText({
    paste(ind_reactivo()$cambios_ultima, "productos")
  })
  output$vb_ultima <- renderText({
    ue <- ind_reactivo()$ultima_ejecucion
    if (nrow(ue) == 0) return("Sin ejecuciones")
    comp <- sum(ue$estado == "completa")
    paste0(substr(max(ue$inicio), 1, 10), " (", comp, "/", nrow(ue), " completas)")
  })
  output$vb_obs_sub <- renderText({
    paste(ind_reactivo()$observaciones, "observaciones válidas acumuladas")
  })

  output$tabla_mediana_subcat <- renderTable({
    df <- mediana_subcat_reactivo()
    validate(need(nrow(df) > 0, "Sin datos para calcular medianas por subcategoría en esta corrida."))
    df |>
      mutate(
        Subcategoría = recode(subcategoria,
                              "lagrima_artificial" = "Lágrima artificial",
                              "oftalmico" = "Oftálmico",
                              "otico" = "Ótico"),
        `Mediana (COP)` = fmt_cop(mediana),
        `Productos incluidos` = as.integer(productos)
      ) |>
      select(Subcategoría, `Mediana (COP)`, `Productos incluidos`)
  }, striped = TRUE, hover = TRUE, width = "100%")

  # ---------------- 4 Graficos interactivos con highcharter ----------------
  # 1. Evolucion del precio de un producto comparable
  output$graf_evolucion <- renderHighchart({
    req(input$prod_evol)
    df <- evolucion_precio(con, as.integer(input$prod_evol))
    validate(need(nrow(df) > 0, "No hay observaciones históricas para el producto seleccionado."))
    fechas <- sort(unique(df$fecha))
    prod_nom <- init_opc$productos$nombre[init_opc$productos$id == as.integer(input$prod_evol)][1]

    hc <- highchart() |>
      hc_chart(type = "line", spacingTop = 14, spacingBottom = 16) |>
      hc_title(text = prod_nom, style = list(fontSize = "14px", fontWeight = "600")) |>
      hc_subtitle(text = "Evolución entre corridas completas (COP)", style = list(fontSize = "12px")) |>
      hc_xAxis(categories = fechas, title = list(text = "Fecha de consulta")) |>
      hc_yAxis(title = list(text = "Precio (COP)"), labels = list(format = "$ {value:,.0f}")) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_tooltip(shared = TRUE, valuePrefix = "$ ", valueSuffix = " COP", valueDecimals = 0) |>
      hc_plotOptions(line = list(marker = list(enabled = TRUE, radius = 5), lineWidth = 2.5))

    for (com in names(COLORES_COMERCIO)) {
      sub <- df[df$comercio == com, , drop = FALSE]
      if (nrow(sub) == 0) next
      vals <- vapply(fechas, function(f) {
        idx <- which(sub$fecha == f)
        if (length(idx)) as.numeric(sub$precio[idx[1]]) else NA_real_
      }, numeric(1))
      hc <- hc |> hc_add_series(
        name = com,
        data = unname(vals),
        color = unname(COLORES_COMERCIO[com])
      )
    }
    hc
  }) |> bindCache(rv$version, input$prod_evol, cache = "app")

  # 2. Comparacion de precio por unidad sin mezclar unidades
  output$graf_unitario <- renderHighchart({
    req(input$corrida, input$unidad_comp)
    df <- precio_unitario_comparables(con, input$corrida, input$unidad_comp)
    validate(need(nrow(df) > 0, "No hay productos comparables para la unidad seleccionada."))
    prods <- unique(df$producto)
    unid <- input$unidad_comp

    hc <- highchart() |>
      hc_chart(type = "bar", spacingTop = 14, spacingBottom = 16) |>
      hc_title(text = paste0("Precio por ", unid, " (COP/", unid, ")"), style = list(fontSize = "14px", fontWeight = "600")) |>
      hc_subtitle(text = paste("Corrida:", input$corrida, "| Sin mezclar unidades"), style = list(fontSize = "12px")) |>
      hc_xAxis(categories = prods, title = list(text = NULL), labels = list(style = list(fontSize = "11px"))) |>
      hc_yAxis(title = list(text = paste0("Precio unitario (COP/", unid, ")")),
               labels = list(format = "$ {value:,.0f}")) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_tooltip(
        shared = FALSE,
        pointFormat = paste0(
          "<span style='color:{series.color}'>●</span> <b>{series.name}</b>: ",
          "<b>$ {point.y:,.0f} COP/", unid, "</b> (Total: $ {point.precio_total:,.0f} COP)<br/>"
        )
      )

    for (com in names(COLORES_COMERCIO)) {
      sub <- df[df$comercio == com, , drop = FALSE]
      if (nrow(sub) == 0) next
      pts <- lapply(prods, function(pr) {
        idx <- which(sub$producto == pr)
        if (length(idx) == 0) return(NULL)
        list(y = round(sub$precio_unitario[idx[1]], 1),
             precio_total = round(sub$precio[idx[1]]))
      })
      hc <- hc |> hc_add_series(
        name = com,
        data = pts,
        color = unname(COLORES_COMERCIO[com])
      )
    }
    hc
  }) |> bindCache(rv$version, input$corrida, input$unidad_comp, cache = "app")

  # 3. Distribucion de precios de la categoria por comercio
  output$graf_distribucion <- renderHighchart({
    req(input$corrida)
    df <- distribucion_precios(con, input$corrida)
    validate(need(nrow(df) > 0, "No hay precios disponibles en la corrida seleccionada."))
    comercios_ord <- names(COLORES_COMERCIO)[names(COLORES_COMERCIO) %in% unique(df$comercio)]
    datos_box <- lapply(seq_along(comercios_ord), function(i) {
      cm <- comercios_ord[i]
      vals <- df$precio[df$comercio == cm]
      qs <- as.numeric(quantile(vals, probs = c(0, 0.25, 0.5, 0.75, 1), na.rm = TRUE))
      col_hex <- unname(COLORES_COMERCIO[cm])
      list(
        x = i - 1,
        low = round(qs[1]),
        q1 = round(qs[2]),
        median = round(qs[3]),
        q3 = round(qs[4]),
        high = round(qs[5]),
        n = length(vals),
        color = col_hex,
        fillColor = paste0(col_hex, "44"),
        name = cm
      )
    })

    highchart() |>
      hc_chart(type = "boxplot") |>
      hc_title(text = "Distribución de precios por comercio (COP)", style = list(fontSize = "14px")) |>
      hc_subtitle(text = paste("Productos incluidos en corrida:", input$corrida)) |>
      hc_xAxis(categories = comercios_ord, title = list(text = "Comercio")) |>
      hc_yAxis(title = list(text = "Precio (COP)"), labels = list(format = "$ {value:,.0f}")) |>
      hc_add_series(
        name = "Precios (COP)",
        data = datos_box,
        showInLegend = FALSE,
        tooltip = list(
          headerFormat = "<b>{point.key}</b><br/>",
          pointFormat = paste0(
            "Máximo: $ {point.high:,.0f} COP<br/>",
            "Q3 (75%): $ {point.q3:,.0f} COP<br/>",
            "Mediana: <b>$ {point.median:,.0f} COP</b><br/>",
            "Q1 (25%): $ {point.q1:,.0f} COP<br/>",
            "Mínimo: $ {point.low:,.0f} COP<br/>",
            "N: {point.n} productos"
          )
        )
      )
  }) |> bindCache(rv$version, input$corrida, cache = "app")

  # 4. Grafico de libre eleccion: Ahorro potencial (%) y en COP por producto comparable
  output$graf_ahorro <- renderHighchart({
    req(input$corrida)
    df <- ahorro_reactivo()
    validate(need(nrow(df) > 0, "No hay suficientes comercios para calcular ahorro comparable."))
    pts <- lapply(seq_len(nrow(df)), function(i) {
      barato <- df$mas_barato[i]
      col <- if (barato %in% names(COLORES_COMERCIO)) unname(COLORES_COMERCIO[barato]) else "#6c757d"
      list(
        y = df$ahorro_pct[i],
        ahorro_cop = df$ahorro_cop[i],
        pmin = df$pmin[i],
        pmax = df$pmax[i],
        mas_barato = barato,
        mas_caro = df$mas_caro[i],
        color = col
      )
    })

    highchart() |>
      hc_chart(type = "bar") |>
      hc_title(text = "Ahorro al elegir el comercio más barato (%)", style = list(fontSize = "14px")) |>
      hc_subtitle(text = paste("Color = comercio más barato (gris = empate) | Corrida:", input$corrida)) |>
      hc_xAxis(categories = df$producto, title = list(text = NULL)) |>
      hc_yAxis(title = list(text = "Ahorro (%)"), labels = list(format = "{value} %")) |>
      hc_legend(enabled = FALSE) |>
      hc_add_series(name = "Ahorro (%)", data = pts) |>
      hc_tooltip(
        pointFormat = paste0(
          "Ahorro: <b>{point.y:.1f} % ($ {point.ahorro_cop:,.0f} COP)</b><br/>",
          "Más barato ({point.mas_barato}): $ {point.pmin:,.0f} COP<br/>",
          "Más caro ({point.mas_caro}): $ {point.pmax:,.0f} COP"
        )
      )
  }) |> bindCache(rv$version, input$corrida, cache = "app")

  # ---------------- Tabla de productos ----------------
  output$resumen_tabla_txt <- renderText({
    df <- datos_filtrados()
    paste0("Mostrando ", nrow(df), " productos | Corrida: ", input$corrida, " | Moneda: COP")
  })

  output$alerta_tabla_vacia <- renderUI({
    df <- datos_filtrados()
    if (nrow(df) > 0) return(NULL)
    div(
      class = "alert alert-info mb-3",
      icon("circle-info"),
      " Ningún producto coincide con los filtros actuales. Prueba ampliar el rango de precios, quitar marcas o limpiar la búsqueda."
    )
  })

  output$tabla_productos <- renderDT({
    df <- datos_filtrados()
    validate(need(nrow(df) > 0, ""))
    df_ui <- df |>
      mutate(
        subcategoria = recode(subcategoria,
                              "lagrima_artificial" = "Lágrima artificial",
                              "oftalmico" = "Oftálmico",
                              "otico" = "Ótico"),
        presentacion_txt = ifelse(is.na(presentacion), "Sin dato", presentacion),
        precio_txt = fmt_cop(precio, con_unidad = FALSE),
        unit_txt = ifelse(is.na(precio_unitario), "Sin dato",
                          paste0(fmt_cop(precio_unitario, con_unidad = FALSE), "/", contenido_unidad)),
        promo_txt = ifelse(promocion == 1,
                           paste0("Sí (antes ", fmt_cop(precio_lista, con_unidad = FALSE), ")"),
                           "No"),
        disp_txt = recode(disponibilidad,
                          "disponible" = "Disponible",
                          "agotado" = "Agotado",
                          "sin_dato" = "Sin dato"),
        fecha_txt = substr(fecha_consulta, 1, 16),
        enlace_html = ifelse(
          is.na(url) | !nzchar(url),
          "Sin enlace",
          sprintf('<a href="%s" target="_blank" rel="noopener noreferrer">Ver anuncio</a>',
                  htmlEscape(url, attribute = TRUE))
        )
      ) |>
      select(
        Comercio = comercio,
        Nombre = producto,
        Marca = marca,
        Subcategoría = subcategoria,
        Presentación = presentacion_txt,
        `Precio (COP)` = precio_txt,
        `Precio unitario` = unit_txt,
        Promoción = promo_txt,
        Disponibilidad = disp_txt,
        `Fecha consulta` = fecha_txt,
        Enlace = enlace_html
      )

    datatable(
      df_ui,
      escape = FALSE,
      rownames = FALSE,
      filter = "top",
      options = list(
        pageLength = 15,
        autoWidth = TRUE,
        language = list(
          search = "Buscar en tabla:",
          lengthMenu = "Mostrar _MENU_ registros",
          info = "Mostrando _START_ a _END_ de _TOTAL_ productos",
          paginate = list(previous = "Anterior", `next` = "Siguiente"),
          zeroRecords = "Sin resultados en la tabla"
        )
      )
    )
  })

  output$descargar_csv <- downloadHandler(
    filename = function() {
      paste0("productos_filtrados_", input$corrida, ".csv")
    },
    content = function(file) {
      write.csv(datos_filtrados(), file, row.names = FALSE, fileEncoding = "UTF-8")
    }
  )

  # ---------------- Cambios de precio ----------------
  cambios_reactivo <- reactive({
    req(input$corrida_ant, input$corrida_nue)
    cambios_precio(con, input$corrida_ant, input$corrida_nue, input$umbral_cambio)
  }) |> bindCache(rv$version, input$corrida_ant, input$corrida_nue, input$umbral_cambio, cache = "app")

  output$vb_subieron <- renderText({ sum(cambios_reactivo()$tipo == "subio") })
  output$vb_bajaron  <- renderText({ sum(cambios_reactivo()$tipo == "bajo") })
  output$vb_nuevos   <- renderText({ sum(cambios_reactivo()$tipo == "nuevo") })
  output$vb_no_obs   <- renderText({ sum(cambios_reactivo()$tipo == "dejo de observarse") })
  output$vb_grandes  <- renderText({ sum(cambios_reactivo()$variacion_grande == 1, na.rm = TRUE) })

  output$tabla_cambios <- renderDT({
    validate(need(input$corrida_ant != input$corrida_nue,
                  "Selecciona dos ejecuciones distintas para comparar cambios de precio."))
    df <- cambios_reactivo()
    if (!identical(input$filtro_tipo_cambio, "todos")) {
      df <- df[df$tipo == input$filtro_tipo_cambio, , drop = FALSE]
    }
    if (isTRUE(input$solo_var_grandes)) {
      df <- df[df$variacion_grande == 1, , drop = FALSE]
    }
    validate(need(nrow(df) > 0, "No hay cambios de precio que coincidan con el filtro seleccionado."))

    df_ui <- df |>
      mutate(
        `Precio anterior (COP)` = fmt_cop(precio_anterior, con_unidad = FALSE),
        `Precio nuevo (COP)` = fmt_cop(precio_nuevo, con_unidad = FALSE),
        `Cambio (COP)` = ifelse(is.na(cambio_cop), "N/A",
                                paste0(ifelse(cambio_cop > 0, "+", ""), fmt_cop(cambio_cop, con_unidad = FALSE))),
        `Cambio (%)` = ifelse(is.na(cambio_pct), "N/A",
                              paste0(ifelse(cambio_pct > 0, "+", ""), fmt_num(cambio_pct, 1), " %")),
        Tipo = recode(tipo,
                      "subio" = "Subió",
                      "bajo" = "Bajó",
                      "nuevo" = "Nuevo",
                      "dejo de observarse" = "Dejó de observarse",
                      "igual" = "Igual"),
        Destacado = ifelse(variacion_grande == 1, paste0("Sí (>= ", input$umbral_cambio, "%)"), "No"),
        Enlace = ifelse(is.na(url) | !nzchar(url), "Sin enlace",
                        sprintf('<a href="%s" target="_blank" rel="noopener noreferrer">Ver</a>',
                                htmlEscape(url, attribute = TRUE)))
      ) |>
      select(
        Comercio = comercio,
        Producto = producto,
        Marca = marca,
        `Precio anterior (COP)`,
        `Precio nuevo (COP)`,
        `Cambio (COP)`,
        `Cambio (%)`,
        Tipo,
        Destacado,
        Enlace,
        variacion_grande
      )

    datatable(
      df_ui,
      escape = FALSE,
      rownames = FALSE,
      options = list(
        pageLength = 15,
        columnDefs = list(list(targets = ncol(df_ui) - 1, visible = FALSE)),
        language = list(
          search = "Buscar:",
          lengthMenu = "Mostrar _MENU_",
          info = "Mostrando _START_ a _END_ de _TOTAL_",
          paginate = list(previous = "Anterior", `next` = "Siguiente")
        )
      )
    ) |>
      formatStyle(
        "variacion_grande",
        target = "row",
        backgroundColor = styleEqual(1, "#fff3cd")
      )
  })

  # ---------------- Canasta (ampliada con productos validados en 3 comercios por NLP) ----------------
  canasta_catalogo_reactivo <- reactive({
    rv$version
    catalogo_canasta_ampliada(con)
  })

  output$canasta_cantidades_ui <- renderUI({
    sel <- input$canasta_prods
    if (length(sel) == 0) {
      return(div(class = "alert alert-info mb-0", "Selecciona al menos un producto comparable para cotizar la canasta."))
    }
    prods <- canasta_catalogo_reactivo()
    lapply(sel, function(cl) {
      nom <- prods$nombre[prods$clave == cl][1]
      if (is.na(nom)) nom <- cl
      inp_id <- paste0("cant_", gsub("[^A-Za-z0-9_]", "_", cl))
      val_act <- isolate(input[[inp_id]])
      if (is.null(val_act) || is.na(val_act) || val_act < 1) val_act <- 1
      numericInput(inp_id, label = paste("Cantidad:", nom), value = val_act, min = 1, max = 20, step = 1)
    })
  })

  canasta_items <- reactive({
    sel <- input$canasta_prods
    if (length(sel) == 0) return(data.frame(clave = character(), cantidad = numeric(), stringsAsFactors = FALSE))
    cants <- vapply(sel, function(cl) {
      inp_id <- paste0("cant_", gsub("[^A-Za-z0-9_]", "_", cl))
      v <- input[[inp_id]]
      if (is.null(v) || is.na(v) || v < 1) 1 else as.numeric(v)
    }, numeric(1))
    data.frame(clave = as.character(sel), cantidad = cants, stringsAsFactors = FALSE)
  })

  canasta_res <- reactive({
    req(input$corrida_canasta)
    items <- canasta_items()
    if (nrow(items) == 0) return(NULL)
    resultado_canasta_ampliada(con, items, input$corrida_canasta)
  })

  output$vb_canasta_min <- renderText({
    r <- canasta_res()
    if (is.null(r)) return("Selecciona productos")
    fmt_cop(r$costo_minimo)
  })
  output$vb_canasta_unico <- renderText({
    r <- canasta_res()
    if (is.null(r)) return("Selecciona productos")
    if (is.na(r$mejor_comercio_unico)) "Ninguno completo" else fmt_cop(r$mejor_comercio_unico)
  })
  output$vb_canasta_ahorro <- renderText({
    r <- canasta_res()
    if (is.null(r) || is.na(r$ahorro_cop)) return("Sin ahorro calculable")
    pct <- if (!is.na(r$mejor_comercio_unico) && r$mejor_comercio_unico > 0) {
      100 * r$ahorro_cop / r$mejor_comercio_unico
    } else NA_real_
    paste0(fmt_cop(r$ahorro_cop), " (", fmt_num(pct, 1), " %)")
  })

  output$canasta_faltantes_ui <- renderUI({
    r <- canasta_res()
    if (is.null(r) || nrow(r$faltantes) == 0) return(NULL)
    por_c <- split(r$faltantes$producto_faltante, r$faltantes$comercio)
    msgs <- lapply(names(por_c), function(cm) {
      tags$li(strong(cm), ": falta ", paste(por_c[[cm]], collapse = ", "))
    })
    div(
      class = "alert alert-danger",
      strong("Comercios con canasta incompleta (no se muestra total parcial):"),
      tags$ul(class = "mb-0 mt-1", msgs)
    )
  })

  output$tabla_canasta_comercios <- renderTable({
    r <- canasta_res()
    validate(need(!is.null(r), "Agrega al menos un producto comparable a la canasta."))
    r$por_comercio |>
      mutate(
        Cobertura = sprintf("%d / %d productos", tiene, necesarios),
        `Total canasta (COP)` = ifelse(is.na(total), "Incompleta (faltan productos)", fmt_cop(total))
      ) |>
      select(Comercio = comercio, Cobertura, `Total canasta (COP)`)
  }, striped = TRUE, hover = TRUE, width = "100%")

  output$tabla_canasta_minimo <- renderTable({
    r <- canasta_res()
    validate(need(!is.null(r), "Agrega al menos un producto comparable a la canasta."))
    r$minimo |>
      mutate(
        Cantidad = as.integer(cantidad),
        `Precio mínimo (COP)` = fmt_cop(precio_minimo),
        `Subtotal (COP)` = fmt_cop(subtotal)
      ) |>
      select(
        Producto = producto,
        Cantidad,
        `Comercio más barato` = comercio_mas_barato,
        `Precio mínimo (COP)`,
        `Subtotal (COP)`
      )
  }, striped = TRUE, hover = TRUE, width = "100%")

  # ---------------- Actualizacion y estado ----------------
  output$resultado_actualizacion_ui <- renderUI({
    res <- rv$ultimo_msg
    if (is.null(res)) return(NULL)
    if (!isTRUE(res$ok)) {
      return(div(
        class = "alert alert-danger",
        icon("circle-xmark"),
        strong(" Error durante la actualización: "), res$error,
        br(), "Puedes usar el modo sin conexión con las copias guardadas en ", code("raw/"), "."
      ))
    }
    df <- res$resumen
    fallidas <- df[df$estado == "fallida", , drop = FALSE]
    ya_proc <- df[df$estado == "ya procesada", , drop = FALSE]
    aviso_extra <- if (nrow(fallidas) > 0) {
      div(class = "alert alert-warning mt-2 mb-0",
          icon("triangle-exclamation"),
          sprintf(" %d comercio(s) fallaron (%s). Revisa el motivo en la tabla de estado inferior; puedes reprocesar desde raw/ en modo sin conexión.",
                  nrow(fallidas), paste(fallidas$comercio, collapse = ", ")))
    } else if (nrow(ya_proc) == nrow(df)) {
      div(class = "alert alert-info mt-2 mb-0",
          icon("circle-info"),
          " Esta fecha de raw/ ya se encontraba procesada en la base; no se duplicaron observaciones.")
    } else {
      NULL
    }
    card(
      card_header(
        paste0("Resultado de la actualización (",
               if (identical(res$modo, "offline")) paste("sin conexión:", res$fecha_dir) else "en línea",
               ")")
      ),
      card_body(
        tableOutput("tabla_res_tarea"),
        aviso_extra
      )
    )
  })

  output$tabla_res_tarea <- renderTable({
    res <- rv$ultimo_msg
    req(res, isTRUE(res$ok))
    res$resumen
  }, striped = TRUE, hover = TRUE, width = "100%")

  output$tabla_resumen_act <- renderTable({
    rv$version
    df <- resumen_actualizacion(con)
    validate(need(nrow(df) > 0, "Se requieren al menos dos corridas para calcular el resumen de cambios."))
    df |>
      rename(
        Comercio = comercio,
        `Productos recolectados` = recolectados,
        `Productos nuevos` = nuevos,
        `Con cambio de precio` = cambio_precio,
        `No observados` = no_observados
      )
  }, striped = TRUE, hover = TRUE, width = "100%")

  output$tabla_ultima_ejecucion <- renderTable({
    rv$version
    ue <- ultima_ejecucion(con)
    validate(need(nrow(ue) > 0, "No hay ejecuciones registradas."))
    ue |>
      mutate(
        `Fecha inicio` = substr(inicio, 1, 19),
        `Total sitio` = ifelse(is.na(total_sitio), "Sin dato", as.character(total_sitio)),
        Detalle = limpiar_ansi(detalle)
      ) |>
      select(
        Comercio = comercio,
        `Fecha inicio`,
        Estado = estado,
        Extraídos = n_registros,
        `Total sitio`,
        Detalle
      )
  }, striped = TRUE, hover = TRUE, width = "100%")

  # ============================================================================
  # SERVIDOR TALLER 4: BUSCADOR INTELIGENTE, EMPAREJAMIENTO Y TEMAS (NLP)
  # ============================================================================

  # ---------------- 1) Buscador en lenguaje natural ----------------
  observeEvent(input$q_ej_1,     { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "systane ultra gotas 10 ml") })
  observeEvent(input$q_ej_2,     { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "lagrimas sin preservantes") })
  observeEvent(input$q_ej_3,     { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "sistan balanse 10 ml") })
  observeEvent(input$q_ej_4,     { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "gotas para oido") })
  observeEvent(input$q_ej_5,     { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "shampoo anticaspa 400 ml") })
  observeEvent(input$q_ej_clear, { rv$usar_original_nlp <- FALSE; updateTextInput(session, "q_nlp", value = "") })

  observeEvent(input$q_nlp, {
    rv$usar_original_nlp <- FALSE
  }, ignoreInit = TRUE)

  observeEvent(input$btn_usar_original, {
    rv$usar_original_nlp <- !isTRUE(rv$usar_original_nlp)
  })

  # Base filtrada segun controles del panel lateral (comercio, subcat, marca, tema, precio, promo, comparable)
  anuncios_filtrados_nlp <- reactive({
    req(input$corrida)
    pmin_val <- if (!is.null(input$precio) && length(input$precio) == 2) input$precio[1] else NULL
    pmax_val <- if (!is.null(input$precio) && length(input$precio) == 2) input$precio[2] else NULL
    anuncios_enriquecidos_nlp(
      con              = con,
      corrida          = input$corrida,
      comercios        = input$comercios,
      subcategorias    = input$subcategorias,
      marcas           = input$marcas,
      pmin             = pmin_val,
      pmax             = pmax_val,
      solo_promo       = isTRUE(input$solo_promo),
      solo_comparables = isTRUE(input$solo_comp),
      temas            = input$temas_nlp
    )
  }) |> bindCache(
    rv$version, input$corrida, input$comercios, input$subcategorias, input$marcas,
    input$temas_nlp, input$precio, input$solo_promo, input$solo_comp,
    cache = "app"
  )

  # Funcion auxiliar: ejecuta busqueda precalculada y combina con filtros del sidebar
  ejecutar_busqueda_filtrada <- function(q, est, topk, usar_corr, df_filt, obj_nlp) {
    if (is.null(obj_nlp) || is.null(obj_nlp$indice)) {
      return(list(df = tibble(), corr = list(hubo_correccion = FALSE), tiempo_ms = 0,
                  mensaje = "No se encontró el archivo objetos_nlp.rds. Ejecuta reconstruir_nlp.R."))
    }
    # Recuperar hasta 217 candidatos para no perder resultados tras aplicar filtros del sidebar
    res <- buscar_anuncios(
      consulta        = q,
      indice          = obj_nlp$indice,
      estrategia      = est,
      top_k           = length(obj_nlp$indice$anuncio_ids),
      usar_correccion = usar_corr
    )
    if (nrow(res$resultados) == 0) {
      return(list(df = tibble(), corr = res$correccion, tiempo_ms = res$tiempo_ms, mensaje = res$mensaje))
    }
    # Cruzar con anuncios filtrados por el panel lateral (conservando el orden de relevancia)
    joined <- res$resultados |>
      inner_join(df_filt, by = "anuncio_id") |>
      arrange(posicion)
    if (nrow(joined) == 0) {
      return(list(
        df = tibble(),
        corr = res$correccion,
        tiempo_ms = res$tiempo_ms,
        mensaje = "Se encontraron coincidencias textuales, pero los filtros activos del panel lateral excluyeron todos los resultados. Prueba limpiar los filtros."
      ))
    }
    if (nrow(joined) > topk) joined <- joined[seq_len(topk), , drop = FALSE]
    joined$posicion <- seq_len(nrow(joined))
    list(df = joined, corr = res$correccion, tiempo_ms = res$tiempo_ms, mensaje = NULL)
  }

  busqueda_nlp_react <- reactive({
    q <- trimws(input$q_nlp %||% "")
    topk <- as.integer(input$topk_nlp %||% 10L)
    usar_corr <- !isTRUE(rv$usar_original_nlp)
    df_filt <- anuncios_filtrados_nlp()
    est <- input$est_nlp %||% "hibrida"

    if (identical(est, "comparar")) {
      list(
        modo = "comparar",
        hibrida      = ejecutar_busqueda_filtrada(q, "hibrida",      topk, usar_corr, df_filt, rv$nlp),
        bm25         = ejecutar_busqueda_filtrada(q, "bm25",         topk, usar_corr, df_filt, rv$nlp),
        tfidf_coseno = ejecutar_busqueda_filtrada(q, "tfidf_coseno", topk, usar_corr, df_filt, rv$nlp)
      )
    } else {
      out <- ejecutar_busqueda_filtrada(q, est, topk, usar_corr, df_filt, rv$nlp)
      out$modo <- "unica"
      out$estrategia <- est
      out
    }
  })

  output$banner_buscador_nlp <- renderUI({
    q <- trimws(input$q_nlp %||% "")
    if (!nzchar(q)) return(NULL)
    b <- busqueda_nlp_react()
    ref <- if (identical(b$modo, "comparar")) b$hibrida else b

    # Verificar si habria correccion disponible aunque el usuario haya pulsado "Buscar texto original"
    corr_info <- if (!is.null(rv$nlp) && !is.null(rv$nlp$indice)) {
      corregir_consulta(q, rv$nlp$indice$vocab_u, rv$nlp$indice$vocab_freq)
    } else {
      list(hubo_correccion = FALSE)
    }

    corr_banner <- if (isTRUE(corr_info$hubo_correccion)) {
      if (!isTRUE(rv$usar_original_nlp)) {
        div(
          class = "alert alert-info d-flex justify-content-between align-items-center flex-wrap gap-2 py-2 mt-2 mb-0",
          span(
            icon("wand-magic-sparkles"),
            strong(" Se buscó: "), tags$em(corr_info$corregida),
            " (corregido automáticamente desde ", tags$code(corr_info$original), ")."
          ),
          actionButton("btn_usar_original", "Buscar texto original", class = "btn-outline-primary btn-sm")
        )
      } else {
        div(
          class = "alert alert-secondary d-flex justify-content-between align-items-center flex-wrap gap-2 py-2 mt-2 mb-0",
          span(
            icon("font"),
            strong(" Buscando texto original: "), tags$code(corr_info$original),
            " (sugerencia disponible: ", tags$em(corr_info$corregida), ")."
          ),
          actionButton("btn_usar_original", "Usar consulta corregida", class = "btn-outline-secondary btn-sm")
        )
      }
    } else NULL

    tiempo_txt <- if (identical(b$modo, "comparar")) {
      sprintf("Tiempos de respuesta — Híbrida: %.1f ms | BM25: %.1f ms | TF-IDF: %.1f ms",
              b$hibrida$tiempo_ms, b$bm25$tiempo_ms, b$tfidf_coseno$tiempo_ms)
    } else {
      sprintf("Tiempo de respuesta: %.1f ms | %d resultado(s) mostrados | Corrida: %s",
              ref$tiempo_ms, nrow(ref$df), input$corrida)
    }

    tagList(
      corr_banner,
      div(class = "small text-muted mt-2", icon("stopwatch"), " ", tiempo_txt)
    )
  })

  # Destacar el precio por unidad de contenido mas barato SIN mezclar unidades distintas (mL vs g vs unidad)
  output$destacado_barato_nlp <- renderUI({
    q <- trimws(input$q_nlp %||% "")
    if (!nzchar(q)) return(NULL)
    b <- busqueda_nlp_react()
    df <- if (identical(b$modo, "comparar")) b$hibrida$df else b$df
    if (nrow(df) == 0) return(NULL)

    df_u <- df |> filter(!is.na(precio_unitario_ef), !is.na(cont_unidad), nzchar(cont_unidad))
    if (nrow(df_u) == 0) return(NULL)

    unidades <- unique(df_u$cont_unidad)
    bloques <- lapply(unidades, function(u) {
      sub <- df_u |> filter(cont_unidad == u) |> arrange(precio_unitario_ef, precio)
      top1 <- sub[1, , drop = FALSE]
      tags$li(
        class = "mb-1",
        span(class = "badge text-bg-success me-2", paste0("Menor precio por ", u)),
        strong(top1$nombre_original), " en ",
        strong(top1$comercio), ": ",
        strong(paste0(fmt_cop(top1$precio_unitario_ef, con_unidad = FALSE), " COP/", u)),
        sprintf(" (Total: %s | Contenido: %s %s)",
                fmt_cop(top1$precio), fmt_num(top1$cont_valor, 1), u),
        if (!is.na(top1$url) && nzchar(top1$url)) {
          tags$a(href = top1$url, target = "_blank", rel = "noopener noreferrer",
                 class = "ms-2", "Ver anuncio")
        }
      )
    })

    div(
      class = "alert alert-success border-success py-2 mb-3",
      div(
        class = "fw-semibold mb-1",
        icon("award"),
        " Mejor precio por unidad de contenido entre los resultados devueltos ",
        span(class = "fw-normal small", "(evaluado por separado para cada unidad sin mezclar mL, g ni unidades):")
      ),
      tags$ul(class = "mb-0 ps-3", bloques)
    )
  })

  formatear_dt_buscador <- function(df, compacto = FALSE) {
    df_ui <- df |>
      mutate(
        marca_var = paste0(
          ifelse(is.na(marca_extraida), marca, marca_extraida),
          ifelse(!is.na(variante_extraida) & variante_extraida != "estandar",
                 paste0(" (", variante_extraida, ")"), "")
        ),
        cont_txt = ifelse(!is.na(cont_valor) & !is.na(cont_unidad),
                          paste0(fmt_num(cont_valor, 1), " ", cont_unidad),
                          ifelse(is.na(presentacion), "Sin dato", presentacion)),
        precio_txt = fmt_cop(precio, con_unidad = FALSE),
        unit_txt   = ifelse(is.na(precio_unitario_ef) | is.na(cont_unidad),
                            "Sin dato",
                            paste0(fmt_cop(precio_unitario_ef, con_unidad = FALSE), "/", cont_unidad)),
        fecha_txt  = substr(fecha_consulta, 1, 16),
        enlace_html = ifelse(
          is.na(url) | !nzchar(url), "Sin enlace",
          sprintf('<a href="%s" target="_blank" rel="noopener noreferrer">Ver</a>',
                  htmlEscape(url, attribute = TRUE))
        )
      )

    if (isTRUE(compacto)) {
      df_sel <- df_ui |>
        select(`#` = posicion, Score = puntaje, Comercio = comercio,
               Anuncio = nombre_original, `Precio (COP)` = precio_txt,
               `Precio unit.` = unit_txt, Link = enlace_html)
      return(datatable(df_sel, escape = FALSE, rownames = FALSE,
                       options = list(dom = "t", pageLength = 20, ordering = FALSE)))
    }

    df_sel <- df_ui |>
      select(
        `#` = posicion,
        Puntaje = puntaje,
        Comercio = comercio,
        Anuncio = nombre_original,
        `Marca / Variante (NLP)` = marca_var,
        Contenido = cont_txt,
        `Último precio (COP)` = precio_txt,
        `Precio unitario` = unit_txt,
        `Fecha precio` = fecha_txt,
        Enlace = enlace_html
      )
    datatable(
      df_sel, escape = FALSE, rownames = FALSE,
      options = list(
        pageLength = 10,
        ordering = FALSE,
        scrollX = TRUE,
        language = list(
          search = "Filtrar resultados:",
          info = "Mostrando _START_ a _END_ de _TOTAL_ resultados",
          zeroRecords = "Sin resultados"
        )
      )
    )
  }

  output$resultados_buscador_ui <- renderUI({
    q <- trimws(input$q_nlp %||% "")
    if (!nzchar(q)) {
      return(div(
        class = "alert alert-light border",
        icon("magnifying-glass"),
        " Escribe una consulta en lenguaje natural arriba (o haz clic en una de las consultas rápidas) para comparar precios por relevancia y precio unitario."
      ))
    }
    b <- busqueda_nlp_react()
    if (identical(b$modo, "unica")) {
      if (nrow(b$df) == 0) {
        return(div(class = "alert alert-warning", icon("circle-exclamation"), " ", b$mensaje))
      }
      return(card(
        card_header(paste0("Resultados ordenados por relevancia (", b$estrategia, ")")),
        card_body(DTOutput("tabla_buscador_nlp"))
      ))
    }

    # Modo comparacion lado a lado de las 3 estrategias
    layout_columns(
      col_widths = c(4, 4, 4),
      card(
        card_header(sprintf("Híbrida (%.1f ms | %d res.)", b$hibrida$tiempo_ms, nrow(b$hibrida$df))),
        card_body(if (nrow(b$hibrida$df) == 0) div(class = "alert alert-warning mb-0", b$hibrida$mensaje) else DTOutput("tabla_cmp_hibrida"))
      ),
      card(
        card_header(sprintf("BM25 Okapi (%.1f ms | %d res.)", b$bm25$tiempo_ms, nrow(b$bm25$df))),
        card_body(if (nrow(b$bm25$df) == 0) div(class = "alert alert-warning mb-0", b$bm25$mensaje) else DTOutput("tabla_cmp_bm25"))
      ),
      card(
        card_header(sprintf("TF-IDF coseno (%.1f ms | %d res.)", b$tfidf_coseno$tiempo_ms, nrow(b$tfidf_coseno$df))),
        card_body(if (nrow(b$tfidf_coseno$df) == 0) div(class = "alert alert-warning mb-0", b$tfidf_coseno$mensaje) else DTOutput("tabla_cmp_tfidf"))
      )
    )
  })

  output$tabla_buscador_nlp <- renderDT({
    b <- busqueda_nlp_react()
    req(identical(b$modo, "unica"), nrow(b$df) > 0)
    formatear_dt_buscador(b$df, compacto = FALSE)
  })
  output$tabla_cmp_hibrida <- renderDT({
    b <- busqueda_nlp_react()
    req(identical(b$modo, "comparar"), nrow(b$hibrida$df) > 0)
    formatear_dt_buscador(b$hibrida$df, compacto = TRUE)
  })
  output$tabla_cmp_bm25 <- renderDT({
    b <- busqueda_nlp_react()
    req(identical(b$modo, "comparar"), nrow(b$bm25$df) > 0)
    formatear_dt_buscador(b$bm25$df, compacto = TRUE)
  })
  output$tabla_cmp_tfidf <- renderDT({
    b <- busqueda_nlp_react()
    req(identical(b$modo, "comparar"), nrow(b$tfidf_coseno$df) > 0)
    formatear_dt_buscador(b$tfidf_coseno$df, compacto = TRUE)
  })

  # ---------------- 2) Emparejamiento automatico entre comercios ----------------
  grupos_emp_react <- reactive({
    req(input$corrida)
    rv$version
    resumen_grupos_emparejados(con, input$corrida)
  })

  output$vb_emp_pares <- renderText({
    rv$version
    if (!tiene_tablas_nlp(con)) return("0")
    n_p <- DBI::dbGetQuery(con, "SELECT COUNT(*) AS n FROM emparejamientos_auto WHERE estado != 'rechazada'")$n
    paste(n_p, "pares")
  })

  output$vb_emp_3com <- renderText({
    g <- grupos_emp_react()
    if (nrow(g) == 0) return("12")
    n_nuevos3 <- sum(g$n_comercios == 3 & g$estado_grupo == "validado" & g$ya_en_taller2 == 0)
    paste0(12 + n_nuevos3, " (+", n_nuevos3, " nuevos)")
  })

  output$vb_emp_prec <- renderText({
    rv$version
    if (!tiene_tablas_nlp(con)) return("N/D")
    df_n <- DBI::dbGetQuery(con, "SELECT estado FROM emparejamientos_auto WHERE en_ref_t2 = 0")
    n_rev <- sum(df_n$estado %in% c("validada", "rechazada"))
    if (n_rev == 0) return("Pendiente")
    sprintf("%.1f%% (%d/%d)", 100 * sum(df_n$estado == "validada") / n_rev,
            sum(df_n$estado == "validada"), n_rev)
  })

  output$ficha_anuncio_emp <- renderUI({
    req(input$anuncio_emp, input$corrida)
    aid <- as.integer(input$anuncio_emp)
    df <- DBI::dbGetQuery(con, "
      SELECT a.id, c.nombre AS comercio, a.nombre_original, a.presentacion, a.url,
             p.precio, COALESCE(a.contenido_valor, at.contenido_valor_txt) AS cont_valor,
             COALESCE(a.contenido_unidad, at.contenido_unidad_txt) AS cont_unidad,
             at.marca_extraida, at.variante_extraida
      FROM anuncios a
      JOIN comercios c                 ON c.id = a.comercio_id
      LEFT JOIN atributos_texto at     ON at.anuncio_id = a.id
      LEFT JOIN v_precio_por_corrida p ON p.anuncio_id = a.id AND p.corrida = ?
      WHERE a.id = ?", params = list(input$corrida, aid))
    if (nrow(df) == 0) return(NULL)
    div(
      class = "alert alert-light border py-2 mb-3 small",
      strong("Anuncio seleccionado: "), df$nombre_original[1], " (", strong(df$comercio[1]), ") | ",
      strong("Precio: "), fmt_cop(df$precio[1]), " | ",
      strong("Atributos extraídos (NLP): "),
      sprintf("Marca=%s, Variante=%s, Contenido=%s %s",
              df$marca_extraida[1] %||% "N/D",
              df$variante_extraida[1] %||% "N/D",
              ifelse(is.na(df$cont_valor[1]), "N/D", fmt_num(df$cont_valor[1], 1)),
              df$cont_unidad[1] %||% "")
    )
  })

  output$tabla_equivalentes_emp <- renderDT({
    req(input$anuncio_emp, input$corrida)
    eq <- equivalentes_emparejamiento(con, as.integer(input$anuncio_emp), input$corrida)
    validate(need(nrow(eq) > 0, "Este anuncio no tiene equivalentes detectados en otros comercios sobre el umbral 0,30."))
    eq_ui <- eq |>
      mutate(
        Estado = recode(estado, "validada" = "Validada", "propuesta" = "Propuesta", "rechazada" = "Rechazada"),
        Origen = ifelse(en_ref_t2 == 1, "Ref. Taller 2", "Descubierto NLP"),
        `Precio (COP)` = fmt_cop(precio, con_unidad = FALSE),
        `Precio unitario` = ifelse(is.na(precio_unitario_ef) | is.na(cont_unidad), "Sin dato",
                                   paste0(fmt_cop(precio_unitario_ef, con_unidad = FALSE), "/", cont_unidad)),
        Enlace = ifelse(is.na(url) | !nzchar(url), "Sin enlace",
                        sprintf('<a href="%s" target="_blank" rel="noopener noreferrer">Ver anuncio</a>',
                                htmlEscape(url, attribute = TRUE)))
      ) |>
      select(
        Comercio = comercio,
        `Anuncio equivalente` = nombre_original,
        `Puntaje similitud` = puntaje,
        Estado,
        Origen,
        `Precio (COP)`,
        `Precio unitario`,
        `Observación` = notas_revision,
        Enlace
      )
    datatable(eq_ui, escape = FALSE, rownames = FALSE,
              options = list(dom = "t", pageLength = 15, ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_grupos_emp <- renderDT({
    g <- grupos_emp_react()
    validate(need(nrow(g) > 0, "No hay grupos emparejados en la base."))
    flt <- input$filtro_grupos_emp %||% "todos"
    if (flt == "nuevos3") g <- g |> filter(ya_en_taller2 == 0, n_comercios == 3)
    if (flt == "nuevos2") g <- g |> filter(ya_en_taller2 == 0, n_comercios == 2)
    if (flt == "ref_t2")  g <- g |> filter(ya_en_taller2 == 1)
    validate(need(nrow(g) > 0, "No hay grupos que coincidan con este filtro."))

    g_ui <- g |>
      mutate(
        Contenido = ifelse(!is.na(contenido_val) & !is.na(contenido_uni),
                           paste0(fmt_num(contenido_val, 1), " ", contenido_uni), "Sin dato"),
        Origen = ifelse(ya_en_taller2 == 1, "Referencia Taller 2", "Nuevo (Taller 4 NLP)"),
        Estado = ifelse(estado_grupo == "validado", "Validado", "Propuesta"),
        `En Canasta` = ifelse(n_comercios == 3 & estado_grupo == "validado", "Sí", "No (2 comercios)"),
        `Precio mín. (COP)` = fmt_cop(precio_min, con_unidad = FALSE),
        `Precio máx. (COP)` = fmt_cop(precio_max, con_unidad = FALSE),
        `Ahorro máx. (%)` = ifelse(is.na(ahorro_pct), "N/D", paste0(fmt_num(ahorro_pct, 1), " %"))
      ) |>
      select(
        `Producto emparejado` = nombre_grupo,
        Marca = marca,
        Variante = variante,
        Contenido,
        Comercios = n_comercios,
        Origen,
        Estado,
        `En Canasta`,
        `Precio mín. (COP)`,
        `Precio máx. (COP)`,
        `Ahorro máx. (%)`
      )
    datatable(g_ui, rownames = FALSE, options = list(pageLength = 15, autoWidth = TRUE, scrollX = TRUE))
  })

  # ---------------- 3) Temas descubiertos (NLP) ----------------
  temas_react <- reactive({
    req(input$corrida)
    rv$version
    resumen_temas_comercio(con, input$corrida)
  })

  output$graf_temas_comercio <- renderHighchart({
    t_obj <- temas_react()
    pc <- t_obj$por_comercio
    validate(need(nrow(pc) > 0, "No hay temas descubiertos en la base."))
    res_ord <- t_obj$resumen |> arrange(desc(n_anuncios))
    temas_ord <- res_ord$tema_nombre
    etiq_cortas <- etiqueta_tema_corta(temas_ord)

    hc <- highchart() |>
      hc_chart(type = "bar", spacingTop = 14, spacingBottom = 16, marginLeft = 215) |>
      hc_title(text = "Distribución de anuncios por tema descubierto y comercio",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = "Apilado por comercio | Pasa el cursor sobre cada barra para ver el detalle completo",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = etiq_cortas, title = list(text = NULL),
               labels = list(style = list(fontSize = "12px", fontWeight = "500"))) |>
      hc_yAxis(title = list(text = "Número de anuncios incluidos"),
               allowDecimals = FALSE,
               stackLabels = list(enabled = TRUE, style = list(fontWeight = "bold", color = "#374151"))) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_plotOptions(series = list(
        stacking = "normal",
        borderWidth = 0,
        pointPadding = 0.12,
        dataLabels = list(enabled = TRUE, format = "{y}", style = list(textOutline = "none", fontSize = "11px"))
      )) |>
      hc_tooltip(
        shared = TRUE,
        headerFormat = "<b>{point.key}</b><br/>",
        pointFormat = "<span style='color:{series.color}'>●</span> {series.name}: <b>{point.y} anuncios</b><br/>"
      )

    for (com in names(COLORES_COMERCIO)) {
      sub <- pc |> filter(comercio == com)
      vals <- vapply(temas_ord, function(tn) {
        idx <- which(sub$tema_nombre == tn)
        if (length(idx)) as.integer(sub$n_anuncios[idx[1]]) else 0L
      }, integer(1))
      hc <- hc |> hc_add_series(name = com, data = unname(vals), color = unname(COLORES_COMERCIO[com]))
    }
    hc
  })

  output$graf_temas_precio <- renderHighchart({
    res <- temas_react()$resumen
    validate(need(nrow(res) > 0, "No hay datos de precios por tema."))
    res <- res |> arrange(desc(mediana_precio))
    etiq_cortas <- etiqueta_tema_corta(res$tema_nombre)
    pts <- lapply(seq_len(nrow(res)), function(i) {
      list(
        y = res$mediana_precio[i],
        nombre_full = res$tema_nombre[i],
        terminos = res$terminos_top[i],
        min_p = res$min_precio[i],
        max_p = res$max_precio[i],
        n = res$n_anuncios[i]
      )
    })
    highchart() |>
      hc_chart(type = "bar", spacingTop = 14, spacingBottom = 16, marginLeft = 215) |>
      hc_title(text = "Precio típico (mediana COP) por tema descubierto (NLP)",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = paste("Corrida:", input$corrida, "| Ordenado de mayor a menor mediana"),
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = etiq_cortas, title = list(text = NULL),
               labels = list(style = list(fontSize = "12px", fontWeight = "500"))) |>
      hc_yAxis(title = list(text = "Mediana de precio (COP)"),
               labels = list(format = "$ {value:,.0f}")) |>
      hc_legend(enabled = FALSE) |>
      hc_plotOptions(bar = list(
        borderRadius = 3,
        pointPadding = 0.14,
        dataLabels = list(enabled = TRUE, format = "$ {point.y:,.0f}", style = list(fontWeight = "600", fontSize = "11px"))
      )) |>
      hc_add_series(name = "Mediana (COP)", data = pts, color = "#1b9e77") |>
      hc_tooltip(
        headerFormat = "<b>{point.nombre_full}</b><br/>",
        pointFormat = paste0(
          "Mediana: <b>$ {point.y:,.0f} COP</b><br/>",
          "Rango: $ {point.min_p:,.0f} – $ {point.max_p:,.0f} COP<br/>",
          "Anuncios en tema: {point.n}<br/>",
          "<span style='font-size:10px;color:#666'>Términos: {point.terminos}</span>"
        )
      )
  })

  output$tabla_temas_resumen <- renderDT({
    res <- temas_react()$resumen
    validate(need(nrow(res) > 0, "Sin datos de temas."))
    ej_df <- if (nrow(EVAL_TEMAS_INFO) > 0 && "ejemplos" %in% names(EVAL_TEMAS_INFO)) {
      EVAL_TEMAS_INFO |> select(tema_id, ejemplos)
    } else if (tiene_tablas_nlp(con)) {
      DBI::dbGetQuery(con, "SELECT tema_id, ejemplos FROM temas_resumen")
    } else {
      tibble(tema_id = integer(), ejemplos = character())
    }
    df_ui <- res |>
      left_join(ej_df, by = "tema_id") |>
      mutate(
        `Mediana (COP)` = fmt_cop(mediana_precio, con_unidad = FALSE),
        `Rango (COP)`   = paste0(fmt_cop(min_precio, con_unidad = FALSE), " – ", fmt_cop(max_precio, con_unidad = FALSE)),
        `Ejemplos representativos` = ifelse(is.na(ejemplos), "Ver explorador inferior", ejemplos)
      ) |>
      select(
        Tema = tema_nombre,
        Anuncios = n_anuncios,
        `Silueta media` = silueta_tema,
        `Términos representativos` = terminos_top,
        `Ejemplos representativos`,
        `Mediana (COP)`,
        `Rango (COP)`
      )
    datatable(df_ui, rownames = FALSE, options = list(dom = "t", pageLength = 10, ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_anuncios_tema <- renderDT({
    req(input$tema_detalle)
    det <- temas_react()$detalle |>
      filter(tema_nombre == input$tema_detalle) |>
      mutate(
        `Subcategoría comercio` = recode(subcategoria,
                                         "lagrima_artificial" = "Lágrima artificial",
                                         "oftalmico" = "Oftálmico",
                                         "otico" = "Ótico",
                                         .default = "Sin subcategoría"),
        `Categoría sitio` = ifelse(is.na(categoria_sitio), "Sin dato", categoria_sitio),
        `Precio (COP)` = fmt_cop(precio, con_unidad = FALSE)
      ) |>
      select(
        Comercio = comercio,
        Anuncio = nombre_original,
        `Subcategoría comercio`,
        `Categoría sitio`,
        `Precio (COP)`
      )
    validate(need(nrow(det) > 0, "Sin anuncios para el tema seleccionado."))
    datatable(det, rownames = FALSE, options = list(pageLength = 10, autoWidth = TRUE, scrollX = TRUE))
  })

  # ---------------- 4) Evaluacion del buscador y extraccion de atributos ----------------
  output$tabla_metodos_buscador <- renderDT({
    met_df <- tibble(
      Estrategia = c(
        "1. TF-IDF coseno (palabras + bigramas)",
        "2. Okapi BM25 (unigramas)",
        "3. Híbrida (BM25 + char n-grams + atributos)"
      ),
      `Representación dispersa` = c(
        "Matriz dgCMatrix 217 × 1.158 (unigramas + bigramas de palabras)",
        "Matriz dgCMatrix 217 × 366 (frecuencias TF de unigramas)",
        "BM25 (217 × 366) + TF-IDF n-gramas de caracteres 3–5 (217 × 3.845) + atributos NLP"
      ),
      `Mecanismo de ponderación` = c(
        "TF sublineal (1 + log TF) × IDF suavizado con similitud coseno L2 (espacio vectorial)",
        "Modelo probabilístico BM25 (k1 = 1,5, b = 0,75) con normalización por longitud de título (dl / avgdl)",
        "0,55·BM25 (con sinónimos controlados del dominio) + 0,25·coseno char + bonificación marca/contenido/variante"
      ),
      `Fortaleza / Debilidad principal` = c(
        "Captura bigramas exactos ('systane_ultra'), pero falla ante sinónimos y colisiona en números ('400').",
        "Equilibra títulos largos (Farmatodo) vs cortos (Colsubsidio/Pasteur), pero depende de coincidencia léxica exacta.",
        "Lidera en P@5 (0,733), MRR@5 (0,926) y nDCG@5 (0,944); único con 0 falsos positivos fuera de categoría."
      )
    )
    datatable(met_df, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$graf_eval_buscador <- renderHighchart({
    validate(need(nrow(EVAL_BUSCADOR_RES) > 0, "No se encontró el resumen de evaluación del buscador."))
    est_labels <- c("hibrida" = "Híbrida", "tfidf_coseno" = "TF-IDF coseno", "bm25" = "BM25")
    est_cols   <- c("hibrida" = "#1b9e77", "tfidf_coseno" = "#d95f02", "bm25" = "#7570b3")
    metricas   <- c("Precision@5", "MRR@5", "nDCG@5")

    hc <- highchart() |>
      hc_chart(type = "column", spacingTop = 14, spacingBottom = 16) |>
      hc_title(text = "Comparación global de estrategias (9 consultas en categoría, @5)",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = "La estrategia Híbrida lidera en las 3 métricas y logra 0 falsos positivos fuera de categoría",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = metricas, title = list(text = NULL)) |>
      hc_yAxis(title = list(text = "Puntaje promedio (0 a 1)"), min = 0, max = 1.05) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_plotOptions(column = list(
        borderRadius = 3,
        dataLabels = list(enabled = TRUE, format = "{y:.3f}", style = list(fontSize = "11px", fontWeight = "600"))
      )) |>
      hc_tooltip(shared = TRUE, valueDecimals = 3)

    for (est in c("hibrida", "tfidf_coseno", "bm25")) {
      sub <- EVAL_BUSCADOR_RES |> filter(estrategia == est)
      if (nrow(sub) == 0) next
      vals <- c(sub$Precision_at_5[1], sub$MRR_at_5[1], sub$nDCG_at_5[1])
      hc <- hc |> hc_add_series(name = unname(est_labels[est]), data = round(vals, 4), color = unname(est_cols[est]))
    }
    hc
  })

  output$graf_eval_buscador_q <- renderHighchart({
    validate(need(nrow(EVAL_BUSCADOR_Q) > 0, "No se encontró el detalle por consulta."))
    qs <- EVAL_BUSCADOR_Q |>
      group_by(consulta) |>
      summarise(m = mean(precision_at_k), .groups = "drop") |>
      arrange(desc(m)) |>
      pull(consulta)
    est_labels <- c("hibrida" = "Híbrida", "tfidf_coseno" = "TF-IDF coseno", "bm25" = "BM25")
    est_cols   <- c("hibrida" = "#1b9e77", "tfidf_coseno" = "#d95f02", "bm25" = "#7570b3")

    hc <- highchart() |>
      hc_chart(type = "bar", spacingTop = 14, spacingBottom = 16, marginLeft = 200) |>
      hc_title(text = "Precision@5 por consulta y estrategia",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = "Mayor ventaja de Híbrida en sinónimos ('sin preservantes', 'gotas para oido') y presentaciones 2x1",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = qs, title = list(text = NULL), labels = list(style = list(fontSize = "11.5px"))) |>
      hc_yAxis(title = list(text = "Precision@5 (%)"), min = 0, max = 100, labels = list(format = "{value}%")) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_tooltip(shared = TRUE, valueSuffix = " %", valueDecimals = 1)

    for (est in c("hibrida", "tfidf_coseno", "bm25")) {
      sub <- EVAL_BUSCADOR_Q |> filter(estrategia == est)
      vals <- vapply(qs, function(q) {
        idx <- which(sub$consulta == q)
        if (length(idx)) round(100 * sub$precision_at_k[idx[1]], 1) else 0
      }, numeric(1))
      hc <- hc |> hc_add_series(name = unname(est_labels[est]), data = unname(vals), color = unname(est_cols[est]))
    }
    hc
  })

  output$tabla_eval_consultas <- renderDT({
    validate(need(nrow(EVAL_BUSCADOR_RAW) > 0, "No se encontró evaluacion_consultas.csv."))
    df_ui <- EVAL_BUSCADOR_RAW |>
      mutate(
        Estrategia = recode(estrategia, "hibrida" = "Híbrida", "tfidf_coseno" = "TF-IDF coseno", "bm25" = "BM25"),
        Relevante  = ifelse(relevante == 1, "Sí (1)", "No (0)")
      ) |>
      select(
        Tipo = tipo,
        Consulta = consulta,
        Estrategia,
        `#` = posicion,
        Relevante,
        Puntaje = puntaje,
        Comercio = comercio,
        `Anuncio devuelto` = nombre_original
      )
    datatable(df_ui, rownames = FALSE, filter = "top",
              options = list(pageLength = 15, scrollX = TRUE,
                             language = list(search = "Filtrar:", zeroRecords = "Sin registros")))
  })

  output$tabla_eval_por_consulta <- renderDT({
    validate(need(nrow(EVAL_BUSCADOR_Q) > 0, "No se encontró el resumen por consulta."))
    tipos_q <- if (nrow(EVAL_BUSCADOR_RAW) > 0) {
      EVAL_BUSCADOR_RAW |> distinct(consulta, tipo)
    } else {
      tibble(consulta = character(), tipo = character())
    }
    tab_q <- EVAL_BUSCADOR_Q |>
      mutate(est = recode(estrategia, "hibrida" = "Híbrida", "tfidf_coseno" = "TF-IDF", "bm25" = "BM25")) |>
      select(consulta, est, precision_at_k, rr_at_k) |>
      tidyr::pivot_wider(names_from = est, values_from = c(precision_at_k, rr_at_k)) |>
      left_join(tipos_q, by = "consulta") |>
      mutate(
        `P@5 Híbrida`  = sprintf("%.2f", precision_at_k_Híbrida),
        `P@5 TF-IDF`   = sprintf("%.2f", `precision_at_k_TF-IDF`),
        `P@5 BM25`     = sprintf("%.2f", precision_at_k_BM25),
        `MRR@5 Híbrida`= sprintf("%.2f", rr_at_k_Híbrida),
        `MRR@5 TF-IDF` = sprintf("%.2f", `rr_at_k_TF-IDF`),
        `MRR@5 BM25`   = sprintf("%.2f", rr_at_k_BM25)
      ) |>
      select(
        Tipo = tipo,
        Consulta = consulta,
        `P@5 Híbrida`, `P@5 TF-IDF`, `P@5 BM25`,
        `MRR@5 Híbrida`, `MRR@5 TF-IDF`, `MRR@5 BM25`
      )
    # Anadir fila explicita de la consulta #7 (fuera de categoria)
    fila_fuera <- tibble(
      Tipo = "7. Fuera de la categoria",
      Consulta = "shampoo anticaspa 400 ml",
      `P@5 Híbrida`   = "0 FP (OK)",
      `P@5 TF-IDF`    = "2 FP (error)",
      `P@5 BM25`      = "2 FP (error)",
      `MRR@5 Híbrida` = "Rechazo OK",
      `MRR@5 TF-IDF`  = "Falso pos.",
      `MRR@5 BM25`    = "Falso pos."
    )
    datatable(bind_rows(tab_q, fila_fuera), rownames = FALSE,
              options = list(dom = "t", pageLength = 15, ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_errores_buscador <- renderDT({
    err_df <- tibble(
      Consulta = c(
        "shampoo anticaspa 400 ml",
        "lagrimas sin preservantes",
        "gotas para oido",
        "systane ultra gotas 10 ml",
        "ojo rojo irritacion alergia"
      ),
      `Estrategia afectada` = c(
        "TF-IDF coseno y BM25",
        "TF-IDF coseno y BM25",
        "TF-IDF coseno y BM25",
        "TF-IDF coseno (puesto #4)",
        "Todas (Híbrida logra #3)"
      ),
      `Resultado incorrecto devuelto` = c(
        "Polietilenglicol 400 Systane HA SP / Systane Ultra Viales (#1 y #2)",
        "Lagrimas Artificiales La Sante 15 mL (#1, con conservantes)",
        "Systane Ha Gotas / Comfortvision Gotas Oftálmicas (#1)",
        "Glicolub Ultra Gotas 0.4%/0.3% Frasco 10 Ml (#4)",
        "Systane HA 10 mL / Lagrifresh 15 mL (#1 y #2, lubricantes)"
      ),
      `Causa técnica del fallo` = c(
        "Colisión numérica: '400' tiene IDF alto y coincide con Polietilenglicol 400. Híbrida lo resuelve exigiendo coincidencia alfabética (0 FP).",
        "Brecha de vocabulario: los anuncios escriben 'PF' o 'SIN CONSERVANTES' y no 'preservantes'. Híbrida expande sinónimos y alcanza P@5 = 1,00.",
        "Los títulos usan 'Óticas' y no 'oído'; sin expansión léxica, 'gotas' arrastra gotas oftálmicas. Híbrida alcanza P@5 = 1,00.",
        "TF-IDF pondera alto 'ultra' + 'gotas' + '10 ml' aunque la marca sea Glicolub en lugar de Systane. BM25 e Híbrida priorizan Systane.",
        "Límite del corpus: los títulos cortos de descongestionantes (Nazil, Nafazolina) omiten síntomas como 'ojo rojo' o 'alergia'."
      )
    )
    datatable(err_df, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_resumen_atributos <- renderDT({
    validate(need(nrow(EVAL_ATR_MANUAL) > 0, "No se encontró referencia_atributos_manual.csv."))
    n_tot <- nrow(EVAL_ATR_MANUAL)
    ac_marca <- sum(EVAL_ATR_MANUAL$acierto_marca, na.rm = TRUE)
    ac_val   <- sum(!is.na(EVAL_ATR_MANUAL$contenido_valor_txt) & !is.na(EVAL_ATR_MANUAL$contenido_valor_real) &
                    abs(EVAL_ATR_MANUAL$contenido_valor_txt - EVAL_ATR_MANUAL$contenido_valor_real) <= 0.1, na.rm = TRUE)
    ac_uni   <- sum(!is.na(EVAL_ATR_MANUAL$contenido_unidad_txt) & !is.na(EVAL_ATR_MANUAL$contenido_unidad_real) &
                    EVAL_ATR_MANUAL$contenido_unidad_txt == EVAL_ATR_MANUAL$contenido_unidad_real, na.rm = TRUE)
    ac_nund  <- sum(EVAL_ATR_MANUAL$acierto_num_unidades, na.rm = TRUE)
    ac_var   <- sum(EVAL_ATR_MANUAL$acierto_variante, na.rm = TRUE)

    aciertos_v <- c(ac_marca, ac_val, ac_uni, ac_nund, ac_var)
    df_acc <- tibble(
      Atributo = c(
        "1. Marca (gazetteer jerárquico + Levenshtein)",
        "2. Contenido (valor numérico normalizado)",
        "3. Unidad (mL / g / unidad)",
        "4. Número de unidades de empaque (multipacks)",
        "5. Variante (sublínea / concentración)"
      ),
      `Evaluados (n)` = n_tot,
      Aciertos        = aciertos_v,
      Errores         = n_tot - aciertos_v,
      `Exactitud (%)` = sprintf("%.1f %%", 100 * aciertos_v / n_tot),
      `Errores frecuentes y casos documentados` = c(
        "0 errores (marcas comerciales priorizadas antes que laboratorios; variantes tipográficas unificadas con Levenshtein >= 0,85).",
        "1 error (#204 Eye-Zul Duopack Colsubsidio): omite '7 ml' en título/presentación, extrayendo 2 en vez de 14.",
        "1 error (#204 Eye-Zul Duopack Colsubsidio): al omitir 'ml' en el texto, cae a 'unidad' en vez de 'mL'.",
        "0 errores (detecta 'Pague 1 Lleve 2', 'Duopack', '15+10Ml', 'Gratis Frasco x 10 ml' y 'Caja x 30 Viales').",
        "1 error (#38 Hialsoft Farmatodo): escribe '0.15' sin símbolo '%', asignando 'estandar' en vez de '0.15%'."
      )
    )
    datatable(df_acc, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_aud_norm <- renderDT({
    validate(need(nrow(EVAL_AUD_NORM) > 0, "No se encontró auditoria_normalizacion.csv."))
    df_ui <- EVAL_AUD_NORM |>
      rename(
        `Paso de normalización` = paso,
        `Vocabulario único` = vocabulario_unico,
        `Tokens totales` = tokens_totales,
        `Reducción vocab. (%)` = reduccion_vocab_pct
      )
    datatable(df_ui, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_ref_atributos <- renderDT({
    validate(need(nrow(EVAL_ATR_MANUAL) > 0, "No se encontró referencia_atributos_manual.csv."))
    df_ui <- EVAL_ATR_MANUAL |>
      mutate(
        Grupo = ifelse(comparable == 1, "Comparable (T2)", "Muestra no comparable"),
        `Contenido extraído` = paste(contenido_valor_txt, contenido_unidad_txt),
        `Contenido real`     = paste(contenido_valor_real, contenido_unidad_real)
      ) |>
      select(
        ID = anuncio_id, Grupo, Comercio = comercio, Anuncio = nombre_original,
        `Marca (NLP)` = marca_extraida, `Contenido extraído`, `Contenido real`,
        `Unid.` = num_unidades_txt, `Variante (NLP)` = variante_extraida,
        `Observación` = observacion_manual
      )
    datatable(df_ui, rownames = FALSE, filter = "top",
              options = list(pageLength = 10, scrollX = TRUE))
  })

  # ---------------- 5) Validacion interactiva y evaluacion de emparejamiento ----------------
  pares_emp_react <- reactive({
    req(input$corrida)
    rv$version
    listar_pares_emparejamiento(con, input$corrida)
  })

  observe({
    dfp <- pares_emp_react()
    if (nrow(dfp) == 0) return()
    etiq <- sprintf(
      "[%s | %.3f] %s: %s  <->  %s: %s",
      toupper(dfp$estado), dfp$puntaje,
      dfp$comercio_a, substr(dfp$nombre_a, 1, 42),
      dfp$comercio_b, substr(dfp$nombre_b, 1, 42)
    )
    ch <- setNames(dfp$par_id, etiq)
    sel_act <- isolate(input$par_validar_sel)
    sel_new <- if (!is.null(sel_act) && sel_act %in% ch) sel_act else ch[1]
    updateSelectizeInput(session, "par_validar_sel", choices = ch, selected = sel_new, server = FALSE)
  })

  aplicar_cambio_estado_par <- function(nuevo_estado, etiqueta_msg) {
    req(input$par_validar_sel)
    pid <- as.integer(input$par_validar_sel)
    nota <- trimws(input$nota_validar_par %||% "")
    if (!nzchar(nota)) {
      nota <- paste0("Actualizado manualmente en Shiny a '", nuevo_estado, "' (", format(Sys.time(), "%Y-%m-%d %H:%M"), ")")
    }
    tryCatch({
      actualizar_estado_emparejamiento(con, pid, nuevo_estado, nota)
      rv$aviso_par <- list(ok = TRUE, texto = paste0("Par #", pid, " actualizado a estado: ", etiqueta_msg, ". Se refrescaron los grupos y la Canasta."))
      rv$version <- rv$version + 1L
      # Refrescar opciones de la Canasta para reflejar validaciones/rechazos en vivo
      cat_new <- catalogo_canasta_ampliada(con)
      ch_can  <- setNames(cat_new$clave, cat_new$nombre)
      sel_can <- intersect(isolate(input$canasta_prods %||% character()), unname(ch_can))
      if (length(sel_can) == 0) sel_can <- head(unname(ch_can), 3)
      updateSelectizeInput(session, "canasta_prods", choices = ch_can, selected = sel_can)
    }, error = function(e) {
      rv$aviso_par <- list(ok = FALSE, texto = paste("No se pudo actualizar el par:", conditionMessage(e)))
    })
  }

  observeEvent(input$btn_par_validar,  { aplicar_cambio_estado_par("validada",  "Validada") })
  observeEvent(input$btn_par_dudoso,   { aplicar_cambio_estado_par("propuesta", "Propuesta / Dudoso") })
  observeEvent(input$btn_par_rechazar, { aplicar_cambio_estado_par("rechazada", "Rechazada") })

  output$aviso_validacion_par <- renderUI({
    av <- rv$aviso_par
    if (is.null(av)) return(NULL)
    div(
      class = paste("alert py-2 mt-2 mb-0 small", if (isTRUE(av$ok)) "alert-success" else "alert-danger"),
      icon(if (isTRUE(av$ok)) "circle-check" else "circle-exclamation"), " ", av$texto
    )
  })

  output$graf_curva_emp <- renderHighchart({
    df <- EVAL_CURVA_EMP |> filter(!is.na(precision), umbral <= 0.75)
    validate(need(nrow(df) > 0, "No se encontró la curva de umbrales."))
    highchart() |>
      hc_chart(type = "line", spacingTop = 14, spacingBottom = 16) |>
      hc_title(text = "Precisión, Recall y F1 frente al umbral de similitud (referencia Taller 2)",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = "Umbral elegido = 0,30 -> Precisión = 1,000 | Recall = 0,975 | F1 = 0,987",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(
        categories = sprintf("%.2f", df$umbral),
        title = list(text = "Umbral de similitud textual combinada"),
        plotLines = list(list(value = which(abs(df$umbral - 0.30) < 1e-6) - 1,
                              color = "#374151", dashStyle = "Dash", width = 2,
                              label = list(text = "Umbral elegido (0,30)", style = list(fontWeight = "600"))))
      ) |>
      hc_yAxis(title = list(text = "Valor (0 a 1)"), min = 0, max = 1.05) |>
      hc_legend(enabled = TRUE, layout = "horizontal", align = "center", verticalAlign = "bottom",
                navigation = list(enabled = FALSE)) |>
      hc_tooltip(shared = TRUE, valueDecimals = 3) |>
      hc_add_series(name = "Precisión", data = df$precision, color = "#1b9e77", marker = list(enabled = TRUE)) |>
      hc_add_series(name = "Recall (Cobertura)", data = df$recall, color = "#d95f02", marker = list(enabled = TRUE)) |>
      hc_add_series(name = "F1", data = df$f1, color = "#2563eb", marker = list(enabled = TRUE))
  })

  output$graf_estado_pares <- renderHighchart({
    dfp <- pares_emp_react()
    validate(need(nrow(dfp) > 0, "Sin pares emparejados en la base."))
    n_val_t2  <- sum(dfp$estado == "validada"  & dfp$en_ref_t2 == 1)
    n_val_new <- sum(dfp$estado == "validada"  & dfp$en_ref_t2 == 0)
    n_dud     <- sum(dfp$estado == "propuesta")
    n_rech    <- sum(dfp$estado == "rechazada")
    n_inv_ok  <- nrow(EVAL_INVIMA_RECH)

    cats <- c(
      "Validados (nuevos NLP)",
      "Validados (ref. Taller 2)",
      "Propuestos / Dudosos",
      "Rechazados manualmente",
      "Mismo INVIMA rechazados (correcto)"
    )
    vals <- c(n_val_new, n_val_t2, n_dud, n_rech, n_inv_ok)
    cols <- c("#1b9e77", "#2563eb", "#f59e0b", "#dc2626", "#7570b3")
    pts  <- lapply(seq_along(vals), function(i) list(y = as.integer(vals[i]), color = cols[i]))

    highchart() |>
      hc_chart(type = "bar", spacingTop = 14, spacingBottom = 16, marginLeft = 220) |>
      hc_title(text = "Resumen de revisión: pares correctos, dudosos y rechazados",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_subtitle(text = "Se actualiza automáticamente si validas o rechazas pares en la sub-pestaña anterior",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = cats, title = list(text = NULL), labels = list(style = list(fontSize = "12px"))) |>
      hc_yAxis(title = list(text = "Número de pares"), allowDecimals = FALSE) |>
      hc_legend(enabled = FALSE) |>
      hc_plotOptions(bar = list(
        borderRadius = 3,
        dataLabels = list(enabled = TRUE, format = "{y} pares", style = list(fontWeight = "600", fontSize = "11px"))
      )) |>
      hc_add_series(name = "Pares", data = pts) |>
      hc_tooltip(pointFormat = "<b>{point.y} pares</b>")
  })

  output$tabla_invima_rechazados <- renderDT({
    validate(need(nrow(EVAL_INVIMA_RECH) > 0, "No hay desacuerdos INVIMA registrados."))
    df_ui <- EVAL_INVIMA_RECH |>
      select(
        INVIMA = invima,
        `Comercio A` = com_a,
        `Anuncio A` = nom_a,
        `Comercio B` = com_b,
        `Anuncio B` = nom_b,
        `Veredicto` = veredicto_manual,
        `Motivo de rechazo correcto` = motivo
      )
    datatable(df_ui, rownames = FALSE, options = list(pageLength = 12, dom = "t", scrollX = TRUE))
  })

  # ---------------- 6) Tabla cruzada de temas vs subcategorias y curva silueta k ----------------
  cruce_temas_react <- reactive({
    rv$version
    tabla_cruzada_temas_subcat(con)
  })

  output$graf_cruce_temas_subcat <- renderHighchart({
    df <- cruce_temas_react()
    validate(need(nrow(df) > 0, "Sin datos para la tabla cruzada."))
    agg <- df |>
      mutate(
        tema_c = etiqueta_tema_corta(tema_nombre),
        sub_lbl = recode(subcategoria,
                         "lagrima_artificial" = "Lágrima art.",
                         "oftalmico" = "Oftálmico",
                         "otico" = "Ótico",
                         .default = subcategoria),
        col_cat = paste0(comercio, " — ", sub_lbl)
      ) |>
      group_by(tema_c, col_cat) |>
      summarise(n = sum(n_anuncios), .groups = "drop")

    y_cats <- sort(unique(agg$tema_c))
    x_cats <- sort(unique(agg$col_cat))
    grid_all <- expand.grid(col_cat = x_cats, tema_c = y_cats, stringsAsFactors = FALSE) |>
      left_join(agg, by = c("col_cat", "tema_c")) |>
      mutate(
        n = ifelse(is.na(n), 0L, as.integer(n)),
        x = match(col_cat, x_cats) - 1L,
        y = match(tema_c, y_cats) - 1L
      )
    pts <- lapply(seq_len(nrow(grid_all)), function(i) {
      list(x = grid_all$x[i], y = grid_all$y[i], value = grid_all$n[i])
    })

    highchart() |>
      hc_chart(type = "heatmap", spacingTop = 14, spacingBottom = 16, marginLeft = 210) |>
      hc_title(text = "Cruce: Temas descubiertos (NLP) × Subcategoría por comercio",
               style = list(fontSize = "15px", fontWeight = "600")) |>
      hc_xAxis(categories = x_cats, labels = list(rotation = -25, style = list(fontSize = "11px"))) |>
      hc_yAxis(categories = y_cats, title = list(text = NULL), reversed = TRUE,
               labels = list(style = list(fontSize = "11.5px"))) |>
      hc_colorAxis(min = 0, minColor = "#f8fafc", maxColor = "#1b9e77") |>
      hc_legend(align = "right", layout = "vertical", verticalAlign = "middle") |>
      hc_add_series(
        name = "Anuncios",
        data = pts,
        borderWidth = 1,
        borderColor = "#e5e7eb",
        dataLabels = list(enabled = TRUE, style = list(textOutline = "none", fontSize = "11px"))
      ) |>
      hc_tooltip(pointFormat = "<b>{series.yAxis.categories.(point.y)}</b><br/>{series.xAxis.categories.(point.x)}: <b>{point.value} anuncios</b>")
  })

  output$tabla_cruzada_temas <- renderDT({
    df <- cruce_temas_react()
    validate(need(nrow(df) > 0, "Sin datos para tabla cruzada."))
    tab_w <- df |>
      mutate(
        sub_lbl = recode(subcategoria,
                         "lagrima_artificial" = "Lágrima art.",
                         "oftalmico" = "Oftálmico",
                         "otico" = "Ótico",
                         .default = subcategoria),
        col_cat = paste0(comercio, " (", sub_lbl, ")")
      ) |>
      group_by(Tema = tema_nombre, col_cat) |>
      summarise(n = sum(n_anuncios), .groups = "drop") |>
      tidyr::pivot_wider(names_from = col_cat, values_from = n, values_fill = 0L) |>
      mutate(Total = rowSums(across(where(is.numeric)))) |>
      arrange(desc(Total))
    datatable(tab_w, rownames = FALSE, options = list(dom = "t", pageLength = 10, ordering = FALSE, scrollX = TRUE))
  })

  output$graf_silueta_k <- renderHighchart({
    df <- EVAL_TEMAS_K
    validate(need(nrow(df) > 0, "No se encontró la evaluación de silueta por k."))
    pts <- lapply(seq_len(nrow(df)), function(i) {
      col_pt <- if (df$k[i] == 7L) "#1b9e77" else if ("grupos_sil_neg" %in% names(df) && df$grupos_sil_neg[i] > 0) "#dc2626" else "#2563eb"
      list(
        y = df$silueta_media[i],
        tam_min = df$tamano_min[i],
        tam_max = df$tamano_max[i],
        neg = if ("grupos_sil_neg" %in% names(df)) df$grupos_sil_neg[i] else 0L,
        marker = list(fillColor = col_pt, radius = if (df$k[i] == 7L) 7 else 5)
      )
    })
    highchart() |>
      hc_chart(type = "line", spacingTop = 14, spacingBottom = 16) |>
      hc_title(text = "Silueta media coseno según número de temas k (LSA 12D + k-means esférico)",
               style = list(fontSize = "14px", fontWeight = "600")) |>
      hc_subtitle(text = "Verde = k = 7 elegido (silueta 0,420 y 0 grupos negativos) | Rojo = k = 8 (aparece grupo con silueta negativa)",
                  style = list(fontSize = "12px")) |>
      hc_xAxis(categories = paste0("k = ", df$k), title = list(text = "Número de grupos (k)")) |>
      hc_yAxis(title = list(text = "Silueta media"), min = 0.1, max = 0.52) |>
      hc_legend(enabled = FALSE) |>
      hc_add_series(name = "Silueta media", data = pts, color = "#6b7280",
                    dataLabels = list(enabled = TRUE, format = "{y:.3f}", style = list(fontWeight = "600"))) |>
      hc_tooltip(pointFormat = paste0(
        "Silueta media: <b>{point.y:.4f}</b><br/>",
        "Tamaño grupos: {point.tam_min} – {point.tam_max} anuncios<br/>",
        "Grupos con silueta < 0: <b>{point.neg}</b>"
      ))
  })

  # ---------------- 7) Panel de auditoria de emparejamientos (Ref. T2 vs Pares nuevos) ----------------
  output$tabla_resumen_auditoria_emp <- renderDT({
    dfp <- pares_emp_react()
    validate(need(nrow(dfp) > 0, "Sin pares emparejados."))
    df_new <- dfp |> filter(en_ref_t2 == 0)
    n_new_tot  <- nrow(df_new)
    n_new_val  <- sum(df_new$estado == "validada")
    n_new_rech <- sum(df_new$estado == "rechazada")
    n_new_dud  <- sum(df_new$estado == "propuesta")
    prec_new   <- if ((n_new_val + n_new_rech) > 0) sprintf("%.1f %%", 100 * n_new_val / (n_new_val + n_new_rech)) else "Pendiente"

    res_aud <- tibble(
      `Conjunto evaluado` = c(
        "1. Referencia del Taller 2 (12 productos comparables, 40 pares)",
        "2. Pares nuevos fuera de referencia (revisión manual completa)",
        "3. Auditoría de desacuerdos con registro INVIMA (pares con igual INVIMA)"
      ),
      `Evaluados` = c("40 pares positivos", paste(n_new_tot, "pares nuevos"), paste(nrow(EVAL_INVIMA_RECH), "pares")),
      `Aceptados / TP` = c("39 TP (1 FN por baja superposición léxica)", paste(n_new_val, "aceptados"), "0 falsos emparejamientos"),
      `Rechazados / FP` = c("0 FP", sprintf("%d rechazados | %d dudosos", n_new_rech, n_new_dud), sprintf("%d/%d rechazados correctamente", nrow(EVAL_INVIMA_RECH), nrow(EVAL_INVIMA_RECH))),
      `Métricas / Hallazgo` = c(
        "Precisión = 100,0 % | Recall = 97,5 % | F1 = 0,987 (umbral = 0,30)",
        paste0("Precisión en pares nuevos = ", prec_new, " (+15 productos en 3 comercios)"),
        "11/11 aciertos: INVIMA 2018DM18992 agrupa 4 variantes de Hylo; 2023M2724 agrupa 15 mL vs 2x1."
      )
    )
    datatable(res_aud, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_auditoria_pares <- renderDT({
    dfp <- pares_emp_react()
    validate(need(nrow(dfp) > 0, "Sin pares emparejados."))
    flt <- input$filtro_auditoria_pares %||% "nuevos"
    if (flt == "nuevos")    dfp <- dfp |> filter(en_ref_t2 == 0)
    if (flt == "ref_t2")    dfp <- dfp |> filter(en_ref_t2 == 1)
    if (flt == "validada")  dfp <- dfp |> filter(estado == "validada")
    if (flt == "propuesta") dfp <- dfp |> filter(estado == "propuesta")
    if (flt == "rechazada") dfp <- dfp |> filter(estado == "rechazada")
    validate(need(nrow(dfp) > 0, "No hay pares que coincidan con el filtro seleccionado."))

    df_ui <- dfp |>
      mutate(
        Origen = ifelse(en_ref_t2 == 1, "Ref. Taller 2", "Nuevo (NLP)"),
        Estado = recode(estado, "validada" = "Validada", "propuesta" = "Propuesta / Dudoso", "rechazada" = "Rechazada"),
        `Precio A` = fmt_cop(precio_a, con_unidad = FALSE),
        `Precio B` = fmt_cop(precio_b, con_unidad = FALSE)
      ) |>
      select(
        `Par #` = par_id, Origen, Estado, Puntaje = puntaje,
        `Comercio A` = comercio_a, `Anuncio A` = nombre_a, `Precio A`,
        `Comercio B` = comercio_b, `Anuncio B` = nombre_b, `Precio B`,
        `Observación` = notas_revision
      )
    datatable(df_ui, rownames = FALSE, filter = "top",
              options = list(pageLength = 12, scrollX = TRUE))
  })

  # ---------------- 8) Tabla cruzada larga Tema NLP | Subcategoria | Cantidad ----------------
  output$tabla_cruzada_larga <- renderDT({
    df <- cruce_temas_react()
    validate(need(nrow(df) > 0, "Sin datos para tabla cruzada."))
    df_ui <- df |>
      mutate(
        `Subcategoría original` = recode(subcategoria,
                                         "lagrima_artificial" = "Lágrima artificial",
                                         "oftalmico" = "Oftálmico",
                                         "otico" = "Ótico",
                                         .default = subcategoria)
      ) |>
      group_by(`Tema NLP` = tema_nombre, Comercio = comercio, `Subcategoría original`) |>
      summarise(Cantidad = sum(n_anuncios), .groups = "drop") |>
      arrange(`Tema NLP`, desc(Cantidad))
    datatable(df_ui, rownames = FALSE, filter = "top",
              options = list(pageLength = 15, scrollX = TRUE))
  })

  # ---------------- 9) Panel de rendimiento computacional NLP ----------------
  output$vb_perf_docs <- renderText({
    obj <- rv$nlp
    n_idx <- if (!is.null(obj) && !is.null(obj$n_incluidos)) obj$n_incluidos else 217L
    paste(n_idx, "anuncios")
  })
  output$vb_perf_tiempo <- renderText({
    if (nrow(EVAL_BENCH_T) == 0) return("< 25 ms")
    t_hib <- EVAL_BENCH_T$tiempo_medio_ms[EVAL_BENCH_T$estrategia == "hibrida"][1]
    t_bm  <- EVAL_BENCH_T$tiempo_medio_ms[EVAL_BENCH_T$estrategia == "bm25"][1]
    sprintf("%.1f ms (Híb.) | %.1f ms (BM25)", t_hib, t_bm)
  })
  output$vb_perf_vocab <- renderText({
    obj <- rv$nlp
    v_u <- if (!is.null(obj$indice$vocab_u)) length(obj$indice$vocab_u) else 366L
    paste(v_u, "términos")
  })
  output$vb_perf_rds <- renderText({
    if (!file.exists(NLP_RDS_PATH)) return("Sin archivo")
    sprintf("%.1f KB", file.info(NLP_RDS_PATH)$size / 1024)
  })
  output$vb_perf_db <- renderText({
    if (!file.exists(DB_PATH)) return("Sin archivo")
    sprintf("%.1f KB", file.info(DB_PATH)$size / 1024)
  })
  output$vb_perf_fecha <- renderText({
    obj <- rv$nlp
    if (!is.null(obj$generado_en)) substr(as.character(obj$generado_en), 1, 16) else "N/D"
  })

  output$tabla_perf_matrices <- renderDT({
    obj <- rv$nlp
    rep_df <- if (!is.null(obj$indice$resumen_rep)) obj$indice$resumen_rep else EVAL_RESUMEN_REP
    validate(need(nrow(rep_df) > 0, "Sin resumen de matrices."))
    df_ui <- rep_df |>
      mutate(Dimensiones = paste0(n_documentos, " × ", vocabulario)) |>
      select(
        `Representación dispersa (dgCMatrix)` = representacion,
        Dimensiones,
        `Tamaño vocabulario` = vocabulario,
        `min_df` = min_df,
        `max_df_prop` = max_df_prop,
        `Entradas != 0` = entradas_no_cero,
        `Densidad (%)` = densidad_pct
      )
    datatable(df_ui, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })

  output$tabla_perf_tiempos <- renderDT({
    obj <- rv$nlp
    bt <- if (!is.null(obj$bench_tiempos)) obj$bench_tiempos else EVAL_BENCH_T
    validate(need(nrow(bt) > 0, "Sin benchmark de tiempos."))
    df_ui <- bt |>
      mutate(Estrategia = recode(estrategia, "hibrida" = "Híbrida (BM25 + char + atr.)", "bm25" = "BM25 (Okapi)", "tfidf_coseno" = "TF-IDF coseno (pal + big)")) |>
      select(
        Estrategia,
        `Tiempo promedio (ms)` = tiempo_medio_ms,
        `Tiempo mediano (ms)`  = tiempo_mediano_ms,
        `Tiempo máximo (ms)`   = tiempo_max_ms
      )
    datatable(df_ui, rownames = FALSE, options = list(dom = "t", ordering = FALSE, scrollX = TRUE))
  })
}

shinyApp(ui, server)
