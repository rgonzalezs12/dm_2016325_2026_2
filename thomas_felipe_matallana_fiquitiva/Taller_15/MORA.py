import pandas as pd
import numpy as np
import matplotlib.pyplot as plt
from sklearn.model_selection import train_test_split
from sklearn.tree import DecisionTreeClassifier
from sklearn.ensemble import RandomForestClassifier
from sklearn.metrics import accuracy_score, roc_auc_score, recall_score
from sklearn.inspection import permutation_importance
import os

# Asegurar que el script se corra después de R
if not os.path.exists('data/cooperativa.csv'):
    print("Error: El archivo 'data/cooperativa.csv' no existe. Ejecuta el script de R primero.")
    exit()

df = pd.read_csv('data/cooperativa.csv')
df['mora_num'] = (df['mora'] == 'Si').astype(int)
X = pd.get_dummies(df.drop(['mora', 'mora_num'], axis=1), drop_first=True)
y = df['mora_num']

# a. Tasa de mora
tasa_mora = y.mean()
print(f"a. Tasa de mora: {tasa_mora:.2%}")
print(f"   Exactitud predecir siempre 'No': {1 - tasa_mora:.2%}\n")

# b. Modelos
X_train, X_test, y_train, y_test = train_test_split(X, y, test_size=0.3, random_state=2026)
arbol_libre = DecisionTreeClassifier(random_state=2026)
arbol_podado = DecisionTreeClassifier(max_depth=4, random_state=2026)
bosque = RandomForestClassifier(n_estimators=500, oob_score=True, random_state=2026)

print("b. Desempeño:")
for nombre, modelo in zip(['Árbol sin podar', 'Árbol podado', 'Bosque (500)'], [arbol_libre, arbol_podado, bosque]):
    modelo.fit(X_train, y_train)
    y_pred = modelo.predict(X_test)
    y_prob = modelo.predict_proba(X_test)[:, 1]
    print(f"   {nombre}: Exactitud {accuracy_score(y_test, y_pred):.3f} | AUC {roc_auc_score(y_test, y_prob):.3f}")

# c. Gráfico OOB
errores_oob = []
rango_arboles = range(10, 501, 20)
for n in rango_arboles:
    rf_temp = RandomForestClassifier(n_estimators=n, oob_score=True, random_state=2026, n_jobs=-1)
    rf_temp.fit(X_train, y_train)
    errores_oob.append(1 - rf_temp.oob_score_)

plt.figure(figsize=(8,5))
plt.plot(rango_arboles, errores_oob, marker='o')
plt.title('Error OOB vs Número de árboles')
plt.savefig('error_oob.png')
print("\nGráfico guardado como 'error_oob.png'")

# d. mtry
print("\nd. Evaluando mtry:")
for m in range(1, 9):
    rf_m = RandomForestClassifier(n_estimators=100, max_features=m, random_state=2026)
    rf_m.fit(X_train, y_train)
    print(f"   mtry={m} -> AUC: {roc_auc_score(y_test, rf_m.predict_proba(X_test)[:, 1]):.4f}")

# e. Importancia
print("\ne. Importancia:")
imp_gini = pd.Series(bosque.feature_importances_, index=X.columns).sort_values(ascending=False)
print(f"   [Gini] Posición de cod_asesor: {list(imp_gini.index).index('cod_asesor') + 1}")
perm_results = permutation_importance(bosque, X_test, y_test, n_repeats=10, random_state=2026)
imp_perm = pd.Series(perm_results.importances_mean, index=X.columns).sort_values(ascending=False)
print(f"   [Permutación] Posición de cod_asesor: {list(imp_perm.index).index('cod_asesor') + 1}")

# g. Umbrales
prob = bosque.predict_proba(X_test)[:, 1]
print(f"\ng. Detectados con umbral 0.5: {recall_score(y_test, (prob >= 0.5).astype(int)):.2%}")
print(f"   Detectados con umbral 0.25: {recall_score(y_test, (prob >= 0.25).astype(int)):.2%}")
