# =============================================================================
# reconstruir_objetos.R — Reconstruye todos los objetos precalculados del Taller 4
# Uso: source("reconstruir_objetos.R")  o  Rscript reconstruir_objetos.R
# =============================================================================
cat("=== Reconstruyendo objetos precalculados del Taller 4 ===\n")

# 1. Cargar funciones base
source("texto.R")
source("busqueda.R")

# 2. Asegurar tablas base del Taller 4 (corpus y atributos)
cat("\n[1/5] Reconstruyendo t4_corpus...\n")
corpus <- crear_corpus_t4()

cat("\n[2/5] Reconstruyendo t4_atributos...\n")
# ejecutar_fase2 esta definido en fase2_atributos.R (y ejecuta al source)
source("fase2_atributos.R")

# 3. Objetos de busqueda (vocabulario + TF-IDF palabras + TF-IDF char)
cat("\n[3/5] Reconstruyendo objetos_busqueda.rds...\n")
reconstruir_objetos_busqueda()

# 4. Temas (LSA + K-means)
cat("\n[4/5] Reconstruyendo objetos_temas.rds...\n")
source("fase7_temas.R")

# 5. Emparejamiento (candidatos + grupos)
cat("\n[5/5] Reconstruyendo candidatos y grupos de emparejamiento...\n")
source("fase6_emparejamiento.R")
source("fase6_grupos.R")
# Nota: fase6_emparejamiento_v5.R (o el que tengas vigente) genera t4_candidatos.
# Si tu script vigente tiene otro nombre, ajusta la linea anterior.

cat("\n=== Reconstruccion completa ===\n")
cat("Archivos generados:\n")
cat(" - comparador_precios.sqlite (tablas t4_*)\n")
cat(" - objetos_busqueda.rds\n")
cat(" - objetos_temas.rds\n")