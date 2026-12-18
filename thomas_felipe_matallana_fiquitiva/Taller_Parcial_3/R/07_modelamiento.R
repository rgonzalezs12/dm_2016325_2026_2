source(file.path("R", "00_utils.R"))
need_packages(c("arrow", "data.table", "tidymodels", "ranger", "xgboost"))
suppressPackageStartupMessages(library(tidymodels))
set.seed(2026)

x <- data.table::as.data.table(arrow::read_parquet(file.path(DIR_DATA, "sepsis_modelo_base.parquet")))
x[, (TARGET) := suppressWarnings(as.numeric(as.character(get(TARGET))))]
x <- x[is.finite(get(TARGET)) & get(TARGET) > 0]
if (!"AIH_KEY" %in% names(x)) stop("Falta AIH_KEY para separar grupos sin solapamiento.")

exclude <- unique(c(
  TARGET, PROXY_VARS, PROCEDURE_PROXY_VARS, "AIH_KEY", "N_AIH", "SEQ_AIH5",
  "SEQUENCIA", "REMESSA", "CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF",
  "CEP", "NASC", "INSC_PN", "AUD_JUST", "SIS_JUST", "source", "DT_INTER",
  "DT_SAIDA", "GESTOR_DT", "DI_INTER_DATE", "DI_SAIDA_DATE", "fecha_ingreso",
  "fecha_salida", "estancia_calculada", "discrepancia_estancia", "costo_valido",
  "duplicado_N_AIH", "duplicado_chave_AIH", "IDADE", "COD_IDADE", "MORTE",
  "CNES"
))
pred <- setdiff(names(x), intersect(exclude, names(x)))
pred <- pred[vapply(x[, ..pred], function(z) {
  n <- data.table::uniqueN(z, na.rm = TRUE)
  n > 1 && n < 5000
}, logical(1))]
if (!length(pred)) stop("No quedaron predictores después de excluir proxies e identificadores.")

dat <- as.data.frame(x[, c(TARGET, pred, "AIH_KEY"), with = FALSE])
dat[[TARGET]] <- as.numeric(dat[[TARGET]])
dat$AIH_KEY <- as.character(dat$AIH_KEY)
code_vars <- intersect(c(
  "UF_ORIG", "UF_ZI", "MUNIC_RES", "MUNIC_MOV", "SEXO", "ESPEC", "CAR_INT",
  "COBRANCA", "NAT_JUR", "GESTAO", "DIAG_PRINC", "RACA_COR", "MARCA_UTI",
  "MARCA_UCI", paste0("DIAGSEC", 1:9), paste0("TPDISEC", 1:9), "FONTE_ORC"
), names(dat))
for (v in code_vars) dat[[v]] <- factor(as.character(dat[[v]]))
logical_vars <- pred[vapply(dat[, pred, drop = FALSE], is.logical, logical(1))]
for (v in logical_vars) dat[[v]] <- factor(as.character(dat[[v]]))

# Hold out whole AIH keys before tuning. Duplicates of a key cannot cross sets.
set.seed(2026)
groups <- unique(dat$AIH_KEY)
test_groups <- sample(groups, max(1L, round(0.20 * length(groups))))
test <- dat[dat$AIH_KEY %in% test_groups, , drop = FALSE]
trainval <- dat[!dat$AIH_KEY %in% test_groups, , drop = FALSE]
train_groups <- unique(trainval$AIH_KEY)
valid_groups <- sample(train_groups, max(1L, round(0.125 * length(train_groups))))
valid <- trainval[trainval$AIH_KEY %in% valid_groups, , drop = FALSE]
train <- trainval[!trainval$AIH_KEY %in% valid_groups, , drop = FALSE]
if (length(intersect(unique(train$AIH_KEY), unique(valid$AIH_KEY))) ||
    length(intersect(unique(trainval$AIH_KEY), unique(test$AIH_KEY)))) {
  stop("Se detectó solapamiento de AIH_KEY entre particiones.")
}

