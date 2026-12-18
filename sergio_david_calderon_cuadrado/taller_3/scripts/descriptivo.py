"""
descriptivo.py
--------------
Funciones del análisis descriptivo de la población de estudio (toda la base de
internaciones: describir la población no entrena nada, así que no hay fuga).

Las funciones de tablas devuelven DataFrames; las de gráficos dibujan con matplotlib
y llaman plt.show() para que el .qmd los muestre.
"""

import matplotlib.pyplot as plt
from matplotlib.colors import LinearSegmentedColormap
from matplotlib.patches import Patch
import numpy as np
import pandas as pd
from scipy import stats

AZUL, GRIS, NARANJA, AZUL_CLARO = "#257de0", "#666666", "#f47230", "#cce3fd"


def estilo():
    """Estilo común de los gráficos: una sola serie en azul, ejes y rejilla discretos."""
    plt.rcParams.update({
        "figure.figsize": (7, 3.5), "font.size": 10,
        "axes.spines.top": False, "axes.spines.right": False, "axes.edgecolor": "#bbbbbb",
        "axes.labelcolor": GRIS, "xtick.color": GRIS, "ytick.color": GRIS,
        "axes.titlelocation": "left", "axes.grid": True, "axes.axisbelow": True,
        "grid.color": "#e6e6e6", "grid.linewidth": 0.8,
    })


# ---------------------------------------------------------------------------
# Tablas genéricas
# ---------------------------------------------------------------------------
def frecuencia(base, var):
    """Número y porcentaje de internaciones por categoría."""
    t = base[var].value_counts(dropna=False).to_frame("n")
    t["%"] = (100 * t["n"] / t["n"].sum()).round(1)
    return t


def perfil(base, variables):
    """Frecuencias de varias variables en una sola tabla."""
    t = pd.concat({v: frecuencia(base, v) for v in variables})
    t.index.names = ["variable", "categoría"]
    return t


def costo_por(base, var, min_n=1):
    """Costo por categoría; la mediana es la medida principal porque VAL_TOT es asimétrico."""
    t = base.groupby(var, observed=True)["VAL_TOT"].agg(
        n="size", media="mean", mediana="median", p75=lambda s: s.quantile(0.75), total="sum")
    t["% del costo total"] = 100 * t["total"] / t["total"].sum()
    t = t[t["n"] >= min_n].drop(columns="total")
    return t.sort_values("mediana", ascending=False).round(1)


def costo_por_varias(base, variables):
    t = pd.concat({v: costo_por(base, v) for v in variables})
    t.index.names = ["variable", "categoría"]
    return t


def barras(serie, titulo, etiqueta_x):
    """Barras horizontales de una sola serie."""
    fig, ax = plt.subplots(figsize=(7, max(2.5, 0.28 * len(serie) + 1)))
    ax.barh(serie.index.astype(str), serie.values, color=AZUL, height=0.7)
    ax.invert_yaxis()
    ax.grid(axis="y", visible=False)
    ax.set_title(titulo)
    ax.set_xlabel(etiqueta_x)
    plt.tight_layout()
    plt.show()


def histograma(valores, titulo, etiqueta_x, bins=50, etiqueta_y="Internaciones"):
    fig, ax = plt.subplots()
    ax.hist(valores, bins=bins, color=AZUL, edgecolor="white", linewidth=0.5)
    ax.set_title(titulo)
    ax.set_xlabel(etiqueta_x)
    ax.set_ylabel(etiqueta_y)
    plt.tight_layout()
    plt.show()


# ---------------------------------------------------------------------------
# Conteos
# ---------------------------------------------------------------------------
def grafico_por_mes(base):
    """Internaciones por mes de ingreso (2024-2025; los meses sin casos quedan en 0)."""
    por_mes = base.groupby(base["DT_INTER"].dt.to_period("M")).size()
    por_mes = por_mes.reindex(pd.period_range("2024-01", "2025-12", freq="M"), fill_value=0)
    fig, ax = plt.subplots()
    ax.plot(por_mes.index.to_timestamp(), por_mes.values, color=AZUL, linewidth=2, marker="o", markersize=4)
    ax.set_ylim(bottom=0)
    ax.set_title("Internaciones F10-F19 por mes de ingreso")
    ax.set_ylabel("Internaciones")
    plt.tight_layout()
    plt.show()


# ---------------------------------------------------------------------------
# Distribución del costo
# ---------------------------------------------------------------------------
def resumen_costo(y):
    """Tendencia central, dispersión, forma y extremos (regla Q3 + 3·IQR)."""
    q1, q3 = y.quantile([0.25, 0.75])
    umbral = q3 + 3 * (q3 - q1)
    extremo = y > umbral
    return pd.Series({
        "n": len(y), "media": y.mean(), "mediana": y.median(), "desviación estándar": y.std(),
        "coeficiente de variación": y.std() / y.mean(),
        "mínimo": y.min(), "p1": y.quantile(0.01), "p25": q1, "p75": q3,
        "p95": y.quantile(0.95), "p99": y.quantile(0.99), "máximo": y.max(),
        "asimetría": y.skew(), "curtosis": y.kurt(),
        "umbral de extremo (Q3 + 3·IQR)": umbral, "internaciones extremas": extremo.sum(),
        "% de internaciones extremas": 100 * extremo.mean(),
        "% del costo total en extremas": 100 * y[extremo].sum() / y.sum(),
    }).round(2).to_frame("VAL_TOT (R$)")


