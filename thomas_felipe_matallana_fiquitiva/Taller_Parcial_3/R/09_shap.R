source(file.path("R","00_utils.R")); need_packages(c("fastshap","ggplot2","dplyr","tidyr","viridis","tidymodels")); suppressPackageStartupMessages(library(tidymodels))
o<-readRDS(file.path(DIR_DATA,"modelo_final.rds")); m<-o$model; holdout<-o$test
set.seed(2026); idx<-sample(seq_len(nrow(holdout)),min(500L,nrow(holdout)))
features<-setdiff(o$predictors,"AIH_KEY")
X<-as.data.frame(holdout[idx,features,drop=FALSE]); y<-as.numeric(holdout[idx,"VAL_TOT"])
pred_fun<-function(object,newdata) {newdata$AIH_KEY<-"SHAP-sintetico"; predict(object,new_data=newdata)$.pred}
sh<-fastshap::explain(m,X=X,pred_wrapper=pred_fun,nsim=30,adjust=TRUE)
imp<-sort(colMeans(abs(sh),na.rm=TRUE),decreasing=TRUE)
write_csv_safe(data.frame(variable=names(imp),media_abs_SHAP=as.numeric(imp)),"shap_importancia.csv")
imp_df<-utils::head(data.frame(variable=names(imp),media_abs_SHAP=as.numeric(imp)),15)
ggplot2::ggsave(file.path(DIR_PLOTS,"shap_importancia_global.png"),ggplot2::ggplot(imp_df,ggplot2::aes(media_abs_SHAP,reorder(variable,media_abs_SHAP)))+ggplot2::geom_col(fill="#286c9e")+ggplot2::labs(x="Media de |SHAP| (R$)",y=NULL,title="Importancia global de variables")+ggplot2::theme_minimal(),width=8,height=6,dpi=160)
long<-as.data.frame(sh)|>dplyr::mutate(.row=dplyr::row_number())|>tidyr::pivot_longer(-.row,names_to="variable",values_to="shap")
long$value_rank<-NA_real_
for(v in colnames(sh)) {ii<-long$variable==v; z<-X[[v]][long$.row[ii]]; zz<-if(is.numeric(z))z else as.numeric(factor(z)); long$value_rank[ii]<-if(length(unique(zz))>1)rank(zz,ties.method="average")/length(zz) else .5}
top<-names(imp)[seq_len(min(2,length(imp)))]
ggplot2::ggsave(file.path(DIR_PLOTS,"shap_beeswarm.png"),ggplot2::ggplot(long[long$variable%in%names(imp)[seq_len(min(15,length(imp)))],],ggplot2::aes(shap,reorder(variable,shap,median),color=value_rank))+ggplot2::geom_point(alpha=.4,position=ggplot2::position_jitter(height=.15))+ggplot2::scale_color_viridis_c(name="Valor relativo")+ggplot2::labs(x="Contribución SHAP (R$)",y=NULL,title="SHAP beeswarm (muestra de prueba)")+ggplot2::theme_minimal(),width=10,height=7,dpi=160)
for(v in top) ggplot2::ggsave(file.path(DIR_PLOTS,paste0("shap_dependencia_",make.names(v),".png")),ggplot2::ggplot(data.frame(value=X[[v]],shap=sh[,v]),ggplot2::aes(value,shap))+ggplot2::geom_point(alpha=.4)+ggplot2::labs(x=v,y="SHAP (R$)",title=paste("Dependencia SHAP:",v))+ggplot2::theme_minimal(),width=8,height=5,dpi=160)
actual<-suppressWarnings(as.numeric(y)); cases<-c(bajo=which.min(actual),alto=which.max(actual))
local<-do.call(rbind,lapply(names(cases),function(label){r<-cases[[label]];data.frame(caso=label,fila_muestra=r,costo_observado=actual[r],prediccion=pred_fun(m,X[r,,drop=FALSE]),variable=colnames(sh),shap=as.numeric(sh[r,]))}))
readr::write_csv(local,file.path(DIR_TABLES,"shap_casos_extremos.csv"))
for(label in names(cases)) {d<-local[local$caso==label,]; d<-utils::head(d[order(abs(d$shap),decreasing=TRUE),],10); ggplot2::ggsave(file.path(DIR_PLOTS,paste0("shap_caso_",label,".png")),ggplot2::ggplot(d,ggplot2::aes(shap,reorder(variable,shap)))+ggplot2::geom_col(ggplot2::aes(fill=shap>0))+ggplot2::scale_fill_manual(values=c("#bd493d","#25865a"),guide="none")+ggplot2::labs(x="Contribución SHAP (R$)",y=NULL,title=paste("Contribuciones individuales - costo",label))+ggplot2::theme_minimal(),width=8,height=5,dpi=160)}
saveRDS(sh,file.path(DIR_DATA,"shap_valores.rds"))
