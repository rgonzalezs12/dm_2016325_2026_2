# =======================================================================
# validacion.R - Reglas de validación de observaciones y registro de rechazos
# Propósito: Verifica integridad antes de insertar en SQLite (pointblank) y
#            separa/registra cualquier observación rechazada en la tabla
#            `rechazos` con su motivo explícito.
# =======================================================================

library(pointblank)
library(DBI)
library(RSQLite)
library(dplyr)

# Validación formal sobre observaciones limpias listas para insertar
validar_observaciones <- function(df) {
  if (is.null(df) || nrow(df) == 0) return(FALSE)

  agente <- create_agent(tbl = df) |>
    col_vals_gt(columns = precio, value = 0) |>
    col_vals_not_null(columns = c(Comercio, `URL de extracción`, `Fecha y hora de consulta`)) |>
    rows_distinct(columns = c(Comercio, id_anuncio, `Fecha y hora de consulta`)) |>
    interrogate()

  return(all_passed(agente))
}

# Detecta registros crudos inválidos o duplicados antes de la limpieza final
auditar_rechazos_crudos <- function(df_crudo, id_ejecucion) {
  if (is.null(df_crudo) || nrow(df_crudo) == 0) {
    return(data.frame(
      id_ejecucion = character(),
      fecha_rechazo = character(),
      comercio = character(),
      id_anuncio = character(),
      texto_original = character(),
      precio_crudo = character(),
      pagina_origen = character(),
      motivo_rechazo = character(),
      stringsAsFactors = FALSE
    ))
  }

  precio_num <- suppressWarnings(as.numeric(gsub(",", ".", gsub("[^0-9,]", "", as.character(df_crudo$precio)))))
  sin_id     <- is.na(df_crudo$id_anuncio) | trimws(as.character(df_crudo$id_anuncio)) == ""
  sin_url    <- is.na(df_crudo$pagina_origen) | trimws(as.character(df_crudo$pagina_origen)) == ""
  sin_texto  <- is.na(df_crudo$presentacion) | trimws(as.character(df_crudo$presentacion)) == ""
  sin_precio <- is.na(precio_num) | precio_num <= 0

  clave_dup  <- paste0(df_crudo$supermercado, "||", df_crudo$id_anuncio)
  es_dup     <- !sin_id & duplicated(clave_dup)

  motivo <- ifelse(sin_id | sin_url, "id_anuncio o URL de origen ausente",
            ifelse(sin_texto, "Texto original del anuncio vacio o ausente",
            ifelse(sin_precio, "Precio ausente, no numerico o menor/igual a 0",
            ifelse(es_dup, "Anuncio duplicado dentro de la misma ejecucion y comercio", NA_character_))))

  idx_mal <- which(!is.na(motivo))
  if (length(idx_mal) == 0) {
    return(data.frame(
      id_ejecucion = character(),
      fecha_rechazo = character(),
      comercio = character(),
      id_anuncio = character(),
      texto_original = character(),
      precio_crudo = character(),
      pagina_origen = character(),
      motivo_rechazo = character(),
      stringsAsFactors = FALSE
    ))
  }

  data.frame(
    id_ejecucion   = rep(as.character(id_ejecucion), length(idx_mal)),
    fecha_rechazo  = format(Sys.time(), "%Y-%m-%dT%H:%M:%S%z"),
    comercio       = as.character(df_crudo$supermercado[idx_mal]),
    id_anuncio     = as.character(df_crudo$id_anuncio[idx_mal]),
    texto_original = as.character(df_crudo$presentacion[idx_mal]),
    precio_crudo   = as.character(df_crudo$precio[idx_mal]),
    pagina_origen  = as.character(df_crudo$pagina_origen[idx_mal]),
    motivo_rechazo = motivo[idx_mal],
    stringsAsFactors = FALSE
  )
}

# Registra en SQLite las observaciones rechazadas
registrar_rechazos_db <- function(df_rechazos, ruta_db = "comparador_precios.sqlite") {
  if (is.null(df_rechazos) || nrow(df_rechazos) == 0) return(invisible(0L))
  con <- dbConnect(RSQLite::SQLite(), ruta_db)
  on.exit(dbDisconnect(con), add = TRUE)

  dbExecute(con, "
    CREATE TABLE IF NOT EXISTS rechazos (
      id_rechazo INTEGER PRIMARY KEY AUTOINCREMENT,
      id_ejecucion TEXT,
      fecha_rechazo TEXT NOT NULL,
      comercio TEXT,
      id_anuncio TEXT,
      texto_original TEXT,
      precio_crudo TEXT,
      pagina_origen TEXT,
      motivo_rechazo TEXT NOT NULL
    )
  ")
  dbWriteTable(con, "rechazos", df_rechazos, append = TRUE)
  invisible(nrow(df_rechazos))
}
