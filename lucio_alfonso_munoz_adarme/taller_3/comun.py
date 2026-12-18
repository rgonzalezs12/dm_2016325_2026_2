"""Funciones comunes WAPE partición modelos y gráficos"""

from __future__ import annotations

import numpy as np
import pandas as pd
from sklearn.base import BaseEstimator, RegressorMixin
from sklearn.model_selection import train_test_split

import config

# -- métricas


def wape(y, y_pred) -> float:
    y = np.asarray(y, dtype=float)
    y_pred = np.asarray(y_pred, dtype=float)
    return float(100 * np.abs(y - y_pred).sum() / y.sum())


def metricas(y, y_pred) -> dict:
    y = np.asarray(y, dtype=float)
    y_pred = np.asarray(y_pred, dtype=float)
    error = y_pred - y
    return {
        "WAPE": wape(y, y_pred),
        "MAE": float(np.abs(error).mean()),
        "RMSE": float(np.sqrt((error ** 2).mean())),
        "R2": float(1 - (error ** 2).sum() / ((y - y.mean()) ** 2).sum())
        if np.ptp(y) > 0 else float("nan"),
        "MdAPE": float(100 * np.median(np.abs(error) / y)),
        "sesgo_pct": float(100 * error.sum() / y.sum()),
    }


def puntaje_wape(estimador, X, y) -> float:
    return -wape(y, estimador.predict(X))


# -- partición

def particion(base: pd.DataFrame) -> pd.Series:
    ids = base["N_AIH"].to_numpy()
    _, prueba = train_test_split(ids, test_size=config.PROPORCION_PRUEBA,
                                 random_state=config.SEMILLA)
    conjunto = pd.Series(np.where(np.isin(ids, prueba), "prueba", "entrenamiento"),
                         index=base.index, name="conjunto")
    return conjunto


# -- matriz de variables

def preparar_X(base: pd.DataFrame, columnas: list[str], categoricas: list[str],
               categorias: dict | None = None) -> tuple[pd.DataFrame, dict]:
    X = pd.DataFrame(index=base.index)
    nuevas = {} if categorias is None else categorias
    for c in columnas:
        if c in categoricas:
            valores = base[c].astype("string").fillna("Sin información")
            if categorias is None:
                nuevas[c] = sorted(valores.unique())
            X[c] = pd.Categorical(valores, categories=nuevas[c])
        else:
            X[c] = pd.to_numeric(base[c], errors="coerce").astype(float)
    return X, nuevas


def volumen_hospital(entrenamiento: pd.DataFrame, base: pd.DataFrame) -> pd.Series:
    conteo = entrenamiento["cnes"].value_counts()
    return base["cnes"].map(conteo).fillna(0).astype(float)


# -- modelos

class MedianaPorGrupo(BaseEstimator, RegressorMixin):
    def __init__(self, columna: str = "proc_rea"):
        self.columna = columna

    def fit(self, X, y):
        y = pd.Series(np.asarray(y, dtype=float), index=X.index)
        grupo = X[self.columna].astype("string")
        self.medianas_ = y.groupby(grupo).median()
        self.global_ = float(y.median())
        return self

    def predict(self, X):
        grupo = X[self.columna].astype("string")
        return grupo.map(self.medianas_).astype(float).fillna(self.global_).to_numpy()


class ModeloLGBM(BaseEstimator, RegressorMixin):
    def __init__(self, objetivo="log", n_estimators=600, learning_rate=0.05, num_leaves=63,
                 min_child_samples=20, subsample=0.8, colsample_bytree=0.8, reg_lambda=1.0,
                 cat_smooth=10.0, cat_l2=10.0, min_data_per_group=100, max_cat_threshold=32,
                 random_state=config.SEMILLA):
        self.objetivo = objetivo
        self.n_estimators = n_estimators
        self.learning_rate = learning_rate
        self.num_leaves = num_leaves
        self.min_child_samples = min_child_samples
        self.subsample = subsample
        self.colsample_bytree = colsample_bytree
        self.reg_lambda = reg_lambda
        self.cat_smooth = cat_smooth
        self.cat_l2 = cat_l2
        self.min_data_per_group = min_data_per_group
        self.max_cat_threshold = max_cat_threshold
        self.random_state = random_state

    def _lgbm(self):
        from lightgbm import LGBMRegressor
        return LGBMRegressor(
            objective="regression" if self.objetivo == "log" else "l1",
            n_estimators=self.n_estimators, learning_rate=self.learning_rate,
            num_leaves=self.num_leaves, min_child_samples=self.min_child_samples,
            subsample=self.subsample, subsample_freq=1, colsample_bytree=self.colsample_bytree,
            reg_lambda=self.reg_lambda, cat_smooth=self.cat_smooth, cat_l2=self.cat_l2,
            min_data_per_group=self.min_data_per_group, max_cat_threshold=self.max_cat_threshold,
            random_state=self.random_state, n_jobs=-1, verbose=-1)

    def fit(self, X, y):
        y = np.asarray(y, dtype=float)
        self.modelo_ = self._lgbm()
        self.modelo_.fit(X, np.log1p(y) if self.objetivo == "log" else y)
        return self

    def predict(self, X):
        pred = self.modelo_.predict(X)
        return np.expm1(pred) if self.objetivo == "log" else pred


