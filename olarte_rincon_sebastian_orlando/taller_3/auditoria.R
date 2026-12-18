
# ============================================================
# TALLER 3 - AUDITORIA DEFINITIVA DE ESTRUCTURA Y COSTOS
# SIH-RD 2024-2025 | N18
# ============================================================

library(data.table)

setwd(
  "C:/Users/sebas/Desktop/SEBASTIAN_OLARTE_REPO/olarte_rincon_sebastian_orlando/taller_3"
)

ruta <- "data/processed/n18"

# 1. ESTRUCTURA DE REFERENCIA
# Incluye source, agregado por microdatasus.

referencia <- readRDS(
  file.path(ruta, "N18_AC_2024_01.rds")
)

nombres_base <- names(referencia)

stopifnot(
  length(nombres_base) == 114,
  "source" %in% nombres_base,
  !("FONTE_ORC" %in% nombres_base)
)

# 2. VARIABLES MONETARIAS

variables_costos <- c(
  "VAL_SH",
  "VAL_SP",
  "VAL_SADT",
  "VAL_RN",
  "VAL_ACOMP",
  "VAL_ORTP",
  "VAL_SANGUE",
  "VAL_SADTSR",
  "VAL_TRANSP",
  "VAL_OBSANG",
  "VAL_PED1AC",
  "VAL_UTI",
  "VAL_SH_FED",
  "VAL_SP_FED",
  "VAL_SH_GES",
  "VAL_SP_GES",
  "VAL_UCI",
  "US_TOT"
)

# 3. ARCHIVOS

archivos <- list.files(
  ruta,
  pattern = "\\.rds$",
  full.names = TRUE
)

auditoria <- vector("list", length(archivos))
casos_cero <- list()

# 4. FUNCION DE CONVERSION NUMERICA

a_numero <- function(x) {
  
  suppressWarnings(
    as.numeric(
      gsub(",", ".", trimws(as.character(x)),
           fixed = TRUE)
    )
  )
  
}

# 5. AUDITORIA

for (i in seq_along(archivos)) {
  
  nombre <- basename(archivos[i])
  
  partes <- regmatches(
    nombre,
    regexec(
      "^N18_([A-Z]{2})_([0-9]{4})_([0-9]{2})\\.rds$",
      nombre
    )
  )[[1]]
  
  uf <- partes[2]
  anio <- as.integer(partes[3])
  mes <- as.integer(partes[4])
  
  datos <- readRDS(archivos[i])
  
  # FONTE_ORC disponible desde marzo de 2025
  esperado <- nombres_base
  
  if (anio == 2025 && mes >= 3) {
    esperado <- c(esperado, "FONTE_ORC")
  }
  
  faltantes <- setdiff(
    esperado,
    names(datos)
  )
  
  inesperadas <- setdiff(
    names(datos),
    esperado
  )
  
  estado <- if (
    length(faltantes) == 0 &&
    length(inesperadas) == 0
  ) {
    "VALIDO"
  } else {
    "REVISAR"
  }
  
  auditoria[[i]] <- data.table(
    archivo = nombre,
    uf = uf,
    year = anio,
    month = mes,
    variables = ncol(datos),
    fonte_orc_esperada =
      anio == 2025 && mes >= 3,
    fonte_orc_presente =
      "FONTE_ORC" %in% names(datos),
    faltantes = paste(faltantes, collapse = ";"),
    inesperadas = paste(inesperadas, collapse = ";"),
    estado = estado
  )
  
  # 6. EXAMINAR VAL_TOT CERO
  
  if ("VAL_TOT" %in% names(datos)) {
    
    val_tot <- a_numero(datos$VAL_TOT)
    
    idx <- which(
      !is.na(val_tot) & val_tot == 0
    )
    
    if (length(idx) > 0) {
      
      campos <- intersect(
        c(
          "N_AIH", "IDENT",
          "DT_INTER", "DT_SAIDA",
          "DIAS_PERM", "QT_DIARIAS",
          "COBRANCA", "CAR_INT", "MORTE",
          "DIAG_PRINC",
          "CNES", "MUNIC_RES", "MUNIC_MOV",
          "PROC_SOLIC", "PROC_REA",
          "UTI_MES_TO", "UTI_INT_TO",
          "VAL_TOT",
          variables_costos,
          "source"
        ),
        names(datos)
      )
      
      tmp <- as.data.table(
        datos[idx, campos, drop = FALSE]
      )
      
      # Agregar procedencia del archivo
      tmp[, archivo := nombre]
      
      # Identificar componentes positivos y negativos
      componentes <- intersect(
        setdiff(variables_costos, "US_TOT"),
        names(tmp)
      )
      
      for (v in componentes) {
        set(
          tmp,
          j = v,
          value = a_numero(tmp[[v]])
        )
      }
      
      if (length(componentes) > 0) {
        
        tmp[, componentes_positivos := rowSums(
          as.matrix(.SD) > 0,
          na.rm = TRUE
        ), .SDcols = componentes]
        
        tmp[, componentes_negativos := rowSums(
          as.matrix(.SD) < 0,
          na.rm = TRUE
        ), .SDcols = componentes]
        
      } else {
        
        tmp[, componentes_positivos := NA_integer_]
        tmp[, componentes_negativos := NA_integer_]
        
      }
      
      if ("US_TOT" %in% names(tmp)) {
        tmp[, US_TOT := a_numero(US_TOT)]
      }
      
      casos_cero[[length(casos_cero) + 1]] <- tmp
      
    }
    
  }
  
  if (i %% 100 == 0) {
    cat("Archivos revisados:", i, "/", length(archivos), "\n")
  }
  
  rm(datos)
  
}

# 7. CONSOLIDAR RESULTADOS

auditoria <- rbindlist(auditoria)

casos_cero <- rbindlist(
  casos_cero,
  fill = TRUE
)

# 8. RESUMEN DE ESTRUCTURA

cat("\n========== ESTRUCTURA ==========\n")

print(
  auditoria[
    ,
    .(
      archivos = .N,
      validos = sum(estado == "VALIDO"),
      revisar = sum(estado == "REVISAR")
    )
  ]
)

cat("\nPOR AÑO:\n")

print(
  auditoria[
    ,
    .(
      archivos = .N,
      validos = sum(estado == "VALIDO")
    ),
    by = year
  ][order(year)]
)

# 9. GUARDAR RESULTADOS

fwrite(
  auditoria,
  "data/metadata/auditoria_esquemas_definitiva.csv"
)

fwrite(
  casos_cero,
  "data/metadata/registros_val_tot_cero_detalle.csv"
)

cat("\n========== COSTOS CERO ==========\n")

print(casos_cero)

cat("\n========== FINALIZADO ==========\n")
