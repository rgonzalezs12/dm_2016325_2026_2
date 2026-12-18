# Diccionario de datos - comparador_precios.sqlite

Generado automáticamente desde la base (`python generar_diccionario.py`).

## v_cambios_precio (vista)

Pares de observaciones consecutivas del mismo anuncio (precio anterior vs. nuevo) en la categoría.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `comercio_nombre` | TEXT | Nombre del comercio para mostrar. | texto |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `marca_std` | TEXT | Marca estandarizada (mayúsculas, sin tildes). | texto o NULL |
| `producto_id` | TEXT | Identificador del producto dentro del sitio (productId de VTEX). | texto o NULL |
| `url` |  | Dirección del anuncio. | URL |
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `fecha_hora` | TEXT | Momento en que se consultó el precio (hora de Colombia). | ISO 8601 con -05:00 |
| `precio_nuevo` | REAL | Precio de la observación actual. | COP |
| `precio_anterior` |  | Precio de la observación inmediatamente anterior del mismo anuncio. | COP |
| `ejecucion_anterior` |  | Ejecución de la observación anterior. | ejecucion_id |
| `fecha_anterior` |  | Fecha y hora de la observación anterior. | ISO 8601 |
| `variacion_cop` |  | precio_nuevo - precio_anterior. | COP |
| `variacion_pct` |  | 100 x variación / precio_anterior. | % |

Filas: 0

## v_comparables (vista)

Observaciones de los productos comparables en su ejecución (presentes en todos los comercios).

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `obs_id` | INTEGER | Identificador de la observación. | entero |
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `fecha_hora` | TEXT | Momento en que se consultó el precio (hora de Colombia). | ISO 8601 con -05:00 |
| `fecha` |  | Fecha (día) de la consulta. | AAAA-MM-DD |
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `comercio_nombre` | TEXT | Nombre del comercio para mostrar. | texto |
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `sku_comercio` | TEXT | SKU del anuncio en el comercio; con el comercio es único. | texto |
| `ean` | TEXT | Código de barras, si el sitio lo publica. | texto o NULL |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `marca_original` | TEXT | Marca tal como la publica el comercio. | texto o NULL |
| `descripcion_original` | TEXT | Descripción publicada, sin limpiar. | texto o NULL |
| `texto_original` | TEXT | Nombre, descripción y ficha técnica como se vieron en el sitio. | texto |
| `url_anuncio` | TEXT | Dirección del anuncio en el comercio. | URL |
| `url_extraccion` |  | Página de la que se extrajo el precio. | URL |
| `raw_clave` | TEXT | Archivo de la copia cruda en raw/<comercio>/<ejecucion>/ (sin .gz) que originó la observación. | texto |
| `precio` | REAL | Precio vigente al momento de la consulta. | COP, > 0 (NULL solo si está descartada) |
| `precio_lista` | REAL | Precio antes del descuento, si el sitio lo muestra; si no, NULL. | COP o NULL |
| `en_promocion` | INTEGER | 1 si el precio de lista es mayor que el precio vigente. | 1 | 0 | NULL |
| `disponible` | INTEGER | Disponibilidad indicada por el sitio. | 1 disponible | 0 agotado | NULL sin dato |
| `disponibilidad` |  | Estado de disponibilidad de la observación. | disponible | agotado | sin_dato |
| `moneda` | TEXT | Moneda. | COP |
| `en_categoria` | INTEGER | 1 si pertenece a la categoría 29, 0 si queda excluido, NULL si hay que revisarlo. | 1 | 0 | NULL |
| `motivo_categoria` | TEXT | Regla que decidió la pertenencia o la exclusión. | texto |
| `confianza_categoria` | TEXT | Cómo se obtuvo la clasificación. | declarado | heredado por EAN |
| `principio_activo_std` | TEXT | Principios activos detectados, estandarizados y unidos con '+'. | texto o NULL |
| `subcategoria_std` | TEXT | Subcategoría estandarizada por uso y vía de administración. | texto o NULL |
| `marca_std` | TEXT | Marca estandarizada (mayúsculas, sin tildes). | texto o NULL |
| `concentracion` | TEXT | Concentración estandarizada extraída del nombre ('500 mg', '1 %', '160 mg/5ml'). | texto o NULL |
| `contenido_valor` | REAL | Contenido declarado del empaque tal como se extrajo. | número o NULL |
| `contenido_unidad` | TEXT | Unidad del contenido extraído. | ml | g | un | NULL |
| `contenido_total` | REAL | Contenido total normalizado (1 L = 1000 mL, 1 kg = 1000 g). | mL, g o unidades |
| `unidad_base` | TEXT | Unidad normalizada de contenido_total. | mL | g | unidad |
| `es_paquete_promo` | INTEGER | 1 si el nombre indica oferta o paquete promocional (no es una presentación única). | 1 | 0 |
| `n_dup_en_comercio` | INTEGER | Anuncios del mismo producto en el mismo comercio y ejecución. | entero |
| `dup_conflicto` | INTEGER | 1 si esos duplicados traen precios distintos. | 1 | 0 |
| `producto_id` | TEXT | Identificador del producto dentro del sitio (productId de VTEX). | texto o NULL |
| `regla` | TEXT | Regla de correspondencia aplicada (R1 por EAN y contenido, R2 por marca, activos, concentración y contenido). | texto |
| `comparable` |  | 1 si fue comparable (en los tres comercios con precio) en al menos una ejecución. | 1 | 0 |
| `precio_unitario` |  | Precio por unidad de contenido = precio / contenido_total. | COP por mL, g o unidad (según unidad_base) |

