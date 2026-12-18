"""Tablas y figuras del análisis descriptivo"""

from __future__ import annotations

import numpy as np
import pandas as pd
from scipy import stats

import comun
import config


def _resumen_costo(grupo: pd.Series) -> pd.Series:
    return pd.Series({
        "internaciones": int(grupo.size),
        "costo_medio": grupo.mean(),
        "costo_mediano": grupo.median(),
        "p25": grupo.quantile(0.25),
        "p75": grupo.quantile(0.75),
        "p90": grupo.quantile(0.90),
        "costo_total_millones": grupo.sum() / 1e6,
    })


def por_grupo(base: pd.DataFrame, columna: str, orden: list | None = None) -> pd.DataFrame:
    t = base.groupby(columna, observed=True)["VAL_TOT"].apply(_resumen_costo).unstack()
    t["pct_internaciones"] = 100 * t["internaciones"] / t["internaciones"].sum()
    t = t.reset_index().rename(columns={columna: "categoria"})
    t.insert(0, "variable", columna)
    if orden is not None:
        t["categoria"] = pd.Categorical(t["categoria"], categories=orden, ordered=True)
        t = t.sort_values("categoria")
    else:
        t = t.sort_values("internaciones", ascending=False)
    return t


def resumen_valtot(v: pd.Series, extremo: pd.Series) -> pd.DataFrame:
    q1, q3 = v.quantile([0.25, 0.75])
    log_v = np.log(v)
    filas = {
        "Internaciones": len(v),
        "Media (R$)": v.mean(),
        "Mediana (R$)": v.median(),
        "Desviación estándar (R$)": v.std(),
        "Coeficiente de variación (%)": 100 * v.std() / v.mean(),
        "Mínimo (R$)": v.min(),
        "Percentil 1 (R$)": v.quantile(0.01),
        "Percentil 5 (R$)": v.quantile(0.05),
        "Percentil 25 (R$)": q1,
        "Percentil 75 (R$)": q3,
        "Percentil 95 (R$)": v.quantile(0.95),
        "Percentil 99 (R$)": v.quantile(0.99),
        "Máximo (R$)": v.max(),
        "Rango intercuartílico (R$)": q3 - q1,
        "Asimetría": stats.skew(v),
        "Curtosis (exceso)": stats.kurtosis(v),
        "Asimetría del logaritmo": stats.skew(log_v),
        "Atípicos altos en toda la base (Q3 + 1,5 RIC)": int((v > q3 + 1.5 * (q3 - q1)).sum()),
        "Extremos altos dentro de su procedimiento (ver calidad)":
            int(extremo.sum()),
        "Costo total (millones de R$)": v.sum() / 1e6,
    }
    return pd.DataFrame({"medida": list(filas), "valor": list(filas.values())})


