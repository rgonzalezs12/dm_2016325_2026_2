"""Entrenamiento y comparación de modelos, ablación de proxies y robustez temporal."""
import json, joblib
import numpy as np, pandas as pd
from config import *
import sihlib as S

X = pd.read_parquet(DATA_PROC / "i83_analitica.parquet")
X = S.normalize_dtypes(X)
FS = S.feature_sets(X)
tr, va, te = S.split_idx(len(X))
y = X["y"].values
res, preds = [], {}

def run_lgb(cols, obj="log"):
    Z = S.to_lgb_frame(X, cols)
    m, pred = S.fit_lgbm(Z.iloc[tr], y[tr], Z.iloc[va], y[va], obj)
    return m, pred, Z

def evaluate(name, scen, p_va, p_te):
    r = dict(escenario=scen, modelo=name, WAPE_val=S.wape(y[va], p_va)); r.update({f"{k}_test": v for k, v in S.metrics(y[te], p_te).items()})
    res.append(r); preds[(scen, name)] = p_te

# ---- 1) Comparación de modelos en el escenario B (final: sin variables monetarias) ----------
scen = "B_sin_monetarias"; cols = FS[scen]
evaluate("Línea base: mediana", scen, np.full(len(va), np.median(y[tr])), np.full(len(te), np.median(y[tr])))
for kind, label in [("ridge", "Ridge (log VAL_TOT)"), ("rf", "Random Forest")]:
    pipe = S.sk_pipeline(cols, kind); Z = X[cols]
    pipe.fit(Z.iloc[tr], np.log1p(y[tr]) if kind == "ridge" else y[tr])
    f = (lambda a: np.expm1(a)) if kind == "ridge" else (lambda a: a)
    evaluate(label, scen, f(pipe.predict(Z.iloc[va])), f(pipe.predict(Z.iloc[te])))
models = {}
for obj, label in [("log", "LightGBM (log VAL_TOT)"), ("l1", "LightGBM (L1, escala original)")]:
    m, pred, Z = run_lgb(cols, obj); models[label] = (m, pred)
    evaluate(label, scen, pred(Z.iloc[va]), pred(Z.iloc[te]))
R = pd.DataFrame(res); R.to_csv(TAB / "comparacion_modelos.csv", index=False)

# modelo final = menor WAPE de VALIDACIÓN entre los de boosting/RF/Ridge (el test no se usa para elegir)
cand = R[(R.escenario == scen) & (~R.modelo.str.startswith("Línea"))].sort_values("WAPE_val").iloc[0]
final_name = cand.modelo
print("Modelo final:", final_name)
if final_name.startswith("LightGBM"):
    m, pred = models[final_name]; joblib.dump(dict(model=m, cols=cols, name=final_name,
                                                   objective="log" if "log" in final_name else "l1"), OUT / "modelo_final.joblib")
p_te = preds[(scen, final_name)]
lo, hi = S.bootstrap_wape(y[te], p_te)
final = dict(modelo=final_name, escenario=scen, **S.metrics(y[te], p_te), WAPE_IC95=[float(lo), float(hi)],
             n_train=len(tr), n_val=len(va), n_test=len(te), cumple_meta=bool(S.wape(y[te], p_te) < WAPE_GOAL))
json.dump(final, open(TAB / "modelo_final.json", "w"), indent=1, default=float)
pd.DataFrame({"y": y[te], "pred": p_te, "idx": te}).to_parquet(DATA_PROC / "pred_test.parquet")

# ---- 2) Ablación de proxies: mismo modelo (LightGBM log) en los 3 escenarios --------------
abl = []
for sc, cl in FS.items():
    m, pred, Z = run_lgb(cl, "log"); abl.append(dict(escenario=sc, n_variables=len(cl),
        **{k: v for k, v in S.metrics(y[te], pred(Z.iloc[te])).items()}))
pd.DataFrame(abl).to_csv(TAB / "ablacion_proxies.csv", index=False)

# ---- 3) Robustez temporal: entrenar con 2024, probar con 2025 (escenario B) ------------------
yr = X["anio_ingreso"].values; a, b = np.where(yr == 2024)[0], np.where(yr == 2025)[0]
if len(a) > 100 and len(b) > 100:
    rng = np.random.default_rng(SEED); a = rng.permutation(a); k = int(0.9 * len(a))
    Z = S.to_lgb_frame(X, cols)
    m, pred = S.fit_lgbm(Z.iloc[a[:k]], y[a[:k]], Z.iloc[a[k:]], y[a[k:]], "log")
    pd.DataFrame([dict(entrena="2024", prueba="2025", **S.metrics(y[b], pred(Z.iloc[b])))]).to_csv(TAB / "robustez_temporal.csv", index=False)
print(R.round(3).to_string()); print(final)
