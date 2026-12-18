# ==============================================================================
# reconstruir_nlp.R -- Script de reconstruccion en un solo comando (Taller 4)
# ==============================================================================
# Ejecucion desde linea de comandos:
#   Rscript --vanilla reconstruir_nlp.R
#
# Reconstruye todas las representaciones vectoriales dispersas, extraccion de
# atributos, emparejamiento automatico y agrupacion por temas a partir de los
# anuncios incluidos en comparador_precios.sqlite SIN volver a ejecutar el
# scraper y SIN modificar ninguna columna ni tabla original del Taller 2.
# ==============================================================================

suppressPackageStartupMessages({
  library(DBI)
  library(RSQLite)
  library(dplyr)
  library(tidyr)
  library(tibble)
  library(readr)
  library(stringi)
  library(stringr)
})

if (!exists("construir_indice_buscador", mode = "function")) {
  source("texto.R", encoding = "UTF-8")
}

#' Genera diagnostico completo del corpus (Seccion 4.1 del enunciado)
diagnosticar_corpus <- function(df_todos, df_incl) {
  desc <- ifelse(is.na(df_incl$descripcion_original), "", as.character(df_incl$descripcion_original))
  nom  <- ifelse(is.na(df_incl$nombre_original), "", as.character(df_incl$nombre_original))
  desc_limpia <- limpiar_boilerplate(limpiar_html(desc))

  tiene_desc       <- nzchar(trimws(desc))
  tiene_html       <- grepl("<[^>]+>", desc) | grepl("<[^>]+>", nom)
  tiene_boil       <- grepl(REGEX_BOILERPLATE_LEGAL, limpiar_html(desc), perl = TRUE)
  tiene_desc_util  <- nzchar(trimws(desc_limpia)) &
    tolower(stringi::stri_trans_general(desc_limpia, "Latin-ASCII")) !=
    tolower(stringi::stri_trans_general(limpiar_html(nom), "Latin-ASCII"))
  tiene_emoji      <- grepl("[\U0001F300-\U0001FAFF\u2600-\u27BF]", paste(nom, desc), perl = TRUE)
  tiene_ingles     <- grepl("\\b(ultra|balance|complete|fusion|fresh|dual|gel|tears|pack|duopack|prepack|drop|drops|eye|free|plus|multi|advanced|relief|care|soft|clean|solution|vision)\\b",
                            tolower(paste(nom, desc)), perl = TRUE)
  tiene_esp_nbsp   <- grepl("\u00A0", paste(nom, desc), fixed = TRUE)

  # Duplicados exactos de nombre dentro del mismo comercio
  dup_com <- df_incl |>
    mutate(nom_norm = tolower(trimws(limpiar_html(nombre_original)))) |>
    group_by(comercio, nom_norm) |>
    filter(n() > 1) |>
    ungroup()

  textos_comb <- construir_texto_anuncio(df_incl)
  n_chars <- nchar(textos_comb)
  n_words <- lengths(strsplit(trimws(textos_comb), "\\s+"))

  por_comercio <- df_incl |>
    mutate(
      tiene_desc      = tiene_desc,
      tiene_html      = tiene_html,
      tiene_boil      = tiene_boil,
      tiene_desc_util = tiene_desc_util,
      tiene_ingles    = tiene_ingles,
      n_chars         = n_chars,
      n_words         = n_words
    ) |>
    group_by(comercio) |>
    summarise(
      n_anuncios          = n(),
      con_descripcion     = sum(tiene_desc),
      sin_descripcion     = sum(!tiene_desc),
      con_html            = sum(tiene_html),
      con_proclama_invima = sum(tiene_boil),
      con_desc_informativa = sum(tiene_desc_util),
      con_terminos_ingles = sum(tiene_ingles),
      mediana_palabras    = round(median(n_words), 1),
      media_palabras      = round(mean(n_words), 1),
      min_palabras        = min(n_words),
      max_palabras        = max(n_words),
      mediana_caracteres  = round(median(n_chars), 1),
      .groups = "drop"
    )

  resumen_global <- tibble(
    metrica = c(
      "Total anuncios en base (incluidos + excluidos)",
      "Anuncios incluidos (categoria objetivo)",
      "Anuncios excluidos (lentes, parpados, >30 mL, orales)",
      "Incluidos con descripcion no vacia",
      "Incluidos sin descripcion",
      "Incluidos con etiquetas HTML en texto",
      "Incluidos con proclama legal INVIMA repetida",
      "Incluidos con descripcion informativa (despues de quitar HTML/proclama/duplicado)",
      "Incluidos con emojis / simbolos Unicode graficos",
      "Incluidos con espacios no separables (NBSP)",
      "Incluidos con terminos en ingles (Ultra, Balance, Gel, Tears, Pack, etc.)",
      "Anuncios con nombre exacto duplicado dentro del mismo comercio",
      "Longitud mediana del texto combinado (palabras)",
      "Longitud promedio del texto combinado (palabras)",
      "Rango de longitud (palabras, min - max)"
    ),
    valor = c(
      as.character(nrow(df_todos)),
      as.character(nrow(df_incl)),
      as.character(nrow(df_todos) - nrow(df_incl)),
      sprintf("%d (%.1f%%)", sum(tiene_desc), 100 * mean(tiene_desc)),
      sprintf("%d (%.1f%%)", sum(!tiene_desc), 100 * mean(!tiene_desc)),
      sprintf("%d (%.1f%%)", sum(tiene_html), 100 * mean(tiene_html)),
      sprintf("%d (%.1f%%)", sum(tiene_boil), 100 * mean(tiene_boil)),
      sprintf("%d (%.1f%%)", sum(tiene_desc_util), 100 * mean(tiene_desc_util)),
      as.character(sum(tiene_emoji)),
      as.character(sum(tiene_esp_nbsp)),
      sprintf("%d (%.1f%%)", sum(tiene_ingles), 100 * mean(tiene_ingles)),
      sprintf("%d anuncios (%d nombres repetidos dentro del mismo comercio: %s)",
              nrow(dup_com), n_distinct(paste(dup_com$comercio, dup_com$nom_norm)),
              paste(sprintf("%s=%d", names(table(dup_com$comercio)), as.integer(table(dup_com$comercio))), collapse = ", ")),
      as.character(round(median(n_words), 1)),
      as.character(round(mean(n_words), 1)),
      sprintf("%d - %d", min(n_words), max(n_words))
    )
  )

  list(
    resumen_global = resumen_global,
    por_comercio   = por_comercio,
    duplicados_com = dup_com |> select(id, comercio, sku, nombre_original),
    longitudes     = tibble(anuncio_id = df_incl$id, comercio = df_incl$comercio,
                            n_palabras = n_words, n_caracteres = n_chars)
  )
}

