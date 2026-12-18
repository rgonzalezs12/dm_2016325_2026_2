"""modelos.py - Matrices de variables, métricas (WAPE) y comparación de modelos para predecir VAL_TOT (sección 4.5).

Partición TEMPORAL por competencia (config): entrenamiento < validación < prueba. La selección de modelo e hiperparámetros
usa SOLO validación; la prueba se mira una vez, con el modelo final reajustado con entrenamiento + validación.
Uso: python modelos.py
"""
from __future__ import annotations

import json
import time

import lightgbm as lgb
import numpy as np
import pandas as pd
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import RandomForestRegressor
from sklearn.impute import SimpleImputer
from sklearn.linear_model import GammaRegressor
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

import config

OBJETIVO = "VAL_TOT"
CATEGORICAS = ["sexo", "raza_color", "caracter_internacion", "especialidad_cama", "complejidad", "tipo_aih", "desenlace", "uf",
               "region", "tipo_uci", "cap_dx_secundario", "dx_princ_4", "grupo_edad", "hospital", "proc_grupo", "proc_subgrupo", "proc_rea"]
NUMERICAS = ["edad_anios", "mes_inter", "dia_semana_inter", "fuera_municipio_residencia", "n_dx_secundarios", "dias_perm",
             "uti_dias", "usa_uti", "uti_intermedia_dias", "n_registros", "volumen_hospital"]
VARIABLES_PROCEDIMIENTO = ["proc_grupo", "proc_subgrupo", "proc_rea"]
TOP_HOSPITALES = 300


# ----------------------------------------------------------------------------------------------------- métricas
def wape(y, yhat) -> float:
    y, yhat = np.asarray(y, float), np.asarray(yhat, float)
    return float(100 * np.abs(y - yhat).sum() / y.sum())


def metricas(y, yhat) -> dict:
    y, yhat = np.asarray(y, float), np.asarray(yhat, float)
    e = y - yhat
    return {"WAPE_%": wape(y, yhat), "MAE": float(np.abs(e).mean()), "RMSE": float(np.sqrt((e ** 2).mean())),
            "R2": float(1 - (e ** 2).sum() / ((y - y.mean()) ** 2).sum()), "MdAPE_%": float(100 * np.median(np.abs(e) / y)),
            "sesgo_%": float(100 * (yhat.sum() - y.sum()) / y.sum())}


def wape_ic(y, yhat, n=1000, semilla=config.SEMILLA) -> tuple[float, float]:
    """Intervalo de confianza del 95 % del WAPE por bootstrap sobre las internaciones de prueba."""
    y, yhat = np.asarray(y, float), np.asarray(yhat, float)
    r = np.random.default_rng(semilla)
    a = np.abs(y - yhat)
    idx = r.integers(0, len(y), (n, len(y)))
    w = 100 * a[idx].sum(1) / y[idx].sum(1)
    return float(np.percentile(w, 2.5)), float(np.percentile(w, 97.5))


# ----------------------------------------------------------------------------------------------------- variables
def particion(d: pd.DataFrame) -> pd.Series:
    t = d["t_competencia"]
    return pd.Series(np.where(t >= config.PRUEBA_DESDE, "prueba", np.where(t >= config.VALIDACION_DESDE, "validacion", "entrenamiento")),
                     index=d.index)


def preparar(d: pd.DataFrame, parte: pd.Series, extra_num: list | None = None, extra_cat: list | None = None):
    """Devuelve el DataFrame de predictores. Las categorías se fijan con todo el conjunto (no usan el objetivo); el volumen
    del hospital y el top de hospitales se calculan solo con entrenamiento."""
    X = pd.DataFrame(index=d.index)
    X["dias_perm"] = d["dias_perm_corregido"]
    entren = d[parte == "entrenamiento"]
    cnes = d["CNES"].astype("string").str.strip()
    top = set(cnes[parte == "entrenamiento"].value_counts().head(TOP_HOSPITALES).index)
    X["hospital"] = cnes.where(cnes.isin(top), "otro").fillna("otro")
    vol = cnes[parte == "entrenamiento"].value_counts()
    X["volumen_hospital"] = cnes.map(vol).fillna(0).astype(float)
    for c in CATEGORICAS + NUMERICAS + (extra_num or []) + (extra_cat or []):
        if c in X.columns:
            continue
        if c in d.columns:
            X[c] = d[c]
    for c in CATEGORICAS + (extra_cat or []):
        if c in X:
            X[c] = X[c].astype("string").fillna("NA").astype("category")
    for c in NUMERICAS + (extra_num or []):
        if c in X:
            X[c] = pd.to_numeric(X[c], errors="coerce").astype(float)
    return X


