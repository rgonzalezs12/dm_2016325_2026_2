"""Taller 18b - Análisis no supervisado y K-means (Python).
Autor: Kevin Andrey Perez Olarte

Uso:   python taller_18b_kmeans.py heart.csv
       python taller_18b_kmeans.py adult.csv | mobile_data.csv | titanic.csv
(el script detecta la base por el nombre del archivo; ponga el CSV en la misma carpeta o pase la ruta).
"""
import sys, os
import numpy as np, pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from sklearn.preprocessing import StandardScaler
from sklearn.cluster import KMeans
from sklearn.metrics import silhouette_score

AUTOR = "Kevin Andrey Perez Olarte"
CONFIG = {   # nombre -> (variable a apartar, variables para agrupar)
    "heart":       ("target",      ["age", "trestbps", "chol", "thalach", "oldpeak"]),
    "adult":       ("income",      ["age", "education.num", "hours.per.week", "capital.gain"]),
    "mobile_data": ("price_range", ["ram", "battery_power", "px_height", "px_width", "int_memory"]),
    "titanic":     ("survived",    ["age", "fare", "pclass", "sibsp", "parch"]),
}
ruta = sys.argv[1] if len(sys.argv) > 1 else "heart.csv"
base = os.path.splitext(os.path.basename(ruta))[0].lower()
if base not in CONFIG:
    sys.exit(f"Base '{base}' no reconocida. Use una de: {list(CONFIG)}")
resp, vars_ = CONFIG[base]
SEED = 42
print(f"TALLER 18b - {AUTOR} | base: {base}\n{'='*60}")

df = pd.read_csv(ruta)
# nombres de columna: tolera mayúsculas / guiones bajos en lugar de puntos
norm = lambda c: c.strip().lower().replace("_", ".")
mapa = {norm(c): c for c in df.columns}
resp_col = mapa[norm(resp)]
cols = [mapa[norm(v)] for v in vars_]
print(f"Filas: {len(df)} | respuesta apartada: {resp_col} | variables: {cols}")

# ---------- Faltantes (titanic: age) ----------
falt = df[cols].isna().sum()
print("\nFaltantes por variable:\n", falt[falt > 0].to_string() if falt.any() else "ninguno")
if falt.any():
    # Imputación por la mediana (age es sesgada a la derecha); es simple y no elimina 20% de filas.
    # Alternativa: eliminar filas. Se justifica porque K-means no admite NA y la mediana es robusta.
    for c in falt[falt > 0].index:
        df[c] = df[c].fillna(df[c].median())
    print("-> Imputados con la MEDIANA (distribución sesgada; evita perder filas).")
# adult: capital.gain tiene muchos ceros y atípicos; se deja tal cual para que se vea el efecto.

X = df[cols].astype(float)
y = df[resp_col]

# ---------- 1. Escalado ----------
print("\n[1] Rangos sin escalar (por eso hay que escalar):")
print(X.describe().loc[["min", "max", "mean", "std"]].round(2).to_string())
print("Sin escalar, la variable de mayor rango (p. ej. ram, chol, fare o capital.gain) domina la distancia "
      "euclidiana y las demás casi no influyen en los grupos.")
Xs = StandardScaler().fit_transform(X)

# ---------- 2. Inercia y silueta K = 2..8 ----------
print("\n[2] Inercia y silueta")
rng = np.random.default_rng(SEED)
muestra = rng.choice(len(Xs), size=min(5000, len(Xs)), replace=False)   # adult: 32.561 filas -> muestra 5.000
filas = []
for k in range(2, 9):
    km = KMeans(k, n_init=25, random_state=SEED).fit(Xs)
    sil = silhouette_score(Xs[muestra], km.labels_[muestra])
    filas.append(dict(K=k, inercia=km.inertia_, silueta=sil))
ev = pd.DataFrame(filas)
print(ev.round(3).to_string(index=False))
fig, ax = plt.subplots(1, 2, figsize=(10, 4))
ax[0].plot(ev.K, ev.inercia, "o-"); ax[0].set(title="Codo (inercia)", xlabel="K")
ax[1].plot(ev.K, ev.silueta, "o-", c="C1"); ax[1].set(title="Silueta promedio", xlabel="K")
plt.tight_layout(); plt.savefig(f"{base}_codo_silueta.png", dpi=150); plt.close()
K = int(ev.loc[ev.silueta.idxmax(), "K"])
print(f"-> K elegido = {K} (máxima silueta; se contrasta con el codo). "
      "Si codo y silueta discrepan, decide la utilidad de los grupos para el problema.")

# ---------- 3. Ajuste final y perfil ----------
print(f"\n[3] K-means final (K={K}, n_init=50)")
km = KMeans(K, n_init=50, random_state=SEED).fit(Xs)
df["cluster"] = km.labels_ + 1
perfil = df.groupby("cluster")[cols].mean().round(2)
perfil.insert(0, "n", df["cluster"].value_counts().sort_index())
print(perfil.to_string())
z = pd.DataFrame(Xs, columns=cols).groupby(km.labels_ + 1).mean().round(2)
print("\nPerfil en z-scores (qué tan por encima/debajo del promedio general):\n", z.to_string())
print("Nombre sugerido: describa cada grupo por sus z-scores más extremos (alto/bajo) con ayuda del dominio.")

# ---------- 4. Cruce con la respuesta apartada ----------
print(f"\n[4] Cruce clusters vs {resp_col}")
tab = pd.crosstab(df["cluster"], y)
print(tab.to_string())
print("\nProporciones por fila:\n", pd.crosstab(df["cluster"], y, normalize="index").round(3).to_string())
pureza = tab.max(axis=1).sum() / tab.values.sum()
print(f"Concordancia (cada grupo con su clase mayoritaria): {pureza:.1%}")
print("Lectura: agrupar no es clasificar. Los grupos solo coinciden con la respuesta si las variables "
      "usadas la separan; K-means puede encontrar estructura (p. ej. un grupo pequeño de atípicos "
      "con capital.gain extremo en adult) que la respuesta no refleja.")
df.to_csv(f"{base}_con_clusters.csv", index=False)
