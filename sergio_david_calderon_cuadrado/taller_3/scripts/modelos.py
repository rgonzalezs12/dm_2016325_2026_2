"""
Modelamiento predictivo del costo (VAL_TOT) de las internaciones.

Todo se ajusta con TRAIN. El conjunto TEST solo se usa en `evaluar_test`.
Los pasos que aprenden parámetros (agrupar categorías raras, imputar, escalar,
codificar) van dentro de un Pipeline, de modo que en la validación cruzada se
reajustan en cada partición y no hay fuga hacia la partición de validación.
"""
import warnings

import numpy as np
import pandas as pd
from scipy import stats
from sklearn.base import BaseEstimator, TransformerMixin
from sklearn.compose import ColumnTransformer
from sklearn.impute import SimpleImputer
from sklearn.linear_model import Ridge
from sklearn.model_selection import StratifiedKFold, train_test_split
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import FunctionTransformer, OneHotEncoder, StandardScaler
import lightgbm as lgb

import limpieza as lp

SEMILLA = 2025
K_PARTICIONES = 5
MIN_N_RARA = 100          # categorías con menos de estas internaciones en train se agrupan en "Rara"
ETIQUETA_RARA = "Rara"

# ---------------------------------------------------------------------------
# Conjuntos de variables
# ---------------------------------------------------------------------------
# Variables conocidas al ingreso
INGRESO = [v for v, m in lp.MOMENTO.items() if m == "ingreso"]
# Variables que se conocen al alta y no forman parte del costo
ALTA_SIN_COSTO = ["PROC_REA", "DESENLACE", "TIENE_DIAG_SEC", "N_DIAG_SEC", "CAPITULO_DIAG_SEC"]
# Duración de la estancia (relacionada con el mecanismo de pago por diaria)
DURACION = ["DIAS_PERM"]
# Otras medidas de la estancia y de la UTI facturadas, derivadas de los mismos registros de pago
DERIVADAS_ESTANCIA = ["DIAS_PERM_SUMA", "QT_DIARIAS", "UTI_MES_TO", "DIAR_ACOM", "N_REGISTROS",
                      "USO_UTI", "LARGA_PERM"]

ESCENARIOS = {
    "Ingreso": INGRESO,
    "B (sin DIAS_PERM)": INGRESO + ALTA_SIN_COSTO,
    "A (con DIAS_PERM)": INGRESO + ALTA_SIN_COSTO + DURACION,
    "C (con estancia y UTI facturadas)": INGRESO + ALTA_SIN_COSTO + DURACION + DERIVADAS_ESTANCIA,
}

# Numéricas muy asimétricas: se usan en logaritmo (log1p) en el modelo lineal.
# En LightGBM no hace falta: los árboles parten por umbrales y una transformación creciente
# produce exactamente los mismos cortes.
NUMERICAS_LOG = ["DIAS_PERM", "POB_MUNIC_HOSP", "POB_MUNIC_RES", "DIAS_PERM_SUMA", "QT_DIARIAS",
                 "UTI_MES_TO", "DIAR_ACOM", "N_REGISTROS"]

# Candidatas que quedan fuera de todos los escenarios: son montos del propio costo
EXCLUIDAS = lp.COMPONENTES + ["VAL_UTI", "VAL_SH_FED", "VAL_SH_GES", "VAL_SP_FED", "VAL_SP_GES", "US_TOT"]


def resumen_escenarios():
    """Cuántas variables tiene cada escenario y qué se agrega respecto al anterior."""
    return pd.DataFrame({
        "variables": [len(v) for v in ESCENARIOS.values()],
        "se agrega": ["conocidas al ingreso", ", ".join(ALTA_SIN_COSTO), ", ".join(DURACION),
                      ", ".join(DERIVADAS_ESTANCIA)],
    }, index=list(ESCENARIOS))


# ---------------------------------------------------------------------------
# Métricas
# ---------------------------------------------------------------------------
def wape(y, y_pred):
    """Error porcentual absoluto ponderado: 100 · Σ|y − ŷ| / Σy."""
    y, y_pred = np.asarray(y, float), np.asarray(y_pred, float)
    return 100 * np.abs(y - y_pred).sum() / y.sum()


def sesgo_total(y, y_pred):
    """Diferencia porcentual entre el costo total predicho y el observado."""
    y, y_pred = np.asarray(y, float), np.asarray(y_pred, float)
    return 100 * (y_pred.sum() - y.sum()) / y.sum()


def r2_log(y, y_pred):
    """R² en escala logarítmica."""
    ly, lp_ = np.log(np.asarray(y, float)), np.log(np.asarray(y_pred, float))
    return 1 - ((ly - lp_) ** 2).sum() / ((ly - ly.mean()) ** 2).sum()


