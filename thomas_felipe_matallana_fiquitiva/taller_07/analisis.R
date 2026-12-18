library(tidyverse)
dir.create("resultados",showWarnings=FALSE)
set.seed(2024)
precios <- read_csv("datos/house_prices.csv",show_col_types=FALSE)
titanic <- read_csv("datos/titanic.csv",show_col_types=FALSE)
moviles <- read_csv("datos/mobile_data.csv",show_col_types=FALSE)
adult <- read_csv("datos/adult.csv",show_col_types=FALSE)

# 1. Faltantes estructurales frente a desconocidos.
na_columnas <- tibble(columna=names(precios),porcentaje=100*colMeans(is.na(precios)))
eliminables <- filter(na_columnas,porcentaje>50)
especificaciones <- list(list(cols=grep("^Garage",names(precios),value=TRUE),area="GarageArea"),
 list(cols=grep("^Bsmt",names(precios),value=TRUE),area="TotalBsmtSF"),
 list(cols="PoolQC",area="PoolArea"))
diagnostico_ausencia <- map_dfr(especificaciones,function(e) {
 cols <- e$cols[vapply(precios[e$cols],is.character,logical(1))]
 map_dfr(cols,function(col) tibble(columna=col,fila=seq_len(nrow(precios)),
    falta=is.na(precios[[col]]),area=precios[[e$area]],
    inconsistencia=ifelse(is.na(precios[[e$area]]),TRUE,is.na(precios[[col]])!=(precios[[e$area]]==0))))
})
recodificar_ausencia <- function(df,cols,area) {
 for (col in cols[vapply(df[cols],is.character,logical(1))]) {
   idx <- is.na(df[[col]]) & !is.na(df[[area]]) & df[[area]]==0
   df[[col]][idx] <- "Ninguno"
 }
 df
}
limpias <- reduce(especificaciones,function(d,e)recodificar_ausencia(d,e$cols,e$area),.init=precios)
global_frente <- median(precios$LotFrontage,na.rm=TRUE)
frentes <- precios |> group_by(Neighborhood) |> summarise(mediana=median(LotFrontage,na.rm=TRUE),
 faltantes=sum(is.na(LotFrontage)),.groups="drop") |> mutate(diferencia=mediana-global_frente)
limpias <- limpias |> left_join(select(frentes,Neighborhood,mediana),by="Neighborhood") |>
 mutate(LotFrontage=coalesce(LotFrontage,mediana,global_frente),
   dato_corregido=(!is.na(YearBuilt)&(YearBuilt>YrSold|YearBuilt>2010)) |
     (!is.na(GarageYrBlt)&(GarageYrBlt>YrSold|GarageYrBlt>2010)) |
     (!is.na(YrSold)&YrSold>2010),
   YearBuilt=case_when(YearBuilt>YrSold|YearBuilt>2010 ~ NA_real_,TRUE~YearBuilt),
   GarageYrBlt=case_when(GarageYrBlt>YrSold|GarageYrBlt>2010 ~ NA_real_,TRUE~GarageYrBlt),
   YrSold=case_when(YrSold>2010 ~ NA_real_,TRUE~YrSold),edad_vivienda=YrSold-YearBuilt,
   grupo_cut=cut(edad_vivienda,unique(quantile(edad_vivienda,seq(0,1,.25),na.rm=TRUE)),include.lowest=TRUE),
   grupo_ntile=ntile(edad_vivienda,4))
stopifnot(nrow(limpias)==nrow(precios),all(limpias$edad_vivienda>=0,na.rm=TRUE))

# 2. Atípicos sin borrado automático.
iqr_flag <- function(x) {q <- quantile(x,c(.25,.75),na.rm=TRUE); x<q[1]-1.5*diff(q)|x>q[2]+1.5*diff(q)}
tarifas <- titanic |> mutate(fila=row_number(),global=iqr_flag(fare),
 robusto=abs((fare-median(fare,na.rm=TRUE))/mad(fare,na.rm=TRUE))>3.5,
 log_iqr=iqr_flag(log1p(fare))) |> group_by(pclass) |> mutate(por_clase=iqr_flag(fare)) |> ungroup()
cruce_atipicos <- tarifas |> count(global,por_clase,robusto)
write_csv(filter(tarifas,global!=por_clase|global!=robusto),"resultados/discrepancias_tarifas.csv")

# 3. Evaluación repetida: cada mediana aprende exclusivamente de edades visibles.
conocidas <- titanic |> filter(!is.na(age)) |> mutate(titulo=str_match(name,",\\s*([^.]*)\\.")[,2],
 titulo=if_else(titulo %in% c("Mr","Mrs","Miss","Master"),titulo,"Otro"))
