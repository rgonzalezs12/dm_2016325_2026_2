# Clase 3: recuperación del intento de .Rhistory y corrección de emparejamiento.
# Ejecutar desde esta carpeta: Rscript scraping.R
library(rvest); library(dplyr); library(stringr); library(purrr); library(readr)
dir.create("resultados",showWarnings=FALSE)
supermercados <- c(Exito="https://www.exito.com/s?q=",Carulla="https://www.carulla.com/s?q=",
                  Jumbo="https://www.jumbocolombia.com/search?query=")
cervezas <- c("michelob","stella artois","club colombia")
vacia <- tibble(supermercado=character(),busqueda=character(),presentacion=character(),
 precio=double(),url_origen=character(),consultado=character())
extraer <- function(supermercado,cerveza) {
 url <- paste0(supermercados[[supermercado]],URLencode(cerveza,reserved=TRUE),if(supermercado=="Jumbo") "&type=term" else "")
 pagina <- read_html_live(url)
 on.exit(try(pagina$session$close(),silent=TRUE),add=TRUE)
 Sys.sleep(8)
 # Seleccionar tarjetas completas evita asociar el precio de un producto a otro.
 tarjetas <- html_elements(pagina,paste(c(".vtex-product-summary-2-x-container",
   ".productCard_productCard__M0677","[data-testid='product-card']","article.product"),collapse=","))
 if(!length(tarjetas)) stop("Sin tarjetas reconocibles en el HTML dinámico; revisar selectores o acceso al sitio.")
 dir.create("resultados/evidencia",showWarnings=FALSE)
 writeLines(as.character(tarjetas),file.path("resultados/evidencia",paste0(supermercado,"_",gsub(" ","_",cerveza),".html")),useBytes=TRUE)
 filas <- map_dfr(tarjetas,function(t) {
   nombre <- html_element(t,".vtex-product-summary-2-x-productBrand, .styles_name__qQJiK, .product-title, [itemprop='name']") |> html_text2()
   precio_txt <- html_element(t,".vtex-product-price-1-x-sellingPrice, .ProductPrice_container__price__XmMWA, .product-price, [itemprop='price'], .tiendasjumboqaio-jumbo-minicart-2-x-cencoPrice .tiendasjumboqaio-jumbo-minicart-2-x-price") |> html_text2()
   # COP: un precio visible con miles separados por punto o coma y sin centavos.
   precio_txt <- str_extract(precio_txt,"[0-9][0-9.,]*")
   precio <- parse_number(precio_txt,locale=locale(decimal_mark=",",grouping_mark="."))
   tibble(supermercado,busqueda=cerveza,presentacion=nombre,precio,url_origen=url,
          consultado=format(Sys.time(),"%Y-%m-%dT%H:%M:%S%z"))
 })
 filas <- filas |> filter(!is.na(presentacion),!is.na(precio),precio>0,
   str_detect(str_to_lower(presentacion),cerveza),
   str_detect(str_to_lower(presentacion),"cerveza|lata|botella|six.?pack"),
   !str_detect(str_to_lower(presentacion),"llanta|neum[aá]tico")) |> distinct()
 if(!nrow(filas)) stop("No se encontraron cervezas válidas con precio verificable.")
 filas
}
seleccion <- commandArgs(trailingOnly=TRUE)
if(!length(seleccion)) seleccion <- names(supermercados)
stopifnot(all(seleccion %in% names(supermercados)))
resultados <- list(); registros <- list()
if(file.exists("resultados/precios_cervezas.csv")) resultados$previo <- read_csv("resultados/precios_cervezas.csv",col_types=cols(consultado=col_character()),show_col_types=FALSE) |> filter(!supermercado %in% seleccion)
if(file.exists("resultados/registro_consultas.csv")) registros$previo <- read_csv("resultados/registro_consultas.csv",show_col_types=FALSE) |> filter(!supermercado %in% seleccion)
for(s in seleccion) for(cerveza in cervezas) {
 clave <- paste(s,cerveza)
 intento <- tryCatch(extraer(s,cerveza),error=function(e)e)
 if(inherits(intento,"error")) {
   registros[[clave]] <- tibble(supermercado=s,busqueda=cerveza,estado="pendiente",detalle=conditionMessage(intento),filas=0)
 } else {
   resultados[[clave]] <- intento
   registros[[clave]] <- tibble(supermercado=s,busqueda=cerveza,estado="extraido",detalle="",filas=nrow(intento))
 }
 write_csv(bind_rows(registros),"resultados/registro_consultas.csv")
 Sys.sleep(3)
}
precios <- bind_rows(c(list(vacia),resultados))
write_csv(precios,"resultados/precios_cervezas.csv")
if(!nrow(precios)) {
 writeLines("No se obtuvieron precios. No es posible responder qué supermercado es más barato con esta ejecución.","resultados/estado.txt")
} else source("analizar.R",encoding="UTF-8")
