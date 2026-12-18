# =============================================================================
# 04_modelamiento.R · v14
# -----------------------------------------------------------------------------
# FIX DE HONESTIDAD (bug de v12/v13):
#   - v12 reportaba WAPE_valid con el modelo REFIT (train+valid) → 9.5% in-sample.
#     El honesto es con el modelo de FASE-1 (train solo) → ~15.1%.
#   - v13 calibraba con esa métrica in-sample y por eso empeoraba el test.
#
# v14 pipeline:
#   1. FASE-1: train-only con early stopping → predice valid HONESTO (~15.1%)
#   2. FASE-2: refit train+valid → predice test (el número que se reporta)
#   3. Calibración (scale + piecewise) se aprende en valid-FASE-1
#      y se aplica a test-FASE-2.
#   4. Ensembles también calibrados sobre valid-FASE-1.
#
# Reporte de 4 bloques por modelo base:
#   raw       (sin calibrar)
#   scale     (× s_opt aprendido en valid-f1)
#   piecewise (× ratio por tramo aprendido en valid-f1)
#   (para ensembles el equivalente)
#
# VARS: v12 (v10 + is_principal, sin rareza — v13 mostró que no aportó)
# =============================================================================

`%||%` <- function(a, b) if (is.null(a)) b else a
source("config.R")
suppressPackageStartupMessages({ library(dplyr); library(xgboost) })

wape <- function(y, p) 100 * sum(abs(y - p)) / sum(y)
piso <- function(p, min_val = 50) pmax(p, min_val)

# Escala WAPE-óptima: grid amplio (0.90–1.10) y piso aplicado
escala_wape <- function(y, p, grid = seq(0.90, 1.10, by = 0.01)) {
  w <- sapply(grid, function(s) sum(abs(y - piso(s * p))) / sum(y))
  grid[which.min(w)]
}

# Calibración piecewise: aprende ratio y_total/pred_total por tramo de pred
# y lo aplica. Suaviza con razón global (evita sobreajuste).
calibrar_tramos <- function(pred_cal, y_cal, pred_test, n_tramos = 10, smooth = TRUE) {
  breaks <- unique(quantile(pred_cal, seq(0, 1, length.out = n_tramos + 1)))
  if (length(breaks) < 3) return(pred_test)
  bin_cal <- cut(pred_cal, breaks, include.lowest = TRUE, labels = FALSE)
  bin_te  <- cut(pred_test, breaks, include.lowest = TRUE, labels = FALSE)
  
  n_por_tramo <- sapply(seq_len(n_tramos), function(k) sum(!is.na(bin_cal) & bin_cal == k))
  ratio_tramo <- sapply(seq_len(n_tramos), function(k) {
    idx <- !is.na(bin_cal) & bin_cal == k
    if (sum(idx) < 50) return(1)
    sum(y_cal[idx]) / sum(pred_cal[idx])
  })
  ratio_global <- sum(y_cal) / sum(pred_cal)
  
  if (smooth) {
    w <- n_por_tramo / (n_por_tramo + 500)
    ratio_tramo <- w * ratio_tramo + (1 - w) * ratio_global
  }
  
  r_te <- ratio_tramo[bin_te]
  r_te[is.na(r_te)] <- ratio_global
  piso(pred_test * r_te)
}

# ---- VARS (v12, sin rareza) -----------------------------------------------
VARS <- list(
  ingreso = c("edad", "sexo", "edad_x_sexo", "raza", "caracter", "uf", "region",
              "mes_cmpt", "res_diff_uf", "diag4"),
  hosp = c("nat_jur", "gestao", "espec", "regct_cat", "gestor_tp_cat",
           "log_n_uti", "tiene_uti_cap", "log_n_camas"),  # sin es_hosp_general  # +CNES
  post    = c("DIAS_PERM", "log1p_dias", "dias_exceso_7", "usa_uti", "dias_uti",
              "dias_x_uti", "marca_uti", "muerte",
              "qt_diarias_ln", "qt_diarias_diff", "diar_acom_ln",
              "is_longa_perm", "is_principal", "cobranca_cat"),
  dxsec   = c("n_dx_sec", "dm", "hta", "icc", "renal", "choque", "dx_sec_cap"),
  proc    = c("proc_te", "procsol_te", "proc_n", "cambio_proc", "atencion_urgencia",
              "is_complex", "is_angio", "is_stent", "faec_flag",
              "proc_te_x_uti", "proc_te_x_dias", "proc_te_x_proc_n",
              "is_complex_x_uti", "is_angio_x_dias", "proc_te_x_edad",
              "is_complex_x_edad"))
