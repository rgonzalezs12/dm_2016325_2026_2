
# ============================================================
# MINERIA DE DATOS - TALLER 3
# DESCARGA NACIONAL SIH-RD - BRASIL 2024 Y 2025
# ENFERMEDAD RENAL CRONICA - CIE-10 N18
#
# VERSION CORREGIDA:
# - Recupera archivos existentes.
# - No repite descargas validas.
# - Evita errores de data.table con ..month.
# - Guarda el manifiesto despues de cada combinacion.
# - Permite reanudar despues de una interrupcion.
# - Registra errores y archivos pendientes.
# ============================================================


# ============================================================
# 1. CONFIGURACION DEL PROYECTO
# ============================================================

ruta_proyecto <- paste0(
  "C:/Users/sebas/Desktop/",
  "SEBASTIAN_OLARTE_REPO/",
  "olarte_rincon_sebastian_orlando/",
  "taller_3"
)

if (!dir.exists(ruta_proyecto)) {
  stop("No se encuentra la carpeta del proyecto.")
}

setwd(ruta_proyecto)

if (!requireNamespace("microdatasus", quietly = TRUE)) {
  stop("Falta instalar microdatasus.")
}

if (!requireNamespace("data.table", quietly = TRUE)) {
  stop("Falta instalar data.table.")
}

library(microdatasus)
library(data.table)

cat("\n============================================\n")
cat("TALLER 3 - DESCARGA NACIONAL N18\n")
cat("============================================\n")

cat("R:", R.version.string, "\n")
cat("microdatasus:", as.character(
  packageVersion("microdatasus")
), "\n")

if (
  as.character(packageVersion("microdatasus")) != "3.0.0"
) {
  stop("El script fue preparado para microdatasus 3.0.0.")
}


# ============================================================
# 2. DIRECTORIOS Y ARCHIVOS
# ============================================================

dir.create(
  "data/processed/n18",
  recursive = TRUE,
  showWarnings = FALSE
)

dir.create(
  "data/metadata",
  recursive = TRUE,
  showWarnings = FALSE
)

dir.create(
  "logs",
  recursive = TRUE,
  showWarnings = FALSE
)

ruta_datos <- "data/processed/n18"

ruta_manifest <- "data/metadata/manifest_n18.csv"

ruta_errores <- "logs/errores_descarga.txt"


# ============================================================
# 3. UNIDADES FEDERATIVAS Y PLAN DE DESCARGA
# ============================================================

ufs <- c(
  "AC", "AL", "AP", "AM", "BA", "CE", "DF",
  "ES", "GO", "MA", "MT", "MS", "MG", "PA",
  "PB", "PR", "PE", "PI", "RJ", "RN", "RS",
  "RO", "RR", "SC", "SP", "SE", "TO"
)

plan <- CJ(
  uf = ufs,
  year = 2024:2025,
  month = 1:12
)

setorder(plan, year, month, uf)

total_combinaciones <- nrow(plan)

cat("\nCombinaciones esperadas:",
    total_combinaciones, "\n")


# ============================================================
# 4. FUNCIONES AUXILIARES
# ============================================================

# Normalizar codigos diagnosticos
normalizar_cid <- function(x) {
  
  toupper(
    gsub(
      "[^A-Z0-9]",
      "",
      trimws(as.character(x))
    )
  )
  
}


# Validar que un archivo contenga exclusivamente N18
validar_archivo_n18 <- function(datos) {
  
  if (!is.data.frame(datos)) {
    return(FALSE)
  }
  
  if (!("DIAG_PRINC" %in% names(datos))) {
    return(FALSE)
  }
  
  diagnostico <- normalizar_cid(
    datos$DIAG_PRINC
  )
  
  all(
    !is.na(diagnostico) &
      startsWith(diagnostico, "N18")
  )
  
}


# Obtener archivos originales de procedencia
obtener_fuentes <- function(datos) {
  
  if (!("source" %in% names(datos))) {
    return(NA_character_)
  }
  
  fuentes <- sort(
    unique(
      na.omit(as.character(datos$source))
    )
  )
  
  fuentes <- fuentes[nzchar(fuentes)]
  
  if (length(fuentes) == 0) {
    return(NA_character_)
  }
  
  paste(fuentes, collapse = ";")
  
}