def regresion_ridge(alpha: float = 1.0):
    from sklearn.compose import TransformedTargetRegressor, make_column_selector, make_column_transformer
    from sklearn.impute import SimpleImputer
    from sklearn.linear_model import Ridge
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import OneHotEncoder, StandardScaler

    prep = make_column_transformer(
        (OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=20),
         make_column_selector(dtype_include="category")),
        (make_pipeline(SimpleImputer(strategy="median", add_indicator=True), StandardScaler()),
         make_column_selector(dtype_include="number")),
    )
    return TransformedTargetRegressor(regressor=make_pipeline(prep, Ridge(alpha=alpha)),
                                      func=np.log1p, inverse_func=np.expm1)


def bosque_aleatorio(n_estimators: int = 300):
    from sklearn.compose import TransformedTargetRegressor, make_column_selector, make_column_transformer
    from sklearn.ensemble import RandomForestRegressor
    from sklearn.impute import SimpleImputer
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import OrdinalEncoder

    prep = make_column_transformer(
        (OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1,
                        encoded_missing_value=-1), make_column_selector(dtype_include="category")),
        (SimpleImputer(strategy="median"), make_column_selector(dtype_include="number")),
    )
    bosque = RandomForestRegressor(n_estimators=n_estimators, min_samples_leaf=3, max_features=0.5,
                                   n_jobs=-1, random_state=config.SEMILLA)
    return TransformedTargetRegressor(regressor=make_pipeline(prep, bosque),
                                      func=np.log1p, inverse_func=np.expm1)


# -- gráficos

COLORES = ["#257de0", "#f47230", "#00b894", "#f2a600", "#ee7fac", "#008a17", "#6a4ce2", "#ec4647"]
AZUL = "#257de0"
NARANJA = "#f47230"
GRIS = "#9c9c9c"
TINTA = "#191919"
TINTA_2 = "#666666"
RAMPA_AZUL = ["#cce3fd", "#9dc8f7", "#6aabf1", "#338ced", "#2370cd", "#1757ac", "#0e3d7e"]


def estilo() -> None:
    import matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    plt.rcParams.update({
        "figure.facecolor": "white", "axes.facecolor": "white", "savefig.facecolor": "white",
        "axes.edgecolor": "#c2c2c2", "axes.labelcolor": TINTA_2, "axes.titlecolor": TINTA,
        "axes.titlesize": 12, "axes.titleweight": "bold", "axes.titlelocation": "left",
        "axes.labelsize": 10, "xtick.color": TINTA_2, "ytick.color": TINTA_2,
        "xtick.labelsize": 9, "ytick.labelsize": 9, "axes.grid": True, "grid.color": "#e7e7e7",
        "grid.linewidth": 0.8, "axes.spines.top": False, "axes.spines.right": False,
        "axes.prop_cycle": matplotlib.cycler(color=COLORES), "legend.frameon": False,
        "legend.fontsize": 9, "font.family": "DejaVu Sans", "figure.dpi": 110, "savefig.dpi": 150,
        "lines.linewidth": 2,
    })


def formato_eje(ax, eje: str = "y") -> None:
    from matplotlib.ticker import FuncFormatter, LogLocator, NullFormatter
    formato = FuncFormatter(lambda x, _: numero(x))
    destino = ax.yaxis if eje == "y" else ax.xaxis
    if destino.get_scale() == "log":
        destino.set_major_locator(LogLocator(base=10, subs=(1.0, 2.0, 5.0)))
        destino.set_minor_formatter(NullFormatter())
    destino.set_major_formatter(formato)


def guardar_figura(fig, nombre: str) -> None:
    config.FIGURAS.mkdir(parents=True, exist_ok=True)
    fig.savefig(config.FIGURAS / f"{nombre}.png", bbox_inches="tight")
    import matplotlib.pyplot as plt
    plt.close(fig)


def reales(x: float, decimales: int = 0) -> str:
    texto = f"{x:,.{decimales}f}".replace(",", "_").replace(".", ",").replace("_", ".")
    return f"R$ {texto}"


def reales_fig(x: float, decimales: int = 0) -> str:
    return reales(x, decimales).replace("$", r"\$")


def traducir_shap(fig) -> None:
    import re as _re
    for ax in fig.axes:
        etiquetas = [t.get_text() for t in ax.get_yticklabels()]
        nuevas = [_re.sub(r"Sum of (\d+) other features", r"Otras \1 variables (suma)", e) for e in etiquetas]
        nuevas = [_re.sub(r"(\d+) other features", r"Otras \1 variables", e) for e in nuevas]
        if nuevas != etiquetas:
            ax.set_yticks(ax.get_yticks(), nuevas)
        if ax.get_ylabel() == "Feature value":
            ax.set_ylabel("Valor de la variable")
            ax.set_yticks(ax.get_yticks(), ["Bajo" if t.get_text() == "Low" else
                                            "Alto" if t.get_text() == "High" else t.get_text()
                                            for t in ax.get_yticklabels()])


def numero(x: float, decimales: int = 0) -> str:
    return f"{x:,.{decimales}f}".replace(",", "_").replace(".", ",").replace("_", ".")
