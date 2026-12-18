"""
interpretacion_shap.py
----------------------
Interpretación de los modelos finales con valores SHAP.

Los valores SHAP descomponen la predicción de cada internación, en escala log(R$), como el
valor base (la predicción promedio) más la contribución de cada variable. Como el modelo
trabaja en logaritmo, exp(contribución) es un factor multiplicativo sobre el costo: 1,25
significa +25 % frente a lo esperado y 0,80 significa −20 %.

Se calculan sobre una muestra aleatoria del conjunto de prueba. Los gráficos dibujan con
matplotlib y llaman plt.show() para que el .qmd los muestre.
"""
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
import shap
from scipy import sparse

import descriptivo as ds
import modelos as md

N_MUESTRA = 5000
AZUL, GRIS, NARANJA = ds.AZUL, ds.GRIS, ds.NARANJA


def muestra_test(test, n=N_MUESTRA):
    """Muestra aleatoria del conjunto de prueba sobre la que se calculan los SHAP."""
    return test.sample(n=min(n, len(test)), random_state=md.SEMILLA)


# ---------------------------------------------------------------------------
# Cálculo de los valores SHAP
# ---------------------------------------------------------------------------
def shap_lgbm(modelo, X):
    """
    SHAP exactos (TreeExplainer) del LightGBM ajustado. Devuelve:
    valores SHAP por variable, datos transformados (los que ve el modelo) y valor base.
    """
    Xt = modelo.named_steps["pre"].transform(X)
    explicador = shap.TreeExplainer(modelo.named_steps["modelo"])
    valores = pd.DataFrame(explicador.shap_values(Xt), index=X.index, columns=Xt.columns)
    base = float(np.ravel(explicador.expected_value)[0])
    return valores, Xt, base


def comprobar_aditividad(modelo, X, valores, base):
    """Diferencia máxima entre predicción del modelo (log) y valor base + suma de SHAP."""
    pred = modelo.predict(X)
    return float(np.abs(pred - (base + valores.sum(axis=1).to_numpy())).max())


def shap_ridge(modelo, X_train, X, variables):
    """
    SHAP del modelo lineal. Para un modelo lineal con variables independientes la
    contribución de cada columna es coef · (x − media en train); es lo que calcula
    shap.LinearExplainer. Las columnas de una misma variable categórica (one-hot) se suman
    para obtener un valor por variable, comparable con el de LightGBM.
    """
    pre, ridge = modelo.named_steps["pre"], modelo.named_steps["modelo"]
    entrenamiento, T = pre.transform(X_train), pre.transform(X)
    media = np.asarray(entrenamiento.mean(axis=0)).ravel()
    T = T.toarray() if sparse.issparse(T) else np.asarray(T)
    contribucion = (T - media) * ridge.coef_

    candidatas = sorted(variables, key=len, reverse=True)       # el prefijo más largo primero

    def variable_de(nombre):
        nombre = nombre.split("__", 1)[1]
        return next(v for v in candidatas if nombre == v or nombre.startswith(v + "_"))

    columnas = [variable_de(n) for n in pre.get_feature_names_out()]
    df = pd.DataFrame(contribucion, index=X.index, columns=columnas)
    return df.T.groupby(level=0).sum().T


# ---------------------------------------------------------------------------
# Importancia global y comparación entre modelos
# ---------------------------------------------------------------------------
def importancia_global(valores):
    """Importancia de cada variable: promedio del valor absoluto de su SHAP."""
    imp = valores.abs().mean().sort_values(ascending=False)
    return pd.DataFrame({"|SHAP| medio (log R$)": imp,
                         "% del total": 100 * imp / imp.sum(),
                         "efecto típico (×)": np.exp(imp)}).round(3)


def grafico_importancia(tabla, n=15):
    """Barras de la importancia global de las n variables más importantes."""
    plt.close("all")
    ds.estilo()
    t = tabla.head(n).iloc[::-1]
    fig, ax = plt.subplots(figsize=(7, 0.3 * len(t) + 1.4))
    ax.barh(t.index, t["|SHAP| medio (log R$)"], color=AZUL)
    ax.set_xlabel("Promedio de |SHAP| (log R$)")
    ax.grid(axis="y", visible=False)
    plt.tight_layout()
    plt.show()


