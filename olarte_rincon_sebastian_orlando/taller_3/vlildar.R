
# ============================================================
# TALLER 3 - VALIDACION DE DESCARGA NACIONAL
# SIH-RD - 2024 Y 2025 - CIE10 N18
# ============================================================

library(data.table)

setwd(
  "C:/Users/sebas/Desktop/SEBASTIAN_OLARTE_REPO/olarte_rincon_sebastian_orlando/taller_3"
)

# 1. CONFIGURACION --------------------------------------------

ruta_datos <- "data/processed/n18"

ruta_manifest <- "data/metadata/manifest_n18.csv"

dir.create(
  "data/metadata",
  showWarnings = FALSE,
  recursive = TRUE
)

# 2. PLAN ESPERADO --------------------------------------------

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

plan[, clave := paste(
  uf, year, month,
  sep = "|"
)]

# 3. CARGAR MANIFIESTO ----------------------------------------

manifest <- fread(ruta_manifest)

manifest[, clave := paste(
  uf, year, month,
  sep = "|"
)]

# 4. VALIDACION INDIVIDUAL ------------------------------------

resultados <- vector("list", nrow(plan))

nombres_referencia <- NULL

for (i in seq_len(nrow(plan))) {
  
  uf <- plan$uf[i]
  anio <- plan$year[i]
  mes <- plan$month[i]
  clave <- plan$clave[i]
  
  archivo <- sprintf(
    "N18_%s_%d_%02d.rds",
    uf, anio, mes
  )
  
  ruta <- file.path(ruta_datos, archivo)
  
  cat(
    sprintf(
      "\rValidando %d/%d: %s",
      i, nrow(plan), archivo
    )
  )
  
  if (!file.exists(ruta)) {
    
    resultados[[i]] <- data.table(
      uf = uf,
      year = anio,
      month = mes,
      archivo = archivo,
      estado = "FALTA",
      registros = NA_integer_,
      variables = NA_integer_,
      diagnosticos_incorrectos = NA_integer_,
      discrepancia_manifest = NA,
      faltantes_VAL_TOT = NA_integer_,
      costos_cero = NA_integer_,
      costos_negativos = NA_integer_,
      tamano_MB = NA_real_
    )
    
    next
    
  }
  
  datos <- tryCatch(
    readRDS(ruta),
    error = function(e) e
  )
  
  if (inherits(datos, "error")) {
    
    resultados[[i]] <- data.table(
      uf = uf,
      year = anio,
      month = mes,
      archivo = archivo,
      estado = "CORRUPTO",
      registros = NA_integer_,
      variables = NA_integer_,
      diagnosticos_incorrectos = NA_integer_,
      discrepancia_manifest = NA,
      faltantes_VAL_TOT = NA_integer_,
      costos_cero = NA_integer_,
      costos_negativos = NA_integer_,
      tamano_MB = file.info(ruta)$size / 1024^2
    )
    
    next
    
  }
  
  if (
    !is.data.frame(datos) ||
    !("DIAG_PRINC" %in% names(datos))
  ) {
    
    resultados[[i]] <- data.table(
      uf = uf,
      year = anio,
      month = mes,
      archivo = archivo,
      estado = "ESTRUCTURA_INVALIDA",
      registros = NA_integer_,
      variables = NA_integer_,
      diagnosticos_incorrectos = NA_integer_,
      discrepancia_manifest = NA,
      faltantes_VAL_TOT = NA_integer_,
      costos_cero = NA_integer_,
      costos_negativos = NA_integer_,
      tamano_MB = file.info(ruta)$size / 1024^2
    )
    
    next
    
  }
  
  n <- nrow(datos)
  
  # Verificar diagnosticos
  cid <- toupper(
    gsub(
      "[^A-Z0-9]",
      "",
      trimws(as.character(datos$DIAG_PRINC))
    )
  )
  
  n_incorrectos <- if (n == 0) {
    0L
  } else {
    sum(
      is.na(cid) | !startsWith(cid, "N18")
    )
  }
  
  # Comprobar consistencia de columnas
  if (is.null(nombres_referencia)) {
    
    nombres_referencia <- names(datos)
    
  }
  
  esquema_correcto <- setequal(
    names(datos),
    nombres_referencia
  )
  
  # Comparar conteos con manifiesto
  idx <- which(manifest$clave == clave)
  
  n_manifest <- NA_integer_
  
  if (length(idx) > 0) {
    
    n_manifest <- manifest$n_n18[
      idx[length(idx)]
    ]
    
  }
  
  discrepancia <- if (!is.na(n_manifest)) {
    n_manifest != n
  } else {
    NA
  }
  
  # Revision inicial de VAL_TOT
  if ("VAL_TOT" %in% names(datos)) {
    
    valor <- suppressWarnings(
      as.numeric(as.character(datos$VAL_TOT))
    )
    
    faltantes <- sum(is.na(valor))
    ceros <- sum(valor == 0, na.rm = TRUE)
    negativos <- sum(valor < 0, na.rm = TRUE)
    
  } else {
    
    faltantes <- NA_integer_
    ceros <- NA_integer_
    negativos <- NA_integer_
    
  }
  
  # Estado de validacion
  estado <- if (
    n_incorrectos == 0 &&
    esquema_correcto &&
    !isTRUE(discrepancia)
  ) {
    "VALIDO"
  } else {
    "REVISAR"
  }
  
  resultados[[i]] <- data.table(
    uf = uf,
    year = anio,
    month = mes,
    archivo = archivo,
    estado = estado,
    registros = n,
    variables = ncol(datos),
    diagnosticos_incorrectos = n_incorrectos,
    discrepancia_manifest = discrepancia,
    faltantes_VAL_TOT = faltantes,
    costos_cero = ceros,
    costos_negativos = negativos,
    tamano_MB = round(
      file.info(ruta)$size / 1024^2,
      4
    )
  )
  
  rm(datos, cid)
  
}

