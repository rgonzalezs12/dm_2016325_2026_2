# Diccionario de Datos - Comparador de Precios (Taller 4 · Base Taller 2 Corregida)

Este diccionario describe todas las tablas base, tablas derivadas de trazabilidad/minería de texto y vistas SQL implementadas en `comparador_precios.sqlite`. Las tablas y vistas originales del Taller 2 se conservan sin alterar los textos ni observaciones históricas.

---

## 1. Tablas Base (Heredadas del Taller 2)

### 1.1 `comercios`
Dimensión que almacena las cadenas de retail monitoreadas.
* **`Comercio` (TEXT, UNIQUE):** Nombre de la cadena de supermercados (`Exito`, `Olimpica`, `Jumbo`).
* **`id_comercio` (INTEGER, UNIQUE):** Identificador entero único del comercio (`1 = Exito`, `2 = Olimpica`, `3 = Jumbo`).

### 1.2 `productos_homologados`
Catálogo de llaves estandarizadas generadas por las reglas iniciales del Taller 2.
* **`id_homologado` (TEXT, UNIQUE):** Código concatenado (`MARCA_MASCOTA_ETAPA_CATEGORIA_PRESENTACION_SABOR`).
* **`marca` (TEXT):** Marca limpia asignada en el Taller 2.
* **`mascota` (TEXT):** Especie objetivo según Taller 2 (`PERRO`, `GATO`, `GENERAL`).
* **`etapa_vida` (TEXT):** Etapa fisiológica (`CACHORRO`, `ADULTO`, `SENIOR`, `ESTERILIZADO`, `TODA_ETAPA`).
* **`sabor` (TEXT):** Proteína detectada en el Taller 2 (o `MIXTO_ND`).
* **`categoria` (TEXT):** Subcategoría heurística del Taller 2 (`Alimento Seco`, `Alimento Humedo`, `Alimento Húmedo`, `Snack`, `Accesorios`, `Juguete`, `Arena`, `Medicamento`, `Sin categoria`).
* **`presentacion_estandar` (TEXT):** Contenido en formato texto del Taller 2 (ej. `1500 gr`, `100 gr`, o `NULL`).

### 1.3 `anuncios`
Dimensión de anuncios únicos recolectados en cada comercio (unidad de análisis del corpus en el Taller 4).
* **`id_anuncio` (TEXT, UNIQUE):** Ruta relativa URL/SKU extraída de la tarjeta del producto (`/.../p`).
* **`id_comercio` (INTEGER):** Clave foránea hacia `comercios(id_comercio)`.
* **`id_homologado` (TEXT):** Clave de referencia hacia `productos_homologados(id_homologado)`.
* **`marca` (TEXT):** Marca almacenada durante el scraping del Taller 2 (contiene etiquetas como `OTRA/SIN MARCA` en Éxito o vendedores de marketplace como `PROVIPETS MARKET` en Olímpica).
* **`texto_original` (TEXT):** Título/nombre crudo inalterado del anuncio tal como se publicó en el sitio web.
* **`pagina_origen` (TEXT):** URL paginada del listado de categoría desde donde se extrajo el anuncio.

### 1.4 `precios_historial`
Tabla de hechos con la serie histórica de observaciones de precio (protegida contra duplicados futuros mediante el trigger `trg_precios_no_duplicados`).
* **`id_anuncio` (TEXT):** Clave foránea hacia `anuncios(id_anuncio)`.
* **`precio` (REAL):** Precio de etiqueta observado en pesos colombianos (`COP > 0`).
* **`precio_x_und` (REAL):** Precio efectivo por paquete calculado en el Taller 2 (`COP`).
* **`fecha_consulta` (TEXT):** Marca temporal de captura en formato ISO 8601 (`YYYY-MM-DDTHH:MM:SS-0500`).
* **`id_ejecucion` (TEXT):** Identificador del lote/ejecución del scraper.

### 1.5 `correcciones`
Bitácora de auditoría de las correcciones aplicadas sobre la estructura de entregas anteriores.
* **`id_correccion` (INTEGER, PK):** Identificador autoincremental.
* **`fecha` (TEXT, NOT NULL):** Fecha y hora del registro.
* **`registro_afectado` (TEXT):** Componente o regla corregida.
* **`valor_anterior` (TEXT):** Comportamiento o estructura previa.
* **`valor_nuevo` (TEXT):** Estructura o regla corregida.
* **`motivo` (TEXT, NOT NULL):** Justificación técnica de la corrección.

---

## 2. Tablas Aditivas de Trazabilidad y Minería de Texto (Taller 4)

