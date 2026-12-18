"""03_descriptivo.py: análisis descriptivo de la población K35 (tablas CSV y figuras en salidas/)."""
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import numpy as np
import pandas as pd
from common import DATA, SALIDAS


def tabla_costo(df, by):
    g = df.groupby(by, observed=True)["y"]
    return pd.DataFrame({"n": g.size(), "costo_medio": g.mean().round(1), "mediana": g.median().round(1),
                         "costo_total": g.sum().round(0)}).sort_values("n", ascending=False)


def run(df):
    df = df.copy()
    df["anio"] = df["f_inter"].dt.year
    df["mes_inter"] = df["f_inter"].dt.month
    df["grupo_edad"] = pd.cut(df["edad"], [-0.1, 4, 14, 29, 44, 59, 74, 111],
                              labels=["0-4", "5-14", "15-29", "30-44", "45-59", "60-74", "75+"])
    df["uti_si"] = (df["uti_dias"] > 0).map({True: "con UCI", False: "sin UCI"})
    df["dias_grp"] = pd.cut(df["dias"], [-1, 1, 3, 7, 1000], labels=["0-1", "2-3", "4-7", "8+"])

    # conteos
    for c in ["anio", "mes_inter", "uf", "region"]:
        df[c].value_counts(dropna=False).sort_index().to_csv(SALIDAS / f"desc_n_{c}.csv", header=["n"])
    # costo
    y = df["y"]
    pd.Series({"n": len(y), "media": y.mean(), "mediana": y.median(), "desv_est": y.std(),
               "asimetria": y.skew(), "curtosis": y.kurt(), "min": y.min(), "p99": y.quantile(.99),
               "p999": y.quantile(.999), "max": y.max()}).to_csv(SALIDAS / "desc_val_tot.csv", header=["valor"])
    # distribuciones y costo por categoría
    for c in ["SEXO", "RACA_COR", "CAR_INT", "ESPEC", "grupo_edad", "uti_si", "dias_grp", "MORTE", "region", "uf"]:
        if c in df.columns:
            tabla_costo(df, c).to_csv(SALIDAS / f"desc_costo_{c}.csv")
    tabla_costo(df, "cnes").head(30).to_csv(SALIDAS / "desc_costo_hospital_top30.csv")
    # faltantes
    (df.isna().mean() * 100).round(2).sort_values(ascending=False).to_csv(SALIDAS / "desc_faltantes.csv", header=["pct"])

    # figuras
    fig, ax = plt.subplots(1, 2, figsize=(11, 4))
    ax[0].hist(y, bins=80); ax[0].set_title("VAL_TOT (R$)"); ax[0].set_yscale("log")
    ax[1].hist(np.log10(y), bins=80); ax[1].set_title("log10(VAL_TOT)")
    plt.tight_layout(); plt.savefig(SALIDAS / "fig_dist_val_tot.png", dpi=130); plt.close()
    df.boxplot(column="y", by="region", figsize=(7, 4), showfliers=False); plt.suptitle("")
    plt.title("Costo por región"); plt.ylabel("R$"); plt.tight_layout()
    plt.savefig(SALIDAS / "fig_costo_region.png", dpi=130); plt.close()
    df.boxplot(column="y", by="dias_grp", figsize=(7, 4), showfliers=False); plt.suptitle("")
    plt.title("Costo por días de permanencia"); plt.ylabel("R$"); plt.tight_layout()
    plt.savefig(SALIDAS / "fig_costo_dias.png", dpi=130); plt.close()
    df.groupby("grupo_edad", observed=True).size().plot.bar(figsize=(6, 3.5), title="Internaciones por grupo de edad")
    plt.tight_layout(); plt.savefig(SALIDAS / "fig_edad.png", dpi=130); plt.close()


if __name__ == "__main__":
    run(pd.read_parquet(DATA / "k35_model.parquet"))
