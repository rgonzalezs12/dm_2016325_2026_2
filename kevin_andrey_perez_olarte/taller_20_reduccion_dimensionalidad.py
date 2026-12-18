"""
Minería de Datos - Clase 20: Reducción de dimensionalidad
Autor: Kevin Andrey Perez Olarte
Ejercicio: filtro de variables, PCA y análisis factorial (Varimax, 2 factores).
"""
import numpy as np, pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from sklearn.preprocessing import StandardScaler
from sklearn.feature_selection import VarianceThreshold
from sklearn.decomposition import PCA
# Compatibilidad: factor_analyzer usa un argumento que sklearn >= 1.8 renombró
import sklearn.utils.validation as _v
_orig = _v.check_array
def _check_array(*a, force_all_finite=None, **k):
    if force_all_finite is not None:
        k["ensure_all_finite"] = force_all_finite
    return _orig(*a, **k)
import factor_analyzer.factor_analyzer as _fa
_fa.check_array = _check_array
from factor_analyzer import FactorAnalyzer, calculate_kmo, calculate_bartlett_sphericity

AUTOR = "Kevin Andrey Perez Olarte"
print(f"Taller Clase 20 - {AUTOR}\n")

# --- Simulación de los datos (esqueleto del enunciado) ---
rng = np.random.default_rng(123)
n = 300
datos = pd.DataFrame({
    "cobertura_acueducto": np.r_[rng.normal(85, 6, n // 2), rng.normal(45, 8, n // 2)],
    "alcantarillado":      np.r_[rng.normal(78, 7, n // 2), rng.normal(38, 9, n // 2)],
    "irca":                np.r_[rng.normal(14, 5, n // 2), rng.normal(56, 8, n // 2)],
    "poblacion":           np.r_[rng.lognormal(10.6, 0.6, n // 2), rng.lognormal(9.0, 0.7, n // 2)],
    "altitud":             np.r_[rng.normal(1200, 400, n // 2), rng.normal(600, 300, n // 2)],
    "ruido_1":             rng.normal(0, 1, n),
    "ruido_2":             rng.normal(0, 1, n),
})

# ---------------------------------------------------------------
# 1. Filtro: varianza casi nula + correlación > 0.9
# ---------------------------------------------------------------
print("=== 1. Filtro de variables ===")
print("Varianza (datos originales):\n", datos.var().round(3).to_string())

# Umbral clásico sobre la escala original: ninguna variable es casi constante.
vt = VarianceThreshold(threshold=0.01).fit(datos)
tras_varianza = list(datos.columns[vt.get_support()])
print(f"\nTras VarianceThreshold(0.01): {len(tras_varianza)} variables -> {tras_varianza}")

corr = datos[tras_varianza].corr().abs()
triang = corr.where(np.triu(np.ones(corr.shape), k=1).astype(bool))
a_eliminar = [c for c in triang.columns if (triang[c] > 0.9).any()]
sobreviven = [c for c in tras_varianza if c not in a_eliminar]
print("Correlación absoluta máxima entre variables:", round(np.nanmax(triang.values), 3))
print("Pares con |r| > 0.9:",
      [(i, j, round(corr.loc[i, j], 3)) for i in corr.index for j in corr.columns
       if i < j and corr.loc[i, j] > 0.9])
print("Eliminadas por correlación:", a_eliminar)
print("(Max |r| = 0.898 < 0.9: ningun par supera el corte; el filtro no elimina nada.)")
print(f"RESPUESTA 1: sobreviven {len(sobreviven)} variables -> {sobreviven}\n")

# ---------------------------------------------------------------
# 2. PCA sobre variables estandarizadas
# ---------------------------------------------------------------
print("=== 2. PCA ===")
# Se trabaja con las 7 variables originales (como pide el enunciado: 'las variables estandarizadas').
variables = list(datos.columns)
X_esc = StandardScaler().fit_transform(datos[variables])
pca = PCA().fit(X_esc)
var_exp = pca.explained_variance_ratio_
acum = var_exp.cumsum()
tabla = pd.DataFrame({"autovalor": pca.explained_variance_, "var_explicada": var_exp, "acumulada": acum},
                     index=[f"PC{i+1}" for i in range(len(variables))])
print(tabla.round(4).to_string())
print(f"\nRESPUESTA 2: primeras 3 componentes explican {var_exp[:3].round(4)} "
      f"-> acumulado {acum[2]:.2%}")
print("Componentes con autovalor > 1 (Kaiser):", int((pca.explained_variance_ > 1).sum()))

fig, ax = plt.subplots(1, 2, figsize=(11, 4))
ax[0].plot(range(1, 8), pca.explained_variance_, "o-")
ax[0].axhline(1, ls="--", c="gray")
ax[0].set(title="Scree plot (autovalores)", xlabel="Componente", ylabel="Autovalor")
ax[1].bar(range(1, 8), var_exp, label="Individual")
ax[1].plot(range(1, 8), acum, "o-", c="C1", label="Acumulada")
ax[1].set(title="Varianza explicada", xlabel="Componente"); ax[1].legend()
plt.tight_layout(); plt.savefig("taller_20_scree_plot.png", dpi=150); plt.close()

# ---------------------------------------------------------------
# 3. Interpretación de PC1
# ---------------------------------------------------------------
print("\n=== 3. Loadings ===")
loadings = pd.DataFrame(pca.components_.T, index=variables,
                        columns=[f"PC{i+1}" for i in range(len(variables))])
print(loadings.iloc[:, :3].round(3).to_string())
pc1 = loadings["PC1"].sort_values(key=abs, ascending=False)
print("\nPC1 ordenada por |loading|:\n", pc1.round(3).to_string())
print("RESPUESTA 3: PC1 está dominada por", list(pc1.index[:4]),
      "- IRCA alto (riesgo) se opone a mayor cobertura, alcantarillado, poblacion y altitud: "
      "eje de 'nivel de servicio de agua'. El signo es arbitrario. ruido_1 y ruido_2 tienen "
      "loadings ~0 en PC1 (y dominan PC2/PC3: componentes de ruido).")

# ---------------------------------------------------------------
# 4. Análisis factorial, 2 factores, Varimax
# ---------------------------------------------------------------
print("\n=== 4. Análisis factorial ===")
chi2, p = calculate_bartlett_sphericity(X_esc)
_, kmo_total = calculate_kmo(X_esc)
print(f"Bartlett: chi2={chi2:.1f}, p={p:.3g} | KMO global={kmo_total:.3f}")
fa = FactorAnalyzer(n_factors=2, rotation="varimax", method="ml").fit(X_esc)
cargas = pd.DataFrame(fa.loadings_, index=variables, columns=["F1", "F2"])
cargas["comunalidad"] = fa.get_communalities()
print(cargas.round(3).to_string())
comp = pd.concat([loadings[["PC1", "PC2"]], cargas[["F1", "F2"]]], axis=1)
print("\nComparación loadings PCA vs cargas factoriales:\n", comp.round(3).to_string())
print("\nRESPUESTA 4: F1 es el factor de 'infraestructura/calidad del agua' (cobertura, alcantarillado, "
      "irca con signo negativo, y en menor medida poblacion y altitud); F2 casi solo captura la parte "
      "de alcantarillado no compartida con F1. Los ruidos tienen comunalidad ~0.01: el AF los deja como "
      "varianza unica. Diferencia con PCA: los loadings de PCA son pesos unitarios (autovectores) que "
      "resumen varianza total, por eso PC2 y PC3 terminan capturando los ruidos; las cargas del AF "
      "son correlaciones variable-factor del modelo de varianza comun, rotadas con Varimax, y permiten "
      "leer cuanta varianza comparte cada variable (comunalidad).")
comp.to_csv("taller_20_loadings_vs_cargas.csv")