def columnas(X: pd.DataFrame, incluir_proc: bool = True, excluir: tuple = ()) -> list[str]:
    cols = [c for c in X.columns if c not in excluir]
    if not incluir_proc:
        cols = [c for c in cols if c not in VARIABLES_PROCEDIMIENTO]
    return cols


# ----------------------------------------------------------------------------------------------------- modelos
def modelo_base(Xtr, ytr, Xs: dict) -> dict:
    """Referencia: mediana del costo por subgrupo de procedimiento (la mediana minimiza el error absoluto)."""
    clave = "proc_subgrupo" if "proc_subgrupo" in Xtr else None
    g = ytr.groupby(Xtr[clave], observed=True).median() if clave else None
    glob = float(ytr.median())
    return {k: (X[clave].map(g).astype(float).fillna(glob).to_numpy() if clave else np.full(len(X), glob)) for k, X in Xs.items()}


def ajustar_glm(Xtr, ytr):
    cat = [c for c in Xtr.columns if str(Xtr[c].dtype) == "category"]
    num = [c for c in Xtr.columns if c not in cat]
    pre = ColumnTransformer([
        ("c", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=50, sparse_output=True), cat),
        ("n", make_pipeline(SimpleImputer(strategy="median", add_indicator=True), StandardScaler()), num)])
    m = make_pipeline(pre, GammaRegressor(alpha=1e-4, max_iter=400))
    m.fit(Xtr.astype({c: object for c in cat}), ytr)
    return m


def _a_objeto(X):
    return X.astype({c: object for c in X.columns if str(X[c].dtype) == "category"})


def ajustar_rf(Xtr, ytr):
    Z = Xtr.copy()
    for c in Z.columns:
        if str(Z[c].dtype) == "category":
            Z[c] = Z[c].cat.codes
    Z = Z.fillna(-1)
    rf = RandomForestRegressor(n_estimators=120, min_samples_leaf=3, max_features=0.5, max_samples=0.5, n_jobs=-1,
                               random_state=config.SEMILLA)
    rf.fit(Z, ytr)
    return rf, (lambda X: X.assign(**{c: X[c].cat.codes for c in X.columns if str(X[c].dtype) == "category"}).fillna(-1))


def ajustar_lgb(Xtr, ytr, Xva, yva, objetivo="regression", hojas=31, lr=0.05, max_rondas=3000, n_rondas=None, verbose=False):
    params = dict(objective=objetivo, metric="l1", learning_rate=lr, num_leaves=hojas, min_data_in_leaf=30, feature_fraction=0.8,
                  bagging_fraction=0.8, bagging_freq=1, lambda_l2=1.0, cat_smooth=20, min_data_per_group=50,
                  seed=config.SEMILLA, verbose=-1, num_threads=0)
    dtr = lgb.Dataset(Xtr, ytr)
    if n_rondas is None:
        dva = lgb.Dataset(Xva, yva, reference=dtr)
        m = lgb.train(params, dtr, max_rondas, valid_sets=[dva], callbacks=[lgb.early_stopping(100, verbose=False)])
        return m, m.best_iteration, params
    return lgb.train(params, dtr, n_rondas), n_rondas, params


