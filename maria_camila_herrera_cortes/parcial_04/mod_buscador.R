# mod_buscador.R -- Taller 4, Sección D: pestaña Buscador, equivalentes, canasta y temas
# La interfaz NO contiene SQL: recibe datos precalculados y helpers de db.R y graficos.R.

`%||%` <- function(a, b) if (is.null(a) || length(a) == 0) b else a

extraer_col_precio <- function(df_pr) {
  if (is.null(df_pr) || !nrow(df_pr)) return(numeric(0))
  if ("precio_cop" %in% names(df_pr)) as.numeric(df_pr$precio_cop)
  else if ("precio" %in% names(df_pr)) as.numeric(df_pr$precio)
  else rep(NA_real_, nrow(df_pr))
}

extraer_col_fecha <- function(df_pr) {
  if (is.null(df_pr) || !nrow(df_pr)) return(character(0))
  if ("fecha_hora_consulta" %in% names(df_pr)) as.character(df_pr$fecha_hora_consulta)
  else if ("fecha" %in% names(df_pr)) as.character(df_pr$fecha)
  else rep(NA_character_, nrow(df_pr))
}

calc_precio_unitario_escalar <- function(precio, contenido, unidad) {
  p <- suppressWarnings(as.numeric(precio)[1])
  c_val <- suppressWarnings(as.numeric(contenido)[1])
  u <- as.character(unidad)[1]
  if (is.na(p) || is.na(c_val) || is.na(u) || !nzchar(u) || !is.finite(c_val) || c_val <= 0) {
    return(NA_real_)
  }
  out <- tryCatch(precio_unitario(p, c_val, u), error = function(e) NA_real_)
  if (is.null(out) || length(out) == 0) return(NA_real_)
  suppressWarnings(as.numeric(out[1]))
}

# Respaldo directo sobre el índice precalculado en memoria cuando buscar_anuncios()
# devuelve vacío o rechaza consultas cortas/parciales por umbral interno.
buscar_respaldo_indice <- function(consulta, idx, atr_ok, k_num = 10L) {
  if (is.null(idx) || is.null(atr_ok) || !nrow(atr_ok)) return(NULL)
  q_norm <- tolower(trimws(iconv(consulta, from = "", to = "ASCII//TRANSLIT") %||% consulta))
  q_norm <- gsub("[^a-z0-9\\s]+", " ", q_norm)
  toks <- unique(strsplit(trimws(q_norm), "\\s+")[[1]])
  toks <- toks[nzchar(toks)]
  if (!length(toks)) return(NULL)

  texto_vec <- NULL
  ids_idx <- NULL
  if (is.list(idx)) {
    for (nm_txt in c("texto_limpio", "texto_norm", "texto", "corpus", "doc_texto", "documento")) {
      if (!is.null(idx[[nm_txt]]) && length(idx[[nm_txt]]) > 0) {
        texto_vec <- as.character(idx[[nm_txt]])
        break
      }
    }
    for (nm_id in c("anuncio_id", "ids", "doc_ids")) {
      if (!is.null(idx[[nm_id]]) && length(idx[[nm_id]]) == length(texto_vec)) {
        ids_idx <- idx[[nm_id]]
        break
      }
    }
  }

  if (!is.null(texto_vec) && length(texto_vec) > 0) {
    if (is.null(ids_idx)) ids_idx <- atr_ok$anuncio_id[seq_len(min(length(texto_vec), nrow(atr_ok)))]
    txt_norm <- tolower(iconv(texto_vec, from = "", to = "ASCII//TRANSLIT") %||% texto_vec)
    scores <- vapply(txt_norm, function(doc) {
      if (is.na(doc) || !nzchar(doc)) return(0)
      hits <- vapply(toks, function(tk) {
        m_exact <- grepl(paste0("(^|\\s)", tk, "(\\s|$)"), doc)
        m_part  <- if (!m_exact && nchar(tk) >= 3L) grepl(tk, doc, fixed = TRUE) else FALSE
        val <- if (m_exact) 2.0 else if (m_part) 1.0 else 0.0
        as.numeric(val[1])
      }, numeric(1))
      as.numeric(sum(hits) / length(toks))[1]
    }, numeric(1))

    keep <- which(scores > 0 & (ids_idx %in% atr_ok$anuncio_id))
    if (!length(keep)) return(NULL)
    ord <- keep[order(scores[keep], decreasing = TRUE)]
    ord <- utils::head(ord, k_num)
    return(data.frame(
      posicion = seq_along(ord),
      anuncio_id = ids_idx[ord],
      puntaje = round(scores[ord], 4),
      stringsAsFactors = FALSE
    ))
  }

  campos <- paste(
    atr_ok$nom %||% "",
    atr_ok$marca %||% "",
    sep = " "
  )
  campos_norm <- tolower(iconv(campos, from = "", to = "ASCII//TRANSLIT") %||% campos)
  scores <- vapply(campos_norm, function(doc) {
    if (is.na(doc) || !nzchar(doc)) return(0)
    hits <- vapply(toks, function(tk) {
      m_exact <- grepl(paste0("(^|\\s)", tk, "(\\s|$)"), doc)
      m_part  <- if (!m_exact && nchar(tk) >= 3L) grepl(tk, doc, fixed = TRUE) else FALSE
      val <- if (m_exact) 2.0 else if (m_part) 1.0 else 0.0
      as.numeric(val[1])
    }, numeric(1))
    as.numeric(sum(hits) / length(toks))[1]
  }, numeric(1))

  keep <- which(scores > 0)
  if (!length(keep)) return(NULL)
  ord <- keep[order(scores[keep], decreasing = TRUE)]
  ord <- utils::head(ord, k_num)
  data.frame(
    posicion = seq_along(ord),
    anuncio_id = atr_ok$anuncio_id[ord],
    puntaje = round(scores[ord], 4),
    stringsAsFactors = FALSE
  )
}

