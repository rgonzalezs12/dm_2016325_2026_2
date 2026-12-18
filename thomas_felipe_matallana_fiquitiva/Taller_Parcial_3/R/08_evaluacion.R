source(file.path("R","00_utils.R")); need_packages(c("tidymodels")); suppressPackageStartupMessages(library(tidymodels))
o<-readRDS(file.path(DIR_DATA,"modelos_tuneados.rds")); chosen<-o$workflow[[o$winner]]
fit_final<-fit(chosen,data=o$trainval); pred<-predict(fit_final,o$test)$.pred; y<-as.numeric(o$test$VAL_TOT)
metrics<-data.frame(model=o$winner,n_test=length(y),WAPE=100*sum(abs(y-pred))/sum(y),MAE=mean(abs(y-pred)),RMSE=sqrt(mean((y-pred)^2)),R2=1-sum((y-pred)^2)/sum((y-mean(y))^2),meta_WAPE_menor_15=100*sum(abs(y-pred))/sum(y)<15)
write_csv_safe(metrics,"metricas_test.csv"); saveRDS(list(model=fit_final,winner=o$winner,metrics=metrics,test=o$test,pred=pred,predictors=o$predictors),file.path(DIR_DATA,"modelo_final.rds"))
message("WAPE test: ",round(metrics$WAPE,2),"%; meta <15%: ",metrics$WAPE<15)
