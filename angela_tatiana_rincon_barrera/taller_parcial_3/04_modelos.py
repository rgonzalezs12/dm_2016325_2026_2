"""04_modelos.py

Variables proxy, entrenamiento y comparación de modelos, evaluación con WAPE
e interpretación del modelo final con SHAP.

Entrada:  datos/procesados/fractura_femur.parquet (de 03_limpieza.py)
Salida:   salidas/tablas/*.csv, salidas/figuras/*.png, modelos/ (no se sube)

Uso: python 04_modelos.py   (desde la carpeta taller_3)
"""

import json
from pathlib import Path

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import shap
import xgboost as xgb
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import HistGradientBoostingRegressor, RandomForestRegressor
from sklearn.linear_model import Ridge
from sklearn.metrics import mean_absolute_error, r2_score
from sklearn.model_selection import KFold, train_test_split
from sklearn.preprocessing import OneHotEncoder, OrdinalEncoder, StandardScaler

import funciones as fn

SEMILLA = 2026
TABLAS = Path("salidas/tablas")
FIGURAS = Path("salidas/figuras")
MODELOS = Path("modelos")
for p in (TABLAS, FIGURAS, MODELOS):
    p.mkdir(parents=True, exist_ok=True)

df = pd.read_parquet("datos/procesados/fractura_femur.parquet")
y = df["VAL_TOT"].to_numpy()

# --------------------------------------------------------------------------
# 1. Variables proxy del costo
# --------------------------------------------------------------------------

candidatas = ["VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "VAL_SH_FED",
              "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "QT_DIARIAS", "dias_uci",
              "dias_estancia"]
filas = []
for c in candidatas:
    if c not in df.columns:
        continue
    x = pd.to_numeric(df[c], errors="coerce")
    if x.notna().sum() == 0 or x.nunique() <= 1:
        filas.append({"variable": c, "pct_distinto_de_cero": 0.0,
                      "spearman_con_val_tot": np.nan, "pearson_con_val_tot": np.nan})
        continue
    filas.append({"variable": c,
                  "pct_distinto_de_cero": round(100 * (x.fillna(0) != 0).mean(), 2),
                  "spearman_con_val_tot": round(x.corr(df["VAL_TOT"], method="spearman"), 3),
                  "pearson_con_val_tot": round(x.corr(df["VAL_TOT"]), 3)})
correlaciones = pd.DataFrame(filas)

def col(nombre):
    return pd.to_numeric(df[nombre], errors="coerce").fillna(0) if nombre in df.columns else 0

suma_sh_sp = col("VAL_SH") + col("VAL_SP")
suma_complementos = suma_sh_sp + col("VAL_SH_FED") + col("VAL_SP_FED") + col("VAL_SH_GES") + col("VAL_SP_GES")
tasa = df["VAL_TOT"] / col("US_TOT").replace(0, np.nan)

relaciones = {
    "pct_val_tot_igual_sh_mas_sp": round(100 * (np.abs(df["VAL_TOT"] - suma_sh_sp) < 0.01).mean(), 2),
    "pct_val_tot_igual_sh_sp_complementos": round(100 * (np.abs(df["VAL_TOT"] - suma_complementos) < 0.01).mean(), 2),
    "val_tot_sobre_us_tot_mediana": round(float(tasa.median()), 4),
    "val_tot_sobre_us_tot_cv_pct": round(float(100 * tasa.std() / tasa.mean()), 3),
    "pct_val_uti_menor_igual_val_sh": round(100 * (col("VAL_UTI") <= col("VAL_SH") + 0.01).mean(), 2),
}

# --------------------------------------------------------------------------
# 2. Variables del modelo
# --------------------------------------------------------------------------

categoricas = ["sexo", "raza_color", "caracter_inter", "especialidad", "complejidad",
               "naturaleza", "gestion", "desenlace", "tipo_uci", "uf", "region",
               "dia_semana", "subcategoria_s72", "capitulo_diag_sec1", "procedimiento",
               "grupo_edad"]
numericas = ["edad", "dias_estancia", "dias_uci", "uso_uci", "murio", "fuera_municipio",
             "fuera_estado", "mes", "fin_de_semana", "n_diag_secundarios", "caida_registrada",
             "proc_cambiado", "acompanante", "infeccion_hosp", "volumen_hospital",
             "costo_hist_hospital"]
