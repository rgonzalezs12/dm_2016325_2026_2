"""descriptivo.py - Análisis descriptivo de la población de estudio (sección 4.4): tablas y figuras.
Uso: python descriptivo.py   (el documento .qmd también importa estas funciones)"""
from __future__ import annotations

import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd

import config

plt.rcParams.update({"figure.dpi": 110, "axes.spines.top": False, "axes.spines.right": False, "font.size": 10})
AZUL, NARANJA = "#0072B2", "#D55E00"


def resumen_valor(y: pd.Series) -> pd.DataFrame:
    y = y.dropna()
    return pd.DataFrame({"medida": ["n", "Media", "Mediana", "Desv. estándar", "Coef. de variación", "Asimetría", "Curtosis",
                                    "Mínimo", "P5", "P25", "P75", "P95", "P99", "Máximo"],
                         "valor": [len(y), y.mean(), y.median(), y.std(), y.std() / y.mean(), y.skew(), y.kurt(), y.min(),
                                   *y.quantile([.05, .25, .75, .95, .99]).tolist(), y.max()]}).set_index("medida").T.iloc[0].to_frame("VAL_TOT (R$)")


def conteo(d: pd.DataFrame, col: str, orden=None) -> pd.DataFrame:
    t = d.groupby(col, dropna=False, observed=True).agg(internaciones=("VAL_TOT", "size"), costo_mediano=("VAL_TOT", "median"),
                                                        costo_medio=("VAL_TOT", "mean"), costo_total=("VAL_TOT", "sum")).reset_index()
    t["pct"] = 100 * t.internaciones / t.internaciones.sum()
    return t.sort_values("internaciones", ascending=False) if orden is None else t.set_index(col).reindex(orden).reset_index()


def faltantes(d: pd.DataFrame, cols: list[str]) -> pd.DataFrame:
    cols = [c for c in cols if c in d.columns]
    return (100 * d[cols].isna().mean()).round(2).sort_values(ascending=False).rename("pct_faltante").reset_index().rename(columns={"index": "variable"})


def tabla_completitud(m: pd.DataFrame) -> pd.DataFrame:
    """Internaciones de la enfermedad por UF (filas) y mes de competencia (columnas) a partir del manifiesto de descarga."""
    m = m.assign(periodo=m.anio.astype(str) + "-" + m.mes.astype(int).astype(str).str.zfill(2))
    return m.pivot_table(index="uf", columns="periodo", values="filas_enfermedad", aggfunc="sum")


def fig_serie_mensual(d, ruta):
    t = d.groupby("t_competencia").size()
    etiquetas = [f"{config.ANIOS[0] + (i - 1) // 12}-{(i - 1) % 12 + 1:02d}" for i in t.index]
    fig, ax = plt.subplots(figsize=(9, 3.4))
    ax.bar(range(len(t)), t.values, color=AZUL)
    ax.set_xticks(range(len(t)))
    ax.set_xticklabels(etiquetas, rotation=70, fontsize=7)
    ax.set_ylabel("Internaciones")
    ax.set_title("Internaciones por mes de competencia")
    fig.tight_layout(); fig.savefig(ruta); plt.close(fig)


def fig_distribucion_costo(d, ruta):
    y = d["VAL_TOT"]
    fig, ax = plt.subplots(1, 2, figsize=(10, 3.6))
    ax[0].hist(y.clip(upper=y.quantile(.99)), bins=60, color=AZUL)
    ax[0].set(title="VAL_TOT (recortado en P99)", xlabel="R$", ylabel="Internaciones")
    ax[1].hist(np.log10(y[y > 0]), bins=60, color=NARANJA)
    ax[1].set(title="log10(VAL_TOT)", xlabel="log10 R$")
    fig.tight_layout(); fig.savefig(ruta); plt.close(fig)


def fig_costo_por(d, col, ruta, titulo, orden=None, rotar=0):
    t = d.groupby(col, observed=True)["VAL_TOT"].agg(["median", "size"]).query("size >= 30")
    t = t.reindex([o for o in orden if o in t.index]) if orden else t.sort_values("median")
    fig, ax = plt.subplots(figsize=(8, 3.6))
    ax.bar(range(len(t)), t["median"], color=AZUL)
    ax.set_xticks(range(len(t)))
    ax.set_xticklabels(t.index.astype(str), rotation=rotar or 45, ha="right", fontsize=8)
    ax.set(ylabel="Costo mediano (R$)", title=titulo)
    fig.tight_layout(); fig.savefig(ruta); plt.close(fig)


def fig_dispersion(d, x, ruta, titulo, xlabel):
    s = d.sample(min(len(d), 40000), random_state=config.SEMILLA)
    fig, ax = plt.subplots(figsize=(7, 4))
    ax.scatter(s[x], s["VAL_TOT"], s=4, alpha=.25, color=AZUL)
    ax.set(xlabel=xlabel, ylabel="VAL_TOT (R$)", yscale="log", title=titulo)
    fig.tight_layout(); fig.savefig(ruta); plt.close(fig)


def generar_figuras(d: pd.DataFrame) -> None:
    config.DIR_FIGURAS.mkdir(parents=True, exist_ok=True)
    f = config.DIR_FIGURAS
    fig_serie_mensual(d, f / "desc_serie_mensual.png")
    fig_distribucion_costo(d, f / "desc_distribucion_costo.png")
    fig_costo_por(d, "uf", f / "desc_costo_uf.png", "Costo mediano por estado")
    fig_costo_por(d, "region", f / "desc_costo_region.png", "Costo mediano por región")
    fig_costo_por(d, "usa_uti", f / "desc_costo_uti.png", "Costo mediano según uso de UCI (0 = no, 1 = sí)", rotar=0)
    fig_costo_por(d, "desenlace", f / "desc_costo_desenlace.png", "Costo mediano según desenlace")
    fig_dispersion(d, "dias_perm_corregido", f / "desc_costo_dias.png", "Costo vs días de permanencia", "Días de permanencia")


def main() -> None:
    d = pd.read_parquet(config.DATASET_LIMPIO)
    d = d[d.analizable]
    config.DIR_TABLAS.mkdir(parents=True, exist_ok=True)
    resumen_valor(d["VAL_TOT"]).to_csv(config.DIR_TABLAS / "desc_resumen_costo.csv")
    for col in ("uf", "region", "sexo", "grupo_edad", "raza_color", "caracter_internacion", "especialidad_cama", "desenlace",
                "usa_uti", "cap_dx_secundario", "dx_princ_4", "mes_competencia", "anio_competencia"):
        if col in d:
            conteo(d, col).to_csv(config.DIR_TABLAS / f"desc_{col}.csv", index=False)
    conteo(d, "CNES").head(30).to_csv(config.DIR_TABLAS / "desc_hospitales_top30.csv", index=False)
    faltantes(d, ["sexo", "raza_color", "caracter_internacion", "especialidad_cama", "edad_anios", "fuera_municipio_residencia",
                  "PROC_REA", "CNES", "cap_dx_secundario"]).to_csv(config.DIR_TABLAS / "desc_faltantes.csv", index=False)
    generar_figuras(d)
    print("Tablas y figuras descriptivas en", config.DIR_SALIDAS)


if __name__ == "__main__":
    main()
