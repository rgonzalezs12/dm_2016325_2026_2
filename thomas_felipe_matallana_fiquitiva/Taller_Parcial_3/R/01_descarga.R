# Descarga reanudable por UF-mes. Cada trabajador procesa un DBC a la vez,
# filtra A40-A41 inmediatamente después de leerlo y guarda solo la cohorte.
# Los DBC temporales los elimina microdatasus; los Parquet quedan fuera de Git.
source(file.path("R", "00_utils.R"))
need_packages(c("microdatasus", "arrow", "dplyr", "readr", "parallel"))

process_one_task <- function(t, sep_pattern, intermediate_dir) {
  year <- as.integer(t$year[[1]])
  month <- as.integer(t$month[[1]])
  uf <- as.character(t$uf[[1]])
  outfile <- file.path(intermediate_dir, year, sprintf("%02d", month), uf, "sepsis.parquet")
  file_rel <- file.path("data", "intermediate", year, sprintf("%02d", month), uf, "sepsis.parquet")
  dir.create(dirname(outfile), recursive = TRUE, showWarnings = FALSE)
  err <- ""
  tryCatch({
    dat <- microdatasus::fetch_datasus(
      year_start = year, month_start = month,
      year_end = year, month_end = month,
      uf = uf, information_system = "SIH-RD",
      stop_on_error = TRUE, timeout = 600,
      track_source = TRUE, quiet = TRUE
    )
    if (is.null(dat)) stop("DATASUS no devolvió el archivo solicitado; revisar disponibilidad de la UF-mes.")
    if (!"DIAG_PRINC" %in% names(dat)) stop("El archivo SIH-RD no contiene DIAG_PRINC.")

    diag_princ <- toupper(trimws(as.character(dat[["DIAG_PRINC"]])))
    dat <- dat[!is.na(diag_princ) & grepl(sep_pattern, diag_princ), , drop = FALSE]
    if (nrow(dat)) {
      # Some builds lack the auxiliary CBO lookup required to relabel CBOR.
      # Keep this documented code unchanged and process the other fields.
      cbor_raw <- if ("CBOR" %in% names(dat)) dat[["CBOR"]] else NULL
      if ("CBOR" %in% names(dat)) dat[["CBOR"]] <- NULL
      dat <- microdatasus::process_sih(dat, information_system = "SIH-RD", municipality_data = FALSE)
      if (!is.null(cbor_raw)) dat[["CBOR"]] <- cbor_raw
    }
    dat <- as.data.frame(lapply(dat, as.character), stringsAsFactors = FALSE, check.names = FALSE)
    dat$UF_ORIG <- uf
    dat$ANO_REF <- year
    dat$MES_REF <- month
    arrow::write_parquet(dat, outfile, compression = "zstd")
    data.frame(
      year = year, month = month, uf = uf, status = "ok", rows = nrow(dat),
      file = file_rel, checked_at = as.character(Sys.time()), error = "",
      stringsAsFactors = FALSE
    )
  }, error = function(e) {
    err <<- conditionMessage(e)
    data.frame(
      year = year, month = month, uf = uf, status = "error", rows = NA_integer_,
      file = file_rel, checked_at = as.character(Sys.time()), error = err,
      stringsAsFactors = FALSE
    )
  })
}

