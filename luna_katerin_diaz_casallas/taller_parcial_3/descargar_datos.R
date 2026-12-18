# Descarga reproducible de SIH-RD (DATASUS), 2024-2025.
# Los archivos descargados quedan fuera del repositorio.

paquetes <- c("microdatasus", "dplyr", "readr", "stringr", "purrr")
faltantes <- setdiff(paquetes, rownames(installed.packages()))
if (length(faltantes)) {
  install.packages(faltantes, repos = "https://cloud.r-project.org")
}
invisible(lapply(paquetes, library, character.only = TRUE))

dir.create("datos", showWarnings = FALSE)
dir.create(file.path("datos", "por_mes"), showWarnings = FALSE, recursive = TRUE)

normalizar_nombres <- function(x) {
  names(x) <- toupper(gsub("[^A-Za-z0-9_]", "_", names(x)))
  x
}

es_tripanosomiasis <- function(x) {
  # B56-B57: tripanosomiasis africana y americana.
  str_detect(str_to_upper(trimws(as.character(x))), "^B5[67]")
}

descargar_un_mes <- function(anio, mes, uf) {
  mensaje <- sprintf("Descargando %s/%02d/%s", uf, mes, anio)
  message(mensaje)
  bruto <- microdatasus::fetch_datasus(
    year_start = anio, month_start = mes,
    year_end = anio, month_end = mes,
    information_system = "SIH-RD", uf = uf
  )
  datos <- microdatasus::process_sih(bruto)
  datos <- normalizar_nombres(as.data.frame(datos))
  if (!"DIAG_PRINC" %in% names(datos)) stop("No se encontró DIAG_PRINC.")
  datos <- dplyr::filter(datos, es_tripanosomiasis(DIAG_PRINC))
  destino <- file.path("datos", "por_mes", sprintf("sih_%s_%04d_%02d.rds", uf, anio, mes))
  saveRDS(datos, destino, compress = "xz")
  invisible(datos)
}

descargar_sih <- function(
    estados = names(c(
      AC = 1, AL = 1, AP = 1, AM = 1, BA = 1, CE = 1, DF = 1, ES = 1,
      GO = 1, MA = 1, MT = 1, MS = 1, MG = 1, PA = 1, PB = 1, PR = 1,
      PE = 1, PI = 1, RJ = 1, RN = 1, RS = 1, RO = 1, RR = 1, SC = 1,
      SP = 1, SE = 1, TO = 1)),
    meses = expand.grid(anio = 2024:2025, mes = 1:12),
    reanudar = TRUE) {
  # UF usa las siglas oficiales; microdatasus también acepta "all", pero
  # iterar explícitamente permite verificar cobertura y reanudar fallos.
  if (length(estados) == 1 && estados == "all") {
    estados <- c("AC", "AL", "AP", "AM", "BA", "CE", "DF", "ES", "GO",
                 "MA", "MT", "MS", "MG", "PA", "PB", "PR", "PE", "PI",
                 "RJ", "RN", "RS", "RO", "RR", "SC", "SP", "SE", "TO")
  }
  ufs <- estados
  tareas <- merge(
    data.frame(uf = ufs, stringsAsFactors = FALSE),
    meses, by = NULL
  )
  tareas$archivo <- file.path(
    "datos", "por_mes",
    sprintf("sih_%s_%04d_%02d.rds", tareas$uf, tareas$anio, tareas$mes)
  )
  if (reanudar) tareas <- tareas[!file.exists(tareas$archivo), , drop = FALSE]
  if (nrow(tareas)) {
    n_workers <- min(6L, nrow(tareas))
    cl <- parallel::makeCluster(n_workers)
    on.exit(parallel::stopCluster(cl), add = TRUE)
    parallel::clusterEvalQ(cl, {
      library(microdatasus)
      library(dplyr)
      library(stringr)
      NULL
    })
    parallel::clusterExport(
      cl, c("descargar_un_mes", "normalizar_nombres", "es_tripanosomiasis", "tareas"),
      envir = environment()
    )
    invisible(parallel::parLapply(cl, seq_len(nrow(tareas)), function(i) {
      t <- tareas[i, ]
      tryCatch(
        descargar_un_mes(t$anio, t$mes, t$uf),
        error = function(e) warning(
          "Falló ", t$uf, " ", t$anio, "-", t$mes, ": ", conditionMessage(e)
        )
      )
      NULL
    }))
  }
  archivos <- list.files(file.path("datos", "por_mes"), "\\.rds$", full.names = TRUE)
  if (!length(archivos)) stop("No se descargó ningún archivo.")
  todos <- dplyr::bind_rows(lapply(archivos, readRDS))
  saveRDS(todos, file.path("datos", "tripanosomiasis_sih_2024_2025.rds"), compress = "xz")
  write.csv(
    data.frame(archivo = basename(archivos)),
    file.path("datos", "manifiesto.csv"), row.names = FALSE
  )
  message("Registros de tripanosomiasis guardados: ", nrow(todos))
  invisible(todos)
}

if (sys.nframe() == 0) descargar_sih(estados = "all")
