# ============================================================
# busqueda.R — Fase 3 (correccion de consultas) + Fase 4 (TF-IDF)
# ============================================================
suppressPackageStartupMessages({
  library(DBI); library(RSQLite); library(dplyr); library(stringr); library(stringi)
  library(Matrix); library(irlba); library(jsonlite)
})

source("texto.R")

# ---------- FASE 3: Correccion de consultas ----------

construir_vocabulario_corpus <- function(db_path = "comparador_precios.sqlite") {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  txt <- dbGetQuery(con, "SELECT texto_limpio FROM t4_corpus")$texto_limpio
  toks <- unlist(lapply(txt, tokenizar))
  toks <- toks[toks != ""]
  df <- as.data.frame(table(toks), stringsAsFactors = FALSE)
  names(df) <- c("palabra", "freq")
  df[order(-df$freq), ]
}

# Distancia de Levenshtein en R puro (sin depender de paquetes externos)
levenshtein <- function(a, b) {
  if (a == b) return(0L)
  m <- nchar(a); n <- nchar(b)
  if (m == 0) return(n); if (n == 0) return(m)
  d <- matrix(0L, nrow = m + 1, ncol = n + 1)
  d[, 1] <- 0:m; d[1, ] <- 0:n
  a_ch <- strsplit(a, "")[[1]]; b_ch <- strsplit(b, "")[[1]]
  for (i in 1:m) for (j in 1:n) {
    cost <- if (a_ch[i] == b_ch[j]) 0L else 1L
    d[i + 1, j + 1] <- min(d[i, j + 1] + 1L, d[i + 1, j] + 1L, d[i, j] + cost)
  }
  d[m + 1, n + 1]
}

umbral_levenshtein <- function(palabra) {
  n <- nchar(palabra)
  if (n <= 3) return(0L)
  if (n <= 6) return(1L)
  return(2L)
}

corregir_consulta <- function(consulta, vocab_df, marcas = NULL) {
  tokens <- tokenizar(normalizar_texto(consulta))
  if (length(tokens) == 0) {
    return(list(original = consulta, corregida = consulta, cambios = character(0)))
  }
  corregidos <- character(length(tokens))
  cambios <- character(0)
  for (i in seq_along(tokens)) {
    tok <- tokens[i]
    if (grepl("^[0-9.,]+$", tok)) { corregidos[i] <- tok; next }
    if (tok %in% c("ml","l","g","kg","oz","m","cm","mm","x","und","unds",
                   "unidades","rollos","hojas","servilletas","vasos","platos","tenedores")) {
      corregidos[i] <- tok; next
    }
    if (!is.null(marcas) && toupper(tok) %in% toupper(marcas)) { corregidos[i] <- tok; next }
    if (tok %in% vocab_df$palabra) { corregidos[i] <- tok; next }
    
    umbral <- umbral_levenshtein(tok)
    if (umbral == 0L) { corregidos[i] <- tok; next }
    
    cand <- vocab_df %>%
      filter(substr(palabra, 1, 1) == substr(tok, 1, 1),
             abs(nchar(palabra) - nchar(tok)) <= umbral)
    if (nrow(cand) == 0) { corregidos[i] <- tok; next }
    
    dist <- vapply(cand$palabra, function(p) levenshtein(tok, p), integer(1))
    mejor <- cand$palabra[which.min(dist)]
    if (min(dist) <= umbral) {
      corregidos[i] <- mejor
      cambios <- c(cambios, paste0(tok, " -> ", mejor))
    } else {
      corregidos[i] <- tok
    }
  }
  list(original = consulta,
       corregida = paste(corregidos, collapse = " "),
       cambios = cambios)
}

# ---------- FASE 4: Representacion TF-IDF ----------

# Estrategia 1: TF-IDF de palabras (1-2 gramas)
construir_tfidf_palabras <- function(textos, min_df = 2, max_df_prop = 0.9) {
  n_docs <- length(textos)
  lista_toks <- lapply(textos, function(t) {
    toks <- tokenizar(normalizar_texto(t))
    toks <- quitar_stopwords(toks)
    toks <- toks[toks != ""]
    # 1- y 2-gramas
    if (length(toks) >= 2) c(toks, construir_ngramas_palabras(toks, 2)) else toks
  })
  vocab <- sort(unique(unlist(lista_toks)))
  df <- vapply(vocab, function(w) sum(vapply(lista_toks, function(tk) w %in% tk, logical(1))), integer(1))
  keep <- df >= min_df & df <= max_df_prop * n_docs
  vocab <- vocab[keep]
  term_index <- setNames(seq_along(vocab), vocab)
  
  i_list <- vector("list", n_docs); j_list <- vector("list", n_docs); x_list <- vector("list", n_docs)
  for (d in seq_len(n_docs)) {
    tk <- lista_toks[[d]]; tk <- tk[tk %in% vocab]
    if (length(tk) == 0) next
    tab <- table(tk)
    i_list[[d]] <- rep(d, length(tab))
    j_list[[d]] <- unname(term_index[names(tab)])
    x_list[[d]] <- as.numeric(tab)
  }
  M <- sparseMatrix(i = unlist(i_list), j = unlist(j_list), x = unlist(x_list),
                    dims = c(n_docs, length(vocab)), dimnames = list(NULL, vocab))
  # TF normalizado por fila + IDF
  rs <- rowSums(M); rs[rs == 0] <- 1
  tf <- M / rs
  df_vec <- colSums(M > 0)
  idf <- log((n_docs + 1) / (df_vec + 1)) + 1
  tfidf <- tf %*% Diagonal(x = idf)
  list(matriz = tfidf, vocab = vocab, df = df_vec, idf = idf, doc_names = rownames(tfidf))
}