def comparar(d: pd.DataFrame, incluir_proc: bool = config.INCLUIR_PROC_REA, rapido: bool = False, extra_excluir: tuple = ()):
    """Entrena y compara los modelos. Devuelve un dict con tablas y objetos (el modelo final reajustado con train+val)."""
    d = d[d.analizable].reset_index(drop=True)
    parte = particion(d)
    X = preparar(d, parte)
    cols = columnas(X, incluir_proc, extra_excluir)
    X = X[cols]
    y = d[OBJETIVO].astype(float)
    tr, va, te = (parte == p for p in ("entrenamiento", "validacion", "prueba"))
    if min(tr.sum(), va.sum(), te.sum()) == 0:
        raise ValueError("Alguna partición quedó vacía: revise VALIDACION_DESDE / PRUEBA_DESDE en config.py")
    res, pred_va, pred_te, modelos = [], {}, {}, {}

    def registrar(nombre, pv, pt, extra=None):
        pred_va[nombre], pred_te[nombre] = pv, pt
        res.append({"modelo": nombre, **{f"val_{k}": v for k, v in metricas(y[va], pv).items()},
                    **{f"test_{k}": v for k, v in metricas(y[te], pt).items()}, **(extra or {})})

    b = modelo_base(X[tr], y[tr], {"va": X[va], "te": X[te]})
    registrar("Referencia: mediana por procedimiento", b["va"], b["te"])
    if not rapido:
        t0 = time.time()
        glm = ajustar_glm(X[tr], y[tr])
        registrar("GLM Gamma (enlace log)", glm.predict(_a_objeto(X[va])), glm.predict(_a_objeto(X[te])), {"segundos": time.time() - t0})
        t0 = time.time()
        rf, cod = ajustar_rf(X[tr], y[tr])
        registrar("Random Forest", rf.predict(cod(X[va])), rf.predict(cod(X[te])), {"segundos": time.time() - t0})
    grid = [("regression", 31), ("regression_l1", 31), ("gamma", 31)] if rapido else [
        (o, h) for o in ("regression", "regression_l1", "gamma", "tweedie") for h in (31, 127)]
    mejor = None
    for obj, hojas in grid:
        t0 = time.time()
        try:
            m, it, params = ajustar_lgb(X[tr], y[tr], X[va], y[va], obj, hojas)
        except lgb.basic.LightGBMError:
            continue
        nombre = f"LightGBM ({obj}, {hojas} hojas)"
        pv = m.predict(X[va], num_iteration=it)
        registrar(nombre, pv, m.predict(X[te], num_iteration=it), {"segundos": time.time() - t0, "rondas": it})
        w = wape(y[va], pv)
        if mejor is None or w < mejor[0]:
            mejor = (w, nombre, obj, hojas, it)
    # ---- modelo final: mejor LightGBM por validación, reajustado con entrenamiento + validación ----
    _, nombre, obj, hojas, it = mejor
    trva = tr | va
    final, _, params = ajustar_lgb(X[trva], y[trva], None, None, obj, hojas, n_rondas=int(it * 1.1) + 1)
    pt_final = final.predict(X[te])
    tabla = pd.DataFrame(res)
    lo, hi = wape_ic(y[te], pt_final)
    final_info = {"modelo": nombre, "objetivo": obj, "hojas": hojas, "rondas": int(it * 1.1) + 1,
                  **{f"test_{k}": v for k, v in metricas(y[te], pt_final).items()}, "test_WAPE_ic95_inf": lo,
                  "test_WAPE_ic95_sup": hi, "n_train": int(tr.sum()), "n_val": int(va.sum()), "n_test": int(te.sum()),
                  "meta_wape": config.META_WAPE, "cumple_meta": bool(wape(y[te], pt_final) < config.META_WAPE),
                  "incluye_procedimiento": bool(incluir_proc), "variables": cols}
    pred = d.loc[te, ["UF_DESCARGA", "t_competencia", "VAL_TOT"]].assign(prediccion=pt_final).reset_index(drop=True)
    return {"tabla": tabla, "final": final, "final_info": final_info, "X": X, "y": y, "parte": parte, "pred_test": pred,
            "d": d}


def main() -> None:
    d = pd.read_parquet(config.DATASET_LIMPIO)
    config.DIR_TABLAS.mkdir(parents=True, exist_ok=True)
    config.DIR_MODELOS.mkdir(parents=True, exist_ok=True)
    r = comparar(d)
    r["tabla"].to_csv(config.DIR_TABLAS / "comparacion_modelos.csv", index=False)
    json.dump(r["final_info"], open(config.DIR_TABLAS / "modelo_final.json", "w"), indent=2, default=str)
    r["pred_test"].to_parquet(config.DIR_TABLAS / "predicciones_prueba.parquet", index=False)
    r["final"].save_model(str(config.DIR_MODELOS / "modelo_final.txt"))
    sin = comparar(d, incluir_proc=False, rapido=True)
    sin["tabla"].to_csv(config.DIR_TABLAS / "comparacion_modelos_sin_procedimiento.csv", index=False)
    json.dump({k: v for k, v in sin["final_info"].items() if k != "variables"},
              open(config.DIR_TABLAS / "modelo_final_sin_procedimiento.json", "w"), indent=2, default=str)
    print(r["tabla"][["modelo", "val_WAPE_%", "test_WAPE_%"]].to_string(index=False))
    fi = r["final_info"]
    print(f"\nFINAL {fi['modelo']}: WAPE prueba = {fi['test_WAPE_%']:.2f} % (IC95 {fi['test_WAPE_ic95_inf']:.2f}-"
          f"{fi['test_WAPE_ic95_sup']:.2f}) · meta < {fi['meta_wape']} %: {'SÍ' if fi['cumple_meta'] else 'NO'}")


if __name__ == "__main__":
    main()
