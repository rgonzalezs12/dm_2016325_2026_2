# ==============================================================================
# Taller 3 - Configuración reproducible del entorno R con renv
# ==============================================================================

options(
  repos = c(
    rfsaldanha = "https://rfsaldanha.r-universe.dev",
    CRAN = "https://cloud.r-project.org"
  ),
  pkgType = "win.binary",
  renv.config.pak.enabled = FALSE
)

user_lib <- Sys.getenv("R_LIBS_USER")
if (nzchar(user_lib)) {
  dir.create(user_lib, recursive = TRUE, showWarnings = FALSE)
}

if (!requireNamespace("renv", quietly = TRUE)) {
  cat("Instalando renv en librería de usuario...\n")
  install.packages("renv", lib = user_lib, type = "win.binary")
}

cat("Inicializando renv en:", getwd(), "\n")
if (!file.exists("renv.lock")) {
  renv::init(bare = TRUE, restart = FALSE)
} else {
  renv::activate()
}

# Configurar repositorios dentro del proyecto renv
renv::settings$snapshot.type("explicit")
options(
  repos = c(
    rfsaldanha = "https://rfsaldanha.r-universe.dev",
    CRAN = "https://cloud.r-project.org"
  ),
  pkgType = "win.binary"
)

pkgs <- c(
  "microdatasus",
  "brpop",
  "data.table",
  "dplyr",
  "tidyr",
  "stringr",
  "tibble",
  "arrow",
  "lubridate",
  "ggplot2",
  "scales",
  "patchwork",
  "ranger",
  "lightgbm",
  "xgboost",
  "shapviz",
  "moments",
  "knitr",
  "rmarkdown",
  "kableExtra",
  "curl",
  "jsonlite",
  "remotes",
  "Matrix",
  "cli",
  "checkmate"
)

cat("Instalando", length(pkgs), "paquetes (win.binary)...\n")
renv::install(pkgs, type = "win.binary", prompt = FALSE)

# Verificar carga de los paquetes clave
cat("\nVerificando carga de paquetes clave:\n")
for (p in c("microdatasus", "brpop", "data.table", "arrow", "ranger", "lightgbm", "xgboost", "shapviz", "ggplot2")) {
  ok <- requireNamespace(p, quietly = TRUE)
  cat(sprintf("  %-15s : %s (v%s)\n", p, ifelse(ok, "OK", "FALLO"),
              ifelse(ok, as.character(packageVersion(p)), "NA")))
}

# Guardar renv.lock incluyendo todos los paquetes instalados
renv::settings$snapshot.type("all")
renv::snapshot(prompt = FALSE)
cat("\nrenv.lock generado exitosamente.\n")
