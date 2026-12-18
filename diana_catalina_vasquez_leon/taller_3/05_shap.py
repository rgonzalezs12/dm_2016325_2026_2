"""05_shap.py: interpretación del modelo final con valores SHAP.
Los valores SHAP se calculan con el propio LightGBM (pred_contrib=True, SHAP exacto para árboles);
la librería shap se usa para los gráficos. Muestra de 20.000 casos de prueba.
Salidas: salidas/shap_*.png, salidas/shap_ranking.csv, salidas/shap_casos.csv"""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import lightgbm as lgb
import shap
from common import DATA, SALIDAS, NUMS, make_X

df = pd.read_parquet(DATA / "k35_model.parquet").reset_index(drop=True)
X, ns, cs = make_X(df, "FINAL")
booster = lgb.Booster(model_file=str(DATA / "final_model.txt"))
te = np.load(DATA / "test_idx.npy")

Xs = X.loc[te].sample(min(20000, len(te)), random_state=0)
ys = df.loc[Xs.index, "y"]
contrib = booster.predict(Xs, pred_contrib=True)      # n x (variables + 1)
sv, base_val = contrib[:, :-1], float(contrib[0, -1])

Xn = Xs.copy()                                         # categorías -> códigos, solo para graficar
for c in cs:
    Xn[c] = Xn[c].cat.codes

imp = pd.Series(np.abs(sv).mean(0), index=Xs.columns).sort_values(ascending=False)
(imp / imp.sum() * 100).round(2).to_csv(SALIDAS / "shap_ranking.csv", header=["pct_importancia"])
print((imp / imp.sum() * 100).round(1).head(12))

def guardar(nombre):
    plt.tight_layout(); plt.savefig(SALIDAS / nombre, dpi=140, bbox_inches="tight"); plt.close()

shap.summary_plot(sv, Xn, plot_type="bar", show=False, max_display=15); guardar("shap_importancia.png")
shap.summary_plot(sv, Xn, show=False, max_display=15); guardar("shap_beeswarm.png")

# dependencia: las dos variables numéricas más importantes
for v in [c for c in imp.index if c in NUMS][:2]:
    shap.dependence_plot(v, sv, Xn, show=False); guardar(f"shap_dep_{v}.png")

# explicaciones individuales: costo alto (máximo) y bajo (cercano al percentil 10)
casos = {"alto": ys.index.get_loc(ys.idxmax()),
         "bajo": int(np.argmin(np.abs(ys.values - ys.quantile(.10))))}
info = []
for nombre, i in casos.items():
    exp = shap.Explanation(values=sv[i], base_values=base_val,
                           data=Xs.iloc[i].astype(str).values, feature_names=list(Xs.columns))
    shap.plots.waterfall(exp, show=False, max_display=12); guardar(f"shap_caso_{nombre}.png")
    info.append({"caso": nombre, "costo_real": round(float(ys.iloc[i]), 2),
                 "prediccion": round(base_val + float(sv[i].sum()), 2), "valor_base": round(base_val, 2)})
pd.DataFrame(info).to_csv(SALIDAS / "shap_casos.csv", index=False)
print(pd.DataFrame(info))
