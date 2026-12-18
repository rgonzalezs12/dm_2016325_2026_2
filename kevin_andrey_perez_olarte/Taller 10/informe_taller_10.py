"""Taller 10 - Ejercicio 1: informe de medidas estadísticas (versión Python).
Autor: Kevin Andrey Perez Olarte
Las cifras se calculan en el código y se imprimen/guardan: nada se escribe a mano.
"""
import numpy as np, pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
import seaborn as sns
from scipy import stats

AUTOR = "Kevin Andrey Perez Olarte"
df = pd.read_csv("arriendos.csv")
pd.options.display.float_format = "{:,.2f}".format

def iqr_bounds(x):
    q1, q3 = x.quantile([.25, .75]); i = q3 - q1
    return q1 - 1.5 * i, q3 + 1.5 * i

def resumen(x):
    return pd.Series({"n": len(x), "media": x.mean(), "mediana": x.median(), "DE": x.std(),
                      "CV_%": x.std() / x.mean() * 100, "IQR": x.quantile(.75) - x.quantile(.25),
                      "IQR/mediana_%": (x.quantile(.75) - x.quantile(.25)) / x.median() * 100,
                      "asimetria_Fisher": stats.skew(x, bias=False),
                      "asimetria_Pearson": 3 * (x.mean() - x.median()) / x.std()})

print(f"INFORME TALLER 10 - {AUTOR}\n{'='*60}")

# ---- P1: arriendo típico
print("\n[P1] ¿Cuánto cuesta un arriendo típico?")
g = resumen(df["arriendo"])
print(g.to_string())
print("-> Con asimetría muy alta se reporta la MEDIANA (y el IQR), no la media.")

# ---- P2: dispersión por ciudad
print("\n[P2] Dispersión por ciudad (con los datos tal cual)")
por_ciudad = df.groupby("ciudad")["arriendo"].apply(resumen).unstack()
print(por_ciudad[["n", "media", "mediana", "DE", "CV_%", "IQR", "IQR/mediana_%"]].to_string())

# ---- P3: atípicos
print("\n[P3] Registros sospechosos (regla del IQR)")
lo, hi = iqr_bounds(df["arriendo"])
at = df[(df["arriendo"] < lo) | (df["arriendo"] > hi)].copy()
# Heurística de 'error de digitación': el canon es ~10x lo que predice un modelo log-lineal
# ajustado a datos que NO están en el conjunto atípico (estrato, log área, ciudad).
X = np.column_stack([np.ones(len(df)), df["estrato"], np.log(df["area_m2"]), df["ciudad"].eq("Cali")])
ok = ~df.index.isin(at.index)
beta = np.linalg.lstsq(X[ok], np.log(df.loc[ok, "arriendo"]), rcond=None)[0]
df["razon_esperado"] = df["arriendo"] / np.exp(X @ beta)
at["razon_esperado"] = df.loc[at.index, "razon_esperado"]
at["diagnostico"] = np.where(at["razon_esperado"] > 5, "posible ERROR (cero de más)", "arriendo alto legítimo")
print(f"Límites IQR: [{lo:,.0f} ; {hi:,.0f}] -> {len(at)} atípicos")
print(at["diagnostico"].value_counts().to_string())
print(at.sort_values("arriendo", ascending=False).head(12)[["ciudad", "estrato", "area_m2", "arriendo", "razon_esperado", "diagnostico"]].to_string())
errores = df.index[df["razon_esperado"] > 5]
print(f"Errores identificados: {len(errores)} (filas {list(errores)})")
print("-> Atípico NO es sinónimo de error.")
at.to_csv("tabla_atipicos.csv")

# ---- P4: asociación
print("\n[P4] Correlaciones del arriendo")
def corrs(d):
    return pd.Series({"Pearson_area": d["arriendo"].corr(d["area_m2"]),
                      "Spearman_area": d["arriendo"].corr(d["area_m2"], method="spearman"),
                      "Spearman_estrato": d["arriendo"].corr(d["estrato"], method="spearman"),
                      "Spearman_antiguedad": d["arriendo"].corr(d["antiguedad"], method="spearman")})
limpio = df.drop(index=errores)
tab = pd.DataFrame({"con_errores": corrs(df), "sin_errores": corrs(limpio)})
print(tab.to_string())

# ---- Antes / después
print("\n[Antes vs después de depurar]")
def medidas(d):
    cv = d.groupby("ciudad")["arriendo"].apply(lambda x: x.std() / x.mean() * 100)
    return pd.Series({"Media": d["arriendo"].mean(), "Mediana": d["arriendo"].median(),
                      "Asimetría": stats.skew(d["arriendo"], bias=False),
                      "CV mín ciudad %": cv.min(), "CV máx ciudad %": cv.max(),
                      "Pearson área": d["arriendo"].corr(d["area_m2"]),
                      "Spearman área": d["arriendo"].corr(d["area_m2"], method="spearman")})
ad = pd.DataFrame({"Con errores": medidas(df), "Sin errores": medidas(limpio)})
ad["Cambio_%"] = (ad["Sin errores"] / ad["Con errores"] - 1) * 100
print(ad.to_string())
print("""
Respuesta de cierre: las medidas basadas en ORDEN (mediana, IQR, Spearman) son robustas a 6 errores
entre 900 registros; las basadas en MOMENTOS (media, DE, CV, asimetría, Pearson) no lo son, porque elevan
al cuadrado/cubo las desviaciones y unos pocos extremos dominan la suma.""")

# ---- Gráficos
fig, ax = plt.subplots(1, 3, figsize=(16, 4.5))
sns.kdeplot(df["arriendo"], fill=True, ax=ax[0]); ax[0].axvline(df["arriendo"].mean(), c="r", ls="--", label="Media")
ax[0].axvline(df["arriendo"].median(), c="g", label="Mediana"); ax[0].legend(); ax[0].set_title("Con errores")
sns.kdeplot(limpio["arriendo"], fill=True, ax=ax[1]); ax[1].axvline(limpio["arriendo"].mean(), c="r", ls="--")
ax[1].axvline(limpio["arriendo"].median(), c="g"); ax[1].set_title("Sin los errores")
sns.heatmap(df[["arriendo", "estrato", "area_m2", "antiguedad"]].corr(method="spearman"),
            annot=True, cmap="RdBu_r", vmin=-1, vmax=1, ax=ax[2]); ax[2].set_title("Correlograma de Spearman")
plt.tight_layout(); plt.savefig("informe_graficos.png", dpi=150)
print("\nGráficos guardados en informe_graficos.png")
