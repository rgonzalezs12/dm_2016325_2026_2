set.seed(2026); n <- 1000
historial <- sample(c("bueno","regular","malo"),n,TRUE,prob=c(.55,.30,.15))
empleo <- sample(c("formal","informal"),n,TRUE,prob=c(.60,.40))
estrato <- sample(1:6,n,TRUE,prob=c(.18,.32,.28,.13,.06,.03))
ingreso <- round(exp(rnorm(n,log(1.2+.5*estrato),.35)),2)
monto <- round(runif(n,1,25),1)
edad <- sample(20:70,n,TRUE)
antiguedad <- pmin(edad-18,rpois(n,6))
cod_asesor <- sample(1:60,n,TRUE)
carga <- monto/(12*ingreso)
z <- -3+2.2*(historial=="malo")+1*(historial=="regular")+1*(empleo=="informal")+3*(carga>.5)+.8*(edad<26)-.10*antiguedad
mora <- ifelse(runif(n)<plogis(z),"Si","No")
cooperativa <- data.frame(ingreso,monto,edad,antiguedad,estrato,empleo,historial,cod_asesor,mora)
dir.create("data",showWarnings=FALSE);write.csv(cooperativa,"data/cooperativa.csv",row.names=FALSE)
