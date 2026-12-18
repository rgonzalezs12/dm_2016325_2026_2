"""Comparación afinamiento y evaluación de los modelos"""

from __future__ import annotations

import json
import time

import joblib
import numpy as np
import pandas as pd
from sklearn.base import clone
from sklearn.model_selection import KFold

import comun
import config
import variables as var

ESTANCIA_UCI = ["dias_perm", "dias_uti", "uso_uti", "uso_uti_int"]


def columnas_final() -> list[str]:
    return var.variables_de(("ingreso", "alta")) + ["volumen_hospital"]


def columnas_ingreso() -> list[str]:
    return var.variables_de(("ingreso",)) + ["volumen_hospital"]


def candidatos() -> dict:
    return {
        "Línea base: mediana por procedimiento": comun.MedianaPorGrupo("proc_rea"),
        "Regresión ridge (log)": comun.regresion_ridge(),
        "Random Forest (log)": comun.bosque_aleatorio(),
        "LightGBM (log)": comun.ModeloLGBM("log"),
        "LightGBM (L1)": comun.ModeloLGBM("l1"),
    }


def matrices(entrena: pd.DataFrame, valida: pd.DataFrame, columnas: list[str]):
    entrena = entrena.assign(volumen_hospital=comun.volumen_hospital(entrena, entrena))
    valida = valida.assign(volumen_hospital=comun.volumen_hospital(entrena, valida))
    columnas = [c for c in columnas if c in entrena.columns and entrena[c].notna().any()]
    X_e, cats = comun.preparar_X(entrena, columnas, var.categoricas())
    X_v, _ = comun.preparar_X(valida, columnas, var.categoricas(), cats)
    return X_e, X_v, cats, columnas


def validacion_cruzada(entrenamiento: pd.DataFrame, columnas: list[str], modelos: dict,
                       pliegues: int = config.PLIEGUES_CV) -> pd.DataFrame:
    kf = KFold(pliegues, shuffle=True, random_state=config.SEMILLA)
    filas = []
    for k, (i_e, i_v) in enumerate(kf.split(entrenamiento), start=1):
        e, v = entrenamiento.iloc[i_e], entrenamiento.iloc[i_v]
        X_e, X_v, _, _ = matrices(e, v, columnas)
        for nombre, modelo in modelos.items():
            inicio = time.time()
            m = clone(modelo).fit(X_e, e["VAL_TOT"])
            pred = m.predict(X_v)
            filas.append({"modelo": nombre, "pliegue": k, **comun.metricas(v["VAL_TOT"], pred),
                          "segundos": round(time.time() - inicio, 1)})
        print(f"  pliegue {k} listo")
    return pd.DataFrame(filas)


def resumir_cv(cv: pd.DataFrame) -> pd.DataFrame:
    r = cv.groupby("modelo", sort=False).agg(
        wape_medio=("WAPE", "mean"), wape_desv=("WAPE", "std"), mae_medio=("MAE", "mean"),
        rmse_medio=("RMSE", "mean"), r2_medio=("R2", "mean"), segundos=("segundos", "sum"))
    return r.sort_values("wape_medio").reset_index()


def afinar(entrenamiento: pd.DataFrame, columnas: list[str], objetivo: str,
           n_combinaciones: int = 20) -> tuple[dict, pd.DataFrame]:
    rng = np.random.default_rng(config.SEMILLA)
    espacio = {"num_leaves": [31, 63, 127, 255], "learning_rate": [0.03, 0.05, 0.1],
               "n_estimators": [600, 1000, 2000], "min_child_samples": [5, 10, 20, 50],
               "colsample_bytree": [0.6, 0.8, 1.0], "reg_lambda": [0.0, 1.0, 5.0],
               "cat_smooth": [1.0, 10.0], "cat_l2": [1.0, 10.0],
               "min_data_per_group": [5, 20, 100], "max_cat_threshold": [32, 64]}
    combinaciones = [{k: v[rng.integers(len(v))] for k, v in espacio.items()}
                     for _ in range(n_combinaciones)]
    combinaciones.insert(0, {})
    kf = KFold(3, shuffle=True, random_state=config.SEMILLA)
    pliegues = []
    for i_e, i_v in kf.split(entrenamiento):
        e, v = entrenamiento.iloc[i_e], entrenamiento.iloc[i_v]
        X_e, X_v, _, _ = matrices(e, v, columnas)
        pliegues.append((X_e, e["VAL_TOT"], X_v, v["VAL_TOT"]))
    filas = []
    for i, params in enumerate(combinaciones):
        wapes = []
        for X_e, y_e, X_v, y_v in pliegues:
            m = comun.ModeloLGBM(objetivo=objetivo, **params).fit(X_e, y_e)
            wapes.append(comun.wape(y_v, m.predict(X_v)))
        filas.append({"combinacion": i, **comun.ModeloLGBM(objetivo=objetivo, **params).get_params(),
                      "wape_cv": float(np.mean(wapes))})
    tabla = pd.DataFrame(filas).sort_values("wape_cv").reset_index(drop=True)
    mejores = combinaciones[int(tabla.loc[0, "combinacion"])]
    return mejores, tabla


