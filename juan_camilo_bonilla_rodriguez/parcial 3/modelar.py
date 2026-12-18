import json
import os

os.environ.setdefault("MPLBACKEND", "Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from catboost import CatBoostRegressor, Pool
from sklearn.compose import ColumnTransformer
from sklearn.impute import SimpleImputer
from sklearn.linear_model import Ridge
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, StandardScaler

from preparar import CARPETA, SALIDAS, numero, tabla

NUM = ["Edad", "Población municipal"]
CAT = ["Estado", "Región", "Hospital", "Municipio de residencia", "Municipio del hospital",
       "Sexo", "Raza o color", "Carácter", "Fuera del municipio", "Mes de ingreso", "Día de la semana"]
VARIABLES = NUM + CAT
SEMILLA = 341


def metricas(y, p):
    e = np.asarray(p) - np.asarray(y)
    return dict(n=len(e), WAPE=100*np.abs(e).sum()/y.sum(), MAE=np.abs(e).mean(),
                sesgo=100*e.sum()/y.sum(), observado=y.sum(), predicho=np.sum(p))


def arbol(profundidad):
    return CatBoostRegressor(iterations=500, depth=profundidad, learning_rate=.055,
                             loss_function="MAE", random_seed=SEMILLA, verbose=False,
                             allow_writing_files=False, thread_count=3, one_hot_max_size=8)


def regresion():
    numerico = make_pipeline(SimpleImputer(strategy="median"), StandardScaler())
    categorico = OneHotEncoder(handle_unknown="ignore")
    preparacion = ColumnTransformer([("num", numerico, NUM), ("cat", categorico, CAT)])
    return make_pipeline(preparacion, Ridge(alpha=30, solver="lsqr"))


def ajustar(nombre, x, y):
    if nombre == "Ridge":
        return regresion().fit(x, y)
    return arbol(int(nombre[-1])).fit(x, y, cat_features=CAT)


def explicar(modelo, nombre, x, fondo):
    if nombre != "Ridge":
        v = modelo.get_feature_importance(Pool(x, cat_features=CAT), type="ShapValues", thread_count=3)
        return v[:, :-1], v[:, -1]
    trans, lin = modelo.steps[0][1], modelo.steps[1][1]
    base = np.asarray(trans.transform(fondo).mean(axis=0)).ravel()
    valores = trans.transform(x).multiply(lin.coef_).toarray() - base * lin.coef_
    anchuras = [1]*len(NUM) + [len(c) for c in trans.named_transformers_["cat"].categories_]
    limites = np.r_[0, np.cumsum(anchuras)]
    phi = np.column_stack([valores[:, a:b].sum(axis=1) for a,b in zip(limites[:-1], limites[1:])])
    return phi, np.full(len(x), lin.intercept_ + np.dot(base, lin.coef_))


def guardar(fig, nombre):
    fig.tight_layout()
    fig.savefig(SALIDAS / f"{nombre}.png", dpi=145, bbox_inches="tight")
    plt.close(fig)


def graficos(modelo, nombre, prueba, entrenamiento):
    x = prueba[VARIABLES]
    y = prueba.Pago
    seleccion = x.sample(min(1000, len(x)), random_state=SEMILLA).index
    casos = {k: (y-y.quantile(q)).abs().idxmin() for k,q in [("bajo", .1), ("alto", .95)]}
    muestra = x.loc[seleccion.union(list(casos.values()))]
    phi, base = explicar(modelo, nombre, muestra, entrenamiento[VARIABLES])
    esperado = modelo.predict(muestra)
    if not np.allclose(base + phi.sum(axis=1), esperado, atol=.02):
        raise ValueError("Falló la verificación aditiva de SHAP")
    valores = pd.DataFrame(phi, index=muestra.index, columns=VARIABLES)
    v = valores.loc[seleccion]
    importancia = v.abs().mean().sort_values()
    tabla(importancia.rename("SHAP absoluto medio").rename_axis("variable").reset_index(), "importancia")
    fig, ax = plt.subplots(figsize=(8, 4.8))
    ax.barh(importancia.index, importancia, color="teal")
    ax.set_xlabel("Contribución absoluta media (R$)")
    guardar(fig, "importancia")
    fig, ax = plt.subplots(figsize=(9, 5.6))
    rng = np.random.default_rng(SEMILLA)
    for j, col in enumerate(importancia.index):
        s = v[col]
        grupos = pd.cut(s, bins=64, labels=False, duplicates="drop")
        altura = np.zeros(len(s))
        for grupo in grupos.dropna().unique():
            idx = np.flatnonzero(grupos.to_numpy() == grupo)
            orden = rng.permutation(len(idx))
            altura[idx] = (orden - (len(idx)-1)/2) / max(1, grupos.value_counts().max()) * .78
        color = "slategray"
        if col in NUM:
            color = plt.cm.coolwarm(muestra.loc[s.index, col].rank(pct=True).fillna(.5))
        ax.scatter(s, j + altura, s=7, alpha=.55, color=color, linewidths=0)
    ax.set_yticks(range(len(importancia)), list(importancia.index))
    ax.axvline(0, color="black", lw=.6)
    ax.set_xlabel("Contribución SHAP (R$)")
    guardar(fig, "beeswarm")
    for i,col in enumerate(importancia.index[-2:][::-1], 1):
        s = muestra.loc[v.index, col]
        fig, ax = plt.subplots(figsize=(8, 4))
        if col in NUM:
            ax.scatter(s, v[col], s=10, alpha=.4)
        else:
            grupos = s.value_counts().head(10).index
            ax.boxplot([v.loc[s == g, col] for g in grupos], tick_labels=grupos, orientation="horizontal")
            ax.set_xlabel("Contribución SHAP (R$)")
        if col in NUM:
            ax.set(xlabel=col, ylabel="Contribución SHAP (R$)")
        ax.set_title(col)
        guardar(fig, f"dependencia_{i}")
    filas = []
    for k, idx in casos.items():
        s = valores.loc[idx].sort_values(key=abs)
        b = base[muestra.index.get_loc(idx)]
        fig, ax = plt.subplots(figsize=(8, 5))
        ax.barh(s.index, s, color=np.where(s >= 0, "teal", "indianred"))
        ax.set_xlabel("Cambio respecto al valor base (R$)")
        ax.set_title(f"Base {b:.2f}  ·  Predicción {b+s.sum():.2f}  ·  Pago {y.loc[idx]:.2f} R$")
        guardar(fig, f"caso_{k}")
        for col, valor in s.items():
            filas.append(dict(caso=k, variable=col, aporte=valor, base=b,
                              observado=y.loc[idx], predicho=b+s.sum()))
    tabla(pd.DataFrame(filas), "casos")


def ejecutar():
    datos = pd.read_parquet(CARPETA.parent / "cohorte.parquet")
    datos[CAT] = datos[CAT].astype("string").fillna("Sin dato").astype(str)
    datos[NUM] = datos[NUM].astype(float)
    ingreso = datos.Ingreso
    ajuste = datos.loc[ingreso.ge("2024-01-01") & ingreso.lt("2024-10-01") & datos["Liquidación final"].lt("2024-10-01")].copy()
    validacion = datos.loc[ingreso.ge("2024-10-01") & ingreso.lt("2025-01-01") & datos["Liquidación final"].lt("2025-01-01")].copy()
    entrenamiento = datos.loc[ingreso.ge("2024-01-01") & ingreso.lt("2025-01-01") & datos["Liquidación final"].lt("2025-01-01")].copy()
    prueba = datos.loc[ingreso.ge("2025-01-01") & ingreso.lt("2026-01-01") & datos.Competencia.ge("2025-01-01")].copy()
    if set(entrenamiento.N_AIH) & set(prueba.N_AIH):
        raise ValueError("AIH compartida entre entrenamiento y prueba")
    tabla(pd.DataFrame([{"muestra": k, "n": len(d), "pago": d.Pago.sum()} for k,d in [
        ("Ajuste", ajuste), ("Validación", validacion), ("Reajuste 2024", entrenamiento), ("Prueba 2025", prueba)]]), "particiones")
    filas = []
    nombres = ["Ridge", "CatBoost 4", "CatBoost 7"]
    for nombre in ["Mediana"] + nombres:
        if nombre == "Mediana":
            p = np.full(len(validacion), ajuste.Pago.median())
        else:
            m = ajustar(nombre, ajuste[VARIABLES], ajuste.Pago)
            p = m.predict(validacion[VARIABLES])
        filas.append(dict(modelo=nombre, etapa="Validación", **metricas(validacion.Pago, p)))
    elegido = min((r for r in filas if r["modelo"] in nombres), key=lambda r:r["WAPE"])["modelo"]
    montos = [c for c in datos if c.startswith(("VAL_", "TOT_PT")) and c != "VAL_TOT"] + ["US_TOT"]
    proxy = []
    for c in montos:
        s = numero(ajuste[c])
        proxy.append(dict(variable=c, distintos=s.nunique(), no_cero=int(s.fillna(0).ne(0).sum()),
                          correlacion=s.corr(ajuste.Pago) if s.nunique()>1 else np.nan))
    tabla(pd.DataFrame(proxy), "proxies")
    comp = numero(ajuste.VAL_SH) + numero(ajuste.VAL_SP)
    razones = ajuste.Pago / numero(ajuste.US_TOT).replace(0,np.nan)
    diagnostico = dict(fraccion_suma_exacta=float((comp-ajuste.Pago).abs().le(.011).mean()),
                       error_medio_suma=float((comp-ajuste.Pago).abs().mean()),
                       cambio_p05=razones.quantile(.05), cambio_p95=razones.quantile(.95))
    c_modelo = elegido if elegido.startswith("CatBoost") else "CatBoost 4"
    ampliadas = VARIABLES + ["VAL_SH", "VAL_SP", "US_TOT", "VAL_UTI"]
    for d in (ajuste, validacion):
        d[ampliadas[len(VARIABLES):]] = d[ampliadas[len(VARIABLES):]].apply(numero).astype(float)
    contaminado = ajustar(c_modelo, ajuste[ampliadas], ajuste.Pago)
    filas.append(dict(modelo=c_modelo+" con importes", etapa="Auditoría de fuga",
                      **metricas(validacion.Pago, contaminado.predict(validacion[ampliadas]))))
    elegido_modelo = ajustar(elegido, entrenamiento[VARIABLES], entrenamiento.Pago)
    pred = elegido_modelo.predict(prueba[VARIABLES])
    filas.append(dict(modelo=elegido, etapa="Prueba", **metricas(prueba.Pago, pred)))
    filas.append(dict(modelo="Mediana", etapa="Prueba", **metricas(prueba.Pago, np.full(len(prueba), entrenamiento.Pago.median()))))
    tabla(pd.DataFrame(filas), "modelos")
    por_hospital = pd.DataFrame({"hospital": prueba.Hospital, "real": prueba.Pago,
                                 "abs": np.abs(pred-prueba.Pago)}).groupby("hospital").sum()
    rng = np.random.default_rng(SEMILLA)
    replicas = []
    for _ in range(1000):
        remuestreo = por_hospital.iloc[rng.integers(0, len(por_hospital), len(por_hospital))]
        replicas.append(100*remuestreo["abs"].sum()/remuestreo.real.sum())
    diagnostico["wape_ic"] = list(np.quantile(replicas, [.025, .975]))
    prueba["Predicción"] = pred
    prueba["Hospital conocido"] = prueba.Hospital.isin(entrenamiento.Hospital).map({True:"Sí",False:"No"})
    segmentos = []
    for col in ["Región", "Hospital conocido", "UCI", "Mes de procesamiento"]:
        for g,d in prueba.groupby(col):
            segmentos.append(dict(variable=col, grupo=g, **metricas(d.Pago, d.Predicción)))
    tabla(pd.DataFrame(segmentos), "errores")
    (SALIDAS / "modelo.json").write_text(json.dumps(dict(modelo=elegido, **diagnostico), indent=2))
    graficos(elegido_modelo, elegido, prueba, entrenamiento)


if __name__ == "__main__":
    ejecutar()
