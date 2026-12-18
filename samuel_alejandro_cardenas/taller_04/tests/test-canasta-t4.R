raices_canasta <- c('.', '..', '../..')
raiz_canasta <- raices_canasta[vapply(raices_canasta,
  function(p) file.exists(file.path(p,'16_canasta_ampliada_t4.R')),logical(1))][1L]
if (is.na(raiz_canasta)) stop('Falta 16_canasta_ampliada_t4.R')
source(file.path(raiz_canasta,'16_canasta_ampliada_t4.R'),local=TRUE)

testthat::test_that('T4: agrupa tres comercios solo con pares aprobados y atributos iguales', {
  propuestas <- data.frame(comercio_a=c('Cafam','Cafam'),sku_a=c('A','A'),
    comercio_b=c('Locatel','Cruz Verde'),sku_b=c('L','V'),
    revision_manual=c(1L,1L))
  atributos <- data.frame(comercio=c('Cafam','Locatel','Cruz Verde'),sku=c('A','L','V'),
    marca_extraida=rep('piel',3),variante_extraida=rep('sensitivo',3),
    unidades_paquete=rep(3,3),contenido_total_extraido=rep(3,3),
    unidad_extraida=rep('unidad',3))
  corpus <- data.frame(comercio=atributos$comercio,sku=atributos$sku,
                       nombre_original=c('Piel 3','Piel x3','Piel caja 3'))
  salida <- crear_equivalencias_triples_t4(propuestas,atributos,corpus)
  testthat::expect_equal(nrow(salida),3L)
  testthat::expect_equal(length(unique(salida$grupo_id)),1L)
  atributos$contenido_total_extraido[3] <- 6
  testthat::expect_equal(nrow(crear_equivalencias_triples_t4(propuestas,atributos,corpus)),0L)
})

testthat::test_that('T4: canasta ampliada no asume inventario desconocido', {
  con_base_temporal(function(con) {
    DBI::dbExecute(con,'CREATE TABLE equivalencias_canasta_t4 (grupo_id TEXT, comercio TEXT, sku TEXT, nombre TEXT, estado_revision TEXT)')
    for (t in c('Cafam','Locatel','Cruz Verde')) {
      sku <- paste0('A_',t)
      DBI::dbExecute(con,'INSERT INTO equivalencias_canasta_t4 VALUES (?,?,?,?,?)',
        params=list('t4_001',t,sku,'Producto nuevo','Revisión asistida (1)'))
      DBI::dbExecute(con, paste0('INSERT INTO observaciones ',
        '(id_ejecucion,comercio,sku,producto_original,precio,fecha_consulta,id_comun,comparable,disponibilidad) ',
        'VALUES (?,?,?,?,?,?,?,?,?)'),
        params=list('EJ_2',t,sku,'Producto nuevo',if(t=='Locatel') 100 else 150,
                    '2026-11-11T15:00:00-05:00',NA_character_,0L,
                    if(t=='Cruz Verde') NA_character_ else 'disponible'))
    }
    tiendas <- canasta_sql('t4_001',1L,'EJ_2')
    minimo <- minimo_canasta_sql('t4_001',1L,'EJ_2')
    testthat::expect_equal(nrow(tiendas),3L)
    testthat::expect_equal(tiendas$sin_confirmar[tiendas$comercio=='Cruz Verde'],1)
    testthat::expect_equal(minimo$precio_minimo[[1L]],100)
    testthat::expect_equal(unname(opciones_canasta_t4_sql()),'t4_001')
  })
})
