"""
07_modelos.py
=============
Entrenamiento, evaluación y comparación de modelos para predecir VAL_TOT.

Diseño de validación
--------------------
- Partición FUERA DE TIEMPO por mes de competencia (ver features.py):
  entrenamiento 2024-01..2025-06, validación 2025-07..2025-09, prueba 2025-10..2025-12.
  La prueba nunca se usa para entrenar ni para elegir hiperparámetros.
- Los hiperparámetros se eligen con la validación; luego el modelo elegido se
  reentrena con entrenamiento + validación y se evalúa UNA vez en prueba.
- Métrica principal: WAPE = 100·Σ|y-ŷ| / Σy. Como WAPE es el MAE dividido por
  una constante, se entrena con pérdida L1 (mediana condicional) cuando el modelo lo permite.

Modelos comparados
------------------
0. Línea base: mediana de VAL_TOT por procedimiento × tipo de UCI (tabla de tarifas "ingenua").
1. Regresión lineal regularizada (Ridge) sobre log(VAL_TOT) con variables one-hot.
2. k vecinos más cercanos (k-NN) sobre variables numéricas estandarizadas.
3. Árbol de decisión (CART).
4. Random Forest.
5. Gradient boosting (LightGBM, pérdida L1)  -> candidato a modelo final.

Salidas: resultados/tablas/modelos_*.csv, resultados/figuras/modelos_*.png,
         data/processed/modelo_final.txt (LightGBM) y predicciones de prueba.
"""
from __future__ import annotations

import json
import time

import lightgbm as lgb
import numpy as np
import pandas as pd
from matplotlib import pyplot as plt
from matplotlib.ticker import FuncFormatter
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import RandomForestRegressor
from sklearn.linear_model import Ridge
from sklearn.neighbors import KNeighborsRegressor
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, OrdinalEncoder, StandardScaler
from sklearn.tree import DecisionTreeRegressor

from estilo import AZUL, NARANJA, TABLAS, TEXTO2, aplicar_estilo, guardar, miles
from features import (CATEGORICAS, ESCENARIOS, FINALES, NUMERICAS, PROC, SEMILLA,
                      alinear_categorias, cargar, matriz, preparar, wape)

aplicar_estilo()


def metricas(y, p, nombre: str, conjunto: str, seg: float | None = None) -> dict:
    y, p = np.asarray(y, float), np.asarray(p, float)
    return dict(modelo=nombre, conjunto=conjunto, WAPE=round(wape(y, p), 2),
                MAE=round(np.mean(np.abs(y - p)), 2), RMSE=round(np.sqrt(np.mean((y - p) ** 2)), 2),
                R2=round(1 - np.sum((y - p) ** 2) / np.sum((y - y.mean()) ** 2), 4),
                MedAPE=round(100 * np.median(np.abs(y - p) / y), 2),
                sesgo_pct=round(100 * (p.sum() - y.sum()) / y.sum(), 2),
                segundos=None if seg is None else round(seg, 1))


def lgb_params(**kw) -> dict:
    p = dict(objective="l1", learning_rate=0.05, num_leaves=255, min_child_samples=30,
             feature_fraction=0.8, bagging_fraction=0.8, bagging_freq=1, lambda_l2=1.0,
             cat_smooth=10, cat_l2=10, max_cat_to_onehot=8, max_bin=255,
             n_jobs=-1, seed=SEMILLA, verbose=-1)
    p.update(kw)
    return p


def entrenar_lgb(Xtr, ytr, Xva, yva, params, rondas=3000):
    dtr = lgb.Dataset(Xtr, ytr, free_raw_data=False)
    dva = lgb.Dataset(Xva, yva, reference=dtr)
    m = lgb.train(params, dtr, rondas, valid_sets=[dva],
                  callbacks=[lgb.early_stopping(150, verbose=False)])
    return m


