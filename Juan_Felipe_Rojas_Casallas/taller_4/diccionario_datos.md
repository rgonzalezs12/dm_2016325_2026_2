# Diccionario de datos

Base: `comparador_precios.sqlite`

## comercios

| Campo | Tipo | Que es |
|-------|------|--------|
| comercio_id | TEXT PK | exito, jumbo o la_rebaja |
| nombre | TEXT | Nombre bonito para la UI |
| url_base | TEXT | URL del sitio web |

## ejecuciones

| Campo | Tipo | Que es |
|-------|------|--------|
| ejecucion_id | TEXT PK | Se arma como {comercio}_{fecha_hora} |
| fecha_hora_inicio | TEXT | Timestamp, zona Colombia |
| comercio_id | TEXT FK | Tienda |
| n_registros | INTEGER | Cuantos productos quedaron |
| estado | TEXT | completa / fallida / parcial / en_curso |

## observaciones

| Campo | Tipo | Que es |
|-------|------|--------|
| observacion_id | INTEGER PK | Autoincremental |
| ejecucion_id | TEXT FK | A que ejecucion pertenece |
| comercio_id | TEXT FK | De cual tienda |
| producto_id_comercio | TEXT | ID del producto en la tienda |
| sku_comercio | TEXT | SKU del item |
| nombre_producto | TEXT | Nombre como lo trae la tienda |
| nombre_estandarizado | TEXT | Nombre limpio, solo los comparables lo tienen |
| marca | TEXT | Marca original |
| marca_estandarizada | TEXT | Marca limpia (Stay Off, Raid, etc) |
| subcategoria | TEXT | Ruta de categoria en la tienda |
| presentacion | TEXT | Texto de presentacion |
| contenido_valor | REAL | Cantidad numerica |
| contenido_unidad | TEXT | Unidad: ml, g, kg, unidad |
| precio | REAL | En pesos. NULL si esta agotado o no trae precio |
| precio_regular | REAL | Precio sin descuento, NULL si no tiene |
| es_promocion | INTEGER | 1 = en promo, 0 = no |
| url | TEXT | Link al producto |
| texto_original | TEXT | Nombre + descripcion |
| fecha_hora_consulta | TEXT | Cuando se consulto |
| comparable | INTEGER | 1 si esta en las 3 tiendas, 0 si no |
| producto_comun_id | TEXT | P01 a P09, los que se pueden comparar |
| disponibilidad | TEXT | disponible / agotado / no_observado |

**UNIQUE**: (comercio_id, producto_id_comercio, ejecucion_id) - no se duplican productos en la misma ejecucion

## correcciones

| Campo | Tipo | Que es |
|-------|------|--------|
| correccion_id | INTEGER PK | Autoincremental |
| fecha | TEXT | Cuando se hizo |
| tabla | TEXT | Tabla que se corrigio |
| registro_id | TEXT | ID del registro |
| campo | TEXT | Que campo cambio |
| valor_anterior | TEXT | Valor viejo |
| valor_nuevo | TEXT | Valor nuevo |
| motivo | TEXT | Por que se corrigio |

## Vistas

**v_ultimo_precio** - ultimo precio de cada producto por tienda, incluye precio unitario

**v_cambios_precio** - diferencias de precio entre ejecuciones del mismo producto (COP y %)

**v_comparables** - los 9 productos que estan en las 3 tiendas, con precio valido (no NULL)

## Productos comparables

| ID | Producto | Contenido |
|----|----------|-----------|
| P01 | Stay Off Spray Adulto | 120 ml |
| P02 | Stay Off Amazonic Spray | 120 ml |
| P03 | Autan Crema Family | 200 g |
| P04 | Autan Aerosol | 177 ml |
| P05 | Nopikex Liquido | 120 ml |
| P06 | Nopikex Barra | 50 g |
| P07 | Bacterion Family Spray | 150 ml |
| P08 | Stay Off Ninos Spray | 120 ml |
| P09 | Bacterion Kids Crema | 120 g |

