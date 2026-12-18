if (!requireNamespace("testthat", quietly = TRUE)) {
  stop("Instala testthat antes de ejecutar las pruebas")
}
if (!file.exists(file.path("tests", "test-texto-t4.R"))) {
  stop("No se encontró tests/test-texto-t4.R")
}
testthat::test_dir("tests", reporter = "summary", stop_on_failure = TRUE)