cat("\n\nVALIDACION FINALIZADA\n")

# 5. CONSOLIDAR RESULTADOS ------------------------------------

auditoria <- rbindlist(
  resultados,
  use.names = TRUE,
  fill = TRUE
)

# 6. RESUMEN GENERAL ------------------------------------------

cat("\n========== RESUMEN GENERAL ==========\n")

print(
  auditoria[
    ,
    .(
      combinaciones = .N,
      validos = sum(estado == "VALIDO"),
      revisar = sum(estado == "REVISAR"),
      corruptos = sum(estado == "CORRUPTO"),
      faltantes = sum(estado == "FALTA"),
      registros = sum(registros, na.rm = TRUE)
    )
  ]
)

# 7. RESUMEN POR ANO ------------------------------------------

cat("\n========== RESUMEN POR ANO ==========\n")

print(
  auditoria[
    ,
    .(
      archivos = .N,
      validos = sum(estado == "VALIDO"),
      registros = sum(registros, na.rm = TRUE),
      incorrectos = sum(
        diagnosticos_incorrectos,
        na.rm = TRUE
      )
    ),
    by = year
  ][order(year)]
)

# 8. GUARDAR AUDITORIA ----------------------------------------

fwrite(
  auditoria,
  "data/metadata/validacion_archivos.csv"
)

# 9. ARCHIVOS QUE NECESITAN REVISION --------------------------

problemas <- auditoria[
  estado != "VALIDO"
]

if (nrow(problemas) > 0) {
  
  cat("\nARCHIVOS QUE NECESITAN REVISION:\n")
  
  print(problemas)
  
} else {
  
  cat("\nTODOS LOS ARCHIVOS SUPERARON LA VALIDACION.\n")
  
}

# 10. RESUMEN DE CALIDAD DEL COSTO ----------------------------

cat("\n========== CALIDAD DE VAL_TOT ==========\n")

print(
  auditoria[
    ,
    .(
      faltantes = sum(faltantes_VAL_TOT, na.rm = TRUE),
      ceros = sum(costos_cero, na.rm = TRUE),
      negativos = sum(costos_negativos, na.rm = TRUE)
    )
  ]
)

