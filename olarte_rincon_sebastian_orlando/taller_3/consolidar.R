
# ============================================================
# MINERIA DE DATOS - TALLER 3
# CONSOLIDACION Y CONTROL DE CALIDAD
# SIH-RD | N18 | BRASIL 2024-2025
# VERSION 3.0
# ============================================================

library(data.table)

# ============================================================
# 1. CONFIGURACION
# ============================================================

ruta_proyecto <- paste0(
  "C:/Users/sebas/Desktop/SEBASTIAN_OLARTE_REPO/",
  "olarte_rincon_sebastian_orlando/taller_3"
)

setwd(ruta_proyecto)

ruta_datos <- "data/processed/n18"
ruta_metadata <- "data/metadata"
ruta_salida <- "data/processed"

dir.create(ruta_metadata, recursive = TRUE, showWarnings = FALSE)
dir.create(ruta_salida, recursive = TRUE, showWarnings = FALSE)

cat("\n============================================\n")
cat("TALLER 3 - CONSOLIDACION NACIONAL N18\n")
cat("VERSION 3.0\n")
cat("============================================\n")


# ============================================================
# 2. BUSQUEDA AUTOMATICA DEL DICCIONARIO
# ============================================================

nombre_dic <- "diccionario_sih_rd.csv"

ruta_diccionario <- file.path(
  ruta_metadata,
  nombre_dic
)

candidatos <- c(
  ruta_diccionario,
  file.path(getwd(), nombre_dic),
  file.path(getwd(), "data", nombre_dic),
  file.path(path.expand("~"), "Downloads", nombre_dic),
  file.path(path.expand("~"), "Desktop", nombre_dic)
)

encontrados <- candidatos[file.exists(candidatos)]

if (length(encontrados) > 0) {
  
  ruta_origen <- encontrados[1]
  
} else {
  
  cat("\nNo se encontro el diccionario automaticamente.\n")
  cat("Selecciona diccionario_sih_rd.csv en la ventana.\n")
  
  if (!interactive()) {
    stop("Descarga el diccionario y ejecuta nuevamente.")
  }
  
  ruta_origen <- file.choose()
  
  if (!file.exists(ruta_origen)) {
    stop("No se selecciono un archivo valido.")
  }
  
  if (basename(ruta_origen) != nombre_dic) {
    stop("Selecciona el archivo diccionario_sih_rd.csv.")
  }
  
}

# Copiarlo a la carpeta definitiva si es necesario

if (
  normalizePath(ruta_origen, winslash = "/") !=
  normalizePath(ruta_diccionario, winslash = "/", mustWork = FALSE)
) {
  
  file.copy(
    ruta_origen,
    ruta_diccionario,
    overwrite = TRUE
  )
  
}

if (!file.exists(ruta_diccionario)) {
  stop("No fue posible guardar el diccionario.")
}

cat("\nDiccionario localizado correctamente.\n")


# ============================================================
# 3. FUNCION DE CORRECCION UTF-8
# ============================================================

texto_utf8_seguro <- function(x) {
  
  z <- as.character(x)
  
  invalidos <- which(
    !is.na(z) & !validUTF8(z)
  )
  
  if (length(invalidos) > 0) {
    
    z[invalidos] <- iconv(
      z[invalidos],
      from = "latin1",
      to = "UTF-8",
      sub = ""
    )
    
  }
  
  z
  
}


normalizar_textos <- function(datos) {
  
  columnas <- names(datos)[
    vapply(datos, is.character, logical(1))
  ]
  
  for (v in columnas) {
    
    set(
      datos,
      j = v,
      value = texto_utf8_seguro(datos[[v]])
    )
    
  }
  
  datos
  
}


# ============================================================
# 4. CARGAR Y VALIDAR DICCIONARIO
# ============================================================

diccionario <- fread(
  ruta_diccionario,
  encoding = "UTF-8"
)

diccionario <- normalizar_textos(diccionario)

columnas_dic <- c(
  "variable",
  "grupo",
  "descripcion",
  "tipo"
)

if (!all(columnas_dic %in% names(diccionario))) {
  stop("Estructura incorrecta del diccionario.")
}