#' Construye tabla de pares positivos de referencia SOLO para evaluacion (a partir de producto_id del Taller 2)
construir_pares_referencia_t2 <- function(df_incl) {
  comp <- df_incl |> filter(comparable == 1L, !is.na(producto_id))
  pares <- list()
  k <- 0L
  for (pid in sort(unique(comp$producto_id))) {
    sub <- comp |> filter(producto_id == pid)
    if (nrow(sub) < 2) next
    for (i in seq_len(nrow(sub) - 1L)) {
      for (j in seq(i + 1L, nrow(sub))) {
        if (sub$comercio[i] == sub$comercio[j]) next
        k <- k + 1L
        a <- min(sub$id[i], sub$id[j])
        b <- max(sub$id[i], sub$id[j])
        pares[[k]] <- tibble(
          anuncio_id_a = as.integer(a),
          anuncio_id_b = as.integer(b),
          producto_id  = as.integer(pid)
        )
      }
    }
  }
  if (length(pares) == 0) return(tibble(anuncio_id_a = integer(), anuncio_id_b = integer(), producto_id = integer()))
  distinct(bind_rows(pares), anuncio_id_a, anuncio_id_b, .keep_all = TRUE)
}

#' Pipeline maestro que reconstruye atributos, indices dispersos, emparejamiento y temas
reconstruir_pipeline_nlp <- function(db_path = "comparador_precios.sqlite",
                                     rds_path = "objetos_nlp.rds",
                                     out_dir = "output/tablas",
                                     umbral_emparejamiento = 0.30,
                                     k_temas = NULL,
                                     archivo_revision_manual = "pares_revisados_manual.csv",
                                     verbose = TRUE) {
  t_ini <- proc.time()[["elapsed"]]
  if (!dir.exists(out_dir)) dir.create(out_dir, recursive = TRUE)

  con <- DBI::dbConnect(RSQLite::SQLite(), db_path)
  on.exit(DBI::dbDisconnect(con), add = TRUE)

  # 1) Leer anuncios directamente desde SQLite (sin alterar tablas del Taller 2)
  df_todos <- DBI::dbGetQuery(con, "
    SELECT a.id, a.comercio_id, c.nombre AS comercio, a.producto_id, a.comparable,
           a.incluido, a.motivo_exclusion, a.sku, a.nombre_original, a.marca_original,
           a.presentacion, a.descripcion_original, a.categoria_sitio, a.subcategoria,
           a.contenido_valor, a.contenido_unidad, a.registro_invima, a.registro_invima_norm,
           a.url
    FROM anuncios a
    JOIN comercios c ON c.id = a.comercio_id
    ORDER BY a.id
  ") |> as_tibble()

  df_incl <- df_todos |> filter(incluido == 1L)
  if (verbose) message(sprintf("[NLP] Corpus cargado: %d anuncios incluidos (%d totales).", nrow(df_incl), nrow(df_todos)))

  # 2) Auditoria del corpus y efecto de cada paso de normalizacion
  diag_corpus <- diagnosticar_corpus(df_todos, df_incl)
  textos_brutos <- trimws(paste(
    ifelse(is.na(df_incl$nombre_original), "", df_incl$nombre_original),
    ifelse(is.na(df_incl$presentacion), "", df_incl$presentacion),
    ifelse(is.na(df_incl$descripcion_original), "", df_incl$descripcion_original)
  ))
  aud_norm <- auditar_pasos_normalizacion(textos_brutos)

  # 3) Extraccion de atributos con reglas + unificacion de marcas por Levenshtein
  atributos <- extraer_atributos_texto(df_incl, umbral_levenshtein = 0.85)
  if (verbose) {
    message(sprintf("[NLP] Atributos extraidos: marca=%d/%d, contenido=%d/%d, variante=%d/%d.",
                    sum(!is.na(atributos$marca_extraida)), nrow(atributos),
                    sum(!is.na(atributos$contenido_valor_txt)), nrow(atributos),
                    sum(!is.na(atributos$variante_extraida)), nrow(atributos)))
  }

  # 4) Construccion del indice disperso del buscador (TF-IDF pal+big, BM25, TF-IDF char 3-5)
  indice <- construir_indice_buscador(df_incl, atributos)

  # Benchmark de tiempo de respuesta sobre 5 consultas tipicas
  consultas_bench <- c("systane ultra 10 ml", "gotas hialuronato sin conservantes",
                       "sistan balanse 10 ml", "gotas para oido", "frasco 15 ml")
  bench_rows <- bind_rows(lapply(c("tfidf_coseno", "bm25", "hibrida"), function(est) {
    tiempos <- vapply(consultas_bench, function(q) {
      buscar_anuncios(q, indice, estrategia = est, top_k = 10L)$tiempo_ms
    }, numeric(1))
    tibble(
      estrategia        = est,
      tiempo_medio_ms   = round(mean(tiempos), 2),
      tiempo_mediano_ms = round(median(tiempos), 2),
      tiempo_max_ms     = round(max(tiempos), 2)
    )
  }))

  # 5) Emparejamiento automatico entre comercios (ESTRICTO: solo texto + atributos extraidos)
  df_sin_fuga <- df_incl |>
    select(id, comercio, nombre_original, marca_original, presentacion, descripcion_original)
  pares_cands <- generar_pares_candidatos(df_sin_fuga, indice = indice, atributos = atributos)

  # Evaluar curva de umbrales contra referencia de los 12 productos comparables del Taller 2
  pares_ref_t2 <- construir_pares_referencia_t2(df_incl)
  curva_umbrales <- evaluar_umbrales_emparejamiento(pares_cands, pares_ref_t2,
                                                    umbrales = seq(0.20, 0.85, by = 0.05))

  pares_auto <- pares_cands |>
    filter(puntaje >= umbral_emparejamiento) |>
    mutate(
      metodo         = sprintf("TF-IDF(pal+char) + reglas atributos (umbral=%.2f)", umbral_emparejamiento),
      estado         = "propuesta",
      notas_revision = NA_character_
    )

  # Aplicar estados de revision manual si existe pares_revisados_manual.csv
  if (!is.null(archivo_revision_manual) && file.exists(archivo_revision_manual)) {
    rev_df <- readr::read_csv(archivo_revision_manual, show_col_types = FALSE)
    if (all(c("anuncio_id_a", "anuncio_id_b", "estado") %in% names(rev_df))) {
      rev_df <- rev_df |>
        mutate(
          a = pmin(as.integer(anuncio_id_a), as.integer(anuncio_id_b)),
          b = pmax(as.integer(anuncio_id_a), as.integer(anuncio_id_b)),
          key = paste(a, b, sep = "_")
        ) |>
        distinct(key, .keep_all = TRUE)

      pares_auto <- pares_auto |>
        mutate(key = paste(pmin(anuncio_id_a, anuncio_id_b), pmax(anuncio_id_a, anuncio_id_b), sep = "_")) |>
        left_join(rev_df |> select(key, estado_rev = estado, notas_rev = any_of("observacion")), by = "key") |>
        mutate(
          estado         = ifelse(!is.na(estado_rev) & estado_rev %in% c("propuesta", "validada", "rechazada"),
                                  estado_rev, estado),
          notas_revision = ifelse(!is.na(notas_rev), as.character(notas_rev), notas_revision)
        ) |>
        select(-key, -estado_rev, -any_of("notas_rev"))
      if (verbose) {
        message(sprintf("[NLP] Revision manual aplicada: %d validados, %d rechazados, %d propuestas.",
                        sum(pares_auto$estado == "validada"),
                        sum(pares_auto$estado == "rechazada"),
                        sum(pares_auto$estado == "propuesta")))
      }
    }
  }

  # Marcar como 'validada' tambien los pares que coinciden con la referencia ya validada en Taller 2
  # (manteniendo trazabilidad en notas_revision para distinguirlos de los nuevos descubiertos)
  ref_keys <- paste(pares_ref_t2$anuncio_id_a, pares_ref_t2$anuncio_id_b, sep = "_")
  pares_auto <- pares_auto |>
    mutate(
      key = paste(pmin(anuncio_id_a, anuncio_id_b), pmax(anuncio_id_a, anuncio_id_b), sep = "_"),
      en_ref_t2 = key %in% ref_keys,
      estado = ifelse(en_ref_t2 & estado == "propuesta", "validada", estado),
      notas_revision = ifelse(en_ref_t2 & is.na(notas_revision), "Validado en referencia Taller 2", notas_revision)
    ) |>
    select(-key)

  # Agrupar componentes conexos de pares NO rechazados para identificar productos en 2 o 3 comercios
  grupos_raw <- agrupar_componentes_emparejados(pares_auto, df_incl, atributos)
  if (nrow(grupos_raw) > 0) {
    # Determinar por grupo si todos sus pares entre comercios estan validados
    pares_val_keys <- pares_auto |> filter(estado == "validada")
    pares_act      <- pares_auto |> filter(estado != "rechazada")

    grupos_resumen <- grupos_raw |>
      group_by(grupo_auto_id) |>
      summarise(
        n_anuncios    = n(),
        n_comercios   = n_distinct(comercio),
        comercios     = paste(sort(unique(comercio)), collapse = ", "),
        marca         = first(na.omit(marca_extraida)),
        variante      = first(na.omit(variante_extraida)),
        contenido_val = first(na.omit(contenido_valor_txt)),
        contenido_uni = first(na.omit(contenido_unidad_txt)),
        ya_en_taller2 = as.integer(any(comparable == 1L & !is.na(producto_id))),
        ids_grupo     = list(anuncio_id),
        .groups       = "drop"
      ) |>
      rowwise() |>
      mutate(
        n_pares_grupo = sum(pares_act$anuncio_id_a %in% ids_grupo & pares_act$anuncio_id_b %in% ids_grupo),
        n_pares_valid = sum(pares_val_keys$anuncio_id_a %in% ids_grupo & pares_val_keys$anuncio_id_b %in% ids_grupo),
        estado_grupo  = ifelse(n_pares_grupo > 0 & n_pares_valid == n_pares_grupo, "validado", "propuesta"),
        nombre_grupo  = trimws(paste0(
          marca,
          ifelse(!is.na(variante) & variante != "estandar", paste0(" ", tools::toTitleCase(gsub(" \\| ", " ", variante))), ""),
          ifelse(!is.na(contenido_val) & !is.na(contenido_uni), paste0(" ", contenido_val, " ", contenido_uni), "")
        ))
      ) |>
      ungroup() |>
      select(-ids_grupo)

    grupos_anuncios <- grupos_raw |>
      select(grupo_auto_id, anuncio_id, comercio) |>
      left_join(grupos_resumen |> select(grupo_auto_id, nombre_grupo, marca, variante,
                                         contenido_val, contenido_uni, n_comercios,
                                         estado_grupo, ya_en_taller2),
                by = "grupo_auto_id")
  } else {
    grupos_resumen  <- tibble()
    grupos_anuncios <- tibble()
  }

  # 6) Agrupacion de la categoria por temas (LSA + clustering esferico Ward.D2)
  temas_obj <- agrupar_temas_corpus(df_sin_fuga, indice = indice, k_rango = 3:8, k_elegido = k_temas)

  # Tabla cruzada: temas descubiertos vs categoria_sitio / subcategoria de los comercios
  temas_vs_subcat <- temas_obj$asignacion |>
    left_join(df_incl |> select(id, comercio, categoria_sitio, subcategoria),
              by = c("anuncio_id" = "id")) |>
    mutate(
      cat_comercio = case_when(
        !is.na(subcategoria) & nzchar(trimws(subcategoria)) ~ paste0(comercio, ": ", trimws(subcategoria)),
        !is.na(categoria_sitio) & nzchar(trimws(categoria_sitio)) ~ paste0(comercio, ": ", trimws(categoria_sitio)),
        TRUE ~ paste0(comercio, ": (sin subcategoria)")
      )
    ) |>
    count(tema_id, tema_nombre, comercio, cat_comercio, name = "n_anuncios") |>
    arrange(tema_id, desc(n_anuncios))

  # 7) Guardar nuevas tablas en SQLite (SIN alterar tablas existentes del Taller 2)
  DBI::dbWithTransaction(con, {
    DBI::dbWriteTable(con, "atributos_texto", atributos, overwrite = TRUE)

    pares_db <- pares_auto |>
      mutate(id = seq_len(n())) |>
      select(id, anuncio_id_a, anuncio_id_b, comercio_a, comercio_b,
             marca, variante, contenido, num_unidades,
             sim_palabras, sim_char, puntaje, metodo, estado, en_ref_t2, notas_revision)
    DBI::dbWriteTable(con, "emparejamientos_auto", pares_db, overwrite = TRUE)

    if (nrow(grupos_anuncios) > 0) {
      DBI::dbWriteTable(con, "grupos_emparejados_auto", grupos_anuncios, overwrite = TRUE)
    }
    DBI::dbWriteTable(con, "temas_anuncios", temas_obj$asignacion, overwrite = TRUE)
    DBI::dbWriteTable(con, "temas_resumen",  temas_obj$temas_info, overwrite = TRUE)

    # Indices para consultas rapidas desde Shiny
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_atr_anuncio ON atributos_texto(anuncio_id)")
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emp_a ON emparejamientos_auto(anuncio_id_a)")
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_emp_b ON emparejamientos_auto(anuncio_id_b)")
    DBI::dbExecute(con, "CREATE INDEX IF NOT EXISTS idx_tem_anuncio ON temas_anuncios(anuncio_id)")
  })

  # 8) Guardar objeto compacto objetos_nlp.rds para carga instantanea en Shiny
  objetos_nlp <- list(
    generado_en     = format(Sys.time(), "%Y-%m-%d %H:%M:%S"),
    n_incluidos     = nrow(df_incl),
    indice          = indice,
    diag_corpus     = diag_corpus,
    aud_norm        = aud_norm,
    bench_tiempos   = bench_rows,
    umbral_emp      = umbral_emparejamiento,
    curva_umbrales  = curva_umbrales,
    temas_k         = temas_obj$k_elegido,
    temas_eval_k    = temas_obj$eval_k,
    temas_info      = temas_obj$temas_info,
    temas_var_lsa   = temas_obj$var_explicada_lsa,
    temas_vs_subcat = temas_vs_subcat
  )
  saveRDS(objetos_nlp, rds_path, compress = "xz")

  # 9) Exportar tablas resumen para inspeccion y para el informe Quarto
  readr::write_csv(diag_corpus$resumen_global, file.path(out_dir, "auditoria_corpus.csv"))
  readr::write_csv(diag_corpus$por_comercio,   file.path(out_dir, "auditoria_corpus_comercio.csv"))
  readr::write_csv(aud_norm,                   file.path(out_dir, "auditoria_normalizacion.csv"))
  readr::write_csv(indice$resumen_rep,         file.path(out_dir, "resumen_representaciones.csv"))
  readr::write_csv(bench_rows,                 file.path(out_dir, "benchmark_tiempos_buscador.csv"))
  readr::write_csv(atributos,                  file.path(out_dir, "atributos_extraidos.csv"))
  readr::write_csv(curva_umbrales,             file.path(out_dir, "curva_umbrales_emparejamiento.csv"))
  readr::write_csv(pares_cands,                file.path(out_dir, "pares_candidatos_todos.csv"))
  readr::write_csv(pares_auto,                 file.path(out_dir, "pares_emparejados_auto.csv"))
  if (nrow(grupos_resumen) > 0) {
    readr::write_csv(grupos_resumen,           file.path(out_dir, "grupos_emparejados_resumen.csv"))
  }
  readr::write_csv(temas_obj$eval_k,           file.path(out_dir, "temas_eval_k.csv"))
  readr::write_csv(temas_obj$temas_info,       file.path(out_dir, "temas_resumen.csv"))
  readr::write_csv(temas_vs_subcat,            file.path(out_dir, "temas_vs_subcategorias.csv"))

  elapsed <- round(proc.time()[["elapsed"]] - t_ini, 2)
  rds_kb  <- round(file.info(rds_path)$size / 1024, 1)
  if (verbose) {
    message(sprintf("[NLP] Reconstruccion completa en %.2f s. Archivo %s = %.1f KB.", elapsed, rds_path, rds_kb))
    message(sprintf("[NLP] Emparejamiento (umbral=%.2f): %d pares totales (%d en ref T2, %d nuevos).",
                    umbral_emparejamiento, nrow(pares_auto), sum(pares_auto$en_ref_t2), sum(!pares_auto$en_ref_t2)))
    message(sprintf("[NLP] Temas descubiertos: k=%d (silueta media=%.4f, varianza LSA=%.1f%%).",
                    temas_obj$k_elegido,
                    temas_obj$eval_k$silueta_media[temas_obj$eval_k$k == temas_obj$k_elegido],
                    100 * temas_obj$var_explicada_lsa))
  }

  invisible(objetos_nlp)
}

# Ejecutar automaticamente si se llama directamente via Rscript reconstruir_nlp.R
if (sys.nframe() == 0L) {
  reconstruir_pipeline_nlp(verbose = TRUE)
}
