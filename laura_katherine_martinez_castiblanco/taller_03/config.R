# =============================================================================
# config.R · Parámetros únicos del Taller 3 (se carga con source("config.R"))
# Enfermedad: APENDICITIS (CID-10 K35-K37, capítulo XI: enfermedades del aparato digestivo)
# =============================================================================
CFG3 <- list(
  enfermedad   = "Infarto agudo de miocardio",
  cids_3car    = c("I21", "I22"),        # se filtra por substr(DIAG_PRINC, 1, 3)
  anios        = 2024:2025,
  meses        = 1:12,
  ufs          = c("AC","AL","AP","AM","BA","CE","DF","ES","GO","MA","MT","MS","MG","PA","PB",
                   "PR","PE","PI","RJ","RN","RS","RO","RR","SC","SP","SE","TO"),   # 27 UF
  sistema      = "SIH-RD",
  # rutas relativas (NO se suben a Git: están en .gitignore)
  dir_datos    = "datos",
  dir_filtrado = file.path("datos", "filtrado"),   # un .rds por UF-año-mes, ya filtrado por CID
  base_modelo  = file.path("datos", "base_modelo.rds"),
  log_descarga = file.path("datos", "log_descarga.csv"),
  tz           = "America/Bogota",
  semilla      = 2026,
  meta_wape    = 15                                # % (sección 4.5 del enunciado)
)