### 2.1 `ejecuciones`
Registro maestro de cada corrida del motor de scraping (poblada desde el historial e integrada con nuevas ejecuciones).
* **`id_ejecucion` (TEXT, PK):** Identificador único de la ejecución.
* **`fecha_hora_inicio` (TEXT, NOT NULL):** Primera marca temporal ISO 8601 de la corrida.
* **`fecha_hora_fin` (TEXT):** Última marca temporal ISO 8601 de la corrida.
* **`comercios_incluidos` (TEXT):** Lista separada por comas de los comercios recolectados en la corrida.
* **`n_comercios` (INTEGER, NOT NULL):** Cantidad de comercios con datos en la corrida (`0` a `3`).
* **`numero_registros` (INTEGER, NOT NULL):** Total de observaciones de precio registradas.
* **`anuncios_unicos` (INTEGER, NOT NULL):** Total de anuncios distintos observados en la corrida.
* **`modo` (TEXT):** Modalidad de recolección (`historico`, `offline`, `online`).
* **`estado` (TEXT, NOT NULL):** Estado de completitud (`completa`, `parcial`, `fallida`).

### 2.2 `rechazos`
Bitácora de observaciones crudas descartadas por las reglas de validación (`validacion.R` / `scraper.R`) antes de insertar en SQLite.
* **`id_rechazo` (INTEGER, PK):** Identificador autoincremental.
* **`id_ejecucion` (TEXT):** Ejecución en la que ocurrió el rechazo.
* **`fecha_rechazo` (TEXT, NOT NULL):** Marca temporal ISO 8601 del rechazo.
* **`comercio` (TEXT):** Comercio de origen.
* **`id_anuncio` (TEXT):** Identificador/URL cruda del anuncio (si existe).
* **`texto_original` (TEXT):** Texto crudo extraído.
* **`precio_crudo` (TEXT):** Cadena original de precio que falló la validación.
* **`pagina_origen` (TEXT):** URL de la página consultada.
* **`motivo_rechazo` (TEXT, NOT NULL):** Causa explícita del descarte (precio nulo/`<= 0`, URL faltante, texto vacío o duplicado en la misma ejecución).

### 2.3 `atributos_texto`
Atributos estructurados extraídos automáticamente por `texto.R` a partir de `anuncios.texto_original` mediante expresiones regulares, gazetteer del corpus y distancia de Levenshtein (sin sobrescribir tablas originales).
* **`id_anuncio` (TEXT, PK):** Clave foránea hacia `anuncios(id_anuncio)`.
* **`excluido_corpus` (INTEGER, NOT NULL):** Indicador binario (`1` = anuncio infiltrado ajeno a mascotas excluido del corpus NLP; `0` = anuncio válido de la categoría Mascotas).
* **`motivo_exclusion` (TEXT):** Razón explícita de exclusión cuando `excluido_corpus = 1` (`NULL` si es válido).
* **`marca_extraida` (TEXT):** Marca o laboratorio canónico unificado con gazetteer + distancia de Levenshtein (`umbral_norm <= 0.20`).
* **`contenido` (REAL):** Contenido neto total del anuncio expresado en la unidad normalizada (`g`, `mL` o `unidad`; en multipacks equivale a `num_unidades * contenido_unitario`).
* **`unidad` (TEXT):** Unidad de medida normalizada estrictamente a `g`, `mL` o `unidad` (`NULL` cuando el anuncio no declara presentación).
* **`num_unidades` (INTEGER, NOT NULL):** Cantidad de unidades que componen el empaque (`1` en empaque individual; `> 1` en paquetes múltiples o cajas de tabletas/pañitos).
* **`contenido_unitario` (REAL):** Magnitud individual de cada unidad dentro de un paquete múltiple en la misma `unidad`.
* **`variante` (TEXT):** Descripción consolidada de variante (`especie | etapa | sabor/fragancia | talla/color/rango`).
* **`especie` (TEXT):** Especie detectada por reglas de texto o marca inequívoca (`Perro`, `Gato`, `Perro/Gato`, `Ave` o `NULL`).
* **`etapa` (TEXT):** Etapa fisiológica o tamaño de raza detectado (`Cachorro`, `Adulto`, `Senior`, `Esterilizado`, `Raza pequeña`, `Raza mediana/grande`, `Todos los tamaños`).
* **`sublinea` (TEXT):** Sublínea comercial, fórmula veterinaria o raza específica extraída (`Hogareños`, `Triple Proteína`, `Alta Proteína`, `Control de Peso`, `Leche`, `3 Cereales`, `Megamix`, `Triple Delicious Mar`, `Original`, `+Pro`, `Digestión Avanzada`, `Sedentarios`, `Urinary`, `Obesidad`, `Optimal Care`, `Shih Tzu`, etc.).
* **`sabor_fragancia` (TEXT):** Sabores, proteínas o fragancias extraídas (`pollo`, `salmon + cordero`, `carne a la parrilla`, `parrillada mixta`, `res`, `lavanda`, etc.).
* **`talla_color` (TEXT):** Talla física, dimensiones, color o rango de peso corporal en accesorios/medicamentos (`Talla M`, `100 x 72 cm`, `7.6-15 kg`, `Grande`, `Azul`, etc.).
* **`texto_normalizado` (TEXT):** Representación textual normalizada del anuncio empleada para indexación vectorial.

