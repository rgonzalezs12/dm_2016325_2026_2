# =============================================================================
# 02_fuentes_externas.R
# Fuentes adicionales (opcionales: si alguna falla, el análisis sigue sin ella).
#   a) CNES-LT (camas por establecimiento), competencia 2025-06, 27 UF.
#   b) IBGE: población estimada por municipio (API de agregados del SIDRA).
#   c) SIGTAP: nombres de los procedimientos (solo para etiquetar gráficos).
#      Los VALORES de la tabla SIGTAP NO se usan como predictores: reconstruirían
#      la tarifa, es decir, el costo (ver 05_proxies.R).
# =============================================================================

source("R/00_configuracion.R")
library(microdatasus)

# ---- a) CNES-LT: camas por hospital -------------------------------------------
ANIO_CNES <- 2025
MES_CNES  <- 6
ruta_cnes <- file.path(DIR_EXTERNOS, "cnes_lt_hospital.parquet")

leer_cnes_lt <- function(uf) {
  args <- list(year_start = ANIO_CNES, month_start = MES_CNES,
               year_end = ANIO_CNES, month_end = MES_CNES,
               uf = uf, information_system = "CNES-LT",
               timeout = 600, stop_on_error = TRUE)
  args <- args[names(args) %in% names(formals(microdatasus::fetch_datasus))]
  d <- do.call(microdatasus::fetch_datasus, args)
  if (is.null(d)) return(NULL)
  d |> mutate(across(everything(), a_texto))
}

if (!file.exists(ruta_cnes)) {
  lista <- map(UFS, function(u) {
    message("CNES-LT ", u)
    tryCatch(leer_cnes_lt(u), error = function(e) {
      message("   falló: ", conditionMessage(e))
      NULL
    })
  })
  lt <- bind_rows(lista)
  if (nrow(lt) > 0) {
    for (v in setdiff(c("CNES", "TP_UNID", "TP_LEITO", "QT_EXIST", "QT_SUS"), names(lt))) {
      warning("CNES-LT sin la columna ", v)
      lt[[v]] <- NA_character_
    }
    # TP_LEITO = 3 corresponde a camas complementarias (UCI y cuidados intermedios).
    cnes_hosp <- lt |>
      transmute(CNES = norm_codigo(CNES, 7),
                TP_UNID = norm_codigo(TP_UNID, 2),
                TP_LEITO = como_entero(TP_LEITO),
                QT_EXIST = como_num(QT_EXIST),
                QT_SUS = como_num(QT_SUS)) |>
      group_by(CNES) |>
      summarise(tipo_unidad_cod = first(TP_UNID),
                camas_total = sum(QT_EXIST, na.rm = TRUE),
                camas_sus = sum(QT_SUS, na.rm = TRUE),
                camas_complementarias = sum(QT_EXIST[TP_LEITO %in% 3L], na.rm = TRUE),
                .groups = "drop")
    arrow::write_parquet(cnes_hosp, ruta_cnes)
    message("CNES-LT: ", nrow(cnes_hosp), " establecimientos con camas.")
  } else {
    message("No se pudo descargar CNES-LT; las variables de camas quedarán vacías.")
  }
}

# ---- b) IBGE: población por municipio -----------------------------------------
ruta_pop <- file.path(DIR_EXTERNOS, "ibge_poblacion_municipios.csv")

leer_pop_ibge <- function(tabla, periodo, variable) {
  url <- sprintf(paste0("https://servicodados.ibge.gov.br/api/v3/agregados/%s/",
                        "periodos/%s/variaveis/%s?localidades=N6%%5Ball%%5D"),
                 tabla, periodo, variable)
  js <- jsonlite::fromJSON(url, simplifyVector = FALSE)
  series <- js[[1]]$resultados[[1]]$series
  tibble(cod_mun7 = map_chr(series, function(s) as.character(s$localidade$id)),
         municipio = map_chr(series, function(s) s$localidade$nome),
         poblacion = map_dbl(series, function(s) suppressWarnings(as.numeric(s$serie[[1]]))),
         fuente = sprintf("IBGE tabla %s, %s", tabla, periodo))
}

