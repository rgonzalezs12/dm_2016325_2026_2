library(data.table)
library(xgboost)
library(shapviz)
library(ggplot2)

int <- readRDS("data/processed/internaciones.rds")
int[, y := VAL_TOTAL]
int[, mes_ingreso := month(fecha_ingreso)]
int[is.na(edad_anos), edad_anos := median(edad_anos, na.rm = TRUE)]
int[, estado := substr(UF_ZI, 1, 2)]

vars <- c("edad_anos", "SEXO", "RACA_COR", "estado", "ESPEC", "CAR_INT",
          "NAT_JUR", "GESTAO", "DIAG_PRINC", "DIAS_PERM", "mes_ingreso")

# Misma matriz que en el modelo
x_all <- as.data.frame(int[, ..vars])
x_all[] <- lapply(x_all, function(col) if (is.character(col)) as.factor(col) else col)
X_all <- model.matrix(~ . - 1, data = x_all)

idx_te <- which(int$ANO_CMPT == "2025")
X_te <- X_all[idx_te, ]

fit <- readRDS("data/processed/modelo_xgb.rds")

# Muestra de 3.000 internaciones de 2025 para que SHAP sea rápido
set.seed(123)
s  <- sample(nrow(X_te), 3000)
Xs <- X_te[s, ]
sv <- shapviz(fit, X_pred = Xs, X = Xs)

dir.create("output", showWarnings = FALSE)

# 1. Importancia global (barras) y beeswarm
p1 <- sv_importance(sv, kind = "bar", max_display = 15)
p2 <- sv_importance(sv, kind = "beeswarm", max_display = 15)
ggsave("output/shap_importancia.png", p1, width = 8, height = 6)
ggsave("output/shap_beeswarm.png", p2, width = 8, height = 6)

# 2. Dependencia de variables relevantes
p3 <- sv_dependence(sv, v = "DIAS_PERM")
p4 <- sv_dependence(sv, v = "edad_anos")
ggsave("output/shap_dep_dias.png", p3, width = 7, height = 5)
ggsave("output/shap_dep_edad.png", p4, width = 7, height = 5)

# 3. una internación cara y una barata
pred_s <- predict(fit, Xs)
i_alta <- which.max(pred_s)
i_baja <- which.min(pred_s)
cat("Predicción alta:", round(pred_s[i_alta]), "| baja:", round(pred_s[i_baja]), "\n")

p5 <- sv_waterfall(sv, row_id = i_alta)
p6 <- sv_waterfall(sv, row_id = i_baja)
ggsave("output/shap_individual_alta.png", p5, width = 8, height = 6)
ggsave("output/shap_individual_baja.png", p6, width = 8, height = 6)

# 4. Tabla con importancia media absoluta
imp <- data.table(variable = colnames(Xs),
                  shap_medio_abs = colMeans(abs(get_shap_values(sv))))
print(imp[order(-shap_medio_abs)])