# ---------------------------------------------------------------------------
# Pasos del pipeline que aprenden de train
# ---------------------------------------------------------------------------
class AgruparRaras(BaseEstimator, TransformerMixin):
    """
    Reemplaza por "Rara" las categorías con menos de `min_n` observaciones en el conjunto
    de ajuste, y los valores faltantes por "Sin información". Las categorías nuevas que
    aparezcan después (en validación o test) también pasan a "Rara".
    La regla usa solo frecuencias, nunca el costo.
    """
    def __init__(self, min_n=MIN_N_RARA, etiqueta=ETIQUETA_RARA):
        self.min_n = min_n
        self.etiqueta = etiqueta

    def _texto(self, X):
        X = pd.DataFrame(X).copy()
        for c in X.columns:
            X[c] = X[c].astype("object").where(X[c].notna(), "Sin información").astype(str)
        return X

    def fit(self, X, y=None):
        X = self._texto(X)
        self.columnas_ = list(X.columns)
        self.frecuentes_ = {c: set(X[c].value_counts()[lambda s: s >= self.min_n].index)
                            for c in X.columns}
        return self

    def transform(self, X):
        X = self._texto(X)
        for c in self.columnas_:
            X[c] = X[c].where(X[c].isin(self.frecuentes_[c]), self.etiqueta)
        return X

    def get_feature_names_out(self, input_features=None):
        return np.array(self.columnas_)


class ACategoria(BaseEstimator, TransformerMixin):
    """Convierte a dtype category con niveles fijados en el ajuste (para LightGBM)."""
    def fit(self, X, y=None):
        X = pd.DataFrame(X)
        self.columnas_ = list(X.columns)
        self.niveles_ = {c: sorted(X[c].astype(str).unique()) for c in X.columns}
        return self

    def transform(self, X):
        X = pd.DataFrame(X).copy()
        for c in self.columnas_:
            X[c] = pd.Categorical(X[c].astype(str), categories=self.niveles_[c])
        return X

    def get_feature_names_out(self, input_features=None):
        return np.array(self.columnas_)


# ---------------------------------------------------------------------------
# Tipos de variable y construcción de los modelos
# ---------------------------------------------------------------------------
def presentes(datos, variables):
    """Variables de la lista que existen en `datos` (conserva el orden)."""
    return [v for v in variables if v in datos.columns]


def separar_tipos(datos, variables):
    """Divide `variables` en categóricas y numéricas (misma regla que la tabla de asociación)."""
    categoricas, numericas = [], []
    for v in variables:
        if v not in datos.columns:
            continue
        es_num = (pd.api.types.is_numeric_dtype(datos[v]) and v not in lp.CATEGORICAS_NUMERICAS
                  and v not in lp.CODIGOS_TEXTO)
        (numericas if es_num else categoricas).append(v)
    return categoricas, numericas


def _numericas_log(numericas):
    return [v for v in numericas if v in NUMERICAS_LOG], [v for v in numericas if v not in NUMERICAS_LOG]


def construir_ridge(categoricas, numericas, alpha=10.0, min_n=MIN_N_RARA):
    """Regresión lineal regularizada (Ridge) sobre log(VAL_TOT)."""
    con_log, sin_log = _numericas_log(numericas)
    num_log = Pipeline([("log", FunctionTransformer(np.log1p, feature_names_out="one-to-one")),
                        ("imputar", SimpleImputer(strategy="median")),
                        ("escalar", StandardScaler())])
    num = Pipeline([("imputar", SimpleImputer(strategy="median")), ("escalar", StandardScaler())])
    cat = Pipeline([("raras", AgruparRaras(min_n)),
                    ("onehot", OneHotEncoder(handle_unknown="ignore"))])
    pre = ColumnTransformer([("num_log", num_log, con_log), ("num", num, sin_log),
                             ("cat", cat, categoricas)])
    return Pipeline([("pre", pre), ("modelo", Ridge(alpha=alpha))])


PARAMETROS_LGBM = dict(n_estimators=500, learning_rate=0.05, num_leaves=31, min_child_samples=40,
                       subsample=0.8, subsample_freq=1, colsample_bytree=0.8,
                       reg_lambda=1.0, cat_smooth=20, random_state=SEMILLA, n_jobs=-1, verbose=-1)


def construir_lgbm(categoricas, numericas, min_n=MIN_N_RARA, **parametros):
    """Gradient boosting (LightGBM) sobre log(VAL_TOT), con categóricas nativas."""
    cat = Pipeline([("raras", AgruparRaras(min_n)), ("categoria", ACategoria())])
    pre = ColumnTransformer([("num", "passthrough", numericas), ("cat", cat, categoricas)],
                            verbose_feature_names_out=False).set_output(transform="pandas")
    return Pipeline([("pre", pre),
                     ("modelo", lgb.LGBMRegressor(**{**PARAMETROS_LGBM, **parametros}))])