mod_buscador_ui <- function(id) {
  ns <- shiny::NS(id)
  shiny::tagList(
    shiny::uiOutput(ns("aviso_estado")),
    shiny::fluidRow(
      shiny::column(
        width = 4,
        shiny::textInput(
          ns("consulta"),
          "Buscar producto (ej. esmalte masglo gel evolution, removedor 55 ml)",
          value = "",
          width = "100%"
        )
      ),
      shiny::column(
        width = 3,
        shiny::selectInput(
          ns("estrategia"),
          "Estrategia de ranking",
          choices = c(
            "TF-IDF (palabras + coseno)" = "tfidf",
            "BM25" = "bm25",
            "TF-IDF n-gramas (3-4 caracteres)" = "chars"
          ),
          selected = "bm25"
        )
      ),
      shiny::column(
        width = 2,
        shiny::selectInput(
          ns("top_k"),
          "Resultados",
          choices = c(5L, 10L, 20L),
          selected = 10L
        )
      ),
      shiny::column(
        width = 3,
        shiny::uiOutput(ns("ui_filtro_tema"))
      )
    ),
    shiny::uiOutput(ns("barra_consulta")),
    shiny::fluidRow(
      shiny::column(
        width = 12,
        DT::DTOutput(ns("tabla_resultados"))
      )
    ),
    shiny::br(),
    shiny::fluidRow(
      shiny::column(
        width = 7,
        shiny::uiOutput(ns("panel_equivalentes"))
      ),
      shiny::column(
        width = 5,
        shiny::uiOutput(ns("panel_canasta_t3"))
      )
    ),
    shiny::br(),
    shiny::fluidRow(
      shiny::column(
        width = 12,
        shiny::h4("Composición de temas (LSA + k-means) por comercio y precio típico"),
        highcharter::highchartOutput(ns("hc_temas"), height = "380px")
      )
    )
  )
}