def bootstrap_wape(y, pred, n: int = 1000) -> dict:
    rng = np.random.default_rng(config.SEMILLA)
    y = np.asarray(y, dtype=float)
    pred = np.asarray(pred, dtype=float)
    valores = []
    for _ in range(n):
        i = rng.integers(0, len(y), len(y))
        valores.append(comun.wape(y[i], pred[i]))
    valores = np.array(valores)
    return {"wape": comun.wape(y, pred), "ic95_inferior": float(np.percentile(valores, 2.5)),
            "ic95_superior": float(np.percentile(valores, 97.5)),
            "pct_remuestras_bajo_meta": float(100 * (valores < config.META_WAPE).mean())}


def wape_por_grupo(prueba: pd.DataFrame, pred: np.ndarray) -> pd.DataFrame:
    d = prueba.assign(pred=pred)
    d["decil_costo"] = pd.qcut(d["VAL_TOT"].rank(method="first"), 10,
                               labels=[f"D{i:02d}" for i in range(1, 11)]).astype(str)
    d["uso_uti_txt"] = d["uso_uti"].map({0: "No usó UCI", 1: "Usó UCI"})
    top_proc = d["proc_rea"].value_counts().head(8).index
    d["procedimiento"] = d["proc_rea"].where(d["proc_rea"].isin(top_proc), "Otros")
    filas = []
    for grupo in ["region_hosp", "uso_uti_txt", "desenlace", "grupo_proc", "procedimiento",
                  "faec_tp", "anio_inter", "grupo_edad", "decil_costo"]:
        for valor, g in d.groupby(grupo, observed=True):
            if len(g) < 20:
                continue
            filas.append({"grupo": grupo, "valor": str(valor), "internaciones": len(g),
                          "pct_costo_total": 100 * g["VAL_TOT"].sum() / d["VAL_TOT"].sum(),
                          "wape": comun.wape(g["VAL_TOT"], g["pred"]),
                          "sesgo_pct": 100 * (g["pred"].sum() - g["VAL_TOT"].sum()) / g["VAL_TOT"].sum()})
    return pd.DataFrame(filas)


def ajustar_y_evaluar(entrena, prueba, columnas, modelo):
    X_e, X_p, cats, cols = matrices(entrena, prueba, columnas)
    m = clone(modelo).fit(X_e, entrena["VAL_TOT"])
    pred = m.predict(X_p)
    return m, pred, cats, cols


# -- figuras

def figura_cv(resumen: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    r = resumen.sort_values("wape_medio", ascending=False)
    fig, ax = plt.subplots(figsize=(7.5, 3.4))
    y = np.arange(len(r))
    ax.errorbar(r["wape_medio"], y, xerr=r["wape_desv"], fmt="o", color=comun.AZUL,
                ecolor=comun.RAMPA_AZUL[2], elinewidth=4, markersize=8)
    for yi, w in zip(y, r["wape_medio"]):
        ax.text(w, yi + 0.25, f"{comun.numero(w, 1)} %", ha="center", fontsize=8, color=comun.TINTA)
    ax.axvline(config.META_WAPE, color=comun.NARANJA, linewidth=1.5)
    ax.text(config.META_WAPE, len(r) - 0.4, "  meta 15 %", color=comun.TINTA_2, fontsize=8)
    ax.set_yticks(y, r["modelo"])
    ax.set_xlabel("WAPE en validación cruzada (%), media y desviación de 5 pliegues")
    ax.set_title("Comparación de modelos")
    ax.set_xlim(0, max(r["wape_medio"].max() * 1.15, config.META_WAPE * 1.3))
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "mod_comparacion_cv")


