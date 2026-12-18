# Ejecutar desde taller_3 después de analizar.R. Requiere Pandoc en PATH
# o la carpeta de Pandoc de RStudio en RSTUDIO_PANDOC.
pandoc <- Sys.which("pandoc")
if (!nzchar(pandoc)) {
  ruta <- Sys.getenv("RSTUDIO_PANDOC")
  ejecutable <- if (.Platform$OS.type == "windows") "pandoc.exe" else "pandoc"
  if (nzchar(ruta) && file.exists(file.path(ruta, ejecutable))) {
    pandoc <- file.path(ruta, ejecutable)
  }
}
if (!nzchar(pandoc)) stop("Instale Pandoc o use quarto render taller_3.qmd.")
lineas <- readLines("taller_3.qmd", encoding = "UTF-8", warn = FALSE)
inicio <- which(lineas == "```{r}")
final <- which(lineas == "```")
entorno <- new.env()
salidas <- vector("list", length(inicio))
fines <- integer(length(inicio))
for (i in seq_along(inicio)) {
  fines[i] <- final[final > inicio[i]][1]
  codigo <- lineas[seq.int(inicio[i] + 1L, fines[i] - 1L)]
  salidas[[i]] <- capture.output(eval(parse(text = codigo), entorno))
}
for (i in rev(seq_along(inicio))) {
  lineas <- append(lineas[-seq.int(inicio[i], fines[i])], salidas[[i]], after = inicio[i]-1L)
}
temporal <- tempfile(fileext = ".md")
writeLines(enc2utf8(lineas), temporal, useBytes = TRUE)
estado <- system2(pandoc, c(shQuote(temporal), "--standalone", "--toc", "--embed-resources",
  "--resource-path=.", "-o", "taller_3.html"))
unlink(temporal)
stopifnot(estado == 0L)