### 2.4 `emparejamientos_auto`
Pares de anuncios equivalentes entre comercios distintos propuestos por el algoritmo de emparejamiento automático de la Fase 3 (`texto.R`), sin emplear `id_anuncio`, `id_homologado`, `Producto`, SKU ni EAN como entrada.
* **`id_par` (INTEGER, PK):** Identificador único secuencial del par propuesto.
* **`id_anuncio_1` (TEXT, NOT NULL):** Clave del primer anuncio (`comercio_1 < comercio_2` alfabéticamente).
* **`comercio_1` (TEXT, NOT NULL):** Comercio del primer anuncio.
* **`id_anuncio_2` (TEXT, NOT NULL):** Clave del segundo anuncio.
* **`comercio_2` (TEXT, NOT NULL):** Comercio del segundo anuncio.
* **`marca` (TEXT):** Marca canónica común a ambos anuncios.
* **`contenido` (REAL):** Contenido neto común normalizado.
* **`unidad` (TEXT):** Unidad común normalizada (`g`, `mL` o `unidad`).
* **`num_unidades` (INTEGER):** Número de unidades por empaque común.
* **`variante_1` (TEXT):** Variante extraída del primer anuncio.
* **`variante_2` (TEXT):** Variante extraída del segundo anuncio.
* **`sim_tfidf` (REAL):** Similitud coseno calculada sobre la matriz TF-IDF dispersa (`[0, 1]`).
* **`sim_jaccard` (REAL):** Similitud de Jaccard sobre tokens distintivos normalizados (`[0, 1]`).
* **`sim_atributos` (REAL):** Puntaje de acuerdo y completitud de atributos estructurados (`[0, 1]`).
* **`puntaje` (REAL, NOT NULL):** Puntaje combinado de similitud (`0.50 * sim_tfidf + 0.30 * sim_jaccard + 0.20 * sim_atributos`).
* **`metodo` (TEXT, NOT NULL):** Identificador del método (`hibrido_tfidf_jaccard_atributos`).
* **`estado` (TEXT, NOT NULL):** Estado de validación del emparejamiento (`propuesta`, `validada`, `rechazada`).

### 2.5 `temas_anuncios`
Asignación temática no supervisada descubierta en la Fase 4 (`texto.R`) mediante Análisis Semántico Latente (LSA con SVD truncada sobre la matriz TF-IDF temática dispersa) seguido de K-means esférico (distancia coseno), sin utilizar subcategorías de los comercios ni `productos_homologados.categoria` como entrada.
* **`id_anuncio` (TEXT, PK):** Clave foránea hacia `anuncios(id_anuncio)` (2.342 anuncios válidos de la categoría Mascotas).
* **`id_tema` (INTEGER, NOT NULL):** Identificador entero del grupo/tema ordenado de mayor a menor tamaño (`1` a `k`).
* **`codigo_tema` (TEXT, NOT NULL):** Código corto estable del grupo (`T01` a `T10`).
* **`nombre_tema` (TEXT, NOT NULL):** Nombre interpretable asignado a partir de los términos específicos y anuncios prototipo del grupo.
* **`terminos_clave` (TEXT):** Los 8 términos más representativos del grupo según especificidad TF-IDF diferencial.
* **`similitud_centroide` (REAL):** Similitud coseno del anuncio respecto al centroide esférico de su grupo (`[0, 1]`).
* **`metodo` (TEXT, NOT NULL):** Identificador técnico del modelo aplicado (`lsa_svd18_kmeans_esferico_k10`).

---

## 3. Vistas SQL

* **`v_comparables` (Taller 2):** Retorna los 24 `id_homologado` presentes simultáneamente en los 3 comercios según la llave del Taller 2.
* **`v_ultimo_precio` (Taller 2):** Último precio observado de los 107 anuncios asociados a `v_comparables` (mantenida intacta para no regresión del dashboard original).
* **`v_cambios_precio` (Taller 2):** Variaciones porcentuales entre la penúltima y la última ejecución sobre `v_comparables`.
* **`v_ultimo_precio_todos` (Nueva - Taller 4):** Expone exactamente 1 fila por cada uno de los **2.370 anuncios** de la base con su último precio observado (`precio`), precio anterior inmediato (`precio_anterior`), indicador verificable de oferta/baja de precio (`en_promocion` = `0`/`1`), pertenencia a comparables (`es_comparable_t2`) y estado de disponibilidad (`Disponible`, `Agotado según sitio`, `No observado`).
