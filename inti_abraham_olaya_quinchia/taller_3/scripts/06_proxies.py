"""
06_proxies.py
=============
Identificación de variables proxy del costo: variables que lo contienen, lo
reconstruyen o lo expresan en otra unidad. Para cada candidata se reúne:

1. Relación exacta (identidad contable) con VAL_TOT.
2. Correlación de Spearman con VAL_TOT.
3. Comparación del modelo con y sin la variable (WAPE en validación).
4. Peso en SHAP de un modelo que incluye todas las candidatas.

Entrada : data/processed/neumonia.parquet
Salidas : resultados/tablas/proxy_*.csv, resultados/figuras/proxy_*.png
"""
from __future__ import annotations

import lightgbm as lgb
import numpy as np
import pandas as pd
import shap
from matplotlib import pyplot as plt
from matplotlib.ticker import FuncFormatter
from scipy import stats

from estilo import AZUL, GRILLA, NARANJA, TABLAS, TEXTO2, aplicar_estilo, guardar, miles
from features import (FINALES, SEMILLA, alinear_categorias, cargar, matriz, preparar, wape)

aplicar_estilo()

CANDIDATAS = {
    # variable: (tipo, descripción)
    "VAL_SH": ("Monetaria", "Valor de servicios hospitalarios (R$)"),
    "VAL_SP": ("Monetaria", "Valor de servicios profesionales (R$)"),
    "VAL_UTI": ("Monetaria", "Valor de UCI (R$)"),
    "US_TOT": ("Monetaria", "Valor total en dólares"),
    "VAL_SH_FED": ("Monetaria", "Complemento federal SH (R$)"),
    "VAL_SP_FED": ("Monetaria", "Complemento federal SP (R$)"),
    "VAL_SH_GES": ("Monetaria", "Complemento del gestor SH (R$)"),
    "VAL_SP_GES": ("Monetaria", "Complemento del gestor SP (R$)"),
    "VAL_UCI": ("Monetaria", "Valor UCI coronaria/neonatal (R$)"),
    "sigtap_vl_sh": ("Tarifa", "Tarifa SIGTAP SH del procedimiento (R$)"),
    "QT_DIARIAS": ("Unidad de facturación", "Diarias pagadas"),
    "DIAR_ACOM": ("Unidad de facturación", "Diarias de acompañante pagadas"),
    "UTI_MES_TO": ("Utilización clínica", "Días en UCI"),
    "UTI_INT_TO": ("Utilización clínica", "Días en unidad intermedia"),
    "DIAS_PERM": ("Utilización clínica", "Días de permanencia"),
    "proc_rea_top": ("Descripción clínica", "Procedimiento realizado"),
}


