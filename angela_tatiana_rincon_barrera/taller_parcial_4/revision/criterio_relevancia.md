# Criterio de relevancia del buscador (definido antes de revisar los resultados)

Un resultado es **relevante (1)** si el anuncio es un producto de la categoría que corresponde a lo que pide la
consulta y cumple **todas** las condiciones que la consulta hace explícitas: marca, línea, variante o tono,
público (por ejemplo, infantil), formato (spray, gel, barra) y contenido. Si la consulta no menciona una condición,
cualquier valor de esa condición sirve. En otro caso es **no relevante (0)**. La relevancia se juzga con el nombre,
la ficha técnica y la descripción del anuncio, no con el puntaje.

Consultas (8) y lo que se considera relevante:

| # | Tipo | Consulta | Relevante si el anuncio es... |
|---|---|---|---|
| 1 | Términos literales | fusion water magic | un protector de la línea Isdin Fusion Water Magic (cualquier variante o tamaño) |
| 2 | Sinónimo o abreviatura | bloqueador para niños | un protector solar para niños o bebés (kids, pediatrics, infantil) |
| 3 | Errores de digitación | protetor solar eucerin pigmnt | un protector Eucerin de la línea Pigment Control (cualquier tono o tamaño) |
| 4 | Con presentación | protector solar spray 200 ml | un protector solar en spray o bruma de 200 mL |
| 5 | General (subcategoría) | protector solar corporal | un protector solar de uso corporal (el nombre, la ficha o la descripción lo indican) |
| 6 | Específica | eucerin oil control tono medio 50 ml | el Eucerin Oil Control (gel-crema toque seco) con color tono medio de 50 mL |
| 7 | Fuera de la categoría | champu anticaspa | ningún anuncio es relevante: la respuesta correcta es no devolver resultados |
| 8 | Para examinar errores | gel calmante despues del sol | un gel o producto para después del sol (after sun, post solar) |

Para cada consulta y estrategia se revisan los 5 primeros resultados. La consulta 7 se analiza aparte: si una
estrategia no devuelve resultados, se considera correcta; si devuelve anuncios, todos son no relevantes.
