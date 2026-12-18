# =====================================================================
# SCRIPT DE EVALUACIÓN INTERACTIVA POR CONSOLA
# =====================================================================

cat("Iniciando evaluación de archivos...\n")

# --- 1. EVALUAR revision_pares.csv ---
cat("\n======================================================\n")
cat("EVALUANDO: revision_pares.csv (Escribe 1 = Correcto, 0 = Incorrecto)\n")
cat("======================================================\n")

df_pares <- read.csv("revision_pares.csv", stringsAsFactors = FALSE, na.strings = c("", "NA"))

for (i in 1:nrow(df_pares)) {
  if (is.na(df_pares$correcto[i])) {
    cat("\nPar", i, ":\n")
    cat("A:", df_pares$nombre_a[i], "\n")
    cat("B:", df_pares$nombre_b[i], "\n")
    cat("Puntaje de similitud:", df_pares$puntaje[i], "\n")
    
    resp <- readline("¿Es un emparejamiento correcto? (1/0): ")
    while (!resp %in% c("0", "1")) {
      resp <- readline("Por favor, ingresa 1 o 0: ")
    }
    df_pares$correcto[i] <- as.numeric(resp)
  }
}
write.csv(df_pares, "revision_pares.csv", row.names = FALSE, na = "")
cat("\n-> ¡revision_pares.csv guardado exitosamente!\n")

# --- 2. EVALUAR revision_atributos.csv ---
cat("\n======================================================\n")
cat("EVALUANDO: revision_atributos.csv\n")
cat("======================================================\n")

df_atrib <- read.csv("revision_atributos.csv", stringsAsFactors = FALSE, na.strings = c("", "NA"))

for (i in 1:nrow(df_atrib)) {
  if (is.na(df_atrib$marca_ok[i])) {
    cat("\nProducto", i, ":", df_atrib$nombre[i], "\n")
    cat("Atributos extraídos -> Marca:", df_atrib$marca[i], "| Contenido:", df_atrib$contenido[i], 
        "| Unidades:", df_atrib$unidades[i], "| Variante:", df_atrib$variante[i], "\n")
    
    resp <- readline("¿Son TODOS los atributos correctos? (1=Sí, 0=No, s=Omitir): ")
    while (!tolower(resp) %in% c("0", "1", "s")) {
      resp <- readline("Ingresa 1, 0 o s: ")
    }
    
    if (resp == "s") next # Salta a la siguiente iteración
    
    if (resp == "1") {
      df_atrib$marca_ok[i] <- 1
      df_atrib$contenido_ok[i] <- 1
      df_atrib$unidades_ok[i] <- 1
      df_atrib$variante_ok[i] <- 1
    } else {
      # Si hay algún error, se pregunta uno por uno
      cat("  -> Evalúa individualmente:\n")
      
      p_marca <- readline("  ¿Marca correcta? (1/0): ")
      df_atrib$marca_ok[i] <- as.numeric(ifelse(p_marca %in% c("0", "1"), p_marca, "0"))
      
      p_cont <- readline("  ¿Contenido correcto? (1/0): ")
      df_atrib$contenido_ok[i] <- as.numeric(ifelse(p_cont %in% c("0", "1"), p_cont, "0"))
      
      p_uni <- readline("  ¿Unidades correctas? (1/0): ")
      df_atrib$unidades_ok[i] <- as.numeric(ifelse(p_uni %in% c("0", "1"), p_uni, "0"))
      
      p_var <- readline("  ¿Variante correcta? (1/0): ")
      df_atrib$variante_ok[i] <- as.numeric(ifelse(p_var %in% c("0", "1"), p_var, "0"))
    }
  }
}
write.csv(df_atrib, "revision_atributos.csv", row.names = FALSE, na = "")
cat("\n-> ¡revision_atributos.csv guardado exitosamente!\n")

# --- 3. EVALUAR evaluacion_consultas.csv ---
cat("\n======================================================\n")
cat("EVALUANDO: evaluacion_consultas.csv\n")
cat("======================================================\n")

df_consultas <- read.csv("evaluacion_consultas.csv", stringsAsFactors = FALSE, na.strings = c("", "NA"))

for (i in 1:nrow(df_consultas)) {
  if (is.na(df_consultas$relevante[i])) {
    cat("\nConsulta:", df_consultas$consulta[i], "| Estrategia:", df_consultas$estrategia[i], "\n")
    cat("Resultado:", df_consultas$nombre[i], "\n")
    
    resp <- readline("¿Es relevante para la búsqueda? (1/0): ")
    while (!resp %in% c("0", "1")) {
      resp <- readline("Por favor, ingresa 1 o 0: ")
    }
    df_consultas$relevante[i] <- as.numeric(resp)
  }
}
write.csv(df_consultas, "evaluacion_consultas.csv", row.names = FALSE, na = "")
cat("\n-> ¡evaluacion_consultas.csv guardado exitosamente!\n")

# --- 4. LIMPIEZA DEL ENTORNO ---
cat("\n======================================================\n")
cat("¡EVALUACIÓN COMPLETA! Archivos guardados.\n")
cat("Limpiando variables temporales del entorno...\n")

# Eliminamos los dataframes, iteradores y respuestas para dejar limpio el Global Environment
rm(df_pares, df_atrib, df_consultas, i, resp, p_marca, p_cont, p_uni, p_var)
cat("Listo. Ya puedes ejecutar: Rscript evaluar_buscador.R\n")
