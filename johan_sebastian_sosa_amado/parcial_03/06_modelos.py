"""
Entrenamiento, evaluación y comparación de modelos para predecir VAL_TOT.

Partición:
  - prueba: 20 % aleatorio de las internaciones, que no se usa para entrenar ni
    para elegir el modelo;
  - entrenamiento: el 80 % restante, del que se separa un 15 % de validación
    para early stopping y para elegir entre modelos.

Modelos (escenario B, al alta):
  1. línea base: mediana del costo de entrenamiento;
  2. regresión lineal múltiple sobre log(VAL_TOT);
  3. árbol de regresión con GridSearchCV;
  4. Random Forest;
  5. LightGBM sobre log(VAL_TOT) (pérdida cuadrática);
  6. LightGBM sobre VAL_TOT con pérdida absoluta (L1).
El mejor modelo en validación se reentrena para el escenario A (al ingreso) y
se evalúa con una partición temporal (entrena 2024, prueba 2025).

Uso: python 06_modelos.py
"""

import json
import time

import lightgbm as lgb
import numpy as np
import pandas as pd
import statsmodels.formula.api as smf
from sklearn.ensemble import RandomForestRegressor
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score
from sklearn.model_selection import GridSearchCV, train_test_split
from sklearn.tree import DecisionTreeRegressor

from comun import (CARPETA_DATOS, CARPETA_RESULTADOS, ESCENARIOS, SEMILLA,
                   agregar_volumen_hospital, categorias_de, conectar, matriz_lightgbm, wape)

PARAMETROS_LGB = {"learning_rate": 0.05, "num_leaves": 63, "min_child_samples": 30,
                  "subsample": 0.8, "subsample_freq": 1, "colsample_bytree": 0.8,
                  "reg_lambda": 1.0, "random_state": SEMILLA, "verbose": -1}


def metricas(nombre, escenario, conjunto, y, y_hat):
    return {"modelo": nombre, "escenario": escenario, "conjunto": conjunto,
            "WAPE_pct": round(wape(y, y_hat), 2),
            "MAE_R$": round(mean_absolute_error(y, y_hat), 1),
            "RMSE_R$": round(np.sqrt(mean_squared_error(y, y_hat)), 1),
            "R2": round(r2_score(y, y_hat), 3)}


def matriz_dummies(tabla, numericas, categoricas, columnas=None, medianas=None):
    """Variables para scikit-learn: categóricas en indicadoras y faltantes numéricos con la mediana."""
    X = pd.get_dummies(tabla[numericas + categoricas], columns=categoricas, dtype=float)
    if columnas is not None:
        X = X.reindex(columns=columnas, fill_value=0.0)
    X = X.fillna(medianas if medianas is not None else X.median()).fillna(0)
    return X


def entrenar_lightgbm(ajuste, validacion, numericas, categoricas, objetivo):
    """LightGBM con early stopping. objetivo='log' (cuadrática sobre log) o 'l1' (absoluta en R$)."""
    X_aj = matriz_lightgbm(ajuste, numericas, categoricas)
    categorias = categorias_de(X_aj, categoricas)
    X_val = matriz_lightgbm(validacion, numericas, categoricas, categorias)
    if objetivo == "log":
        y_aj, y_val, perdida = ajuste["log_val_tot"], validacion["log_val_tot"], "regression"
    else:
        y_aj, y_val, perdida = ajuste["val_tot"], validacion["val_tot"], "regression_l1"
    modelo = lgb.LGBMRegressor(objective=perdida, n_estimators=5000, **PARAMETROS_LGB)
    modelo.fit(X_aj, y_aj, eval_set=[(X_val, y_val)],
               callbacks=[lgb.early_stopping(100, verbose=False)])
    return modelo, categorias


def predecir_lightgbm(modelo, categorias, tabla, numericas, categoricas, objetivo):
    X = matriz_lightgbm(tabla, numericas, categoricas, categorias)
    prediccion = modelo.predict(X, num_iteration=modelo.best_iteration_)
    return np.exp(prediccion) if objetivo == "log" else prediccion


def quitar_columnas_vacias(numericas, tabla):
    return [c for c in numericas if tabla[c].notna().any()]


