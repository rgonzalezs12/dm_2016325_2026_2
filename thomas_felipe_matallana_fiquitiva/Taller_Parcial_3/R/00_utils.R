source(file.path("R", "00_config.R"))
need_packages <- function(pkgs) {
  missing <- pkgs[!vapply(pkgs, requireNamespace, logical(1), quietly=TRUE)]
  if (length(missing)) stop("Instale paquetes requeridos: ", paste(missing, collapse=", "))
}
read_parts <- function(path) {
  files <- list.files(path, pattern="\\.parquet$", full.names=TRUE, recursive=TRUE)
  if (!length(files)) stop("No hay archivos Parquet; ejecute R/01_descarga.R")
  data.table::rbindlist(lapply(files, arrow::read_parquet, as_data_frame=TRUE), fill=TRUE)
}
write_csv_safe <- function(x, name) readr::write_csv(x, file.path(DIR_TABLES,name), na="")
parse_sih_date <- function(x) {
  if (inherits(x,"Date")) return(x)
  z <- as.character(x)
  out <- suppressWarnings(as.Date(z,format="%Y%m%d"))
  miss <- is.na(out) & !is.na(z)
  out[miss] <- suppressWarnings(as.Date(z[miss],format="%Y-%m-%d"))
  out
}
age_years <- function(age, unit) {
  age <- suppressWarnings(as.numeric(as.character(age)))
  unit <- toupper(trimws(as.character(unit)))
  unit <- suppressWarnings(iconv(unit, from = "", to = "ASCII//TRANSLIT"))
  unit[is.na(unit)] <- ""
  dplyr::case_when(
    grepl("^2$|DIA", unit) ~ age / 365.25,
    grepl("^3$|MES", unit) ~ age / 12,
    grepl("^4$|ANO", unit) ~ age,
    grepl("^5$|100|SECULO", unit) ~ 100 + age,
    TRUE ~ NA_real_
  )
}