if df["camas_total"].notna().any():
    numericas += ["camas_total", "camas_uci"]

proxy_monetarias = [c for c in ["VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "VAL_SH_FED",
                                "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"] if c in df.columns]

cnes = df["CNES"].astype("string").str.strip()
log_y = np.log(y)

X = df[[c for c in categoricas + numericas if c != "costo_hist_hospital"]].copy()
for c in categoricas:
    X[c] = X[c].astype("string").fillna("Sin dato").astype(str)
for c in numericas:
    if c != "costo_hist_hospital":
        X[c] = pd.to_numeric(X[c], errors="coerce")

idx = np.arange(len(df))
idx_train, idx_test = train_test_split(idx, test_size=0.2, random_state=SEMILLA)
idx_fit, idx_val = train_test_split(idx_train, test_size=0.15, random_state=SEMILLA)


def agregar_costo_hospital(X_df, cnes_series, log_target, train_idx, eval_idx_list, m=20, n_splits=5):
    """Media suavizada de log(VAL_TOT) por CNES fuera de pliegue en train y global en eval."""
    cnes_tr = cnes_series.iloc[train_idx].to_numpy()
    y_tr = log_target[train_idx]
    media_global = float(y_tr.mean())

    oof = np.empty(len(train_idx), dtype=float)
    kf = KFold(n_splits=n_splits, shuffle=True, random_state=SEMILLA)
    for fit_pos, val_pos in kf.split(train_idx):
        s = pd.Series(y_tr[fit_pos]).groupby(cnes_tr[fit_pos]).agg(["sum", "count"])
        mg = float(y_tr[fit_pos].mean())
        mapa = (s["sum"] + m * mg) / (s["count"] + m)
        oof[val_pos] = pd.Series(cnes_tr[val_pos]).map(mapa).fillna(mg).to_numpy()

    s_full = pd.Series(y_tr).groupby(cnes_tr).agg(["sum", "count"])
    mapa_full = (s_full["sum"] + m * media_global) / (s_full["count"] + m)

    res = X_df.copy()
    res["costo_hist_hospital"] = np.nan
    col_pos = res.columns.get_loc("costo_hist_hospital")
    res.iloc[train_idx, col_pos] = oof
    for ev_idx in eval_idx_list:
        cnes_ev = cnes_series.iloc[ev_idx]
        res.iloc[ev_idx, col_pos] = cnes_ev.map(mapa_full).fillna(media_global).to_numpy()
    return res


def preprocesador(cat, num, escalar=False):
    pasos = [("cat", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=30,
                                   sparse_output=True), cat)]
    pasos.append(("num", StandardScaler() if escalar else "passthrough", num))
    return ColumnTransformer(pasos, sparse_threshold=1.0)


def metricas(nombre, y_obs, y_pred):
    return {"modelo": nombre,
            "WAPE_%": round(fn.wape(y_obs, y_pred), 2),
            "MAE": round(mean_absolute_error(y_obs, y_pred), 1),
            "RMSE": round(float(np.sqrt(np.mean((y_obs - y_pred) ** 2))), 1),
            "R2": round(r2_score(y_obs, y_pred), 3),
            "R2_log": round(r2_score(np.log(y_obs), np.log(np.maximum(y_pred, 1))), 3)}


def entrenar_xgb(X_df, cat, num, train_idx, val_idx, test_idx, usar_log=True,
                 rondas=3000, max_depth=8, learning_rate=0.05, min_child_weight=5,
                 subsample=0.8, colsample_bytree=0.8, reg_lambda=1.0, ponderar=False):
    pre = preprocesador(cat, num)
    Xtr = pre.fit_transform(X_df.iloc[train_idx])
    Xva = pre.transform(X_df.iloc[val_idx])
    Xte = pre.transform(X_df.iloc[test_idx])
    objetivo = "reg:squarederror" if usar_log else "reg:absoluteerror"
    y_tr = np.log(y[train_idx]) if usar_log else y[train_idx]
    y_va = np.log(y[val_idx]) if usar_log else y[val_idx]
    sw_tr = y[train_idx] if ponderar else None
    sw_va = y[val_idx] if ponderar else None
    kw = {} if usar_log else {"base_score": float(np.median(y_tr))}
    modelo = xgb.XGBRegressor(n_estimators=rondas, learning_rate=learning_rate, max_depth=max_depth,
                              min_child_weight=min_child_weight, subsample=subsample,
                              colsample_bytree=colsample_bytree, reg_lambda=reg_lambda,
                              objective=objetivo, tree_method="hist", early_stopping_rounds=100,
                              random_state=SEMILLA, n_jobs=-1, **kw)
    modelo.fit(Xtr, y_tr, sample_weight=sw_tr, eval_set=[(Xva, y_va)], verbose=False)
    pred_va = np.exp(modelo.predict(Xva)) if usar_log else np.maximum(modelo.predict(Xva), 1.0)
    pred_te = np.exp(modelo.predict(Xte)) if usar_log else np.maximum(modelo.predict(Xte), 1.0)
    return modelo, pre, pred_va, pred_te