cat("\nArchivo generado:\n")
cat("data/metadata/validacion_archivos.csv\n")

cat("\n========== FIN DE AUDITORIA ==========\n")









# ============================================================
# TALLER 3 - AUDITORIA DE ESQUEMAS Y COSTOS CERO
# ============================================================

library(data.table)

setwd(
  "C:/Users/sebas/Desktop/SEBASTIAN_OLARTE_REPO/olarte_rincon_sebastian_orlando/taller_3"
)

ruta <- "data/processed/n18"

archivos <- list.files(
  ruta,
  pattern = "\\.rds$",
  full.names = TRUE
)

# 1. ESTRUCTURA DE REFERENCIA: ENERO 2024

referencia <- readRDS(
  file.path(ruta, "N18_AC_2024_01.rds")
)

nombres_ref <- names(referencia)

cat("\nVARIABLES DE REFERENCIA:", length(nombres_ref), "\n")

# 2. COMPARACION CON MARZO 2025

ejemplo_2025 <- readRDS(
  file.path(ruta, "N18_AC_2025_03.rds")
)

nombres_2025 <- names(ejemplo_2025)

cat("\nVARIABLES MARZO 2025:", length(nombres_2025), "\n")

cat("\nVARIABLES NUEVAS:\n")
print(setdiff(nombres_2025, nombres_ref))

cat("\nVARIABLES QUE DESAPARECEN:\n")
print(setdiff(nombres_ref, nombres_2025))

# 3. COMPARACION DE LOS 648 ARCHIVOS

esquemas <- vector("list", length(archivos))
costos_cero <- vector("list", length(archivos))

for (i in seq_along(archivos)) {
  
  datos <- readRDS(archivos[i])
  
  nombres <- names(datos)
  
  esquemas[[i]] <- data.table(
    archivo = basename(archivos[i]),
    n_variables = length(nombres),
    nuevas = paste(
      setdiff(nombres, nombres_ref),
      collapse = ";"
    ),
    faltantes = paste(
      setdiff(nombres_ref, nombres),
      collapse = ";"
    ),
    mismo_esquema = setequal(
      nombres,
      nombres_ref
    )
  )
  
  # Identificar VAL_TOT = 0
  if ("VAL_TOT" %in% nombres) {
    
    valor <- suppressWarnings(
      as.numeric(as.character(datos[["VAL_TOT"]]))
    )
    
    indices <- which(
      !is.na(valor) & valor == 0
    )
    
    if (length(indices) > 0) {
      
      columnas <- intersect(
        c(
          "N_AIH",
          "DT_INTER",
          "DT_SAIDA",
          "CNES",
          "MUNIC_RES",
          "DIAG_PRINC",
          "DIAG_SECUN",
          "VAL_TOT",
          "source"
        ),
        nombres
      )
      
      tmp <- as.data.table(
        datos[indices, columnas, drop = FALSE]
      )
      
      tmp[, archivo := basename(archivos[i])]
      
      costos_cero[[i]] <- tmp
      
    }
    
  }
  
  if (i %% 100 == 0) {
    cat("\nArchivos revisados:", i, "/", length(archivos))
  }
  
  rm(datos)
  
}

# 4. RESUMEN DE ESTRUCTURAS

esquemas <- rbindlist(esquemas)

cat("\n\n========== ESQUEMAS ENCONTRADOS ==========\n")

print(
  esquemas[
    ,
    .N,
    by = .(
      n_variables,
      nuevas,
      faltantes,
      mismo_esquema
    )
  ][order(-N)]
)

# 5. GUARDAR AUDITORIA DE ESTRUCTURAS

fwrite(
  esquemas,
  "data/metadata/auditoria_esquemas.csv"
)

# 6. IDENTIFICAR LOS COSTOS CERO

costos_cero <- rbindlist(
  costos_cero,
  use.names = TRUE,
  fill = TRUE
)

cat("\n========== REGISTROS CON COSTO CERO ==========\n")

print(costos_cero)

fwrite(
  costos_cero,
  "data/metadata/registros_val_tot_cero.csv"
)

cat("\nAUDITORIA TERMINADA\n")

