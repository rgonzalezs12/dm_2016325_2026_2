# =============================================================================
# procesar_cnes_zip.R · v3
# Fixes:
#   - unzip(files=...): usar unlist() (Filter devuelve list, unzip quiere vector)
#   - trimws() en nombres (el ZIP trae " tbEstabelecimento..." con espacio inicial)
#   - LISTAR TODOS los archivos del ZIP (108) para localizar el leito real
#   - Aviso explícito si tbLeito < 10 MB (probablemente vacío)
#   - procesa tbTipoLeito si existe con cualquier nombre
# =============================================================================
if (!requireNamespace("data.table", quietly = TRUE)) install.packages("data.table")
`%||%` <- function(a, b) {
  if (is.null(a) || length(a) == 0 || (length(a) == 1 && is.na(a))) b else a
}

procesar_cnes_zip <- function(zip_path, verbose = TRUE) {
  if (!file.exists(zip_path)) stop("No existe el ZIP: ", zip_path)
  size_mb <- file.info(zip_path)$size / 1024^2
  if (size_mb < 100) stop(sprintf("ZIP incompleto (%.1f MB). Descárgalo de nuevo.", size_mb))
  cat(sprintf("ZIP: %s (%.1f MB)\n", basename(zip_path), size_mb))
  
  # ---- 1. Listar TODO el contenido ----
  contenido <- unzip(zip_path, list = TRUE)
  contenido$Name <- trimws(contenido$Name)   # fix: quitar espacios iniciales/finales
  cat("\n=== Contenido del ZIP (", nrow(contenido), " archivos) ===\n", sep = "")
  # Mostrar todos los CSV grandes (> 100 KB) para ver candidatos
  grandes <- contenido[contenido$Length > 100e3 & grepl("\\.csv$", contenido$Name, ignore.case = TRUE), ]
  print(grandes[order(-grandes$Length), c("Name", "Length")], row.names = FALSE)
  
  # ---- 2. Buscar archivos con nombres flexibles ----
  #   - tbEstabelecimento: establecimientos base (CNES, tipo unidad)
  #   - tbLeito o rlEstabComplementar: leitos por establecimiento
  #   - tbTipoLeito: catálogo de tipos (opcional)
  encontrar <- function(patron) {
    hits <- contenido$Name[grepl(patron, contenido$Name, ignore.case = TRUE) &
                             grepl("\\.csv$", contenido$Name, ignore.case = TRUE)]
    if (!length(hits)) return(NULL)
    # Si hay varios, preferir el de mayor tamaño
    sizes <- contenido$Length[match(hits, contenido$Name)]
    hits[which.max(sizes)]
  }
  
  f_estab  <- encontrar("^tbEstabelecimento")
  f_leito  <- encontrar("^tbLeito|^rlEstabComplementar|^rlEstabelecimentoLeito")
  f_tipo   <- encontrar("^tbTipoLeito")
  
  cat("\nSelección (por mayor tamaño si hay duplicados):\n")
  cat("  Estabelecimento:", f_estab %||% "NO ENCONTRADO", "\n")
  cat("  Leito:          ", f_leito %||% "NO ENCONTRADO", "\n")
  cat("  Tipo de leito:  ", f_tipo  %||% "NO ENCONTRADO (se usará fallback 74-84)", "\n")
  
  # Aviso si el leito parece vacío
  if (!is.null(f_leito)) {
    sz <- contenido$Length[contenido$Name == f_leito]
    if (sz < 10e6) {
      warning(sprintf("¡%s pesa %.1f KB! Probablemente vacío. ",
                      f_leito, sz / 1024),
              "Busca el archivo de leitos con otro nombre en la lista de arriba.")
    }
  }
  
  if (is.null(f_estab) && is.null(f_leito)) {
    cat("\n=== NOMBRES COMPLETOS (para diagnosticar) ===\n")
    print(contenido$Name)
    stop("Ni estabelecimento ni leito encontrados. Revisa los nombres arriba.")
  }
  
  # ---- 3. Extraer (FIX: unlist para pasar character vector a unzip) ----
  dir_out <- dirname(zip_path)
  yyyymm  <- sub(".*_(\\d{6})\\.ZIP$", "\\1", basename(zip_path), ignore.case = TRUE)
  tmp <- file.path(tempdir(), paste0("cnes_", yyyymm))
  dir.create(tmp, showWarnings = FALSE)
  
  a_extraer <- unlist(Filter(Negate(is.null), list(f_estab, f_leito, f_tipo)),
                      use.names = FALSE)
  cat("\nExtrayendo", length(a_extraer), "archivo(s):\n"); print(a_extraer)
  
  extraidos <- unzip(zip_path, files = a_extraer, exdir = tmp, overwrite = TRUE)
  cat("Extraídos:\n"); print(basename(extraidos))
  
  # ---- 4. Leer y guardar como .rds ----
  leer_csv <- function(path) {
    if (tolower(tools::file_ext(path)) == "dbc") return(read.dbc::read.dbc(path))
    for (enc in c("Latin-1", "UTF-8", "")) {
      d <- tryCatch({
        data.table::fread(path, sep = "auto", encoding = enc,
                          showProgress = FALSE, data.table = FALSE,
                          colClasses = "character")
      }, error = function(e) NULL)
      if (!is.null(d) && nrow(d) > 0) {
        cat(sprintf("  [ok] %s | encoding=%s | filas=%d | cols=%d\n",
                    basename(path), ifelse(enc == "", "default", enc),
                    nrow(d), ncol(d)))
        return(d)
      }
    }
    stop("No se pudo leer el CSV: ", path)
  }
  
  procesar_uno <- function(path, nombre_destino) {
    if (is.null(path) || is.na(path) || !file.exists(path)) {
      cat(sprintf("  [skip] %s no disponible\n", nombre_destino)); return(invisible(NULL))
    }
    d <- leer_csv(path)
    dest <- file.path(dir_out, sprintf("%s_%s.rds", nombre_destino, yyyymm))
    saveRDS(d, dest, compress = "xz")
    cat(sprintf("[guardado] %s (%.1f MB)\n",
                basename(dest), file.info(dest)$size / 1024^2))
    invisible(d)
  }
  
  cat("\nProcesando:\n")
  # Identificar por el NOMBRE del archivo (no por posición en extraidos)
  path_de <- function(pat) {
    h <- extraidos[grepl(pat, basename(extraidos), ignore.case = TRUE)]
    if (!length(h)) return(NULL); h[1]
  }
  procesar_uno(path_de("Estabelecimento"), "estabelecimento")
  procesar_uno(path_de("Leito|EstabComplementar"), "leito")
  procesar_uno(path_de("TipoLeito"), "tipo_leito")
  
  unlink(tmp, recursive = TRUE)
  cat("\n=== Archivos .rds en ", dir_out, " ===\n", sep = "")
  rds <- list.files(dir_out, pattern = "\\.rds$", full.names = TRUE)
  if (length(rds)) print(data.frame(archivo = basename(rds),
                                    mb = round(file.info(rds)$size / 1024^2, 1)),
                         row.names = FALSE)
  invisible(rds)
}