# --------------------------------------------------------------------------
# 3. Modelos: lineal, Random Forest y XGBoost (búsqueda en validación)
# --------------------------------------------------------------------------

resultados = []
y_test = y[idx_test]
y_val = y[idx_val]

# Matrices con costo histórico del hospital:
# - Para Ridge y RF final (entrenan en idx_train): OOF en idx_train, medias de idx_train en idx_test
# - Para búsqueda en validación (entrena en idx_fit): OOF en idx_fit, medias de idx_fit en idx_val
#   y medias de idx_train en idx_test para evaluar sin fuga
X_full = agregar_costo_hospital(X, cnes, log_y, idx_train, [idx_test])
X_tune = agregar_costo_hospital(X, cnes, log_y, idx_fit, [idx_val])
X_tune_test = X_tune.copy()
X_tune_test.iloc[idx_test, X_tune_test.columns.get_loc("costo_hist_hospital")] = (
    X_full.iloc[idx_test]["costo_hist_hospital"].to_numpy()
)

# 3.1 regresión lineal regularizada (Ridge) sobre log(VAL_TOT), con recorte de predicción
X_lin = X_full.copy()
X_lin[numericas] = X_lin[numericas].fillna(X_lin[numericas].iloc[idx_train].median())
pre_lin = preprocesador(categoricas, numericas, escalar=True)
Xtr_lin = pre_lin.fit_transform(X_lin.iloc[idx_train])
log_y_train = np.log(y[idx_train])
ridge = Ridge(alpha=1.0).fit(Xtr_lin, log_y_train)
pred_log_lin = np.clip(ridge.predict(pre_lin.transform(X_lin.iloc[idx_test])),
                       log_y_train.min(), log_y_train.max())
pred_lin = np.exp(pred_log_lin)
resultados.append(metricas("Regresión lineal (Ridge, log)", y_test, pred_lin))

# 3.2 Random Forest sobre log(VAL_TOT): búsqueda pequeña en validación (idx_fit -> idx_val)
X_rf_tune = X_tune.copy()
X_rf_tune[numericas] = X_rf_tune[numericas].fillna(X_rf_tune[numericas].iloc[idx_fit].median())
pre_rf_tune = preprocesador(categoricas, numericas)
Xtr_rf_tune = pre_rf_tune.fit_transform(X_rf_tune.iloc[idx_fit]).toarray().astype(np.float32)
Xva_rf_tune = pre_rf_tune.transform(X_rf_tune.iloc[idx_val]).toarray().astype(np.float32)

grid_rf = [
    {"n_estimators": 300, "max_depth": 32, "min_samples_leaf": 2, "max_features": 0.4, "peso": "none"},
    {"n_estimators": 300, "max_depth": None, "min_samples_leaf": 2, "max_features": 0.6, "peso": "none"},
    {"n_estimators": 300, "max_depth": None, "min_samples_leaf": 2, "max_features": 0.6, "peso": "sqrt"},
    {"n_estimators": 300, "max_depth": None, "min_samples_leaf": 1, "max_features": 0.6, "peso": "sqrt"},
]
mejor_rf = None
for cfg in grid_rf:
    params = {k: v for k, v in cfg.items() if k != "peso"}
    sw = np.sqrt(y[idx_fit]) if cfg["peso"] == "sqrt" else None
    rf_cand = RandomForestRegressor(
        **params, max_samples=min(1.0, 120_000 / len(idx_fit)),
        n_jobs=-1, random_state=SEMILLA,
    )
    rf_cand.fit(Xtr_rf_tune, np.log(y[idx_fit]), sample_weight=sw)
    wape_val = fn.wape(y_val, np.exp(rf_cand.predict(Xva_rf_tune)))
    print(f"RF val WAPE={wape_val:.2f}% | {cfg}", flush=True)
    if mejor_rf is None or wape_val < mejor_rf["wape_val"]:
        mejor_rf = {"wape_val": wape_val, "cfg": cfg}