def comparar_importancias(valores_lgbm, valores_ridge, n=12):
    """Importancia global de las mismas variables en LightGBM y en Ridge (misma escala)."""
    a, b = valores_lgbm.abs().mean(), valores_ridge.abs().mean()
    orden = a.sort_values(ascending=False).head(n).index
    return pd.DataFrame({"LightGBM": a[orden], "Ridge": b[orden]}).round(3)


def grafico_comparacion(tabla):
    """Barras agrupadas de la importancia en ambos modelos."""
    plt.close("all")
    ds.estilo()
    t = tabla.iloc[::-1]
    y = np.arange(len(t))
    fig, ax = plt.subplots(figsize=(7, 0.45 * len(t) + 1.4))
    ax.barh(y + 0.2, t["LightGBM"], height=0.38, color=AZUL, label="LightGBM")
    ax.barh(y - 0.2, t["Ridge"], height=0.38, color=NARANJA, label="Ridge")
    ax.set_yticks(y, t.index)
    ax.set_xlabel("Promedio de |SHAP| (log R$)")
    ax.grid(axis="y", visible=False)
    ax.legend(frameon=False)
    plt.tight_layout()
    plt.show()


# ---------------------------------------------------------------------------
# Beeswarm y dependencia
# ---------------------------------------------------------------------------
def _como_numerico(Xt, valores):
    """
    Datos numéricos para colorear el beeswarm. Las categóricas se reemplazan por el orden de
    sus niveles según el efecto medio (SHAP) de cada nivel: color alto = nivel que más sube el costo.
    """
    Xn = pd.DataFrame(index=Xt.index)
    for c in Xt.columns:
        if isinstance(Xt[c].dtype, pd.CategoricalDtype):
            efecto = valores[c].groupby(Xt[c], observed=True).mean()
            Xn[c] = Xt[c].astype(str).map(efecto.rank()).astype(float)
        else:
            Xn[c] = Xt[c].astype(float)
    return Xn


def grafico_beeswarm(valores, Xt, n=15):
    """Beeswarm de SHAP: una nube por variable; cada punto es una internación."""
    plt.close("all")
    plt.figure()
    shap.summary_plot(valores.to_numpy(), _como_numerico(Xt, valores), max_display=n,
                      show=False, plot_size=(9, 0.4 * n + 1.5))
    plt.xlabel("SHAP (log R$): empuja el costo hacia arriba (+) o hacia abajo (−)")
    plt.tight_layout()
    plt.show()


def grafico_dependencia(valores, Xt, variable, niveles=12, escala_log=False):
    """
    Efecto de una variable sobre el costo, como factor multiplicativo exp(SHAP).
    Numéricas: dispersión y mediana móvil. Categóricas: distribución por nivel (los más frecuentes).
    """
    plt.close("all")
    ds.estilo()
    efecto = np.exp(valores[variable])
    fig, ax = plt.subplots(figsize=(7, 3.8))
    if isinstance(Xt[variable].dtype, pd.CategoricalDtype):
        frecuentes = Xt[variable].value_counts().head(niveles).index
        orden = efecto.groupby(Xt[variable], observed=True).median().loc[frecuentes].sort_values()
        datos = [efecto[Xt[variable] == nv] for nv in orden.index]
        caja = ax.boxplot(datos, vert=False, tick_labels=[str(n) for n in orden.index],
                          showfliers=False, patch_artist=True,
                          medianprops={"color": NARANJA}, boxprops={"facecolor": "#cce3fd"})
        ax.set_xlabel("Efecto sobre el costo (× frente al promedio)")
        ax.grid(axis="y", visible=False)
        ax.axvline(1, color=GRIS, lw=0.8, ls="--")
    else:
        x = Xt[variable].astype(float)
        ax.scatter(x, efecto, s=5, alpha=0.3, color=AZUL)
        tramos = pd.qcut(x, q=20, duplicates="drop")
        ax.plot(x.groupby(tramos, observed=True).median(), efecto.groupby(tramos, observed=True).median(),
                color=NARANJA, lw=2, label="mediana por tramo")
        ax.axhline(1, color=GRIS, lw=0.8, ls="--")
        ax.set_xlabel(variable)
        ax.set_ylabel("Efecto sobre el costo (× frente al promedio)")
        if escala_log:
            ax.set_xscale("log")
        ax.legend(frameon=False)
    plt.tight_layout()
    plt.show()


