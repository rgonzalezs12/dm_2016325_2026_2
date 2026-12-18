# ==============================================================================
# 04_modelamiento_y_shap.R
# Entrenamiento, comparación de modelos (Regresión Ridge vs. XGBoost Histograma)
# e interpretación con valores exactos TreeSHAP sobre el conjunto de prueba.
#
# Salidas en taller_3/resultados/:
#   - comparacion_modelos.rds
#   - metadatos_modelamiento.rds
#   - shap_importancia_tabla.rds
#   - resumen_casos_shap.rds
#   - shap_importancia.png, shap_beeswarm.png
#   - shap_dep_1.png, shap_dep_2.png, shap_dep_3.png
#   - shap_indiv_alto.png, shap_indiv_bajo.png
# ==============================================================================

suppressPackageStartupMessages({
  library(dplyr)
  library(tidyr)
  library(Matrix)
  library(glmnet)
  library(xgboost)
  library(ggplot2)
  library(scales)
})

#' Detecta la propia carpeta taller_3/ buscando taller_3.qmd (--file=, '.', './taller_3')
detectar_dir_taller <- function() {
  args <- commandArgs(trailingOnly = FALSE)
  idx_file <- grep("^--file=", args)
  if (length(idx_file) > 0) {
    ruta_script <- sub("^--file=", "", args[idx_file[1]])
    dir_script <- dirname(normalizePath(ruta_script, winslash = "/", mustWork = FALSE))
    if (file.exists(file.path(dir_script, "taller_3.qmd"))) {
      return(normalizePath(dir_script, winslash = "/", mustWork = TRUE))
    }
  }
  for (cand in c(".", "taller_3")) {
    if (file.exists(file.path(cand, "taller_3.qmd"))) {
      return(normalizePath(cand, winslash = "/", mustWork = TRUE))
    }
  }
  normalizePath(".", winslash = "/", mustWork = TRUE)
}

#' Resuelve data_filtrada/ priorizando taller_3/data_filtrada y luego ../data_filtrada
resolver_dir_datos <- function(dir_taller) {
  cand_interno <- file.path(dir_taller, "data_filtrada")
  cand_padre   <- file.path(dirname(dir_taller), "data_filtrada")
  if (dir.exists(cand_interno)) return(cand_interno)
  if (dir.exists(cand_padre))   return(cand_padre)
  cand_interno
}

calcular_wape <- function(y_real, y_pred) {
  100 * sum(abs(y_real - y_pred), na.rm = TRUE) / sum(y_real, na.rm = TRUE)
}

agrupar_top <- function(tr, te, k = 30) {
  top_k <- names(sort(table(tr), decreasing = TRUE))[seq_len(min(k, length(unique(tr))))]
  tr_g <- ifelse(tr %in% top_k, tr, "Otros")
  te_g <- ifelse(te %in% top_k, te, "Otros")
  niv_f <- unique(c(tr_g, "Otros"))
  list(tr = factor(tr_g, levels = niv_f), te = factor(te_g, levels = niv_f))
}