pre_rf = preprocesador(categoricas, numericas)
Xtr_rf = pre_rf.fit_transform(X_lin.iloc[idx_train]).toarray().astype(np.float32)
Xte_rf = pre_rf.transform(X_lin.iloc[idx_test]).toarray().astype(np.float32)
rf_params_clean = {k: v for k, v in mejor_rf["cfg"].items() if k != "peso"}
rf_final_params = {**rf_params_clean, "n_estimators": 400}
sw_rf_full = np.sqrt(y[idx_train]) if mejor_rf["cfg"]["peso"] == "sqrt" else None
rf = RandomForestRegressor(
    **rf_final_params, max_samples=min(1.0, 150_000 / len(idx_train)),
    n_jobs=-1, random_state=SEMILLA,
)
rf.fit(Xtr_rf, np.log(y[idx_train]), sample_weight=sw_rf_full)
pred_rf = np.exp(rf.predict(Xte_rf))
resultados.append(metricas("Random Forest (log)", y_test, pred_rf))

# 3.3 XGBoost: búsqueda en validación (escala log vs reg:absoluteerror sin log)
grid_xgb_log = [
    {"rondas": 3000, "max_depth": 8, "learning_rate": 0.03, "min_child_weight": 10, "ponderar": False},
    {"rondas": 3000, "max_depth": 8, "learning_rate": 0.03, "min_child_weight": 10, "subsample": 0.85, "colsample_bytree": 0.9, "reg_lambda": 2.0, "ponderar": True},
    {"rondas": 3000, "max_depth": 9, "learning_rate": 0.03, "min_child_weight": 10, "subsample": 0.85, "colsample_bytree": 0.9, "reg_lambda": 2.0, "ponderar": True},
]
grid_xgb_abs = [
    {"rondas": 3500, "max_depth": 8, "learning_rate": 0.08, "min_child_weight": 10},
    {"rondas": 3500, "max_depth": 9, "learning_rate": 0.05, "min_child_weight": 10},
    {"rondas": 3500, "max_depth": 9, "learning_rate": 0.05, "min_child_weight": 5},
]

mejor_xgb_log = None
for params in grid_xgb_log:
    m_cand, p_cand, p_va, p_te = entrenar_xgb(
        X_tune_test, categoricas, numericas, idx_fit, idx_val, idx_test, usar_log=True, **params
    )
    wape_val = fn.wape(y_val, p_va)
    print(f"XGB log val WAPE={wape_val:.2f}% | {params}", flush=True)
    if mejor_xgb_log is None or wape_val < mejor_xgb_log["wape_val"]:
        mejor_xgb_log = {"wape_val": wape_val, "params": params, "usar_log": True,
                         "modelo": m_cand, "pre": p_cand, "pred_te": p_te}

mejor_xgb_abs = None
for params in grid_xgb_abs:
    m_cand, p_cand, p_va, p_te = entrenar_xgb(
        X_tune_test, categoricas, numericas, idx_fit, idx_val, idx_test, usar_log=False, **params
    )
    wape_val = fn.wape(y_val, p_va)
    print(f"XGB abs val WAPE={wape_val:.2f}% | {params}", flush=True)
    if mejor_xgb_abs is None or wape_val < mejor_xgb_abs["wape_val"]:
        mejor_xgb_abs = {"wape_val": wape_val, "params": params, "usar_log": False,
                         "modelo": m_cand, "pre": p_cand, "pred_te": p_te}

if mejor_xgb_abs["wape_val"] < mejor_xgb_log["wape_val"]:
    mejor_xgb, alt_xgb = mejor_xgb_abs, mejor_xgb_log
    nombre_xgb_final = "XGBoost (reg:absoluteerror)"
    nombre_xgb_alt = "XGBoost alternativo (log)"
else:
    mejor_xgb, alt_xgb = mejor_xgb_log, mejor_xgb_abs
    nombre_xgb_final = "XGBoost (log)"
    nombre_xgb_alt = "XGBoost alternativo (reg:absoluteerror, sin log)"

