ruta <- 'datos_procesados/evaluacion_atributos_t4.csv'
if (!file.exists(ruta)) stop('No se encontró la muestra revisada de atributos')
muestra <- read.csv(ruta,stringsAsFactors=FALSE,na.strings=c('','NA'),check.names=FALSE)
stopifnot(sum(muestra$tipo_muestra=='comparables_referencia')>=24L,
          sum(muestra$tipo_muestra=='aleatoria_no_comparable')>=30L)
campos <- list(
  Marca=c('marca_extraida','marca_referencia'),
  Variante=c('variante_extraida','variante_referencia'),
  Paquete=c('unidades_paquete','unidades_referencia'),
  Contenido=c('contenido_total_extraido','contenido_referencia'),
  Unidad=c('unidad_extraida','unidad_referencia')
)
comparar <- function(a,b) {
  ambos_na <- is.na(a) & is.na(b)
  comparables <- !is.na(a) & !is.na(b)
  iguales <- rep(FALSE,length(a))
  iguales[ambos_na] <- TRUE
  if (is.numeric(a) && is.numeric(b)) {
    iguales[comparables] <- abs(a[comparables]-b[comparables]) < 1e-8
  } else {
    iguales[comparables] <- tolower(trimws(as.character(a[comparables]))) ==
                            tolower(trimws(as.character(b[comparables])))
  }
  iguales
}
resultados <- do.call(rbind,lapply(names(campos),function(campo) {
  nombres <- campos[[campo]]
  iguales <- comparar(muestra[[nombres[1]]],muestra[[nombres[2]]])
  data.frame(atributo=campo,evaluados=length(iguales),aciertos=sum(iguales),
             exactitud=round(mean(iguales),4),errores=sum(!iguales))
}))
write.csv(resultados,'datos_procesados/metricas_atributos_t4.csv',row.names=FALSE)
print(resultados,row.names=FALSE)
cat('Referencia asistida:',nrow(muestra),'anuncios; no es revisión manual independiente.\n')