simular_imputacion <- function(semilla,guardar=FALSE) {
 set.seed(semilla); d <- conocidas; real <- d$age
 ocultas <- sample(seq_len(nrow(d)),floor(.2*nrow(d))); d$age[ocultas] <- NA
 med <- median(d$age,na.rm=TRUE)
 grupo <- d |> group_by(pclass,sex) |> mutate(pred=median(age,na.rm=TRUE)) |> ungroup()
 titulo <- d |> group_by(titulo) |> mutate(pred=median(age,na.rm=TRUE)) |> ungroup()
 pred <- list(global=rep(med,nrow(d)),clase_sexo=coalesce(grupo$pred,med),titulo=coalesce(titulo$pred,med))
 if(guardar) write_csv(d |> mutate(fila=row_number(),age_real=real,oculta=row_number()%in%ocultas,
   pred_clase_sexo=pred$clase_sexo),"resultados/imputacion_comparacion.csv")
 imap_dfr(pred,function(p,nombre) {
   completada <- d$age; completada[ocultas] <- p[ocultas]
   tibble(semilla=semilla,estrategia=nombre,MAE=mean(abs(p[ocultas]-real[ocultas])),
    RMSE=sqrt(mean((p[ocultas]-real[ocultas])^2)),DE_imputada=sd(completada),DE_real=sd(real))
 })
}
primera <- simular_imputacion(2024,TRUE)
repetidas <- map_dfr(2024:2223,simular_imputacion)
ganadoras <- repetidas |> group_by(semilla) |> slice_min(MAE,n=1,with_ties=FALSE) |> ungroup() |> count(estrategia) |> mutate(pct=100*n/200)

# 4. Escalado y parámetros fuera de muestra.
cols <- c("ram","battery_power","int_memory","px_height","px_width")
escalar <- function(df,cols,metodo=c("minmax","zscore","robusto")) {
 metodo <- match.arg(metodo)
 as.data.frame(lapply(df[cols],function(x) {
   centro <- switch(metodo,minmax=min(x),zscore=mean(x),robusto=median(x))
   divisor <- switch(metodo,minmax=diff(range(x)),zscore=sd(x),robusto=IQR(x))
   if(divisor==0) rep(0,length(x)) else (x-centro)/divisor
 }))
}
aporte <- function(df) {z <- as.numeric(df[1,cols]-df[2,cols])^2; tibble(variable=cols,porcentaje=100*z/sum(z))}
aportes <- bind_rows(original=aporte(moviles),minmax=aporte(escalar(moviles,cols,"minmax")),
 zscore=aporte(escalar(moviles,cols,"zscore")),robusto=aporte(escalar(moviles,cols,"robusto")),.id="metodo")
contaminados <- moviles; contaminados$ram[1] <- 100000
colapso <- map_dfr(c("minmax","zscore","robusto"),function(m)tibble(metodo=m,
 DE_restantes=sd(escalar(contaminados,cols,m)$ram[-1])))
set.seed(2024); id_train <- sample(seq_len(nrow(moviles)),floor(.7*nrow(moviles)))
write_csv(tibble(fila=id_train),"resultados/train_moviles.csv")
mins <- vapply(moviles[id_train,cols],min,numeric(1)); maxs <- vapply(moviles[id_train,cols],max,numeric(1))
prueba_escalada <- sweep(sweep(as.matrix(moviles[-id_train,cols]),2,mins,"-"),2,maxs-mins,"/")
fuera <- tibble(variable=cols,n_fuera=colSums(prueba_escalada<0|prueba_escalada>1),
 porcentaje=100*colMeans(prueba_escalada<0|prueba_escalada>1))
write_csv(fuera,"resultados/fuera_r.csv")

# 5. Adult: funciones separadas y estado aprendido solo del entrenamiento.
limpiar_signos <- function(df) df |> mutate(across(where(is.character),~na_if(str_trim(.x),"?")))
tratar_centinela <- function(df) df |> mutate(capital_centinela=as.integer(capital.gain==99999),
 capital.gain=if_else(capital.gain==99999,NA_real_,capital.gain))
agrupar_paises <- function(df) df |> mutate(native.country=case_when(is.na(native.country)~"Desconocido",
 native.country=="United-States"~"Estados Unidos",TRUE~"Otro"))