def figura_obs_pred(y, pred) -> None:
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(5.8, 5.2))
    ax.scatter(y, pred, s=6, alpha=0.25, color=comun.AZUL, edgecolor="none")
    lim = [min(np.min(y), np.min(pred)) * 0.8, max(np.max(y), np.max(pred)) * 1.2]
    ax.plot(lim, lim, color=comun.NARANJA, linewidth=1.5)
    ax.set_xscale("log")
    ax.set_yscale("log")
    ax.set_xlim(lim)
    ax.set_ylim(lim)
    comun.formato_eje(ax, "x")
    comun.formato_eje(ax, "y")
    ax.set_xlabel("Costo observado (R$, escala log)")
    ax.set_ylabel("Costo predicho (R$, escala log)")
    ax.set_title("Conjunto de prueba: observado y predicho")
    comun.guardar_figura(fig, "mod_observado_predicho")


def figura_grupos(tabla: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    nombres = {"region_hosp": "Región", "uso_uti_txt": "UCI", "desenlace": "Desenlace",
               "grupo_proc": "Procedimiento", "anio_inter": "Año", "decil_costo": "Decil del costo"}
    t = tabla[tabla["grupo"].isin(list(nombres))].copy()
    t["etiqueta"] = t["grupo"].map(nombres) + ": " + t["valor"]
    t = t.sort_values(["grupo", "valor"], key=lambda s: s.map(list(nombres).index)
                      if s.name == "grupo" else s).iloc[::-1]
    fig, ax = plt.subplots(figsize=(7.5, 0.28 * len(t) + 1.2))
    y = np.arange(len(t))
    ax.hlines(y, 0, t["wape"], color=comun.RAMPA_AZUL[1], linewidth=2)
    ax.plot(t["wape"], y, "o", color=comun.AZUL)
    ax.axvline(config.META_WAPE, color=comun.NARANJA, linewidth=1.5)
    ax.set_yticks(y, t["etiqueta"], fontsize=8)
    ax.set_xlabel("WAPE en el conjunto de prueba (%)")
    ax.set_title("Error del modelo final por subgrupo")
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "mod_wape_subgrupos")


def figura_conjuntos(tabla: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    t = tabla.iloc[::-1]
    fig, ax = plt.subplots(figsize=(7.5, 3.2))
    y = np.arange(len(t))
    colores = [comun.GRIS if "proxies" in n else comun.AZUL for n in t["conjunto"]]
    ax.barh(y, t["wape_medio"], color=colores, height=0.6)
    for yi, w in zip(y, t["wape_medio"]):
        ax.text(w, yi, f"  {comun.numero(w, 1)} %", va="center", fontsize=8, color=comun.TINTA)
    ax.axvline(config.META_WAPE, color=comun.NARANJA, linewidth=1.5)
    ax.set_yticks(y, t["conjunto"], fontsize=8)
    ax.set_xlabel("WAPE en validación cruzada (%)")
    ax.set_title("¿Cuánto se puede anticipar? Error según las variables disponibles")
    ax.set_xlim(0, max(t["wape_medio"].max() * 1.25, config.META_WAPE * 1.3))
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "mod_conjuntos_variables")


# -- programa principal