# ---------------------------------------------------------------------------
# Casos individuales
# ---------------------------------------------------------------------------
def elegir_casos(muestra, pred, percentil_alto=0.99, percentil_bajo=0.10, todos=None):
    """
    Una internación de costo alto y una de costo bajo de la muestra. Entre las que superan el
    percentil `percentil_alto` (o están bajo `percentil_bajo`) del costo observado en test, se
    toma la mejor predicha, para que la explicación corresponda a un caso que el modelo entiende.
    `pred` son las predicciones (R$) de todo test, en el mismo orden que `todos` (test).
    """
    pred = pd.Series(pred, index=todos.index)
    y = todos["VAL_TOT"]
    alto, bajo = y.quantile(percentil_alto), y.quantile(percentil_bajo)
    err = (pred[muestra.index] - y[muestra.index]).abs() / y[muestra.index]
    sel_alto = err[y[muestra.index] >= alto].idxmin()
    sel_bajo = err[y[muestra.index] <= bajo].idxmin()
    return {"alto": sel_alto, "bajo": sel_bajo}


def resumen_caso(idx, todos, pred, base):
    """Costo observado, predicho y esperado en promedio (valor base) de una internación."""
    pred = pd.Series(pred, index=todos.index)
    return pd.Series({"costo observado (R$)": round(float(todos.loc[idx, "VAL_TOT"]), 1),
                      "costo predicho (R$)": round(float(pred[idx]), 1),
                      "costo base del modelo (R$)": round(float(np.exp(base)), 1)}, name=idx)


def _formato(valor):
    if isinstance(valor, (float, np.floating)):
        return f"{valor:,.0f}" if abs(valor) >= 100 else f"{valor:.1f}"
    return str(valor)


def tabla_caso(valores, Xt, idx, k=8):
    """Las k variables que más empujan la predicción de una internación, con su valor."""
    c = valores.loc[idx]
    top = c.reindex(c.abs().sort_values(ascending=False).index)[:k]
    t = pd.DataFrame({"valor": [_formato(Xt.loc[idx, v]) for v in top.index],
                      "contribución (log R$)": top.values,
                      "efecto (×)": np.exp(top.values)}, index=top.index)
    t.loc["otras variables"] = ["", c.drop(top.index).sum(), np.exp(c.drop(top.index).sum())]
    t["contribución (log R$)"] = t["contribución (log R$)"].astype(float).round(3)
    t["efecto (×)"] = t["efecto (×)"].astype(float).round(2)
    return t


def grafico_caso(tabla, titulo):
    """Contribuciones de una internación: naranja sube el costo, azul lo baja."""
    plt.close("all")
    ds.estilo()
    t = tabla.iloc[::-1]
    etiquetas = [f"{v} = {t.loc[v, 'valor']}" if t.loc[v, "valor"] != "" else v for v in t.index]
    fig, ax = plt.subplots(figsize=(7.5, 0.34 * len(t) + 1.5))
    colores = [NARANJA if c > 0 else AZUL for c in t["contribución (log R$)"]]
    ax.barh(etiquetas, t["contribución (log R$)"], color=colores)
    for i, (c, e) in enumerate(zip(t["contribución (log R$)"], t["efecto (×)"])):
        ax.text(c, i, f"  ×{e:.2f}  ", va="center",
                ha="left" if c >= 0 else "right", fontsize=8, color=GRIS)
    ax.axvline(0, color=GRIS, lw=0.8)
    ax.margins(x=0.18)
    ax.set_xlabel("Contribución a la predicción (log R$)")
    ax.set_title(titulo)
    ax.grid(axis="y", visible=False)
    plt.tight_layout()
    plt.show()
