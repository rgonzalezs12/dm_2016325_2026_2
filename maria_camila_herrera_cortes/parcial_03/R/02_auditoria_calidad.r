# ==============================================================================
# FASE 2 (Parte A): Auditoría de calidad de datos SIH-RD (EPOC J44)
# Autor: María Camila Herrera Cortés
# Objetivo: Auditar columnas (vacías, constantes, casi constantes, posibles
#           identificadores), edad (IDADE + COD_IDADE), coherencia de fechas
#           (DT_INTER, DT_SAIDA, DIAS_PERM), duplicados de N_AIH (SQL con CTE y
#           funciones de ventana) y distribución de VAL_TOT.
#
# Mejoras respecto a la versión anterior:
#   - bigint = "numeric": evita enteros de 64 bits (integer64) en los conteos.
#   - Nombres de columna entre comillas y union_by_name = TRUE en la vista.
#   - Verifica que existan las columnas requeridas y que el diccionario tenga
#     la columna esperada, en vez de fallar a mitad del script.
#   - Auditoría de columnas por bucle (más legible) e incluye valor modal,
#     "casi constantes" y "posibles identificadores".
#   - Fechas: distribución de la diferencia (DIAS_PERM - días calculados) en vez
#     de una tolerancia fija de 1 día, y rangos de DT_INTER / DT_SAIDA por año.
#   - Duplicados de N_AIH: excluye N_AIH vacíos, clasifica los grupos repetidos
#     (idénticos / distinto IDENT / distinta competencia / distinto valor) y
#     deja lista la vista sih_dedup con la regla propuesta (a decidir).
#   - VAL_TOT: separa vacíos de no convertibles, mide la concentración del costo
#     (importante para WAPE) y lista los registros más caros.
#   - Cada resultado se guarda en outputs/auditoria/ para el informe.
# ==============================================================================

library(duckdb)
library(DBI)
library(dplyr)
library(stringr)
library(readr)
library(tibble)

dir_aud <- "outputs/auditoria"
dir.create(dir_aud, recursive = TRUE, showWarnings = FALSE)

guardar <- function(df, nombre) write_csv(df, file.path(dir_aud, nombre))
consulta <- function(sql) dbGetQuery(con, sql)

# ------------------------------------------------------------------------------
# 1. Reparación de codificación Latin-1/CP1252 -> UTF-8 y vista en DuckDB
#    (DATASUS entrega textos en CP1252; DuckDB exige UTF-8 estricto)
# ------------------------------------------------------------------------------
library(arrow)

dir.create("data/interim", recursive = TRUE, showWarnings = FALSE)
archivo_utf8 <- "data/interim/sih_j44_utf8.parquet"

if (!file.exists(archivo_utf8)) {
  message("Normalizando codificación a UTF-8 en un único Parquet consolidado...")
  ds_raw <- open_dataset("data/raw_parquet", unify_schemas = TRUE)
  df_tmp <- collect(ds_raw) %>%
    mutate(across(
      where(is.character),
      ~ iconv(.x, from = "WINDOWS-1252", to = "UTF-8", sub = "")
    ))
  write_parquet(df_tmp, archivo_utf8)
  rm(df_tmp, ds_raw)
  gc(verbose = FALSE)
}

con <- dbConnect(duckdb::duckdb(), bigint = "numeric")