xgb_final = mejor_xgb["modelo"]
pre_final = mejor_xgb["pre"]
pred_xgb = mejor_xgb["pred_te"]
xgb_usa_log = mejor_xgb["usar_log"]
xgb_params_final = mejor_xgb["params"]
resultados.append(metricas(nombre_xgb_final, y_test, pred_xgb))

# 3.3b HistGradientBoosting (loss='absolute_error') sin log: búsqueda en validación
pre_hgb_tune = ColumnTransformer([
    ("cat", OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1, encoded_missing_value=-2), categoricas),
    ("num", "passthrough", numericas),
])
Xtr_hgb_tune = pre_hgb_tune.fit_transform(X_tune.iloc[idx_fit])
Xva_hgb_tune = pre_hgb_tune.transform(X_tune.iloc[idx_val])
cat_idx_hgb = list(range(len(categoricas)))
grid_hgb = [
    {"max_iter": 2000, "learning_rate": 0.05, "max_leaf_nodes": 127, "min_samples_leaf": 30, "l2_regularization": 1.0},
    {"max_iter": 2000, "learning_rate": 0.03, "max_leaf_nodes": 255, "min_samples_leaf": 30, "l2_regularization": 2.0},
]
mejor_hgb = None
for params in grid_hgb:
    hgb_cand = HistGradientBoostingRegressor(
        **params, loss="absolute_error", categorical_features=cat_idx_hgb,
        early_stopping=True, validation_fraction=0.1, n_iter_no_change=50, random_state=SEMILLA,
    )
    hgb_cand.fit(Xtr_hgb_tune, y[idx_fit])
    wape_val = fn.wape(y_val, np.maximum(hgb_cand.predict(Xva_hgb_tune), 1.0))
    print(f"HGB abs val WAPE={wape_val:.2f}% | {params}", flush=True)
    if mejor_hgb is None or wape_val < mejor_hgb["wape_val"]:
        mejor_hgb = {"wape_val": wape_val, "params": params}

pre_hgb = ColumnTransformer([
    ("cat", OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1, encoded_missing_value=-2), categoricas),
    ("num", "passthrough", numericas),
])
Xtr_hgb = pre_hgb.fit_transform(X_full.iloc[idx_train])
Xte_hgb = pre_hgb.transform(X_full.iloc[idx_test])
hgb_final = HistGradientBoostingRegressor(
    **mejor_hgb["params"], loss="absolute_error", categorical_features=cat_idx_hgb,
    early_stopping=True, validation_fraction=0.1, n_iter_no_change=50, random_state=SEMILLA,
)
hgb_final.fit(Xtr_hgb, y[idx_train])
pred_hgb = np.maximum(hgb_final.predict(Xte_hgb), 1.0)
resultados.append(metricas("HistGradientBoosting (absolute_error)", y_test, pred_hgb))

# 3.4 comparaciones para la discusión de variables proxy
X_proxy = pd.concat([X_tune_test, df[proxy_monetarias].apply(pd.to_numeric, errors="coerce")], axis=1)
_, _, _, pred_proxy = entrenar_xgb(X_proxy, categoricas, numericas + proxy_monetarias,
                                   idx_fit, idx_val, idx_test, usar_log=True, rondas=1500)
resultados.append(metricas("XGBoost CON variables proxy (no válido)", y_test, pred_proxy))

sin_proc = [c for c in categoricas if c != "procedimiento"]
_, _, _, pred_sin_proc = entrenar_xgb(X_tune_test, sin_proc, numericas, idx_fit, idx_val, idx_test,
                                      usar_log=xgb_usa_log, **xgb_params_final)
resultados.append(metricas("XGBoost sin el procedimiento realizado", y_test, pred_sin_proc))

sin_dias = [c for c in numericas if c not in ("dias_estancia", "dias_uci")]
_, _, _, pred_sin_dias = entrenar_xgb(X_tune_test, categoricas, sin_dias, idx_fit, idx_val, idx_test,
                                      usar_log=xgb_usa_log, **xgb_params_final)
resultados.append(metricas("XGBoost sin días de estancia ni de UCI", y_test, pred_sin_dias))

resultados.append(metricas(nombre_xgb_alt, y_test, alt_xgb["pred_te"]))

tabla_metricas = pd.DataFrame(resultados)
tabla_metricas.to_csv(TABLAS / "metricas_modelos.csv", index=False)
print(tabla_metricas.to_string(index=False))

