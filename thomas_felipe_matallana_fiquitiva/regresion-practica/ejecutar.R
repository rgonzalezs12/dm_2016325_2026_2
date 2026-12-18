# Terminal: Rscript ejecutar.R
# RStudio: abrir regresion-practica.Rproj y ejecutar source("ejecutar.R").
if (!file.exists("R/ejercicios.R")) stop("Ejecuta desde la carpeta raiz del proyecto.")
source("R/ejercicios.R", encoding = "UTF-8")