if (!file.exists(ruta_pop)) {
  # Primero, estimación 2024 (tabla 6579); si falla, Censo 2022 (tabla 4709).
  pop <- tryCatch(leer_pop_ibge(6579, 2024, 9324), error = function(e) {
    message("Estimación 2024 no disponible: ", conditionMessage(e))
    tryCatch(leer_pop_ibge(4709, 2022, 93), error = function(e2) {
      message("Censo 2022 no disponible: ", conditionMessage(e2))
      NULL
    })
  })
  if (!is.null(pop)) {
    pop <- pop |>
      mutate(cod_mun6 = substr(cod_mun7, 1, 6)) |>
      select(cod_mun6, municipio, poblacion, fuente)
    readr::write_csv(pop, ruta_pop)
    message("IBGE: ", nrow(pop), " municipios (", pop$fuente[1], ").")
  }
}

# ---- c) SIGTAP: nombres de procedimientos -------------------------------------
# Si la descarga automática falla, descargue a mano la "Tabela Unificada" (zip)
# desde http://sigtap.datasus.gov.br y guárdela en data/externos/.
ruta_sigtap <- file.path(DIR_EXTERNOS, "sigtap_procedimientos.csv")

leer_sigtap_zip <- function(zipf) {
  tmp <- file.path(tempdir(), "sigtap")
  dir.create(tmp, showWarnings = FALSE)
  utils::unzip(zipf, files = c("tb_procedimento.txt", "tb_procedimento_layout.txt"),
               exdir = tmp, overwrite = TRUE)
  ini_co <- 1; fin_co <- 10; ini_no <- 11; fin_no <- 260
  ruta_layout <- file.path(tmp, "tb_procedimento_layout.txt")
  if (file.exists(ruta_layout)) {
    lay <- utils::read.csv(ruta_layout, stringsAsFactors = FALSE)
    names(lay) <- tolower(names(lay))
    if (all(c("coluna", "inicio", "fim") %in% names(lay))) {
      ini_co <- lay$inicio[lay$coluna == "CO_PROCEDIMENTO"]
      fin_co <- lay$fim[lay$coluna == "CO_PROCEDIMENTO"]
      ini_no <- lay$inicio[lay$coluna == "NO_PROCEDIMENTO"]
      fin_no <- lay$fim[lay$coluna == "NO_PROCEDIMENTO"]
    }
  }
  lineas <- readLines(file.path(tmp, "tb_procedimento.txt"), encoding = "latin1",
                      warn = FALSE)
  lineas <- iconv(lineas, from = "latin1", to = "UTF-8")
  tibble(proc = substr(lineas, ini_co, fin_co),
         proc_nombre = trimws(substr(lineas, ini_no, fin_no))) |>
    distinct(proc, .keep_all = TRUE)
}

if (!file.exists(ruta_sigtap)) {
  zip_local <- list.files(DIR_EXTERNOS, pattern = "^TabelaUnificada.*\\.zip$",
                          full.names = TRUE)
  if (length(zip_local) == 0) {
    zip_local <- tryCatch({
      url_dir <- "ftp://ftp2.datasus.gov.br/pub/sistemas/tup/downloads/"
      h <- curl::new_handle(dirlistonly = TRUE)
      lista <- rawToChar(curl::curl_fetch_memory(url_dir, handle = h)$content)
      archivos <- grep("^TabelaUnificada_[0-9]{6}_v[0-9]+\\.zip$",
                       trimws(strsplit(lista, "\r?\n")[[1]]), value = TRUE)
      ultimo <- tail(sort(archivos), 1)
      destino <- file.path(DIR_EXTERNOS, ultimo)
      curl::curl_download(paste0(url_dir, ultimo), destino)
      destino
    }, error = function(e) {
      message("SIGTAP no disponible (", conditionMessage(e),
              "); se usarán solo los códigos de procedimiento.")
      character(0)
    })
  }
  if (length(zip_local) > 0) {
    sig <- tryCatch(leer_sigtap_zip(tail(sort(zip_local), 1)), error = function(e) {
      message("No se pudo leer el zip de SIGTAP: ", conditionMessage(e))
      NULL
    })
    if (!is.null(sig)) {
      readr::write_csv(sig, ruta_sigtap)
      message("SIGTAP: ", nrow(sig), " procedimientos.")
    }
  }
}

message("Fuentes externas listas (las que no se pudieron obtener quedan como NA).")