if (nrow(diccionario) != 114) {
  stop("El diccionario debe contener 114 variables.")
}

if (anyDuplicated(diccionario$variable)) {
  stop("Hay variables duplicadas en el diccionario.")
}

variables_sih <- diccionario$variable

stopifnot(
  "VAL_TOT" %in% variables_sih,
  "FONTE_ORC" %in% variables_sih,
  "DIAGSEC1" %in% variables_sih,
  "DIAGSEC9" %in% variables_sih
)

cat("Variables del diccionario:", nrow(diccionario), "\n")


# ============================================================
# 5. IDENTIFICAR LOS 648 ARCHIVOS
# ============================================================

archivos <- list.files(
  ruta_datos,
  pattern = "^N18_[A-Z]{2}_20(24|25)_[0-9]{2}\\.rds$",
  full.names = TRUE
)

if (length(archivos) != 648) {
  
  stop(
    "Se esperaban 648 archivos. Encontrados: ",
    length(archivos)
  )
  
}

informacion_archivos <- rbindlist(
  lapply(archivos, function(f) {
    
    nombre <- basename(f)
    
    partes <- regmatches(
      nombre,
      regexec(
        "^N18_([A-Z]{2})_([0-9]{4})_([0-9]{2})\\.rds$",
        nombre
      )
    )[[1]]
    
    if (length(partes) != 4) {
      stop("Nombre de archivo incorrecto: ", nombre)
    }
    
    data.table(
      archivo = f,
      nombre = nombre,
      UF_ARCHIVO = partes[2],
      ANO_ARCHIVO = as.integer(partes[3]),
      MES_ARCHIVO = as.integer(partes[4])
    )
    
  })
)

setorder(
  informacion_archivos,
  ANO_ARCHIVO,
  MES_ARCHIVO,
  UF_ARCHIVO
)

if (anyDuplicated(informacion_archivos$nombre)) {
  stop("Archivos repetidos.")
}


# ============================================================
# 6. FUNCIONES DE CONVERSION
# ============================================================

a_numero <- function(x) {
  
  z <- trimws(texto_utf8_seguro(x))
  
  z[z == ""] <- NA_character_
  
  z <- gsub(",", ".", z, fixed = TRUE)
  
  suppressWarnings(as.numeric(z))
  
}


a_fecha <- function(x) {
  
  z <- trimws(texto_utf8_seguro(x))
  
  z[z == ""] <- NA_character_
  
  suppressWarnings(
    as.Date(z, format = "%Y%m%d")
  )
  
}


# ============================================================
# 7. CONSOLIDACION
# ============================================================

lista_datos <- vector(
  "list",
  nrow(informacion_archivos)
)

cat("\nINICIANDO CONSOLIDACION...\n")

for (i in seq_len(nrow(informacion_archivos))) {
  
  archivo <- informacion_archivos$archivo[i]
  
  uf <- informacion_archivos$UF_ARCHIVO[i]
  anio <- informacion_archivos$ANO_ARCHIVO[i]
  mes <- informacion_archivos$MES_ARCHIVO[i]
  
  datos <- readRDS(archivo)
  
  setDT(datos)
  
  # Validar esquema según periodo
  
  esperado <- variables_sih
  
  if (!(anio == 2025 && mes >= 3)) {
    esperado <- setdiff(esperado, "FONTE_ORC")
  }
  
  esperado_archivo <- c(esperado, "source")
  
  if (!setequal(names(datos), esperado_archivo)) {
    stop("Esquema incorrecto: ", basename(archivo))
  }
  
  datos <- normalizar_textos(datos)
  
  # Validar N18
  
  diagnostico <- toupper(
    gsub(
      "[^A-Z0-9]",
      "",
      datos$DIAG_PRINC
    )
  )
  
  if (
    any(
      is.na(diagnostico) |
      !startsWith(diagnostico, "N18")
    )
  ) {
    stop("Diagnostico diferente de N18: ", basename(archivo))
  }
  
  # Procedencia
  
  datos[
    ,
    `:=`(
      UF_ARCHIVO = uf,
      ANO_ARCHIVO = anio,
      MES_ARCHIVO = mes,
      ARCHIVO_RDS = basename(archivo)
    )
  ]
  
  lista_datos[[i]] <- datos
  
  if (i %% 50 == 0) {
    
    cat(
      "Procesados:",
      i,
      "/",
      length(archivos),
      "\n"
    )
    
    flush.console()
    
  }
  
  rm(datos)
  
}

