"""proxies.py - Variables que contienen, reconstruyen o expresan en otra unidad el costo (sección 4.3).

Evidencia por variable: correlación con VAL_TOT, relación exacta (suma de componentes, cociente constante) y comparación del
modelo con y sin la variable. La DECISIÓN final está en DECISION y se justifica en el documento; `sugerencia_por_regla` la
contrasta con la evidencia para que no quede como una opinión.
Uso: python proxies.py
"""
from __future__ import annotations

import json

import numpy as np
import pandas as pd

import config
import modelos

COMPONENTES = ["VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP",
               "VAL_OBSANG", "VAL_PED1AC"]
CANDIDATAS = COMPONENTES + ["VAL_UTI", "VAL_UCI", "US_TOT", "TOT_PT_SP", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"]

# Decisión (True = se ELIMINA del modelo) y razón. Las demás variables del modelo no reconstruyen el costo.
DECISION = {
    **{c: (True, "Componente del valor pagado: VAL_TOT se obtiene sumando componentes como éste. Conocerlo equivale a conocer parte del costo.")
       for c in COMPONENTES},
    "VAL_UTI": (True, "Costo de UCI incluido en VAL_TOT. Se conserva la información clínica (días de UCI), no su valor en reales."),
    "VAL_UCI": (True, "Costo de UCI incluido en VAL_TOT. Se conserva la información clínica (días de UCI), no su valor en reales."),
    "US_TOT": (True, "VAL_TOT expresado en dólares: el mismo costo en otra unidad (cociente = tipo de cambio del mes)."),
    "TOT_PT_SP": (True, "Puntos de los servicios profesionales: se transforman en reales con una tarifa fija, es decir, reconstruyen VAL_SP."),
    "VAL_SH_FED": (True, "Complemento federal de los servicios hospitalarios: parte del valor pagado."),
    "VAL_SP_FED": (True, "Complemento federal de los servicios profesionales: parte del valor pagado."),
    "VAL_SH_GES": (True, "Complemento del gestor de los servicios hospitalarios: parte del valor pagado."),
    "VAL_SP_GES": (True, "Complemento del gestor de los servicios profesionales: parte del valor pagado."),
}


def evidencia(d: pd.DataFrame) -> pd.DataFrame:
    y = d["VAL_TOT"]
    filas = []
    for c in [c for c in CANDIDATAS if c in d.columns]:
        x = d[c]
        ok = x.notna() & y.notna()
        if ok.sum() < 10 or x[ok].nunique() <= 1:
            filas.append({"variable": c, "n": int(ok.sum()), "pearson": np.nan, "spearman": np.nan, "pct_igual_a_VAL_TOT": np.nan,
                          "cv_cociente": np.nan, "nota": "constante o casi vacía"})
            continue
        r = (y[ok] / x[ok].replace(0, np.nan)).replace([np.inf, -np.inf], np.nan)
        filas.append({"variable": c, "n": int(ok.sum()), "pearson": float(np.corrcoef(x[ok], y[ok])[0, 1]),
                      "spearman": float(x[ok].corr(y[ok], method="spearman")),
                      "pct_igual_a_VAL_TOT": float(100 * (np.abs(x[ok] - y[ok]) < 0.01).mean()),
                      "cv_cociente": float(r.std() / r.mean()) if r.notna().sum() > 5 else np.nan, "nota": ""})
    return pd.DataFrame(filas)


def sumas_exactas(d: pd.DataFrame) -> pd.DataFrame:
    """¿VAL_TOT es la suma de componentes? Se prueban sumas acumuladas y se reporta el % de filas con diferencia < R$ 0,01."""
    presentes = [c for c in COMPONENTES if c in d.columns]
    filas, s = [], pd.Series(0.0, index=d.index)
    for c in presentes:
        s = s + d[c].fillna(0)
        filas.append({"suma_de": " + ".join(presentes[:presentes.index(c) + 1]),
                      "pct_filas_exactas": float(100 * (np.abs(d["VAL_TOT"] - s) < 0.01).mean()),
                      "R2_lineal": float(np.corrcoef(s, d["VAL_TOT"])[0, 1] ** 2)})
    return pd.DataFrame(filas)


def cociente_dolar_por_mes(d: pd.DataFrame) -> pd.DataFrame:
    if "US_TOT" not in d:
        return pd.DataFrame()
    t = d[(d.US_TOT > 0) & (d.VAL_TOT > 0)].assign(cociente=lambda x: x.VAL_TOT / x.US_TOT)
    return t.groupby("t_competencia")["cociente"].agg(["mean", "std", "count"]).reset_index()


def ablacion(d: pd.DataFrame) -> pd.DataFrame:
    """WAPE de validación del modelo (LightGBM rápido) base, con cada proxy agregado y sin variables importantes."""
    from modelos import ajustar_lgb, columnas, particion, preparar, wape
    d = d[d.analizable].reset_index(drop=True)
    parte = particion(d)
    X = preparar(d, parte, extra_num=[c for c in CANDIDATAS if c in d.columns])
    for c in CANDIDATAS:
        if c in d.columns:
            X[c] = pd.to_numeric(d[c], errors="coerce")
    y = d["VAL_TOT"].astype(float)
    tr, va = parte == "entrenamiento", parte == "validacion"
    base = columnas(X.drop(columns=[c for c in CANDIDATAS if c in X], errors="ignore"), config.INCLUIR_PROC_REA)

    def evalua(cols):
        m, it, _ = ajustar_lgb(X.loc[tr, cols], y[tr], X.loc[va, cols], y[va], "regression_l1", 31, lr=0.1, max_rondas=400)
        return wape(y[va], m.predict(X.loc[va, cols], num_iteration=it))

    w0 = evalua(base)
    filas = [{"escenario": "Modelo base (sin proxies)", "wape_val": w0, "cambio_pp": 0.0}]
    for c in [c for c in CANDIDATAS if c in X.columns and X[c].nunique() > 1]:
        w = evalua(base + [c])
        filas.append({"escenario": f"Base + {c}", "wape_val": w, "cambio_pp": w - w0})
    allp = [c for c in CANDIDATAS if c in X.columns and X[c].nunique() > 1]
    if allp:
        w = evalua(base + allp)
        filas.append({"escenario": "Base + TODOS los proxies", "wape_val": w, "cambio_pp": w - w0})
    sin_proc = [c for c in base if c not in modelos.VARIABLES_PROCEDIMIENTO]
    filas.append({"escenario": "Base SIN variables de procedimiento", "wape_val": evalua(sin_proc), "cambio_pp": evalua(sin_proc) - w0})
    sin_dias = [c for c in base if c not in ("dias_perm", "uti_dias", "usa_uti")]
    filas.append({"escenario": "Base SIN días de permanencia ni UCI", "wape_val": evalua(sin_dias), "cambio_pp": evalua(sin_dias) - w0})
    return pd.DataFrame(filas)


def sugerencia_por_regla(ev: pd.DataFrame, ab: pd.DataFrame) -> pd.DataFrame:
    """Regla objetiva: proxy si |Pearson| o |Spearman| > 0,95 (Spearman resiste a los extremos), o ≥ 50 % de filas iguales a VAL_TOT, o cociente casi constante (CV < 0,05),
    o si agregarla baja el WAPE de validación en más de 5 puntos porcentuales."""
    ev = ev.copy()
    gan = {r.escenario.replace("Base + ", ""): -r.cambio_pp for r in ab.itertuples() if r.escenario.startswith("Base + ")}
    ev["mejora_wape_pp"] = ev.variable.map(gan)
    ev["sugerida_por_regla"] = ((ev.pearson.abs() > 0.95) | (ev.spearman.abs() > 0.95) | (ev.pct_igual_a_VAL_TOT >= 50)
                                | (ev.cv_cociente < 0.05) | (ev.mejora_wape_pp > 5)
                                | (ev.nota == "constante o casi vacía")).fillna(False)   # una constante se elimina igual
    ev["decision_adoptada"] = ev.variable.map(lambda v: DECISION.get(v, (False, ""))[0])
    ev["justificacion"] = ev.variable.map(lambda v: DECISION.get(v, (False, ""))[1])
    return ev


def main() -> None:
    d = pd.read_parquet(config.DATASET_LIMPIO)
    config.DIR_TABLAS.mkdir(parents=True, exist_ok=True)
    ev = evidencia(d[d.analizable])
    ab = ablacion(d)
    out = sugerencia_por_regla(ev, ab)
    ev.to_csv(config.DIR_TABLAS / "proxies_evidencia.csv", index=False)
    sumas_exactas(d[d.analizable]).to_csv(config.DIR_TABLAS / "proxies_sumas.csv", index=False)
    cociente_dolar_por_mes(d[d.analizable]).to_csv(config.DIR_TABLAS / "proxies_dolar.csv", index=False)
    ab.to_csv(config.DIR_TABLAS / "proxies_ablacion.csv", index=False)
    out.to_csv(config.DIR_TABLAS / "proxies_decision.csv", index=False)
    json.dump({"discrepancias": out[out.sugerida_por_regla != out.decision_adoptada].variable.tolist()},
              open(config.DIR_TABLAS / "proxies_discrepancias.json", "w"))
    print(out[["variable", "pearson", "pct_igual_a_VAL_TOT", "mejora_wape_pp", "sugerida_por_regla", "decision_adoptada"]].to_string(index=False))


if __name__ == "__main__":
    main()