# Crear manifiesto vacio
crear_manifest_vacio <- function() {
  
  data.table(
    uf = character(),
    year = integer(),
    month = integer(),
    status = character(),
    n_total = integer(),
    n_n18 = integer(),
    source_files = character(),
    fecha = character(),
    error = character()
  )
  
}


# Actualizar una combinacion sin duplicar filas
actualizar_manifest <- function(manifest, fila) {
  
  clave_fila <- paste(
    fila$uf[1],
    fila$year[1],
    fila$month[1],
    sep = "|"
  )
  
  claves_existentes <- paste(
    manifest$uf,
    manifest$year,
    manifest$month,
    sep = "|"
  )
  
  posiciones <- which(
    claves_existentes == clave_fila
  )
  
  if (length(posiciones) > 0) {
    
    manifest <- manifest[-posiciones]
    
  }
  
  rbindlist(
    list(manifest, fila),
    use.names = TRUE,
    fill = TRUE
  )
  
}


# ============================================================
# 5. CARGAR Y NORMALIZAR MANIFIESTO
# ============================================================

if (file.exists(ruta_manifest)) {
  
  manifest <- fread(ruta_manifest)
  
  cat("\nManifiesto existente encontrado.\n")
  
} else {
  
  manifest <- crear_manifest_vacio()
  
  cat("\nSe creara un manifiesto nuevo.\n")
  
}

columnas_necesarias <- names(
  crear_manifest_vacio()
)

for (columna in columnas_necesarias) {
  
  if (!(columna %in% names(manifest))) {
    
    manifest[[columna]] <- NA
    
  }
  
}

manifest <- manifest[
  ,
  columnas_necesarias,
  with = FALSE
]

# Normalizar tipos
manifest$uf <- as.character(manifest$uf)
manifest$year <- as.integer(manifest$year)
manifest$month <- as.integer(manifest$month)
manifest$status <- as.character(manifest$status)
manifest$n_total <- as.integer(manifest$n_total)
manifest$n_n18 <- as.integer(manifest$n_n18)
manifest$source_files <- as.character(manifest$source_files)
manifest$fecha <- as.character(manifest$fecha)
manifest$error <- as.character(manifest$error)

# Eliminar registros sin identificacion
manifest <- manifest[
  !is.na(uf) &
    !is.na(year) &
    !is.na(month)
]

# Conservar el ultimo registro de cada combinacion
claves_manifest <- paste(
  manifest$uf,
  manifest$year,
  manifest$month,
  sep = "|"
)

manifest <- manifest[
  !duplicated(
    claves_manifest,
    fromLast = TRUE
  )
]

cat("Registros en manifiesto:",
    nrow(manifest), "\n")


# ============================================================
# 6. FUNCION DE DESCARGA Y GUARDADO
# ============================================================

descargar_y_guardar <- function(
    uf,
    year,
    month,
    destino
) {
  
  temporal <- paste0(destino, ".tmp")
  
  if (file.exists(temporal)) {
    unlink(temporal)
  }
  
  on.exit({
    
    if (file.exists(temporal)) {
      unlink(temporal)
    }
    
  }, add = TRUE)
  
  # Descargar un estado y un mes
  datos <- microdatasus::fetch_datasus(
    
    year_start = year,
    month_start = month,
    
    year_end = year,
    month_end = month,
    
    uf = uf,
    
    information_system = "SIH-RD",
    
    stop_on_error = TRUE,
    
    timeout = 600,
    
    track_source = TRUE,
    
    quiet = TRUE
    
  )
  
  if (!("DIAG_PRINC" %in% names(datos))) {
    stop("No se encontro la variable DIAG_PRINC.")
  }
  
  n_total <- nrow(datos)
  
  # Filtrar diagnostico principal N18
  diagnostico <- normalizar_cid(
    datos$DIAG_PRINC
  )
  
  filtro <- !is.na(diagnostico) &
    startsWith(diagnostico, "N18")
  
  datos_n18 <- datos[
    filtro,
    ,
    drop = FALSE
  ]
  
  n_n18 <- nrow(datos_n18)
  
  fuentes <- obtener_fuentes(datos)
  
  # Guardar archivo temporal
  saveRDS(
    datos_n18,
    file = temporal,
    compress = "gzip"
  )
  
  # Verificar archivo temporal
  prueba <- readRDS(temporal)
  
  if (!validar_archivo_n18(prueba)) {
    stop("El archivo guardado no supero la validacion N18.")
  }
  
  rm(prueba)
  
  # Reemplazar archivo definitivo
  if (file.exists(destino)) {
    unlink(destino)
  }
  
  if (!file.rename(temporal, destino)) {
    stop("No se pudo guardar el archivo definitivo.")
  }
  
  list(
    n_total = n_total,
    n_n18 = n_n18,
    source_files = fuentes
  )
  
}