def main() -> None:
    df = cargar()
    tr_mask = df["particion"] == "entrenamiento"
    df = preparar(df, tr_mask)
    y = df["VAL_TOT"]

    # ---------------- 1. identidades contables -------------------------------
    ident = []
    suma = df["VAL_SH"] + df["VAL_SP"]
    ident.append(dict(relacion="VAL_TOT = VAL_SH + VAL_SP",
                      pct_registros_exactos=round(100 * ((y - suma).abs() <= 0.01).mean(), 3),
                      pct_dif_menor_1_real=round(100 * ((y - suma).abs() <= 1).mean(), 3),
                      R2=round(1 - ((y - suma) ** 2).sum() / ((y - y.mean()) ** 2).sum(), 6)))
    tasa = (y / df["US_TOT"]).replace([np.inf, -np.inf], np.nan)
    cv_mes = tasa.groupby(df["competencia"]).agg(lambda s: s.std() / s.mean() * 100)
    ident.append(dict(relacion="VAL_TOT / US_TOT = tasa de cambio del mes (constante dentro de cada competencia)",
                      pct_registros_exactos=round(100 * (cv_mes < 0.5).mean(), 3),
                      pct_dif_menor_1_real=None,
                      R2=round(stats.pearsonr(y[df["US_TOT"] > 0], df.loc[df["US_TOT"] > 0, "US_TOT"]).statistic ** 2, 6)))
    ident.append(dict(relacion="VAL_UTI <= VAL_SH (la UCI está contenida en SH)",
                      pct_registros_exactos=round(100 * (df["VAL_UTI"] <= df["VAL_SH"] + 0.01).mean(), 3),
                      pct_dif_menor_1_real=None, R2=None))
    ident.append(dict(relacion="Participación de VAL_UTI en el gasto total (%)",
                      pct_registros_exactos=round(100 * df["VAL_UTI"].sum() / y.sum(), 2),
                      pct_dif_menor_1_real=None, R2=None))
    pd.DataFrame(ident).to_csv(TABLAS / "proxy_identidades.csv", index=False)
    tasa.groupby(df["competencia"].dt.strftime("%Y-%m")).agg(["mean", "std", "min", "max"]).round(4) \
        .to_csv(TABLAS / "proxy_tasa_cambio_us_tot.csv")

    # ¿Los días de UCI reconstruyen VAL_UTI? Valor por día de UCI según tipo de UCI
    u = df[(df["UTI_MES_TO"] > 0) & (df["VAL_UTI"] > 0)]
    vd = (u["VAL_UTI"] / u["UTI_MES_TO"]).groupby(u["tipo_uti"]).describe(percentiles=[0.1, 0.5, 0.9])
    vd = vd[vd["count"] >= 100].round(1)
    vd.to_csv(TABLAS / "proxy_valor_dia_uci.csv")
    # reconstrucción ingenua: días UCI × tarifa mediana del tipo → error frente a VAL_UTI
    tarifa = (u["VAL_UTI"] / u["UTI_MES_TO"]).groupby(u["tipo_uti"]).median()
    rec = u["UTI_MES_TO"] * u["tipo_uti"].map(tarifa)
    pct_exacto_uti = 100 * ((rec - u["VAL_UTI"]).abs() <= 0.01 * u["VAL_UTI"]).mean()

    fig, axs = plt.subplots(1, 2, figsize=(12, 4))
    s = df.sample(50_000, random_state=SEMILLA)
    axs[0].scatter(s["VAL_SH"] + s["VAL_SP"], s["VAL_TOT"], s=3, alpha=0.3, color=AZUL, rasterized=True)
    axs[0].set_xscale("log")
    axs[0].set_yscale("log")
    axs[0].set_xlabel("VAL_SH + VAL_SP (R$)")
    axs[0].set_ylabel("VAL_TOT (R$)")
    axs[0].set_title("VAL_TOT es exactamente VAL_SH + VAL_SP")
    uu = u.sample(min(30_000, len(u)), random_state=SEMILLA)
    axs[1].scatter(uu["UTI_MES_TO"] + np.random.RandomState(0).uniform(-0.3, 0.3, len(uu)),
                   uu["VAL_UTI"] / uu["UTI_MES_TO"], s=3, alpha=0.25, color=NARANJA, rasterized=True)
    axs[1].set_xlabel("Días en UCI")
    axs[1].set_ylabel("VAL_UTI / días de UCI (R$ por día)")
    axs[1].set_title("El valor por día de UCI no es constante")
    for a in axs:
        a.yaxis.set_major_formatter(FuncFormatter(miles))
    fig.tight_layout()
    guardar(fig, "proxy_identidades")

    # ---------------- 2. correlación de Spearman ------------------------------
    corr = {}
    for v in CANDIDATAS:
        if v == "proc_rea_top":
            # para la categórica: R² de explicar VAL_TOT con la mediana del procedimiento
            m = df.groupby(v)["VAL_TOT"].transform("median")
            corr[v] = stats.spearmanr(m, y).statistic
        else:
            corr[v] = stats.spearmanr(df[v].fillna(0), y).statistic

    # ---------------- 3. modelo con y sin cada variable ----------------------------
    tr = df[tr_mask].sample(400_000, random_state=SEMILLA)
    va = df[df["particion"] == "validacion"]
    params = dict(objective="l1", learning_rate=0.08, num_leaves=255, min_child_samples=30,
                  feature_fraction=0.8, bagging_fraction=0.8, bagging_freq=1, verbose=-1, seed=SEMILLA)

    def ajustar(cols):
        Xa = matriz(tr, cols)
        Xb = alinear_categorias(Xa, matriz(va, cols))
        m = lgb.train(params, lgb.Dataset(Xa, tr["VAL_TOT"]), 600)
        return wape(va["VAL_TOT"], m.predict(Xb)), m, Xb

    # Variables derivadas de una candidata: se quitan junto con ella para que la
    # comparación con/sin no quede contaminada por información redundante.
    DERIVADAS = {"DIAS_PERM": ["exceso_dias_sigtap", "prop_dias_uti"],
                 "UTI_MES_TO": ["prop_dias_uti"],
                 "proc_rea_top": ["dias_esperados_sigtap", "exceso_dias_sigtap"]}
    todas_derivadas = {d for v in DERIVADAS.values() for d in v}
    base_cols = [c for c in FINALES if c not in CANDIDATAS and c not in todas_derivadas]
    w_base, _, _ = ajustar(base_cols)
    w_final, _, _ = ajustar(FINALES)
    filas = []
    for v, (tipo, desc) in CANDIDATAS.items():
        en_final = v in FINALES
        w_con = ajustar(base_cols + [v] + [d for d in DERIVADAS.get(v, []) if d in FINALES])[0]
        if en_final:
            quitar = {v, *DERIVADAS.get(v, [])}
            w_sin_final = ajustar([c for c in FINALES if c not in quitar])[0]
            w_con_final = w_final
        else:
            w_sin_final = w_final
            w_con_final = ajustar(FINALES + [v])[0]
        filas.append(dict(variable=v, tipo=tipo, descripcion=desc, spearman=round(corr[v], 3),
                          WAPE_base=round(w_base, 2), WAPE_base_mas_variable=round(w_con, 2),
                          WAPE_final_sin=round(w_sin_final, 2), WAPE_final_con=round(w_con_final, 2)))
        print(filas[-1])

    # ---------------- 4. SHAP con todas las candidatas -------------------------------
    todas = FINALES + [v for v in CANDIDATAS if v not in FINALES]
    w_todas, m_todas, Xb = ajustar(todas)
    xs = Xb.sample(5_000, random_state=SEMILLA)
    sv = shap.TreeExplainer(m_todas).shap_values(xs)
    imp = pd.Series(np.abs(sv).mean(0), index=xs.columns).sort_values(ascending=False)
    imp_pct = 100 * imp / imp.sum()
    imp_pct.round(2).rename("pct_shap").to_csv(TABLAS / "proxy_shap_modelo_con_proxies.csv")

    tab = pd.DataFrame(filas)
    tab["pct_shap_modelo_con_todo"] = tab["variable"].map(imp_pct).round(2)
    tab["rank_shap_modelo_con_todo"] = tab["variable"].map(imp.rank(ascending=False)).astype(int)
    decision = {
        "Monetaria": "ELIMINAR: contiene o reexpresa el costo",
        "Tarifa": "ELIMINAR: es el precio del procedimiento en reales",
        "Unidad de facturación": "ELIMINAR: es la cantidad facturada (base del pago)",
        "Utilización clínica": "CONSERVAR: mide la atención recibida (días), no el dinero",
        "Descripción clínica": "CONSERVAR: describe qué se hizo, no cuánto se pagó",
    }
    tab["decision"] = tab["tipo"].map(decision)
    tab.to_csv(TABLAS / "proxy_evidencia.csv", index=False)
    pd.DataFrame({"indicador": ["WAPE sin ninguna candidata", "WAPE modelo final (sin proxies)",
                                "WAPE con todas las candidatas", "% de VAL_UTI reconstruido exactamente (±1 %) con días×tarifa mediana"],
                  "valor": [round(w_base, 2), round(w_final, 2), round(w_todas, 2), round(pct_exacto_uti, 2)]}
                 ).to_csv(TABLAS / "proxy_resumen.csv", index=False)

    fig, ax = plt.subplots(figsize=(8, 5))
    top = imp_pct.head(15)[::-1]
    col = [NARANJA if CANDIDATAS.get(v, ("",))[0] in ("Monetaria", "Tarifa", "Unidad de facturación")
           else (AZUL if v in CANDIDATAS else GRILLA) for v in top.index]
    ax.barh(top.index, top.values, color=col, height=0.7)
    for i, v in enumerate(top.values):
        ax.text(v + 0.3, i, f"{v:.1f} %", va="center", color=TEXTO2)
    ax.set_xlabel("% de la importancia SHAP total (media |SHAP|)")
    ax.set_title("Modelo con TODAS las candidatas: las monetarias (naranja) dominan")
    guardar(fig, "proxy_shap")
    print(tab)


if __name__ == "__main__":
    main()
