if (!file.exists('comparador_precios_taller2.sqlite')) stop('Falta la base SQLite')
if (!file.exists('renv.lock') || !file.exists('taller_4.qmd')) stop('Falta renv.lock o taller_4.qmd')
if (!file.exists('datos_procesados/indice_buscador_t4.rds')) stop('Falta el índice del buscador')
con <- DBI::dbConnect(RSQLite::SQLite(), 'comparador_precios_taller2.sqlite', flags=RSQLite::SQLITE_RO)
tablas <- c('productos','observaciones','ejecuciones','corpus_texto_t4',
            'atributos_texto','emparejamientos_auto','grupos_texto',
            'evaluacion_consultas_t4','equivalencias_canasta_t4')
if (!all(tablas %in% DBI::dbListTables(con))) stop('Faltan tablas SQLite')
conteos <- vapply(tablas,function(t) as.integer(DBI::dbGetQuery(con,
  paste0('SELECT COUNT(*) AS n FROM ',t))$n[[1L]]),integer(1))
if (DBI::dbGetQuery(con,'PRAGMA integrity_check')[[1L]][[1L]]!='ok') stop('SQLite no pasó integridad')
if (conteos[['productos']] != conteos[['corpus_texto_t4']] ||
    conteos[['productos']] != conteos[['atributos_texto']] ||
    conteos[['productos']] != conteos[['grupos_texto']]) stop('El corpus y sus resultados no coinciden')
if (conteos[['equivalencias_canasta_t4']] %% 3L != 0L) stop('Grupos de canasta incompletos')
print(data.frame(tabla=tablas,registros=unname(conteos)),row.names=FALSE)
DBI::dbDisconnect(con)
cat('Integridad y estructura SQLite: OK\n')
testthat::test_dir('tests',reporter='summary',stop_on_failure=TRUE)
cat('Verificación terminada. Genera el HTML con Render y prueba shiny::runApp().\n')