# ============================================================
# 7. PROCESAMIENTO Y RECUPERACION
# ============================================================

cat("\n============================================\n")
cat("INICIANDO PROCESAMIENTO\n")
cat("============================================\n")

for (i in seq_len(total_combinaciones)) {
  
  uf <- plan$uf[i]
  year <- plan$year[i]
  month <- plan$month[i]
  
  clave_actual <- paste(
    uf, year, month,
    sep = "|"
  )
  
  nombre <- sprintf(
    "N18_%s_%d_%02d.rds",
    uf,
    year,
    month
  )
  
  destino <- file.path(
    ruta_datos,
    nombre
  )
  
  cat(
    sprintf(
      "\n[%d/%d] %s - %d/%02d ",
      i,
      total_combinaciones,
      uf,
      year,
      month
    )
  )
  
  flush.console()
  
  # Buscar registro anterior
  claves_actuales <- paste(
    manifest$uf,
    manifest$year,
    manifest$month,
    sep = "|"
  )
  
  idx_anterior <- which(
    claves_actuales == clave_actual
  )
  
  anterior <- manifest[
    idx_anterior
  ]
  
  # ----------------------------------------------------------
  # 7.1 RECUPERAR ARCHIVOS EXISTENTES
  # ----------------------------------------------------------
  
  if (file.exists(destino)) {
    
    existente <- tryCatch(
      readRDS(destino),
      error = function(e) NULL
    )
    
    if (
      !is.null(existente) &&
      validar_archivo_n18(existente)
    ) {
      
      # Si el archivo existe pero no esta registrado,
      # recuperar su informacion en el manifiesto.
      
      if (
        nrow(anterior) == 0 ||
        is.na(anterior$status[1]) ||
        anterior$status[1] == "ERROR"
      ) {
        
        n_total_anterior <- NA_integer_
        
        if (
          nrow(anterior) > 0 &&
          !is.na(anterior$n_total[1])
        ) {
          
          n_total_anterior <- anterior$n_total[1]
          
        }
        
        fuentes <- obtener_fuentes(existente)
        
        if (
          is.na(fuentes) &&
          nrow(anterior) > 0
        ) {
          
          fuentes <- anterior$source_files[1]
          
        }
        
        fila <- data.table(
          uf = uf,
          year = year,
          month = month,
          status = "RECUPERADO",
          n_total = n_total_anterior,
          n_n18 = nrow(existente),
          source_files = fuentes,
          fecha = format(
            Sys.time(),
            "%Y-%m-%d %H:%M:%S"
          ),
          error = NA_character_
        )
        
        manifest <- actualizar_manifest(
          manifest,
          fila
        )
        
        fwrite(
          manifest,
          ruta_manifest
        )
        
      }
      
      cat(
        "| ARCHIVO VALIDO - NO SE DESCARGA",
        "| N18:", nrow(existente)
      )
      
      rm(existente)
      
      next
      
    } else {
      
      cat("| ARCHIVO INVALIDO - SE REPROCESA")
      
      unlink(destino)
      
      rm(existente)
      
    }
    
  }
  
  
  # ----------------------------------------------------------
  # 7.2 DESCARGAR COMBINACION PENDIENTE
  # ----------------------------------------------------------
  
  cat("| DESCARGANDO...")
  
  flush.console()
  
  resultado <- tryCatch({
    
    z <- descargar_y_guardar(
      uf = uf,
      year = year,
      month = month,
      destino = destino
    )
    
    list(
      status = "OK",
      n_total = z$n_total,
      n_n18 = z$n_n18,
      source_files = z$source_files,
      error = NA_character_
    )
    
  }, error = function(e) {
    
    list(
      status = "ERROR",
      n_total = NA_integer_,
      n_n18 = NA_integer_,
      source_files = NA_character_,
      error = conditionMessage(e)
    )
    
  })
  
  
  # ----------------------------------------------------------
  # 7.3 ACTUALIZAR MANIFIESTO
  # ----------------------------------------------------------
  
  fila <- data.table(
    uf = uf,
    year = year,
    month = month,
    status = resultado$status,
    n_total = as.integer(resultado$n_total),
    n_n18 = as.integer(resultado$n_n18),
    source_files = resultado$source_files,
    fecha = format(
      Sys.time(),
      "%Y-%m-%d %H:%M:%S"
    ),
    error = resultado$error
  )
  
  manifest <- actualizar_manifest(
    manifest,
    fila
  )
  
  # Guardar inmediatamente el avance
  fwrite(
    manifest,
    ruta_manifest
  )
  
  
  # ----------------------------------------------------------
  # 7.4 REGISTRAR ERRORES
  # ----------------------------------------------------------
  
  if (resultado$status == "ERROR") {
    
    cat(
      "| ERROR:",
      resultado$error
    )
    
    write(
      paste(
        Sys.time(),
        uf,
        year,
        month,
        resultado$error,
        sep = " | "
      ),
      file = ruta_errores,
      append = TRUE
    )
    
  } else {
    
    cat(
      "| OK",
      "| Total:", resultado$n_total,
      "| N18:", resultado$n_n18
    )
    
  }
  
  flush.console()
  
  # Liberar memoria periodicamente
  if (i %% 5 == 0) {
    
    gc(verbose = FALSE)
    
  }
  
}