def ajustar_ridge(tr: pd.DataFrame, va: pd.DataFrame):
    """Ridge sobre log(VAL_TOT) con one-hot; devuelve predicciones en reales y segundos."""
    s = time.time()
    cat_cols, num_cols = CATEGORICAS, NUMERICAS
    ytr = tr["VAL_TOT"].values
    pre = ColumnTransformer([
        ("cat", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=50), cat_cols),
        ("num", make_pipeline(StandardScaler()), num_cols + ["log_dias", "log_uti"]),
    ])
    ridge = make_pipeline(pre, Ridge(alpha=1.0))
    Xr_tr = tr[cat_cols + num_cols].copy()
    Xr_tr[cat_cols] = Xr_tr[cat_cols].astype(str)
    med = Xr_tr[num_cols].median()
    Xr_tr[num_cols] = Xr_tr[num_cols].fillna(med)
    Xr_va = va[cat_cols + num_cols].copy()
    Xr_va[cat_cols] = Xr_va[cat_cols].astype(str)
    Xr_va[num_cols] = Xr_va[num_cols].fillna(med)
    # términos no lineales simples para la regresión lineal
    for X in (Xr_tr, Xr_va):
        X["log_dias"] = np.log1p(X["DIAS_PERM"])
        X["log_uti"] = np.log1p(X["UTI_MES_TO"])
    ridge.fit(Xr_tr, np.log(ytr))
    # se recorta la predicción al rango observado de log(VAL_TOT): sin esto, unos pocos casos con
    # valores extremos en variables continuas extrapolan a costos astronómicos al deshacer el log
    p1 = np.exp(np.clip(ridge.predict(Xr_va), np.log(ytr.min()), np.log(ytr.max())))
    return p1, time.time() - s


