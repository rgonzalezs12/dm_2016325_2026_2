source(file.path("R","00_utils.R")); need_packages(c("arrow","data.table","dplyr","lubridate"))
x <- data.table::as.data.table(arrow::read_parquet(file.path(DIR_DATA,"sepsis_auditada.parquet")))
x[,DIAS_PERM:=suppressWarnings(as.numeric(as.character(DIAS_PERM)))]
x[,edad_grupo:=cut(ifelse(edad_anos>=0,edad_anos,NA_real_),breaks=c(-Inf,1,5,15,25,45,65,80,Inf),labels=c("<1","1-4","5-14","15-24","25-44","45-64","65-79","80+"),right=FALSE)]
x[,mes_ingreso:=lubridate::month(fecha_ingreso,label=TRUE,abbr=TRUE)]
x[,dia_semana:=lubridate::wday(fecha_ingreso,label=TRUE,week_start=1)]
x[,region:=dplyr::case_when(UF_ORIG%in%c("AC","AP","AM","PA","RO","RR","TO")~"Norte",UF_ORIG%in%c("AL","BA","CE","MA","PB","PE","PI","RN","SE")~"Nordeste",UF_ORIG%in%c("DF","GO","MT","MS")~"Centro-Oeste",UF_ORIG%in%c("ES","MG","RJ","SP")~"Sudeste",UF_ORIG%in%c("PR","RS","SC")~"Sul",TRUE~NA_character_)]
x[,internacion_fuera_municipio:=!is.na(MUNIC_RES)&!is.na(MUNIC_MOV)&as.character(MUNIC_RES)!=as.character(MUNIC_MOV)]
sx<-toupper(as.character(x$SEXO)); x[,sexo:=dplyr::case_when(sx%in%c("1","MASCULINO")~"Masculino",sx%in%c("2","3","FEMININO","FEMENINO")~"Femenino",TRUE~"Ignorado")]
safe_num<-function(nm) if(nm %in% names(x)) suppressWarnings(as.numeric(as.character(x[[nm]]))) else rep(NA_real_,nrow(x))
# Derive ICU use only from quantities/months; monetary components are potential
# proxies for VAL_TOT and must not leak into this predictor.
x[,uso_uci:=safe_num("UTI_MES_TO")>0|safe_num("UTI_INT_TO")>0]
x[is.na(uso_uci),uso_uci:=FALSE]
sec <- intersect(paste0("DIAGSEC",1:9),names(x))
x[, `:=`(n_diag_sec=0L, diag_sec_principal=NA_character_)]
if(length(sec)) {
  for(v in rev(sec)) {
    z <- trimws(as.character(x[[v]]))
    z[is.na(z) | z=="" | grepl("^0+$",z)] <- NA_character_
    present <- !is.na(z)
    x[present,diag_sec_principal:=z[present]]
    x[,n_diag_sec:=n_diag_sec+as.integer(!is.na(z))]
  }
}
x[,tiene_diag_sec:=n_diag_sec>0L]
icd_chapter <- function(code) {
  code <- toupper(gsub("\\.","",trimws(as.character(code))))
  code[!grepl("^[A-Z][0-9]{2}",code)] <- NA_character_
  letter <- substr(code,1,1)
  number <- suppressWarnings(as.integer(substr(code,2,3)))
  dplyr::case_when(
    letter %in% c("A","B") ~ "I Infecciosas y parasitarias",
    letter=="C" | (letter=="D" & number<=48) ~ "II Neoplasias",
    letter=="D" & number>=50 ~ "III Sangre e inmunidad",
    letter=="E" ~ "IV Endocrinas y metabólicas",
    letter=="F" ~ "V Mentales y del comportamiento",
    letter=="G" ~ "VI Sistema nervioso",
    letter=="H" & number<=59 ~ "VII Ojo y anexos",
    letter=="H" & number>=60 ~ "VIII Oído y apófisis mastoides",
    letter=="I" ~ "IX Sistema circulatorio",
    letter=="J" ~ "X Sistema respiratorio",
    letter=="K" ~ "XI Sistema digestivo",
    letter=="L" ~ "XII Piel y tejido subcutáneo",
    letter=="M" ~ "XIII Osteomuscular y tejido conjuntivo",
    letter=="N" ~ "XIV Sistema genitourinario",
    letter=="O" ~ "XV Embarazo, parto y puerperio",
    letter=="P" ~ "XVI Afecciones perinatales",
    letter=="Q" ~ "XVII Malformaciones congénitas",
    letter=="R" ~ "XVIII Síntomas y hallazgos anormales",
    letter %in% c("S","T") ~ "XIX Lesiones e intoxicaciones",
    letter %in% c("V","W","X","Y") ~ "XX Causas externas",
    letter=="Z" ~ "XXI Factores de contacto con servicios",
    letter=="U" ~ "XXII Códigos para propósitos especiales",
    TRUE ~ NA_character_
  )
}
x[,capitulo_diag_sec:=icd_chapter(diag_sec_principal)]
arrow::write_parquet(x,file.path(DIR_DATA,"sepsis_modelo_base.parquet"),compression="zstd")