rec <- recipe(VAL_TOT ~ ., data = train) |>
  update_role(AIH_KEY, new_role = "id") |>
  step_zv(all_predictors()) |>
  step_other(all_nominal_predictors(), threshold = 0.01, other = "otros") |>
  step_unknown(all_nominal_predictors()) |>
  step_novel(all_nominal_predictors()) |>
  step_dummy(all_nominal_predictors()) |>
  step_impute_median(all_numeric_predictors())

# Tune on a reproducible sample. Grouped folds keep every repeated AIH together.
# Bound tree size and search on a workstation; final fits still use all
# training and validation rows, and the untouched test set remains intact.
set.seed(2026)
tune_rows <- if (nrow(train) > 20000) sample(seq_len(nrow(train)), 20000) else seq_len(nrow(train))
tune_train <- train[tune_rows, , drop = FALSE]
folds <- rsample::group_vfold_cv(tune_train, group = AIH_KEY, v = 3)

rf <- rand_forest(trees = 300, min_n = tune()) |>
  set_engine("ranger", importance = "permutation", num.threads = 4) |>
  set_mode("regression")
xgb <- boost_tree(
  trees = tune(), tree_depth = tune(), learn_rate = tune(),
  min_n = tune(), loss_reduction = tune()
) |>
  set_engine("xgboost", nthread = 4, verbosity = 0) |>
  set_mode("regression")
ctrl <- control_grid(save_pred = TRUE, verbose = TRUE)
fits <- list(
  ranger = tune_grid(
    workflow() |> add_recipe(rec) |> add_model(rf), resamples = folds,
    grid = grid_regular(min_n(range = c(10L, 30L)), levels = 2),
    metrics = metric_set(mae, rmse, rsq_trad), control = ctrl
  ),
  xgboost = tune_grid(
    workflow() |> add_recipe(rec) |> add_model(xgb), resamples = folds,
    grid = grid_space_filling(
      trees(range = c(100L, 250L)), tree_depth(range = c(2L, 6L)),
      learn_rate(range = c(-3, -1)), min_n(range = c(10L, 50L)),
      loss_reduction(range = c(0, 3)), size = 2
    ),
    metrics = metric_set(mae, rmse, rsq_trad), control = ctrl
  )
)
best <- lapply(fits, select_best, metric = "mae")
wf <- list(
  ranger = finalize_workflow(workflow() |> add_recipe(rec) |> add_model(rf), best$ranger),
  xgboost = finalize_workflow(workflow() |> add_recipe(rec) |> add_model(xgb), best$xgboost)
)

validation <- dplyr::bind_rows(lapply(names(fits), function(nm) {
  oof <- collect_predictions(fits[[nm]], parameters = best[[nm]])
  p <- oof$.pred
  y <- oof[[TARGET]]
  data.frame(
    model = nm, WAPE = 100 * sum(abs(y - p)) / sum(y),
    MAE = mean(abs(y - p)), RMSE = sqrt(mean((y - p)^2)),
    n_validacion = length(y), metodo = "Validación cruzada agrupada (3 pliegues)"
  )
}))
winner <- validation$model[which.min(validation$WAPE)]
saveRDS(list(
  workflow = wf, trainval = trainval, valid = valid, test = test,
  winner = winner, validation = validation, predictors = pred,
  split = data.frame(
    particion = c("entrenamiento", "validacion", "prueba"),
    registros = c(nrow(train), nrow(valid), nrow(test)),
    grupos_AIH = c(length(unique(train$AIH_KEY)), length(unique(valid$AIH_KEY)), length(unique(test$AIH_KEY)))
  )
), file.path(DIR_DATA, "modelos_tuneados.rds"))
write_csv_safe(validation, "metricas_validacion.csv")
write_csv_safe(data.frame(
  particion = c("entrenamiento", "validacion", "prueba"),
  registros = c(nrow(train), nrow(valid), nrow(test)),
  grupos_AIH = c(length(unique(train$AIH_KEY)), length(unique(valid$AIH_KEY)), length(unique(test$AIH_KEY)))
), "particiones_modelamiento.csv")
