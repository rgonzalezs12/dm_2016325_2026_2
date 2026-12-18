# Criterio de relevancia y consultas de evaluación del buscador

Este archivo se escribió **antes de revisar los resultados del buscador** (11-dic-2026). No se cambió
después de ver los rankings.

## Criterio escrito de relevancia

Un anuncio de los primeros 5 resultados es **relevante (1)** si un consumidor que escribió la consulta lo
consideraría una respuesta a su necesidad de compra, es decir, si cumple **todas** las condiciones que la
consulta expresa:

1. **Tipo de producto:** es del tipo pedido (máquina, repuesto, gel, espuma, crema o cera depilatoria,
   bandas, loción para después del afeitado, afeitadora eléctrica...). Un kit cuenta si su artículo
   principal es el producto pedido.
2. **Marca:** si la consulta nombra una marca o una gama (Gillette, Venus, Nivea...), el anuncio es de esa marca.
3. **Variante:** si la consulta nombra una variante (línea, tipo de piel, género, aroma), el anuncio tiene
   esa variante o no la contradice.
4. **Presentación:** si la consulta nombra una presentación ("200 ml", "x 2"), el contenido coincide
   (±5 %) o el número de unidades es el mismo.
5. **Consulta general** (nivel subcategoría): cualquier producto de ese tipo es relevante.
6. **Consulta fuera de la categoría:** solo es relevante un anuncio que de verdad sea el producto pedido.
   Si la categoría no lo tiene, ningún resultado es relevante.

Se marca **no relevante (0)** cuando no cumple alguna condición. Por ejemplo, un repuesto cuando se
pidió una máquina, otra marca cuando se nombró una, otra presentación o un producto de otro tipo.

## Consultas (8)

| # | Tipo exigido por el enunciado | Consulta |
|---|---|---|
| 1 | Términos que aparecen literalmente en los anuncios | `gel de afeitar nivea men` |
| 2 | Sinónimo o abreviatura | `rasuradora electrica` |
| 3 | Errores de digitación | `cuchiyas gilete prestobarva` |
| 4 | Incluye la presentación | `crema depilatoria 200 ml` |
| 5 | General, del nivel de una subcategoría | `cera depilatoria` |
| 6 | Específica, con marca, variante y presentación | `gillette venus breeze repuestos x 2` |
| 7 | Producto que no pertenece a la categoría | `protector solar spf 50` |
| 8 | Consulta en la que alguna estrategia puede dar resultados poco relevantes | `maquina para cortar el pelo de mascotas` |

Para cada consulta y estrategia se revisan los primeros 5 resultados. Las marcas están en
`evaluacion_consultas.csv` (columnas: consulta, estrategia, posicion, anuncio_id, relevante).