base <- rbindlist(
  lista_datos,
  use.names = TRUE,
  fill = TRUE
)

rm(lista_datos)
gc()

setDT(base)

cat("\nRegistros consolidados:", nrow(base), "\n")


# ============================================================
# 8. VALIDAR MANIFIESTO
# ============================================================

ruta_manifest <- file.path(
  ruta_metadata,
  "manifest_n18.csv"
)

if (!file.exists(ruta_manifest)) {
  stop("No se encuentra el manifiesto de descarga.")
}

manifest <- fread(ruta_manifest)

manifest[, clave := paste(
  uf, year, month, sep = "|"
)]

manifest <- manifest[
  status %chin% c("OK", "RECUPERADO")
]

manifest <- manifest[
  !duplicated(clave, fromLast = TRUE)
]

conteo_base <- base[
  ,
  .(n_consolidado = .N),
  by = .(
    uf = UF_ARCHIVO,
    year = ANO_ARCHIVO,
    month = MES_ARCHIVO
  )
]

comparacion_manifest <- merge(
  manifest[
    ,
    .(uf, year, month, n_manifest = n_n18)
  ],
  conteo_base,
  by = c("uf", "year", "month"),
  all = TRUE
)

comparacion_manifest[
  ,
  diferencia := n_consolidado - n_manifest
]

if (
  nrow(comparacion_manifest) != 648 ||
  anyNA(comparacion_manifest$diferencia) ||
  any(comparacion_manifest$diferencia != 0)
) {
  stop("La base no coincide con el manifiesto.")
}

fwrite(
  comparacion_manifest,
  file.path(ruta_metadata, "comparacion_manifest.csv"),
  bom = TRUE
)

cat("Manifiesto validado correctamente.\n")


# ============================================================
# 9. VARIABLES NUMERICAS Y FECHAS
# ============================================================

tipo_normalizado <- tolower(diccionario$tipo)

variables_numericas <- diccionario$variable[
  tipo_normalizado %in% c("numérico", "numerico")
]

variables_fechas <- diccionario$variable[
  tipo_normalizado == "fecha"
]

for (v in variables_numericas) {
  
  set(
    base,
    j = paste0(v, "_NUM"),
    value = a_numero(base[[v]])
  )
  
}

for (v in variables_fechas) {
  
  set(
    base,
    j = paste0(v, "_DATE"),
    value = a_fecha(base[[v]])
  )
  
}


# ============================================================
# 10. EDAD EN AÑOS
# ============================================================

base[
  ,
  COD_IDADE_NUM := as.integer(a_numero(COD_IDADE))
]

base[
  ,
  IDADE_ANOS := fcase(
    COD_IDADE_NUM == 2, IDADE_NUM / 365.25,
    COD_IDADE_NUM == 3, IDADE_NUM / 12,
    COD_IDADE_NUM == 4, IDADE_NUM,
    default = NA_real_
  )
]

base[
  ,
  FLAG_IDADE_MAS_100 := fifelse(
    is.na(COD_IDADE_NUM),
    NA_integer_,
    as.integer(COD_IDADE_NUM == 5)
  )
]

base[
  ,
  FLAG_COD_IDADE_DESCONOCIDO := fifelse(
    is.na(COD_IDADE_NUM),
    NA_integer_,
    as.integer(!COD_IDADE_NUM %in% c(2, 3, 4, 5))
  )
]

base[
  ,
  GRUPO_EDAD := as.character(
    cut(
      IDADE_ANOS,
      breaks = c(
        -Inf, 1, 5, 12, 18, 30,
        45, 60, 75, 90, 100, Inf
      ),
      right = FALSE,
      labels = c(
        "<1", "1-4", "5-11", "12-17",
        "18-29", "30-44", "45-59",
        "60-74", "75-89", "90-99", "100+"
      )
    )
  )
]

base[
  COD_IDADE_NUM == 5,
  GRUPO_EDAD := ">100"
]