Filas: 129

## v_disponibilidad (vista)

Estado de cada anuncio de la categoría en cada ejecución: disponible, agotado según el sitio, no observado o sin dato.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `estado` |  | Estado del anuncio en la ejecución. | disponible | agotado | no_observado | sin_dato |

Filas: 643

## v_observaciones (vista)

Vista base: observación válida + anuncio + clasificación + correspondencia + precio unitario.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `obs_id` | INTEGER | Identificador de la observación. | entero |
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `fecha_hora` | TEXT | Momento en que se consultó el precio (hora de Colombia). | ISO 8601 con -05:00 |
| `fecha` |  | Fecha (día) de la consulta. | AAAA-MM-DD |
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `comercio_nombre` | TEXT | Nombre del comercio para mostrar. | texto |
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `sku_comercio` | TEXT | SKU del anuncio en el comercio; con el comercio es único. | texto |
| `ean` | TEXT | Código de barras, si el sitio lo publica. | texto o NULL |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `marca_original` | TEXT | Marca tal como la publica el comercio. | texto o NULL |
| `descripcion_original` | TEXT | Descripción publicada, sin limpiar. | texto o NULL |
| `texto_original` | TEXT | Nombre, descripción y ficha técnica como se vieron en el sitio. | texto |
| `url_anuncio` | TEXT | Dirección del anuncio en el comercio. | URL |
| `url_extraccion` |  | Página de la que se extrajo el precio. | URL |
| `raw_clave` | TEXT | Archivo de la copia cruda en raw/<comercio>/<ejecucion>/ (sin .gz) que originó la observación. | texto |
| `precio` | REAL | Precio vigente al momento de la consulta. | COP, > 0 (NULL solo si está descartada) |
| `precio_lista` | REAL | Precio antes del descuento, si el sitio lo muestra; si no, NULL. | COP o NULL |
| `en_promocion` | INTEGER | 1 si el precio de lista es mayor que el precio vigente. | 1 | 0 | NULL |
| `disponible` | INTEGER | Disponibilidad indicada por el sitio. | 1 disponible | 0 agotado | NULL sin dato |
| `disponibilidad` |  | Estado de disponibilidad de la observación. | disponible | agotado | sin_dato |
| `moneda` | TEXT | Moneda. | COP |
| `en_categoria` | INTEGER | 1 si pertenece a la categoría 29, 0 si queda excluido, NULL si hay que revisarlo. | 1 | 0 | NULL |
| `motivo_categoria` | TEXT | Regla que decidió la pertenencia o la exclusión. | texto |
| `confianza_categoria` | TEXT | Cómo se obtuvo la clasificación. | declarado | heredado por EAN |
| `principio_activo_std` | TEXT | Principios activos detectados, estandarizados y unidos con '+'. | texto o NULL |
| `subcategoria_std` | TEXT | Subcategoría estandarizada por uso y vía de administración. | texto o NULL |
| `marca_std` | TEXT | Marca estandarizada (mayúsculas, sin tildes). | texto o NULL |
| `concentracion` | TEXT | Concentración estandarizada extraída del nombre ('500 mg', '1 %', '160 mg/5ml'). | texto o NULL |
| `contenido_valor` | REAL | Contenido declarado del empaque tal como se extrajo. | número o NULL |
| `contenido_unidad` | TEXT | Unidad del contenido extraído. | ml | g | un | NULL |
| `contenido_total` | REAL | Contenido total normalizado (1 L = 1000 mL, 1 kg = 1000 g). | mL, g o unidades |
| `unidad_base` | TEXT | Unidad normalizada de contenido_total. | mL | g | unidad |
| `es_paquete_promo` | INTEGER | 1 si el nombre indica oferta o paquete promocional (no es una presentación única). | 1 | 0 |
| `n_dup_en_comercio` | INTEGER | Anuncios del mismo producto en el mismo comercio y ejecución. | entero |
| `dup_conflicto` | INTEGER | 1 si esos duplicados traen precios distintos. | 1 | 0 |
| `producto_id` | TEXT | Identificador del producto dentro del sitio (productId de VTEX). | texto o NULL |
| `regla` | TEXT | Regla de correspondencia aplicada (R1 por EAN y contenido, R2 por marca, activos, concentración y contenido). | texto |
| `comparable` |  | 1 si fue comparable (en los tres comercios con precio) en al menos una ejecución. | 1 | 0 |
| `precio_unitario` |  | Precio por unidad de contenido = precio / contenido_total. | COP por mL, g o unidad (según unidad_base) |

