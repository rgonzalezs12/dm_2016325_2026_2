"""
08_shap.py
==========
Interpretación del modelo final (LightGBM) con valores SHAP (TreeExplainer).

- Importancia global (media |SHAP|) y gráfico beeswarm.
- Gráficos de dependencia de las variables más relevantes.
- Explicación individual (waterfall) de una internación de costo alto y una de costo bajo.

Los valores SHAP están en reales: para cada internación,
predicción = valor base (costo "típico") + Σ contribuciones de las variables.

Entrada : data/processed/modelo_final.txt, data/processed/neumonia.parquet
Salidas : resultados/figuras/shap_*.png, resultados/tablas/shap_*.csv
"""
from __future__ import annotations

import lightgbm as lgb
import numpy as np
import pandas as pd
import shap
from matplotlib import pyplot as plt

from estilo import TABLAS, aplicar_estilo, guardar
from features import FINALES, PROC, SEMILLA, alinear_categorias, cargar, matriz, preparar

aplicar_estilo()

NOMBRES = {
    "UTI_MES_TO": "Días en UCI", "DIAS_PERM": "Días de permanencia", "tipo_uti": "Tipo de UCI",
    "proc_rea_top": "Procedimiento realizado", "hosp_costo_hist": "Costo histórico del hospital",
    "edad_anios": "Edad (años)", "prop_dias_uti": "Proporción de días en UCI", "uso_uti": "Usó UCI",
    "exceso_dias_sigtap": "Días sobre lo esperado (SIGTAP)", "uf_hospital": "UF del hospital",
    "motivo_salida": "Motivo de salida", "COBRANCA": "Código de salida", "hosp_pct_uci_hist": "% UCI histórico del hospital",
    "especialidad_cama": "Especialidad de la cama", "obito": "Óbito", "UTI_INT_TO": "Días en unidad intermedia",
    "camas_uti": "Camas UCI del hospital", "camas_total": "Camas del hospital", "hosp_volumen": "Volumen del hospital",
    "DIAG_PRINC": "Diagnóstico principal", "dias_esperados_sigtap": "Días esperados (SIGTAP)",
    "naturaleza_hospital": "Naturaleza del hospital", "caracter_internacion": "Carácter de la internación",
    "n_diag_sec": "Nº diagnósticos secundarios", "log_pob_mun_hospital": "log población mun. hospital",
    "region_hospital": "Región del hospital", "gestion_hospital": "Gestión del hospital",
    "mes_inter": "Mes de internación", "complejidad": "Complejidad", "financiacion": "Financiación",
}