base[
  is.na(GRUPO_EDAD),
  GRUPO_EDAD := "Sin informacion"
]

base[
  ,
  FLAG_EDAD_INVALIDA := fifelse(
    is.na(IDADE_ANOS),
    NA_integer_,
    as.integer(IDADE_ANOS < 0 | IDADE_ANOS > 100)
  )
]


# ============================================================
# 11. FECHAS Y PERMANENCIA
# ============================================================

base[
  ,
  DIF_FECHAS_DIAS := as.integer(
    DT_SAIDA_DATE - DT_INTER_DATE
  )
]

base[
  ,
  DIAS_PERM_NUM := a_numero(DIAS_PERM)
]

base[
  ,
  DIF_PERM_FECHAS :=
    DIAS_PERM_NUM - DIF_FECHAS_DIAS
]

base[
  ,
  FLAG_DIF_PERMANENCIA := fifelse(
    is.na(DIF_PERM_FECHAS),
    NA_integer_,
    as.integer(abs(DIF_PERM_FECHAS) > 1)
  )
]

base[
  ,
  FLAG_SAIDA_ANTES_INTER := fifelse(
    is.na(DIF_FECHAS_DIAS),
    NA_integer_,
    as.integer(DIF_FECHAS_DIAS < 0)
  )
]

base[
  ,
  FLAG_DT_INTER_INVALIDA := as.integer(
    !is.na(DT_INTER) &
      trimws(DT_INTER) != "" &
      is.na(DT_INTER_DATE)
  )
]

base[
  ,
  FLAG_DT_SAIDA_INVALIDA := as.integer(
    !is.na(DT_SAIDA) &
      trimws(DT_SAIDA) != "" &
      is.na(DT_SAIDA_DATE)
  )
]

base[
  ,
  ANO_INTER := as.integer(format(DT_INTER_DATE, "%Y"))
]

base[
  ,
  MES_INTER := as.integer(format(DT_INTER_DATE, "%m"))
]

base[
  ,
  DIA_SEMANA_INTER := as.integer(
    format(DT_INTER_DATE, "%u")
  )
]


# ============================================================
# 12. REGION
# ============================================================

base[
  ,
  REGION := fcase(
    UF_ARCHIVO %chin% c(
      "AC", "AP", "AM", "PA", "RO", "RR", "TO"
    ), "Norte",
    
    UF_ARCHIVO %chin% c(
      "AL", "BA", "CE", "MA", "PB",
      "PE", "PI", "RN", "SE"
    ), "Nordeste",
    
    UF_ARCHIVO %chin% c(
      "DF", "GO", "MT", "MS"
    ), "Centro-Oeste",
    
    UF_ARCHIVO %chin% c(
      "ES", "MG", "RJ", "SP"
    ), "Sudeste",
    
    UF_ARCHIVO %chin% c(
      "PR", "RS", "SC"
    ), "Sul",
    
    default = NA_character_
  )
]


# ============================================================
# 13. INTERNACION FUERA DEL MUNICIPIO
# ============================================================

municipio_res <- trimws(base$MUNIC_RES)
municipio_hospital <- trimws(base$MUNIC_MOV)

base[
  ,
  INTERNACION_FUERA_MUNICIPIO := fifelse(
    is.na(municipio_res) |
      municipio_res == "" |
      is.na(municipio_hospital) |
      municipio_hospital == "",
    NA_integer_,
    as.integer(municipio_res != municipio_hospital)
  )
]


# ============================================================
# 14. CALIDAD DEL COSTO
# ============================================================

base[
  ,
  FLAG_VAL_TOT_CERO := fifelse(
    is.na(VAL_TOT_NUM),
    NA_integer_,
    as.integer(VAL_TOT_NUM == 0)
  )
]

base[
  ,
  FLAG_VAL_TOT_NEGATIVO := fifelse(
    is.na(VAL_TOT_NUM),
    NA_integer_,
    as.integer(VAL_TOT_NUM < 0)
  )
]

base[
  ,
  FLAG_VAL_TOT_FALTANTE := as.integer(
    is.na(VAL_TOT_NUM)
  )
]


