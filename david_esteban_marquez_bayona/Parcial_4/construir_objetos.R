# construir_objetos.R — Reconstruye con un solo comando todo lo precalculado del Taller 4.
#
#   Rscript construir_objetos.R                       (desde la carpeta Parcial_4/)
#   Rscript construir_objetos.R otra_base.sqlite
#
# Lee comparador_precios.sqlite, escribe las tablas texto_anuncios, marcas_gazetteer,
# atributos_texto, candidatos_pares, emparejamientos_auto, temas_anuncios, temas_resumen y
# parametros_texto, crea las vistas del Taller 4 y guarda los modelos del buscador en
# objetos_texto.rds. No modifica ningún campo de los talleres anteriores.
local({
  args <- commandArgs(trailingOnly = TRUE)
  db <- if (length(args)) args[1] else "comparador_precios.sqlite"
  source("limpieza.R", encoding = "UTF-8"); source("texto.R", encoding = "UTF-8")
  invisible(construir_objetos(db))
})
