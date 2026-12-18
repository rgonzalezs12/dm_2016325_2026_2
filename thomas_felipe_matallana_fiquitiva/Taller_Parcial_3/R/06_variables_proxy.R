source(file.path("R", "00_utils.R"))
need_packages(c("arrow", "data.table", "dplyr", "tidymodels", "ranger"))
x <- data.table::as.data.table(arrow::read_parquet(file.path(DIR_DATA, "sepsis_modelo_base.parquet")))
y <- suppressWarnings(as.numeric(as.character(x[[TARGET]])))
valid <- is.finite(y) & y > 0
x <- x[valid]
y <- y[valid]
x[, (TARGET) := y]

all_proxy <- intersect(c(PROXY_VARS, PROCEDURE_PROXY_VARS), names(x))
id_vars <- c(
  TARGET, PROXY_VARS, PROCEDURE_PROXY_VARS, "AIH_KEY", "N_AIH", "SEQ_AIH5",
  "SEQUENCIA", "REMESSA", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
  "CEP", "NASC", "INSC_PN", "AUD_JUST", "SIS_JUST", "source", "DT_INTER",
  "DT_SAIDA", "GESTOR_DT", "DI_INTER_DATE", "DI_SAIDA_DATE", "fecha_ingreso",
  "fecha_salida", "estancia_calculada", "discrepancia_estancia", "costo_valido"
)
base <- setdiff(names(x), intersect(id_vars, names(x)))
base <- base[vapply(x[, ..base], function(z) {
  n <- data.table::uniqueN(z, na.rm = TRUE)
  n > 1 && n < 5000
}, logical(1))]

# Evidence for each candidate: numeric association for monetary values, exact
# equality (possible reconstruction), and model ablation on one group holdout.
audit <- lapply(all_proxy, function(v) {
  z <- x[[v]]
  is_money <- v %in% PROXY_VARS
  numeric_z <- suppressWarnings(as.numeric(as.character(z)))
  ok <- is_money & is.finite(numeric_z) & is.finite(y)
  data.frame(
    variable = v,
    tipo = if (is_money) "importe" else "código/procedimiento",
    n_no_nulo = sum(!is.na(z)),
    distintos = data.table::uniqueN(z, na.rm = TRUE),
    spearman_con_VAL_TOT = if (sum(ok) > 2) suppressWarnings(cor(numeric_z[ok], y[ok], method = "spearman")) else NA_real_,
    fraccion_igual_a_VAL_TOT = if (sum(ok)) mean(abs(numeric_z[ok] - y[ok]) < 1e-8) else NA_real_,
    decision = "Excluir del modelo final; valorar evidencia individual y ablación predictiva."
  )
})
write_csv_safe(dplyr::bind_rows(audit), "auditoria_proxies.csv")

monetary_components <- intersect(PROXY_VARS, names(x))
if (length(monetary_components)) {
  component_values <- lapply(monetary_components, function(v) {
    suppressWarnings(as.numeric(as.character(x[[v]])))
  })
  component_matrix <- do.call(cbind, component_values)
  has_component <- rowSums(is.finite(component_matrix)) > 0
  component_sum <- rowSums(component_matrix, na.rm = TRUE)
  write_csv_safe(data.frame(
    n_con_alguna_componente = sum(has_component),
    fraccion_suma_componentes_igual_a_VAL_TOT = mean(abs(component_sum[has_component] - y[has_component]) < 0.01),
    fraccion_suma_componentes_a_menos_de_1pct = mean(abs(component_sum[has_component] - y[has_component]) <= pmax(0.01, abs(y[has_component]) * 0.01)),
    componentes_evaluadas = paste(monetary_components, collapse = ", ")
  ), "reconstruccion_componentes_costos.csv")
}

# Keep every AIH_KEY in a single partition. The comparison uses fixed, shared
# train/test rows, so changes in WAPE are attributable to candidate variables.
set.seed(2026)
groups <- unique(as.character(x$AIH_KEY))
test_groups <- sample(groups, max(1L, round(0.20 * length(groups))))
te <- which(as.character(x$AIH_KEY) %in% test_groups)
tr <- setdiff(seq_len(nrow(x)), te)
set.seed(2026)
tr_eval <- if (length(tr) > 30000) sample(tr, 30000) else tr
te_eval <- if (length(te) > 10000) sample(te, 10000) else te

fit_wape <- function(features, label) {
  features <- intersect(features, names(x))
  d <- as.data.frame(x[, c(features), with = FALSE])
  d[[TARGET]] <- y
  for (v in names(d)) {
    if (v != TARGET && (is.character(d[[v]]) || is.factor(d[[v]]) || is.logical(d[[v]]) || v %in% PROCEDURE_PROXY_VARS)) {
      d[[v]] <- factor(as.character(d[[v]]))
    }
  }
  rec <- recipes::recipe(stats::reformulate(features, response = TARGET), data = d[tr_eval, , drop = FALSE]) |>
    recipes::step_zv(recipes::all_predictors()) |>
    recipes::step_other(recipes::all_nominal_predictors(), threshold = 0.01, other = "otros") |>
    recipes::step_unknown(recipes::all_nominal_predictors()) |>
    recipes::step_novel(recipes::all_nominal_predictors()) |>
    recipes::step_dummy(recipes::all_nominal_predictors()) |>
    recipes::step_impute_median(recipes::all_numeric_predictors())
  pp <- recipes::prep(rec, training = d[tr_eval, , drop = FALSE], retain = TRUE)
  a <- recipes::bake(pp, new_data = d[tr_eval, , drop = FALSE])
  b <- recipes::bake(pp, new_data = d[te_eval, , drop = FALSE])
  m <- ranger::ranger(stats::reformulate(".", response = TARGET), data = a,
    num.trees = 100, seed = 2026,
    num.threads = min(4L, max(1L, parallel::detectCores() - 1L)))
  p <- predict(m, data = b)$predictions
  data.frame(
    modelo = label, WAPE = 100 * sum(abs(y[te_eval] - p)) / sum(y[te_eval]),
    MAE = mean(abs(y[te_eval] - p)), n_train = length(tr_eval), n_test = length(te_eval)
  )
}

comparison <- dplyr::bind_rows(
  fit_wape(base, "Sin variables candidatas a proxy"),
  fit_wape(unique(c(base, all_proxy)), "Con todos los importes/códigos (solo diagnóstico)"),
  lapply(all_proxy, function(v) fit_wape(unique(c(base, v)), paste0("Agrega ", v)))
)
write_csv_safe(comparison, "comparacion_modelo_proxy.csv")