def main() -> None:
    config.crear_carpetas()
    comun.estilo()
    base = pd.read_parquet(config.PROCESADOS / "base_analitica.parquet")
    base["conjunto"] = comun.particion(base)
    entrenamiento = base[base["conjunto"] == "entrenamiento"].reset_index(drop=True)
    prueba = base[base["conjunto"] == "prueba"].reset_index(drop=True)
    final = columnas_final()

    print("1. Validación cruzada de los modelos candidatos")
    cv = validacion_cruzada(entrenamiento, final, candidatos())
    resumen = resumir_cv(cv)
    resumen.to_csv(config.TABLAS / "mod_cv_resumen.csv", index=False)
    figura_cv(resumen)
    print(resumen[["modelo", "wape_medio", "wape_desv"]].to_string(index=False))

    print("2. Afinamiento de LightGBM")
    lgbm = resumen[resumen["modelo"].str.startswith("LightGBM")].iloc[0]["modelo"]
    objetivo = "l1" if "L1" in lgbm else "log"
    mejores, _ = afinar(entrenamiento, final, objetivo)
    afinado = comun.ModeloLGBM(objetivo=objetivo, **mejores)
    cv_af = validacion_cruzada(entrenamiento, final, {"LightGBM afinado": afinado})
    cv = pd.concat([cv, cv_af], ignore_index=True)
    resumen = resumir_cv(cv)
    resumen.to_csv(config.TABLAS / "mod_cv_resumen.csv", index=False)
    figura_cv(resumen)

    todos = {**candidatos(), "LightGBM afinado": afinado}
    nombre_final = resumen.iloc[0]["modelo"]
    modelo_final = todos[nombre_final]
    print(f"   modelo final: {nombre_final}")

    print("3. Evaluación en el conjunto de prueba")
    filas = []
    predicciones = {}
    for nombre, modelo in todos.items():
        m, pred, cats, cols = ajustar_y_evaluar(entrenamiento, prueba, final, modelo)
        predicciones[nombre] = pred
        filas.append({"modelo": nombre, "es_final": nombre == nombre_final,
                      **comun.metricas(prueba["VAL_TOT"], pred)})
        if nombre == nombre_final:
            final_m, final_cats, final_cols = m, cats, cols
    tabla_prueba = pd.DataFrame(filas).sort_values("WAPE")
    tabla_prueba.to_csv(config.TABLAS / "mod_prueba.csv", index=False)
    pred_final = predicciones[nombre_final]
    boot = bootstrap_wape(prueba["VAL_TOT"], pred_final)
    grupos = wape_por_grupo(prueba, pred_final)
    grupos.to_csv(config.TABLAS / "mod_wape_subgrupos.csv", index=False)
    figura_obs_pred(prueba["VAL_TOT"], pred_final)
    figura_grupos(grupos)

    print("4. Validación temporal: entrena con 2024 y predice 2025")
    anio_cmpt = base["competencia"].str[:4].astype(int)
    t_e = base[anio_cmpt == config.ANIOS[0]].reset_index(drop=True)
    t_p = base[anio_cmpt == config.ANIOS[1]].reset_index(drop=True)
    _, pred_t, _, _ = ajustar_y_evaluar(t_e, t_p, final, modelo_final)
    temporal = pd.DataFrame([{"entrenamiento": f"competencia {config.ANIOS[0]}",
                              "prueba": f"competencia {config.ANIOS[1]}",
                              "internaciones_entrenamiento": len(t_e), "internaciones_prueba": len(t_p),
                              **comun.metricas(t_p["VAL_TOT"], pred_t)}])
    temporal.to_csv(config.TABLAS / "mod_temporal.csv", index=False)

    print("5. Conjuntos de variables")
    conjuntos = {
        "Al ingreso (sin estancia, UCI, desenlace ni procedimiento realizado)": columnas_ingreso(),
        "Al alta sin días de permanencia ni UCI": [c for c in final if c not in ESTANCIA_UCI],
        "Al alta (modelo final)": final,
        "Al alta + proxies (no válido para la meta)": final + var.proxies(),
    }
    filas = []
    for nombre, cols in conjuntos.items():
        cv_c = validacion_cruzada(entrenamiento, cols, {nombre: modelo_final})
        filas.append({"conjunto": nombre, "variables": len(cols),
                      "wape_medio": cv_c["WAPE"].mean(), "wape_desv": cv_c["WAPE"].std()})
    tabla_conj = pd.DataFrame(filas)
    _, pred_ing, _, _ = ajustar_y_evaluar(entrenamiento, prueba, columnas_ingreso(), modelo_final)
    tabla_conj["wape_prueba"] = np.nan
    tabla_conj.loc[tabla_conj["conjunto"].str.startswith("Al ingreso"), "wape_prueba"] = \
        comun.wape(prueba["VAL_TOT"], pred_ing)
    tabla_conj.loc[tabla_conj["conjunto"] == "Al alta (modelo final)", "wape_prueba"] = \
        comun.wape(prueba["VAL_TOT"], pred_final)
    tabla_conj.to_csv(config.TABLAS / "mod_conjuntos.csv", index=False)
    figura_conjuntos(tabla_conj)

    volumen = entrenamiento["cnes"].value_counts()
    joblib.dump({"nombre": nombre_final, "modelo": final_m, "columnas": final_cols,
                 "categorias": final_cats, "objetivo": objetivo, "volumen_hospital": volumen},
                config.MODELOS / "modelo_final.joblib")
    resumen_final = {
        "modelo": nombre_final, "objetivo": objetivo, "hiperparametros": modelo_final.get_params(),
        "variables": final_cols, "internaciones_entrenamiento": len(entrenamiento),
        "internaciones_prueba": len(prueba),
        "prueba": comun.metricas(prueba["VAL_TOT"], pred_final), "bootstrap": boot,
        "meta_wape": config.META_WAPE, "cumple_meta": bool(boot["wape"] < config.META_WAPE),
    }
    with open(config.TABLAS / "mod_final.json", "w", encoding="utf-8") as f:
        json.dump(resumen_final, f, ensure_ascii=False, indent=2, default=float)
    print(f"Modelo final: WAPE en prueba {boot['wape']:.2f} % "
          f"(IC 95 % {boot['ic95_inferior']:.2f} a {boot['ic95_superior']:.2f})")


if __name__ == "__main__":
    main()