Filas: 1197

## v_ultimo_precio (vista)

Última observación de cada anuncio de la categoría (por fecha y hora).

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `obs_id` | INTEGER | Identificador de la observación. | entero |
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `fecha_hora` | TEXT | Momento en que se consultó el precio (hora de Colombia). | ISO 8601 con -05:00 |
| `fecha` |  | Fecha (día) de la consulta. | AAAA-MM-DD |
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `comercio_nombre` | TEXT | Nombre del comercio para mostrar. | texto |
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `sku_comercio` | TEXT | SKU del anuncio en el comercio; con el comercio es único. | texto |
| `ean` | TEXT | Código de barras, si el sitio lo publica. | texto o NULL |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `marca_original` | TEXT | Marca tal como la publica el comercio. | texto o NULL |
| `descripcion_original` | TEXT | Descripción publicada, sin limpiar. | texto o NULL |
| `texto_original` | TEXT | Nombre, descripción y ficha técnica como se vieron en el sitio. | texto |
| `url_anuncio` | TEXT | Dirección del anuncio en el comercio. | URL |
| `url_extraccion` |  | Página de la que se extrajo el precio. | URL |
| `raw_clave` | TEXT | Archivo de la copia cruda en raw/<comercio>/<ejecucion>/ (sin .gz) que originó la observación. | texto |
| `precio` | REAL | Precio vigente al momento de la consulta. | COP, > 0 (NULL solo si está descartada) |
| `precio_lista` | REAL | Precio antes del descuento, si el sitio lo muestra; si no, NULL. | COP o NULL |
| `en_promocion` | INTEGER | 1 si el precio de lista es mayor que el precio vigente. | 1 | 0 | NULL |
| `disponible` | INTEGER | Disponibilidad indicada por el sitio. | 1 disponible | 0 agotado | NULL sin dato |
| `disponibilidad` |  | Estado de disponibilidad de la observación. | disponible | agotado | sin_dato |
| `moneda` | TEXT | Moneda. | COP |
| `en_categoria` | INTEGER | 1 si pertenece a la categoría 29, 0 si queda excluido, NULL si hay que revisarlo. | 1 | 0 | NULL |
| `motivo_categoria` | TEXT | Regla que decidió la pertenencia o la exclusión. | texto |
| `confianza_categoria` | TEXT | Cómo se obtuvo la clasificación. | declarado | heredado por EAN |
| `principio_activo_std` | TEXT | Principios activos detectados, estandarizados y unidos con '+'. | texto o NULL |
| `subcategoria_std` | TEXT | Subcategoría estandarizada por uso y vía de administración. | texto o NULL |
| `marca_std` | TEXT | Marca estandarizada (mayúsculas, sin tildes). | texto o NULL |
| `concentracion` | TEXT | Concentración estandarizada extraída del nombre ('500 mg', '1 %', '160 mg/5ml'). | texto o NULL |
| `contenido_valor` | REAL | Contenido declarado del empaque tal como se extrajo. | número o NULL |
| `contenido_unidad` | TEXT | Unidad del contenido extraído. | ml | g | un | NULL |
| `contenido_total` | REAL | Contenido total normalizado (1 L = 1000 mL, 1 kg = 1000 g). | mL, g o unidades |
| `unidad_base` | TEXT | Unidad normalizada de contenido_total. | mL | g | unidad |
| `es_paquete_promo` | INTEGER | 1 si el nombre indica oferta o paquete promocional (no es una presentación única). | 1 | 0 |
| `n_dup_en_comercio` | INTEGER | Anuncios del mismo producto en el mismo comercio y ejecución. | entero |
| `dup_conflicto` | INTEGER | 1 si esos duplicados traen precios distintos. | 1 | 0 |
| `producto_id` | TEXT | Identificador del producto dentro del sitio (productId de VTEX). | texto o NULL |
| `regla` | TEXT | Regla de correspondencia aplicada (R1 por EAN y contenido, R2 por marca, activos, concentración y contenido). | texto |
| `comparable` |  | 1 si fue comparable (en los tres comercios con precio) en al menos una ejecución. | 1 | 0 |
| `precio_unitario` |  | Precio por unidad de contenido = precio / contenido_total. | COP por mL, g o unidad (según unidad_base) |
| `orden` |  | Posición de la observación por anuncio (1 = la más reciente). | entero |

