# fase1_corpus.R -- Taller 4, Fase 1. Ejecutar LÍNEA POR LÍNEA (o source()) desde la carpeta taller_4/.
# Qué hace: migra la base (tablas nuevas), diagnostica el corpus, construye el gazetteer de marcas,
# extrae atributos con reglas, los guarda en `atributos_texto` y exporta los CSV para tu revisión manual.
# No modifica ningún dato de los talleres anteriores. Salidas en fase1_salidas/.

source("db.R",              encoding = "UTF-8")   # con el parche db_taller4_parche.R pegado al final
source("texto.R",           encoding = "UTF-8")
source("esquema_taller4.R", encoding = "UTF-8")
dir.create("fase1_salidas", showWarnings = FALSE)

escribir_csv <- function(x, f) {                  # UTF-8 con BOM: Excel lee bien las tildes
  f <- file.path("fase1_salidas", f)
  con <- file(f, "wb"); writeBin(as.raw(c(0xEF, 0xBB, 0xBF)), con); close(con)
  suppressWarnings(write.table(x, f, sep = ",", row.names = FALSE, na = "", fileEncoding = "UTF-8",
                               append = TRUE, qmethod = "double"))
  invisible(f)
}

# 1) Tablas nuevas -------------------------------------------------------------------------------
migrar_esquema_t4(DB_RUTA)

# 2) Corpus a nivel de anuncio (sin duplicar por ejecución; solo incluido = 1) ---------------------
corpus <- db_corpus_anuncios()
excl   <- db_corpus_excluidos()
cat("Anuncios del corpus:", nrow(corpus), "| excluidos de la categoría:", sum(excl$anuncios), "\n")
print(table(corpus$comercio)); print(excl)
escribir_csv(excl, "corpus_excluidos.csv")

# 3) Diagnóstico por comercio ----------------------------------------------------------------------
corpus$des_txt   <- html_a_texto(corpus$des)
corpus$completo  <- paste(texto_nombre(corpus$nom, corpus$sku_nom), corpus$des_txt, ifelse(is.na(corpus$ficha), "", corpus$ficha))
corpus$norm_nom  <- normalizar_texto(texto_nombre(corpus$nom, corpus$sku_nom))
n_tok <- function(x) lengths(tokenizar(x))
PAT_INGLES <- "\\b(nail|polish|colou?r|coat|remover|shine|matte|effect|quick|dry|long|lasting|with|and|the|for|your)\\b"
diag <- do.call(rbind, lapply(split(corpus, corpus$comercio), function(g) {
  tiene_des <- !is.na(g$des) & nzchar(trimws(g$des_txt))
  data.frame(comercio = g$comercio[1], anuncios = nrow(g),
    pct_con_descripcion = round(100 * mean(tiene_des), 1),
    pct_con_ficha = round(100 * mean(!is.na(g$ficha) & nzchar(g$ficha)), 1),
    pct_descripcion_con_html = round(100 * mean(grepl("<[a-zA-Z/!][^>]*>|&[#a-zA-Z0-9]+;", g$des[tiene_des])), 1),
    descripcion_corta_o_vacia = sum(!tiene_des | n_tok(normalizar_texto(g$des_txt)) < 5),
    nombres_cortos_lt3_tokens = sum(n_tok(g$norm_nom) < 3),
    con_emojis_o_simbolos = sum(stri_detect_regex(paste(g$nom, g$des_txt), "[\\p{So}\\p{Sk}\\x{FE0F}]")),
    posible_ingles = sum(stri_detect_regex(tolower(paste(g$nom, g$des_txt)), PAT_INGLES)),
    nombre_repetido_en_comercio = sum(duplicated(g$nom)),
    texto_completo_repetido = sum(duplicated(g$completo)),
    mediana_tokens_nombre = median(n_tok(g$norm_nom)),
    mediana_tokens_descripcion = median(n_tok(normalizar_texto(g$des_txt))[tiene_des]),
    vocabulario_nombre = length(unique(unlist(tokenizar(g$norm_nom)))))
}))
print(diag); escribir_csv(diag, "diagnostico_corpus_comercio.csv")

# 4) Efecto de cada paso sobre el vocabulario --------------------------------------------------------
ev_nom <- efecto_vocabulario(texto_nombre(corpus$nom, corpus$sku_nom))
ev_all <- efecto_vocabulario(corpus$completo)
print(ev_nom); print(ev_all)
escribir_csv(ev_nom, "efecto_vocabulario_nombre.csv"); escribir_csv(ev_all, "efecto_vocabulario_texto_completo.csv")