main <- function() {
  dir_taller <- detectar_dir_taller()
  dir_filtrada <- resolver_dir_datos(dir_taller)
  dir_resultados <- file.path(dir_taller, "resultados")
  dir.create(dir_resultados, recursive = TRUE, showWarnings = FALSE)

  set.seed(2026)

  # 1. Cargar datos limpios y quitar identificadores/redundancias
  ruta_datos <- file.path(dir_filtrada, "sih_rd_limpio_sin_proxies.rds")
  datos <- readRDS(ruta_datos)
  n_total <- nrow(datos)

  cols_quitar <- intersect(names(datos), c("N_AIH", "ANO_CMPT", "MES_CMPT", "proc_rea_desc"))
  datos <- datos %>% select(-all_of(cols_quitar))

  # 2. Partición Train (80%) / Test (20%)
  idx_train <- sample(seq_len(nrow(datos)), size = floor(0.8 * nrow(datos)))
  train_df <- datos[idx_train, ]
  test_df  <- datos[-idx_train, ]
  rm(datos); invisible(gc(verbose = FALSE))

  n_train <- nrow(train_df)
  n_test  <- nrow(test_df)

  y_train <- train_df$VAL_TOT
  y_test  <- test_df$VAL_TOT
  X_train <- train_df %>% select(-VAL_TOT)
  X_test  <- test_df %>% select(-VAL_TOT)
  rm(train_df, test_df); invisible(gc(verbose = FALSE))

  # 3. Imputación numérica y limpieza de categóricas (parámetros solo de train)
  cat_cols <- names(X_train)[sapply(X_train, function(x) is.character(x) || is.factor(x))]
  num_cols <- setdiff(names(X_train), cat_cols)

  for (col in num_cols) {
    med <- median(X_train[[col]], na.rm = TRUE)
    if (is.na(med)) med <- 0
    X_train[[col]][is.na(X_train[[col]])] <- med
    X_test[[col]][is.na(X_test[[col]])]   <- med
  }

  for (col in cat_cols) {
    X_train[[col]] <- ifelse(is.na(X_train[[col]]), "Desconocido", as.character(X_train[[col]]))
    X_test[[col]]  <- ifelse(is.na(X_test[[col]]), "Desconocido", as.character(X_test[[col]]))
  }

  # 4. MODELO 1: Regresión Ridge (línea base)
  message("Entrenando Modelo 1: Regresión Ridge...")
  X_tr_glm <- X_train
  X_te_glm <- X_test
  for (col in cat_cols) {
    g <- agrupar_top(X_tr_glm[[col]], X_te_glm[[col]], k = 30)
    X_tr_glm[[col]] <- g$tr
    X_te_glm[[col]] <- g$te
  }

  sp_train <- sparse.model.matrix(~ . - 1, data = X_tr_glm)
  sp_test  <- sparse.model.matrix(~ . - 1, data = X_te_glm)

  mod_ridge  <- cv.glmnet(sp_train, log1p(y_train), alpha = 0, nfolds = 3)
  pred_ridge <- pmax(0, expm1(as.numeric(predict(mod_ridge, sp_test, s = "lambda.min"))))
  wape_ridge <- calcular_wape(y_test, pred_ridge)
  rm(sp_train, sp_test, X_tr_glm, X_te_glm); invisible(gc(verbose = FALSE))

  # 5. Codificación enriquecida sin fuga (Out-Of-Fold Target Encoding en train)
  message("Calculando Out-Of-Fold Target Encoding sin fuga...")
  X_train_xgb <- X_train
  X_test_xgb  <- X_test
  mapa_origen <- setNames(names(X_train), names(X_train))

  folds <- sample(rep(1:5, length.out = nrow(X_train)))
  global_mean <- mean(y_train)
  global_med  <- median(y_train)
  suavizado   <- 10

  for (col in cat_cols) {
    tr_v <- X_train[[col]]
    te_v <- X_test[[col]]
    niv  <- unique(tr_v)

    X_train_xgb[[col]] <- as.numeric(factor(tr_v, levels = niv))
    X_test_xgb[[col]]  <- as.numeric(factor(te_v, levels = niv))

    if (length(niv) > 3) {
      te_tr_mean <- numeric(length(tr_v))
      te_tr_med  <- numeric(length(tr_v))

      for (f in 1:5) {
        idx_in  <- which(folds != f)
        idx_out <- which(folds == f)
        stats_f <- data.frame(cat = tr_v[idx_in], y = y_train[idx_in]) %>%
          group_by(cat) %>%
          summarise(
            n = n(),
            m_val = (sum(y) + suavizado * global_mean) / (n + suavizado),
            med_val = (n * median(y) + suavizado * global_med) / (n + suavizado),
            .groups = "drop"
          )
        m_map   <- setNames(stats_f$m_val, stats_f$cat)
        med_map <- setNames(stats_f$med_val, stats_f$cat)

        vals_out <- tr_v[idx_out]
        te_tr_mean[idx_out] <- ifelse(vals_out %in% names(m_map), m_map[vals_out], global_mean)
        te_tr_med[idx_out]  <- ifelse(vals_out %in% names(med_map), med_map[vals_out], global_med)
      }

      stats_full <- data.frame(cat = tr_v, y = y_train) %>%
        group_by(cat) %>%
        summarise(
          n = n(),
          m_val = (sum(y) + suavizado * global_mean) / (n + suavizado),
          med_val = (n * median(y) + suavizado * global_med) / (n + suavizado),
          freq_log = log1p(n()),
          .groups = "drop"
        )
      m_full    <- setNames(stats_full$m_val, stats_full$cat)
      med_full  <- setNames(stats_full$med_val, stats_full$cat)
      freq_full <- setNames(stats_full$freq_log, stats_full$cat)

      col_m    <- paste0("te_mean__", col)
      col_med  <- paste0("te_med__", col)
      col_freq <- paste0("te_freq__", col)

      X_train_xgb[[col_m]]    <- te_tr_mean
      X_test_xgb[[col_m]]     <- ifelse(te_v %in% names(m_full), m_full[te_v], global_mean)

      X_train_xgb[[col_med]]  <- te_tr_med
      X_test_xgb[[col_med]]   <- ifelse(te_v %in% names(med_full), med_full[te_v], global_med)

      X_train_xgb[[col_freq]] <- ifelse(tr_v %in% names(freq_full), freq_full[tr_v], 0)
      X_test_xgb[[col_freq]]  <- ifelse(te_v %in% names(freq_full), freq_full[te_v], 0)

      mapa_origen[col_m]    <- col
      mapa_origen[col_med]  <- col
      mapa_origen[col_freq] <- col
    }
  }

  # 6. MODELO 2: XGBoost (Histograma + L1 con validación interna para early stopping)
  message("Entrenando Modelo 2: XGBoost Histograma + L1...")
  mat_train <- as.matrix(X_train_xgb)
  mat_test  <- as.matrix(X_test_xgb)
  rm(X_train_xgb, X_test_xgb); invisible(gc(verbose = FALSE))

  idx_val_int <- sample(seq_len(nrow(mat_train)), size = floor(0.1 * nrow(mat_train)))
  dtr_sub     <- xgb.DMatrix(data = mat_train[-idx_val_int, , drop = FALSE], label = y_train[-idx_val_int])
  dval_int    <- xgb.DMatrix(data = mat_train[idx_val_int, , drop = FALSE], label = y_train[idx_val_int])
  dtrain_full <- xgb.DMatrix(data = mat_train, label = y_train)
  dtest       <- xgb.DMatrix(data = mat_test, label = y_test)
  rm(mat_train); invisible(gc(verbose = FALSE))

  params_xgb <- list(
    objective = "reg:absoluteerror",
    eval_metric = "mae",
    tree_method = "hist",
    max_depth = 10,
    eta = 0.05,
    subsample = 0.85,
    colsample_bytree = 0.85,
    min_child_weight = 20,
    nthread = min(4L, max(1L, parallel::detectCores() - 1L))
  )

  mod_cv <- xgb.train(
    params = params_xgb,
    data = dtr_sub,
    nrounds = 1200,
    evals = list(val = dval_int),
    early_stopping_rounds = 50,
    verbose = 0
  )
  rm(dtr_sub, dval_int); invisible(gc(verbose = FALSE))

  mejor_ronda <- if (!is.null(mod_cv$best_iteration)) mod_cv$best_iteration else 800
  mod_xgb <- xgb.train(
    params = params_xgb,
    data = dtrain_full,
    nrounds = mejor_ronda,
    verbose = 0
  )

  pred_xgb_train <- pmax(0, as.numeric(predict(mod_xgb, dtrain_full)))
  wape_xgb_train <- calcular_wape(y_train, pred_xgb_train)
  rm(dtrain_full, pred_xgb_train); invisible(gc(verbose = FALSE))

  pred_xgb <- pmax(0, as.numeric(predict(mod_xgb, dtest)))
  wape_xgb <- calcular_wape(y_test, pred_xgb)

  tabla_modelos <- data.frame(
    Modelo = c("Regresión Ridge (log-VAL_TOT)", "XGBoost (Histograma + L1 + Target Enc.)"),
    WAPE_Test_Pct = round(c(wape_ridge, wape_xgb), 2),
    MAE_Reales = round(c(mean(abs(y_test - pred_ridge)), mean(abs(y_test - pred_xgb))), 2),
    RMSE_Reales = round(c(sqrt(mean((y_test - pred_ridge)^2)), sqrt(mean((y_test - pred_xgb)^2))), 2)
  )

  saveRDS(tabla_modelos, file.path(dir_resultados, "comparacion_modelos.rds"))

  # 7. Valores SHAP agregados por variable original (muestra de 3,000 casos en test)
  message("Calculando valores TreeSHAP en muestra de test...")
  n_shap <- min(3000L, nrow(mat_test))
  idx_shap <- sample(seq_len(nrow(mat_test)), size = n_shap)
  mat_shap <- mat_test[idx_shap, , drop = FALSE]
  dshap    <- xgb.DMatrix(data = mat_shap)

  shap_raw <- tryCatch(
    predict(mod_xgb, dshap, predcontrib = TRUE),
    error = function(e) predict(mod_xgb, dshap, type = "contrib")
  )

  bias_val <- as.numeric(shap_raw[1, ncol(shap_raw)])
  shap_sub <- shap_raw[, -ncol(shap_raw), drop = FALSE]
  colnames(shap_sub) <- colnames(mat_shap)

  vars_orig <- unique(mapa_origen[colnames(shap_sub)])
  shap_mat <- sapply(vars_orig, function(v) {
    cols_v <- names(mapa_origen)[mapa_origen == v]
    rowSums(shap_sub[, cols_v, drop = FALSE])
  })

  imp_global <- data.frame(
    Variable = colnames(shap_mat),
    SHAP_Abs_Medio = round(colMeans(abs(shap_mat)), 4),
    stringsAsFactors = FALSE
  ) %>% arrange(desc(SHAP_Abs_Medio))

  saveRDS(imp_global, file.path(dir_resultados, "shap_importancia_tabla.rds"))
  top12_vars <- imp_global$Variable[1:12]
  top2_vars  <- imp_global$Variable[1:2]

  fmt_reales <- label_dollar(prefix = "R$ ", big.mark = ".", decimal.mark = ",")

  # 7A. Importancia global
  g_imp <- imp_global %>%
    slice_head(n = 12) %>%
    ggplot(aes(x = reorder(Variable, SHAP_Abs_Medio), y = SHAP_Abs_Medio)) +
    geom_col(fill = "#1f618d") +
    coord_flip() +
    labs(
      title = "Importancia global de variables (SHAP medio absoluto)",
      x = NULL,
      y = "Impacto medio en el costo predicho |SHAP| (Reales)"
    ) +
    theme_minimal()
  ggsave(file.path(dir_resultados, "shap_importancia.png"), g_imp, width = 8, height = 5, dpi = 150)

  # 7B. Beeswarm
  df_bee <- lapply(top12_vars, function(v) {
    col_ref <- if (paste0("te_med__", v) %in% colnames(mat_shap)) paste0("te_med__", v) else v
    x_val <- mat_shap[, col_ref]
    rango <- range(x_val, na.rm = TRUE)
    x_norm <- if (diff(rango) == 0) 0.5 else (x_val - rango[1]) / diff(rango)
    data.frame(Variable = v, SHAP = shap_mat[, v], Valor_Norm = x_norm)
  }) %>% bind_rows()

  df_bee$Variable <- factor(df_bee$Variable, levels = rev(top12_vars))

  g_bee <- ggplot(df_bee, aes(x = SHAP, y = Variable, color = Valor_Norm)) +
    geom_jitter(height = 0.22, alpha = 0.45, size = 1) +
    scale_color_gradient(low = "#2e86c1", high = "#cb4335", name = "Nivel\n(Bajo -> Alto)") +
    geom_vline(xintercept = 0, linetype = "dashed", color = "grey40") +
    labs(
      title = "Gráfico Beeswarm de valores SHAP (Top 12 variables)",
      x = "Contribución SHAP al costo predicho (Reales)",
      y = NULL
    ) +
    theme_minimal()
  ggsave(file.path(dir_resultados, "shap_beeswarm.png"), g_bee, width = 8.5, height = 5.5, dpi = 150)

  # 7C. Tres gráficos de dependencia (top 2 + UTI_MES_TO o DIAS_PERM)
  hacer_dependencia <- function(var_x, var_color) {
    usa_te_x <- paste0("te_med__", var_x) %in% colnames(mat_shap)
    usa_te_c <- paste0("te_med__", var_color) %in% colnames(mat_shap)
    es_cat_discreta <- (!usa_te_x) && (var_x %in% cat_cols)

    col_x <- if (usa_te_x) paste0("te_med__", var_x) else var_x
    col_c <- if (usa_te_c) paste0("te_med__", var_color) else var_color

    etiqueta_x <- if (usa_te_x) {
      sprintf("%s — costo mediano histórico codificado (R$)", var_x)
    } else if (es_cat_discreta) {
      sprintf("%s (categoría DATASUS)", var_x)
    } else if (var_x == "UTI_MES_TO") {
      "UTI_MES_TO (días en UCI)"
    } else if (var_x == "DIAS_PERM") {
      "DIAS_PERM (días de permanencia)"
    } else {
      sprintf("%s (escala original)", var_x)
    }

    etiqueta_c <- if (usa_te_c) {
      sprintf("%s\n(mediana hist. R$)", var_color)
    } else {
      var_color
    }

    x_vals <- if (es_cat_discreta) {
      factor(X_test[[var_x]][idx_shap])
    } else {
      mat_shap[, col_x]
    }

    df_d <- data.frame(
      x = x_vals,
      shap = shap_mat[, var_x],
      color_v = mat_shap[, col_c]
    )

    capa_pts <- if (es_cat_discreta) {
      geom_jitter(width = 0.16, height = 0, alpha = 0.45, size = 1.3)
    } else {
      geom_point(alpha = 0.45, size = 1.3)
    }

    p <- ggplot(df_d, aes(x = x, y = shap, color = color_v)) +
      capa_pts +
      scale_color_viridis_c(name = etiqueta_c) +
      geom_hline(yintercept = 0, linetype = "dashed", color = "grey40") +
      labs(
        title = paste("Dependencia SHAP:", var_x),
        x = etiqueta_x,
        y = paste("Valor SHAP para", var_x, "(Reales)")
      ) +
      theme_minimal()

    if (usa_te_x) {
      p <- p + scale_x_continuous(labels = fmt_reales)
    }
    p
  }

  var_dep3 <- if (!("UTI_MES_TO" %in% top2_vars)) "UTI_MES_TO" else "DIAS_PERM"
  var_dep3_color <- if (var_dep3 == "UTI_MES_TO") "DIAS_PERM" else "UTI_MES_TO"

  ggsave(file.path(dir_resultados, "shap_dep_1.png"),
         hacer_dependencia(top2_vars[1], top2_vars[2]), width = 7.5, height = 4.5, dpi = 150)
  ggsave(file.path(dir_resultados, "shap_dep_2.png"),
         hacer_dependencia(top2_vars[2], top2_vars[1]), width = 7.5, height = 4.5, dpi = 150)
  ggsave(file.path(dir_resultados, "shap_dep_3.png"),
         hacer_dependencia(var_dep3, var_dep3_color), width = 7.5, height = 4.5, dpi = 150)

  # 7D. Explicación individual: 1 costo alto y 1 costo bajo
  y_sub    <- y_test[idx_shap]
  pred_sub <- pred_xgb[idx_shap]
  idx_alto <- which.max(y_sub)
  idx_bajo <- which.min(y_sub)

  extraer_caso_shap <- function(fila_idx, tipo_caso) {
    contrib <- shap_mat[fila_idx, ]
    vals <- vapply(
      X_test[idx_shap[fila_idx], names(contrib), drop = FALSE],
      function(z) as.character(z[1]),
      character(1)
    )
    df_c <- data.frame(
      Variable = names(contrib),
      Valor = unname(vals),
      SHAP = as.numeric(contrib),
      stringsAsFactors = FALSE
    ) %>%
      arrange(desc(abs(SHAP)))

    list(
      tipo = tipo_caso,
      costo_real = round(y_sub[fila_idx], 2),
      costo_predicho = round(pred_sub[fila_idx], 2),
      valor_base = round(bias_val, 2),
      top3 = df_c %>% slice_head(n = 3) %>% mutate(SHAP = round(SHAP, 2)),
      top10 = df_c %>% slice_head(n = 10) %>% mutate(SHAP = round(SHAP, 2))
    )
  }

  graficar_individual <- function(caso, titulo) {
    df_i <- caso$top10 %>%
      mutate(
        Etiqueta = paste0(Variable, " = ", Valor),
        Signo = ifelse(SHAP >= 0, "Aumenta costo", "Reduce costo")
      )

    ggplot(df_i, aes(x = reorder(Etiqueta, SHAP), y = SHAP, fill = Signo)) +
      geom_col() +
      coord_flip() +
      scale_fill_manual(values = c("Aumenta costo" = "#cb4335", "Reduce costo" = "#2e86c1")) +
      labs(
        title = titulo,
        subtitle = sprintf("Costo real: R$ %.2f | Predicho: R$ %.2f | Base: R$ %.2f",
                           caso$costo_real, caso$costo_predicho, caso$valor_base),
        x = NULL,
        y = "Contribución SHAP (Reales)"
      ) +
      theme_minimal()
  }

  caso_alto <- extraer_caso_shap(idx_alto, "alto")
  caso_bajo <- extraer_caso_shap(idx_bajo, "bajo")

  saveRDS(
    list(alto = caso_alto, bajo = caso_bajo),
    file.path(dir_resultados, "resumen_casos_shap.rds")
  )

  ggsave(file.path(dir_resultados, "shap_indiv_alto.png"),
         graficar_individual(caso_alto, "Explicación individual: Internación de costo ALTO"),
         width = 8.5, height = 5, dpi = 150)
  ggsave(file.path(dir_resultados, "shap_indiv_bajo.png"),
         graficar_individual(caso_bajo, "Explicación individual: Internación de costo BAJO"),
         width = 8.5, height = 5, dpi = 150)

  metadatos_mod <- list(
    n_total = n_total,
    n_train = n_train,
    n_test = n_test,
    n_shap_muestra = n_shap,
    mejor_ronda_xgb = mejor_ronda,
    wape_xgb_train = round(wape_xgb_train, 2),
    wape_xgb_test = round(wape_xgb, 2),
    wape_ridge_test = round(wape_ridge, 2),
    valor_base_shap = round(bias_val, 2),
    var_dep_1 = top2_vars[1],
    var_dep_2 = top2_vars[2],
    var_dep_3 = var_dep3
  )
  saveRDS(metadatos_mod, file.path(dir_resultados, "metadatos_modelamiento.rds"))

  cat("\n=== TABLA COMPARATIVA DE MODELOS (TEST) ===\n")
  print(tabla_modelos)
  cat(sprintf("WAPE XGBoost Train: %.2f%% | Test: %.2f%%\n", wape_xgb_train, wape_xgb))
  cat("\nTop 5 variables SHAP:\n")
  print(head(imp_global, 5))
}

if (sys.nframe() == 0) {
  main()
}