def main() -> None:
    t0 = time.time()
    df = cargar()
    tr_mask = df["particion"] == "entrenamiento"
    df = preparar(df, tr_mask)
    tr, va, te = (df[df["particion"] == p] for p in ("entrenamiento", "validacion", "prueba"))
    print({p: len(x) for p, x in [("tr", tr), ("va", va), ("te", te)]})
    pd.DataFrame({"conjunto": ["entrenamiento", "validacion", "prueba"],
                  "competencias": ["2024-01 a 2025-06", "2025-07 a 2025-09", "2025-10 a 2025-12"],
                  "internaciones": [len(tr), len(va), len(te)],
                  "costo_medio": [tr.VAL_TOT.mean(), va.VAL_TOT.mean(), te.VAL_TOT.mean()]}
                 ).round(2).to_csv(TABLAS / "modelos_particion.csv", index=False)

    Xtr, Xva = matriz(tr, FINALES), matriz(va, FINALES)
    Xva = alinear_categorias(Xtr, Xva)
    ytr, yva = tr["VAL_TOT"].values, va["VAL_TOT"].values
    res = []
    preds_va = {}

    # ---- 0. línea base ----------------------------------------------------------
    s = time.time()
    tabla = tr.groupby(["proc_rea_top", "tipo_uti"])["VAL_TOT"].median()
    proc_med = tr.groupby("proc_rea_top")["VAL_TOT"].median()
    p0 = va.join(tabla.rename("p"), on=["proc_rea_top", "tipo_uti"])["p"]
    p0 = p0.fillna(va["proc_rea_top"].map(proc_med)).fillna(np.median(ytr))
    preds_va["0. Línea base (mediana proc. × UCI)"] = p0.values
    res.append(metricas(yva, p0, "0. Línea base (mediana proc. × UCI)", "validación", time.time() - s))

    # ---- muestra para modelos costosos (k-NN, RF, árbol, Ridge) ---------------------
    rng = np.random.RandomState(SEMILLA)
    idx_s = rng.choice(len(tr), size=min(300_000, len(tr)), replace=False)
    trs = tr.iloc[idx_s]

    cat_cols = CATEGORICAS

    # ---- 1. Ridge sobre log(VAL_TOT) ----------------------------------------------
    p1, seg1 = ajustar_ridge(tr, va)
    preds_va["1. Regresión Ridge (log)"] = p1
    res.append(metricas(yva, p1, "1. Regresión Ridge (log)", "validación", seg1))

    # ---- 2. k-NN --------------------------------------------------------------------
    s = time.time()
    knn_cols = ["DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO", "uso_uti", "edad_anios", "obito",
                "dias_esperados_sigtap", "hosp_costo_hist", "hosp_pct_uci_hist", "camas_uti",
                "n_diag_sec", "dx_sepsis", "dx_insuf_respiratoria"]
    Xk_tr = trs[knn_cols].fillna(trs[knn_cols].median())
    Xk_va = va[knn_cols].fillna(trs[knn_cols].median())
    for X in (Xk_tr, Xk_va):
        X["DIAS_PERM"] = np.log1p(X["DIAS_PERM"])
        X["UTI_MES_TO"] = np.log1p(X["UTI_MES_TO"])
    knn = make_pipeline(StandardScaler(), KNeighborsRegressor(n_neighbors=25, weights="distance", n_jobs=-1))
    knn.fit(Xk_tr, np.log(trs["VAL_TOT"]))
    sub_va = rng.choice(len(va), size=min(60_000, len(va)), replace=False)
    p2 = np.exp(knn.predict(Xk_va.iloc[sub_va]))
    res.append(metricas(yva[sub_va], p2, "2. k-NN (k=25, log)", "validación (60 mil)", time.time() - s))

    # ---- 3 y 4. árbol y Random Forest (codificación ordinal) -----------------------------
    enc = OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1, encoded_missing_value=-2)
    Xo_tr = trs[FINALES].copy()
    Xo_tr[cat_cols] = enc.fit_transform(Xo_tr[cat_cols].astype(str))
    Xo_tr = Xo_tr.fillna(-1)
    Xo_va = va[FINALES].copy()
    Xo_va[cat_cols] = enc.transform(Xo_va[cat_cols].astype(str))
    Xo_va = Xo_va.fillna(-1)

    s = time.time()
    arbol_res = []
    for prof in (8, 12, 16, 20):
        a = DecisionTreeRegressor(max_depth=prof, min_samples_leaf=20, random_state=SEMILLA)
        a.fit(Xo_tr, trs["VAL_TOT"])
        arbol_res.append((wape(yva, a.predict(Xo_va)), prof, a))
    w, prof, arbol = min(arbol_res, key=lambda t: t[0])
    p3 = arbol.predict(Xo_va)
    preds_va[f"3. Árbol de decisión (prof. {prof})"] = p3
    res.append(metricas(yva, p3, f"3. Árbol de decisión (prof. {prof})", "validación", time.time() - s))

    s = time.time()
    rf = RandomForestRegressor(n_estimators=200, min_samples_leaf=3, max_features=0.5,
                               n_jobs=-1, random_state=SEMILLA)
    rf.fit(Xo_tr, trs["VAL_TOT"])
    p4 = rf.predict(Xo_va)
    preds_va["4. Random Forest (200 árboles)"] = p4
    res.append(metricas(yva, p4, "4. Random Forest (200 árboles)", "validación", time.time() - s))
    del rf

    # ---- 5. LightGBM: búsqueda de hiperparámetros en validación --------------------------
    # Búsqueda exploratoria previa (lr=0.05, 5000 rondas): 63 hojas -> 8,06 %; 255 hojas -> 7,81 %.
    # Para acotar el tiempo de cómputo se usa lr=0.1 y se exploran configuraciones alrededor de 255 hojas.
    grid = [
        dict(num_leaves=255, min_child_samples=30, learning_rate=0.1),
        dict(num_leaves=511, min_child_samples=20, learning_rate=0.1),
        dict(num_leaves=255, min_child_samples=100, learning_rate=0.1, feature_fraction=0.6),
    ]
    busq = []
    mejor = None
    for g in grid:
        s = time.time()
        m = entrenar_lgb(Xtr, ytr, Xva, yva, lgb_params(**g))
        p = m.predict(Xva, num_iteration=m.best_iteration)
        w = wape(yva, p)
        busq.append({**g, "iteraciones": m.best_iteration, "WAPE_validacion": round(w, 3),
                     "segundos": round(time.time() - s, 1)})
        print("LGB", g, round(w, 3), m.best_iteration)
        if mejor is None or w < mejor[0]:
            mejor = (w, g, m, p, time.time() - s)
    explor = [dict(num_leaves=63, min_child_samples=50, learning_rate=0.05, iteraciones=5000,
                   WAPE_validacion=8.057, segundos=None, nota="exploración previa (lr 0.05)"),
              dict(num_leaves=255, min_child_samples=30, learning_rate=0.05, iteraciones=4997,
                   WAPE_validacion=7.812, segundos=None, nota="exploración previa (lr 0.05)")]
    pd.DataFrame(explor + busq).to_csv(TABLAS / "modelos_busqueda_lgbm.csv", index=False)
    w5, g5, m5, p5, seg5 = mejor
    preds_va["5. LightGBM (L1)"] = p5
    res.append(metricas(yva, p5, "5. LightGBM (L1)", "validación", seg5))

    # LightGBM con pérdida L2 (para mostrar el efecto de alinear la pérdida con la métrica)
    s = time.time()
    m_l2 = entrenar_lgb(Xtr, ytr, Xva, yva, lgb_params(**{**g5, "objective": "l2"}), rondas=1500)
    res.append(metricas(yva, m_l2.predict(Xva, num_iteration=m_l2.best_iteration),
                        "5b. LightGBM (L2, misma config.)", "validación", time.time() - s))

    comp = pd.DataFrame(res)
    comp.to_csv(TABLAS / "modelos_comparacion_validacion.csv", index=False)
    print(comp)

    # ---- modelo final: reentrenar con entrenamiento + validación, evaluar en prueba ------------
    trva_mask = df["particion"] != "prueba"
    df2 = preparar(cargar(), trva_mask)
    trva, te = df2[trva_mask], df2[~trva_mask]
    X_trva = matriz(trva, FINALES)
    X_te = alinear_categorias(X_trva, matriz(te, FINALES))
    n_iter = int(m5.best_iteration * 1.1)  # un poco más de rondas por tener más datos
    params_final = lgb_params(**g5)
    s = time.time()
    final = lgb.train(params_final, lgb.Dataset(X_trva, trva["VAL_TOT"].values), n_iter)
    seg_final = time.time() - s
    p_te = final.predict(X_te)
    final.save_model(str(PROC / "modelo_final.txt"))
    with open(TABLAS / "modelo_final_config.json", "w", encoding="utf-8") as f:
        json.dump({"params": params_final, "iteraciones": n_iter, "variables": FINALES}, f,
                  ensure_ascii=False, indent=2)

    # línea base y Ridge también en prueba, para la tabla final
    tabla = trva.groupby(["proc_rea_top", "tipo_uti"])["VAL_TOT"].median()
    proc_med = trva.groupby("proc_rea_top")["VAL_TOT"].median()
    p0te = te.join(tabla.rename("p"), on=["proc_rea_top", "tipo_uti"])["p"]
    p0te = p0te.fillna(te["proc_rea_top"].map(proc_med)).fillna(trva["VAL_TOT"].median())
    prueba = [metricas(te["VAL_TOT"], p0te, "0. Línea base (mediana proc. × UCI)", "prueba"),
              metricas(te["VAL_TOT"], p_te, "5. LightGBM (L1) - MODELO FINAL", "prueba", seg_final)]
    pd.DataFrame(prueba).to_csv(TABLAS / "modelos_prueba.csv", index=False)
    print(pd.DataFrame(prueba))

    pred = te[["N_AIH", "CNES", "competencia", "VAL_TOT", "uso_uti", "region_hospital", "uf_hospital",
               "grupo_edad", "DIAS_PERM", "UTI_MES_TO", "motivo_salida"]].copy()
    pred["prediccion"] = p_te
    pred.to_parquet(PROC / "predicciones_prueba.parquet", index=False)

    # ---- confiabilidad: IC bootstrap, por subgrupos, por mes y validación aleatoria ----------------
    y = pred["VAL_TOT"].values
    bs = []
    rb = np.random.RandomState(SEMILLA)
    for _ in range(500):
        i = rb.randint(0, len(y), len(y))
        bs.append(wape(y[i], p_te[i]))
    ic = pd.DataFrame({"indicador": ["WAPE prueba", "IC 95 % inferior (bootstrap)", "IC 95 % superior (bootstrap)"],
                       "valor": [round(wape(y, p_te), 3), round(np.percentile(bs, 2.5), 3),
                                 round(np.percentile(bs, 97.5), 3)]})
    ic.to_csv(TABLAS / "modelos_ic_bootstrap.csv", index=False)

    pred["decil_costo"] = pd.qcut(pred["VAL_TOT"], 10, labels=[f"D{i}" for i in range(1, 11)])
    pred["uci"] = np.where(pred["uso_uti"] == 1, "Con UCI", "Sin UCI")
    pred["mes"] = pred["competencia"].dt.strftime("%Y-%m")
    filas = []
    for col in ["uci", "region_hospital", "grupo_edad", "motivo_salida", "mes", "decil_costo"]:
        for k, g in pred.groupby(col, observed=True):
            filas.append(dict(dimension=col, grupo=str(k), internaciones=len(g),
                              pct_gasto=round(100 * g["VAL_TOT"].sum() / pred["VAL_TOT"].sum(), 2),
                              WAPE=round(wape(g["VAL_TOT"], g["prediccion"]), 2),
                              costo_obs_medio=round(g["VAL_TOT"].mean(), 1),
                              costo_pred_medio=round(g["prediccion"].mean(), 1)))
    pd.DataFrame(filas).to_csv(TABLAS / "modelos_wape_subgrupos.csv", index=False)

    # validación cruzada aleatoria de 3 pliegues sobre entrenamiento+validación (estabilidad)
    cv = []
    pl = np.random.RandomState(SEMILLA).randint(0, 3, len(trva))
    for f in range(3):
        m_tr = trva_mask.copy()
        # preparar() recalcula el historial del hospital sin el pliegue evaluado
        m_tr.loc[trva.index[pl == f]] = False
        dcv = preparar(cargar(), m_tr)
        a, b = dcv[m_tr], dcv.loc[trva.index[pl == f]]
        Xa = matriz(a, FINALES)
        Xb = alinear_categorias(Xa, matriz(b, FINALES))
        mm = lgb.train(params_final, lgb.Dataset(Xa, a["VAL_TOT"].values), n_iter)
        cv.append(dict(pliegue=f + 1, internaciones=len(b), WAPE=round(wape(b["VAL_TOT"], mm.predict(Xb)), 3)))
        print("CV", cv[-1])
    cvd = pd.DataFrame(cv)
    cvd.loc[len(cvd)] = ["media ± DE", int(cvd["internaciones"].sum()),
                         f"{cvd['WAPE'].mean():.3f} ± {cvd['WAPE'].std():.3f}"]
    cvd.to_csv(TABLAS / "modelos_cv_aleatoria.csv", index=False)

    escenarios_y_figuras(comp, trva, te, p_te, params_final, n_iter, pred)
    print(f"Listo en {(time.time() - t0) / 60:.1f} min")



