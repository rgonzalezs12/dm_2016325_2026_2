library(dplyr); library(stringr); library(readr)
d <- read_csv("resultados/precios_cervezas.csv",show_col_types=FALSE)
texto <- str_to_lower(d$presentacion)
vol <- str_match(texto,"([0-9]+(?:[.,][0-9]+)?)\\s*(ml|mililitros|litros|litro|lt|l)\\b")
numero <- vol[,2]
miles <- str_detect(numero,"^[0-9]{1,3}(\\.[0-9]{3})+$") & vol[,3]%in%c("ml","mililitros")
numero[miles & !is.na(miles)] <- str_remove_all(numero[miles & !is.na(miles)],"\\.")
volumen_declarado <- as.numeric(str_replace(numero,",","."))*ifelse(vol[,3]%in%c("ml","mililitros"),1,1000)
pack <- str_match(texto,"(?:pack|paquete|caja|x)\\s*(?:de\\s*)?(\\d{1,2})\\b")[,2]
pack2 <- str_match(texto,"(\\d{1,2})\\s*(?:unidades|unds|und|x)\\b")[,2]
cantidad <- coalesce(as.numeric(pack),as.numeric(pack2),ifelse(str_detect(texto,"six.?pack"),6,1))
# Éxito/Carulla presentan el contenido TOTAL entre paréntesis; Jumbo indica c-u.
# No multiplicar de nuevo los 1614 ml de un sixpack de 269 ml.
por_unidad <- str_detect(texto,"c-u|c/u|cada")
total <- ifelse(por_unidad,volumen_declarado*cantidad,volumen_declarado)
ambiguo <- cantidad==1 & volumen_declarado>1000 & !str_detect(texto,"litro|\\bl\\b")
cantidad[ambiguo] <- NA_real_
d <- d |> mutate(volumen_unidad_ml=total/cantidad,unidades=cantidad,volumen_total_ml=total,
                 precio_ml=precio/volumen_total_ml,
                 envase=case_when(str_detect(texto,"lata")~"lata",str_detect(texto,"botella|nrb")~"botella",TRUE~"sin especificar"),
                 variedad=case_when(str_detect(texto,"negra")~"negra",str_detect(texto,"roja")~"roja",TRUE~"estandar"))
write_csv(d,"resultados/precios_normalizados.csv")
write_csv(d |> group_by(busqueda) |> slice_min(precio,with_ties=TRUE),"resultados/minimos_precio_total.csv")
write_csv(d |> filter(is.finite(precio_ml),volumen_total_ml>0) |> group_by(supermercado,busqueda) |>
 summarise(n=n(),precio_medio_ml=mean(precio_ml),.groups="drop"),"resultados/promedios_por_ml.csv")
# Comparar envases equivalentes, sin asumir que un pack es una unidad.
write_csv(d |> filter(!is.na(volumen_unidad_ml)) |>
 filter(envase!="sin especificar") |>
 group_by(busqueda,variedad,envase,volumen_unidad_ml,unidades) |> filter(n_distinct(supermercado)>1) |>
 arrange(precio,.by_group=TRUE),"resultados/presentaciones_comparables.csv")