# --------------------------------------------------------------------------
# 4. Confiabilidad del modelo final
# --------------------------------------------------------------------------

prueba = df.iloc[idx_test][["VAL_TOT", "region", "uso_uci", "desenlace", "subcategoria_s72",
                            "procedimiento", "anio", "grupo_edad"]].copy()
prueba["prediccion"] = pred_xgb
prueba["error_abs"] = np.abs(prueba["VAL_TOT"] - prueba["prediccion"])


def wape_por(grupo):
    g = prueba.groupby(grupo, observed=True).agg(
        internaciones=("VAL_TOT", "size"), costo_obs=("VAL_TOT", "sum"),
        error=("error_abs", "sum")).reset_index()
    g["WAPE_%"] = (100 * g["error"] / g["costo_obs"]).round(2)
    g.insert(0, "variable", grupo)
    return g.rename(columns={grupo: "categoria"})[["variable", "categoria", "internaciones", "WAPE_%"]]


wape_grupos = pd.concat([wape_por(g) for g in ["region", "uso_uci", "desenlace",
                                                "subcategoria_s72", "grupo_edad"]])
wape_grupos.to_csv(TABLAS / "wape_por_grupo.csv", index=False)

# validación temporal: entrenar con 2024 y evaluar en 2025
anio = df["anio"].to_numpy()
idx_2024 = idx[anio == 2024]
idx_2025 = idx[anio == 2025]
if len(idx_2024) > 1000 and len(idx_2025) > 1000:
    i_fit, i_val = train_test_split(idx_2024, test_size=0.15, random_state=SEMILLA)
    X_temp = agregar_costo_hospital(X, cnes, log_y, i_fit, [i_val, idx_2025])
    _, _, _, pred_t = entrenar_xgb(X_temp, categoricas, numericas, i_fit, i_val, idx_2025,
                                   usar_log=xgb_usa_log, **xgb_params_final)
    temporal = metricas("XGBoost: entrena 2024, evalúa 2025", y[idx_2025], pred_t)
else:
    temporal = {"modelo": "Validación temporal no disponible"}

# error por internación (distribución de errores relativos)
rel = prueba["error_abs"] / prueba["VAL_TOT"]
confiabilidad = {
    "n_entrenamiento": int(len(idx_train)),
    "n_prueba": int(len(idx_test)),
    "rondas_xgb": int(xgb_final.best_iteration + 1),
    "xgb_usa_log": bool(xgb_usa_log),
    "xgb_params": xgb_params_final,
    "rf_params": mejor_rf["cfg"],
    "wape_val_rf": round(float(mejor_rf["wape_val"]), 2),
    "wape_val_hgb": round(float(mejor_hgb["wape_val"]), 2),
    "wape_val_xgb_log": round(float(mejor_xgb_log["wape_val"]), 2),
    "wape_val_xgb_abs": round(float(mejor_xgb_abs["wape_val"]), 2),
    "pct_prueba_error_menor_10": round(100 * (rel < 0.10).mean(), 1),
    "pct_prueba_error_menor_25": round(100 * (rel < 0.25).mean(), 1),
    "costo_total_obs_prueba": round(float(prueba["VAL_TOT"].sum()), 0),
    "costo_total_pred_prueba": round(float(prueba["prediccion"].sum()), 0),
    "temporal": temporal,
    "relaciones_proxy": relaciones,
}
with open(TABLAS / "confiabilidad.json", "w", encoding="utf-8") as f:
    json.dump(confiabilidad, f, ensure_ascii=False, indent=2)
correlaciones.to_csv(TABLAS / "proxies_correlaciones.csv", index=False)

fig, ax = plt.subplots(figsize=(6, 5))
ax.scatter(prueba["VAL_TOT"], prueba["prediccion"], s=4, alpha=0.3, color="#0072B2")
lim = [prueba[["VAL_TOT", "prediccion"]].min().min(), prueba[["VAL_TOT", "prediccion"]].max().max()]
ax.plot(lim, lim, color="#b2182b", lw=1)
ax.set_xscale("log"); ax.set_yscale("log")
ax.set_xlabel("Costo observado (R$, escala log)"); ax.set_ylabel("Costo predicho (R$, escala log)")
ax.set_title("Modelo final: observado frente a predicho (prueba)")
fig.tight_layout(); fig.savefig(FIGURAS / "observado_vs_predicho.png", dpi=150); plt.close(fig)