dbExecute(con, sprintf("
  CREATE OR REPLACE VIEW sih_raw AS
  SELECT * FROM read_parquet('%s')
", archivo_utf8))

cols_raw <- dbListFields(con, "sih_raw")
n_total <- consulta("SELECT COUNT(*) AS n FROM sih_raw")$n
cat("Total de registros:", n_total, "| Columnas:", length(cols_raw), "\n\n")

# ------------------------------------------------------------------------------
# 2. Diccionario de variables (verifica el nombre de las columnas del CSV)
# ------------------------------------------------------------------------------
stopifnot(file.exists("diccionario_sih_rd.csv"))
diccionario <- read_csv("diccionario_sih_rd.csv", show_col_types = FALSE)
cat("Columnas del diccionario:", paste(names(diccionario), collapse = ", "), "\n")

col_var <- intersect(c("variable", "variavel", "nombre", "nome", "campo", "name"),
                     tolower(names(diccionario)))[1]
if (is.na(col_var)) {
  stop("No encuentro la columna con el nombre de la variable en el diccionario. ",
       "Renómbrala a 'variable' (columnas disponibles arriba).")
}
names(diccionario)[tolower(names(diccionario)) == col_var] <- "variable"
diccionario <- diccionario %>%
  mutate(variable = toupper(str_trim(variable))) %>%
  distinct(variable, .keep_all = TRUE)

# ------------------------------------------------------------------------------
# 3. Auditoría de columnas: faltantes, vacías, constantes, identificadores
#    (se considera faltante el valor NULL, '' o solo espacios)
# ------------------------------------------------------------------------------
auditar_columna <- function(col) {
  sql <- sprintf(r"---(
    WITH v AS (
      SELECT NULLIF(TRIM("%1$s"::VARCHAR), '') AS x FROM sih_raw
    ),
    f AS (
      SELECT x, COUNT(*) AS n FROM v WHERE x IS NOT NULL GROUP BY x
    )
    SELECT
      (SELECT COUNT(x) FROM v)                          AS n_validos,
      (SELECT COUNT(*) FROM f)                          AS n_distintos,
      (SELECT x FROM f ORDER BY n DESC, x LIMIT 1)      AS valor_modal,
      (SELECT MAX(n) FROM f)                            AS n_modal
  )---", col)
  r <- consulta(sql)
  tibble(variable = col, n_validos = r$n_validos, n_distintos = r$n_distintos,
         valor_modal = as.character(r$valor_modal), n_modal = r$n_modal)
}

auditoria_columnas <- bind_rows(lapply(cols_raw, auditar_columna)) %>%
  mutate(
    pct_faltante = round(100 * (1 - n_validos / n_total), 2),
    pct_modal_total = round(100 * coalesce(n_modal, 0) / n_total, 2),
    estado_columna = case_when(
      n_validos == 0 ~ "100% VACIA",
      n_distintos == 1 & n_validos == n_total ~ "CONSTANTE (1 valor, sin NA)",
      n_distintos == 1 ~ "CONSTANTE (1 valor + NA)",
      pct_faltante > 95 ~ "CASI VACIA (>95% NA)",
      pct_modal_total >= 99 ~ "CASI CONSTANTE (>=99% un valor)",
      TRUE ~ "CON INFORMACION"
    ),
    posible_identificador = n_validos > 0 & n_distintos / n_validos > 0.9
  ) %>%
  left_join(diccionario, by = "variable")

guardar(auditoria_columnas, "01_auditoria_columnas.csv")

cat("\n=== 3. ESTADO DE LAS COLUMNAS ===\n")
print(table(auditoria_columnas$estado_columna))

cols_desc <- intersect(c("grupo", "descripcion", "descricao", "description"), names(auditoria_columnas))

cat("\n--- Vacías, constantes o casi constantes ---\n")
print(auditoria_columnas %>%
        filter(estado_columna != "CON INFORMACION", estado_columna != "CASI VACIA (>95% NA)") %>%
        select(variable, estado_columna, valor_modal, all_of(cols_desc)), n = 100)

cat("\n--- Casi vacías (>95% faltantes) y con >50% faltantes ---\n")
print(auditoria_columnas %>%
        filter(pct_faltante > 50, estado_columna != "100% VACIA") %>%
        arrange(desc(pct_faltante)) %>%
        select(variable, pct_faltante, n_distintos, all_of(cols_desc)), n = 100)

cat("\n--- Posibles identificadores (>90% de valores distintos) ---\n")
print(auditoria_columnas %>%
        filter(posible_identificador) %>%
        select(variable, n_distintos, all_of(cols_desc)), n = 50)

# ------------------------------------------------------------------------------
# 4. Edad (COD_IDADE e IDADE)
#    OJO: confirma el significado de cada COD_IDADE en tu diccionario antes de
#    convertir. Abajo se asume 1 = horas, 2 = días, 3 = meses, 4 = años; el
#    código 5 (y cualquier otro) queda como NA para revisarlo a mano.
# ------------------------------------------------------------------------------
cat("\n=== 4. AUDITORÍA DE EDAD ===\n")
aud_edad <- consulta(r"---(
  WITH e AS (
    SELECT NULLIF(TRIM(COD_IDADE), '') AS cod,
           TRY_CAST(NULLIF(TRIM(IDADE), '') AS DOUBLE) AS idade
    FROM sih_raw
  )
  SELECT cod AS COD_IDADE,
         COUNT(*)                          AS n,
         COUNT(idade)                      AS n_idade_valida,
         MIN(idade)                        AS min_idade,
         QUANTILE_CONT(idade, 0.5)         AS mediana_idade,
         MAX(idade)                        AS max_idade
  FROM e
  GROUP BY 1
  ORDER BY 1
)---")
print(aud_edad)
guardar(aud_edad, "02_edad_por_cod_idade.csv")

aud_edad_anios <- consulta(r"---(
  WITH e AS (
    SELECT NULLIF(TRIM(COD_IDADE), '') AS cod,
           TRY_CAST(NULLIF(TRIM(IDADE), '') AS DOUBLE) AS idade
    FROM sih_raw
  ),
  a AS (
    SELECT CASE cod
             WHEN '4' THEN idade
             WHEN '3' THEN idade / 12.0
             WHEN '2' THEN idade / 365.25
             WHEN '1' THEN idade / 8766.0
           END AS edad_anios
    FROM e
  )
  SELECT CASE
           WHEN edad_anios IS NULL THEN 'NA / código a revisar'
           WHEN edad_anios < 1   THEN '< 1'
           WHEN edad_anios < 18  THEN '1-17'
           WHEN edad_anios < 40  THEN '18-39'
           WHEN edad_anios < 60  THEN '40-59'
           WHEN edad_anios < 80  THEN '60-79'
           WHEN edad_anios <= 110 THEN '80-110'
           ELSE '> 110 (implausible)'
         END AS grupo_edad,
         COUNT(*) AS n
  FROM a
  GROUP BY 1
  ORDER BY MIN(COALESCE(edad_anios, -1))
)---")
cat("\nEdad en años (conversión tentativa) por grupos:\n")
print(aud_edad_anios)
guardar(aud_edad_anios, "03_edad_en_anios_grupos.csv")

# ------------------------------------------------------------------------------
# 5. Fechas y estadía (DT_INTER, DT_SAIDA, DIAS_PERM)
# ------------------------------------------------------------------------------
cat("\n=== 5. AUDITORÍA DE FECHAS Y DIAS_PERM ===\n")
aud_fechas <- consulta(r"---(
  WITH b AS (
    SELECT TRY_STRPTIME(NULLIF(TRIM(DT_INTER), ''), '%Y%m%d') AS f_inter,
           TRY_STRPTIME(NULLIF(TRIM(DT_SAIDA), ''), '%Y%m%d') AS f_saida,
           TRY_CAST(NULLIF(TRIM(DIAS_PERM), '') AS INTEGER)   AS dias_perm
    FROM sih_raw
  )
  SELECT
    COUNT(*)                                                     AS total,
    SUM(CASE WHEN f_inter IS NULL OR f_saida IS NULL THEN 1 ELSE 0 END) AS fechas_invalidas,
    SUM(CASE WHEN dias_perm IS NULL THEN 1 ELSE 0 END)           AS dias_perm_nulos,
    SUM(CASE WHEN f_saida < f_inter THEN 1 ELSE 0 END)           AS salida_menor_ingreso,
    SUM(CASE WHEN dias_perm < 0 THEN 1 ELSE 0 END)               AS dias_perm_negativos,
    MIN(f_inter) AS min_dt_inter, MAX(f_inter) AS max_dt_inter,
    MIN(f_saida) AS min_dt_saida, MAX(f_saida) AS max_dt_saida
  FROM b
)---")
print(aud_fechas)
guardar(aud_fechas, "04_fechas_resumen.csv")

# Cómo se relaciona DIAS_PERM con (DT_SAIDA - DT_INTER)
aud_dif <- consulta(r"---(
  WITH b AS (
    SELECT TRY_STRPTIME(NULLIF(TRIM(DT_INTER), ''), '%Y%m%d') AS f_inter,
           TRY_STRPTIME(NULLIF(TRIM(DT_SAIDA), ''), '%Y%m%d') AS f_saida,
           TRY_CAST(NULLIF(TRIM(DIAS_PERM), '') AS INTEGER)   AS dias_perm
    FROM sih_raw
  )
  SELECT dias_perm - DATE_DIFF('day', f_inter, f_saida) AS dif_diasperm_vs_fechas,
         COUNT(*) AS n,
         ROUND(100.0 * COUNT(*) / SUM(COUNT(*)) OVER (), 2) AS pct
  FROM b
  WHERE f_inter IS NOT NULL AND f_saida IS NOT NULL AND dias_perm IS NOT NULL
  GROUP BY 1
  ORDER BY n DESC
  LIMIT 15
)---")
cat("\nDIFERENCIA DIAS_PERM - (DT_SAIDA - DT_INTER), primeros 15 valores:\n")
print(aud_dif)
guardar(aud_dif, "05_fechas_dif_dias_perm.csv")

# Años de ingreso y salida (un ingreso en 2023 con salida en 2024 es legítimo)
aud_anios_fechas <- consulta(r"---(
  WITH b AS (
    SELECT YEAR(TRY_STRPTIME(NULLIF(TRIM(DT_INTER), ''), '%Y%m%d')) AS anio_inter,
           YEAR(TRY_STRPTIME(NULLIF(TRIM(DT_SAIDA), ''), '%Y%m%d')) AS anio_saida
    FROM sih_raw
  )
  SELECT anio_inter, anio_saida, COUNT(*) AS n
  FROM b GROUP BY 1, 2 ORDER BY 1, 2
)---")
cat("\nAño de ingreso x año de salida:\n")
print(aud_anios_fechas, n = 40)
guardar(aud_anios_fechas, "06_fechas_anio_ingreso_salida.csv")

# ------------------------------------------------------------------------------
# 6. N_AIH repetidos (SQL: CTE + funciones de ventana)
# ------------------------------------------------------------------------------
cat("\n=== 6. AUDITORÍA DE N_AIH REPETIDOS ===\n")
resumen_aih <- consulta(r"---(
  SELECT
    COUNT(*)                                          AS total_filas,
    SUM(CASE WHEN NULLIF(TRIM(N_AIH), '') IS NULL THEN 1 ELSE 0 END) AS n_aih_vacios,
    COUNT(DISTINCT NULLIF(TRIM(N_AIH), ''))           AS n_aih_distintos,
    COUNT(NULLIF(TRIM(N_AIH), '')) - COUNT(DISTINCT NULLIF(TRIM(N_AIH), '')) AS filas_excedentes
  FROM sih_raw
)---")
print(resumen_aih)
guardar(resumen_aih, "07_naih_resumen.csv")

# Patrón de los grupos repetidos: ¿son copias idénticas o registros distintos?
aud_naih <- consulta(r"---(
  WITH base AS (
    SELECT NULLIF(TRIM(N_AIH), '')                         AS n_aih,
           TRIM(IDENT)                                     AS ident,
           TRY_CAST(TRIM(ANO_CMPT) AS INTEGER) * 100
             + TRY_CAST(TRIM(MES_CMPT) AS INTEGER)         AS cmpt,
           TRIM(DT_INTER)                                  AS dt_inter,
           TRIM(DT_SAIDA)                                  AS dt_saida,
           TRIM(CNES)                                      AS cnes,
           TRIM(PROC_REA)                                  AS proc_rea,
           TRY_CAST(TRIM(VAL_TOT) AS DOUBLE)               AS val_tot
    FROM sih_raw
  ),
  g AS (
    SELECT n_aih,
           COUNT(*)                   AS veces,
           COUNT(DISTINCT ident)      AS n_ident,
           COUNT(DISTINCT cmpt)       AS n_cmpt,
           COUNT(DISTINCT dt_inter)   AS n_inter,
           COUNT(DISTINCT dt_saida)   AS n_saida,
           COUNT(DISTINCT cnes)       AS n_cnes,
           COUNT(DISTINCT proc_rea)   AS n_proc,
           COUNT(DISTINCT val_tot)    AS n_val
    FROM base
    WHERE n_aih IS NOT NULL
    GROUP BY n_aih
    HAVING COUNT(*) > 1
  )
  SELECT veces,
         COUNT(*)                                            AS n_aih_repetidos,
         SUM(veces)                                          AS n_filas,
         SUM(CASE WHEN n_inter = 1 AND n_saida = 1 AND n_cnes = 1
                   AND n_proc = 1 AND n_val = 1 THEN 1 ELSE 0 END) AS grupos_identicos,
         SUM(CASE WHEN n_ident > 1 THEN 1 ELSE 0 END)        AS grupos_distinto_ident,
         SUM(CASE WHEN n_cmpt  > 1 THEN 1 ELSE 0 END)        AS grupos_distinta_competencia,
         SUM(CASE WHEN n_cnes  > 1 THEN 1 ELSE 0 END)        AS grupos_distinto_hospital,
         SUM(CASE WHEN n_val   > 1 THEN 1 ELSE 0 END)        AS grupos_distinto_valor
  FROM g
  GROUP BY veces
  ORDER BY veces
)---")
cat("\nPatrones de los grupos con N_AIH repetido:\n")
print(aud_naih)
guardar(aud_naih, "08_naih_patrones.csv")

# Regla PROPUESTA (decide tras ver los patrones de arriba): conservar el registro
# de competencia más reciente; los N_AIH vacíos se conservan sin colapsar.
dbExecute(con, r"---(
  CREATE OR REPLACE VIEW sih_dedup AS
  SELECT * EXCLUDE (rn) FROM (
    SELECT *,
           ROW_NUMBER() OVER (
             PARTITION BY NULLIF(TRIM(N_AIH), '')
             ORDER BY TRY_CAST(TRIM(ANO_CMPT) AS INTEGER) DESC,
                      TRY_CAST(TRIM(MES_CMPT) AS INTEGER) DESC,
                      TRY_STRPTIME(NULLIF(TRIM(DT_SAIDA), ''), '%Y%m%d') DESC NULLS LAST
           ) AS rn
    FROM sih_raw
    WHERE NULLIF(TRIM(N_AIH), '') IS NOT NULL
  ) WHERE rn = 1
  UNION ALL BY NAME
  SELECT * FROM sih_raw WHERE NULLIF(TRIM(N_AIH), '') IS NULL
)---")
n_dedup <- consulta("SELECT COUNT(*) AS n FROM sih_dedup")$n
cat("\nFilas tras la regla propuesta:", n_dedup,
    "| eliminadas:", n_total - n_dedup, "\n")

# ------------------------------------------------------------------------------
# 7. VAL_TOT (variable objetivo): vacíos, ceros, negativos, extremos
# ------------------------------------------------------------------------------
cat("\n=== 7. AUDITORÍA DE VAL_TOT ===\n")
aud_val <- consulta(r"---(
  WITH v AS (
    SELECT NULLIF(TRIM(VAL_TOT), '')                        AS raw,
           TRY_CAST(NULLIF(TRIM(VAL_TOT), '') AS DOUBLE)    AS val
    FROM sih_raw
  )
  SELECT
    COUNT(*)                                                   AS total,
    SUM(CASE WHEN raw IS NULL THEN 1 ELSE 0 END)               AS n_vacios,
    SUM(CASE WHEN raw IS NOT NULL AND val IS NULL THEN 1 ELSE 0 END) AS n_no_convertibles,
    SUM(CASE WHEN val = 0 THEN 1 ELSE 0 END)                   AS n_ceros,
    SUM(CASE WHEN val < 0 THEN 1 ELSE 0 END)                   AS n_negativos,
    MIN(val)                          AS minimo,
    QUANTILE_CONT(val, 0.01)          AS p01,
    QUANTILE_CONT(val, 0.05)          AS p05,
    QUANTILE_CONT(val, 0.25)          AS p25,
    MEDIAN(val)                       AS mediana,
    AVG(val)                          AS media,
    QUANTILE_CONT(val, 0.75)          AS p75,
    QUANTILE_CONT(val, 0.95)          AS p95,
    QUANTILE_CONT(val, 0.99)          AS p99,
    QUANTILE_CONT(val, 0.999)         AS p999,
    MAX(val)                          AS maximo,
    SUM(val)                          AS suma_total_reales
  FROM v
)---")
print(t(aud_val))
guardar(aud_val, "09_val_tot_resumen.csv")

# Valores extremos con la regla de Tukey (p75 + 3*IQR) y cola izquierda
iqr <- aud_val$p75 - aud_val$p25
cerca_sup <- aud_val$p75 + 3 * iqr
n_extremos_sup <- consulta(sprintf(
  "SELECT COUNT(*) AS n FROM sih_raw WHERE TRY_CAST(NULLIF(TRIM(VAL_TOT), '') AS DOUBLE) > %f",
  cerca_sup))$n
cat(sprintf("\nValla extrema superior (p75 + 3*IQR) = %.2f reales | registros por encima: %d\n",
            cerca_sup, n_extremos_sup))

# Concentración del costo (relevante para WAPE, que pondera por el costo)
conc <- consulta(r"---(
  WITH v AS (
    SELECT val, PERCENT_RANK() OVER (ORDER BY val) AS pr
    FROM (SELECT TRY_CAST(NULLIF(TRIM(VAL_TOT), '') AS DOUBLE) AS val FROM sih_raw)
    WHERE val > 0
  )
  SELECT ROUND(SUM(CASE WHEN pr >= 0.99 THEN val END) / SUM(val), 4) AS share_costo_top1pct,
         ROUND(SUM(CASE WHEN pr >= 0.90 THEN val END) / SUM(val), 4) AS share_costo_top10pct
  FROM v
)---")
cat("\nConcentración del costo total:\n")
print(conc)
guardar(conc, "10_val_tot_concentracion.csv")

top_val <- consulta(r"---(
  SELECT NULLIF(TRIM(N_AIH), '') AS n_aih,
         TRY_CAST(NULLIF(TRIM(VAL_TOT), '') AS DOUBLE) AS val_tot,
         TRIM(DIAS_PERM) AS dias_perm,
         TRIM(PROC_REA)  AS proc_rea,
         TRIM(CNES)      AS cnes,
         UF_ARCHIVO
  FROM sih_raw
  ORDER BY TRY_CAST(NULLIF(TRIM(VAL_TOT), '') AS DOUBLE) DESC NULLS LAST
  LIMIT 15
)---")
cat("\n15 internaciones de mayor costo:\n")
print(top_val)
guardar(top_val, "11_val_tot_top15.csv")

dbDisconnect(con, shutdown = TRUE)
cat("\nAuditoría Fase 2A finalizada. Tablas guardadas en", dir_aud, "\n")
