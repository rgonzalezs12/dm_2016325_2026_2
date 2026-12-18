# Work around renv 1.3.1's check of the empty base namespace path in R 4.6.2.
if (identical(as.character(getRversion()), "4.6.2") &&
    !nzchar(Sys.getenv("RENV_CONFIG_NAMESPACES_CHECK"))) {
  Sys.setenv(RENV_CONFIG_NAMESPACES_CHECK = "FALSE")
}
source("renv/activate.R")