ESCENARIOS <- list(
  A_con_proc     = unlist(VARS),
  B_sin_proc     = unlist(VARS[c("ingreso", "hosp", "post", "dxsec")]),
  C_solo_ingreso = unlist(VARS[c("ingreso", "hosp")]))

# ---- TE y helpers ---------------------------------------------------------
agrupar_raros <- function(x, tr, min_n = 50) {
  tb <- table(x[tr]); keep <- names(tb)[tb >= min_n]
  factor(ifelse(x %in% keep, x, "Otro"))
}
te_fit <- function(cod, ylog, k = 20) {
  d <- data.frame(cod, ylog) |> group_by(cod) |>
    summarise(n = n(), m = mean(ylog), .groups = "drop")
  g <- mean(ylog); d$te <- (d$n * d$m + k * g) / (d$n + k)
  list(tab = d, g = g)
}
te_apply <- function(f, cod) { o <- f$tab$te[match(cod, f$tab$cod)]; o[is.na(o)] <- f$g; o }
te_oof <- function(cod, ylog, folds = 5) {
  fo <- sample(rep(seq_len(folds), length.out = length(cod))); o <- numeric(length(cod))
  for (j in seq_len(folds)) o[fo == j] <- te_apply(te_fit(cod[fo != j], ylog[fo != j]), cod[fo == j])
  o
}