def histograma_costo(y):
    """Histograma en escala original y logarítmica."""
    fig, (ax1, ax2) = plt.subplots(1, 2, figsize=(9, 3.5))
    ax1.hist(y, bins=60, color=AZUL, edgecolor="white", linewidth=0.5)
    ax1.set_title("Escala original")
    ax1.set_xlabel("VAL_TOT (R$)")
    ax1.set_ylabel("Internaciones")
    ax2.hist(np.log10(y), bins=60, color=AZUL, edgecolor="white", linewidth=0.5)
    ax2.set_title("Escala log10")
    ax2.set_xlabel("log10(VAL_TOT)")
    plt.tight_layout()
    plt.show()


def normal_vs_lognormal(y):
    """Densidades normal y log-normal ajustadas, y gráficos Q-Q de y y de log(y)."""
    ly = np.log(y)
    mu, sigma, mu_l, sigma_l = y.mean(), y.std(), ly.mean(), ly.std()
    fig, axs = plt.subplots(2, 2, figsize=(9, 6.5))

    xs = np.linspace(y.min(), y.quantile(0.995), 400)
    axs[0, 0].hist(y[y <= y.quantile(0.995)], bins=60, density=True, color=AZUL_CLARO, edgecolor="white")
    axs[0, 0].plot(xs, stats.norm.pdf(xs, mu, sigma), color=NARANJA, linewidth=2, label="Normal")
    axs[0, 0].plot(xs, stats.lognorm.pdf(xs, s=sigma_l, scale=np.exp(mu_l)), color=AZUL, linewidth=2,
                   label="Log-normal")
    axs[0, 0].set_title("Costo con las dos densidades ajustadas")
    axs[0, 0].set_xlabel("VAL_TOT (R$), hasta el p99,5")
    axs[0, 0].legend(frameon=False)

    xl = np.linspace(ly.min(), ly.max(), 400)
    axs[0, 1].hist(ly, bins=60, density=True, color=AZUL_CLARO, edgecolor="white")
    axs[0, 1].plot(xl, stats.norm.pdf(xl, mu_l, sigma_l), color=AZUL, linewidth=2)
    axs[0, 1].set_title("log(costo) con la normal ajustada")
    axs[0, 1].set_xlabel("log(VAL_TOT)")

    for ax, datos, titulo in [(axs[1, 0], y, "Q-Q normal del costo"),
                              (axs[1, 1], ly, "Q-Q normal de log(costo)")]:
        muestra = datos.sample(min(len(datos), 5000), random_state=1)
        (teo, obs), (pend, inter, _) = stats.probplot(muestra)
        ax.scatter(teo, obs, s=8, color=AZUL, alpha=0.5)
        ax.plot(teo, pend * teo + inter, color=GRIS, linewidth=1.5)
        ax.set_title(titulo)
        ax.set_xlabel("Cuantiles teóricos")
        ax.set_ylabel("Cuantiles observados")
    plt.tight_layout()
    plt.show()


def forma_distribucion(y):
    ly = np.log(y)
    return pd.DataFrame({
        "asimetría": [y.skew(), ly.skew()],
        "curtosis (exceso)": [y.kurt(), ly.kurt()],
        "media / mediana": [y.mean() / y.median(), np.exp(ly.mean()) / np.exp(ly.median())],
    }, index=["VAL_TOT", "log(VAL_TOT)"]).round(3)


# ---------------------------------------------------------------------------
# Costo según características
# ---------------------------------------------------------------------------
def costo_hospitales(base, min_n=30):
    """Distribución del costo mediano entre hospitales con al menos min_n internaciones."""
    hosp = costo_por(base, "CNES", min_n=min_n)
    if len(hosp):
        histograma(hosp["mediana"], f"Costo mediano por hospital (hospitales con ≥ {min_n} internaciones)",
                   "Mediana de VAL_TOT del hospital (R$)", bins=40, etiqueta_y="Hospitales")
    return hosp


def costo_por_dias(base):
    """Costo mediano por tramos de días de permanencia y correlación de Spearman."""
    tramo = pd.cut(base["DIAS_PERM"], [-1, 0, 3, 7, 14, 30, 60, 90, np.inf],
                   labels=["0", "1-3", "4-7", "8-14", "15-30", "31-60", "61-90", "más de 90"])
    t = costo_por(base.assign(TRAMO_DIAS=tramo), "TRAMO_DIAS").sort_index()
    barras(t["mediana"], "Costo mediano según días de permanencia", "Mediana de VAL_TOT (R$)")
    rho = base[["DIAS_PERM", "VAL_TOT"]].corr(method="spearman").iloc[0, 1]
    return t, rho


