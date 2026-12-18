"""04_modelos.py: comparación de modelos (LightGBM y Ridge), escenarios de proxies (A/B/C),
modelo final, estabilidad (3 semillas) y validación temporal (2024 -> 2025).
Entrada : DATA_DIR/k35_model.parquet
Salidas : salidas/resultados_*.csv, DATA_DIR/final_model.txt, DATA_DIR/test_idx.npy"""
import numpy as np
import pandas as pd
import lightgbm as lgb
from sklearn.compose import ColumnTransformer
from sklearn.linear_model import Ridge
from sklearn.model_selection import train_test_split
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler
from common import DATA, SALIDAS, make_X, wape

df = pd.read_parquet(DATA / "k35_model.parquet").reset_index(drop=True)
y = df["y"]

PARAMS = dict(objective="l1", learning_rate=0.03, num_leaves=63, cat_smooth=20, min_data_per_group=30,
              subsample=0.8, subsample_freq=1, colsample_bytree=0.8, verbose=-1)


def ridge_wape(X, ns, cs, tr, te):
    pre = ColumnTransformer([("n", StandardScaler(), ns),
                             ("c", OneHotEncoder(handle_unknown="ignore", min_frequency=20), cs)])
    Xr = X.copy()
    for c in cs:
        Xr[c] = Xr[c].astype(str)
    m = Pipeline([("pre", pre), ("rg", Ridge(alpha=1.0))]).fit(Xr.loc[tr], y.loc[tr])
    return wape(y.loc[te], m.predict(Xr.loc[te]))


# 1) escenarios A (sin procedimiento), B (agrupado), C (completo) y FINAL (B + hospital y municipio)
tr, te = train_test_split(df.index, test_size=0.2, random_state=42)
rows = []
for s in ["A", "B", "C", "FINAL"]:
    X, ns, cs = make_X(df, s)
    m = lgb.LGBMRegressor(n_estimators=600, random_state=42, **{**PARAMS, "learning_rate": 0.05}).fit(X.loc[tr], y.loc[tr])
    rows.append((s, "LightGBM", round(wape(y.loc[te], m.predict(X.loc[te])), 2)))
    rows.append((s, "Ridge", round(ridge_wape(X, ns, cs, tr, te), 2)))
    print(rows[-2:])
pd.DataFrame(rows, columns=["escenario", "modelo", "WAPE_test_%"]).to_csv(SALIDAS / "resultados_escenarios.csv", index=False)

# 2) modelo final: LightGBM, escenario FINAL, con parada temprana
X, ns, cs = make_X(df, "FINAL")
tr2, va = train_test_split(tr, test_size=0.1, random_state=1)
m = lgb.LGBMRegressor(n_estimators=3000, random_state=42, **PARAMS)
m.fit(X.loc[tr2], y.loc[tr2], eval_set=[(X.loc[va], y.loc[va])], eval_metric="l1",
      callbacks=[lgb.early_stopping(100, verbose=False)])
p, yt = m.predict(X.loc[te]), y.loc[te].values
final = {"arboles_usados": m.best_iteration_, "WAPE_test_%": round(wape(yt, p), 2),
         "MAE_test": round(float(np.abs(yt - p).mean()), 2)}
print(final)
pd.Series(final).to_csv(SALIDAS / "resultados_modelo_final.csv", header=["valor"])
m.booster_.save_model(str(DATA / "final_model.txt"))
np.save(DATA / "test_idx.npy", np.asarray(te))
pd.DataFrame({"idx": te, "y": yt, "pred": p}).to_csv(DATA / "pred_test.csv", index=False)

# error por segmento de costo
seg = pd.qcut(yt, [0, .5, .9, .99, 1], labels=["<=p50", "p50-90", "p90-99", "top 1%"])
d = pd.DataFrame({"seg": seg, "err": np.abs(yt - p), "y": yt})
t = d.groupby("seg", observed=True).agg(n=("y", "size"), err=("err", "sum"), costo=("y", "sum"))
t["pct_del_error_total"] = (100 * t["err"] / t["err"].sum()).round(1)
t["wape_segmento"] = (100 * t["err"] / t["costo"]).round(1)
t[["n", "pct_del_error_total", "wape_segmento"]].to_csv(SALIDAS / "resultados_error_segmentos.csv")

# 3) estabilidad (3 particiones aleatorias) y validación temporal
est = []
for s in [1, 2, 3]:
    a, b = train_test_split(df.index, test_size=0.2, random_state=s)
    mm = lgb.LGBMRegressor(n_estimators=3000, random_state=s, **PARAMS).fit(X.loc[a], y.loc[a])
    est.append((f"aleatoria semilla {s}", round(wape(y.loc[b], mm.predict(X.loc[b])), 2)))
anio = pd.to_datetime(df["f_inter"]).dt.year
a, b = df.index[anio == 2024], df.index[anio == 2025]
mt = lgb.LGBMRegressor(n_estimators=3000, random_state=42, **PARAMS).fit(X.loc[a], y.loc[a])
est.append(("temporal 2024 -> 2025", round(wape(y.loc[b], mt.predict(X.loc[b])), 2)))
print(est)
pd.DataFrame(est, columns=["validacion", "WAPE_test_%"]).to_csv(SALIDAS / "resultados_validacion.csv", index=False)
