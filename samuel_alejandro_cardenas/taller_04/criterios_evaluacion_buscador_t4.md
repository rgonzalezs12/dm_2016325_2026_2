# Criterios para evaluar el buscador (Taller 4)

Para cada consulta se revisan los primeros cinco anuncios de **TF-IDF de palabras** y de **TF-IDF de trigramas de caracteres**. La relevancia es binaria: **1** si el anuncio satisface la búsqueda, **0** si no.

Se consideran obligatorios los atributos indicados explícitamente por la consulta (marca, variante y número de unidades). No se da por confirmado un atributo ausente. La clasificación no depende del puntaje del modelo ni de la posición del resultado.

| Tipo | Consulta | Criterio para marcar 1 |
|---|---|---|
| Literal | `durex real feel` | Durex, variante Real Feel. |
| Sinónimo | `preservativos today` | Preservativos Today, aunque el anuncio diga «condones». |
| Error | `condnoes durex` | Condones de marca Durex. |
| Presentación | `condones today x 6` | Condones Today en paquete de seis unidades. |
| General | `lubricante intimo` | Lubricante para uso íntimo. |
| Específica | `condones durex extra seguro caja 3` | Durex Extra Seguro de tres unidades. |
| Fuera de categoría | `alimento para perros` | Ningún anuncio de salud sexual es relevante. |
| Difícil | `lubricante sin fragancia` | Lubricante explícitamente sin fragancia o neutro; no inferirlo por omisión. |

Las consultas y los criterios deben mantenerse fijos al comparar ambas estrategias. Una respuesta inexistente recibe relevancia 0. Solo después de revisar las 80 filas se calculan Precision@5 y MRR@5. La revisión debe indicar que se efectuó con asistencia si corresponde.
