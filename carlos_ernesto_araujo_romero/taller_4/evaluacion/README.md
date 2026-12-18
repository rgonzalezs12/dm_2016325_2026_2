# Archivos de evaluación

* `evaluacion_consultas.csv`: marcas de relevancia de los primeros 5 resultados
  de cada estrategia para las 8 consultas. Columnas: `consulta`, `estrategia`,
  `posicion`, `id_documento`, `relevante` (0 o 1), más `nombre` y `comercio`
  para auditar la revisión.
* `pares_revisados.csv`: 42 pares propuestos (30 fuera de la referencia de
  comparables y 12 de productos comparables), revisados a mano. `estado` es `validada` o `rechazada`; `nota`
  explica la decisión. `construir_objetos.R` usa este archivo para actualizar
  `emparejamientos_auto` y validar los grupos de tres comercios.
* `referencia_atributos.csv`: 58 anuncios de productos comparables y 30
  anuncios no comparables (10 por comercio) con marca, contenido, unidad,
  número de unidades y variante revisados a mano.
* `criterio_relevancia.md`: criterio fijado antes de revisar los resultados.
