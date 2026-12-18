"""Interpretación del modelo final con valores SHAP (modelo LightGBM)."""
import joblib, json
import numpy as np, pandas as pd, matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt, shap
from config import *
import sihlib as S

X = pd.read_parquet(DATA_PROC / "i83_analitica.parquet")
X = S.normalize_dtypes(X)
art = joblib.load(OUT / "modelo_final.joblib"); m, cols, obj = art["model"], art["cols"], art["objective"]
P = pd.read_parquet(DATA_PROC / "pred_test.parquet")
Z = S.to_lgb_frame(X, cols).iloc[P["idx"].values].reset_index(drop=True)
y = P["y"].values; pred = P["pred"].values
space = "log(1+VAL_TOT)" if obj == "log" else "R$"

rng = np.random.default_rng(SEED)
samp = rng.choice(len(Z), size=min(5000, len(Z)), replace=False)
expl = shap.TreeExplainer(m); sv = expl.shap_values(Z.iloc[samp]); Zs = Z.iloc[samp]
Zn = Zs.copy()
for c in Zn.columns:
    if str(Zn[c].dtype) == "category": Zn[c] = Zn[c].cat.codes          # solo para colorear el beeswarm
imp = pd.Series(np.abs(sv).mean(0), index=cols).sort_values(ascending=False)
imp.to_csv(TAB / "shap_importancia.csv", header=["mean_abs_shap"])

# 1) importancia global y beeswarm
top = imp.head(15)[::-1]; plt.figure(figsize=(7, 5)); plt.barh(top.index, top.values, color="#1f4e79")
plt.xlabel(f"mean(|SHAP|) en {space}"); plt.title("Importancia global (SHAP)"); plt.tight_layout()
plt.savefig(FIG / "shap_importancia.png", dpi=150); plt.close()
shap.summary_plot(sv, Zn, max_display=15, show=False); plt.title("Beeswarm SHAP (color: valor; categóricas por código)")
plt.tight_layout(); plt.savefig(FIG / "shap_beeswarm.png", dpi=150, bbox_inches="tight"); plt.close()

# 2) dependencia: dos numéricas más influyentes + una categórica (boxplot)
num_top = [c for c in imp.index if str(Zs[c].dtype) != "category"][:2]
for c in num_top:
    j = cols.index(c); plt.figure(figsize=(6, 4))
    plt.scatter(Zs[c], sv[:, j], s=6, alpha=.4, color="#c55a11"); plt.axhline(0, color="gray", lw=.8)
    plt.xlabel(c); plt.ylabel(f"SHAP ({space})"); plt.title(f"Dependencia: {c}"); plt.tight_layout()
    plt.savefig(FIG / f"shap_dependencia_{c}.png", dpi=150); plt.close()
cat_top = [c for c in imp.index if str(Zs[c].dtype) == "category"][:1]
for c in cat_top:
    j = cols.index(c); d = pd.DataFrame({"cat": Zs[c].astype(str).values, "shap": sv[:, j]})
    keep = d.cat.value_counts().head(10).index; d = d[d.cat.isin(keep)]
    order = d.groupby("cat").shap.median().sort_values().index
    plt.figure(figsize=(7, 4)); plt.boxplot([d[d.cat == k].shap for k in order], labels=order, vert=True)
    plt.xticks(rotation=45, ha="right"); plt.ylabel(f"SHAP ({space})"); plt.title(f"Dependencia: {c}"); plt.tight_layout()
    plt.savefig(FIG / f"shap_dependencia_{c}.png", dpi=150); plt.close()

# 3) explicaciones individuales: costo alto y costo bajo (en el conjunto de prueba)
def waterfall(i, name):
    v = expl.shap_values(Z.iloc[[i]])[0]; base = float(np.ravel(expl.expected_value)[0])
    ex = shap.Explanation(values=v, base_values=base, data=Z.iloc[i].astype(str).values, feature_names=cols)
    shap.plots.waterfall(ex, max_display=12, show=False); plt.title(f"{name}: real R$ {y[i]:,.0f} | predicho R$ {pred[i]:,.0f}")
    plt.savefig(FIG / f"shap_individual_{name}.png", dpi=150, bbox_inches="tight"); plt.close()
hi, lo = int(np.argsort(y)[-1]), int(np.argsort(y)[len(y) // 50])      # máximo y percentil 2
waterfall(hi, "costo_alto"); waterfall(lo, "costo_bajo")
json.dump(dict(idx_alto=hi, idx_bajo=lo, y_alto=float(y[hi]), y_bajo=float(y[lo]), p_alto=float(pred[hi]), p_bajo=float(pred[lo]),
               espacio=space), open(TAB / "shap_individuales.json", "w"))

# 4) peso SHAP de los proxies monetarios (evidencia para la sección 4.3): modelo con proxies
FS = S.feature_sets(X); colsA = FS["A_con_proxies_monetarios"]
tr, va, te = S.split_idx(len(X)); ZA = S.to_lgb_frame(X, colsA); yy = X["y"].values
mA, _ = S.fit_lgbm(ZA.iloc[tr], yy[tr], ZA.iloc[va], yy[va], "log")
sa = shap.TreeExplainer(mA).shap_values(ZA.iloc[te[:3000]])
pd.Series(np.abs(sa).mean(0), index=colsA).sort_values(ascending=False).to_csv(TAB / "shap_importancia_escenarioA.csv", header=["mean_abs_shap"])
print(imp.head(10))