Filas: 643

## anuncios (tabla)

Cada producto tal como aparece publicado en un comercio (SKU del comercio); guarda el texto original sin limpiar.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `anuncio_id` | INTEGER | Identificador interno del anuncio. | entero |
| `comercio` | TEXT | Comercio donde se publica. | texto, FK a comercios |
| `producto_id` | TEXT | Identificador del producto dentro del sitio (productId de VTEX). | texto o NULL |
| `sku_comercio` | TEXT | SKU del anuncio en el comercio; con el comercio es único. | texto |
| `ean` | TEXT | Código de barras, si el sitio lo publica. | texto o NULL |
| `referencia` | TEXT | Referencia del producto en el sitio. | texto o NULL |
| `nombre_original` | TEXT | Nombre del producto tal como lo publica el comercio (sin limpiar). | texto |
| `marca_original` | TEXT | Marca tal como la publica el comercio. | texto o NULL |
| `descripcion_original` | TEXT | Descripción publicada, sin limpiar. | texto o NULL |
| `categoria_origen` | TEXT | Rutas de categoría del sitio a las que pertenece el producto. | texto o NULL |
| `categoria_consulta` | TEXT | Categoría o sección consultada para llegar al producto. | texto |
| `url` | TEXT | Dirección del anuncio. | URL |
| `texto_original` | TEXT | Nombre, descripción y ficha técnica como se vieron en el sitio. | texto |
| `primera_ejecucion` | TEXT | Primera ejecución en que se observó el anuncio. | ejecucion_id |

Filas: 1197

## clasificacion (tabla)

Campos estandarizados derivados del texto original: pertenencia a la categoría, marca, subcategoría, contenido normalizado.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `anuncio_id` | INTEGER | Anuncio clasificado. | entero, FK a anuncios |
| `en_categoria` | INTEGER | 1 si pertenece a la categoría 29, 0 si queda excluido, NULL si hay que revisarlo. | 1 | 0 | NULL |
| `motivo_categoria` | TEXT | Regla que decidió la pertenencia o la exclusión. | texto |
| `confianza_categoria` | TEXT | Cómo se obtuvo la clasificación. | declarado | heredado por EAN |
| `principio_activo_std` | TEXT | Principios activos detectados, estandarizados y unidos con '+'. | texto o NULL |
| `forma` | TEXT | Forma farmacéutica deducida del nombre. | solido oral | liquido oral | topico (gel/crema/spray) | parche | NULL |
| `venta` | TEXT | Condición de venta informada por el sitio. | OTC | Con formula medica | No informado |
| `es_paquete_promo` | INTEGER | 1 si el nombre indica oferta o paquete promocional (no es una presentación única). | 1 | 0 |
| `pediatrico` | INTEGER | 1 si el nombre indica uso pediátrico. | 1 | 0 |
| `ean_norm` | TEXT | EAN normalizado: solo dígitos, sin ceros a la izquierda, mínimo 8. | texto o NULL |
| `marca_std` | TEXT | Marca estandarizada (mayúsculas, sin tildes). | texto o NULL |
| `subcategoria_std` | TEXT | Subcategoría estandarizada por uso y vía de administración. | texto o NULL |
| `concentracion` | TEXT | Concentración estandarizada extraída del nombre ('500 mg', '1 %', '160 mg/5ml'). | texto o NULL |
| `contenido_valor` | REAL | Contenido declarado del empaque tal como se extrajo. | número o NULL |
| `contenido_unidad` | TEXT | Unidad del contenido extraído. | ml | g | un | NULL |
| `contenido_total` | REAL | Contenido total normalizado (1 L = 1000 mL, 1 kg = 1000 g). | mL, g o unidades |
| `unidad_base` | TEXT | Unidad normalizada de contenido_total. | mL | g | unidad |
| `n_dup_en_comercio` | INTEGER | Anuncios del mismo producto en el mismo comercio y ejecución. | entero |
| `dup_conflicto` | INTEGER | 1 si esos duplicados traen precios distintos. | 1 | 0 |