# ---- Preparar base (idéntico a v12) ---------------------------------------
preparar <- function() {
  f_full <- file.path(CFG3$dir_datos, "base_modelo_final.rds")
  f_pack <- file.path(CFG3$dir_datos, "taller_3_data.rds")
  if (!file.exists(f_full) && !file.exists(f_pack))
    stop("No existe ni base_modelo_final.rds ni taller_3_data.rds en ", CFG3$dir_datos)
  b <- readRDS(if (file.exists(f_full)) f_full else f_pack)
  set.seed(CFG3$semilla); h <- unique(b$CNES)
  g <- sample(c("train", "valid", "test"), length(h), TRUE, c(.6, .2, .2))
  b$part <- g[match(b$CNES, h)]
  tr <- b$part == "train"
  
  ds <- intersect(paste0("DIAGSEC", 1:9), names(b))
  M  <- sapply(b[ds], function(x) ifelse(is.na(x) | x == "", NA_character_,
                                         toupper(substr(x, 1, 3))))
  tiene <- function(pat) as.integer(rowSums(matrix(grepl(pat, M), nrow = nrow(M))) > 0)
  b$n_dx_sec <- rowSums(!is.na(M)); b$dm <- tiene("^E1[0-4]$"); b$hta <- tiene("^I1[0-5]$")
  b$icc <- tiene("^I50$"); b$renal <- tiene("^N1[789]$"); b$choque <- tiene("^R57$")
  b$dx_sec_cap <- ifelse(is.na(M[, 1]), "Ninguno", substr(M[, 1], 1, 1)); rm(M)
  
  b <- b |> mutate(
    atencion_urgencia = as.integer(PROC_REA == "0301060088"),
    cambio_proc       = as.integer(PROC_SOLIC != PROC_REA),
    marca_uti = MARCA_UTI, nat_jur = NAT_JUR, gestao = GESTAO, espec = ESPEC,
    DIAS_PERM = as.numeric(DIAS_PERM),
    dias_uti  = coalesce(dias_uti, 0),
    usa_uti   = coalesce(usa_uti, 0L),
    is_complex = as.integer(grepl("^0406",   PROC_REA)),
    is_angio   = as.integer(grepl("^0406030", PROC_REA)),
    is_stent   = as.integer(PROC_REA == "0406010935"),
    faec_flag  = as.integer(FINANC == "04" & COMPLEX == "03"),
    log1p_dias    = log1p(pmax(DIAS_PERM, 0)),
    dias_exceso_7 = pmax(DIAS_PERM - 7, 0),
    edad_x_sexo   = edad * (sexo == "Masculino"),
    dias_x_uti    = DIAS_PERM * usa_uti,
    is_principal  = as.integer(as.character(IDENT) == "1"),
    is_longa_perm = as.integer(as.character(IDENT) == "5"),
    qt_diarias_num  = suppressWarnings(as.numeric(QT_DIARIAS)),
    qt_diarias_ln   = log1p(coalesce(qt_diarias_num, 0)),
    qt_diarias_diff = coalesce(qt_diarias_num, DIAS_PERM) - DIAS_PERM,
    diar_acom_num   = suppressWarnings(as.numeric(DIAR_ACOM)),
    diar_acom_ln    = log1p(coalesce(diar_acom_num, 0)),
    cobranca_cat    = as.character(COBRANCA),
    regct_cat       = as.character(REGCT),
    gestor_tp_cat   = as.character(GESTOR_TP),
    diag4           = substr(DIAG_PRINC, 1, 4),
    res_diff_uf     = as.integer(substr(MUNIC_RES, 1, 2) != substr(MUNIC_MOV, 1, 2))
  )
  
  b <- b |> mutate(across(
    c(sexo, raza, caracter, uf, region, dx_sec_cap, marca_uti, nat_jur, gestao,
      espec, regct_cat, gestor_tp_cat, cobranca_cat, diag4),
    ~ agrupar_raros(ifelse(is.na(.x), "ND", as.character(.x)), tr)
  )) |> mutate(across(where(is.numeric), ~ coalesce(.x, median(.x, na.rm = TRUE))))
  
  tr <- b$part == "train"; ylog <- log(b$VAL_TOT)
  for (par in list(c("PROC_REA", "proc_te"), c("PROC_SOLIC", "procsol_te"))) {
    cod <- b[[par[1]]]; o <- numeric(nrow(b))
    o[tr]  <- te_oof(cod[tr], ylog[tr])
    o[!tr] <- te_apply(te_fit(cod[tr], ylog[tr]), cod[!tr])
    b[[par[2]]] <- o
  }
  fr <- table(b$PROC_REA[tr])
  b$proc_n <- log1p(as.numeric(fr[b$PROC_REA])); b$proc_n[is.na(b$proc_n)] <- 0
  
  b <- b |> mutate(
    proc_te_x_uti     = proc_te * usa_uti,
    proc_te_x_dias    = proc_te * pmax(DIAS_PERM, 0),
    proc_te_x_proc_n  = proc_te * proc_n,
    is_complex_x_uti  = is_complex * usa_uti,
    is_angio_x_dias   = is_angio * pmax(DIAS_PERM, 0),
    proc_te_x_edad    = proc_te * edad,
    is_complex_x_edad = is_complex * edad
  )
  
  cat("Hospitales:", paste(names(table(tapply(b$part, b$CNES, `[`, 1))),
                           table(tapply(b$part, b$CNES, `[`, 1)),
                           sep = "=", collapse = " | "), "\n")
  b
}

# ---- XGBoost --------------------------------------------------------------
xgb_early <- function(X, ytarget, part, objetivo, extra_params = list()) {
  prm <- modifyList(list(
    objective = objetivo, eta = 0.02, max_depth = 9, subsample = 0.85,
    colsample_bytree = 0.75, min_child_weight = 8, lambda = 3,
    eval_metric = "mae"), extra_params)
  dtr <- xgb.DMatrix(X[part == "train", , drop = FALSE], label = ytarget[part == "train"])
  dva <- xgb.DMatrix(X[part == "valid", , drop = FALSE], label = ytarget[part == "valid"])
  args <- list(params = prm, data = dtr, nrounds = 5000,
               early_stopping_rounds = 300, verbose = 0)
  args[[if ("evals" %in% names(formals(xgboost::xgb.train))) "evals" else "watchlist"]] <-
    list(valid = dva)
  do.call(xgboost::xgb.train, args)
}