# Estrategia 2: TF-IDF de n-gramas de caracteres (3-gramas)
construir_tfidf_char <- function(textos, n = 3, min_df = 2, max_df_prop = 0.9) {
  n_docs <- length(textos)
  lista_toks <- lapply(textos, function(t) construir_ngramas_caracteres(normalizar_texto(t), n = n))
  vocab <- sort(unique(unlist(lista_toks)))
  df <- vapply(vocab, function(w) sum(vapply(lista_toks, function(tk) w %in% tk, logical(1))), integer(1))
  keep <- df >= min_df & df <= max_df_prop * n_docs
  vocab <- vocab[keep]
  term_index <- setNames(seq_along(vocab), vocab)
  i_list <- vector("list", n_docs); j_list <- vector("list", n_docs); x_list <- vector("list", n_docs)
  for (d in seq_len(n_docs)) {
    tk <- lista_toks[[d]]; tk <- tk[tk %in% vocab]
    if (length(tk) == 0) next
    tab <- table(tk)
    i_list[[d]] <- rep(d, length(tab))
    j_list[[d]] <- unname(term_index[names(tab)])
    x_list[[d]] <- as.numeric(tab)
  }
  M <- sparseMatrix(i = unlist(i_list), j = unlist(j_list), x = unlist(x_list),
                    dims = c(n_docs, length(vocab)), dimnames = list(NULL, vocab))
  rs <- rowSums(M); rs[rs == 0] <- 1
  tf <- M / rs
  df_vec <- colSums(M > 0)
  idf <- log((n_docs + 1) / (df_vec + 1)) + 1
  tfidf <- tf %*% Diagonal(x = idf)
  list(matriz = tfidf, vocab = vocab, df = df_vec, idf = idf)
}

# Buscar con similitud coseno sobre TF-IDF de palabras
buscar_coseno <- function(consulta, objeto_tfidf, top_n = 10, vocab_corpus = TRUE) {
  mat <- objeto_tfidf$matriz
  vocab <- objeto_tfidf$vocab
  toks <- tokenizar(normalizar_texto(consulta))
  toks <- quitar_stopwords(toks)
  # incluir 1- y 2-gramas igual que el corpus
  if (length(toks) >= 2) toks_q <- c(toks, construir_ngramas_palabras(toks, 2)) else toks_q <- toks
  toks_q <- toks_q[toks_q %in% vocab]
  if (length(toks_q) == 0) return(data.frame())
  q_vec <- numeric(length(vocab)); names(q_vec) <- vocab
  tab <- table(toks_q)
  q_vec[names(tab)] <- as.numeric(tab)
  q_norm <- sqrt(sum(q_vec^2)); if (q_norm == 0) return(data.frame())
  doc_norms <- sqrt(rowSums(mat^2))
  scores <- as.numeric(mat %*% q_vec) / (doc_norms * q_norm)
  ord <- order(scores, decreasing = TRUE)
  ord <- ord[1:min(top_n, length(ord))]
  data.frame(idx = ord, score = round(scores[ord], 4))
}

# Buscar con TF-IDF de n-gramas de caracteres
buscar_coseno_char <- function(consulta, objeto_tfidf, n = 3, top_n = 10) {
  mat <- objeto_tfidf$matriz
  vocab <- objeto_tfidf$vocab
  q_char <- construir_ngramas_caracteres(normalizar_texto(consulta), n = n)
  q_char <- q_char[q_char %in% vocab]
  if (length(q_char) == 0) return(data.frame())
  q_vec <- numeric(length(vocab)); names(q_vec) <- vocab
  tab <- table(q_char)
  q_vec[names(tab)] <- as.numeric(tab)
  q_norm <- sqrt(sum(q_vec^2)); if (q_norm == 0) return(data.frame())
  doc_norms <- sqrt(rowSums(mat^2))
  scores <- as.numeric(mat %*% q_vec) / (doc_norms * q_norm)
  ord <- order(scores, decreasing = TRUE)
  ord <- ord[1:min(top_n, length(ord))]
  data.frame(idx = ord, score = round(scores[ord], 4))
}

# ---------- Guardar objetos precalculados ----------
reconstruir_objetos_busqueda <- function(db_path = "comparador_precios.sqlite",
                                         out_dir = ".") {
  con <- dbConnect(SQLite(), db_path)
  on.exit(dbDisconnect(con), add = TRUE)
  corpus <- dbGetQuery(con, "SELECT comercio, sku, nombre_original, texto_limpio FROM t4_corpus")
  marcas <- unique(dbGetQuery(con, "SELECT DISTINCT marca_canonica FROM t4_atributos")$marca_canonica)
  
  cat("Construyendo vocabulario...\n")
  vocab_df <- construir_vocabulario_corpus(db_path)
  
  cat("Construyendo TF-IDF de palabras (1-2 gramas)...\n")
  tfidf_pal <- construir_tfidf_palabras(corpus$texto_limpio, min_df = 2, max_df_prop = 0.9)
  
  cat("Construyendo TF-IDF de n-gramas de caracteres (3)...\n")
  tfidf_chr <- construir_tfidf_char(corpus$texto_limpio, n = 3, min_df = 2, max_df_prop = 0.9)
  
  objetos <- list(
    corpus = corpus,
    marcas = marcas,
    vocab = vocab_df,
    tfidf_palabras = tfidf_pal,
    tfidf_char = tfidf_chr
  )
  saveRDS(objetos, file.path(out_dir, "objetos_busqueda.rds"))
  cat("Guardado objetos_busqueda.rds\n")
  invisible(objetos)
}

# Ejecutar si se hace source()  <-- COMENTADO: no reconstruir en cada source()
# reconstruir_objetos_busqueda()