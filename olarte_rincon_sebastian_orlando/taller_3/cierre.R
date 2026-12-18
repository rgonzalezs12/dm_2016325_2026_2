
# ============================================================
# TALLER 3 - SCRIPT 08
# AUDITORIA DE AIH Y CIERRE DE INTERNACIONES
# ============================================================

library(data.table)

# 1. CARGAR BASE ---------------------------------------------

ruta <- "data/processed/base_nacional_n18.rds"

if (!file.exists(ruta)) {
  stop("No se encuentra la base nacional N18.")
}

base <- readRDS(ruta)
setDT(base)

# 2. FUNCIONES -----------------------------------------------

a_numero <- function(x) {
  suppressWarnings(
    as.numeric(
      gsub(",", ".", trimws(as.character(x)))
    )
  )
}

fecha_sih <- function(x) {
  
  if (inherits(x, "Date")) {
    return(as.Date(x))
  }
  
  z <- gsub(
    "[^0-9]",
    "",
    trimws(as.character(x))
  )
  
  z[nchar(z) != 8] <- NA_character_
  
  as.Date(z, format = "%Y%m%d")
}

codigo2 <- function(x) {
  
  z <- trimws(as.character(x))
  z[z == ""] <- NA_character_
  
  n <- suppressWarnings(as.integer(z))
  
  ok <- !is.na(n)
  
  z[ok] <- sprintf("%02d", n[ok])
  
  z
}

# 3. NORMALIZAR VARIABLES ------------------------------------

base[, ID_AIH_AUD := trimws(as.character(N_AIH))]

base[, IDENT_AUD := trimws(as.character(IDENT))]

base[, COBRANCA_AUD := codigo2(COBRANCA)]

base[, DT_INTER_AUD := fecha_sih(DT_INTER)]

base[, DT_SAIDA_AUD := fecha_sih(DT_SAIDA)]

base[, DIAS_PERM_AUD := a_numero(DIAS_PERM)]

base[, VAL_TOT_AUD := if (
  "VAL_TOT_NUM" %in% names(base)
) {
  a_numero(VAL_TOT_NUM)
} else {
  a_numero(VAL_TOT)
}]

# 4. DISTRIBUCION DE IDENT ----------------------------------

cat("\n========== TIPOS DE AIH ==========\n")

tabla_ident <- base[
  ,
  .(
    registros = .N,
    AIH_unicas = uniqueN(ID_AIH_AUD),
    costo_total = sum(VAL_TOT_AUD, na.rm = TRUE)
  ),
  by = IDENT_AUD
][order(IDENT_AUD)]

print(tabla_ident)

# 5. DISTRIBUCION DE COBRANCA -------------------------------

cat("\n========== CODIGOS COBRANCA ==========\n")

tabla_cobranca <- base[
  ,
  .(
    registros = .N,
    AIH_unicas = uniqueN(ID_AIH_AUD)
  ),
  by = COBRANCA_AUD
][order(COBRANCA_AUD)]

print(tabla_cobranca)

# 6. CRUCE IDENT Y COBRANCA ----------------------------------

cat("\n========== IDENT X COBRANCA ==========\n")

tabla_cruzada <- base[
  ,
  .(registros = .N),
  by = .(IDENT_AUD, COBRANCA_AUD)
][order(IDENT_AUD, COBRANCA_AUD)]

print(tabla_cruzada)

# 7. CONSOLIDAR INFORMACION POR NUMERO DE AIH ---------------

por_aih <- base[
  !is.na(ID_AIH_AUD) & ID_AIH_AUD != "",
  
  {
    
    ord <- order(
      DT_SAIDA_AUD,
      na.last = TRUE
    )
    
    .(
      registros = .N,
      
      tipos_IDENT = paste(
        sort(unique(na.omit(IDENT_AUD))),
        collapse = "/"
      ),
      
      COBRANCA_ultima =
        COBRANCA_AUD[ord[.N]],
      
      secuencia_COBRANCA = paste(
        COBRANCA_AUD[ord],
        collapse = " -> "
      ),
      
      fecha_ingreso = min(
        DT_INTER_AUD,
        na.rm = TRUE
      ),
      
      fecha_salida_final = max(
        DT_SAIDA_AUD,
        na.rm = TRUE
      ),
      
      dias_acumulados = sum(
        DIAS_PERM_AUD,
        na.rm = TRUE
      ),
      
      costo_acumulado = sum(
        VAL_TOT_AUD,
        na.rm = TRUE
      ),
      
      diagnosticos = paste(
        sort(unique(na.omit(as.character(DIAG_PRINC)))),
        collapse = "/"
      ),
      
      hospitales = uniqueN(CNES)
    )
    
  },
  by = ID_AIH_AUD
]

