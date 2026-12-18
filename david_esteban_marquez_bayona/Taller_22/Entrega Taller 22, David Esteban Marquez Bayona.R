# Taller Clase 22 - Fundamentos de NLP
# David Márquez

library(tidyverse)
library(tidytext)
library(stopwords)
library(stringi)
library(udpipe)

# Datos simulados (código esqueleto) ----------------------------------------
set.seed(123)
plantillas <- c(
  "El acueducto de {municipio} no funciona desde hace tres dias",
  "La cobertura de agua en {municipio} ha mejorado mucho este año",
  "Seguimos esperando que arreglen el alcantarillado en {municipio}",
  "El servicio de agua en {municipio} llega sucio y con poca presion"
)
municipios_sim <- c("Quibdo", "Riohacha", "Monteria", "Yopal", "Florencia")

comentarios <- tibble(
  id = 1:200,
  texto = map_chr(1:200, ~ str_replace(sample(plantillas, 1), "\\{municipio\\}", sample(municipios_sim, 1)))
)

# 1. Normalización, tokenización y stopwords ---------------------------------
limpiar <- function(x) {
  x |>
    str_to_lower() |>
    stri_trans_general("Latin-ASCII") |>
    str_replace_all("[^a-z\\s]", " ") |>
    str_squish()
}

comentarios <- comentarios |> mutate(texto_limpio = limpiar(texto))
stop_es <- limpiar(stopwords("es"))

tokens <- comentarios |>
  unnest_tokens(palabra, texto_limpio) |>
  filter(!palabra %in% stop_es)

tokens |> count(palabra, sort = TRUE)

# 2. POS tagging: 10 sustantivos más frecuentes ------------------------------
modelo <- udpipe_download_model(language = "spanish")
ud <- udpipe_load_model(modelo$file_model)

pos <- udpipe_annotate(ud, x = comentarios$texto_limpio, doc_id = comentarios$id) |>
  as.data.frame()

top_sustantivos <- pos |>
  filter(upos == "NOUN", !token %in% stop_es) |>
  count(token, sort = TRUE) |>
  slice_head(n = 10)

top_sustantivos

# 3. Gazetteer de municipios -------------------------------------------------
gazetteer <- c("Quibdo", "Riohacha", "Monteria", "Yopal", "Florencia",
               "Bogota", "Medellin", "Cali")

detectar_municipio <- function(texto) {
  m <- gazetteer[str_detect(texto, paste0("\\b", limpiar(gazetteer), "\\b"))]
  if (length(m) == 0) NA_character_ else paste(m, collapse = ", ")
}

comentarios <- comentarios |>
  mutate(municipio = map_chr(texto_limpio, detectar_municipio))

comentarios |> select(id, texto, municipio) |> head(10)
comentarios |> count(municipio, sort = TRUE)

# 4. Modelo de bigramas (Laplace) y perplexity -------------------------------
secuencia <- function(x) c("<s>", str_split(x, " ")[[1]], "</s>")

secuencias <- map(comentarios$texto_limpio, secuencia)

bigramas <- map_dfr(secuencias, ~ tibble(w1 = head(.x, -1), w2 = tail(.x, -1))) |>
  count(w1, w2, name = "n_w1w2")

unigramas <- bigramas |> count(w1, wt = n_w1w2, name = "n_w1")

V <- n_distinct(unlist(secuencias))

perplexity <- function(texto) {
  s <- secuencia(limpiar(texto))
  tibble(w1 = head(s, -1), w2 = tail(s, -1)) |>
    left_join(bigramas, by = c("w1", "w2")) |>
    left_join(unigramas, by = "w1") |>
    mutate(across(c(n_w1w2, n_w1), ~ replace_na(.x, 0)),
           p = (n_w1w2 + 1) / (n_w1 + V)) |>
    summarise(pp = exp(-mean(log(p)))) |>
    pull(pp)
}

nuevo <- "El agua en Yopal llega sucia desde hace tres dias"
perplexity(nuevo)