def main():
    inicio = time.time()
    con = conectar()
    datos = pd.read_sql_query("SELECT * FROM asma_modelo", con)
    con.close()

    entrenamiento, prueba = train_test_split(datos, test_size=0.2, random_state=SEMILLA)
    ajuste, validacion = train_test_split(entrenamiento, test_size=0.15, random_state=SEMILLA)
    ajuste, validacion, prueba = ajuste.copy(), validacion.copy(), prueba.copy()
    agregar_volumen_hospital(ajuste, validacion, prueba)
    print(f"Ajuste: {len(ajuste):,}  Validación: {len(validacion):,}  Prueba: {len(prueba):,}")

    numericas, categoricas = ESCENARIOS["B_alta"]
    numericas = quitar_columnas_vacias(numericas, ajuste)
    filas, predicciones_val = [], {}

    def registrar(nombre, escenario, pred_val, pred_prueba):
        predicciones_val[nombre] = pred_val
        filas.append(metricas(nombre, escenario, "validacion", validacion["val_tot"], pred_val))
        filas.append(metricas(nombre, escenario, "prueba", prueba["val_tot"], pred_prueba))
        print(f"  {nombre}: WAPE validación {filas[-2]['WAPE_pct']} %")

    # 1. Línea base
    mediana = ajuste["val_tot"].median()
    registrar("Mediana (línea base)", "B_alta", np.full(len(validacion), mediana),
              np.full(len(prueba), mediana))

    # 2. Regresión lineal múltiple sobre el logaritmo del costo
    # Los conteos de días entran como log(1 + x): un efecto lineal en días sobre el
    # logaritmo del costo explota al volver a reales en las estancias muy largas.
    en_log = {"dias_perm", "uci_dias", "volumen_hospital", "camas_total", "camas_sus", "camas_uci"}
    formula = "log_val_tot ~ " + " + ".join(
        [f"np.log1p({c})" if c in en_log else c for c in numericas]
        + [f"C({c})" for c in categoricas])
    medianas_num = ajuste[numericas].median()
    ols = smf.ols(formula, data=ajuste.fillna(medianas_num)).fit()
    ols.summary2().tables[1].to_csv(CARPETA_RESULTADOS / "coeficientes_regresion_lineal.csv")
    registrar("Regresión lineal (log)", "B_alta",
              np.exp(ols.predict(validacion.fillna(medianas_num))),
              np.exp(ols.predict(prueba.fillna(medianas_num))))

    # 3. Árbol de regresión con búsqueda de hiperparámetros
    X_aj = matriz_dummies(ajuste, numericas, categoricas)
    columnas, medianas = X_aj.columns, X_aj.median()
    X_val = matriz_dummies(validacion, numericas, categoricas, columnas, medianas)
    X_pr = matriz_dummies(prueba, numericas, categoricas, columnas, medianas)
    busqueda = GridSearchCV(DecisionTreeRegressor(random_state=SEMILLA),
                            {"max_depth": [6, 10, 14, 20], "min_samples_leaf": [20, 50, 100]},
                            cv=3, scoring="neg_mean_absolute_error", n_jobs=-1)
    busqueda.fit(X_aj, ajuste["log_val_tot"])
    arbol = busqueda.best_estimator_
    registrar("Árbol de regresión (log)", "B_alta",
              np.exp(arbol.predict(X_val)), np.exp(arbol.predict(X_pr)))

    # 4. Random Forest
    bosque = RandomForestRegressor(n_estimators=300, min_samples_leaf=3, max_features=0.33,
                                   oob_score=True, n_jobs=-1, random_state=SEMILLA)
    bosque.fit(X_aj, ajuste["log_val_tot"])
    registrar("Random Forest (log)", "B_alta",
              np.exp(bosque.predict(X_val)), np.exp(bosque.predict(X_pr)))

    # 5 y 6. LightGBM con dos pérdidas
    modelos_lgb = {}
    for objetivo, nombre in [("log", "LightGBM (log, cuadrática)"),
                             ("l1", "LightGBM (R$, absoluta L1)")]:
        modelo, categorias = entrenar_lightgbm(ajuste, validacion, numericas, categoricas, objetivo)
        modelos_lgb[nombre] = (modelo, categorias, objetivo)
        registrar(nombre, "B_alta",
                  predecir_lightgbm(modelo, categorias, validacion, numericas, categoricas, objetivo),
                  predecir_lightgbm(modelo, categorias, prueba, numericas, categoricas, objetivo))

    tabla = pd.DataFrame(filas)
    validacion_b = tabla[tabla["conjunto"] == "validacion"].set_index("modelo")["WAPE_pct"]
    mejor = validacion_b.drop("Mediana (línea base)").idxmin()
    print(f"\nModelo elegido por validación: {mejor}")

    # Escenario A (al ingreso) con la misma configuración del mejor modelo
    num_a, cat_a = ESCENARIOS["A_ingreso"]
    num_a = quitar_columnas_vacias(num_a, ajuste)
    if mejor in modelos_lgb:
        objetivo = modelos_lgb[mejor][2]
        modelo_a, categorias_a = entrenar_lightgbm(ajuste, validacion, num_a, cat_a, objetivo)
        filas.append(metricas(mejor, "A_ingreso", "validacion", validacion["val_tot"],
                              predecir_lightgbm(modelo_a, categorias_a, validacion, num_a, cat_a, objetivo)))
        filas.append(metricas(mejor, "A_ingreso", "prueba", prueba["val_tot"],
                              predecir_lightgbm(modelo_a, categorias_a, prueba, num_a, cat_a, objetivo)))
    tabla = pd.DataFrame(filas)
    tabla.to_csv(CARPETA_RESULTADOS / "metricas_modelos.csv", index=False)
    print(tabla[tabla["conjunto"] == "prueba"].to_string(index=False))

    # Errores del modelo elegido por subgrupos, en prueba
    modelo, categorias, objetivo = modelos_lgb[mejor]
    prueba["prediccion"] = predecir_lightgbm(modelo, categorias, prueba, numericas, categoricas, objetivo)
    subgrupos = []
    for variable in ["uso_uci", "region", "grupo_edad", "diag_subcodigo", "anio_cmpt"]:
        for valor, grupo in prueba.groupby(variable):
            subgrupos.append({"variable": variable, "valor": valor, "n": len(grupo),
                              "costo_total_R$": round(grupo["val_tot"].sum(), 0),
                              "WAPE_pct": round(wape(grupo["val_tot"], grupo["prediccion"]), 2)})
    caros = prueba["val_tot"] >= prueba["val_tot"].quantile(0.99)
    subgrupos.append({"variable": "costo", "valor": "1 % más caro", "n": int(caros.sum()),
                      "costo_total_R$": round(prueba.loc[caros, "val_tot"].sum(), 0),
                      "WAPE_pct": round(wape(prueba.loc[caros, "val_tot"], prueba.loc[caros, "prediccion"]), 2)})
    subgrupos.append({"variable": "costo", "valor": "resto (99 %)", "n": int((~caros).sum()),
                      "costo_total_R$": round(prueba.loc[~caros, "val_tot"].sum(), 0),
                      "WAPE_pct": round(wape(prueba.loc[~caros, "val_tot"], prueba.loc[~caros, "prediccion"]), 2)})
    pd.DataFrame(subgrupos).to_csv(CARPETA_RESULTADOS / "wape_subgrupos.csv", index=False)

    # Partición temporal: entrena con 2024 y prueba con 2025
    t_entrena = datos[datos["anio_cmpt"] == 2024].copy()
    t_prueba = datos[datos["anio_cmpt"] == 2025].copy()
    t_ajuste, t_val = train_test_split(t_entrena, test_size=0.15, random_state=SEMILLA)
    t_ajuste, t_val = t_ajuste.copy(), t_val.copy()
    agregar_volumen_hospital(t_ajuste, t_val, t_prueba)
    temporal = []
    for escenario, (num, cat) in ESCENARIOS.items():
        num = quitar_columnas_vacias(num, t_ajuste)
        m, c = entrenar_lightgbm(t_ajuste, t_val, num, cat, objetivo)
        pred = predecir_lightgbm(m, c, t_prueba, num, cat, objetivo)
        temporal.append(metricas(mejor, escenario, "prueba temporal 2025", t_prueba["val_tot"], pred))
    pd.DataFrame(temporal).to_csv(CARPETA_RESULTADOS / "metricas_temporal.csv", index=False)
    print(pd.DataFrame(temporal).to_string(index=False))

    # Se guardan el modelo final y la prueba para la interpretación con SHAP
    modelo.booster_.save_model(str(CARPETA_DATOS / "modelo_final.txt"),
                               num_iteration=modelo.best_iteration_)
    prueba.to_parquet(CARPETA_DATOS / "prueba.parquet", index=False)
    with open(CARPETA_DATOS / "modelo_final.json", "w", encoding="utf-8") as archivo:
        json.dump({"modelo": mejor, "objetivo": objetivo, "numericas": numericas,
                   "categoricas": categoricas,
                   "categorias": {k: list(v) for k, v in categorias.items()},
                   "iteraciones": int(modelo.best_iteration_),
                   "arbol_mejores_parametros": busqueda.best_params_,
                   "bosque_oob_r2_log": round(bosque.oob_score_, 3)},
                  archivo, ensure_ascii=False, indent=2)
    print(f"\nTiempo: {(time.time() - inicio) / 60:.1f} minutos")


if __name__ == "__main__":
    main()