# ============================================================
# 15. DUPLICADOS EXACTOS
# ============================================================

duplicados_exactos <- (
  duplicated(base, by = variables_sih) |
    duplicated(base, by = variables_sih, fromLast = TRUE)
)

base[
  ,
  FLAG_DUPLICADO_EXACTO := duplicados_exactos
]


# ============================================================
# 16. AIH REPETIDAS
# ============================================================

aih_valida <- !is.na(base$N_AIH) &
  nzchar(trimws(base$N_AIH))

aih_frecuencia <- base[
  aih_valida,
  .(N_REGISTROS_N_AIH = .N),
  by = N_AIH
]

base[
  aih_frecuencia,
  N_REGISTROS_N_AIH := i.N_REGISTROS_N_AIH,
  on = "N_AIH"
]

base[
  is.na(N_REGISTROS_N_AIH),
  N_REGISTROS_N_AIH := 1L
]

base[
  ,
  FLAG_N_AIH_REPETIDA :=
    as.integer(N_REGISTROS_N_AIH > 1)
]

aih_repetidas <- base[
  FLAG_N_AIH_REPETIDA == 1,
  .(
    registros = .N,
    archivos = uniqueN(ARCHIVO_RDS),
    estados = uniqueN(UF_ARCHIVO),
    meses = uniqueN(paste(ANO_ARCHIVO, MES_ARCHIVO)),
    tipos_AIH = paste(
      sort(unique(na.omit(IDENT))),
      collapse = ";"
    )
  ),
  by = N_AIH
]

detalle_aih <- base[
  FLAG_N_AIH_REPETIDA == 1,
  .(
    N_AIH,
    UF_ARCHIVO,
    ANO_ARCHIVO,
    MES_ARCHIVO,
    ARCHIVO_RDS,
    IDENT,
    DT_INTER,
    DT_SAIDA,
    DIAS_PERM,
    DIAG_PRINC,
    VAL_TOT,
    VAL_TOT_NUM
  )
]


# ============================================================
# 17. INVENTARIO DE VARIABLES
# ============================================================

variables_identificadoras <- c(
  "N_AIH", "CGC_HOSP", "CNPJ_MANT",
  "CNES", "CEP", "MUNIC_RES", "MUNIC_MOV",
  "SEQUENCIA", "REMESSA", "NUM_PROC",
  "CPF_AUT", "GESTOR_CPF", "INSC_PN",
  "UF_ZI", "SEQ_AIH5"
)

variables_monetarias <- unique(
  c(
    grep("^VAL_", variables_sih, value = TRUE),
    "US_TOT"
  )
)

variables_descontinuadas <- diccionario[
  grepl(
    "descontinuado",
    descripcion,
    ignore.case = TRUE
  ),
  variable
]

variables_tecnicas <- c(
  "source", "UF_ARCHIVO", "ANO_ARCHIVO",
  "MES_ARCHIVO", "ARCHIVO_RDS"
)

variables_inventario <- unique(
  c(variables_sih, variables_tecnicas)
)

inventario <- rbindlist(
  lapply(variables_inventario, function(v) {
    
    x <- base[[v]]
    
    z <- trimws(texto_utf8_seguro(x))
    
    faltantes <- is.na(x) | is.na(z) | z == ""
    
    faltantes[is.na(faltantes)] <- TRUE
    
    n_validos <- sum(!faltantes)
    
    valores <- z[!faltantes]
    
    n_unicos <- uniqueN(valores)
    
    faltantes_estructurales <- 0L
    
    if (v == "FONTE_ORC") {
      
      faltantes_estructurales <- sum(
        base$ANO_ARCHIVO < 2025 |
          (
            base$ANO_ARCHIVO == 2025 &
              base$MES_ARCHIVO < 3
          )
      )
      
    }
    
    data.table(
      variable = v,
      registros = length(x),
      faltantes = sum(faltantes),
      faltantes_estructurales = faltantes_estructurales,
      faltantes_no_esperados = max(
        0,
        sum(faltantes) - faltantes_estructurales
      ),
      porcentaje_faltantes = round(
        100 * mean(faltantes), 4
      ),
      porcentaje_faltantes_no_esperados = round(
        100 * max(
          0,
          sum(faltantes) - faltantes_estructurales
        ) / length(x),
        4
      ),
      valores_distintos = n_unicos,
      es_vacia = n_validos == 0,
      es_constante = n_validos > 0 && n_unicos == 1
    )
    
  })
)