## Tablas nuevas del taller 4

Las crea `construir_objetos.R` (o el boton de actualizar de la app). Se reescriben completas cada vez; los campos originales de `observaciones` no se tocan. El `anuncio_id` es `comercio_id:producto_id_comercio`.

### textos_proc

| Campo | Tipo | Que es |
|-------|------|--------|
| anuncio_id | TEXT | Anuncio |
| comercio_id | TEXT | Tienda |
| producto_id_comercio | TEXT | ID del producto en la tienda |
| titulo | TEXT | Nombre + presentacion (si son distintos) |
| titulo_norm | TEXT | Titulo normalizado (sin html, minusculas, sin tildes, unidades unificadas) |
| descripcion_norm | TEXT | Descripcion normalizada |
| tokens_titulo | TEXT | Tokens del titulo (sin stopwords, abreviaturas expandidas, sin plurales) |
| tokens_desc | TEXT | Primeros 50 tokens de la descripcion |

### atributos_texto

| Campo | Tipo | Que es |
|-------|------|--------|
| anuncio_id | TEXT | Anuncio |
| comercio_id | TEXT | Tienda |
| producto_id_comercio | TEXT | ID del producto en la tienda |
| marca | TEXT | Marca extraida con el diccionario de marcas |
| contenido_valor | REAL | Contenido total del anuncio (si es pack, ya multiplicado) |
| contenido_unidad | TEXT | ml, g o unidad |
| n_unidades | INTEGER | Unidades del pack (NULL si no dice) |
| variante | TEXT | Palabras de variante separadas por "+" (nino, volador, amazonic, ...) |
| forma | TEXT | spray, crema, repuesto, pastilla, aparato, ... |

### emparejamientos_auto

| Campo | Tipo | Que es |
|-------|------|--------|
| anuncio_a, anuncio_b | TEXT | Los dos anuncios del par (de tiendas distintas) |
| comercio_a, comercio_b | TEXT | Sus tiendas |
| puntaje | REAL | Coseno entre titulos (tf-idf de 3-gramas de caracteres) |
| metodo | TEXT | Metodo y umbral con que se propuso |
| estado | TEXT | propuesta / validada / rechazada (sale de `revision/pares_revisados.csv`) |

### grupos_emparejados

| Campo | Tipo | Que es |
|-------|------|--------|
| anuncio_id | TEXT | Anuncio |
| comercio_id | TEXT | Tienda |
| producto_id_comercio | TEXT | ID del producto en la tienda |
| n_comercios | INTEGER | En cuantas tiendas esta el grupo (2 o 3) |
| grupo_id | TEXT | G01, G02, ... (componentes conexas de los pares validados) |
| nombre_grupo | TEXT | Nombre para mostrar (el de Jumbo o Exito) |

### temas_anuncio

| Campo | Tipo | Que es |
|-------|------|--------|
| anuncio_id | TEXT | Anuncio |
| tema_id | INTEGER | Tema de NMF (1 a 7), NULL si el titulo no tiene palabras del vocabulario |
| tema | TEXT | Nombre del tema (de `revision/nombres_temas.csv`) |

### referencia_ean

Solo para evaluar el emparejamiento, nunca es entrada del metodo.

| Campo | Tipo | Que es |
|-------|------|--------|
| comercio_id | TEXT | Tienda |
| producto_id_comercio | TEXT | ID del producto en la tienda |
| ean | TEXT | EAN del primer item del producto en los JSON de `raw/` |
| anuncio_id | TEXT | Anuncio |

### Objetos fuera de la base

- `objetos/indice.rds`: anuncios con atributos y precio, vocabulario, matrices tf-idf y bm25 (dispersas), indice de 3-gramas de caracteres, pares, grupos y temas. Lo carga la app.
- `objetos/modelo_temas.rds`: vocabulario, idf y matriz H del NMF. Solo cambia con `Rscript construir_objetos.R --temas`.
