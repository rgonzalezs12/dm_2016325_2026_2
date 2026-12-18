"""Taller 10 - genera arriendos.csv (réplica en Python del código R del enunciado).
Autor: Kevin Andrey Perez Olarte
Nota: numpy no reproduce el generador de números aleatorios de R, así que las cifras
difieren levemente de la clave (set.seed(1010) en R); la estructura y la 'trampa' son idénticas.
"""
import numpy as np, pandas as pd

rng = np.random.default_rng(1010)
n = 900
ciudad = rng.choice(["Bogotá", "Medellín", "Cali"], n, p=[.5, .3, .2])
estrato = rng.choice(np.arange(1, 7), n, p=[.08, .22, .32, .20, .11, .07])
area_m2 = np.round(rng.lognormal(np.log(45) + 0.12 * estrato, 0.35))
antiguedad = np.round(rng.uniform(0, 40, n))
arriendo = np.round(np.exp(11.8 + 0.15 * estrato + 0.5 * np.log(area_m2)
                           - 0.12 * (ciudad == "Cali") + rng.normal(0, 0.25, n)), -4)
err = rng.choice(n, 6, replace=False)          # errores de digitación (cero de más)
arriendo[err] = arriendo[err] * 10
df = pd.DataFrame(dict(ciudad=ciudad, estrato=estrato, area_m2=area_m2.astype(int),
                       antiguedad=antiguedad.astype(int), arriendo=arriendo.astype(int)))
df.to_csv("arriendos.csv", index=False)
pd.Series(sorted(err.tolist())).to_csv("indices_errores_reales.csv", index=False, header=["fila"])
print("arriendos.csv generado:", df.shape, "| filas con error:", sorted(err.tolist()))