def main() -> None:
    df = cargar()
    trva_mask = df["particion"] != "prueba"
    df = preparar(df, trva_mask)
    trva, te = df[trva_mask], df[~trva_mask]
    X_trva = matriz(trva, FINALES)
    X_te = alinear_categorias(X_trva, matriz(te, FINALES))
    modelo = lgb.Booster(model_file=str(PROC / "modelo_final.txt"))

    # TreeSHAP exacto cuesta ~O(árboles x hojas x profundidad^2) por fila (~3 s de CPU por fila con
    # 3.286 árboles de 255 hojas), por eso se usa una muestra aleatoria de 1.500 internaciones de prueba.
    muestra = X_te.sample(1_500, random_state=SEMILLA)
    # TreeSHAP exacto calculado por LightGBM (pred_contrib): mismos valores que shap.TreeExplainer,
    # pero implementado en C++ multihilo (mucho más rápido con 3.000+ árboles de 255 hojas).
    contrib = modelo.predict(muestra, pred_contrib=True)
    sv = shap.Explanation(values=contrib[:, :-1], base_values=contrib[:, -1],
                          data=muestra.values, feature_names=list(muestra.columns))
    sv.feature_names = [NOMBRES.get(c, c) for c in muestra.columns]
    # Para mostrar las categóricas en los gráficos se usan sus códigos numéricos
    datos_num = muestra.copy()
    for c in datos_num.columns:
        if isinstance(datos_num[c].dtype, pd.CategoricalDtype):
            datos_num[c] = datos_num[c].cat.codes.replace(-1, np.nan)
    sv.data = datos_num.values.astype(float)

    imp = pd.DataFrame({"variable": muestra.columns, "nombre": sv.feature_names,
                        "media_abs_shap_R$": np.abs(sv.values).mean(0)})
    imp["pct"] = 100 * imp["media_abs_shap_R$"] / imp["media_abs_shap_R$"].sum()
    imp = imp.sort_values("pct", ascending=False).round(3)
    imp.to_csv(TABLAS / "shap_importancia.csv", index=False)
    pd.DataFrame({"indicador": ["Valor base SHAP (R$)", "Predicción media en la muestra (R$)",
                                "Costo observado medio en la muestra (R$)"],
                  "valor": [round(float(np.atleast_1d(sv.base_values)[0]), 2),
                            round(float(modelo.predict(muestra).mean()), 2),
                            round(float(te.loc[muestra.index, "VAL_TOT"].mean()), 2)]}
                 ).to_csv(TABLAS / "shap_base.csv", index=False)

    # ---- importancia global y beeswarm --------------------------------------------
    plt.figure()
    shap.plots.bar(sv, max_display=20, show=False)
    plt.title("Importancia global: contribución media absoluta al costo (R$)")
    guardar(plt.gcf(), "shap_importancia")

    plt.figure()
    shap.plots.beeswarm(sv, max_display=20, show=False, plot_size=(10, 8))
    plt.title("Beeswarm: efecto de cada variable en cada internación (R$)")
    guardar(plt.gcf(), "shap_beeswarm")

    # ---- dependencia ---------------------------------------------------------------
    dep = [("UTI_MES_TO", "tipo_uti"), ("DIAS_PERM", "uso_uti"), ("hosp_costo_hist", "DIAS_PERM"),
           ("edad_anios", "uso_uti"), ("exceso_dias_sigtap", "uso_uti"), ("prop_dias_uti", "UTI_MES_TO")]
    cols = list(muestra.columns)
    for var, color in dep:
        i, j = cols.index(var), cols.index(color)
        fig, ax = plt.subplots(figsize=(7, 4.5))
        shap.plots.scatter(sv[:, i], color=sv[:, j], ax=ax, show=False, alpha=0.5, dot_size=6)
        ax.set_title(f"Dependencia SHAP: {NOMBRES.get(var, var)}")
        if var in ("UTI_MES_TO", "DIAS_PERM", "exceso_dias_sigtap"):
            ax.set_xlim(right=np.nanpercentile(muestra[var], 99.5))
        guardar(fig, f"shap_dependencia_{var}")

    # Interpretación de categorías: SHAP medio por categoría de variables categóricas clave
    filas = []
    for var in ["tipo_uti", "proc_rea_top", "uf_hospital", "motivo_salida", "especialidad_cama"]:
        i = cols.index(var)
        t = pd.DataFrame({"categoria": muestra[var].astype(str).values, "shap": sv.values[:, i]})
        g = t.groupby("categoria")["shap"].agg(["size", "mean"]).reset_index()
        g.insert(0, "variable", var)
        filas.append(g[g["size"] >= 30].sort_values("mean"))
    pd.concat(filas).round(2).to_csv(TABLAS / "shap_categorias.csv", index=False)

    # ---- explicaciones individuales -----------------------------------------------------
    pred = modelo.predict(muestra)
    obs = te.loc[muestra.index, "VAL_TOT"].values
    err = np.abs(pred - obs) / obs
    # costo alto: entre el 1 % más costoso, la mejor predicha; costo bajo: entre el 10 % más barato
    alto = np.where(obs >= np.quantile(obs, 0.99))[0]
    alto = alto[np.argmin(err[alto])]
    bajo = np.where(obs <= np.quantile(obs, 0.10))[0]
    bajo = bajo[np.argmin(err[bajo])]
    casos = []
    for etiqueta, k in [("alto", alto), ("bajo", bajo)]:
        plt.figure()
        e = sv[k]
        e.data = np.array([str(v) for v in muestra.iloc[k].values], dtype=object)
        shap.plots.waterfall(e, max_display=12, show=False)
        plt.title(f"Internación de costo {etiqueta}: observado R\\$ {obs[k]:,.0f} | predicho R\\$ {pred[k]:,.0f}"
                  .replace(",", "."), loc="left")
        guardar(plt.gcf(), f"shap_individual_{etiqueta}")
        fila = te.loc[muestra.index[k]]
        casos.append(dict(caso=etiqueta, costo_observado=round(obs[k], 2), costo_predicho=round(pred[k], 2),
                          edad=round(fila["edad_anios"], 1), sexo=fila["sexo"], uf=fila["uf_hospital"],
                          procedimiento=fila["procedimiento"], dias_perm=fila["DIAS_PERM"],
                          dias_uci=fila["UTI_MES_TO"], tipo_uci=fila["tipo_uti"],
                          motivo_salida=fila["motivo_salida"], diagnostico=fila["DIAG_PRINC"]))
    pd.DataFrame(casos).to_csv(TABLAS / "shap_casos_individuales.csv", index=False)
    print(imp.head(15))


if __name__ == "__main__":
    main()