def escenarios_y_figuras(comp, trva, te, p_te, params_final, n_iter, pred) -> None:
    # ---- escenarios de información disponible (en prueba) ---------------------------------
    esc = []
    for nombre, cols in ESCENARIOS.items():
        Xa = matriz(trva, cols)
        Xb = alinear_categorias(Xa, matriz(te, cols))
        if nombre.startswith("D."):
            p = p_te
        else:
            # mismas iteraciones del final; con proxies monetarias basta con menos
            mm = lgb.train(params_final, lgb.Dataset(Xa, trva["VAL_TOT"].values), n_iter)
            p = mm.predict(Xb)
        esc.append(dict(escenario=nombre, n_variables=len(cols), WAPE_prueba=round(wape(te["VAL_TOT"], p), 2),
                        R2_prueba=round(1 - np.sum((te["VAL_TOT"] - p) ** 2)
                                        / np.sum((te["VAL_TOT"] - te["VAL_TOT"].mean()) ** 2), 4)))
        print(esc[-1])
    pd.DataFrame(esc).to_csv(TABLAS / "modelos_escenarios.csv", index=False)

    # ---- figuras ---------------------------------------------------------------------------
    c = comp.copy()
    fig, ax = plt.subplots(figsize=(9, 4))
    c = c.sort_values("WAPE")
    colores = [NARANJA if "LightGBM (L1)" in m else AZUL for m in c["modelo"]]
    ax.barh(c["modelo"], c["WAPE"], color=colores, height=0.6)
    ax.axvline(15, color=TEXTO2, ls="--", lw=1)
    ax.text(15.2, len(c) - 0.6, "Meta 15 %", color=TEXTO2)
    for i, w in enumerate(c["WAPE"]):
        ax.text(w + 0.3, i, f"{w:.1f} %", va="center", color=TEXTO2)
    ax.invert_yaxis()
    ax.set_xlabel("WAPE en validación (%)")
    ax.set_title("Comparación de modelos (validación fuera de tiempo: jul-sep 2025)")
    guardar(fig, "modelos_comparacion")

    e = pd.DataFrame(esc)
    fig, ax = plt.subplots(figsize=(9, 3.8))
    col = [NARANJA if n.startswith("D.") else ("#bbbbbb" if n.startswith(("E.", "F.")) else AZUL) for n in e["escenario"]]
    ax.barh(e["escenario"], e["WAPE_prueba"], color=col, height=0.6)
    ax.axvline(15, color=TEXTO2, ls="--", lw=1)
    for i, w in enumerate(e["WAPE_prueba"]):
        ax.text(w + 0.3, i, f"{w:.1f} %", va="center", color=TEXTO2)
    ax.invert_yaxis()
    ax.set_xlabel("WAPE en prueba (%)")
    ax.set_title("¿Qué información hace falta para predecir el costo? (LightGBM, prueba oct-dic 2025)")
    guardar(fig, "modelos_escenarios")

    fig, axs = plt.subplots(1, 2, figsize=(12, 4.5))
    smp = pred.sample(min(40_000, len(pred)), random_state=1)
    axs[0].scatter(smp["VAL_TOT"], smp["prediccion"], s=3, alpha=0.2, color=AZUL, rasterized=True)
    lim = [smp["VAL_TOT"].min(), smp["VAL_TOT"].max()]
    axs[0].plot(lim, lim, color=NARANJA, lw=1.5)
    axs[0].set_xscale("log")
    axs[0].set_yscale("log")
    axs[0].set_xlabel("Costo observado (R$)")
    axs[0].set_ylabel("Costo predicho (R$)")
    axs[0].set_title("Observado vs. predicho (prueba)")
    for a in (axs[0].xaxis, axs[0].yaxis):
        a.set_major_formatter(FuncFormatter(miles))
    dec = pred.groupby("decil_costo", observed=True)[["VAL_TOT", "prediccion"]].mean()
    x = np.arange(len(dec))
    axs[1].bar(x - 0.2, dec["VAL_TOT"], 0.4, color=AZUL, label="Observado")
    axs[1].bar(x + 0.2, dec["prediccion"], 0.4, color=NARANJA, label="Predicho")
    axs[1].set_xticks(x, dec.index)
    axs[1].set_yscale("log")
    axs[1].yaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].set_title("Costo medio por decil de costo observado")
    axs[1].legend()
    fig.tight_layout()
    guardar(fig, "modelos_observado_predicho")


