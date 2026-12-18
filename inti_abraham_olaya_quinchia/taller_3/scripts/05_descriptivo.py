"""
05_descriptivo.py
=================
Análisis descriptivo de la población de estudio (internaciones por neumonía).

Entrada : data/processed/neumonia.parquet, resultados/tablas/conteo_archivos.csv
Salidas : resultados/tablas/desc_*.csv y resultados/figuras/desc_*.png
"""
from __future__ import annotations

import numpy as np
import pandas as pd
from matplotlib import pyplot as plt
from matplotlib.ticker import FuncFormatter
from scipy import stats

from estilo import (AZUL, BASE, NARANJA, TABLAS, TEXTO2, aplicar_estilo, guardar, miles)

aplicar_estilo()
PROC = BASE / "data" / "processed"


def tabla_grupo(df: pd.DataFrame, col: str, orden=None) -> pd.DataFrame:
    t = df.groupby(col, observed=True)["VAL_TOT"].agg(
        internaciones="size", costo_medio="mean", costo_mediano="median",
        p90=lambda s: s.quantile(0.9), gasto_total="sum")
    t["pct_internaciones"] = 100 * t["internaciones"] / t["internaciones"].sum()
    t["pct_gasto"] = 100 * t["gasto_total"] / t["gasto_total"].sum()
    t = t.reset_index()
    if orden is not None:
        t[col] = pd.Categorical(t[col], orden, ordered=True)
        t = t.sort_values(col)
    else:
        t = t.sort_values("internaciones", ascending=False)
    return t.round(2)


def barras_costo(t: pd.DataFrame, col: str, titulo: str, nombre: str, horizontal=True) -> None:
    """Dos paneles: número de internaciones y costo mediano/medio por categoría."""
    fig, axs = plt.subplots(1, 2, figsize=(11, max(3, 0.38 * len(t) + 1.2)), sharey=True)
    y = np.arange(len(t))
    axs[0].barh(y, t["internaciones"], color=AZUL, height=0.7)
    axs[0].set_yticks(y, t[col].astype(str))
    axs[0].invert_yaxis()
    axs[0].set_title("Internaciones")
    axs[0].xaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].barh(y - 0.18, t["costo_mediano"], height=0.36, color=AZUL, label="Mediana")
    axs[1].barh(y + 0.18, t["costo_medio"], height=0.36, color=NARANJA, label="Media")
    axs[1].set_title("Costo por internación (R$)")
    axs[1].xaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].legend(loc="lower right")
    fig.suptitle(titulo, x=0.01, ha="left", fontweight="bold")
    fig.tight_layout()
    guardar(fig, nombre)