inventario <- merge(
  diccionario,
  inventario,
  by = "variable",
  all = TRUE,
  sort = FALSE
)

inventario[
  ,
  es_identificador :=
    variable %chin% variables_identificadoras
]

inventario[
  ,
  es_proxy_monetario :=
    variable %chin% setdiff(
      variables_monetarias,
      "VAL_TOT"
    )
]

inventario[
  ,
  es_descontinuada :=
    variable %chin% variables_descontinuadas
]

inventario[
  ,
  clasificacion_inicial := fcase(
    
    variable == "VAL_TOT",
    "VARIABLE OBJETIVO",
    
    es_proxy_monetario,
    "POSIBLE PROXY - EXCLUIR INICIALMENTE",
    
    es_identificador,
    "IDENTIFICADOR - NO USAR DIRECTAMENTE",
    
    es_descontinuada,
    "CAMPO DESCONTINUADO - REVISAR",
    
    variable == "FONTE_ORC",
    "VARIABLE ADMINISTRATIVA - DISPONIBILIDAD PARCIAL",
    
    variable == "NASC",
    "DERIVAR EDAD - NO USAR DIRECTAMENTE",
    
    variable %chin% variables_tecnicas,
    "TRAZABILIDAD - NO USAR COMO PREDICTOR",
    
    es_vacia,
    "VARIABLE VACIA - REVISAR",
    
    es_constante,
    "VARIABLE CONSTANTE - REVISAR",
    
    default = "CANDIDATA - REQUIERE EVALUACION"
    
  )
]


# ============================================================
# 18. VARIABLES VACIAS Y CONSTANTES
# ============================================================

variables_vacias <- inventario[
  es_vacia == TRUE
]

variables_constantes <- inventario[
  es_constante == TRUE
]

faltantes <- inventario[
  order(-porcentaje_faltantes)
]


# ============================================================
# 19. RESUMEN DE DUPLICADOS
# ============================================================

resumen_duplicados <- data.table(
  
  indicador = c(
    "Registros totales",
    "Registros con N_AIH repetida",
    "N_AIH diferentes repetidas",
    "Registros duplicados exactamente"
  ),
  
  cantidad = c(
    nrow(base),
    sum(base$FLAG_N_AIH_REPETIDA),
    nrow(aih_repetidas),
    sum(base$FLAG_DUPLICADO_EXACTO)
  )
  
)


# ============================================================
# 20. RESUMEN DE FECHAS
# ============================================================

resumen_fechas <- data.table(
  
  indicador = c(
    "DT_INTER faltante",
    "DT_INTER invalida",
    "DT_SAIDA faltante",
    "DT_SAIDA invalida",
    "Salida anterior al ingreso",
    "Diferencia permanencia superior a un dia"
  ),
  
  cantidad = c(
    sum(is.na(base$DT_INTER_DATE)),
    sum(base$FLAG_DT_INTER_INVALIDA, na.rm = TRUE),
    sum(is.na(base$DT_SAIDA_DATE)),
    sum(base$FLAG_DT_SAIDA_INVALIDA, na.rm = TRUE),
    sum(base$FLAG_SAIDA_ANTES_INTER == 1, na.rm = TRUE),
    sum(base$FLAG_DIF_PERMANENCIA == 1, na.rm = TRUE)
  )
  
)


# ============================================================
# 21. RESUMEN DE EDADES
# ============================================================

resumen_edades <- data.table(
  
  indicador = c(
    "Edad en años faltante",
    "Edad superior a 100",
    "Edad invalida",
    "Codigo de edad desconocido"
  ),
  
  cantidad = c(
    sum(is.na(base$IDADE_ANOS)),
    sum(base$FLAG_IDADE_MAS_100 == 1, na.rm = TRUE),
    sum(base$FLAG_EDAD_INVALIDA == 1, na.rm = TRUE),
    sum(
      base$FLAG_COD_IDADE_DESCONOCIDO == 1,
      na.rm = TRUE
    )
  )
  
)


