"""Interpretación del modelo final con SHAP"""

from __future__ import annotations

import warnings

import joblib
import numpy as np
import pandas as pd

import comun
import config
import variables as var


def cargar() -> tuple[dict, pd.DataFrame, pd.DataFrame]:
    paquete = joblib.load(config.MODELOS / "modelo_final.joblib")
    base = pd.read_parquet(config.PROCESADOS / "base_analitica.parquet")
    base["conjunto"] = comun.particion(base)
    prueba = base[base["conjunto"] == "prueba"].reset_index(drop=True)
    prueba["volumen_hospital"] = prueba["cnes"].map(paquete["volumen_hospital"]).fillna(0).astype(float)
    X, _ = comun.preparar_X(prueba, paquete["columnas"], var.categoricas(), paquete["categorias"])
    return paquete, prueba, X


def explicacion(paquete: dict, X: pd.DataFrame):
    import shap
    contrib = paquete["modelo"].modelo_.predict(X, pred_contrib=True)
    valores, base_valor = contrib[:, :-1], contrib[:, -1]
    datos = X.copy()
    for c in datos.columns:
        if isinstance(datos[c].dtype, pd.CategoricalDtype):
            datos[c] = np.nan
    mostrar = X.astype(object).where(X.notna(), "faltante").to_numpy()
    return shap.Explanation(values=valores, base_values=base_valor, data=datos.to_numpy(dtype=float),
                            display_data=mostrar, feature_names=list(X.columns))


def unidad(paquete: dict) -> str:
    return "R$" if paquete["objetivo"] == "l1" else "log(1 + costo)"


def importancia(exp, paquete) -> pd.DataFrame:
    peso = np.abs(exp.values).mean(axis=0)
    t = pd.DataFrame({"variable": exp.feature_names, "shap_medio_abs": peso})
    t["pct"] = 100 * t["shap_medio_abs"] / t["shap_medio_abs"].sum()
    desc = var.CATALOGO_DF.set_index("variable")["descripcion"]
    t["descripcion"] = t["variable"].map(desc).fillna("Internaciones del hospital en entrenamiento")
    t["unidad"] = unidad(paquete)
    return t.sort_values("shap_medio_abs", ascending=False).reset_index(drop=True)


def figura_importancia(t: pd.DataFrame, paquete: dict, n: int = 15) -> None:
    import matplotlib.pyplot as plt
    t = t.head(n).iloc[::-1]
    fig, ax = plt.subplots(figsize=(7.5, 0.33 * n + 1))
    ax.barh(t["variable"], t["shap_medio_abs"], color=comun.AZUL, height=0.65)
    for y, (v, p) in enumerate(zip(t["shap_medio_abs"], t["pct"])):
        ax.text(v, y, f"  {comun.numero(v, 0 if unidad(paquete) == 'R$' else 3)} ({comun.numero(p, 1)} %)",
                va="center", fontsize=8, color=comun.TINTA_2)
    ax.set_xlabel(f"|SHAP| medio ({unidad(paquete)})")
    ax.set_title("Importancia global: cuánto mueve cada variable la predicción")
    ax.set_xlim(0, t["shap_medio_abs"].max() * 1.3)
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "shap_importancia")


def figura_beeswarm(exp, paquete: dict, n: int = 15) -> None:
    import matplotlib.pyplot as plt
    import shap
    from matplotlib.colors import LinearSegmentedColormap
    mapa = LinearSegmentedColormap.from_list("azul", [comun.RAMPA_AZUL[1], comun.RAMPA_AZUL[6]])
    plt.figure()
    shap.plots.beeswarm(exp, max_display=n, show=False, color=mapa, plot_size=(8, 0.38 * n + 1.5))
    fig = plt.gcf()
    ax = fig.axes[0]
    ax.set_xlabel(f"Valor SHAP ({unidad(paquete)}): efecto sobre la predicción")
    ax.set_title("Beeswarm: cada punto es una internación del conjunto de prueba "
                 "(gris = variable categórica)", fontsize=10)
    comun.traducir_shap(fig)
    comun.guardar_figura(fig, "shap_beeswarm")