def reanudar() -> None:
    """Retoma desde el modelo final guardado: rehace la Ridge, los escenarios y las figuras.

    Útil si la ejecución completa se interrumpe después de guardar el modelo final
    (data/processed/modelo_final.txt). Los resultados son idénticos a los de main().
    """
    t0 = time.time()
    df = cargar()
    tr_mask = df["particion"] == "entrenamiento"
    d1 = preparar(df, tr_mask)
    tr, va = d1[d1["particion"] == "entrenamiento"], d1[d1["particion"] == "validacion"]
    comp = pd.read_csv(TABLAS / "modelos_comparacion_validacion.csv")
    p1, seg1 = ajustar_ridge(tr, va)
    fila = comp["modelo"].str.startswith("1.")
    comp.loc[fila, list(metricas(va["VAL_TOT"], p1, "", "").keys())[2:]] = list(
        metricas(va["VAL_TOT"], p1, "", "", seg1).values())[2:]
    comp.to_csv(TABLAS / "modelos_comparacion_validacion.csv", index=False)
    print(comp)
    del d1, tr, va

    trva_mask = df["particion"] != "prueba"
    df2 = preparar(cargar(), trva_mask)
    trva, te = df2[trva_mask], df2[~trva_mask]
    with open(TABLAS / "modelo_final_config.json", encoding="utf-8") as f:
        cfg = json.load(f)
    final = lgb.Booster(model_file=str(PROC / "modelo_final.txt"))
    X_te = alinear_categorias(matriz(trva, FINALES), matriz(te, FINALES))
    p_te = final.predict(X_te)
    pred = pd.read_parquet(PROC / "predicciones_prueba.parquet")
    print("WAPE prueba (verificación):", round(wape(pred["VAL_TOT"], p_te), 3))
    pred["decil_costo"] = pd.qcut(pred["VAL_TOT"], 10, labels=[f"D{i}" for i in range(1, 11)])
    escenarios_y_figuras(comp, trva, te, p_te, cfg["params"], cfg["iteraciones"], pred)
    print(f"Listo en {(time.time() - t0) / 60:.1f} min")


if __name__ == "__main__":
    import sys
    reanudar() if "--desde-escenarios" in sys.argv else main()
