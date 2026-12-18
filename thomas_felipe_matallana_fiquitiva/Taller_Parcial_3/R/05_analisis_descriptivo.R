source(file.path("R","00_utils.R")); need_packages(c("arrow","data.table","moments","ggplot2"))
x <- data.table::as.data.table(arrow::read_parquet(file.path(DIR_DATA,"sepsis_modelo_base.parquet")))
x <- x[is.finite(as.numeric(VAL_TOT)) & as.numeric(VAL_TOT)>0]; x[,VAL_TOT:=as.numeric(VAL_TOT)]
write_csv_safe(data.frame(n=nrow(x),media=mean(x$VAL_TOT),mediana=median(x$VAL_TOT),sd=sd(x$VAL_TOT),varianza=var(x$VAL_TOT),q01=quantile(x$VAL_TOT,.01),q25=quantile(x$VAL_TOT,.25),q75=quantile(x$VAL_TOT,.75),q95=quantile(x$VAL_TOT,.95),q99=quantile(x$VAL_TOT,.99),max=max(x$VAL_TOT),asimetria=moments::skewness(x$VAL_TOT),curtosis=moments::kurtosis(x$VAL_TOT)),"resumen_costos.csv")
write_csv_safe(as.data.frame(x[, .N, by=.(ANO_INTER,MES_INTER=as.integer(format(fecha_ingreso,"%m")))]),"conteo_mes.csv")
write_csv_safe(as.data.frame(x[, .N, by=.(region)]),"conteo_region.csv")
write_csv_safe(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(UF_ORIG)]),"costo_estado.csv")
write_csv_safe(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(uso_uci)]),"costo_uci.csv")
write_csv_safe(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(region)]),"costo_region.csv")
for(v in intersect(c("SEXO","RACA_COR","CAR_INT","ESPEC","COBRANCA","idade_grupo"),names(x))) {
 tab<-x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=c(v)]
 write_csv_safe(as.data.frame(tab),paste0("costo_",tolower(v),".csv"))
}
if("MORTE"%in%names(x)) {
 x[,desfecho:=data.table::fcase(as.character(MORTE)=="1","Óbito",as.character(MORTE)=="0","Sin óbito registrado",default="No informado")]
 write_csv_safe(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(desfecho)]),"costo_desfecho.csv")
}
for(v in intersect(c("SEXO","RACA_COR","CAR_INT","ESPEC","idade_grupo","MORTE"),names(x))) {
 tab<-x[,.(n=.N),by=c(v)]
 write_csv_safe(as.data.frame(tab),paste0("distribucion_",tolower(v),".csv"))
}
if("CNES"%in%names(x)) write_csv_safe(utils::head(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(CNES)][order(-n)]),30),"costo_hospital_top30.csv")
write_csv_safe(as.data.frame(x[,.(n=.N,media=mean(VAL_TOT),mediana=median(VAL_TOT)),by=.(DIAS_PERM)][order(DIAS_PERM)]),"costo_dias_permanencia.csv")
p <- ggplot2::ggplot(x,ggplot2::aes(VAL_TOT))+ggplot2::geom_histogram(bins=60,fill="#2463A6")+ggplot2::scale_x_continuous(trans="log1p",name="VAL_TOT (R$, escala log1p)")+ggplot2::labs(y="Hospitalizaciones",title="Distribución del costo de hospitalización")+ggplot2::theme_minimal(base_size=12)
ggplot2::ggsave(file.path(DIR_PLOTS,"distribucion_costos.png"),p,width=9,height=5,dpi=160)
pm<-ggplot2::ggplot(x,ggplot2::aes(factor(as.integer(format(fecha_ingreso,"%m"))),fill=factor(ANO_INTER)))+ggplot2::geom_bar(position="dodge")+ggplot2::labs(x="Mes de hospitalización",y="Hospitalizaciones",fill="Año",title="Volumen mensual de hospitalizaciones")+ggplot2::theme_minimal()
ggplot2::ggsave(file.path(DIR_PLOTS,"volumen_mensual.png"),pm,width=9,height=5,dpi=160)
