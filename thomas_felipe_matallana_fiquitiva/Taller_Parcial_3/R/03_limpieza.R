source(file.path("R","00_utils.R")); need_packages(c("arrow","data.table","readr"))
x <- data.table::as.data.table(arrow::read_parquet(file.path(DIR_DATA,"sepsis_filtrada.parquet")))
for(v in names(x)) if(is.character(x[[v]])) {
 z<-as.character(x[[v]]); z[!is.na(z)&trimws(z)==""]<-NA_character_; data.table::set(x,j=v,value=z)
}
prof <- data.frame(variable=names(x),faltantes=vapply(x,function(z)sum(is.na(z)),numeric(1)),
 porcentaje_faltantes=100*vapply(x,function(z)mean(is.na(z)),numeric(1)),
 distintos=vapply(x,function(z)data.table::uniqueN(z,na.rm=TRUE),numeric(1)))
prof$columna_vacia<-prof$faltantes==nrow(x); prof$constante<-prof$distintos<=1
write_csv_safe(prof,"perfil_calidad.csv")
x[,fecha_ingreso:=parse_sih_date(DT_INTER)]; x[,fecha_salida:=parse_sih_date(DT_SAIDA)]
x[,edad_anos:=age_years(IDADE,COD_IDADE)]
x[,estancia_calculada:=as.numeric(fecha_salida-fecha_ingreso)]
x[,discrepancia_estancia:=!is.na(DIAS_PERM)&!is.na(estancia_calculada)&abs(as.numeric(DIAS_PERM)-estancia_calculada)>1]
x[,costo_valido:=!is.na(VAL_TOT)&as.numeric(VAL_TOT)>0]
if("N_AIH"%in%names(x)) {
 id <- trimws(as.character(x$N_AIH)); id_ok <- !is.na(id)&nzchar(id)
 x[,duplicado_N_AIH:=FALSE]
 dup_id <- duplicated(id[id_ok])|duplicated(id[id_ok],fromLast=TRUE)
 x[id_ok,duplicado_N_AIH:=dup_id]
 x[,AIH_KEY:=paste(UF_ORIG,ifelse(id_ok,id,paste0("fila-",.I)),sep="-")]
 x[,duplicado_chave_AIH:=duplicated(AIH_KEY)|duplicated(AIH_KEY,fromLast=TRUE)]
} else x[,AIH_KEY:=paste0("fila-",.I)]
cost_num <- suppressWarnings(as.numeric(as.character(x$VAL_TOT)))
cost_ok <- cost_num[is.finite(cost_num)]
q_cost <- if(length(cost_ok)) stats::quantile(cost_ok,c(.25,.75),na.rm=TRUE,names=FALSE) else c(NA_real_,NA_real_)
iqr_cost <- q_cost[2]-q_cost[1]
limite_iqr <- q_cost[2]+1.5*iqr_cost
audit <- data.frame(n=nrow(x),fechas_invertidas=sum(x$estancia_calculada<0,na.rm=TRUE),
 discrepancia_estancia=sum(x$discrepancia_estancia,na.rm=TRUE),costo_nulo_cero=sum(!x$costo_valido,na.rm=TRUE),
 costos_negativos=sum(is.finite(cost_num)&cost_num<0,na.rm=TRUE),
 q1_VAL_TOT=q_cost[1],q3_VAL_TOT=q_cost[2],limite_superior_1_5IQR=limite_iqr,
 costos_altos_sobre_1_5IQR=sum(is.finite(cost_num)&cost_num>limite_iqr,na.rm=TRUE),
 repetidos_N_AIH=if("duplicado_N_AIH"%in%names(x))sum(x$duplicado_N_AIH,na.rm=TRUE) else NA_integer_,
 repetidos_chave_UF_N_AIH=if("duplicado_chave_AIH"%in%names(x))sum(x$duplicado_chave_AIH,na.rm=TRUE) else NA_integer_)
write_csv_safe(audit,"controles_limpieza.csv")
# No elimina observaciones: las exclusiones se hacen de forma explícita en evaluación/modelado.
arrow::write_parquet(x,file.path(DIR_DATA,"sepsis_auditada.parquet"),compression="zstd")