Filas: 1197

## comercios (tabla)

Catálogo de comercios (farmacias) de los que se extraen precios.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `comercio` | TEXT | Identificador corto del comercio (clave de carpeta en raw/). | texto: larebaja | cafam | locatel |
| `nombre` | TEXT | Nombre que se muestra en la aplicación. | texto |
| `base_url` | TEXT | Dirección base del sitio. | URL |

Filas: 3

## correcciones (tabla)

Bitácora de correcciones a datos del Taller 1: fecha, registro afectado, valor anterior, valor nuevo y motivo.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `correccion_id` | INTEGER | Identificador de la corrección. | entero |
| `fecha` | TEXT | Fecha y hora en que se aplicó la corrección. | ISO 8601 con -05:00 |
| `tabla` | TEXT | Tabla afectada. | texto |
| `registro` | TEXT | Registro afectado (llave legible). | texto |
| `campo` | TEXT | Campo corregido. | texto |
| `valor_anterior` | TEXT | Valor antes de corregir (tal como lo guardó el Taller 1). | texto |
| `valor_nuevo` | TEXT | Valor después de corregir. | texto |
| `motivo` | TEXT | Por qué se corrigió. | texto |

Filas: 25

## correspondencia (tabla)

Enlaza cada anuncio con su producto común y marca si fue comparable.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `anuncio_id` | INTEGER | Anuncio. | entero, FK a anuncios |
| `producto_id` | TEXT | Producto común al que pertenece. | texto, FK a productos |
| `comparable` | INTEGER | Si fue comparable en la última ejecución procesada. | 1 | 0 |
| `regla` | TEXT | Regla de correspondencia aplicada (R1 por EAN y contenido, R2 por marca, activos, concentración y contenido). | texto |

Filas: 1014

## ejecuciones (tabla)

Una fila por comercio y corrida de recolección: registros recibidos, total que declara el sitio y estado.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `ejecucion_id` | TEXT | Identificador de la corrida (hora de inicio en Colombia). | texto AAAAMMDDTHHMMSS |
| `comercio` | TEXT | Comercio recolectado. | texto, FK a comercios |
| `inicio` | TEXT | Inicio de la recolección del comercio. | ISO 8601 con -05:00 |
| `fin` | TEXT | Fin de la recolección del comercio. | ISO 8601 con -05:00 |
| `modo` | TEXT | Origen de los datos de la corrida. | online | offline |
| `n_registros` | INTEGER | Registros (SKU) recibidos del sitio, antes de validar. | entero |
| `n_productos` | INTEGER | Productos distintos recibidos. | entero |
| `total_sitio` | INTEGER | Total de resultados que declara el propio sitio, cuando lo informa. | entero o NULL |
| `estado` | TEXT | Resultado de la corrida del comercio. | completa | parcial | fallida |
| `notas` | TEXT | Detalle: insertados, rechazados, categorías, motivo del fallo. | texto |

Filas: 3

## familias (tabla)

Agrupa presentaciones del mismo producto en distintos tamaños (para comparar precio por unidad).

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `producto_id` | TEXT | Presentación comparable. | texto, FK a productos |
| `familia` | TEXT | Marca + principio activo + concentración + línea + unidad: presentaciones del mismo producto. | texto |
| `n_tamanos` | INTEGER | Cuántos tamaños distintos tiene la familia. | entero |

Filas: 43

## obs_comparable (tabla)

Si cada observación fue comparable DENTRO de su ejecución (producto presente con precio en todos los comercios).

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `obs_id` | INTEGER | Observación. | entero, FK a observaciones |
| `ejecucion_id` | TEXT | Ejecución de la observación. | ejecucion_id |
| `comparable` | INTEGER | 1 si la observación fue comparable dentro de su ejecución. | 1 | 0 |

