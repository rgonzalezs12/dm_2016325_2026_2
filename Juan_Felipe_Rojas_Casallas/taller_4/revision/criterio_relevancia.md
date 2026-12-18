# Criterio de relevancia del buscador

Lo escribi antes de correr las consultas, para no acomodarlo a lo que saliera.

Un anuncio es **relevante** (1) para una consulta si un comprador que escribio esa consulta lo compraria o al menos lo querria ver. Si no, es irrelevante (0).

Reglas:

1. Lo que manda es lo que la persona quiso decir, no las palabras exactas. Si busca "veneno cucarachas" sirve cualquier insecticida que diga que mata cucarachas, aunque no diga "veneno".
2. Si la consulta nombra una marca, solo cuentan anuncios de esa marca.
3. Si la consulta dice para quien es (ninos, bebe, adulto), un producto para otro publico no es relevante. Un producto "familiar" o sin publico si cuenta para adulto, pero no para ninos ni bebe.
4. Si la consulta dice el tipo de producto (repelente, insecticida, trampa, pastillas, espiral, crema, spray) el anuncio tiene que ser de ese tipo. Para efectos de esto spray, aerosol, locion liquida y atomizador son lo mismo.
5. Si la consulta dice el insecto (cucarachas, zancudos, pulgas, hormigas, voladores, rastreros) el producto tiene que servir para ese insecto segun su nombre o su descripcion. Un insecticida "multiproposito" o "mata todo" cuenta.
6. Si la consulta trae un tamano ("400 ml"), un tamano distinto del mismo producto **si cuenta** como relevante, porque igual le sirve para comparar, pero un producto que no tiene nada que ver con lo demas de la consulta no cuenta solo por tener el mismo tamano.
7. Una consulta de algo que no es de la categoria (por ejemplo champu) no tiene ningun anuncio relevante. Si el buscador devuelve algo, se marca 0.
8. Anuncios que no son repelentes ni insecticidas (cremas de la cara, aparatos que no son contra insectos) nunca son relevantes, salvo que la consulta los pida.

Cada consulta se revisa con las dos estrategias (TF-IDF con coseno y BM25), mirando los 5 primeros resultados.

Nota agregada despues: en la primera corrida TF-IDF y BM25 salian casi iguales, entonces agregue una tercera estrategia (TF-IDF de 3-gramas de caracteres, sin corrector). La revise con este mismo criterio, sin cambiarle nada a las reglas ni a las consultas.

## Consultas (definidas antes de ver resultados)

| # | Tipo que pide el enunciado | Consulta |
|---|---|---|
| 1 | terminos que aparecen tal cual en los anuncios | insecticida aerosol voladores |
| 2 | sinonimo o abreviatura | veneno para cucarachas |
| 3 | errores de digitacion | repelnte para ninos en esprai |
| 4 | incluye la presentacion | raid 400 ml |
| 5 | general, nivel subcategoria | repelente de insectos |
| 6 | especifica (marca, variante y presentacion) | bacterion kids crema 120 g |
| 7 | producto que no es de la categoria | champu anticaspa |
| 8 | una donde espero que alguna estrategia falle | aparato electrico contra zancudos |