xgb_bagged_refit <- function(X, ytarget, best_iter, objetivo, n_bags = 2,
                             retrain_factor = 1.30, extra_params = list()) {
  prm <- modifyList(list(
    objective = objetivo, eta = 0.02, max_depth = 9, subsample = 0.85,
    colsample_bytree = 0.75, min_child_weight = 8, lambda = 3,
    eval_metric = "mae"), extra_params)
  d_full <- xgb.DMatrix(X, label = ytarget)
  nr <- max(round(best_iter * retrain_factor), 100)
  lapply(seq_len(n_bags), function(s) {
    xgboost::xgb.train(params = modifyList(prm, list(seed = 1000 + s)),
                       data = d_full, nrounds = nr, verbose = 0)
  })
}
bagged_predict <- function(bags, X) {
  D <- xgb.DMatrix(X); rowMeans(sapply(bags, function(m) predict(m, D)))
}

# =============================================================================
# correr_modelos v14
# =============================================================================
correr_modelos <- function(escenarios = names(ESCENARIOS), n_bags = 2,
                           retrain_factor = 1.30, n_tramos_calib = 10) {
  cat("[04_modelamiento.R v14 · validación honesta + calibración transferible]\n")
  b <- preparar(); y <- b$VAL_TOT
  tr <- b$part == "train"; va <- b$part == "valid"; te <- b$part == "test"
  in_dev <- tr | va
  
  cfg_list <- list(
    gamma = list(obj = "reg:gamma",          params = list(), log_target = FALSE),
    mae   = list(obj = "reg:absoluteerror",  params = list(), log_target = FALSE),
    q055  = list(obj = "reg:quantileerror",  params = list(quantile_alpha = 0.55), log_target = FALSE),
    log   = list(obj = "reg:absoluteerror",  params = list(), log_target = TRUE))
  base_names <- names(cfg_list)
  res <- list(); tab <- list()
  
  for (esc in escenarios) {
    cat("\n== Escenario", esc, "(", length(ESCENARIOS[[esc]]), "variables ) ==\n")
    X     <- model.matrix(~ . - 1, data = b[ESCENARIOS[[esc]]])
    X_tr  <- X[tr, , drop = FALSE]; X_va <- X[va, , drop = FALSE]
    X_te  <- X[te, , drop = FALSE]; X_dev <- X[in_dev, , drop = FALSE]
    y_tr <- y[tr]; y_va <- y[va]; y_te <- y[te]; y_dev <- y[in_dev]
    
    # ---- FASE 1: early stopping, guardar modelos (para validación honesta) ----
    mods_early <- list(); best_iters <- list()
    for (nm in base_names) {
      cfg <- cfg_list[[nm]]
      yt <- if (cfg$log_target) log(pmax(y, 1)) else y
      m <- xgb_early(X, yt, b$part, cfg$obj, cfg$params)
      mods_early[[nm]] <- m
      bi <- m$best_iteration %||%
        tryCatch(as.integer(xgboost::xgb.attr(m, "best_iteration")),
                 error = function(e) NULL)
      best_iters[[nm]] <- as.integer(bi %||% 500)
    }
    cat("  best_iters:", paste(sprintf("%s=%d", base_names, unlist(best_iters)),
                               collapse = ", "), "\n")
    
    # ---- FASE 2: refit sobre train+valid ----
    mods_bag <- list()
    for (nm in base_names) {
      cfg <- cfg_list[[nm]]
      yt_dev <- if (cfg$log_target) log(pmax(y_dev, 1)) else y_dev
      mods_bag[[nm]] <- xgb_bagged_refit(X_dev, yt_dev, best_iters[[nm]], cfg$obj,
                                         n_bags = n_bags, retrain_factor = retrain_factor,
                                         extra_params = cfg$params)
    }
    
    # ---- Predicciones HONESTAS ----
    # valid: modelo fase-1 (train solo, NO vio valid)  → honesto
    # test : modelo fase-2 (train+valid, NO vio test)  → honesto
    base_va_p1 <- sapply(base_names, function(nm) {
      p <- predict(mods_early[[nm]], xgb.DMatrix(X_va))
      if (cfg_list[[nm]]$log_target) p <- exp(p)
      piso(p) })
    base_te_p2 <- sapply(base_names, function(nm) {
      p <- bagged_predict(mods_bag[[nm]], X_te)
      if (cfg_list[[nm]]$log_target) p <- exp(p)
      piso(p) })
    colnames(base_va_p1) <- base_names; colnames(base_te_p2) <- base_names
    
    # ---- Reporte: raw / + scale / + piecewise (calibrados en valid-F1) ----
    rows <- list()
    
    for (nm in base_names) {
      p_va <- base_va_p1[, nm]
      p_te <- base_te_p2[, nm]
      
      # (a) raw
      rows[[length(rows) + 1]] <- data.frame(
        modelo = paste(nm, "raw"),
        WAPE_valid = wape(y_va, p_va),
        WAPE_test = wape(y_te, p_te))
      
      # (b) scale: s aprendido en (y_va, p_va), aplicado a ambos
      s <- escala_wape(y_va, p_va)
      rows[[length(rows) + 1]] <- data.frame(
        modelo = paste(nm, "+ scale"),
        WAPE_valid = wape(y_va, piso(s * p_va)),
        WAPE_test = wape(y_te, piso(s * p_te)))
      
      # (c) piecewise: ratios aprendidos en (p_va, y_va), aplicados a p_te
      p_va_pc <- calibrar_tramos(p_va, y_va, p_va, n_tramos = n_tramos_calib, smooth = TRUE)
      p_te_pc <- calibrar_tramos(p_va, y_va, p_te, n_tramos = n_tramos_calib, smooth = TRUE)
      rows[[length(rows) + 1]] <- data.frame(
        modelo = paste(nm, "+ piecewise"),
        WAPE_valid = wape(y_va, p_va_pc),
        WAPE_test = wape(y_te, p_te_pc))
    }
    
    # ---- Ensembles (mae+q055)/2 con scale ----
    ens_va <- piso((base_va_p1[, "mae"] + base_va_p1[, "q055"]) / 2)
    ens_te <- piso((base_te_p2[, "mae"] + base_te_p2[, "q055"]) / 2)
    s_ens <- escala_wape(y_va, ens_va)
    rows[[length(rows) + 1]] <- data.frame(
      modelo = "(mae+q055)/2 + scale",
      WAPE_valid = wape(y_va, piso(s_ens * ens_va)),
      WAPE_test = wape(y_te, piso(s_ens * ens_te)))
    
    # Ensemble con piecewise
    ens_va_pc <- calibrar_tramos(ens_va, y_va, ens_va, n_tramos = n_tramos_calib, smooth = TRUE)
    ens_te_pc <- calibrar_tramos(ens_va, y_va, ens_te, n_tramos = n_tramos_calib, smooth = TRUE)
    rows[[length(rows) + 1]] <- data.frame(
      modelo = "(mae+q055)/2 + piecewise",
      WAPE_valid = wape(y_va, ens_va_pc),
      WAPE_test = wape(y_te, ens_te_pc))
    
    tab_esc <- do.call(rbind, rows); tab[[esc]] <- tab_esc
    print(tab_esc, row.names = FALSE)
    cat(sprintf("  scale optimo: mae=%.2f q055=%.2f ens=%.2f\n",
                escala_wape(y_va, base_va_p1[, "mae"]),
                escala_wape(y_va, base_va_p1[, "q055"]),
                s_ens))
    
    # ---- Guardar para SHAP ----
    mejor <- base_names[which.min(sapply(base_names, function(nm) wape(y_va, base_va_p1[, nm])))]
    pred_shap <- list()
    for (nm in base_names) {
      p <- predict(mods_early[[nm]], xgb.DMatrix(X_te))
      if (cfg_list[[nm]]$log_target) p <- exp(p)
      pred_shap[[nm]] <- piso(p)
    }
    
    res[[esc]] <- list(
      modelos_early = mods_early, modelos_bagged = mods_bag,
      modelos = lapply(mods_bag, `[[`, 1),
      mejor = mejor, modelo_shap = mods_early[[mejor]],
      base_pred_te = base_te_p2, base_pred_va = base_va_p1,
      X_test = X_te, y_test = y_te, X_valid = X_va, y_valid = y_va,
      meta_test = as.data.frame(b[te, c("PROC_REA", "uf", "CNES", "usa_uti")]),
      pred = pred_shap)
  }
  
  tabla <- do.call(rbind, tab); rownames(tabla) <- NULL
  cat("\n=== RESUMEN v14 (WAPE_valid honesto, fase-1) ===\n")
  print(tabla, row.names = FALSE)
  saveRDS(list(res = res, tabla = tabla),
          file.path(CFG3$dir_datos, "modelos.rds"))
  invisible(list(res = res, tabla = tabla))
}