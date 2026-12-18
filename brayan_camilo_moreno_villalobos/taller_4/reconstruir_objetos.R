#!/usr/bin/env Rscript
# =======================================================================
# reconstruir_objetos.R - Script de reconstrucción de un solo comando (Taller 4)
# Uso:
#   cd taller_4 && Rscript reconstruir_objetos.R
#   (o desde la raíz: Rscript taller_4/reconstruir_objetos.R)
#
# Propósito:
#   Reconstruye a partir de `comparador_precios.sqlite` todas las vistas,
#   tablas derivadas (`atributos_texto`, `temas_anuncios`, `emparejamientos_auto`)
#   y objetos `.rds` precalculados (`modelo_corrector.rds`, `indice_buscador.rds`,
#   `modelo_temas.rds`, `resumen_evaluacion_f5.rds`), preservando las decisiones
#   manuales de `pares_revisados_manual.csv` / `pares_revisados.csv`.
# =======================================================================

args_cmd <- commandArgs(trailingOnly = FALSE)
arg_file <- grep("^--file=", args_cmd, value = TRUE)
if (length(arg_file) > 0) {
  ruta_script <- normalizePath(sub("^--file=", "", arg_file[1]), winslash = "/", mustWork = FALSE)
  dir_script <- dirname(ruta_script)
  if (dir.exists(dir_script) && file.exists(file.path(dir_script, "texto.R"))) {
    setwd(dir_script)
  }
} else if (!file.exists("texto.R") && file.exists("taller_4/texto.R")) {
  setwd("taller_4")
}

t_inicio <- proc.time()[["elapsed"]]
cat("=======================================================================\n")
cat("  RECONSTRUCCION INTEGRAL DE OBJETOS PRECALCULADOS - TALLER 4\n")
cat("  Directorio de trabajo:", normalizePath(getwd(), winslash = "/"), "\n")
cat("=======================================================================\n")

if (!file.exists("comparador_precios.sqlite")) {
  stop("No se encontro 'comparador_precios.sqlite' en el directorio de trabajo.")
}

source("db.R")
con_init <- conectar_db("comparador_precios.sqlite")
DBI::dbDisconnect(con_init)
cat("[1/3] Esquema aditivo SQLite verificado (vistas, indices, ejecuciones, rechazos).\n")

source("texto.R")
res_act <- actualizar_objetos_texto(
  ruta_db = "comparador_precios.sqlite",
  ruta_indice = "indice_buscador.rds",
  ruta_corrector = "modelo_corrector.rds",
  ruta_temas = "modelo_temas.rds",
  umbral_emparejamiento = 0.45,
  k_temas = NULL
)
cat(sprintf(
  "[2/3] Tablas NLP y objetos .rds reconstruidos: %d anuncios procesados | %d indexados | %d temas | %d pares.\n",
  res_act$n_atributos, res_act$n_indexados, res_act$n_temas, res_act$n_pares
))

if (file.exists("evaluacion_consultas.csv")) {
  df_ev <- utils::read.csv("evaluacion_consultas.csv", stringsAsFactors = FALSE, encoding = "UTF-8")
  rel_num <- suppressWarnings(as.numeric(df_ev$relevante))
  if (nrow(df_ev) > 0 && !any(is.na(rel_num))) {
    met_glob <- calcular_metricas_evaluacion_buscador(df_ev, k = 5L)
    df_incat <- df_ev[df_ev$consulta != "detergente liquido ropa aroma lavanda", , drop = FALSE]
    met_incat <- calcular_metricas_evaluacion_buscador(df_incat, k = 5L)
    saveRDS(
      list(
        total_filas = nrow(df_ev),
        n_relevantes = sum(rel_num == 1),
        n_no_relevantes = sum(rel_num == 0),
        global_8q = met_glob$por_estrategia,
        en_categoria_7q = met_incat$por_estrategia,
        por_consulta = met_glob$por_consulta
      ),
      "resumen_evaluacion_f5.rds"
    )
    cat("[3/3] Metricas de evaluacion del buscador guardadas en 'resumen_evaluacion_f5.rds'.\n")
  } else {
    cat("[3/3] 'evaluacion_consultas.csv' tiene filas pendientes; se omite 'resumen_evaluacion_f5.rds'.\n")
  }
}

archivos_verif <- c(
  "comparador_precios.sqlite",
  "indice_buscador.rds",
  "modelo_temas.rds",
  "modelo_corrector.rds",
  "resumen_evaluacion_f5.rds"
)
archivos_verif <- archivos_verif[file.exists(archivos_verif)]
tamanos_mb <- round(file.info(archivos_verif)$size / (1024^2), 3)
cat("\nResumen de archivos generados (todos < 100 MB):\n")
for (i in seq_along(archivos_verif)) {
  cat(sprintf("  - %-30s : %6.3f MB\n", archivos_verif[i], tamanos_mb[i]))
}

t_total <- round(proc.time()[["elapsed"]] - t_inicio, 2)
cat(sprintf("\nReconstruccion finalizada exitosamente en %.2f segundos.\n", t_total))