base_adult <- limpiar_signos(adult)
ausencia_adult <- base_adult |> mutate(falta=is.na(occupation)) |> group_by(falta) |>
 summarise(n=n(),altos=sum(income==">50K"),proporcion=mean(income==">50K"),.groups="drop")
prueba_ausencia <- prop.test(ausencia_adult$altos,ausencia_adult$n)
centinelas <- sum(adult$capital.gain==99999)
segundo_maximo <- max(adult$capital.gain[adult$capital.gain<99999])
pre_base <- function(df) reduce(list(limpiar_signos,tratar_centinela,agrupar_paises),function(d,f)f(d),.init=df)
imputar <- function(df,parametros) {
 for(n in names(df)) if(is.numeric(df[[n]])) df[[n]][is.na(df[[n]])] <- parametros$medianas[[n]] else df[[n]][is.na(df[[n]])] <- "Desconocido"
 df
}
transformar_log <- function(df) df |> mutate(across(c(capital.gain,capital.loss),log1p))
codificar <- function(df,parametros) {
 y <- as.integer(sub("\\.$","",df$income)==">50K"); df$income <- NULL
 salida <- df[vapply(df,is.numeric,logical(1))]
 for(n in names(parametros$niveles)) for(nivel in parametros$niveles[[n]])
   salida[[paste(n,nivel,sep="__")]] <- as.integer(df[[n]]==nivel)
 salida$income <- y
 as.data.frame(salida,check.names=FALSE)
}
estandarizar <- function(df,parametros) {
 for(n in names(parametros$medias)) df[[n]] <- (df[[n]]-parametros$medias[[n]])/parametros$desvios[[n]]
 df
}
aprender_adult <- function(df) {
 d <- pre_base(df)
 p <- list(medianas=vapply(d[vapply(d,is.numeric,logical(1))],median,numeric(1),na.rm=TRUE))
 d <- imputar(d,p)
 cats <- setdiff(names(d)[vapply(d,is.character,logical(1))],"income")
 p$niveles <- lapply(d[cats],function(x)sort(unique(c(x,"Desconocido"))))
 z <- codificar(transformar_log(d),p); x <- z[setdiff(names(z),"income")]
 p$medias <- vapply(x,mean,numeric(1)); p$desvios <- vapply(x,sd,numeric(1))
 p$desvios[is.na(p$desvios)|p$desvios==0] <- 1
 p
}
preprocesar_adult <- function(df,parametros) {
 pasos <- list(limpiar_signos,tratar_centinela,agrupar_paises,
   function(d)imputar(d,parametros),transformar_log,function(d)codificar(d,parametros),
   function(d)estandarizar(d,parametros))
 z <- reduce(pasos,function(d,f)f(d),.init=df)
 stopifnot(!anyNA(z),all(vapply(z,is.numeric,logical(1))),nrow(z)==nrow(df))
 z
}
set.seed(2024); ia <- sample(seq_len(nrow(adult)),floor(.7*nrow(adult)))
parametros <- aprender_adult(adult[ia,])
adult_train <- preprocesar_adult(adult[ia,],parametros)
adult_test <- preprocesar_adult(adult[-ia,],parametros)
stopifnot(identical(names(adult_train),names(adult_test)))
saveRDS(parametros,"resultados/parametros_adult.rds")

# 6. Reto opcional: texto, fechas y listas.
netflix <- read_csv("datos/netflix_titles.csv",show_col_types=FALSE)
reparadas <- which(is.na(netflix$duration)&str_detect(netflix$rating,"^\\d+ min$"))
netflix$duration[reparadas] <- netflix$rating[reparadas]; netflix$rating[reparadas] <- NA_character_
netflix <- netflix |> mutate(duracion_valor=parse_number(duration),
 duracion_unidad=if_else(str_detect(duration,"min"),"min","temporadas"),
 fecha=parse_date(str_trim(date_added),format="%B %d, %Y",locale=locale("en")),
 rezago=as.integer(format(fecha,"%Y"))-release_year,
 n_paises=if_else(is.na(country),NA_integer_,str_count(country,",")+1L),coproduccion=n_paises>1)
generos <- netflix |> separate_longer_delim(listed_in,delim=",") |> mutate(listed_in=str_trim(listed_in))
top_generos <- generos |> count(type,listed_in,sort=TRUE) |> group_by(type) |> slice_head(n=10) |> ungroup()
write_csv(repetidas,"resultados/imputacion_200.csv")
write_csv(diagnostico_ausencia,"resultados/diagnostico_ausencia.csv")
write_csv(aportes,"resultados/aportes_distancia.csv")