download_sih <- function() {
  manifest_file <- file.path(DIR_DATA, "manifest_descarga.csv")
  manifest <- if (file.exists(manifest_file)) {
    readr::read_csv(manifest_file, show_col_types = FALSE)
  } else {
    data.frame(
      year = integer(), month = integer(), uf = character(), status = character(),
      rows = integer(), file = character(), checked_at = character(), error = character()
    )
  }
  if ("checked_at" %in% names(manifest)) manifest$checked_at <- as.character(manifest$checked_at)
  tasks <- expand.grid(year = YEARS, month = MONTHS, uf = UFS, stringsAsFactors = FALSE)

  # Reuse any complete Parquet even if interruption happened before its manifest
  # was written. A valid empty Parquet is a completed source file too.
  pending <- vector("list", nrow(tasks))
  n_pending <- 0L
  for (i in seq_len(nrow(tasks))) {
    t <- tasks[i, ]
    outfile <- file.path(DIR_INTERMEDIATE, t$year, sprintf("%02d", t$month), t$uf, "sepsis.parquet")
    n_existing <- if (file.exists(outfile)) tryCatch({
      tab <- arrow::read_parquet(outfile, col_select = "DIAG_PRINC")
      nrow(tab)
    }, error = function(e) NA_integer_) else NA_integer_
    if (!is.na(n_existing)) {
      file_rel <- file.path("data", "intermediate", t$year, sprintf("%02d", t$month), t$uf, "sepsis.parquet")
      row <- data.frame(
        year = t$year, month = t$month, uf = t$uf, status = "ok", rows = n_existing,
        file = file_rel, checked_at = as.character(Sys.time()), error = ""
      )
      key <- paste(t$year, t$month, t$uf)
      manifest <- dplyr::bind_rows(
        manifest[!(paste(manifest$year, manifest$month, manifest$uf) == key), , drop = FALSE], row
      )
    } else {
      n_pending <- n_pending + 1L
      pending[[n_pending]] <- t
    }
  }
  readr::write_csv(manifest, manifest_file)
  if (n_pending) pending <- do.call(rbind, pending[seq_len(n_pending)]) else pending <- tasks[0, ]
  message("Pares pendientes: ", nrow(pending), "/", nrow(tasks))

  requested_workers <- suppressWarnings(as.integer(Sys.getenv("TALLER3_WORKERS", "4")))
  if (is.na(requested_workers) || requested_workers < 1L) requested_workers <- 1L
  available_cores <- parallel::detectCores(logical = FALSE)
  if (is.na(available_cores) || available_cores < 1L) available_cores <- 1L
  workers <- min(requested_workers, 6L, available_cores)
  cluster <- NULL
  on.exit(if (!is.null(cluster)) try(parallel::stopCluster(cluster), silent = TRUE), add = TRUE)
  if (workers > 1L && nrow(pending)) {
    cluster <- parallel::makeCluster(workers)
    libpaths <- .libPaths()
    parallel::clusterCall(cluster, function(paths) { .libPaths(paths); invisible(NULL) }, libpaths)
    parallel::clusterExport(cluster, "process_one_task", envir = .GlobalEnv)
    message("Descargas concurrentes: ", workers, " trabajadores.")
  }

  if (nrow(pending)) {
    batch_size <- if (is.null(cluster)) 1L else workers
    for (first in seq.int(1L, nrow(pending), by = batch_size)) {
      last <- min(nrow(pending), first + batch_size - 1L)
      batch <- pending[first:last, , drop = FALSE]
      if (is.null(cluster)) {
        results <- lapply(seq_len(nrow(batch)), function(j) {
          process_one_task(batch[j, , drop = FALSE], SEPSIS_PATTERN, DIR_INTERMEDIATE)
        })
      } else {
        results <- parallel::parLapplyLB(
          cluster, seq_len(nrow(batch)),
          function(j, batch, sep_pattern, intermediate_dir, worker) {
            worker(batch[j, , drop = FALSE], sep_pattern, intermediate_dir)
          },
          batch = batch, sep_pattern = SEPSIS_PATTERN,
          intermediate_dir = DIR_INTERMEDIATE, worker = process_one_task
        )
      }
      new_rows <- dplyr::bind_rows(results)
      batch_keys <- paste(batch$year, batch$month, batch$uf)
      manifest <- dplyr::bind_rows(
        manifest[!(paste(manifest$year, manifest$month, manifest$uf) %in% batch_keys), , drop = FALSE],
        new_rows
      )
      readr::write_csv(manifest, manifest_file)
      message("Completados ", last, "/", nrow(pending), " pares pendientes.")
      failed <- new_rows[new_rows$status == "error", , drop = FALSE]
      if (nrow(failed)) {
        for (j in seq_len(nrow(failed))) warning(
          "Falló ", failed$uf[j], " ", failed$year[j], "-", failed$month[j], ": ", failed$error[j]
        )
      }
    }
  }

  keys <- paste(tasks$year, tasks$month, tasks$uf)
  done <- manifest[
    manifest$status == "ok" & paste(manifest$year, manifest$month, manifest$uf) %in% keys,
    , drop = FALSE
  ]
  message("Pares UF-mes OK: ", nrow(done), "/", nrow(tasks))
  if (nrow(done) < nrow(tasks)) {
    stop("Descarga incompleta. Revise data/manifest_descarga.csv y vuelva a ejecutar.")
  }
}

download_sih()
