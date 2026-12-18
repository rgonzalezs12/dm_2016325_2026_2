# Taller 3 - Interpretación con SHAP (4.6) del modelo XGBoost final
# Entrada : datos/modelo_base.rds y salidas/xgb_<ESCENARIO_FINAL>.json (de 06_modelos.R)
# Salida  : figuras en salidas/shap/ y tabla de importancias

library(dplyr)
library(Matrix)
library(xgboost)
library(shapviz)
library(ggplot2)

set.seed(4027)
ESCENARIO_FINAL <- "S1_con_dias"   
MIN_N_NIVEL <- 200
USAR_PROC   <- FALSE
PROP_TRAIN  <- 0.8
N_SHAP      <- 5000                

dir.create(file.path("salidas", "shap"), recursive = TRUE, showWarnings = FALSE)
d <- readRDS(file.path("datos", "modelo_base.rds"))

# ---- Reconstrucción de variables y partición (idéntica a 06_modelos.R) ------
lump <- function(x, min_n) {
  x <- as.character(x); x[is.na(x) | x == ""] <- "NA"
  tb <- table(x); keep <- names(tb)[tb >= min_n]
  factor(ifelse(x %in% keep, x, "otro"))
}
cat_vars <- c("uf_hosp", "sexo", "raza", "diag3", "letra_dx_sec", "CAR_INT",
              "ESPEC", "NAT_JUR", "GESTAO", "CNES")
if (USAR_PROC) cat_vars <- c(cat_vars, "PROC_REA")

f <- d %>%
  transmute(
    val_tot,
    across(all_of(cat_vars), ~ lump(.x, MIN_N_NIVEL)),
    mes_ingreso = factor(mes_ingreso), dia_semana = factor(dia_semana),
    edad_anios  = coalesce(edad_anios, median(edad_anios, na.rm = TRUE)),
    n_dx_sec    = as.numeric(n_dx_sec),
    fuera_municipio = as.numeric(coalesce(fuera_municipio, FALSE)),
    fuera_uf        = as.numeric(coalesce(fuera_uf, FALSE)),
    dias_total  = as.numeric(dias_total), uti_dias = as.numeric(uti_dias),
    uso_uci     = as.numeric(uso_uci)
  )
stopifnot(!anyNA(f))
base_vars <- c(cat_vars, "mes_ingreso", "dia_semana", "edad_anios", "n_dx_sec",
               "fuera_municipio", "fuera_uf")
escenarios <- list(
  S1_con_dias        = c(base_vars, "dias_total", "uti_dias", "uso_uci"),
  S2_sin_dias_uci_si = c(base_vars, "uso_uci"),
  S3_sin_dias_ni_uci = base_vars)

n   <- nrow(f)
idx <- sample.int(n, round(PROP_TRAIN * n))
tr  <- droplevels(f[idx, ])
ok_vars <- names(tr)[sapply(tr, function(x) !is.factor(x) || nlevels(x) >= 2)]
vars <- intersect(escenarios[[ESCENARIO_FINAL]], ok_vars)

xmat <- function(df, vars) {
  fc <- vars[sapply(df[vars], is.factor)]
  sparse.model.matrix(as.formula(paste("~ 0 +", paste(vars, collapse = " + "))),
                      data = df,
                      contrasts.arg = lapply(df[fc], contrasts, contrasts = FALSE))
}
X <- xmat(f, vars)
te_rows <- setdiff(seq_len(n), idx)
m <- xgb.load(file.path("salidas", paste0("xgb_", ESCENARIO_FINAL, ".json")))

# ---- Filas a explicar: muestra + una de costo alto (p99) y una baja (p10) ---
y_te   <- f$val_tot[te_rows]
i_alto <- which.min(abs(y_te - quantile(y_te, .99)))
i_bajo <- which.min(abs(y_te - quantile(y_te, .10)))
sel <- sort(unique(c(sample.int(length(te_rows), min(N_SHAP, length(te_rows))),
                     i_alto, i_bajo)))

# ---- Valores SHAP (TreeSHAP de xgboost) y agrupación de dummies -------------
contrib <- predict(m, X[te_rows[sel], ], predcontrib = TRUE)
# La última columna es siempre el sesgo (en versiones nuevas de xgboost ya no se
# llama "BIAS"); las demás siguen el orden de las columnas de X.
nc <- ncol(contrib)
stopifnot(nc == ncol(X) + 1)
bias  <- contrib[, nc]
S_dum <- contrib[, -nc, drop = FALSE]
colnames(S_dum) <- colnames(X)

# Suma de los SHAP de todas las columnas dummy de una misma variable
cols_de <- lapply(vars, function(v)
  if (is.factor(f[[v]])) intersect(paste0(v, levels(f[[v]])), colnames(X)) else v)
names(cols_de) <- vars
stopifnot(all(colnames(S_dum) %in% unlist(cols_de)))
S <- sapply(vars, function(v) rowSums(S_dum[, cols_de[[v]], drop = FALSE]))

# Verificación: SHAP + sesgo reproduce la predicción del modelo
pred_raw <- predict(m, X[te_rows[sel], ])
cat("Máx |predicción - (suma SHAP + sesgo)|:", max(abs(pred_raw - (rowSums(S) + bias))), "\n")

Xdf <- f[te_rows[sel], vars]
sv  <- shapviz(S, X = Xdf, baseline = mean(bias))

# ---- Gráficos globales --------------------------------------------------------
imp <- sort(colMeans(abs(S)), decreasing = TRUE)
imp_tab <- tibble(variable = names(imp), shap_medio_abs = as.numeric(imp),
                  pct = 100 * as.numeric(imp) / sum(imp))
print(head(imp_tab, 15)); write.csv(imp_tab, file.path("salidas", "shap", "importancia_shap.csv"), row.names = FALSE)

guardar <- function(p, nombre, w = 8, h = 6) ggsave(file.path("salidas", "shap", nombre), p, width = w, height = h, dpi = 150)
guardar(sv_importance(sv, kind = "bar",      max_display = 15), "importancia_global.png")
guardar(sv_importance(sv, kind = "beeswarm", max_display = 15), "beeswarm.png")

# ---- Dependencia: las dos variables numéricas más influyentes ---------------
numericas <- vars[!sapply(f[vars], is.factor)]
top_num <- head(intersect(names(imp), numericas), 2)
for (v in top_num) guardar(sv_dependence(sv, v = v), paste0("dependencia_", v, ".png"))
cat("Gráficos de dependencia para:", paste(top_num, collapse = ", "), "\n")

# ---- Explicación individual: costo alto y costo bajo ------------------------
for (par in list(c("alto", i_alto), c("bajo", i_bajo))) {
  pos <- match(as.integer(par[2]), sel)
  cat("\nInternación de costo", par[1], "- observado:", round(y_te[as.integer(par[2])], 2),
      " predicho:", round(pred_raw[pos], 2), "\n")
  guardar(sv_waterfall(sv, row_id = pos, max_display = 12),
          paste0("waterfall_", par[1], ".png"))
}

# C'est fini. Mais moi aussi. Est-ce que j'y arriverais, ou pas ?