def hospitales(base: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    h = base.groupby("cnes").agg(uf=("uf_hosp", "first"), internaciones=("VAL_TOT", "size"),
                                  costo_medio=("VAL_TOT", "mean"), costo_mediano=("VAL_TOT", "median"),
                                  desviacion=("VAL_TOT", "std"), uso_uti_pct=("uso_uti", "mean"),
                                  estancia_media=("dias_perm", "mean"))
    h["uso_uti_pct"] *= 100
    h["cv_pct"] = 100 * h["desviacion"] / h["costo_medio"]
    h = h.sort_values("internaciones", ascending=False).reset_index()
    h["pct_acumulado"] = 100 * h["internaciones"].cumsum() / h["internaciones"].sum()
    con_volumen = h[h["internaciones"] >= 30]
    resumen = pd.DataFrame([
        {"medida": "Hospitales con internaciones por obesidad", "valor": len(h)},
        {"medida": "Hospitales que suman el 50 % de las internaciones",
         "valor": int((h["pct_acumulado"] < 50).sum() + 1)},
        {"medida": "Hospitales con 30 o más internaciones", "valor": len(con_volumen)},
        {"medida": "Mediana del costo mediano por hospital (R$), 30+ internaciones",
         "valor": con_volumen["costo_mediano"].median()},
        {"medida": "Percentil 10 del costo mediano por hospital (R$)",
         "valor": con_volumen["costo_mediano"].quantile(0.10)},
        {"medida": "Percentil 90 del costo mediano por hospital (R$)",
         "valor": con_volumen["costo_mediano"].quantile(0.90)},
    ])
    return h, resumen


def tasa_por_uf(base: pd.DataFrame) -> pd.DataFrame:
    pob = pd.read_parquet(config.EXTERNOS / "poblacion_municipios.parquet")
    pob["uf"] = config.uf_de_municipio(pob["cod_mun6"])
    pob_uf = pob.groupby(["uf", "anio"])["poblacion"].sum().groupby("uf").mean()
    n = base.groupby("uf_res").size()
    anios = len(config.ANIOS)
    t = pd.DataFrame({"internaciones": n, "poblacion_media": pob_uf}).dropna()
    t["por_100_mil_hab_anio"] = 1e5 * t["internaciones"] / t["poblacion_media"] / anios
    return t.reset_index(names="uf_res").sort_values("por_100_mil_hab_anio", ascending=False)


# -- figuras

def figura_mensual(base: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    m = base[base["anio_inter"].isin(config.ANIOS)].groupby(["anio_inter", "mes_inter"]).size()
    fechas = pd.to_datetime([f"{a}-{mm:02d}-01" for a, mm in m.index])
    fig, ax = plt.subplots(figsize=(8, 3.6))
    ax.plot(fechas, m.values, color=comun.AZUL, marker="o", markersize=4)
    ax.set_title("Internaciones por obesidad por mes de internación")
    ax.set_ylabel("Internaciones")
    ax.set_ylim(0, m.max() * 1.15)
    ax.grid(axis="x", visible=False)
    comun.guardar_figura(fig, "desc_internaciones_mes")


def figura_uf(t_uf: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    t = t_uf.sort_values("internaciones")
    fig, ax = plt.subplots(figsize=(7, 7))
    ax.barh(t["categoria"].astype(str), t["internaciones"], color=comun.AZUL, height=0.7)
    for y, (n, p) in enumerate(zip(t["internaciones"], t["pct_internaciones"])):
        ax.text(n, y, f"  {comun.numero(n)} ({comun.numero(p, 1)} %)", va="center", fontsize=8,
                color=comun.TINTA_2)
    ax.set_title("Internaciones por estado del hospital, 2024 y 2025")
    ax.set_xlabel("Internaciones")
    ax.set_xlim(0, t["internaciones"].max() * 1.3)
    comun.formato_eje(ax, "x")
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "desc_internaciones_uf")


def figura_distribucion(v: pd.Series) -> None:
    import matplotlib.pyplot as plt
    fig, axes = plt.subplots(1, 2, figsize=(10, 3.8))
    axes[0].hist(v, bins=80, color=comun.AZUL, edgecolor="white", linewidth=0.3)
    axes[0].set_title("Costo por internación (R$)")
    axes[0].set_xlabel("VAL_TOT (R$)")
    axes[0].set_ylabel("Internaciones")
    comun.formato_eje(axes[0], "x")
    axes[1].hist(np.log10(v), bins=80, color=comun.AZUL, edgecolor="white", linewidth=0.3)
    axes[1].set_title("En escala logarítmica")
    ticks = [100, 300, 1000, 3000, 10000, 30000, 100000]
    ticks = [t for t in ticks if v.min() / 2 <= t <= v.max() * 2]
    axes[1].set_xticks(np.log10(ticks), [comun.numero(t) for t in ticks])
    axes[1].set_xlabel("VAL_TOT (R$, escala log)")
    for ax in axes:
        ax.axvline(v.median() if ax is axes[0] else np.log10(v.median()), color=comun.NARANJA,
                   linewidth=1.5)
        ax.grid(axis="x", visible=False)
    axes[0].text(v.median(), axes[0].get_ylim()[1] * 0.92, f"  mediana {comun.reales_fig(v.median())}",
                 color=comun.TINTA, fontsize=8)
    comun.guardar_figura(fig, "desc_distribucion_costo")


def figura_factores(base: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    paneles = [("uso_uti", "Uso de UCI", {0: "No", 1: "Sí"}),
               ("grupo_estancia", "Días de permanencia", None),
               ("desenlace", "Desenlace", None)]
    fig, axes = plt.subplots(1, 3, figsize=(12, 3.8), sharey=True)
    for ax, (col, titulo, etiquetas) in zip(axes, paneles):
        g = base.groupby(col, observed=True)["VAL_TOT"]
        t = pd.DataFrame({"mediana": g.median(), "p25": g.quantile(0.25), "p75": g.quantile(0.75),
                          "n": g.size()})
        t = t[t["n"] >= 10]
        if col == "grupo_estancia":
            orden = ["0", "1", "2", "3-4", "5-7", "8-14", "15+"]
            t = t.reindex([o for o in orden if o in t.index])
        nombres = [etiquetas.get(i, i) if etiquetas else str(i) for i in t.index]
        x = np.arange(len(t))
        ax.vlines(x, t["p25"], t["p75"], color=comun.RAMPA_AZUL[2], linewidth=6)
        ax.plot(x, t["mediana"], "o", color=comun.AZUL, markersize=8)
        ax.set_xticks(x, nombres, rotation=30 if col == "desenlace" else 0, ha="right"
                      if col == "desenlace" else "center")
        ax.set_title(titulo)
        ax.set_yscale("log")
        comun.formato_eje(ax, "y")
        ax.grid(axis="x", visible=False)
    axes[0].set_ylabel("VAL_TOT (R$, log): mediana y P25-P75")
    comun.guardar_figura(fig, "desc_costo_factores")


def figura_costo_uf(t_uf: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    t = t_uf[t_uf["internaciones"] >= 30].sort_values("costo_mediano")
    fig, ax = plt.subplots(figsize=(7, 6.5))
    y = np.arange(len(t))
    ax.hlines(y, t["p25"], t["p75"], color=comun.RAMPA_AZUL[2], linewidth=5)
    ax.plot(t["costo_mediano"], y, "o", color=comun.AZUL)
    ax.set_yticks(y, t["categoria"].astype(str))
    ax.set_title("Costo por estado del hospital: mediana y P25-P75")
    ax.set_xlabel("VAL_TOT (R$)")
    comun.formato_eje(ax, "x")
    ax.grid(axis="y", visible=False)
    comun.guardar_figura(fig, "desc_costo_uf")


def figura_hospitales(h: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(7.5, 4.2))
    ax.scatter(h["internaciones"], h["costo_mediano"], s=18, color=comun.AZUL, alpha=0.7,
               edgecolor="white", linewidth=0.5)
    ax.set_xscale("log")
    ax.set_title("Cada punto es un hospital: volumen y costo mediano")
    ax.set_xlabel("Internaciones por obesidad en 2024 y 2025 (escala log)")
    ax.set_ylabel("Costo mediano (R$)")
    comun.formato_eje(ax, "x")
    comun.formato_eje(ax, "y")
    comun.guardar_figura(fig, "desc_hospitales")


def figura_edad_sexo(base: pd.DataFrame) -> None:
    import matplotlib.pyplot as plt
    fig, ax = plt.subplots(figsize=(7.5, 3.8))
    bins = np.arange(0, 91, 5)
    for sexo, color in (("Feminino", comun.AZUL), ("Masculino", comun.NARANJA)):
        edades = base.loc[base["sexo"] == sexo, "edad"].dropna()
        if len(edades):
            ax.hist(edades, bins=bins, histtype="step", linewidth=2, color=color,
                    label=f"{sexo} ({comun.numero(len(edades))})")
    ax.set_title("Edad de los pacientes por sexo")
    ax.set_xlabel("Edad (años)")
    ax.set_ylabel("Internaciones")
    ax.legend()
    comun.guardar_figura(fig, "desc_edad_sexo")


# -- programa principal

def main() -> None:
    config.crear_carpetas()
    comun.estilo()
    base = pd.read_parquet(config.PROCESADOS / "base_analitica.parquet")

    anios = base.groupby("anio_inter")["VAL_TOT"].apply(_resumen_costo).unstack()
    anios.reset_index().to_csv(config.TABLAS / "desc_anio.csv", index=False)

    t_uf = por_grupo(base, "uf_hosp")
    por_grupo(base, "region_hosp").to_csv(config.TABLAS / "desc_region.csv", index=False)
    tasa_por_uf(base).to_csv(config.TABLAS / "desc_tasa_uf.csv", index=False)

    resumen_valtot(base["VAL_TOT"], base["extremo_alto"]).to_csv(config.TABLAS / "desc_valtot.csv", index=False)

    orden_edad = ["<18", "18-29", "30-39", "40-49", "50-59", "60-69", "70+", "Sin información"]
    perfiles = pd.concat([
        por_grupo(base, "sexo"), por_grupo(base, "grupo_edad", orden_edad),
        por_grupo(base, "raza_cor"), por_grupo(base, "car_int"), por_grupo(base, "espec"),
    ])
    perfiles.to_csv(config.TABLAS / "desc_perfil.csv", index=False)

    base["uso_uti_txt"] = base["uso_uti"].map({0: "No usó UCI", 1: "Usó UCI"})
    orden_estancia = ["0", "1", "2", "3-4", "5-7", "8-14", "15+", "Sin información"]
    factores = pd.concat([
        por_grupo(base, "grupo_proc"), por_grupo(base, "faec_tp"),
        por_grupo(base, "uso_uti_txt"), por_grupo(base, "tipo_uti"),
        por_grupo(base, "grupo_estancia", orden_estancia), por_grupo(base, "desenlace"),
        por_grupo(base, "proc_rea").head(15), por_grupo(base, "dx_sub"),
        por_grupo(base, "nat_jur_grupo"), por_grupo(base, "financ"),
    ])
    factores.to_csv(config.TABLAS / "desc_factores.csv", index=False)

    h, resumen_h = hospitales(base)
    resumen_h.to_csv(config.TABLAS / "desc_hospitales_resumen.csv", index=False)

    figura_mensual(base)
    figura_uf(t_uf)
    figura_distribucion(base["VAL_TOT"])
    figura_factores(base)
    figura_costo_uf(t_uf)
    figura_hospitales(h)
    figura_edad_sexo(base)
    print(f"Descriptivo listo: {len(base):,} internaciones")


if __name__ == "__main__":
    main()