def construir_modelo(nombre, datos, variables, **parametros):
    categoricas, numericas = separar_tipos(datos, variables)
    if nombre == "Ridge (log)":
        return construir_ridge(categoricas, numericas, **parametros)
    if nombre == "LightGBM (log)":
        return construir_lgbm(categoricas, numericas, **parametros)
    raise ValueError(nombre)


MODELOS = ["Ridge (log)", "LightGBM (log)"]


# ---------------------------------------------------------------------------
# Validación cruzada dentro de train
# ---------------------------------------------------------------------------
def _estratos(y):
    return pd.qcut(np.log(y), q=10, labels=False, duplicates="drop")


def validar_cv(train, variables, nombre, k=K_PARTICIONES, **parametros):
    """CV estratificada por deciles de log(y). Devuelve una fila por partición."""
    variables = presentes(train, variables)
    X, y = train[variables], train["VAL_TOT"].to_numpy()
    filas = []
    for i, (a, v) in enumerate(StratifiedKFold(k, shuffle=True, random_state=SEMILLA).split(X, _estratos(y)), 1):
        m = construir_modelo(nombre, train, variables, **parametros)
        m.fit(X.iloc[a], np.log(y[a]))
        pred = np.exp(m.predict(X.iloc[v]))
        filas.append({"partición": i, "WAPE": wape(y[v], pred), "R² (log)": r2_log(y[v], pred),
                      "MAE (R$)": np.abs(y[v] - pred).mean(), "sesgo total %": sesgo_total(y[v], pred)})
    return pd.DataFrame(filas)


def comparar_modelos(train, escenarios=None, modelos=MODELOS, k=K_PARTICIONES):
    """
    Resumen de la CV (media y desviación entre particiones) de cada modelo en cada escenario
    de variables. Sirve para decidir con evidencia si se usa DIAS_PERM.
    """
    escenarios = escenarios or ESCENARIOS
    filas = []
    for esc, variables in escenarios.items():
        for nombre in modelos:
            r = validar_cv(train, variables, nombre, k=k)
            filas.append({"escenario": esc, "modelo": nombre, "n_variables": len(variables),
                          "WAPE %": r["WAPE"].mean(), "± WAPE": r["WAPE"].std(),
                          "R² (log)": r["R² (log)"].mean(), "MAE (R$)": r["MAE (R$)"].mean(),
                          "sesgo total %": r["sesgo total %"].mean()})
    return pd.DataFrame(filas).round(2)


def elegir_alpha(train, variables, alphas=(1, 10, 100), k=K_PARTICIONES):
    """WAPE de CV del Ridge para varios valores de alpha (la elección usa solo train)."""
    filas = [{"alpha": a, "WAPE %": validar_cv(train, variables, "Ridge (log)", k=k, alpha=a)["WAPE"].mean()}
             for a in alphas]
    return pd.DataFrame(filas).round(2)


# ---------------------------------------------------------------------------
# Evidencia por variable, ajuste de hiperparámetros y evaluación en test (una sola vez)
# ---------------------------------------------------------------------------
def evidencia_variables(train, variables, repeticiones=3):
    """
    Evidencia de cada variable, calculada solo con train:
    tamaño del efecto sobre log(VAL_TOT) (η² o ρ²), valor p de la prueba (ANOVA o Spearman) y
    cuánto sube el WAPE cuando la variable se permuta en un 20 % de train que el modelo
    (LightGBM) no vio al ajustarse.
    Con decenas de miles de filas casi todos los valores p son ≈ 0: lo que distingue a las
    variables es el tamaño del efecto y la pérdida de desempeño al quitarles la información.
    """
    variables = presentes(train, variables)
    ly = np.log(train["VAL_TOT"])
    sst = ((ly - ly.mean()) ** 2).sum()
    categoricas, numericas = separar_tipos(train, variables)
    filas = {}
    for v in categoricas:
        grupos = ly.groupby(train[v].astype(str))
        eta = (grupos.size() * (grupos.mean() - ly.mean()) ** 2).sum() / sst
        p = stats.f_oneway(*[g.to_numpy() for _, g in grupos if len(g) > 1]).pvalue
        filas[v] = ("categórica", eta, p)
    for v in numericas:
        x = train[v]
        rho, p = stats.spearmanr(x, ly, nan_policy="omit")
        filas[v] = ("numérica", rho ** 2, p)

    ajuste, validar = train_test_split(train, test_size=0.2, random_state=SEMILLA,
                                       stratify=_estratos(train["VAL_TOT"].to_numpy()))
    m = construir_modelo("LightGBM (log)", train, variables)
    m.fit(ajuste[variables], np.log(ajuste["VAL_TOT"]))
    y = validar["VAL_TOT"].to_numpy()
    base_wape = wape(y, np.exp(m.predict(validar[variables])))
    rng = np.random.default_rng(SEMILLA)
    for v in variables:
        if v not in filas:
            continue
        subidas = []
        for _ in range(repeticiones):
            perm = validar[variables].copy()
            perm[v] = rng.permutation(perm[v].to_numpy())
            subidas.append(wape(y, np.exp(m.predict(perm))) - base_wape)
        filas[v] += (np.mean(subidas),)
    t = pd.DataFrame.from_dict(filas, orient="index",
                               columns=["tipo", "η² / ρ²", "valor p", "ΔWAPE al permutar (puntos)"])
    return t.sort_values("ΔWAPE al permutar (puntos)", ascending=False).round(4)


