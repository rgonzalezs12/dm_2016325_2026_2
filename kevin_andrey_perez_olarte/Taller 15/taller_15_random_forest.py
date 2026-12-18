"""Taller 15 - Random Forest y ensembles: mora en una cooperativa de Robledo (Python).
Autor: Kevin Andrey Perez Olarte
Genera data/cooperativa.csv (réplica del código R del enunciado; numpy no reproduce el RNG de R,
por eso las cifras son del mismo orden de magnitud que la clave, no idénticas) y responde a-g.
"""
import os, warnings
warnings.filterwarnings("ignore", message="Some inputs do not have OOB")
import numpy as np, pandas as pd
import matplotlib
matplotlib.use("Agg")
import matplotlib.pyplot as plt
from sklearn.model_selection import train_test_split
from sklearn.tree import DecisionTreeClassifier
from sklearn.ensemble import RandomForestClassifier
from sklearn.inspection import permutation_importance
from sklearn.metrics import accuracy_score, roc_auc_score, confusion_matrix

AUTOR = "Kevin Andrey Perez Olarte"
SEED = 2026
print(f"TALLER 15 - {AUTOR}\n{'='*60}")

# ---------------- Datos ----------------
rng = np.random.default_rng(SEED)
n = 1000
historial = rng.choice(["bueno", "regular", "malo"], n, p=[.55, .30, .15])
empleo = rng.choice(["formal", "informal"], n, p=[.60, .40])
estrato = rng.choice(np.arange(1, 7), n, p=[.18, .32, .28, .13, .06, .03])
ingreso = np.round(np.exp(rng.normal(np.log(1.2 + 0.5 * estrato), 0.35)), 2)
monto = np.round(rng.uniform(1, 25, n), 1)
edad = rng.integers(20, 71, n)
antiguedad = np.minimum(edad - 18, rng.poisson(6, n))
cod_asesor = rng.integers(1, 61, n)
carga = monto / (12 * ingreso)
z = (-3.0 + 2.2 * (historial == "malo") + 1.0 * (historial == "regular")
     + 1.0 * (empleo == "informal") + 3.0 * (carga > 0.5) + 0.8 * (edad < 26) - 0.10 * antiguedad)
mora = np.where(rng.uniform(size=n) < 1 / (1 + np.exp(-z)), "Si", "No")
coop = pd.DataFrame(dict(ingreso=ingreso, monto=monto, edad=edad, antiguedad=antiguedad,
                         estrato=estrato, empleo=empleo, historial=historial,
                         cod_asesor=cod_asesor, mora=mora))
os.makedirs("data", exist_ok=True)
coop.to_csv("data/cooperativa.csv", index=False)

# Codificación (sklearn exige numéricas). historial es ordinal; empleo binaria.
X = coop.drop(columns="mora").copy()
X["empleo"] = (X["empleo"] == "informal").astype(int)
X["historial"] = X["historial"].map({"bueno": 0, "regular": 1, "malo": 2})
y = (coop["mora"] == "Si").astype(int)

# ---------------- a) tasa de mora y línea base ----------------
print("\n[a] Tasa de mora")
tasa = y.mean()
X_tr, X_te, y_tr, y_te = train_test_split(X, y, test_size=0.30, random_state=SEED)   # b) 70/30
print(f"Mora: {y.sum()} de {n} ({tasa:.1%}).")
print(f"Predecir siempre 'No': exactitud global {1 - tasa:.1%}; en la prueba "
      f"({len(y_te)} casos, {y_te.sum()} en mora): {(y_te == 0).mean():.1%}")

# ---------------- b) árbol sin restricciones vs podado vs bosque ----------------
print("\n[b] Comparación de modelos en prueba")
def evalua(nombre, m, train_acc=True):
    p = m.predict_proba(X_te)[:, 1]
    fila = dict(modelo=nombre, acc_train=accuracy_score(y_tr, m.predict(X_tr)),
                acc_test=accuracy_score(y_te, m.predict(X_te)), AUC_test=roc_auc_score(y_te, p))
    return fila
arbol_full = DecisionTreeClassifier(random_state=SEED).fit(X_tr, y_tr)
# Poda por costo-complejidad: se elige ccp_alpha por validación cruzada (solo con entrenamiento)
from sklearn.model_selection import GridSearchCV
alphas = arbol_full.cost_complexity_pruning_path(X_tr, y_tr).ccp_alphas
alphas = np.unique(np.round(alphas[alphas > 0], 5))
gs = GridSearchCV(DecisionTreeClassifier(random_state=SEED), {"ccp_alpha": alphas},
                  cv=5, scoring="accuracy").fit(X_tr, y_tr)
arbol_pod = gs.best_estimator_
rf = RandomForestClassifier(n_estimators=500, oob_score=True, random_state=SEED, n_jobs=-1).fit(X_tr, y_tr)
res = pd.DataFrame([evalua("Árbol sin restricciones", arbol_full),
                    evalua(f"Árbol podado (ccp_alpha={gs.best_params_['ccp_alpha']:.4f})", arbol_pod),
                    evalua("Random Forest 500", rf)])
