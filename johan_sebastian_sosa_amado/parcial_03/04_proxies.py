"""
Identificación de variables proxy del costo (VAL_TOT).

Una variable es proxy si contiene el costo, lo reconstruye o lo expresa en otra
unidad. Para cada candidata se reúne evidencia:
  1. relaciones exactas con VAL_TOT;
  2. correlación con VAL_TOT;
  3. desempeño del modelo con y sin la variable (WAPE en validación) y su peso
     dentro del modelo (importancia por ganancia de LightGBM).

Las conclusiones se guardan en resultados/proxies_*.csv.

Uso: python 04_proxies.py
"""

import lightgbm as lgb
import numpy as np
import pandas as pd
from sklearn.model_selection import train_test_split

from comun import (CARPETA_RESULTADOS, ESCENARIOS, SEMILLA, agregar_volumen_hospital,
                   categorias_de, conectar, matriz_lightgbm, wape)

CANDIDATAS = ["val_sh", "val_sp", "val_uti", "us_tot", "qt_diarias", "diarias_acompanante",
              "dias_perm", "uci_dias"]
PARAMETROS = {"objective": "regression_l1", "n_estimators": 3000, "learning_rate": 0.05,
              "num_leaves": 63, "min_child_samples": 30, "subsample": 0.8, "subsample_freq": 1,
              "colsample_bytree": 0.8, "random_state": SEMILLA, "verbose": -1}


def relaciones_exactas(datos):
    suma = datos["val_sh"] + datos["val_sp"]
    uci = datos[datos["uci_dias"] > 0]
    tarifa_diaria = (uci["val_uti"] / uci["uci_dias"]).groupby(uci["uci_tipo"]).agg(
        ["count", "median", "std"])
    tarifa_diaria["coef_variacion"] = tarifa_diaria["std"] / tarifa_diaria["median"]
    tarifa_diaria.round(3).to_csv(CARPETA_RESULTADOS / "proxies_tarifa_diaria_uci.csv")
    cambio = (datos["val_tot"] / datos["us_tot"]).groupby(
        datos["anio_cmpt"].astype(str) + "-" + datos["mes_cmpt"].astype(str).str.zfill(2)).agg(
        ["mean", "std"])
    cambio.round(4).to_csv(CARPETA_RESULTADOS / "proxies_reales_por_dolar.csv")
    return pd.DataFrame([
        {"evidencia": "VAL_TOT = VAL_SH + VAL_SP (diferencia < 1 centavo)",
         "pct_filas": round(100 * ((datos["val_tot"] - suma).abs() < 0.011).mean(), 3)},
        {"evidencia": "VAL_UTI está incluido en VAL_SH (VAL_UTI <= VAL_SH)",
         "pct_filas": round(100 * (datos["val_uti"] <= datos["val_sh"] + 0.01).mean(), 3)},
        {"evidencia": "VAL_UTI > 0 si y solo si hubo días de UCI",
         "pct_filas": round(100 * ((datos["val_uti"] > 0) == (datos["uci_dias"] > 0)).mean(), 3)},
        {"evidencia": "Desviación máxima de VAL_TOT/US_TOT dentro de un mismo mes",
         "pct_filas": round(cambio["std"].max(), 4)},
        {"evidencia": "QT_DIARIAS = DIAS_PERM",
         "pct_filas": round(100 * (datos["qt_diarias"] == datos["dias_perm"]).mean(), 2)},
        {"evidencia": "Coeficiente de variación máximo de VAL_UTI / días de UCI por tipo de UCI",
         "pct_filas": round(tarifa_diaria["coef_variacion"].max(), 3)},
    ])


def entrenar(ajuste, validacion, numericas, categoricas):
    X_aj = matriz_lightgbm(ajuste, numericas, categoricas)
    X_val = matriz_lightgbm(validacion, numericas, categoricas, categorias_de(X_aj, categoricas))
    modelo = lgb.LGBMRegressor(**PARAMETROS)
    modelo.fit(X_aj, ajuste["val_tot"], eval_set=[(X_val, validacion["val_tot"])],
               callbacks=[lgb.early_stopping(100, verbose=False)])
    prediccion = modelo.predict(X_val, num_iteration=modelo.best_iteration_)
    ganancia = pd.Series(modelo.booster_.feature_importance("gain"), index=X_aj.columns)
    return wape(validacion["val_tot"], prediccion), ganancia / ganancia.sum()


def main():
    con = conectar()
    datos = pd.read_sql_query("SELECT * FROM asma_modelo", con)
    con.close()

    exactas = relaciones_exactas(datos)
    exactas.to_csv(CARPETA_RESULTADOS / "proxies_relaciones_exactas.csv", index=False)
    print(exactas.to_string(index=False))

    correlaciones = pd.DataFrame({
        "pearson": [datos[c].corr(datos["val_tot"]) for c in CANDIDATAS],
        "spearman": [datos[c].corr(datos["val_tot"], method="spearman") for c in CANDIDATAS],
    }, index=CANDIDATAS).round(3)
    correlaciones.to_csv(CARPETA_RESULTADOS / "proxies_correlaciones.csv")
    print(correlaciones)

    # Misma partición que 06_modelos.py; solo se usa la validación, nunca la prueba
    entrenamiento, _ = train_test_split(datos, test_size=0.2, random_state=SEMILLA)
    ajuste, validacion = train_test_split(entrenamiento, test_size=0.15, random_state=SEMILLA)
    ajuste, validacion = ajuste.copy(), validacion.copy()
    agregar_volumen_hospital(ajuste, validacion)

    num_b, cat_b = ESCENARIOS["B_alta"]
    num_b = [c for c in num_b if ajuste[c].notna().any()]
    num_a, cat_a = ESCENARIOS["A_ingreso"]
    num_a = [c for c in num_a if ajuste[c].notna().any()]
    sin = lambda lista, quitar: [c for c in lista if c not in quitar]

    variantes = {
        "A: al ingreso": (num_a, cat_a, None),
        "A + días de estancia": (num_a + ["dias_perm"], cat_a, None),
        "B sin días de UCI ni tipo de UCI": (sin(num_b, ["uci_dias"]), sin(cat_b, ["uci_tipo"]), None),
        "B sin días de estancia": (sin(num_b, ["dias_perm"]), cat_b, None),
        "B: al alta (modelo final)": (num_b, cat_b, None),
        "B + QT_DIARIAS": (num_b + ["qt_diarias"], cat_b, "qt_diarias"),
        "B + DIAR_ACOM": (num_b + ["diarias_acompanante"], cat_b, "diarias_acompanante"),
        "B + VAL_UTI": (num_b + ["val_uti"], cat_b, "val_uti"),
        "B + US_TOT": (num_b + ["us_tot"], cat_b, "us_tot"),
        "B + VAL_SH": (num_b + ["val_sh"], cat_b, "val_sh"),
    }
    filas = []
    for nombre, (numericas, categoricas, agregada) in variantes.items():
        error, peso = entrenar(ajuste, validacion, numericas, categoricas)
        fila = {"variante": nombre, "WAPE_validacion_pct": round(error, 2),
                "variable_agregada": agregada or "",
                "peso_variable_agregada_pct": round(100 * peso[agregada], 1) if agregada else np.nan,
                "peso_dias_perm_pct": round(100 * peso.get("dias_perm", np.nan), 1),
                "peso_uci_dias_pct": round(100 * peso.get("uci_dias", np.nan), 1)}
        filas.append(fila)
        print(fila)
    pd.DataFrame(filas).to_csv(CARPETA_RESULTADOS / "proxies_con_y_sin.csv", index=False)


if __name__ == "__main__":
    main()
