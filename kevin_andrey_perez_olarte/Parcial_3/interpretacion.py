"""interpretacion.py - Interpretación del modelo final con valores SHAP (sección 4.6).

Genera en salidas/figuras: importancia global (barras), beeswarm, gráficos de dependencia de las variables numéricas más
importantes, efecto promedio por categoría de las categóricas más importantes y la explicación individual (cascada) de una
internación de costo ALTO y una de costo BAJO. Guarda los valores en salidas/tablas.
Los valores SHAP salen de `predict(pred_contrib=True)` de LightGBM (TreeSHAP exacto). Con objetivo gamma/tweedie están en
escala LOGARÍTMICA (efecto multiplicativo sobre el costo); con regresión L2/L1, en reales.
Uso: python interpretacion.py
"""
from __future__ import annotations

import json

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import shap

import config
import modelos

N_SHAP = 8000


def calcular_shap(modelo, X: pd.DataFrame):
    c = modelo.predict(X, pred_contrib=True)
    return c[:, :-1], float(np.mean(c[:, -1]))


def _datos_numericos(X: pd.DataFrame) -> pd.DataFrame:
    Z = X.copy()
    for col in Z.columns:
        if str(Z[col].dtype) == "category":
            Z[col] = Z[col].cat.codes.replace(-1, np.nan)
    return Z.astype(float)


def figuras_shap(modelo, X: pd.DataFrame, y: pd.Series, info: dict, dir_fig=config.DIR_FIGURAS, dir_tab=config.DIR_TABLAS) -> dict:
    dir_fig.mkdir(parents=True, exist_ok=True)
    dir_tab.mkdir(parents=True, exist_ok=True)
    rng = np.random.default_rng(config.SEMILLA)
    idx = rng.choice(len(X), min(N_SHAP, len(X)), replace=False)
    Xs, ys = X.iloc[idx], y.iloc[idx]
    sv, base = calcular_shap(modelo, Xs)
    log = info["objetivo"] in ("gamma", "tweedie")
    unidad = "log(R$)" if log else "R$"
    Zn = _datos_numericos(Xs)
    exp = shap.Explanation(values=sv, base_values=np.full(len(sv), base), data=Zn.values, feature_names=list(Xs.columns))
    imp = pd.DataFrame({"variable": Xs.columns, "shap_abs_medio": np.abs(sv).mean(0)}).sort_values("shap_abs_medio", ascending=False)
    imp["pct"] = 100 * imp.shap_abs_medio / imp.shap_abs_medio.sum()
    imp.to_csv(dir_tab / "shap_importancia.csv", index=False)
    pd.DataFrame(sv, columns=Xs.columns).assign(y=ys.values).to_parquet(dir_tab / "shap_valores_muestra.parquet", index=False)

    plt.figure(figsize=(7.5, 5)); shap.plots.bar(exp, max_display=15, show=False)
    plt.title("Importancia global (|SHAP| medio, " + unidad + ")"); plt.tight_layout(); plt.savefig(dir_fig / "shap_importancia.png"); plt.close()
    plt.figure(figsize=(8, 5.5)); shap.plots.beeswarm(exp, max_display=15, show=False)
    plt.tight_layout(); plt.savefig(dir_fig / "shap_beeswarm.png"); plt.close()

    num = [c for c in imp.variable if str(Xs[c].dtype) != "category"][:3]
    for c in num:
        plt.figure(figsize=(6.5, 4)); shap.plots.scatter(exp[:, c], show=False)
        plt.ylabel(f"SHAP ({unidad})"); plt.tight_layout(); plt.savefig(dir_fig / f"shap_dependencia_{c}.png"); plt.close()
    cat = [c for c in imp.variable if str(Xs[c].dtype) == "category"][:2]
    for c in cat:
        t = pd.DataFrame({"cat": Xs[c].astype(str).values, "shap": sv[:, list(Xs.columns).index(c)]})
        m = t.groupby("cat")["shap"].agg(["mean", "size"]).query("size >= 30").sort_values("mean").tail(15)
        plt.figure(figsize=(6.5, 4)); plt.barh(m.index, m["mean"], color="#0072B2")
        plt.xlabel(f"SHAP medio ({unidad})"); plt.title(f"Efecto medio por categoría: {c}"); plt.tight_layout()
        plt.savefig(dir_fig / f"shap_categoria_{c}.png"); plt.close()

    # ---- explicaciones individuales: costo ALTO (≈P95) y BAJO (≈P5) de la muestra ----
    pred = modelo.predict(Xs)
    casos = {}
    for nombre, q in (("alto", .95), ("bajo", .05)):
        i = int(np.argmin(np.abs(ys.values - np.quantile(ys.values, q))))
        casos[nombre] = i
        plt.figure(figsize=(8, 5)); shap.plots.waterfall(exp[i], max_display=10, show=False)
        plt.tight_layout(); plt.savefig(dir_fig / f"shap_caso_{nombre}.png"); plt.close()
    detalle = []
    for nombre, i in casos.items():
        top = pd.Series(sv[i], index=Xs.columns).sort_values(key=np.abs, ascending=False).head(6)
        detalle.append({"caso": nombre, "costo_real": float(ys.iloc[i]), "prediccion": float(pred[i]),
                        "variables": {k: {"valor": str(Xs.iloc[i][k]), "shap": float(v)} for k, v in top.items()}})
    json.dump({"unidad": unidad, "base": base, "casos": detalle, "top_variables": imp.head(10).variable.tolist()},
              open(dir_tab / "shap_casos.json", "w"), indent=2, ensure_ascii=False)
    return {"importancia": imp, "unidad": unidad, "casos": detalle}


def main() -> None:
    import lightgbm as lgb
    d = pd.read_parquet(config.DATASET_LIMPIO)
    info = json.load(open(config.DIR_TABLAS / "modelo_final.json"))
    modelo = lgb.Booster(model_file=str(config.DIR_MODELOS / "modelo_final.txt"))
    d = d[d.analizable].reset_index(drop=True)
    parte = modelos.particion(d)
    X = modelos.preparar(d, parte)[info["variables"]]
    te = parte == "prueba"
    r = figuras_shap(modelo, X[te], d.loc[te, "VAL_TOT"].astype(float), info)
    print(r["importancia"].head(10).round(3).to_string(index=False))


if __name__ == "__main__":
    main()