# ============================================================
# 22. RESUMEN DE COSTOS
# ============================================================

valores_validos <- base$VAL_TOT_NUM[
  is.finite(base$VAL_TOT_NUM)
]

if (length(valores_validos) == 0) {
  stop("No hay valores validos de VAL_TOT.")
}

resumen_costo <- data.table(
  
  registros = nrow(base),
  
  faltantes = sum(is.na(base$VAL_TOT_NUM)),
  
  ceros = sum(base$VAL_TOT_NUM == 0, na.rm = TRUE),
  
  negativos = sum(base$VAL_TOT_NUM < 0, na.rm = TRUE),
  
  minimo = min(valores_validos),
  
  media = mean(valores_validos),
  
  mediana = median(valores_validos),
  
  q75 = as.numeric(quantile(valores_validos, 0.75)),
  
  q95 = as.numeric(quantile(valores_validos, 0.95)),
  
  q99 = as.numeric(quantile(valores_validos, 0.99)),
  
  maximo = max(valores_validos),
  
  desviacion = sd(valores_validos)
  
)


# ============================================================
# 23. RESUMEN POR ESTADO Y MES
# ============================================================

resumen_estado_mes <- base[
  ,
  .(
    internaciones = .N,
    costo_total = sum(VAL_TOT_NUM, na.rm = TRUE),
    costo_medio = mean(VAL_TOT_NUM, na.rm = TRUE),
    costo_mediano = median(VAL_TOT_NUM, na.rm = TRUE)
  ),
  by = .(
    ANO_ARCHIVO,
    MES_ARCHIVO,
    UF_ARCHIVO,
    REGION
  )
]

setorder(
  resumen_estado_mes,
  ANO_ARCHIVO,
  MES_ARCHIVO,
  UF_ARCHIVO
)


# ============================================================
# 24. GUARDAR BASE
# ============================================================

ruta_base <- file.path(
  ruta_salida,
  "base_nacional_n18.rds"
)

saveRDS(
  base,
  ruta_base,
  compress = "gzip"
)


# ============================================================
# 25. GUARDAR INFORMES
# ============================================================

informes <- list(
  
  inventario_variables = inventario,
  
  faltantes_variables = faltantes,
  
  variables_vacias = variables_vacias,
  
  variables_constantes = variables_constantes,
  
  aih_repetidas = aih_repetidas,
  
  detalle_aih_repetidas = detalle_aih,
  
  resumen_duplicados = resumen_duplicados,
  
  resumen_fechas = resumen_fechas,
  
  resumen_edades = resumen_edades,
  
  resumen_estado_mes = resumen_estado_mes,
  
  resumen_inicial_costos = resumen_costo
  
)

for (nombre in names(informes)) {
  
  fwrite(
    informes[[nombre]],
    file.path(
      ruta_metadata,
      paste0(nombre, ".csv")
    ),
    bom = TRUE
  )
  
}


# ============================================================
# 26. INFORME FINAL
# ============================================================

cat("\n============================================\n")
cat("CONSOLIDACION COMPLETADA\n")
cat("============================================\n")

cat("Archivos:", length(archivos), "\n")

cat("Registros:", nrow(base), "\n")

cat("Variables SIH:", length(variables_sih), "\n")

cat("Columnas finales:", ncol(base), "\n")

cat("N_AIH repetidas:", nrow(aih_repetidas), "\n")

cat(
  "Duplicados exactos:",
  sum(base$FLAG_DUPLICADO_EXACTO),
  "\n"
)

cat("Variables vacias:", nrow(variables_vacias), "\n")

cat("Variables constantes:", nrow(variables_constantes), "\n")

cat("\nRESUMEN DE COSTOS:\n")
print(resumen_costo)

cat("\nRESUMEN DE FECHAS:\n")
print(resumen_fechas)

cat("\nRESUMEN DE EDADES:\n")
print(resumen_edades)

cat("\nBASE GENERADA:\n")
cat(ruta_base, "\n")

cat("\nINFORMES GENERADOS:\n")
cat(ruta_metadata, "\n")

cat("\n============================================\n")