mod_buscador_server <- function(id, estado_t4, filtros_externos = shiny::reactive(NULL), agregar_canasta_fn = NULL) {
  shiny::moduleServer(id, function(input, output, session) {
    ns <- session$ns
    forzar_sin_corregir <- shiny::reactiveVal(FALSE)

    shiny::observeEvent(input$consulta, {
      forzar_sin_corregir(FALSE)
    })

    shiny::observeEvent(input$btn_buscar_original, {
      forzar_sin_corregir(TRUE)
    })

    disponible <- shiny::reactive({
      st <- estado_t4()
      isTRUE(st$ok) && !is.null(st$idx) && !is.null(st$atr) && !is.null(st$precios)
    })

    output$aviso_estado <- shiny::renderUI({
      if (!disponible()) {
        st <- estado_t4()
        msg <- if (!is.null(st$motivo) && nzchar(st$motivo)) st$motivo else {
          "El buscador y los temas requieren los objetos precalculados (objetos_t4/indice.rds, objetos_t4/temas.rds) y la base con tablas del Taller 4. En modo sin conexión o sin precalcular, esta pestaña queda en modo degradado sin afectar el Taller 2."
        }
        shiny::div(class = "alert alert-warning", shiny::icon("triangle-exclamation"), " ", msg)
      }
    })

    output$ui_filtro_tema <- shiny::renderUI({
      shiny::req(disponible())
      st <- estado_t4()
      if (is.null(st$temas_df) || !nrow(st$temas_df)) return(NULL)
      temas_ord <- sort(unique(st$temas_df$tema))
      choices <- c("Todos los temas" = "todos", stats::setNames(as.character(temas_ord), paste("Tema", temas_ord)))
      shiny::selectInput(ns("tema_sel"), "Filtrar por tema", choices = choices, selected = "todos")
    })

    datos_filtrados <- shiny::reactive({
      shiny::req(disponible())
      st <- estado_t4()
      atr <- st$atr
      if (!is.null(st$temas_df) && nrow(st$temas_df)) {
        atr$tema <- st$temas_df$tema[match(atr$anuncio_id, st$temas_df$anuncio_id)]
      } else {
        atr$tema <- NA_integer_
      }
      if (!is.null(input$tema_sel) && !identical(input$tema_sel, "todos")) {
        atr <- atr[!is.na(atr$tema) & as.character(atr$tema) == input$tema_sel, , drop = FALSE]
      }
      fe <- filtros_externos()
      if (!is.null(fe)) {
        if (!is.null(fe$comercio) && length(fe$comercio) > 0 && !("Todos" %in% fe$comercio)) {
          atr <- atr[atr$comercio %in% fe$comercio, , drop = FALSE]
        }
        if (!is.null(fe$precio_max) && is.finite(fe$precio_max)) {
          pr_all <- extraer_col_precio(st$precios)
          p_vec <- pr_all[match(atr$anuncio_id, st$precios$anuncio_id)]
          atr <- atr[!is.na(p_vec) & p_vec <= fe$precio_max, , drop = FALSE]
        }
      }
      atr
    })

    resultado_busqueda <- shiny::reactive({
      shiny::req(disponible())
      q <- trimws(input$consulta %||% "")
      if (!nzchar(q)) {
        return(list(
          estado = "vacia",
          mensaje = "Escribe una consulta para buscar en el catálogo de uñas (por ejemplo: 'esmalte masglo gel evolution' o 'removedor 55 ml').",
          tabla = NULL
        ))
      }
      st <- estado_t4()
      atr_ok <- datos_filtrados()
      if (!nrow(atr_ok)) {
        return(list(
          estado = "sin_resultados",
          mensaje = "No hay anuncios disponibles con los filtros activos.",
          tabla = NULL
        ))
      }

      corregir_flag <- !isTRUE(forzar_sin_corregir())
      k_num <- as.integer(input$top_k %||% 10L)
      cand_n <- if (nrow(atr_ok) < nrow(st$atr)) max(200L, k_num * 10L) else max(50L, k_num * 3L)

      r <- tryCatch(
        buscar_anuncios(
          consulta = q,
          idx = st$idx,
          estrategia = input$estrategia,
          k = cand_n,
          corregir = corregir_flag,
          candidatos = cand_n
        ),
        error = function(e) list(resultados = NULL, consulta_usada = q, corregida = FALSE, mensaje = conditionMessage(e))
      )

      res <- r$resultados
      uso_respaldo <- FALSE

      if (is.null(res) || !nrow(res)) {
        res_fb <- buscar_respaldo_indice(q, st$idx, atr_ok, k_num = max(cand_n, k_num))
        if (!is.null(res_fb) && nrow(res_fb)) {
          res <- res_fb
          uso_respaldo <- TRUE
        }
      }

      if (is.null(res) || !nrow(res)) {
        msg_raw <- r$mensaje %||% ""
        msg_ui <- if (!is.na(msg_raw) && nzchar(msg_raw) && !grepl("no es relevante|ningún anuncio es relevante", msg_raw, ignore.case = TRUE)) {
          msg_raw
        } else {
          paste0("No se encontraron coincidencias para \"", q, "\" con los filtros actuales.")
        }
        return(list(
          estado = "sin_resultados",
          mensaje = msg_ui,
          consulta_usada = r$consulta_usada %||% q,
          corregida = isTRUE(r$corregida),
          tabla = NULL
        ))
      }

      res <- res[res$anuncio_id %in% atr_ok$anuncio_id, , drop = FALSE]
      res <- utils::head(res, k_num)
      if (!nrow(res)) {
        return(list(
          estado = "sin_resultados",
          mensaje = "Ningún resultado coincide con los filtros de comercio, precio o tema seleccionados.",
          consulta_usada = r$consulta_usada %||% q,
          corregida = isTRUE(r$corregida),
          tabla = NULL
        ))
      }

      pr_all <- extraer_col_precio(st$precios)
      fc_all <- extraer_col_fecha(st$precios)

      i_atr <- match(res$anuncio_id, atr_ok$anuncio_id)
      i_pr  <- match(res$anuncio_id, st$precios$anuncio_id)

      precio_val <- ifelse(is.na(i_pr), NA_real_, pr_all[i_pr])
      fecha_val  <- ifelse(is.na(i_pr), NA_character_, fc_all[i_pr])
      ct_val     <- atr_ok$contenido_total[i_atr]
      un_val     <- atr_ok$unidad[i_atr]

      p_unit <- vapply(seq_along(precio_val), function(j) {
        calc_precio_unitario_escalar(precio_val[j], ct_val[j], un_val[j])
      }, numeric(1))

      unidades_validas <- !is.na(un_val) & nzchar(un_val) & !is.na(p_unit)
      min_por_unidad <- if (any(unidades_validas)) {
        tapply(p_unit[unidades_validas], un_val[unidades_validas], function(x) as.numeric(min(x, na.rm = TRUE)[1]))
      } else {
        numeric(0)
      }
      es_mejor_unit <- vapply(seq_along(p_unit), function(j) {
        u <- as.character(un_val[j])[1]
        pu <- as.numeric(p_unit[j])[1]
        if (is.na(pu) || is.na(u) || !nzchar(u) || !(u %in% names(min_por_unidad))) return(FALSE)
        m <- as.numeric(min_por_unidad[[u]])[1]
        isTRUE(!is.na(m) && abs(pu - m) < 1e-9)
      }, logical(1))

      presentacion <- ifelse(
        !is.na(atr_ok$contenido_total[i_atr]) & !is.na(atr_ok$unidad[i_atr]),
        paste0(
          atr_ok$contenido_total[i_atr], " ", atr_ok$unidad[i_atr],
          ifelse(!is.na(atr_ok$n_unidades[i_atr]) & atr_ok$n_unidades[i_atr] > 1,
                 paste0(" (", atr_ok$n_unidades[i_atr], " und)"), "")
        ),
        "—"
      )

      precio_unit_fmt <- ifelse(
        is.na(p_unit),
        "—",
        paste0(
          fmt_cop(p_unit, 1), "/", un_val,
          ifelse(es_mejor_unit, " ★ mejor", "")
        )
      )

      url_col <- if ("url" %in% names(atr_ok)) atr_ok$url[i_atr] else rep("", length(i_atr))
      enlace_fmt <- ifelse(
        !is.na(url_col) & grepl("^https?://", url_col),
        paste0('<a href="', htmltools::htmlEscape(url_col, attribute = TRUE), '" target="_blank" rel="noopener">Ver anuncio</a>'),
        "—"
      )

      df_out <- data.frame(
        anuncio_id = res$anuncio_id,
        Posicion = seq_len(nrow(res)),
        Puntaje = round(as.numeric(res$puntaje), 4),
        Comercio = nombre_comercio(atr_ok$comercio[i_atr]),
        Anuncio = atr_ok$nom[i_atr],
        Marca = ifelse(is.na(atr_ok$marca[i_atr]) | !nzchar(atr_ok$marca[i_atr]), "—", atr_ok$marca[i_atr]),
        Presentacion = presentacion,
        Precio = ifelse(is.na(precio_val), "—", fmt_cop(precio_val, 0)),
        Fecha = ifelse(is.na(fecha_val), "—", fmt_fecha(fecha_val)),
        Precio_Unitario = precio_unit_fmt,
        Enlace = enlace_fmt,
        stringsAsFactors = FALSE
      )

      list(
        estado = "ok",
        consulta_original = q,
        consulta_usada = r$consulta_usada %||% q,
        corregida = isTRUE(r$corregida) && !identical(tolower(trimws(r$consulta_usada %||% q)), tolower(q)),
        respaldo = uso_respaldo,
        mensaje = r$mensaje %||% "",
        tabla = df_out
      )
    })

    output$barra_consulta <- shiny::renderUI({
      shiny::req(disponible())
      rb <- resultado_busqueda()
      if (identical(rb$estado, "vacia")) {
        return(shiny::div(class = "alert alert-info", rb$mensaje))
      }
      if (identical(rb$estado, "sin_resultados")) {
        return(shiny::div(class = "alert alert-warning", rb$mensaje))
      }
      if (isTRUE(rb$corregida)) {
        shiny::div(
          class = "alert alert-info",
          style = "display:flex; align-items:center; justify-content:space-between; gap:12px;",
          shiny::span(
            shiny::strong("Se buscó: "), shiny::code(rb$consulta_usada),
            " (corregido desde ", shiny::code(rb$consulta_original), ")"
          ),
          shiny::actionButton(
            ns("btn_buscar_original"),
            paste0("Buscar literal: \"", rb$consulta_original, "\""),
            class = "btn btn-sm btn-outline-secondary"
          )
        )
      } else if (isTRUE(rb$respaldo)) {
        shiny::div(
          class = "alert alert-info",
          "Mostrando coincidencias por coincidencia léxica/parcial para la consulta actual."
        )
      }
    })

    output$tabla_resultados <- DT::renderDT({
      shiny::req(disponible())
      rb <- resultado_busqueda()
      shiny::req(identical(rb$estado, "ok"), !is.null(rb$tabla))
      mostrar <- rb$tabla[, setdiff(names(rb$tabla), "anuncio_id"), drop = FALSE]
      names(mostrar)[names(mostrar) == "Precio_Unitario"] <- "Precio unitario"
      DT::datatable(
        mostrar,
        selection = "single",
        escape = FALSE,
        rownames = FALSE,
        options = list(pageLength = 10, dom = "tip", scrollX = TRUE)
      )
    })

    anuncio_seleccionado <- shiny::reactive({
      rb <- resultado_busqueda()
      sel <- input$tabla_resultados_rows_selected
      if (!identical(rb$estado, "ok") || is.null(sel) || length(sel) == 0) return(NULL)
      rb$tabla$anuncio_id[sel[1]]
    })

    output$panel_equivalentes <- shiny::renderUI({
      shiny::req(disponible())
      aid <- anuncio_seleccionado()
      if (is.null(aid)) {
        return(shiny::wellPanel(
          shiny::h4("Equivalentes entre comercios"),
          shiny::p("Selecciona una fila en la tabla de resultados para ver sus emparejamientos en los otros comercios.")
        ))
      }
      st <- estado_t4()
      pares <- st$pares_auto
      if (is.null(pares) || !nrow(pares)) {
        return(shiny::wellPanel(
          shiny::h4("Equivalentes entre comercios"),
          shiny::p("No hay pares registrados en emparejamientos_auto.")
        ))
      }

      sub_p <- pares[pares$anuncio_a == aid | pares$anuncio_b == aid, , drop = FALSE]
      if (!nrow(sub_p)) {
        return(shiny::wellPanel(
          shiny::h4("Equivalentes entre comercios"),
          shiny::p("Este anuncio no tiene pares emparejados en otros comercios.")
        ))
      }

      pr_all <- extraer_col_precio(st$precios)
      eq_id <- ifelse(sub_p$anuncio_a == aid, sub_p$anuncio_b, sub_p$anuncio_a)
      i_atr <- match(eq_id, st$atr$anuncio_id)
      i_pr  <- match(eq_id, st$precios$anuncio_id)
      p_val <- ifelse(is.na(i_pr), NA_real_, pr_all[i_pr])
      ct_v  <- st$atr$contenido_total[i_atr]
      un_v  <- st$atr$unidad[i_atr]
      pu_v  <- vapply(seq_along(p_val), function(j) {
        val <- calc_precio_unitario_escalar(p_val[j], ct_v[j], un_v[j])
        if (is.na(val)) "—" else paste0(fmt_cop(val, 1), "/", un_v[j])
      }, character(1))

      df_eq <- data.frame(
        Comercio = nombre_comercio(st$atr$comercio[i_atr]),
        Anuncio = st$atr$nom[i_atr],
        Puntaje = round(as.numeric(sub_p$puntaje), 3),
        Precio = ifelse(is.na(p_val), "—", fmt_cop(p_val, 0)),
        Precio_Unit = pu_v,
        Estado = sub_p$estado,
        stringsAsFactors = FALSE
      )
      names(df_eq)[names(df_eq) == "Precio_Unit"] <- "Precio unitario"

      shiny::wellPanel(
        shiny::h4("Equivalentes entre comercios"),
        shiny::renderTable(df_eq, striped = TRUE, bordered = TRUE, spacing = "s")
      )
    })

    grupos_validados_3 <- shiny::reactive({
      shiny::req(disponible())
      st <- estado_t4()
      pares <- st$pares_auto
      if (is.null(pares) || !nrow(pares)) return(list())
      val <- pares[tolower(trimws(pares$estado)) == "validada", , drop = FALSE]
      if (!nrow(val)) return(list())

      ids <- unique(c(val$anuncio_a, val$anuncio_b))
      g <- stats::setNames(seq_along(ids), ids)
      raiz <- function(i) { while (g[i] != i) i <- g[i]; i }
      for (k in seq_len(nrow(val))) {
        a <- raiz(as.character(val$anuncio_a[k]))
        b <- raiz(as.character(val$anuncio_b[k]))
        if (a != b) g[b] <- g[a]
      }
      comp <- vapply(ids, function(i) raiz(as.character(i)), integer(1))
      split_ids <- split(ids, comp)
      out <- list()
      for (nm_g in names(split_ids)) {
        g_ids <- split_ids[[nm_g]]
        g_com <- st$atr$comercio[match(g_ids, st$atr$anuncio_id)]
        if (length(unique(g_com)) >= 3L) {
          etiqueta <- paste0(paste(nombre_comercio(unique(g_com)), collapse = " / "), " — ", st$atr$nom[match(g_ids[1], st$atr$anuncio_id)])
          out[[etiqueta]] <- g_ids
        }
      }
      out
    })

    output$panel_canasta_t3 <- shiny::renderUI({
      shiny::req(disponible())
      grps <- grupos_validados_3()
      shiny::wellPanel(
        shiny::h4("Canasta: validados en 3 comercios"),
        if (length(grps) == 0L) {
          shiny::p("Aún no hay grupos con emparejamiento 'validada' cubriendo los 3 comercios.")
        } else {
          shiny::tagList(
            shiny::selectInput(ns("grupo_3_sel"), "Selecciona producto validado en 3 comercios", choices = names(grps)),
            shiny::actionButton(ns("btn_add_canasta_3"), "Agregar a la Canasta", class = "btn btn-primary")
          )
        }
      )
    })

    shiny::observeEvent(input$btn_add_canasta_3, {
      grps <- grupos_validados_3()
      sel <- input$grupo_3_sel
      shiny::req(!is.null(sel), !is.null(grps[[sel]]))
      if (is.function(agregar_canasta_fn)) {
        agregar_canasta_fn(grps[[sel]])
        shiny::showNotification("Producto validado en los 3 comercios agregado a la canasta.", type = "message")
      } else {
        shiny::showNotification("Conecta agregar_canasta_fn en app.R para enlazar con tu canasta del Taller 2.", type = "warning")
      }
    })

    output$hc_temas <- highcharter::renderHighchart({
      shiny::req(disponible())
      st <- estado_t4()
      shiny::req(!is.null(st$temas_df), nrow(st$temas_df) > 0)
      pr_sub <- data.frame(
        anuncio_id = st$precios$anuncio_id,
        precio = extraer_col_precio(st$precios),
        stringsAsFactors = FALSE
      )
      df_t <- merge(st$temas_df, st$atr[, c("anuncio_id", "comercio"), drop = FALSE], by = "anuncio_id", all.x = TRUE)
      df_t <- merge(df_t, pr_sub, by = "anuncio_id", all.x = TRUE)
      df_t$tema_lbl <- paste("Tema", df_t$tema)
      df_t$comercio_lbl <- nombre_comercio(df_t$comercio)

      agg <- stats::aggregate(
        cbind(n_anuncios = rep(1L, nrow(df_t))) ~ tema_lbl + comercio_lbl + comercio,
        data = df_t,
        FUN = sum
      )
      med_p <- stats::aggregate(precio ~ tema_lbl + comercio_lbl, data = df_t, FUN = function(x) round(stats::median(x, na.rm = TRUE), 0))
      agg <- merge(agg, med_p, by = c("tema_lbl", "comercio_lbl"), all.x = TRUE)

      hc <- highcharter::highchart() |>
        highcharter::hc_chart(type = "column") |>
        highcharter::hc_xAxis(categories = sort(unique(agg$tema_lbl)), title = list(text = "Tema")) |>
        highcharter::hc_yAxis(title = list(text = "Número de anuncios"), stackLabels = list(enabled = TRUE)) |>
        highcharter::hc_plotOptions(column = list(stacking = "normal")) |>
        highcharter::hc_tooltip(
          shared = FALSE,
          pointFormat = "<b>{series.name}</b>: {point.y} anuncios<br/>Precio mediano: ${point.med_precio}"
        )

      cats_x <- sort(unique(agg$tema_lbl))
      for (cm in unique(agg$comercio)) {
        sub_c <- agg[agg$comercio == cm, , drop = FALSE]
        idx_m <- match(cats_x, sub_c$tema_lbl)
        pts <- lapply(seq_along(cats_x), function(k) {
          j <- idx_m[k]
          if (is.na(j)) {
            list(y = 0, med_precio = 0)
          } else {
            list(y = as.integer(sub_c$n_anuncios[j]), med_precio = if (is.na(sub_c$precio[j])) 0 else as.numeric(sub_c$precio[j]))
          }
        })
        hc <- highcharter::hc_add_series(
          hc,
          name = nombre_comercio(cm),
          color = color_comercio(cm),
          type = "column",
          data = pts
        )
      }
      hc
    })
  })
}