def figura_dependencia(exp, X: pd.DataFrame, variable: str, paquete: dict,
                       etiquetas: dict | None = None) -> None:
    import matplotlib.pyplot as plt
    j = exp.feature_names.index(variable)
    shap_v = exp.values[:, j]
    fig, ax = plt.subplots(figsize=(7, 4))
    if isinstance(X[variable].dtype, pd.CategoricalDtype):
        d = pd.DataFrame({"cat": X[variable].astype("string").fillna("faltante"), "shap": shap_v})
        top = d["cat"].value_counts().head(10).index
        d = d[d["cat"].isin(top)]
        orden = d.groupby("cat")["shap"].median().sort_values().index
        datos = [d.loc[d["cat"] == c, "shap"] for c in orden]
        nombres = [f"{c} {etiquetas.get(c, '')}".strip()[:55] if etiquetas else str(c)[:55] for c in orden]
        ax.boxplot(datos, orientation="horizontal", widths=0.5, showfliers=False,
                   medianprops={"color": comun.NARANJA, "linewidth": 2},
                   boxprops={"color": comun.AZUL}, whiskerprops={"color": comun.AZUL},
                   capprops={"color": comun.AZUL})
        ax.set_yticks(range(1, len(nombres) + 1), nombres, fontsize=8)
        ax.set_xlabel(f"Valor SHAP ({unidad(paquete)})")
        ax.grid(axis="y", visible=False)
    else:
        x = X[variable].astype(float)
        ruido = np.random.default_rng(1).uniform(-0.15, 0.15, len(x)) if x.nunique() < 30 else 0
        ax.scatter(x + ruido, shap_v, s=6, alpha=0.3, color=comun.AZUL, edgecolor="none")
        ax.axhline(0, color=comun.GRIS, linewidth=1)
        ax.set_xlabel(variable)
        ax.set_ylabel(f"Valor SHAP ({unidad(paquete)})")
    ax.set_title(f"Dependencia: {variable}")
    comun.guardar_figura(fig, f"shap_dependencia_{variable}")


def caso(exp, prueba: pd.DataFrame, pred: np.ndarray, i: int, nombre: str, paquete: dict,
         n: int = 12) -> pd.DataFrame:
    import matplotlib.pyplot as plt
    import shap
    plt.figure()
    shap.plots.waterfall(exp[i], max_display=n, show=False)
    fig = plt.gcf()
    fig.set_size_inches(8, 0.4 * n + 1.5)
    fig.axes[0].set_title(f"Internación de costo {nombre}: observado "
                          f"{comun.reales_fig(prueba.loc[i, 'VAL_TOT'])}, predicho "
                          f"{comun.reales_fig(pred[i])}", fontsize=10, loc="left")
    comun.traducir_shap(fig)
    comun.guardar_figura(fig, f"shap_caso_{nombre}")
    t = pd.DataFrame({"variable": exp.feature_names, "valor": exp.display_data[i],
                      "shap": exp.values[i]})
    t = t.reindex(t["shap"].abs().sort_values(ascending=False).index).head(n)
    t.insert(0, "caso", nombre)
    t["observado"] = prueba.loc[i, "VAL_TOT"]
    t["predicho"] = pred[i]
    t["valor_base"] = exp.base_values[i]
    return t


# -- programa principal

def main() -> None:
    config.crear_carpetas()
    comun.estilo()
    warnings.filterwarnings("ignore", message="All-NaN slice encountered")
    paquete, prueba, X = cargar()
    pred = paquete["modelo"].predict(X)
    exp = explicacion(paquete, X)

    t = importancia(exp, paquete)
    t.to_csv(config.TABLAS / "shap_importancia.csv", index=False)
    figura_importancia(t, paquete)
    figura_beeswarm(exp, paquete)

    p = pd.read_csv(config.CARPETA / "procedimientos_sigtap.csv", dtype=str)
    etiquetas = dict(zip(p["codigo"], p["nombre"].str.capitalize()))
    numericas = [v for v in t["variable"] if not isinstance(X[v].dtype, pd.CategoricalDtype)
                 and X[v].nunique() > 2]
    categoricas = [v for v in t["variable"] if isinstance(X[v].dtype, pd.CategoricalDtype)]
    elegidas = numericas[:2] + categoricas[:2]
    for v in elegidas:
        figura_dependencia(exp, X, v, paquete, etiquetas if v.startswith("proc") else None)

    alto = int(prueba["VAL_TOT"].idxmax())
    bajo = int(prueba["VAL_TOT"].idxmin())
    casos = pd.concat([caso(exp, prueba, pred, alto, "alto", paquete),
                       caso(exp, prueba, pred, bajo, "bajo", paquete)])
    casos.to_csv(config.TABLAS / "shap_casos.csv", index=False)
    print(t.head(10)[["variable", "shap_medio_abs", "pct"]].to_string(index=False))


if __name__ == "__main__":
    main()
