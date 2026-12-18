# temas.R · Temas de la categoría: LSA (SVD truncada, irlba) + K-means sobre el texto (clases 21 y 23)
# Se quitan marcas y medidas para que los grupos describan el TIPO de producto. Lo llama construir_objetos.R
for (f in c("config.R", "scraper.R", "comparables.R", "texto.R")) source(f, encoding = "UTF-8")
suppressPackageStartupMessages({ library(irlba); library(cluster) })
# La silueta crece con K (0,21 en K=4; 0,41 en K=12) sin un máximo claro: se fija K = 7 por interpretabilidad (silueta 0,30)
K_TEMAS <- 7   # NULL: usa el K de mayor silueta entre 4 y 12
set.seed(2026)
con <- dbConnect(SQLite(), CFG$db_path)
co <- dbReadTable(con, "corpus_anuncios"); at <- dbReadTable(con, "atributos_texto")
at <- at[match(co$id_anuncio, at$id_anuncio), ]
txt <- normalizar_texto(co$producto_raw)   # solo el nombre: las descripciones largas de PriceSmart sesgarían los temas
raw <- tokenizar(txt, TRUE, FALSE); st <- tokenizar(txt)
# marcas, envases y palabras de relleno: los temas deben describir el TIPO de producto
ruido <- c("botella", "vidrio", "lata", "pet", "caja", "bolsa", "botellon", "personal", "paquete", "sabor",
           "disfruta", "fresh", "con", "para", "sin", "no", "bebida", "refresco")
marcas <- unique(unlist(tokenizar(paste(c(na.omit(at$marca), ruido), collapse = " "))))
# marcas como "jugo frescampo" o "agua zalva" no deben borrar las palabras que definen el tipo de producto
tipo <- unlist(tokenizar("agua jugo gaseosa soda te cafe nectar malta tonica energizante hidratante coco"))
marcas <- setdiff(marcas, tipo)
mask <- lapply(st, function(w) !grepl("\\d", w) & !w %in% marcas)
raw <- Map(`[`, raw, mask); st <- Map(`[`, st, mask)
dic <- tapply(unlist(raw), unlist(st), function(x) names(which.max(table(x))))   # raíz -> palabra frecuente
vocab <- names(which(table(unlist(lapply(st, unique))) >= 3))
M <- matriz_dt(st, vocab); N <- nrow(M); dfr <- Matrix::colSums(M > 0)
X <- M; X@x <- 1 + log(X@x); X <- X %*% Diagonal(x = log(N / dfr))
nr <- sqrt(Matrix::rowSums(X^2)); ok <- nr > 0
X <- Diagonal(x = 1 / pmax(nr, 1e-12)) %*% X
sv <- irlba(X[ok, ], nv = min(30, ncol(X) - 1))
Z <- sv$u %*% diag(sv$d); Z <- Z / sqrt(rowSums(Z^2))
cat("Documentos con texto útil:", sum(ok), "de", N, "| vocabulario:", length(vocab), "| dimensiones LSA:", ncol(Z), "\n")

ks <- 4:12; D <- dist(Z)
mods <- lapply(ks, function(k) kmeans(Z, k, nstart = 25, iter.max = 50))
sil <- vapply(mods, function(m) mean(silhouette(m$cluster, D)[, 3]), 0)
dir.create("objetos", showWarnings = FALSE)
write.csv(data.frame(K = ks, silueta = round(sil, 4)), "objetos/curva_temas.csv", row.names = FALSE)
print(data.frame(K = ks, silueta = round(sil, 3)))
Ksel <- if (is.null(K_TEMAS)) ks[which.max(sil)] else K_TEMAS
km <- mods[[match(Ksel, ks)]]; cat("K elegido:", Ksel, "\n")
tema <- rep(NA_integer_, N); tema[ok] <- km$cluster

desc <- do.call(rbind, lapply(seq_len(Ksel), function(t) {
  i <- which(tema == t); w <- Matrix::colMeans(X[i, , drop = FALSE])
  data.frame(tema = t, n = length(i), terminos = paste(unname(dic[vocab[order(-w)][1:8]]), collapse = ", "),
             ejemplos = paste(co$producto_raw[sample(i, min(3, length(i)))], collapse = " | "))
}))
if (!file.exists("temas_nombres.csv")) write.csv(data.frame(tema = desc$tema, nombre = paste("Tema", desc$tema)),
  "temas_nombres.csv", row.names = FALSE, fileEncoding = "UTF-8")   # póngale nombre a cada tema
nom <- read.csv("temas_nombres.csv", fileEncoding = "UTF-8")
desc$nombre <- nom$nombre[match(desc$tema, nom$tema)]
print(desc[, c("tema", "n", "nombre", "terminos")], right = FALSE)
write.csv(desc, "objetos/descripcion_temas.csv", row.names = FALSE, fileEncoding = "UTF-8")

dbWriteTable(con, "temas_anuncios", data.frame(id_anuncio = co$id_anuncio, tema = tema,
             nombre_tema = nom$nombre[match(tema, nom$tema)]), overwrite = TRUE)
cruce <- as.data.frame(table(comercio = co$comercio, categoria_sitio = co$categoria_sitio, tema = tema, useNA = "ifany"))
write.csv(cruce[cruce$Freq > 0, ], "objetos/tabla_cruzada_temas.csv", row.names = FALSE, fileEncoding = "UTF-8")
for (cm in unique(co$comercio)) {
  cat("\n==", cm, "(filas: categoría del sitio; columnas: tema)\n")
  print(table(co$categoria_sitio[co$comercio == cm], tema[co$comercio == cm], useNA = "ifany"))
}
dbDisconnect(con)