# --------------------------------------------------------------------------
# 5. SHAP del modelo final
# --------------------------------------------------------------------------

nombres = []
for n in pre_final.get_feature_names_out():
    n = n.replace("cat__", "").replace("num__", "")
    nombres.append(n)
nombres = np.array(nombres)

rng = np.random.default_rng(SEMILLA)
muestra = rng.choice(idx_test, size=min(3000, len(idx_test)), replace=False)
X_muestra = pre_final.transform(X_tune_test.iloc[muestra])
X_muestra_denso = X_muestra.toarray() if hasattr(X_muestra, "toarray") else X_muestra

explicador = shap.TreeExplainer(xgb_final)
valores = explicador(X_muestra_denso)
valores.feature_names = list(nombres)

# importancia por variable original (suma de las columnas one-hot)
original = []
for n in nombres:
    base = next((c for c in categoricas if n.startswith(c + "_")), n)
    original.append(base)
imp = (pd.DataFrame(np.abs(valores.values), columns=nombres).mean()
       .groupby(original).sum().sort_values(ascending=False))
imp.rename("media_abs_shap").reset_index().rename(columns={"index": "variable"}).to_csv(
    TABLAS / "importancia_shap_por_variable.csv", index=False)

plt.figure()
shap.plots.bar(valores, max_display=15, show=False)
escala_shap = "escala log del costo" if xgb_usa_log else "en R$"
plt.title(f"Importancia global (media |SHAP|, {escala_shap})")
plt.tight_layout(); plt.savefig(FIGURAS / "shap_importancia.png", dpi=150, bbox_inches="tight"); plt.close()

plt.figure()
shap.plots.beeswarm(valores, max_display=15, show=False)
plt.title("Beeswarm SHAP")
plt.tight_layout(); plt.savefig(FIGURAS / "shap_beeswarm.png", dpi=150, bbox_inches="tight"); plt.close()

dependencias = [v for v in ["dias_estancia", "edad", "dias_uci", "costo_hist_hospital"] if v in nombres]
for v in dependencias[:3]:
    plt.figure()
    shap.plots.scatter(valores[:, v], color=valores, show=False)
    plt.title(f"Dependencia SHAP: {v}")
    plt.tight_layout(); plt.savefig(FIGURAS / f"shap_dependencia_{v}.png", dpi=150, bbox_inches="tight"); plt.close()

# explicación individual: la internación más cara y la más barata de la muestra
costo_muestra = y[muestra]
casos = {"alto": int(np.argmax(costo_muestra)), "bajo": int(np.argmin(costo_muestra))}
filas_casos = []
for etiqueta, pos in casos.items():
    plt.figure()
    shap.plots.waterfall(valores[pos], max_display=12, show=False)
    plt.title(f"Internación de costo {etiqueta}: R$ {costo_muestra[pos]:,.0f}".replace(",", "."))
    plt.tight_layout(); plt.savefig(FIGURAS / f"shap_caso_{etiqueta}.png", dpi=150, bbox_inches="tight"); plt.close()
    fila = df.iloc[muestra[pos]]
    contrib = pd.Series(valores.values[pos], index=nombres).sort_values(key=np.abs, ascending=False).head(5)
    pred_caso = float(valores.base_values[pos] + valores.values[pos].sum())
    costo_pred_caso = float(np.exp(pred_caso)) if xgb_usa_log else float(max(pred_caso, 1.0))
    filas_casos.append({
        "caso": etiqueta, "costo_observado": round(float(costo_muestra[pos]), 2),
        "costo_predicho": round(costo_pred_caso, 2),
        "edad": fila["edad"], "dias_estancia": fila["dias_estancia"], "dias_uci": fila["dias_uci"],
        "procedimiento": fila["procedimiento"], "subcategoria": fila["subcategoria_s72"],
        "desenlace": fila["desenlace"], "uf": fila["uf"],
        "principales_aportes": "; ".join(f"{k} ({v:+.2f})" for k, v in contrib.items()),
    })
pd.DataFrame(filas_casos).to_csv(TABLAS / "shap_casos_individuales.csv", index=False)

xgb_final.save_model(MODELOS / "xgb_final.json")
print("Listo. WAPE modelo final:", tabla_metricas.loc[2, "WAPE_%"], "%")