def main() -> None:
    df = pd.read_parquet(PROC / "neumonia.parquet")
    conteo = pd.read_csv(TABLAS / "conteo_archivos.csv")

    # ---------------- completitud 27 UF x 24 meses ---------------------------
    conteo["periodo"] = conteo["anio"].astype(str) + "-" + conteo["mes"].astype(str).str.zfill(2)
    piv = conteo.pivot(index="uf", columns="periodo", values="registros_neumonia")
    piv.to_csv(TABLAS / "desc_completitud_uf_mes.csv")
    pd.DataFrame({
        "indicador": ["UF presentes", "Meses presentes", "Combinaciones UF-mes", "Combinaciones sin registros",
                      "Registros SIH-RD totales (todas las causas)", "Registros de neumonía (J12-J18)",
                      "% de neumonía sobre el total"],
        "valor": [conteo["uf"].nunique(), conteo["periodo"].nunique(), len(conteo),
                  int((conteo["registros_total"] == 0).sum()), int(conteo["registros_total"].sum()),
                  int(conteo["registros_neumonia"].sum()),
                  round(100 * conteo["registros_neumonia"].sum() / conteo["registros_total"].sum(), 2)],
    }).to_csv(TABLAS / "desc_completitud_resumen.csv", index=False)
    fig, ax = plt.subplots(figsize=(12, 7))
    rel = piv.div(piv.mean(axis=1), axis=0)
    im = ax.imshow(rel.values, aspect="auto", cmap="Blues", vmin=0, vmax=rel.values.max())
    ax.set_yticks(range(len(piv)), piv.index)
    ax.set_xticks(range(piv.shape[1]), piv.columns, rotation=90)
    ax.grid(False)
    ax.set_title("Completitud: internaciones por neumonía en cada UF y mes de competencia\n"
                 "(color = registros del mes / promedio mensual de la UF; ninguna celda vacía)")
    fig.colorbar(im, ax=ax, shrink=0.6, label="Relativo al promedio de la UF")
    guardar(fig, "desc_completitud")

    # ---------------- volumen por año, mes, UF y región ------------------------
    anio = tabla_grupo(df, "anio_cmpt")
    anio.to_csv(TABLAS / "desc_por_anio.csv", index=False)
    df["periodo"] = df["competencia"].dt.strftime("%Y-%m")
    mes = tabla_grupo(df, "periodo").sort_values("periodo")
    mes.to_csv(TABLAS / "desc_por_mes.csv", index=False)
    fig, axs = plt.subplots(2, 1, figsize=(11, 6.5), sharex=True)
    x = np.arange(len(mes))
    axs[0].plot(x, mes["internaciones"], color=AZUL, lw=2, marker="o", ms=4)
    axs[0].set_title("Internaciones por neumonía por mes de competencia")
    axs[0].yaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].plot(x, mes["costo_medio"], color=NARANJA, lw=2, marker="o", ms=4, label="Media")
    axs[1].plot(x, mes["costo_mediano"], color=AZUL, lw=2, marker="o", ms=4, label="Mediana")
    axs[1].set_title("Costo por internación (R$)")
    axs[1].legend()
    axs[1].set_xticks(x, mes["periodo"], rotation=90)
    fig.tight_layout()
    guardar(fig, "desc_por_mes")

    uf = tabla_grupo(df, "uf_hospital")
    uf.to_csv(TABLAS / "desc_por_uf.csv", index=False)
    barras_costo(uf, "uf_hospital", "Internaciones y costo por UF del hospital", "desc_por_uf")
    reg = tabla_grupo(df, "region_hospital")
    reg.to_csv(TABLAS / "desc_por_region.csv", index=False)

    # ---------------- distribución de VAL_TOT ----------------------------------
    v = df["VAL_TOT"]
    resumen = {
        "n": len(v), "media": v.mean(), "mediana": v.median(), "moda (redondeada a R$10)": (v.round(-1)).mode().iloc[0],
        "desviación estándar": v.std(), "coeficiente de variación (%)": 100 * v.std() / v.mean(),
        "rango intercuartílico": v.quantile(0.75) - v.quantile(0.25), "mínimo": v.min(),
        "P1": v.quantile(0.01), "P5": v.quantile(0.05), "P25": v.quantile(0.25), "P75": v.quantile(0.75),
        "P90": v.quantile(0.90), "P95": v.quantile(0.95), "P99": v.quantile(0.99), "P99.9": v.quantile(0.999),
        "máximo": v.max(), "asimetría (Fisher)": stats.skew(v), "curtosis (exceso)": stats.kurtosis(v),
        "asimetría de log(VAL_TOT)": stats.skew(np.log(v)),
        "gasto total (millones R$)": v.sum() / 1e6,
        "% del gasto en el 10 % más costoso": 100 * v[v >= v.quantile(0.9)].sum() / v.sum(),
    }
    pd.DataFrame({"estadistico": list(resumen), "valor": [round(float(x), 2) for x in resumen.values()]}) \
        .to_csv(TABLAS / "desc_val_tot.csv", index=False)

    fig, axs = plt.subplots(1, 3, figsize=(13, 3.8))
    axs[0].hist(v.clip(upper=v.quantile(0.99)), bins=80, color=AZUL)
    axs[0].set_title("VAL_TOT (recortado en P99)")
    axs[0].set_xlabel("R$")
    axs[0].xaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].hist(np.log10(v), bins=80, color=AZUL)
    axs[1].set_title("log10(VAL_TOT)")
    axs[1].set_xlabel("log10(R$)")
    for q, lab in [(0.5, "Mediana"), (0.99, "P99")]:
        axs[1].axvline(np.log10(v.quantile(q)), color=NARANJA, lw=1.5)
        axs[1].text(np.log10(v.quantile(q)), axs[1].get_ylim()[1] * 0.92, f" {lab}", color=TEXTO2)
    srt = np.sort(v.values)[::-1]
    axs[2].plot(np.arange(1, len(srt) + 1) / len(srt) * 100, np.cumsum(srt) / srt.sum() * 100, color=AZUL, lw=2)
    axs[2].plot([0, 100], [0, 100], color=TEXTO2, lw=1, ls="--")
    axs[2].set_title("Concentración del gasto")
    axs[2].set_xlabel("% de internaciones (de mayor a menor costo)")
    axs[2].set_ylabel("% del gasto acumulado")
    fig.tight_layout()
    guardar(fig, "desc_val_tot")

    # ---------------- perfil de la población ---------------------------------------
    perfiles = {
        "sexo": None, "grupo_edad": ["<1", "1-4", "5-14", "15-39", "40-59", "60-79", "80+"],
        "raza_color": None, "caracter_internacion": None, "especialidad_cama": None,
        "tipo_neumonia": None, "motivo_salida": None, "tipo_uti": None,
        "naturaleza_hospital": None, "region_hospital": None, "cap_diag_sec1": None,
    }
    for col, orden in perfiles.items():
        t = tabla_grupo(df, col, orden)
        t.to_csv(TABLAS / f"desc_por_{col}.csv", index=False)
    for col, tit in [("grupo_edad", "Grupo de edad (años)"), ("sexo", "Sexo"), ("raza_color", "Raza o color"),
                     ("caracter_internacion", "Carácter de la internación"),
                     ("especialidad_cama", "Especialidad de la cama"), ("motivo_salida", "Desenlace / motivo de salida"),
                     ("tipo_neumonia", "Tipo de neumonía (CIE-10)"), ("tipo_uti", "Tipo de UCI utilizada")]:
        t = pd.read_csv(TABLAS / f"desc_por_{col}.csv")
        barras_costo(t, col, tit, f"desc_por_{col}")

    # ---------------- costo según UCI, días de permanencia, desenlace -------------
    df["uci"] = np.where(df["uso_uti"] == 1, "Con UCI", "Sin UCI")
    uci = tabla_grupo(df, "uci")
    uci.to_csv(TABLAS / "desc_por_uci.csv", index=False)
    bins = [-1, 0, 2, 4, 7, 14, 30, 60, 10_000]
    labs = ["0", "1-2", "3-4", "5-7", "8-14", "15-30", "31-60", ">60"]
    df["dias_grupo"] = pd.cut(df["DIAS_PERM"], bins, labels=labs).astype(str)
    dias = df.groupby(["dias_grupo", "uci"])["VAL_TOT"].agg(["size", "median", "mean"]).reset_index()
    dias.to_csv(TABLAS / "desc_por_dias_uci.csv", index=False)
    fig, axs = plt.subplots(1, 2, figsize=(12, 4))
    for i, (g, c) in enumerate([("Sin UCI", AZUL), ("Con UCI", NARANJA)]):
        d = dias[dias["uci"] == g].set_index("dias_grupo").reindex(labs)
        axs[0].plot(labs, d["median"], marker="o", ms=6, lw=2, color=c, label=g)
    axs[0].set_title("Costo mediano según días de permanencia")
    axs[0].set_xlabel("Días de permanencia")
    axs[0].set_ylabel("R$")
    axs[0].set_yscale("log")
    axs[0].yaxis.set_major_formatter(FuncFormatter(miles))
    axs[0].legend()
    s = df.sample(min(len(df), 60_000), random_state=1)
    for g, c in [("Sin UCI", AZUL), ("Con UCI", NARANJA)]:
        m = s["uci"] == g
        axs[1].scatter(s.loc[m, "UTI_MES_TO"] if g == "Con UCI" else s.loc[m, "DIAS_PERM"],
                       s.loc[m, "VAL_TOT"], s=4, alpha=0.25, color=c, label=g, rasterized=True)
    axs[1].set_xscale("symlog")
    axs[1].set_yscale("log")
    axs[1].set_title("Costo vs. días (UCI: días en UCI; resto: días de estancia)")
    axs[1].set_xlabel("Días")
    axs[1].yaxis.set_major_formatter(FuncFormatter(miles))
    axs[1].legend(markerscale=4)
    fig.tight_layout()
    guardar(fig, "desc_costo_dias_uci")

    # ---------------- hospitales ----------------------------------------------------
    hosp = df.groupby("CNES").agg(internaciones=("VAL_TOT", "size"), costo_medio=("VAL_TOT", "mean"),
                                  costo_mediano=("VAL_TOT", "median"), pct_uci=("uso_uti", "mean"),
                                  uf=("uf_hospital", "first"), camas=("camas_total", "first"),
                                  camas_uti=("camas_uti", "first")).reset_index()
    hosp["pct_uci"] *= 100
    hosp.sort_values("internaciones", ascending=False).head(25).round(2).to_csv(
        TABLAS / "desc_top_hospitales.csv", index=False)
    pd.DataFrame({
        "indicador": ["Hospitales distintos", "Hospitales con >= 100 internaciones",
                      "% de internaciones en el 10 % de hospitales con más casos",
                      "Costo medio por hospital: P10", "Costo medio por hospital: mediana",
                      "Costo medio por hospital: P90",
                      "Correlación (Spearman) costo medio vs. % de casos con UCI"],
        "valor": [len(hosp), int((hosp["internaciones"] >= 100).sum()),
                  round(100 * hosp.nlargest(int(len(hosp) * 0.1), "internaciones")["internaciones"].sum()
                        / hosp["internaciones"].sum(), 2),
                  *[round(hosp.loc[hosp["internaciones"] >= 30, "costo_medio"].quantile(q), 2) for q in (0.1, 0.5, 0.9)],
                  round(stats.spearmanr(hosp["costo_medio"], hosp["pct_uci"]).statistic, 3)],
    }).to_csv(TABLAS / "desc_hospitales_resumen.csv", index=False)
    fig, ax = plt.subplots(figsize=(8, 4.5))
    h = hosp[hosp["internaciones"] >= 30]
    ax.scatter(h["pct_uci"], h["costo_medio"], s=np.sqrt(h["internaciones"]), alpha=0.45, color=AZUL)
    ax.set_xlabel("% de internaciones del hospital con UCI")
    ax.set_ylabel("Costo medio por internación (R$)")
    ax.yaxis.set_major_formatter(FuncFormatter(miles))
    ax.set_title("Hospitales con >= 30 internaciones (tamaño = volumen)")
    guardar(fig, "desc_hospitales")

    # ---------------- valores faltantes ----------------------------------------------
    perfil = pd.read_csv(TABLAS / "perfil_columnas.csv").sort_values("pct_vacio", ascending=False)
    fig, ax = plt.subplots(figsize=(9, 11))
    p = perfil.sort_values("pct_vacio_o_cero")
    ax.barh(p["variable"], p["pct_vacio_o_cero"], color=NARANJA, height=0.8, label="Vacío o cero")
    ax.barh(p["variable"], p["pct_vacio"], color=AZUL, height=0.8, label="Vacío")
    ax.tick_params(axis="y", labelsize=6)
    ax.set_xlabel("% de registros")
    ax.set_title("Columnas vacías o en cero en la base cruda de neumonía (113 columnas)")
    ax.legend(loc="lower right")
    guardar(fig, "desc_faltantes_crudo")

    usadas = ["edad_anios", "sexo", "raza_color", "uf_hospital", "uf_residencia", "poblacion_mun_hospital",
              "poblacion_mun_residencia", "camas_total", "camas_uti", "dias_esperados_sigtap", "procedimiento",
              "DIAS_PERM", "UTI_MES_TO", "MARCA_UTI", "COBRANCA", "CAR_INT", "ESPEC", "NAT_JUR"]
    falt = pd.DataFrame({
        "variable": usadas,
        "faltantes": [int(df[c].isna().sum()) for c in usadas],
        "pct_faltante": [round(100 * df[c].isna().mean(), 3) for c in usadas],
    })
    falt.loc[len(falt)] = ["raza_color = 'Sin información'", int((df["raza_color"] == "Sin información").sum()),
                           round(100 * (df["raza_color"] == "Sin información").mean(), 3)]
    falt.to_csv(TABLAS / "desc_faltantes_modelo.csv", index=False)
    print("Descriptivo listo")


if __name__ == "__main__":
    main()
