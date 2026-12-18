library(dplyr)
library(ggplot2)
library(scales)
library(tidyr)
df <- readRDS("datos_procesados/sih_A08_A09_limpio.rds")
nrow(df)
ncol(df)

names(df)
##############  Analisis por fecha ##############  

### Internacion por anio ###
table(df$ANIO_INTER)
prop_pct <- prop.table(table(df$ANIO_INTER)) * 100
barplot(prop_pct,
  main = "Distribución porcentual por anio",
  xlab = "Categorías",
  ylab = "Porcentaje (%)",
  col = "firebrick",
  ylim = c(0, max(prop_pct) + 10)
  
)  

### Internaciones por mes ###
  
unique(df$MES_INTER)
table(df$MES_INTER)  
mes<-prop.table(table(df$MES_INTER)  )* 100
  
barplot(mes,
        main = "Distribución porcentual por mes",
        xlab = "Categorías",
        ylab = "Porcentaje (%)",
        col = "firebrick",
        ylim = c(0, max(prop_pct) + 10)
        
)   

##############  Analisis por lugar  ##############  
### Internaciones por estado ###

internaciones_estado <- df %>%
  count(REGION, UF_ARCHIVO, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(
    Ranking       = row_number(),
    Pct_Nacional  = round(100 * Internaciones / sum(Internaciones), 2),
    Pct_Acumulado = round(cumsum(Pct_Nacional), 2)
  ) %>%
  select(Ranking, UF_ARCHIVO, REGION, Internaciones, Pct_Nacional, Pct_Acumulado)

print(as.data.frame(internaciones_estado), row.names = FALSE)
p_estados <- ggplot(internaciones_estado, aes(x = reorder(UF_ARCHIVO, Internaciones), y = Internaciones, fill = REGION)) +
  geom_col(alpha = 0.9) +
  geom_text(aes(label = paste0(format(Internaciones, big.mark = "."), " (", Pct_Nacional, "%)")),
            hjust = -0.08, size = 3.1, color = "gray20") +
  coord_flip() +
  scale_y_continuous(
    labels = label_number(big.mark = "."),
    expand = expansion(mult = c(0, 0.18))
  ) +
  scale_fill_brewer(palette = "Set2") +
  labs(
    title = "Cantidad de Internaciones por Estado (UF)",
    subtitle = "Gastroenteritis y Diarrea Infecciosa (CIE-10: A08–A09), Brasil 2024–2025",
    x = "Estado (UF)",
    y = "Número de Internaciones",
    fill = "Región"
  ) +
  theme_minimal(base_size = 11) +
  theme(legend.position = "bottom")  
  
p_estados

### Internaciones por region ###

internaciones_region <- df %>%
  count(REGION, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(
    Ranking       = row_number(),
    Pct_Nacional  = round(100 * Internaciones / sum(Internaciones), 2),
    Pct_Acumulado = round(cumsum(Pct_Nacional), 2)
  ) %>%
  select(Ranking, REGION, Internaciones, Pct_Nacional, Pct_Acumulado)
print(as.data.frame(internaciones_region), row.names = FALSE)

# distribución por regiones
p_region <- ggplot(internaciones_region, aes(x = reorder(REGION, -Internaciones), y = Internaciones, fill = REGION)) +
  geom_col(width = 0.65, alpha = 0.92) +
  geom_text(
    aes(label = paste0(format(Internaciones, big.mark = "."), "\n(", Pct_Nacional, "%)")),
    vjust = -0.35, size = 3.6, fontface = "bold", color = "gray20"
  ) +
  scale_y_continuous(
    labels = label_number(big.mark = "."),
    expand = expansion(mult = c(0, 0.16))
  ) +
  scale_fill_brewer(palette = "Set2") +
  labs(
    title = "Distribución de Internaciones por Macro-Región de Brasil",
    subtitle = "Gastroenteritis y Diarrea Infecciosa (CIE-10: A08–A09), Brasil 2024–2025",
    x = "Macro-Región",
    y = "Número de Internaciones"
  ) +
  theme_minimal(base_size = 12) +
  theme(
    legend.position = "none",
    panel.grid.major.x = element_blank()
  )
p_region 
  
##############  Analisis por caracteristicas paciencte ##############  


# Internaciones por sexo
internaciones_sexo <- df %>%
  mutate(SEXO_PLOT = ifelse(is.na(SEXO_DESC), "Sin información", SEXO_DESC)) %>%
  count(SEXO_PLOT, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(
    porcentaje = round(100 * Internaciones / sum(Internaciones), 2)
  )
internaciones_sexo



barplot(internaciones_sexo$porcentaje,
        main = "Distribución porcentual por sexo",
        names.arg = c("Femenino", "Masculino"),
        xlab = "Categorías",
        ylab = "Porcentaje (%)",
        col = "firebrick",
        ylim = c(0, max(prop_pct) + 10)
        
)   

# Internacion por edad
  
etiquetas_edad <- c(
  "01_Lactante_menor_1"    = "Lactantes (< 1 año)",
  "02_Preescolar_1_4"      = "Preescolares (1–4 años)",
  "03_Escolar_Adol_5_17"   = "Escolares y Adol. (5–17 años)",
  "04_Adulto_18_59"        = "Adultos (18–59 años)",
  "05_Adulto_mayor_60_mas" = "Adultos mayores (60+ años)"
)

internaciones_edad <- df %>%
  mutate(
    GRUPO_EDAD_PLOT = ifelse(is.na(GRUPO_EDAD), "Sin información", etiquetas_edad[GRUPO_EDAD]),
    ORDEN_EDAD      = ifelse(is.na(GRUPO_EDAD), "99", GRUPO_EDAD)
  ) %>%
  count(ORDEN_EDAD, GRUPO_EDAD_PLOT, name = "Internaciones") %>%
  arrange(ORDEN_EDAD) %>%
  mutate(
    Pct_Nacional  = round(100 * Internaciones / sum(Internaciones), 2),
    Pct_Acumulado = round(cumsum(Pct_Nacional), 2)
  ) %>%
  select(GRUPO_EDAD_PLOT, Internaciones, Pct_Nacional, Pct_Acumulado)

internaciones_edad

  
p_edad_grp <- ggplot(internaciones_edad, aes(x = factor(GRUPO_EDAD_PLOT, levels = GRUPO_EDAD_PLOT), y = Internaciones, fill = GRUPO_EDAD_PLOT)) +
  geom_col(width = 0.62, alpha = 0.92) +
  geom_text(
    aes(label = paste0(format(Internaciones, big.mark = "."), "\n(", Pct_Nacional, "%)")),
    vjust = -0.35, size = 3.5, fontface = "bold", color = "gray20"
  ) +
  scale_y_continuous(
    labels = label_number(big.mark = "."),
    expand = expansion(mult = c(0, 0.18))
  ) +
  scale_fill_brewer(palette = "Set2") +
  labs(
    title = "Distribución de Internaciones por Grupo Etario",
    subtitle = "Gastroenteritis y Diarrea Infecciosa (CIE-10: A08–A09), Brasil 2024–2025",
    x = "Grupo de Edad",
    y = "Número de Internaciones"
  ) +
  theme_minimal(base_size = 11.5) +
  theme(
    legend.position = "none",
    panel.grid.major.x = element_blank(),
    axis.text.x = element_text(angle = 15, hjust = 1)
  )

print(p_edad_grp)
  

## Internaciones por color

internaciones_color <- df %>%
  mutate(COLOR = ifelse(is.na(RACA_COR_DESC), "Sin información", RACA_COR_DESC)) %>%
  count(COLOR, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(Pct = round(100 * Internaciones / sum(Internaciones), 2))
print(as.data.frame(internaciones_color), row.names = FALSE)


p_color <- ggplot(internaciones_color, aes(x = reorder(COLOR, -Internaciones), y = Internaciones, fill = COLOR)) +
  geom_col(width = 0.6) +
  geom_text(aes(label = paste0(Internaciones, "\n(", Pct, "%)")), vjust = -0.3, size = 3.5) +
  scale_y_continuous(labels = label_number(big.mark = "."), expand = expansion(mult = c(0, 0.18))) +
  labs(title = "Internaciones por Raza / Color", x = "Raza / Color", y = "Internaciones") +
  theme_minimal() +
  theme(legend.position = "none")

print(p_color)

## Internaciones por caracater de interacion
internaciones_car <- df %>%
  mutate(CARACTER = ifelse(is.na(CAR_INT_DESC), "Sin información", CAR_INT_DESC)) %>%
  count(CARACTER, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(Pct = round(100 * Internaciones / sum(Internaciones), 2))
print(as.data.frame(internaciones_car), row.names = FALSE)

p_car <- ggplot(internaciones_car, aes(x = reorder(CARACTER, -Internaciones), y = Internaciones, fill = CARACTER)) +
  geom_col(width = 0.55) +
  geom_text(aes(label = paste0(Internaciones, "\n(", Pct, "%)")), vjust = -0.3, size = 3.5) +
  scale_y_continuous(labels = label_number(big.mark = "."), expand = expansion(mult = c(0, 0.18))) +
  labs(title = "Internaciones por Carácter de Internación", x = "Carácter de Internación", y = "Internaciones") +
  theme_minimal() +
  theme(legend.position = "none")

print(p_car)


## Internaciones por especialidad de la cama
internaciones_espec <- df %>%
  mutate(ESPECIALIDAD = ifelse(is.na(ESPEC_DESC), "Sin información", ESPEC_DESC)) %>%
  count(ESPECIALIDAD, name = "Internaciones") %>%
  arrange(desc(Internaciones)) %>%
  mutate(Pct = round(100 * Internaciones / sum(Internaciones), 2))

print(as.data.frame(internaciones_espec), row.names = FALSE)

p_espec <- ggplot(internaciones_espec, aes(x = reorder(ESPECIALIDAD, -Internaciones), y = Internaciones, fill = ESPECIALIDAD)) +
  geom_col(width = 0.6) +
  geom_text(aes(label = paste0(Internaciones, "\n(", Pct, "%)")), vjust = -0.3, size = 3.5) +
  scale_y_continuous(labels = label_number(big.mark = "."), expand = expansion(mult = c(0, 0.18))) +
  labs(title = "Internaciones por Especialidad de la Cama", x = "Especialidad", y = "Internaciones") +
  theme_minimal() +
  theme(legend.position = "none", axis.text.x = element_text(angle = 15, hjust = 1))
p_espec

############## Costo ############## 

resumir_costo <- function(data, grupo) {
  data %>%
    group_by(across(all_of(grupo))) %>%
    summarise(
      N             = n(),
      Media_R       = round(mean(VAL_TOT, na.rm = TRUE), 2),
      DE_R          = round(sd(VAL_TOT, na.rm = TRUE), 2),
      Mediana_R     = round(median(VAL_TOT, na.rm = TRUE), 2),
      RIC_R         = round(IQR(VAL_TOT, na.rm = TRUE), 2),
      P95_R         = round(quantile(VAL_TOT, 0.95, na.rm = TRUE), 2),
      .groups = "drop"
    ) %>%
    arrange(desc(Mediana_R))
}

# Costo por estado
costo_estado <- resumir_costo(df, "UF_ARCHIVO")
print(as.data.frame(costo_estado), row.names = FALSE)

p_costo_uf <- ggplot(costo_estado, aes(x = reorder(UF_ARCHIVO, Mediana_R), y = Mediana_R)) +
  geom_col(fill = "#2B5C8F", width = 0.7) +
  geom_text(aes(label = paste0("R$ ", Mediana_R)), hjust = -0.1, size = 3) +
  coord_flip() +
  scale_y_continuous(expand = expansion(mult = c(0, 0.18))) +
  labs(title = "Costo Mediano por Estado (UF)", x = "Estado", y = "Mediana VAL_TOT (R$)") +
  theme_minimal()

p_costo_uf

# Costo por tipo de hospital 
costo_hospital <- resumir_costo(df, "NAT_JUR_GRP")
print(as.data.frame(costo_hospital), row.names = FALSE)

p_costo_hosp <- ggplot(df, aes(x = NAT_JUR_GRP, y = VAL_TOT, fill = NAT_JUR_GRP)) +
  geom_boxplot(outlier.shape = NA) +
  coord_cartesian(ylim = c(0, quantile(df$VAL_TOT, 0.95))) +
  labs(title = "Distribución del Costo por Tipo de Hospital (recortado P95)", x = "Tipo de Hospital", y = "Costo (R$)") +
  theme_minimal() + theme(legend.position = "none")
p_costo_hosp


# Costo por uso de UCI

costo_uci <- df %>%
  mutate(UCI = ifelse(USO_UCI == 1, "Con UCI", "Sin UCI")) %>%
  resumir_costo("UCI")
print(as.data.frame(costo_uci), row.names = FALSE)

p_costo_uci <- ggplot(df %>% mutate(UCI = ifelse(USO_UCI == 1, "Con UCI", "Sin UCI")),
                      aes(x = UCI, y = VAL_TOT, fill = UCI)) +
  geom_boxplot(outlier.shape = NA, width = 0.45) +
  coord_cartesian(ylim = c(0, quantile(df$VAL_TOT, 0.98))) +
  labs(title = "Costo Hospitalario según Uso de UCI (recortado P98)", x = "", y = "Costo (R$)") +
  theme_minimal() + theme(legend.position = "none")

p_costo_uci


#  COSTO SEGÚN DÍAS DE PERMANENCIA 
costo_dias <- df %>%
  mutate(TRAMO_DIAS = case_when(
    DIAS_PERM <= 1 ~ "0–1 día",
    DIAS_PERM <= 3 ~ "2–3 días",
    DIAS_PERM <= 7 ~ "4–7 días",
    TRUE           ~ "8+ días"
  )) %>%
  resumir_costo("TRAMO_DIAS")
print(as.data.frame(costo_dias), row.names = FALSE)

p_costo_dias <- ggplot(df %>% filter(DIAS_PERM <= 20), aes(x = factor(DIAS_PERM), y = VAL_TOT)) +
  geom_boxplot(outlier.shape = NA, fill = "#66C2A5") +
  coord_cartesian(ylim = c(0, quantile(df$VAL_TOT, 0.95))) +
  labs(title = "Costo Hospitalario por Día de Permanencia (0 a 20 días)", x = "Días de Permanencia", y = "Costo (R$)") +
  theme_minimal()
p_costo_dias


# COSTO POR DESENLACE (DESENLACE) 


costo_desenlace <- resumir_costo(df, "DESENLACE")
print(as.data.frame(costo_desenlace), row.names = FALSE)

p_costo_des <- ggplot(df, aes(x = DESENLACE, y = VAL_TOT, fill = DESENLACE)) +
  geom_boxplot(outlier.shape = NA, width = 0.45) +
  coord_cartesian(ylim = c(0, quantile(df$VAL_TOT, 0.98))) +
  labs(title = "Costo Hospitalario según Desenlace (recortado P98)", x = "Desenlace", y = "Costo (R$)") +
  theme_minimal() + theme(legend.position = "none")
p_costo_des


############## anlisis valores NA ############## 



codigos_vacios <- c("", "NA", "99", "999", "9999", "0000", "Sin_informacion", "Otro_Ignorado", "Desconocida")

audit_faltantes <- lapply(names(df), function(col) {
  x <- df[[col]]
  n_total <- length(x)
  n_na <- sum(is.na(x))
  
  n_cod_ign <- if (is.character(x) || is.factor(x)) {
    sum(!is.na(x) & trimws(as.character(x)) %in% codigos_vacios)
  } else {
    0L
  }
  
  data.frame(
    Variable        = col,
    Tipo            = class(x)[1],
    NA_Puros        = n_na,
    Pct_NA          = round(100 * n_na / n_total, 2),
    Cod_Ignorados   = n_cod_ign,
    Pct_Ignorados   = round(100 * n_cod_ign / n_total, 2),
    Total_Faltantes = n_na + n_cod_ign,
    Pct_Total_Falt  = round(100 * (n_na + n_cod_ign) / n_total, 2),
    stringsAsFactors = FALSE
  )
}) %>%
  bind_rows() %>%
  arrange(desc(Total_Faltantes))

print(audit_faltantes, row.names = FALSE)


#  Gráfico solo de las variables que tienen al menos 1 valor faltante/ignorado
faltantes_plot <- audit_faltantes %>% filter(Total_Faltantes > 0)

if (nrow(faltantes_plot) > 0) {
  p_na <- ggplot(faltantes_plot, aes(x = reorder(Variable, Pct_Total_Falt), y = Pct_Total_Falt)) +
    geom_col(fill = "#D95F02", width = 0.65) +
    geom_text(aes(label = paste0(Pct_Total_Falt, "% (", format(Total_Faltantes, big.mark = "."), ")")),
              hjust = -0.08, size = 3.2) +
    coord_flip() +
    scale_y_continuous(expand = expansion(mult = c(0, 0.22))) +
    labs(
      title = "Porcentaje de Valores Faltantes o Ignorados por Variable",
      subtitle = "Base limpia SIH-RD (CIE-10: A08–A09, N = 256.588)",
      x = "Variable",
      y = "Porcentaje Faltante / Ignorado (%)"
    ) +
    theme_minimal()
  
  print(p_na)
  ggsave("figuras/valores_faltantes.png", p_na, width = 9, height = max(4, nrow(faltantes_plot) * 0.4), dpi = 300)
} else {
  cat("\n¡Excelente! Ninguna variable presenta valores faltantes ni códigos ignorados.\n")
}

