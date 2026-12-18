# Análisis descriptivo de la población C50 y del costo de internación.
#
# Uso: desde taller_3/  ->  Rscript R/02_descriptivo.R
# Entrada: data/procesado/c50.rds
# Salida:  output/tablas/*.csv y output/figuras/*.png

suppressPackageStartupMessages({
  library(data.table)
  library(ggplot2)
})
source("R/utiles.R")

datos <- readRDS(ruta_datos("procesado", "c50.rds"))
datos[, `:=`(
  uti = fifelse(uti_dias > 0, "Con UCI", "Sin UCI"),
  obito = fifelse(morte == 1, "Óbito", "Vivo"),
  tramo_dias = cut(dias_perm, breaks = c(-1, 0, 3, 7, 14, 30, Inf),
                   labels = c("0", "1-3", "4-7", "8-14", "15-30", ">30"))
)]

resumen <- function(x) {
  x <- x[is.finite(x)]
  c(n = length(x), media = mean(x), sd = sd(x), mediana = median(x),
    p25 = unname(quantile(x, .25)), p75 = unname(quantile(x, .75)),
    p90 = unname(quantile(x, .90)), p99 = unname(quantile(x, .99)),
    maximo = max(x),
    cv = sd(x) / mean(x),
    asimetria = mean((x - mean(x))^3) / sd(x)^3)
}
tabla_resumen <- as.data.table(t(resumen(datos$val_tot)))
guardar_tabla(tabla_resumen, "resumen_val_tot.csv")

# Cobertura de la descarga.
cob <- fread(ruta_datos("procesado", "cobertura.csv"))
cobertura <- cob[, .(archivos = .N, ufs = uniqueN(uf), registros = sum(registros),
                     c50 = sum(c50),
                     meses = uniqueN(paste(ano, mes)))]
guardar_tabla(cobertura, "cobertura.csv")

# Conteos por año, mes, estado y región.
por_ano <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot),
                     total = sum(val_tot)), by = .(ano_comp)]
guardar_tabla(por_ano, "por_ano.csv")

por_mes <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot)),
                 by = .(ano, mes)][order(ano, mes)]
guardar_tabla(por_mes, "por_mes.csv")

por_uf <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot),
                    p90 = quantile(val_tot, .9), total = sum(val_tot)),
                by = .(uf)][order(-n)]
guardar_tabla(por_uf, "por_uf.csv")

por_region <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot)),
                    by = .(regiao)][order(-n)]
guardar_tabla(por_region, "por_region.csv")

# Perfil del paciente y de la internación.
perfil <- function(var, etiqueta) {
  out <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot),
                   p90 = quantile(val_tot, .9)), by = var][order(-n)]
  setnames(out, var, "categoria")
  out[, variable := etiqueta][]
}
tabla_perfil <- rbindlist(list(
  perfil("sexo_lbl", "Sexo"),
  perfil("faixa_etaria", "Grupo de edad"),
  perfil("raca_lbl", "Raza o color"),
  perfil("car_int_lbl", "Carácter de la internación"),
  perfil("espec_lbl", "Especialidad de la cama"),
  perfil("complex_lbl", "Complejidad"),
  perfil("uti", "Uso de UCI"),
  perfil("obito", "Desenlace"),
  perfil("tramo_dias", "Días de permanencia")
), fill = TRUE)
guardar_tabla(tabla_perfil, "perfil.csv")

# Costo por estado y por hospital.
costo_uf <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot),
                      p90 = quantile(val_tot, .9)), by = .(uf)][order(-mediana)]
guardar_tabla(costo_uf, "costo_uf.csv")

hospitales <- datos[, .(n = .N, media = mean(val_tot), mediana = median(val_tot)),
                    by = .(cnes)][n >= 30][order(-n)]
guardar_tabla(hospitales, "hospitales.csv")

# Valores faltantes de las variables usadas o evaluadas.
vars <- c("idade_final", "sexo_lbl", "raca_lbl", "car_int_lbl", "espec_lbl",
          "complex_lbl", "cnes", "proc_rea", "dias_perm", "uti_dias",
          "diar_acom", "morte", "cid_sec1", "NAT_JUR", "FINANC", "GESTAO")
faltantes <- data.table(
  variable = vars,
  faltantes_pct = sapply(vars, function(v) 100 * mean(is.na(datos[[v]]) |
                                                       datos[[v]] == ""))
)
guardar_tabla(faltantes, "faltantes.csv")

# ---------------------------------------------------------------------------
# Gráficos
# ---------------------------------------------------------------------------
g_mes <- ggplot(por_mes[ano %in% 2024:2025], aes(ano + (mes - 0.5) / 12, n)) +
  geom_line(colour = paleta[1], linewidth = 0.8) +
  geom_point(colour = paleta[1], size = 1.6) +
  scale_x_continuous(breaks = 2024:2026, labels = 2024:2026) +
  labs(title = "Internaciones por C50 según mes de ingreso",
       x = NULL, y = "Internaciones") +
  tema_taller()
guardar_fig(g_mes, "internaciones_mes.png")

g_val <- ggplot(datos, aes(val_tot)) +
  geom_histogram(bins = 60, fill = paleta[2], colour = "white", linewidth = 0.2) +
  scale_x_log10(labels = scales::label_number(big.mark = ".", decimal.mark = ",")) +
  labs(title = "Distribución del costo total por internación",
       subtitle = "Escala logarítmica; la línea marca la mediana",
       x = "VAL_TOT (R$, escala log)", y = "Internaciones") +
  geom_vline(xintercept = median(datos$val_tot), linetype = "dashed",
             colour = paleta[6]) +
  tema_taller()
guardar_fig(g_val, "distribucion_costo.png")

g_uf <- ggplot(costo_uf, aes(reorder(uf, mediana), mediana)) +
  geom_col(fill = paleta[1]) +
  coord_flip() +
  labs(title = "Costo mediano por internación según estado",
       x = NULL, y = "Mediana de VAL_TOT (R$)") +
  tema_taller()
guardar_fig(g_uf, "costo_uf.png", ancho = 7, alto = 6)

g_dias <- datos[, .(n = .N, mediana = median(val_tot)), by = tramo_dias][order(tramo_dias)]
g_dias <- ggplot(g_dias, aes(tramo_dias, mediana)) +
  geom_col(fill = paleta[3]) +
  geom_text(aes(label = scales::number(mediana, big.mark = ".", decimal.mark = ",", accuracy = 1)),
            vjust = -0.3, size = 3) +
  labs(title = "Costo mediano según días de permanencia",
       x = "Días", y = "Mediana de VAL_TOT (R$)") +
  tema_taller()
guardar_fig(g_dias, "costo_dias.png")

g_edad <- ggplot(datos, aes(idade_final)) +
  geom_histogram(bins = 40, fill = paleta[1], colour = "white", linewidth = 0.2) +
  labs(title = "Edad de las pacientes al ingreso",
       x = "Edad (años)", y = "Internaciones") +
  tema_taller()
guardar_fig(g_edad, "edad.png")

g_uti <- ggplot(datos[, .(n = .N, mediana = median(val_tot)), by = uti],
                aes(uti, mediana)) +
  geom_col(fill = paleta[6]) +
  labs(title = "Costo mediano según uso de UCI",
       x = NULL, y = "Mediana de VAL_TOT (R$)") +
  tema_taller()
guardar_fig(g_uti, "costo_uti.png")

message("Descriptivo listo: ", nrow(datos), " internaciones C50")