# 5) Tokens más frecuentes (para decidir stopwords de dominio y revisar el vocabulario) --------------
df_tok <- sort(table(unlist(lapply(tokenizar(corpus$norm_nom), unique))), decreasing = TRUE)
frec <- data.frame(token = names(df_tok), docs = as.integer(df_tok), pct_docs = round(100 * as.integer(df_tok) / nrow(corpus), 1))
print(head(frec, 40)); escribir_csv(head(frec, 300), "tokens_frecuentes.csv")

# 6) Gazetteer de marcas ---------------------------------------------------------------------------
gaz <- construir_gazetteer(corpus$marca)          # umbral: 1 edición (2 si ambas >= 9 letras), ver texto.R
cat("Claves de marca:", nrow(gaz$tabla), "| unidas por similitud:", sum(gaz$tabla$unida), "\n")
print(gaz$tabla[gaz$tabla$unida, ]); print(head(gaz$revisar, 30))
escribir_csv(gaz$tabla, "gazetteer_marcas.csv"); escribir_csv(gaz$revisar, "gazetteer_pares_a_revisar.csv")

# 7) Atributos con reglas -> tabla atributos_texto --------------------------------------------------
atr <- atributos_anuncios(corpus, gaz)
guardar_atributos_texto(DB_RUTA, atr)
atr$comercio <- corpus$comercio[match(atr$anuncio_id, corpus$anuncio_id)]
cob <- do.call(rbind, lapply(split(atr, atr$comercio), function(g) data.frame(
  comercio = g$comercio[1], anuncios = nrow(g),
  pct_marca = round(100 * mean(!is.na(g$marca)), 1), pct_marca_hallada_en_texto = round(100 * mean(g$marca_fuente %in% "texto"), 1),
  pct_contenido = round(100 * mean(!is.na(g$contenido_total)), 1), pct_contenido_inferido = round(100 * mean(g$contenido_inferido), 1),
  pct_con_tono = round(100 * mean(!is.na(g$tono)), 1), pct_tipo_desconocido = round(100 * mean(is.na(g$tipo)), 1),
  kits = sum(g$es_kit), packs_n_gt1 = sum(g$n_unidades > 1, na.rm = TRUE), medidas_multiples = sum(g$medidas_multiples))))
print(cob); print(table(atr$tipo, useNA = "ifany")); print(table(atr$fuente_contenido, atr$comercio, useNA = "ifany"))
escribir_csv(cob, "cobertura_atributos.csv")

# 8) Muestra para tu revisión manual -----------------------------------------------------------------
# Comparables (producto_id) + muestra aleatoria (semilla fija) de >= 30 NO comparables, 12 por comercio.
# El producto_id y el EAN se usan SOLO para escoger la muestra, nunca como entrada de las reglas.
ref <- db_referencia_anuncios()
corpus$producto_id <- ref$producto_id[match(corpus$anuncio_id, ref$anuncio_id)]
set.seed(20261209)
no_comp <- corpus[is.na(corpus$producto_id), ]
muestra_nc <- do.call(rbind, lapply(split(no_comp, no_comp$comercio), function(g) g[sample(nrow(g), min(12, nrow(g))), ]))
m <- rbind(corpus[!is.na(corpus$producto_id), ], muestra_nc)
m$grupo <- ifelse(is.na(m$producto_id), "no_comparable", "comparable")
a <- atr[match(m$anuncio_id, atr$anuncio_id), ]
sal <- data.frame(anuncio_id = m$anuncio_id, grupo = m$grupo, producto_id = m$producto_id, comercio = m$comercio,
  nombre_original = m$nom, nombre_sku = m$sku_nom, marca_campo = m$marca,
  ficha_inicio = substr(m$ficha, 1, 200), descripcion_inicio = substr(m$des_txt, 1, 200), url = m$url,
  marca_extraida = a$marca, marca_fuente = a$marca_fuente, tipo_extraido = a$tipo,
  contenido_unitario_extraido = a$contenido_unitario, unidad_extraida = a$unidad, n_unidades_extraido = a$n_unidades,
  contenido_total_extraido = a$contenido_total, fuente_contenido = a$fuente_contenido,
  tono_extraido = a$tono, variante_extraida = a$variante,
  marca_real = "", contenido_unitario_real = "", unidad_real = "", n_unidades_real = "", variante_real = "",
  marca_ok = "", contenido_ok = "", unidades_ok = "", variante_ok = "", comentario = "", stringsAsFactors = FALSE)
sal <- sal[order(sal$grupo, sal$comercio, sal$producto_id), ]
escribir_csv(sal, "muestra_manual_atributos.csv")
cat("\nMuestra manual:", nrow(sal), "anuncios (", sum(sal$grupo == "comparable"), "comparables +",
    sum(sal$grupo == "no_comparable"), "no comparables) -> fase1_salidas/muestra_manual_atributos.csv\n")
