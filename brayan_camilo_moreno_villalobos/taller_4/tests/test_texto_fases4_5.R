library(testthat)

source("../texto.R", chdir = TRUE)

test_that("Fase 4 (Agrupación temática): LSA + K-means esférico agrupa anuncios sintéticos sin etiquetas previas", {
  df_sint_temas <- data.frame(
    id_anuncio = sprintf("T_%02d", 1:12),
    comercio = rep(c("Exito", "Jumbo", "Olimpica"), 4),
    texto_original = c(
      "Arena sanitaria aglomerante lavanda para gatos 5 kg",
      "Arena sanitaria aglomerante limon arenero gatos 10 kg",
      "Arena sanitaria biodegradable limpia arenero 4 kg",
      "Arena aglomerante sanitaria control olores arenero 8 kg",
      "Collar reflectivo arnes acolchado negro paseo mascota",
      "Arnes acolchado collar reflectivo correa paseo negro",
      "Collar arnes reflectivo ajustable paseo negro",
      "Correa collar reflectivo arnes paseo acolchado",
      "Snack cremoso atun premio cabano natural 60 g",
      "Snack cabano natural premio cremoso salmon 80 g",
      "Premio snack cremoso atun natural 50 g",
      "Cabano snack natural premio cremoso 100 g"
    ),
    precio = seq(12000, 34000, length.out = 12),
    stringsAsFactors = FALSE
  )

  idx_t <- construir_indice_buscador(df_sint_temas, min_df = 1L, min_df_bigrama = 1L)
  res_t <- ajustar_agrupacion_tematica(idx_t, ks_evaluar = 2:4, k_optimo = 3L, nv_lsa = 4L, max_doc_prop = 0.80)

  expect_equal(res_t$k_optimo, 3L)
  expect_equal(nrow(res_t$asignaciones), 12L)
  expect_equal(nrow(res_t$resumen_temas), 3L)

  # Los 4 anuncios de arena, los 4 de collares/arneses y los 4 de snacks deben quedar internamente agrupados
  cl <- res_t$asignaciones$id_tema
  expect_equal(length(unique(cl[1:4])), 1L)
  expect_equal(length(unique(cl[5:8])), 1L)
  expect_equal(length(unique(cl[9:12])), 1L)
  expect_equal(length(unique(c(cl[1], cl[5], cl[9]))), 3L)
})

test_that("Fase 5 (Métricas de evaluación): Calcula Precision@5, MRR@5 y nDCG@5 exactamente sobre datos sintéticos", {
  df_eval_sint <- data.frame(
    consulta = c(rep("q1", 5), rep("q2", 5)),
    estrategia = rep("bm25", 10),
    posicion = c(1:5, 1:5),
    id_anuncio = paste0("a_", 1:10),
    # q1: relevantes en pos 1 y 3 -> P@5 = 2/5 = 0.40, RR@5 = 1/1 = 1.00
    # q2: ningún relevante en top 5 -> P@5 = 0.00, RR@5 = 0.00
    relevante = c(1, 0, 1, 0, 0,  0, 0, 0, 0, 0),
    stringsAsFactors = FALSE
  )

  met <- calcular_metricas_evaluacion_buscador(df_eval_sint, k = 5L)
  q1_row <- met$por_consulta[met$por_consulta$consulta == "q1", ]
  q2_row <- met$por_consulta[met$por_consulta$consulta == "q2", ]

  expect_equal(q1_row$precision_at_k, 0.40)
  expect_equal(q1_row$rr_at_k, 1.00)
  expect_gt(q1_row$ndcg_at_k, 0.80)
  expect_lt(q1_row$ndcg_at_k, 1.00)

  expect_equal(q2_row$precision_at_k, 0.00)
  expect_equal(q2_row$rr_at_k, 0.00)
  expect_equal(q2_row$ndcg_at_k, 0.00)

  # Promedios globales sobre las 2 consultas: Mean P@5 = 0.20, MRR@5 = 0.50
  expect_equal(met$por_estrategia$mean_precision_at_k[1], 0.20)
  expect_equal(met$por_estrategia$mrr_at_k[1], 0.50)
})
