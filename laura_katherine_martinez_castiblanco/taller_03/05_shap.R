# =============================================================================
# 05_shap.R · Interpretación SHAP del mejor XGBoost del escenario elegido
# Uso: source("05_shap.R"); s <- correr_shap("A_con_proc")
# Entrada: datos/modelos.rds (de 04_modelamiento.R). Salida: figuras/*.png
# Escala: objetivo gamma -> SHAP en log(costo) (exp = efecto multiplicativo); error absoluto -> SHAP en R$
# Las categóricas (sexo, raza, uf, región, carácter, dx secundario, UCI, hospital) se agrupan en UNA variable cada una:
# se suman los SHAP de sus columnas dummy (calculados con predcontrib, sin depender de 'collapse' de shapviz).
# v2: compatible con v6 de 04_modelamiento.R (incluye mun_te, mun_res)
# =============================================================================
source("config.R")
suppressPackageStartupMessages({ library(shapviz); library(ggplot2); library(xgboost) })

correr_shap <- function(escenario = "A_con_proc", n_muestra = 20000) {
  R <- readRDS(file.path(CFG3$dir_datos, "modelos.rds"))
  m <- R$res[[escenario]]
  if (is.null(m) || is.null(m$mejor))
    stop("datos/modelos.rds es de una versión anterior (o no tiene el escenario '", escenario, "'). ",
         "Reemplace 04_modelamiento.R, borre datos/modelos.rds y ejecute correr_modelos('", escenario, "').")
  
  mod <- m$modelos[[m$mejor]]
  dir.create("figuras", showWarnings = FALSE)
  
  set.seed(CFG3$semilla)
  i <- sample(nrow(m$X_test), min(n_muestra, nrow(m$X_test)))
  X <- m$X_test[i, , drop = FALSE]
  y <- m$y_test[i]
  p <- m$pred[[m$mejor]][i]
  cn <- colnames(X)
  
  S0 <- predict(mod, xgb.DMatrix(X), predcontrib = TRUE)
  stopifnot(ncol(S0) == ncol(X) + 1)
  bias <- S0[1, ncol(S0)]
  S <- S0[, seq_len(ncol(X)), drop = FALSE]
  colnames(S) <- cn
  
  mg <- predict(mod, xgb.DMatrix(X), outputmargin = TRUE)
  cat("Máx. diferencia SHAP vs margen del modelo:", signif(max(abs(rowSums(S0) - mg)), 3), "(debe ser ~ 0)\n")
  
  # Agrupar dummies: suma de SHAP por grupo y X con la etiqueta de la categoría
  grupos <- Filter(length, lapply(
    c(sexo = "^sexo", raza = "^raza", uf = "^uf", region = "^region", caracter = "^caracter",
      dx_sec_cap = "^dx_sec_cap", marca_uti = "^marca_uti", nat_jur = "^nat_jur",
      gestao = "^gestao", espec = "^espec"),
    function(pt) grep(pt, cn, value = TRUE)))
  
  Sg <- S[, setdiff(cn, unlist(grupos)), drop = FALSE]
  Xg <- as.data.frame(X[, colnames(Sg), drop = FALSE])
  
  for (g in names(grupos)) {
    cols <- grupos[[g]]
    Sg <- cbind(Sg, rowSums(S[, cols, drop = FALSE]))
    colnames(Sg)[ncol(Sg)] <- g
    Xg[[g]] <- factor(sub(paste0("^", g), "", cols)[max.col(X[, cols, drop = FALSE], ties.method = "first")])
  }
  
  sv <- shapviz(Sg, X = Xg, baseline = bias)
  
  gg <- function(nombre, g, w = 9, h = 6)
    ggsave(file.path("figuras", paste0(escenario, "_", nombre, ".png")), g, width = w, height = h, dpi = 150)
  
  g1 <- sv_importance(sv, kind = "bar", max_display = 15)
  gg("importancia_global", g1)
  
  g2 <- sv_importance(sv, kind = "beeswarm", max_display = 15)
  gg("beeswarm", g2)
  
  imp <- sort(colMeans(abs(get_shap_values(sv))), decreasing = TRUE)
  top <- head(names(imp)[names(imp) %in% c("dias_uti", "DIAS_PERM", "edad", "proc_te", "proc_n", "dias_uci", "mun_te", "mun_res")], 2)
  
  dep <- lapply(top, function(v) {
    g <- sv_dependence(sv, v)
    gg(paste0("dependencia_", v), g)
    g
  })
  
  alto <- which.max(y)
  bajo <- which(y > 100)[which.min(y[y > 100])]
  
  g3 <- sv_waterfall(sv, row_id = alto)
  gg("caso_costo_alto", g3)
  
  g4 <- sv_waterfall(sv, row_id = bajo)
  gg("caso_costo_bajo", g4)
  
  cat("Caso alto: real", round(y[alto]), "| predicho", round(p[alto]), "\n")
  cat("Caso bajo: real", round(y[bajo]), "| predicho", round(p[bajo]), "\n")
  
  cat("\nImportancia media |SHAP|:\n")
  print(round(head(imp, 15), 3))
  
  invisible(list(sv = sv, importancia = imp, graficos = c(list(g1, g2, g3, g4), dep)))
}
