# Clase 17: SVM para identificar estudiantes en riesgo de deserción (ejercicio 2)

import numpy as np
import pandas as pd
from sklearn.metrics import balanced_accuracy_score, recall_score
from sklearn.model_selection import GridSearchCV, StratifiedKFold, train_test_split
from sklearn.pipeline import Pipeline
from sklearn.preprocessing import StandardScaler
from sklearn.svm import SVC

# Simulación de la clase
rng = np.random.default_rng(2026)
n = 800
puntaje = np.round(rng.normal(650, 90, n))
trabajo = np.round(np.maximum(0, rng.normal(12, 10, n)))
distancia = np.round(rng.uniform(1, 35, n), 1)
nota_c1 = np.round(np.clip(rng.normal(3.4, 0.6, n), 1, 5), 1)
riesgo = (-3.4 - 0.010 * (puntaje - 650) - 1 * (nota_c1 > 4)
          + 5 * ((trabajo > 20) & (nota_c1 < 3.2)) + 2.5 * (nota_c1 < 2.8))
p = 1 / (1 + np.exp(-riesgo))
deserta = np.where(rng.uniform(size=n) < p, 1, -1)
pd.DataFrame(dict(puntaje=puntaje, trabajo=trabajo, distancia=distancia,
                  nota_c1=nota_c1, deserta=deserta)).to_csv("desercion.csv", index=False)

# a. Exploración
datos = pd.read_csv("desercion.csv")
X = datos.drop(columns="deserta")
y = datos["deserta"]
print("Proporción de desertores:", round((y == 1).mean(), 4))
print(X.describe().round(2))

# b. División estratificada 75/25
X_ent, X_pru, y_ent, y_pru = train_test_split(X, y, test_size=0.25, stratify=y, random_state=17)
print("Exactitud del modelo trivial en prueba:", round((y_pru == -1).mean(), 3))

cv = StratifiedKFold(n_splits=5, shuffle=True, random_state=17)
REJILLA_C = {"svm__C": [0.01, 0.1, 1, 10, 100]}
REJILLA_RBF = {"svm__C": [0.01, 0.1, 1, 10, 100], "svm__gamma": [0.01, 0.1, 1, 10]}


def ajustar(kernel, rejilla, pesos, columnas=None, escalar=True):
    columnas = columnas or list(X.columns)
    pasos = [("escala", StandardScaler())] if escalar else []
    pasos.append(("svm", SVC(kernel=kernel, class_weight=pesos)))
    busqueda = GridSearchCV(Pipeline(pasos), rejilla, cv=cv, scoring="balanced_accuracy")
    busqueda.fit(X_ent[columnas], y_ent)
    return busqueda


def evaluar(busqueda, columnas=None):
    columnas = columnas or list(X.columns)
    pred = busqueda.predict(X_pru[columnas])
    return {
        "mejores_parametros": busqueda.best_params_,
        "exactitud_balanceada_cv": round(float(busqueda.best_score_), 3),
        "exactitud": round(float((pred == y_pru).mean()), 3),
        "exactitud_balanceada": round(balanced_accuracy_score(y_pru, pred), 3),
        "sensibilidad": round(recall_score(y_pru, pred, pos_label=1), 3),
        "especificidad": round(recall_score(y_pru, pred, pos_label=-1), 3),
        "vectores_soporte": int(busqueda.best_estimator_[-1].n_support_.sum()),
    }


# c. SVM lineal sin y con pesos por clase
lineal_sin_pesos = ajustar("linear", REJILLA_C, None)
lineal = ajustar("linear", REJILLA_C, "balanced")
print("Lineal sin pesos:", evaluar(lineal_sin_pesos))
print("Lineal con pesos:", evaluar(lineal))
print("w en escala z (puntaje, trabajo, distancia, nota_c1):", lineal.best_estimator_[-1].coef_[0].round(3).tolist())

# d. SVM con kernel RBF y pesos por clase
rbf = ajustar("rbf", REJILLA_RBF, "balanced")
print("RBF con pesos:", evaluar(rbf))

# e. Mejor modelo según validación cruzada, sin escalar y sin distancia
sin_distancia = ["puntaje", "trabajo", "nota_c1"]
print("RBF sin escalar:", evaluar(ajustar("rbf", REJILLA_RBF, "balanced", escalar=False)))
print("RBF sin distancia:", evaluar(ajustar("rbf", REJILLA_RBF, "balanced", sin_distancia), sin_distancia))