print(res.round(3).to_string(index=False))
print(f"Hojas: sin restricciones={arbol_full.get_n_leaves()}, podado={arbol_pod.get_n_leaves()}")
print(f"Error OOB del bosque: {1 - rf.oob_score_:.1%}")

# ---------------- c) curva OOB vs árboles ----------------
print("\n[c] Error OOB vs número de árboles")
Bs = [10, 25, 50, 100, 150, 200, 300, 400, 500]
oob = []
for B in Bs:
    m = RandomForestClassifier(n_estimators=B, oob_score=True, random_state=SEED, n_jobs=-1).fit(X_tr, y_tr)
    oob.append(1 - m.oob_score_)
print(pd.Series(oob, index=Bs).map("{:.1%}".format).to_string())
plt.figure(figsize=(6, 4)); plt.plot(Bs, oob, "o-")
plt.xlabel("Número de árboles"); plt.ylabel("Error OOB"); plt.title("Convergencia del error OOB")
plt.tight_layout(); plt.savefig("oob_vs_arboles.png", dpi=150); plt.close()
estable = next((B for B, e in zip(Bs, oob) if abs(e - np.mean(oob[-4:])) < 0.01 and B >= 50), Bs[-1])
print(f"-> El error deja de bajar de forma apreciable hacia ~{estable} árboles (meseta con ruido).")

# ---------------- d) mtry 1..8 ----------------
print("\n[d] max_features (mtry) de 1 a 8  (8 = Bagging)")
filas = []
for k in range(1, 9):
    m = RandomForestClassifier(n_estimators=300, max_features=k, oob_score=True,
                               random_state=SEED, n_jobs=-1).fit(X_tr, y_tr)
    filas.append(dict(mtry=k, OOB=1 - m.oob_score_, AUC_test=roc_auc_score(y_te, m.predict_proba(X_te)[:, 1])))
mt = pd.DataFrame(filas); print(mt.round(3).to_string(index=False))
print(f"Rango OOB: {mt.OOB.min():.1%}-{mt.OOB.max():.1%}; AUC: {mt.AUC_test.min():.3f}-{mt.AUC_test.max():.3f}. "
      "Diferencias pequeñas (ruido): ningún mtry es claramente mejor; pasar de árbol a bosque pesa mucho más.")

# ---------------- e) importancias ----------------
print("\n[e] Importancia: Gini vs permutación (sobre prueba)")
gini = pd.Series(rf.feature_importances_, index=X.columns)
perm = permutation_importance(rf, X_te, y_te, n_repeats=30, random_state=SEED, scoring="roc_auc", n_jobs=-1)
imp = pd.DataFrame({"Gini": gini, "Permutacion_AUC": perm.importances_mean}).sort_values("Gini", ascending=False)
imp["rank_Gini"] = imp["Gini"].rank(ascending=False).astype(int)
imp["rank_Perm"] = imp["Permutacion_AUC"].rank(ascending=False).astype(int)
print(imp.round(4).to_string())
print(f"cod_asesor -> puesto {imp.loc['cod_asesor','rank_Gini']} en Gini y {imp.loc['cod_asesor','rank_Perm']} en permutación. "
      "Es ruido con 60 valores: muchos puntos de corte inflan su Gini; barajarlo no cambia el error.")
rf_sin = RandomForestClassifier(n_estimators=500, oob_score=True, random_state=SEED, n_jobs=-1).fit(X_tr.drop(columns="cod_asesor"), y_tr)
print(f"OOB sin cod_asesor: {1 - rf_sin.oob_score_:.1%} (con: {1 - rf.oob_score_:.1%})")

# ---------------- f) ¿recupera la regla? ----------------
print("\n[f] ¿Recupera la regla generadora?")
print("Regla verdadera: carga=monto/(12*ingreso)>0.5 (monto, ingreso), historial, empleo informal, edad<26, antigüedad.")
print(imp[["Permutacion_AUC"]].round(4).T.to_string())
print("-> Recupera monto, ingreso e historial (los efectos fuertes). Le cuesta empleo (binaria, efecto moderado), "
      "edad<26 y antigüedad (efectos pequeños: casi no se ven en la permutación). estrato y cod_asesor no \"cuentan\" por permutación (no entran en la regla).")

# ---------------- g) umbrales ----------------
print("\n[g] Umbral de decisión")
p = rf.predict_proba(X_te)[:, 1]
filas = []
for u in [0.5, 0.4, 0.3, 0.2]:
    pred = (p >= u).astype(int)
    tn, fp, fn, tp = confusion_matrix(y_te, pred).ravel()
    filas.append(dict(umbral=u, sensibilidad=tp / (tp + fn), especificidad=tn / (tn + fp),
                      exactitud=(tp + tn) / len(y_te), alertas=int(pred.sum()), morosos_detectados=int(tp)))
print(pd.DataFrame(filas).round(3).to_string(index=False))
print("Recomendación: bajar el umbral (≈0.3-0.4) detecta más morosos a cambio de revisar más socios cumplidos. "
      "La elección depende del costo de una mora frente al costo de una revisión adicional.")
