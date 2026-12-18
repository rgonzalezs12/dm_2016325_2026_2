source(file.path("R","00_utils.R")); need_packages(c("arrow","data.table","readr"))
x <- read_parts(DIR_INTERMEDIATE)
if (!"DIAG_PRINC"%in%names(x)) stop("No se encontró DIAG_PRINC en el layout SIH-RD.")
x[,DIAG_PRINC:=toupper(trimws(as.character(DIAG_PRINC)))]
x <- x[grepl(SEPSIS_PATTERN,DIAG_PRINC)]
if (!nrow(x)) stop("El filtro A40-A41 produjo cero filas; revise la codificación antes de avanzar.")
if(!"DT_INTER"%in%names(x)) stop("No se encontró DT_INTER para definir el año de hospitalización.")
x[,fecha_ingreso:=parse_sih_date(DT_INTER)]
x[,ANO_INTER:=as.integer(format(fecha_ingreso,"%Y"))]
write_csv_safe(data.frame(
 registros_A40_A41_en_archivos=nrow(x),
 fecha_ingreso_faltante_o_ilegible=sum(is.na(x$fecha_ingreso)),
 fecha_ingreso_antes_del_periodo=sum(!is.na(x$ANO_INTER)&x$ANO_INTER<min(YEARS)),
 fecha_ingreso_despues_del_periodo=sum(!is.na(x$ANO_INTER)&x$ANO_INTER>max(YEARS)),
 fecha_ingreso_dentro_del_periodo=sum(x$ANO_INTER%in%YEARS,na.rm=TRUE)
),"exclusiones_fecha.csv")
x<-x[ANO_INTER%in%YEARS]
if(!nrow(x)) stop("No hay hospitalizaciones con DT_INTER entre 2024 y 2025 en los archivos descargados.")
if (nrow(x)<10000) warning("Menos de 10.000 hospitalizaciones: el criterio del curso aún no se cumple.")
x[,categoria_sepsis:=ifelse(grepl("^A40",DIAG_PRINC),"A40","A41")]
if ("N_AIH" %in% names(x)) {
 id <- trimws(as.character(x$N_AIH)); id_ok <- !is.na(id)&nzchar(id)
 aih_unicas <- data.table::uniqueN(paste(x$UF_ORIG[id_ok],id[id_ok],sep="-"))+sum(!id_ok)
} else aih_unicas <- nrow(x)
arrow::write_parquet(x,file.path(DIR_DATA,"sepsis_filtrada.parquet"),compression="zstd")
write_csv_safe(data.frame(
 registros=nrow(x),aih_unicas=aih_unicas,A40=sum(x$categoria_sepsis=="A40"),A41=sum(x$categoria_sepsis=="A41"),
 anio_min=min(x$ANO_INTER),anio_max=max(x$ANO_INTER),ufs_con_cohorte=data.table::uniqueN(x$UF_ORIG),
 meses_ingreso=data.table::uniqueN(paste(x$ANO_INTER,format(x$fecha_ingreso,"%m"))),
 cumple_minimo_10000=nrow(x)>=10000,cumple_10000_aih_unicas=aih_unicas>=10000
),"resumen_poblacion.csv")
write_csv_safe(as.data.frame(x[, .N, by=.(ANO_INTER, UF_ORIG)]),"conteo_anio_estado.csv")
write_csv_safe(as.data.frame(x[, .N, by=.(ANO_INTER, MES_INTER=as.integer(format(fecha_ingreso,"%m")))]),"conteo_anio_mes.csv")
write_csv_safe(as.data.frame(x[, .N, by=.(categoria_sepsis)]),"conteo_categoria_sepsis.csv")
message("Registros A40-A41 encontrados: ",format(nrow(x),big.mark="."))