# 8. IDENTIFICAR AIH REPETIDAS -------------------------------

repetidas <- por_aih[
  registros > 1
]

cat("\n========== AIH REPETIDAS ==========\n")

print(repetidas)

# 9. IDENTIFICAR AIH DE LARGA PERMANENCIA --------------------

aih5 <- por_aih[
  grepl("(^|/)5($|/)", tipos_IDENT)
]

cat("\n========== AIH TIPO 5 ==========\n")

cat("AIH involucradas:", nrow(aih5), "\n")

print(
  aih5[
    ,
    .(
      ID_AIH_AUD,
      registros,
      tipos_IDENT,
      COBRANCA_ultima,
      fecha_ingreso,
      fecha_salida_final,
      dias_acumulados,
      costo_acumulado
    )
  ]
)

# 10. IDENTIFICAR REGISTROS DE PERMANENCIA -------------------

codigos_permanencia <- sprintf(
  "%02d",
  21:28
)

permanencia <- por_aih[
  COBRANCA_ultima %chin% codigos_permanencia
]

cat("\n========== INTERNACIONES EN PERMANENCIA ==========\n")

cat("AIH involucradas:", nrow(permanencia), "\n")

print(
  permanencia[
    ,
    .(
      ID_AIH_AUD,
      registros,
      tipos_IDENT,
      COBRANCA_ultima,
      fecha_ingreso,
      fecha_salida_final,
      costo_acumulado
    )
  ]
)

# 11. COSTOS CERO --------------------------------------------

cat("\n========== COSTOS CERO ==========\n")

print(
  base[
    VAL_TOT_AUD == 0,
    .(
      N_AIH,
      IDENT_AUD,
      COBRANCA_AUD,
      DT_INTER_AUD,
      DT_SAIDA_AUD,
      VAL_TOT_AUD
    )
  ]
)

# 12. GUARDAR RESULTADOS -------------------------------------

dir.create(
  "data/metadata",
  recursive = TRUE,
  showWarnings = FALSE
)

fwrite(
  tabla_ident,
  "data/metadata/08_resumen_ident.csv",
  bom = TRUE
)

fwrite(
  tabla_cobranca,
  "data/metadata/08_resumen_cobranca.csv",
  bom = TRUE
)

fwrite(
  tabla_cruzada,
  "data/metadata/08_ident_cobranca.csv",
  bom = TRUE
)

fwrite(
  repetidas,
  "data/metadata/08_aih_repetidas.csv",
  bom = TRUE
)

fwrite(
  aih5,
  "data/metadata/08_aih_tipo5.csv",
  bom = TRUE
)

fwrite(
  permanencia,
  "data/metadata/08_aih_permanencia.csv",
  bom = TRUE
)

cat("\n============================================\n")
cat("SCRIPT 08 FINALIZADO\n")
cat("============================================\n")
cat("Registros originales:", nrow(base), "\n")
cat("AIH unicas:", uniqueN(base$ID_AIH_AUD), "\n")
cat("AIH repetidas:", nrow(repetidas), "\n")
cat("AIH tipo 5:", nrow(aih5), "\n")
cat("AIH en permanencia:", nrow(permanencia), "\n")
cat("La base original no fue modificada.\n")







cat("\n========== DISTRIBUCION IDENT ==========\n")

print(tabla_ident)

cat("\n========== DISTRIBUCION COBRANCA ==========\n")

print(tabla_cobranca)

cat("\n========== CRUCE IDENT Y COBRANCA ==========\n")

print(tabla_cruzada)

cat("\n========== IDENT 3 Y 5 ==========\n")

print(
  base[
    IDENT_AUD %chin% c("3", "5"),
    .(
      registros = .N,
      AIH_unicas = uniqueN(ID_AIH_AUD)
    ),
    by = IDENT_AUD
  ]
)

cat("\n========== PERMANENCIA POR CODIGO ==========\n")

print(
  permanencia[
    ,
    .(
      AIH = .N,
      registros = sum(registros),
      costo = sum(costo_acumulado, na.rm = TRUE)
    ),
    by = COBRANCA_ultima
  ][order(COBRANCA_ultima)]
)

