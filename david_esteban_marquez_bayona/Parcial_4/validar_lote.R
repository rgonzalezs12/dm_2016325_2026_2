# validar_lote.R — Marca como validados los pares de 5 presentaciones idénticas en los tres
# comercios (propuestas por el asistente y aprobadas por el autor el 12-12-2026):
#   Enjuague Colgate Total Encías Prevención Activa 500 ml · Enjuague Colgate Plax Ice 60 ml ·
#   Crema Colgate Triple Acción 150 ml · Enjuague Colgate Plax Kids Minions 250 ml ·
#   Crema Colgate Luminous White Carbón 75 ml
#   Rscript validar_lote.R   (o source("validar_lote.R") desde RStudio)
pares <- data.frame(
  a = c(448, 448, 2222, 1403, 1403, 2214, 369, 369, 2153, 441, 441, 2216, 2128, 329),
  b = c(2222, 1936, 1936, 1927, 2214, 1927, 1876, 2153, 1876, 2216, 1930, 1930, 1845, 2128))
con <- DBI::dbConnect(RSQLite::SQLite(), "comparador_precios.sqlite")
n <- 0
for (i in seq_len(nrow(pares))) n <- n + DBI::dbExecute(con, paste(
  "UPDATE emparejamientos_auto SET estado = 'validada', nota = 'validado en lote: nombres idénticos en los tres comercios'",
  "WHERE ((anuncio_a = ? AND anuncio_b = ?) OR (anuncio_a = ? AND anuncio_b = ?)) AND estado = 'propuesta'"),
  params = list(pares$a[i], pares$b[i], pares$b[i], pares$a[i]))
g <- DBI::dbGetQuery(con, "SELECT COUNT(DISTINCT producto_id) AS n FROM v_grupos_validados")$n
DBI::dbDisconnect(con)
message(sprintf("%d pares validados. Presentaciones validadas en los tres comercios: %d.", n, g))