def afinar_lgbm(train, variables, hojas=(15, 31, 63), k=K_PARTICIONES):
    """
    Ajuste de hiperparámetros de LightGBM por CV dentro de train: para cada número de hojas se
    usa parada temprana (el número de árboles se elige en cada partición de validación).
    """
    variables = presentes(train, variables)
    categoricas, numericas = separar_tipos(train, variables)
    X, y = train[variables], train["VAL_TOT"].to_numpy()
    filas = []
    for nh in hojas:
        wapes, arboles = [], []
        for a, v in StratifiedKFold(k, shuffle=True, random_state=SEMILLA).split(X, _estratos(y)):
            pipe = construir_lgbm(categoricas, numericas, num_leaves=nh, n_estimators=3000)
            pre, modelo = pipe.named_steps["pre"], pipe.named_steps["modelo"]
            Xa = pre.fit_transform(X.iloc[a])
            Xv = pre.transform(X.iloc[v])
            with warnings.catch_warnings():
                warnings.simplefilter("ignore")        # aviso de renombre de `eval_set` en versiones recientes
                modelo.fit(Xa, np.log(y[a]), eval_set=[(Xv, np.log(y[v]))],
                           callbacks=[lgb.early_stopping(50, verbose=False)])
            wapes.append(wape(y[v], np.exp(modelo.predict(Xv))))
            arboles.append(modelo.best_iteration_)
        filas.append({"num_leaves": nh, "n_arboles": int(np.mean(arboles)),
                      "WAPE %": np.mean(wapes), "± WAPE": np.std(wapes, ddof=1)})
    return pd.DataFrame(filas).round(2)


def parametros_elegidos(tabla):
    """Parámetros de LightGBM de la fila con menor WAPE de `afinar_lgbm`."""
    fila = tabla.loc[tabla["WAPE %"].idxmin()]
    return {"num_leaves": int(fila["num_leaves"]), "n_estimators": int(fila["n_arboles"])}


def evaluar_test(train, test, variables, modelos=MODELOS, parametros_lgbm=None):
    """
    Ajusta cada modelo con TODO train y lo evalúa en test. Devuelve:
    tabla de métricas, diccionario de modelos ajustados y predicciones de test (en R$).
    """
    variables = presentes(train, variables)
    y = test["VAL_TOT"].to_numpy()
    filas, ajustados, predicciones = [], {}, {}
    for nombre in modelos:
        extra = (parametros_lgbm or {}) if nombre == "LightGBM (log)" else {}
        m = construir_modelo(nombre, train, variables, **extra)
        m.fit(train[variables], np.log(train["VAL_TOT"]))
        pred = np.exp(m.predict(test[variables]))
        filas.append({"modelo": nombre, "WAPE % (test)": wape(y, pred),
                      "R² (log)": r2_log(y, pred), "MAE (R$)": np.abs(y - pred).mean(),
                      "sesgo total %": sesgo_total(y, pred)})
        ajustados[nombre], predicciones[nombre] = m, pred
    return pd.DataFrame(filas).round(2), ajustados, predicciones


def error_por_tramo(test, pred, tramos=(0, 0.5, 0.9, 0.99, 1.0)):
    """Dónde se concentra el error: WAPE y aporte al error absoluto por tramos de costo observado."""
    y = test["VAL_TOT"].to_numpy()
    cortes = np.quantile(y, tramos)
    tramo = pd.cut(y, bins=cortes, include_lowest=True,
                   labels=[f"{int(100*a)}–{int(100*b)} %" for a, b in zip(tramos[:-1], tramos[1:])])
    err = np.abs(y - pred)
    t = pd.DataFrame({"tramo": tramo, "y": y, "err": err}).groupby("tramo", observed=True).agg(
        n=("y", "size"), costo_medio=("y", "mean"), err_abs=("err", "sum"), costo=("y", "sum"))
    t["WAPE %"] = 100 * t["err_abs"] / t["costo"]
    t["% del error total"] = 100 * t["err_abs"] / t["err_abs"].sum()
    return t[["n", "costo_medio", "WAPE %", "% del error total"]].round(1)
