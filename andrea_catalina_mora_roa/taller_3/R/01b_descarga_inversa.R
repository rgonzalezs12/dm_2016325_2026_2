# =============================================================================
# 01b_descarga_inversa.R (opcional, para acelerar la descarga)
#
# Corre el mismo 01_descarga.R, pero recorriendo los estados en orden inverso
# (TO, SP, SE, ... AC). Se lanza al mismo tiempo que 01_descarga.R, cada uno
# como Background Job de RStudio. Los dos procesos saltan los archivos que ya
# existen en datos/crudos/, así que se reparten el trabajo y terminan a la
# mitad del tiempo. Correr solo 01_descarga.R da exactamente el mismo resultado.
# =============================================================================
Sys.setenv(ORDEN_INVERSO = "1")
source("R/01_descarga.R")