# ============================================================
# 8. INFORME FINAL DE DESCARGA
# ============================================================

cat("\n\n============================================\n")
cat("RESUMEN FINAL DE DESCARGA\n")
cat("============================================\n")

# Identificar combinaciones exitosas
claves_ok <- paste(
  manifest$uf[
    manifest$status %in% c("OK", "RECUPERADO")
  ],
  manifest$year[
    manifest$status %in% c("OK", "RECUPERADO")
  ],
  manifest$month[
    manifest$status %in% c("OK", "RECUPERADO")
  ],
  sep = "|"
)

claves_plan <- paste(
  plan$uf,
  plan$year,
  plan$month,
  sep = "|"
)

pendientes_finales <- plan[
  !claves_plan %in% claves_ok
]

exitosas <- sum(
  manifest$status %in% c("OK", "RECUPERADO")
)

errores <- sum(
  manifest$status == "ERROR",
  na.rm = TRUE
)

cat("\nCombinaciones esperadas:",
    total_combinaciones, "\n")

cat("Combinaciones exitosas:",
    exitosas, "\n")

cat("Combinaciones pendientes:",
    nrow(pendientes_finales), "\n")

cat("Errores registrados:",
    errores, "\n")

cat(
  "\nRegistros N18:",
  sum(
    manifest$n_n18[
      manifest$status %in% c("OK", "RECUPERADO")
    ],
    na.rm = TRUE
  ),
  "\n"
)

cat("\nRESUMEN POR AÑO:\n")

print(
  manifest[
    ,
    .(
      combinaciones = .N,
      exitosas = sum(
        status %in% c("OK", "RECUPERADO")
      ),
      errores = sum(status == "ERROR"),
      registros_N18 = sum(n_n18, na.rm = TRUE)
    ),
    by = year
  ][order(year)]
)

if (nrow(pendientes_finales) > 0) {
  
  cat("\nCOMBINACIONES PENDIENTES:\n")
  
  print(pendientes_finales)
  
}

cat("\nArchivos RDS guardados:",
    length(
      list.files(
        ruta_datos,
        pattern = "\\.rds$"
      )
    ),
    "\n")

cat("\nManifiesto:",
    ruta_manifest,
    "\n")

cat("\n============================================\n")

if (nrow(pendientes_finales) == 0) {
  
  cat("DESCARGA NACIONAL COMPLETADA\n")
  
} else {
  
  cat("DESCARGA PARCIAL - SE PUEDE REANUDAR\n")
  
}

cat("============================================\n")