# ---------------------------------------------------------------------------
# Faltantes
# ---------------------------------------------------------------------------
def faltantes(base):
    """Faltantes explícitos (NaN) y codificados como categoría ('Sin información', 'Otra/Otro')."""
    explicitos = base.isna().mean().mul(100).round(2)
    explicitos = explicitos[explicitos > 0].sort_values(ascending=False).to_frame("% faltante (NaN)")
    codificados = pd.Series({v: 100 * base[v].isin(["Sin información", "Otra", "Otro"]).mean()
                             for v in ["SEXO", "RACA_COR", "ESPEC", "CAR_INT", "DESENLACE"]
                             if v in base.columns}, name="% 'Sin información' / 'Otra'").round(2)
    return explicitos, codificados


# ---------------------------------------------------------------------------
# Correlaciones y asociación (variables candidatas y proxies)
# ---------------------------------------------------------------------------
def mapa_calor_correlacion(datos, columnas, metodo="spearman"):
    """
    Mapa de calor de la correlación entre las columnas indicadas (las constantes se omiten).
    Se ordenan por su correlación absoluta con VAL_TOT. Paleta divergente: azul = positiva,
    naranja = negativa, gris claro = cero.
    """
    cols = [c for c in columnas if c in datos.columns and datos[c].nunique() > 1]
    corr = datos[cols].corr(method=metodo)
    orden = corr["VAL_TOT"].abs().sort_values(ascending=False).index
    corr = corr.loc[orden, orden]

    paleta = LinearSegmentedColormap.from_list("div", [NARANJA, "#efefef", AZUL])
    lado = 0.6 * len(cols) + 2.2
    fig, ax = plt.subplots(figsize=(lado, lado * 0.85))
    im = ax.imshow(corr.values, cmap=paleta, vmin=-1, vmax=1)
    ax.set_xticks(range(len(cols)), corr.columns, rotation=45, ha="right")
    ax.set_yticks(range(len(cols)), corr.index)
    ax.grid(False)
    for spine in ax.spines.values():
        spine.set_visible(False)
    for i in range(len(cols)):
        for j in range(len(cols)):
            v = corr.values[i, j]
            ax.text(j, i, f"{v:.2f}", ha="center", va="center", fontsize=7.5,
                    color="white" if abs(v) > 0.65 else "#191919")
    fig.colorbar(im, ax=ax, shrink=0.7, label=f"Correlación de {metodo.capitalize()}")
    ax.set_title("Correlación entre el costo y las variables candidatas a proxy")
    plt.tight_layout()
    plt.show()


def grafico_asociacion(tabla, n=25):
    """
    Barras horizontales de la asociación de cada variable con log(VAL_TOT) (salida de
    limpieza.asociacion), coloreadas según el momento en que se conoce la variable.
    """
    colores = {"ingreso": AZUL, "alta": NARANJA, "parte del costo": GRIS}
    t = tabla.head(n)
    fig, ax = plt.subplots(figsize=(7.5, 0.3 * len(t) + 1.6))
    ax.barh(t["variable"], t["η² / ρ²"], color=[colores[m] for m in t["se conoce"]], height=0.7)
    ax.invert_yaxis()
    ax.set_xlim(0, 1)
    ax.grid(axis="y", visible=False)
    ax.set_xlabel("Proporción de la varianza de log(VAL_TOT) asociada (η² / ρ²)")
    ax.set_title(f"Asociación con el costo: {len(t)} variables más asociadas")
    ax.legend(handles=[Patch(color=c, label=m) for m, c in colores.items()],
              title="Se conoce", frameon=False, loc="lower right")
    plt.tight_layout()
    plt.show()


def costo_por_anio(base, min_n=1000):
    """
    Costo por año de ingreso y comparación entre el primer y el último año con al menos `min_n`
    internaciones. Con muchas internaciones el valor p de Mann–Whitney es casi siempre ≈ 0,
    por eso se agrega la probabilidad de superioridad (0,5 = sin diferencia) y la diferencia
    relativa de medianas.
    """
    t = base.groupby("ANO_INTER")["VAL_TOT"].agg(
        n="size", media="mean", mediana="median", p75=lambda s: s.quantile(0.75)).round(1)
    anios = list(t.index[t["n"] >= min_n])
    a, b = anios[0], anios[-1]
    x = base.loc[base["ANO_INTER"] == a, "VAL_TOT"]
    y = base.loc[base["ANO_INTER"] == b, "VAL_TOT"]
    u, p = stats.mannwhitneyu(y, x)
    comparacion = pd.Series({
        "años comparados": f"{a} y {b}",
        f"diferencia de medianas ({b} frente a {a}, %)": round(100 * (y.median() / x.median() - 1), 1),
        f"probabilidad de que un costo de {b} supere a uno de {a}": round(u / (len(x) * len(y)), 3),
        "valor p (Mann–Whitney)": float(f"{p:.3g}"),
    }, name="valor")
    return t, comparacion