Filas: 1197

## observaciones (tabla)

Precio de un anuncio en un momento dado (hecho). Solo entran observaciones que superan la validación; las del Taller 1 sin precio quedan marcadas como descartadas, no se borran.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `obs_id` | INTEGER | Identificador de la observación. | entero |
| `ejecucion_id` | TEXT | Ejecución a la que pertenece. | ejecucion_id |
| `comercio` | TEXT | Comercio de la observación. | texto |
| `anuncio_id` | INTEGER | Anuncio observado. | entero, FK a anuncios |
| `fecha_hora` | TEXT | Momento en que se consultó el precio (hora de Colombia). | ISO 8601 con -05:00 |
| `precio` | REAL | Precio vigente al momento de la consulta. | COP, > 0 (NULL solo si está descartada) |
| `precio_lista` | REAL | Precio antes del descuento, si el sitio lo muestra; si no, NULL. | COP o NULL |
| `en_promocion` | INTEGER | 1 si el precio de lista es mayor que el precio vigente. | 1 | 0 | NULL |
| `disponible` | INTEGER | Disponibilidad indicada por el sitio. | 1 disponible | 0 agotado | NULL sin dato |
| `moneda` | TEXT | Moneda. | COP |
| `url` | TEXT | Página de la que se extrajo el precio. | URL |
| `raw_clave` | TEXT | Archivo de la copia cruda en raw/<comercio>/<ejecucion>/ (sin .gz) que originó la observación. | texto |
| `descartada` | INTEGER | 1 si la observación se marcó como descartada (no se borra). | 1 | 0 |
| `motivo_descarte` | TEXT | Por qué se descartó. | texto o NULL |

Filas: 1197

## observaciones_rechazadas (tabla)

Registros que no superaron la validación antes de insertar, con el motivo del rechazo.

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `rechazo_id` | INTEGER | Identificador del rechazo. | entero |
| `ejecucion_id` | TEXT | Ejecución en que se rechazó. | ejecucion_id |
| `comercio` | TEXT | Comercio del registro. | texto |
| `sku_comercio` | TEXT | SKU del registro rechazado. | texto o NULL |
| `nombre_original` | TEXT | Nombre del registro rechazado. | texto o NULL |
| `url` | TEXT | URL del registro rechazado. | URL o NULL |
| `fecha_hora` | TEXT | Fecha y hora de consulta, si existía. | ISO 8601 o NULL |
| `precio` | REAL | Precio recibido (puede faltar o ser inválido). | COP o NULL |
| `disponible` | INTEGER | Disponibilidad indicada (un agotado sin precio se registra aquí). | 1 | 0 | NULL |
| `raw_clave` | TEXT | Copia cruda de origen. | texto |
| `motivo` | TEXT | Regla de validación que falló. | texto |
| `registrado` | TEXT | Momento del rechazo. | ISO 8601 con -05:00 |

Filas: 2

## productos (tabla)

Producto/presentación común entre comercios (mismo EAN y mismo contenido).

| Columna | Tipo SQLite | Significado | Valores / unidad |
|---|---|---|---|
| `producto_id` | TEXT | Identificador común: 'EAN' + código + '-' + contenido con formato fijo (p. ej. EAN7702132004330-16.0un). | texto |
| `descripcion` | TEXT | Nombre más largo entre los anuncios del producto. | texto |
| `marca_std` | TEXT | Marca más frecuente entre los anuncios. | texto o NULL |
| `subcategoria_std` | TEXT | Subcategoría más frecuente entre los anuncios. | texto o NULL |
| `contenido_valor` | REAL | Contenido del empaque. | número |
| `contenido_unidad` | TEXT | Unidad del contenido. | ml | g | un |
| `contenido_total` | REAL | Contenido total normalizado. | mL, g o unidades |
| `unidad_base` | TEXT | Unidad normalizada de contenido_total. | mL | g | unidad |
| `unidades_empaque` | INTEGER | Número de unidades del empaque (1 si el contenido es ml o g). | entero |
| `concentracion` | TEXT | Concentración estandarizada. | texto o NULL |
| `comparable` | INTEGER | 1 si fue comparable (en los tres comercios con precio) en al menos una ejecución. | 1 | 0 |
| `principio_activo_std` | TEXT | Unión de los principios activos que declare algún comercio. | texto o NULL |

Filas: 846
