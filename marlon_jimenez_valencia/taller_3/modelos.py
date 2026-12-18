"""Variables proxy, entrenamiento, evaluación, comparación de modelos y SHAP.

Uso:  python modelos.py      (después de descarga.py, extraer.py, descarga_fuentes.py y limpieza.py)
Tarda entre hora y media y dos horas en un portátil de 8 núcleos.

Evaluación oficial: partición aleatoria 80/20 estratificada por mes de competencia. El 20 % de
prueba no se usa para nada del entrenamiento (ni para parar a tiempo, ni para calcular
variables). Además se hace una prueba de robustez fuera del tiempo: entrenar hasta junio de
2025 y predecir julio-diciembre de 2025, con el modelo fijo y reentrenándolo cada mes.

Todo lo que produce queda en salidas/ (tablas .csv y figuras .png) y lo lee taller_3.qmd.
"""
import json
import time
from pathlib import Path

import lightgbm as lgb
import matplotlib
import numpy as np
import pandas as pd
import shap
from sklearn.compose import ColumnTransformer
from sklearn.ensemble import RandomForestRegressor
from sklearn.impute import SimpleImputer
from sklearn.linear_model import Ridge
from sklearn.metrics import mean_absolute_error, mean_squared_error, r2_score
from sklearn.model_selection import train_test_split
from sklearn.pipeline import make_pipeline
from sklearn.preprocessing import OneHotEncoder, OrdinalEncoder, StandardScaler

import matplotlib.pyplot as plt

import limpieza

AQUI = Path(__file__).parent
SALIDAS = AQUI / "salidas"
FIGURAS = SALIDAS / "figuras"
SEMILLA = 2026
CORTE = 202507  # primera competencia de la prueba fuera del tiempo

# --------------------------------------------------------------------- variables del modelo
# Paciente, hospital, municipio e internación. Ninguna contiene el valor pagado (sección 4.3).
# No entran region (sale de uf), muerte (es desenlace = Óbito) ni subtipo_faec (casi igual a
# financiacion): con dos columnas que dicen lo mismo, SHAP reparte el efecto entre las dos.
# grupo_proc sí se deja: agrupa los procedimientos raros, que solos tienen pocos casos.
CATEGORICAS = ["uf", "sexo", "raza", "caracter", "especialidad", "complejidad",
               "financiacion", "gestion", "nat_juridica_codigo",
               "regimen_contractual", "tipo_unidad", "diag_princ", "capitulo_diag_sec",
               "proc_rea", "proc_solic", "grupo_proc", "tipo_uci", "desenlace", "cnes"]
NUMERICAS = ["edad", "dias_perm", "dias_uci", "dias_uci_intermedia", "n_diag_sec",
             "tiene_diag_sec", "fuera_municipio", "fuera_estado", "mes_inter", "dia_semana",
             "volumen_hospital", "proc_cambio", "periodo", "camas_total", "camas_sus",
             "camas_uci", "camas_cirugia", "poblacion_mun_hosp", "poblacion_mun_res"]
FINALES = CATEGORICAS + NUMERICAS

# Escenario "al ingreso": solo lo que se sabe cuando el paciente entra (sin procedimiento
# realizado, días, UCI, diagnósticos secundarios ni desenlace). Responde a "¿podemos anticiparlo?".
NO_AL_INGRESO = ["proc_rea", "grupo_proc", "proc_cambio", "dias_perm", "dias_uci",
                 "dias_uci_intermedia", "tipo_uci", "desenlace", "n_diag_sec",
                 "tiene_diag_sec", "capitulo_diag_sec"]
AL_INGRESO = [c for c in FINALES if c not in NO_AL_INGRESO]
# Variables administrativas del programa de cirugías electivas (se prueban con y sin ellas)
PROGRAMA = ["financiacion", "regimen_contractual"]

# Nombres legibles para los gráficos
NOMBRES = {"uf": "Estado (UF)", "region": "Región", "sexo": "Sexo", "raza": "Raza o color",
           "caracter": "Carácter", "especialidad": "Especialidad de la cama",
           "complejidad": "Complejidad", "financiacion": "Financiación (FAEC/MAC)",
           "subtipo_faec": "Subtipo FAEC", "gestion": "Gestión (estatal/municipal)",
           "nat_juridica_codigo": "Naturaleza jurídica", "regimen_contractual": "Régimen contractual",
           "tipo_unidad": "Tipo de establecimiento", "diag_princ": "CID principal",
           "capitulo_diag_sec": "Capítulo diag. secundario", "proc_rea": "Procedimiento realizado",
           "proc_solic": "Procedimiento solicitado", "grupo_proc": "Grupo del procedimiento",
           "tipo_uci": "Tipo de UCI", "desenlace": "Desenlace", "cnes": "Hospital (CNES)",
           "edad": "Edad", "dias_perm": "Días de estancia", "dias_uci": "Días en UCI",
           "dias_uci_intermedia": "Días en unidad intermedia", "muerte": "Murió",
           "n_diag_sec": "N.º diag. secundarios", "tiene_diag_sec": "Tiene diag. secundario",
           "fuera_municipio": "Fuera de su municipio", "fuera_estado": "Fuera de su estado",
           "mes_inter": "Mes de internación", "dia_semana": "Día de la semana",
           "volumen_hospital": "Volumen K42 del hospital", "proc_cambio": "Cambió el procedimiento",
           "periodo": "Mes de competencia", "camas_total": "Camas del hospital",
           "camas_sus": "Camas SUS", "camas_uci": "Camas UCI", "camas_cirugia": "Camas quirúrgicas",
           "poblacion_mun_hosp": "Población mun. hospital",
           "poblacion_mun_res": "Población mun. residencia"}

PARAMETROS = {"objective": "l1", "learning_rate": 0.08, "num_leaves": 127,
              "min_data_in_leaf": 40, "feature_fraction": 0.8, "bagging_fraction": 0.8,
              "bagging_freq": 1, "cat_smooth": 20, "min_data_per_group": 50,
              "max_cat_to_onehot": 8, "verbose": -1, "seed": SEMILLA, "num_threads": 8}


def wape(y, p):
    return 100 * np.abs(np.asarray(y) - np.asarray(p)).sum() / np.asarray(y).sum()


def metricas(nombre, y, p, variables):
    return {"modelo": nombre, "variables": variables, "WAPE_%": round(wape(y, p), 2),
            "MAE": round(mean_absolute_error(y, p), 1),
            "RMSE": round(mean_squared_error(y, p) ** 0.5, 1),
            "R2": round(r2_score(y, p), 3)}


def con_volumen(entreno, prueba):
    """El volumen del hospital se calcula solo con el entrenamiento (no mirar la prueba)."""
    vol = entreno.groupby("cnes").size()
    entreno, prueba = entreno.copy(), prueba.copy()
    for d in (entreno, prueba):
        d["volumen_hospital"] = d["cnes"].map(vol).fillna(0)
    return entreno, prueba


def partir_aleatoria(datos):
    """Partición oficial: 80 % entrenamiento y 20 % prueba, con todos los meses en ambas."""
    entreno, prueba = train_test_split(datos, test_size=0.2, random_state=SEMILLA,
                                       stratify=datos["periodo"])
    return con_volumen(entreno, prueba)


def partir_temporal(datos, corte=CORTE):
    return con_volumen(datos[datos["periodo"] < corte], datos[datos["periodo"] >= corte])


def a_categoria(entreno, prueba, columnas):
    """Mismas categorías en entrenamiento y prueba (lo nuevo en prueba queda como NaN)."""
    x_e, x_p = entreno[columnas].copy(), prueba[columnas].copy()
    for c in columnas:
        if c in CATEGORICAS:
            x_e[c] = x_e[c].astype(str).astype("category")
            x_p[c] = pd.Categorical(x_p[c].astype(str), categories=x_e[c].cat.categories)
    return x_e, x_p


def entrenar_lgbm(entreno, prueba, columnas, rondas=None, max_rondas=6000):
    """LightGBM con pérdida L1: minimizar el error absoluto es minimizar el WAPE.

    Si no se dan las rondas, se buscan con early stopping sobre un 15 % del entrenamiento
    y luego se reentrena con todo el entrenamiento.
    """
    x_e, x_p = a_categoria(entreno, prueba, columnas)
    y_e = entreno["VAL_TOT"]
    if rondas is None:
        i_aj, i_val = train_test_split(np.arange(len(x_e)), test_size=0.15, random_state=SEMILLA)
        d_aj = lgb.Dataset(x_e.iloc[i_aj], y_e.iloc[i_aj])
        d_val = lgb.Dataset(x_e.iloc[i_val], y_e.iloc[i_val], reference=d_aj)
        m = lgb.train(PARAMETROS, d_aj, max_rondas, valid_sets=[d_val],
                      callbacks=[lgb.early_stopping(150, verbose=False)])
        rondas = m.best_iteration
    modelo = lgb.train(PARAMETROS, lgb.Dataset(x_e, y_e), rondas)
    return modelo, x_p, rondas


def modelo_por_procedimiento(entreno, prueba, estadistico):
    """Referencia ingenua: la mediana (o la media) del costo de cada procedimiento realizado."""
    tabla = entreno.groupby("proc_rea")["VAL_TOT"].agg(estadistico)
    return prueba["proc_rea"].map(tabla).fillna(entreno["VAL_TOT"].agg(estadistico)).values


def modelo_lineal(entreno, prueba):
    """Regresión lineal (Ridge) sobre log(VAL_TOT); se vuelve a reales con corrección de Duan."""
    prep = ColumnTransformer([
        ("cat", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=30), CATEGORICAS),
        ("num", make_pipeline(SimpleImputer(strategy="median"), StandardScaler()), NUMERICAS)])
    m = make_pipeline(prep, Ridge(alpha=1.0))
    y = np.log(entreno["VAL_TOT"])
    m.fit(entreno[FINALES], y)
    duan = np.exp(y - m.predict(entreno[FINALES])).mean()
    return np.exp(m.predict(prueba[FINALES])) * duan


def modelo_bosque(entreno, prueba):
    """Random Forest: 200 árboles, cada uno con la mitad del entrenamiento (cabe en 7 GB de RAM)."""
    prep = ColumnTransformer([
        ("cat", OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1,
                               encoded_missing_value=-1), CATEGORICAS),
        ("num", "passthrough", NUMERICAS)])
    m = make_pipeline(prep, RandomForestRegressor(n_estimators=200, min_samples_leaf=5,
                                                  max_features=0.5, max_samples=0.5,
                                                  n_jobs=-1, random_state=SEMILLA))
    m.fit(entreno[FINALES], entreno["VAL_TOT"])
    return m.predict(prueba[FINALES])


def intervalo_wape(y, p, veces=1000):
    """Intervalo de confianza del 95 % del WAPE por bootstrap sobre las internaciones de prueba."""
    rng = np.random.default_rng(SEMILLA)
    y, p = np.asarray(y), np.asarray(p)
    valores = [wape(y[i], p[i]) for i in (rng.integers(0, len(y), len(y)) for _ in range(veces))]
    return np.percentile(valores, [2.5, 97.5])


# ------------------------------------------------------------------------ variables proxy
def evidencia_proxies(datos):
    """Relación de cada variable de valor (y de las cantidades facturadas) con VAL_TOT."""
    filas = []
    for c in limpieza.PROXIES + limpieza.CANTIDADES_FACTURADAS:
        s = datos[c].fillna(0)
        filas.append({"variable": c, "pct_no_cero": round(100 * (s != 0).mean(), 2),
                      "correlacion_con_VAL_TOT": round(s.corr(datos["VAL_TOT"]), 3)
                      if s.std() > 0 else None})
    tabla = pd.DataFrame(filas)
    v = datos[limpieza.PROXIES].fillna(0)
    suma_basica = v["VAL_SH"] + v["VAL_SP"]
    suma_completa = suma_basica + v[["VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                                     "VAL_UTI", "VAL_SADT"]].sum(axis=1)
    cociente = datos["VAL_TOT"] / datos["US_TOT"]
    resumen = {
        "pct_VAL_TOT_igual_SH_mas_SP": round(100 * ((suma_basica - datos["VAL_TOT"]).abs() < 0.05).mean(), 2),
        "pct_VAL_TOT_igual_SH_SP_FED_GES_UTI": round(100 * ((suma_completa - datos["VAL_TOT"]).abs() < 0.05).mean(), 2),
        "cociente_VAL_TOT_US_TOT_mediana": round(cociente.median(), 3),
        "cociente_VAL_TOT_US_TOT_p05_p95": [round(x, 3) for x in cociente.quantile([0.05, 0.95])],
        "corr_QT_DIARIAS_DIAS_PERM": round(datos["QT_DIARIAS"].corr(datos["dias_perm"]), 3),
    }
    # El cociente reales/dólares es el tipo de cambio: casi constante dentro de cada mes
    cambio = cociente.groupby(datos["periodo"]).agg(["median", "std"]).round(3)
    cambio.to_csv(SALIDAS / "proxies_tipo_cambio.csv")
    return tabla, resumen


def shap_importancia(modelo, x, n=3000):
    """Media de |SHAP| por variable sobre una muestra (en reales)."""
    muestra = x.sample(min(n, len(x)), random_state=SEMILLA)
    valores = shap.TreeExplainer(modelo).shap_values(muestra)
    return pd.DataFrame({"variable": muestra.columns,
                         "media_abs_shap": np.abs(valores).mean(axis=0)}
                        ).sort_values("media_abs_shap", ascending=False)


# ----------------------------------------------------------------------------- figuras SHAP
def reales(x):
    """11510.08 -> 'R$ 11.510,08' (con \\$ para que matplotlib no lo lea como fórmula)"""
    return "R\\$ " + f"{x:,.2f}".replace(",", "X").replace(".", ",").replace("X", ".")


def en_espanol():
    """Traduce los textos que la librería shap pone en inglés en la figura actual."""
    for ax in plt.gcf().axes:
        etiquetas = [t.get_text() for t in ax.get_yticklabels()]
        if any("other features" in e for e in etiquetas):
            nuevas = [e.replace("Sum of ", "").replace("other features", "variables más")
                      for e in etiquetas]
            ax.set_yticks(ax.get_yticks(), nuevas)
        if ax.get_ylabel() == "Feature value":  # barra de color del beeswarm
            ax.set_ylabel("Valor de la variable")
            ax.set_yticks([0, 1], ["Bajo", "Alto"])
        if "SHAP value" in ax.get_xlabel():
            ax.set_xlabel("Valor SHAP (R$ que suma o resta al costo predicho)")


def guardar(nombre):
    plt.tight_layout()
    plt.savefig(FIGURAS / nombre, dpi=130, bbox_inches="tight")
    plt.close("all")


def graficos_shap(modelo, x_p, prueba, pred):
    FIGURAS.mkdir(parents=True, exist_ok=True)
    muestra = x_p.sample(min(5000, len(x_p)), random_state=SEMILLA)
    valores = shap.TreeExplainer(modelo)(muestra)
    valores.feature_names = [NOMBRES.get(c, c) for c in muestra.columns]
    # Para mostrar se usan los valores originales de la prueba: en muestra, una categoría que no
    # estaba en el entrenamiento aparece como NaN
    valores.display_data = prueba.loc[muestra.index, muestra.columns].astype(object).values

    importancia = pd.DataFrame({"variable": muestra.columns,
                                "nombre": valores.feature_names,
                                "media_abs_shap": np.abs(valores.values).mean(axis=0)}
                               ).sort_values("media_abs_shap", ascending=False)
    importancia.to_csv(SALIDAS / "shap_importancia.csv", index=False)

    plt.figure()
    shap.plots.bar(valores, max_display=15, show=False)
    plt.title("Importancia global: media de |SHAP| (R$)")
    plt.xlabel("Media de |SHAP| (R$)")
    en_espanol()
    guardar("shap_importancia.png")

    # En el beeswarm el color es el valor de la variable. Los códigos categóricos (procedimiento,
    # hospital...) no son números, así que se dejan sin valor y salen en gris.
    color = muestra.copy()
    for c in muestra.columns:
        if c in CATEGORICAS:
            color[c] = np.nan
    valores.data = color.astype(float).values
    plt.figure()
    shap.plots.beeswarm(valores, max_display=15, show=False)
    plt.title("Beeswarm: efecto de cada variable en el costo predicho (R$)")
    en_espanol()
    guardar("shap_beeswarm.png")

    # Dependencia de variables numéricas relevantes (coloreadas por la financiación)
    faec = (prueba.loc[muestra.index, "financiacion"].astype(str) == "FAEC").values
    for v in ["dias_uci", "dias_perm", "edad", "periodo"]:
        j = list(muestra.columns).index(v)
        x = muestra[v].values
        nombre_x = NOMBRES[v]
        if v == "periodo":  # 202401 ... 202512 pasa a 1 ... 24 para que los meses queden seguidos
            x = (x // 100 - 2024) * 12 + x % 100
            nombre_x = "Mes de competencia (1 = ene 2024, 24 = dic 2025)"
        plt.figure(figsize=(7, 4.5))
        for m, cat, color in [(~faec, "MAC", "#4c72b0"), (faec, "FAEC", "#dd8452")]:
            plt.scatter(x[m], valores.values[m, j], s=8, alpha=0.4, color=color, label=cat)
        plt.axhline(0, color="grey", lw=0.8)
        if v == "periodo":
            plt.axvline(20.5, color="black", ls="--", lw=0.8)  # desde septiembre de 2025
        plt.xlabel(nombre_x); plt.ylabel(f"SHAP de {NOMBRES[v]} (R$)")
        plt.title(f"Dependencia SHAP: {NOMBRES[v]}"); plt.legend(title="Financiación")
        guardar(f"shap_dependencia_{v}.png")

    # Dependencia de dos categóricas: efecto promedio por estado y por procedimiento
    for v, minimo in [("uf", 20), ("proc_rea", 20)]:
        efecto = pd.DataFrame({v: muestra[v].astype(str),
                               "shap": valores.values[:, list(muestra.columns).index(v)]})
        tabla = efecto.groupby(v)["shap"].agg(["mean", "size"]).query(f"size >= {minimo}") \
                      .sort_values("mean")
        tabla.to_csv(SALIDAS / f"shap_{v}.csv")
        plt.figure(figsize=(7, 0.28 * len(tabla) + 1.5))
        plt.barh(tabla.index, tabla["mean"],
                 color=np.where(tabla["mean"] >= 0, "#c44e52", "#4c72b0"))
        plt.axvline(0, color="grey", lw=0.8)
        plt.xlabel("SHAP promedio (R$)"); plt.title(f"Dependencia SHAP: {NOMBRES[v]}")
        guardar(f"shap_dependencia_{v}.png")

    graficos_casos(modelo, muestra, prueba, pred)


def graficos_casos(modelo, muestra, prueba, pred):
    """Explicación individual: una internación de costo alto, una de costo bajo y una típica
    (de la misma muestra de 5.000 que los demás gráficos SHAP)."""
    obs = prueba.loc[muestra.index, "VAL_TOT"].values
    pos = {"alto": int(np.argmax(obs)), "bajo": int(np.argmin(obs)),
           "tipico": int(np.argsort(obs)[len(obs) // 2])}
    filas = muestra.iloc[list(pos.values())]
    valores = shap.TreeExplainer(modelo)(filas)  # SHAP de cada fila no depende de las demás
    valores.feature_names = [NOMBRES.get(c, c) for c in filas.columns]
    valores.display_data = prueba.loc[filas.index, filas.columns].astype(object).values
    # Aporte de cada variable en los 3 casos (lo cita el informe)
    detalle = pd.DataFrame(valores.values, index=list(pos), columns=filas.columns).T.round(2)
    detalle.to_csv(SALIDAS / "shap_casos_detalle.csv", index_label="variable")
    casos = []
    for k, nombre in enumerate(pos):
        idx = filas.index[k]
        plt.figure()
        shap.plots.waterfall(valores[k], max_display=12, show=False)
        figura = plt.gcf()
        figura.set_size_inches(10, 6.5)
        # Más espacio a la izquierda: si no, en el caso caro las etiquetas de las barras pequeñas
        # quedan encima de los nombres de las variables
        izq, der = figura.axes[0].get_xlim()
        for ax in figura.axes:
            ax.set_xlim(izq - 0.15 * (der - izq), der)
        figura.suptitle(f"Internación de costo {nombre.replace('tipico', 'típico')}: "
                        f"observado {reales(prueba.loc[idx, 'VAL_TOT'])}, "
                        f"predicho {reales(pred.loc[idx])}", y=1.03)
        en_espanol()
        guardar(f"shap_caso_{nombre}.png")
        casos.append({"caso": nombre, "observado": round(prueba.loc[idx, "VAL_TOT"], 2),
                      "predicho": round(float(pred.loc[idx]), 2),
                      "base": round(float(valores.base_values[k]), 2),
                      **{c: str(prueba.loc[idx, c]) for c in
                         ["proc_rea", "financiacion", "uf", "dias_perm", "dias_uci", "edad",
                          "caracter", "desenlace"]}})
    pd.DataFrame(casos).to_csv(SALIDAS / "shap_casos.csv", index=False)


def grafico_observado_predicho(prueba):
    muestra = prueba.sample(min(8000, len(prueba)), random_state=SEMILLA)
    plt.figure(figsize=(6, 6))
    plt.scatter(muestra["VAL_TOT"], muestra["pred"], s=6, alpha=0.3)
    lim = [30, 20000]
    plt.plot(lim, lim, color="red", lw=1, label="predicción perfecta")
    plt.xscale("log"); plt.yscale("log"); plt.xlim(lim); plt.ylim(lim)
    plt.xlabel("Costo observado (R$, escala log)"); plt.ylabel("Costo predicho (R$, escala log)")
    plt.title("LightGBM final en la prueba (muestra de 8.000)"); plt.legend()
    guardar("observado_vs_predicho.png")


# --------------------------------------------------------------------------------- principal
def main():
    matplotlib.use("Agg")  # sin ventanas: las figuras solo se guardan en salidas/figuras
    t0 = time.time()
    SALIDAS.mkdir(exist_ok=True)
    FIGURAS.mkdir(parents=True, exist_ok=True)
    datos = pd.read_parquet(limpieza.LIMPIO)
    entreno, prueba = partir_aleatoria(datos)
    y = prueba["VAL_TOT"].values
    print(f"entrenamiento {len(entreno):,}  prueba {len(prueba):,}", flush=True)

    # --- 1. Variables proxy: evidencia y comparación con y sin ellas
    tabla, resumen = evidencia_proxies(datos)
    tabla.to_csv(SALIDAS / "proxies_evidencia.csv", index=False)
    resultados = []
    m_proxy, x_proxy, _ = entrenar_lgbm(entreno, prueba, FINALES + limpieza.PROXIES, max_rondas=2000)
    resultados.append(metricas("LightGBM", y, m_proxy.predict(x_proxy), "finales + proxies (NO válido)"))
    shap_importancia(m_proxy, x_proxy).to_csv(SALIDAS / "proxies_shap.csv", index=False)
    (SALIDAS / "proxies_resumen.json").write_text(json.dumps(resumen, indent=2), encoding="utf-8")
    print(f"proxies listo ({time.time() - t0:.0f} s)", flush=True)

    # --- 2. Comparación de modelos sin proxies
    resultados.append(metricas("Mediana por procedimiento", y, modelo_por_procedimiento(entreno, prueba, "median"), "solo procedimiento"))
    resultados.append(metricas("Media por procedimiento", y, modelo_por_procedimiento(entreno, prueba, "mean"), "solo procedimiento"))
    resultados.append(metricas("Regresión lineal (Ridge, log)", y, modelo_lineal(entreno, prueba), "finales"))
    print(f"lineal listo ({time.time() - t0:.0f} s)", flush=True)
    resultados.append(metricas("Random Forest", y, modelo_bosque(entreno, prueba), "finales"))
    print(f"bosque listo ({time.time() - t0:.0f} s)", flush=True)
    m_ing, x_ing, _ = entrenar_lgbm(entreno, prueba, AL_INGRESO)
    resultados.append(metricas("LightGBM", y, m_ing.predict(x_ing), "solo al ingreso"))
    sin_prog = [c for c in FINALES if c not in PROGRAMA]
    m_sp, x_sp, _ = entrenar_lgbm(entreno, prueba, sin_prog)
    resultados.append(metricas("LightGBM", y, m_sp.predict(x_sp), "finales sin financiación ni régimen contractual"))
    print(f"escenarios listos ({time.time() - t0:.0f} s)", flush=True)
    modelo, x_p, rondas = entrenar_lgbm(entreno, prueba, FINALES)
    pred = pd.Series(modelo.predict(x_p), index=prueba.index)
    resultados.append(metricas("LightGBM (modelo final)", y, pred.values, "finales"))
    tabla_m = pd.DataFrame(resultados)
    tabla_m.to_csv(SALIDAS / "metricas.csv", index=False)
    modelo.save_model(str(SALIDAS / "modelo_final_lgbm.txt"))
    print(tabla_m.to_string(index=False), flush=True)

    # --- 3. ¿Qué tan confiable es? Intervalo del WAPE y error por grupos
    ic = intervalo_wape(y, pred.values)
    prueba = prueba.assign(pred=pred, error_abs=(pred - prueba["VAL_TOT"]).abs())
    error_rel = prueba["error_abs"] / prueba["VAL_TOT"]
    precision = {"rondas": int(rondas), "WAPE_%": round(wape(y, pred), 2),
                 "IC95_WAPE_%": [round(ic[0], 2), round(ic[1], 2)],
                 "pct_internaciones_error_<=10%": round(100 * (error_rel <= 0.10).mean(), 1),
                 "pct_internaciones_error_<=25%": round(100 * (error_rel <= 0.25).mean(), 1),
                 "error_relativo_mediano_%": round(100 * error_rel.median(), 2),
                 "costo_total_real": round(prueba["VAL_TOT"].sum(), 0),
                 "costo_total_predicho": round(prueba["pred"].sum(), 0)}
    (SALIDAS / "precision_final.json").write_text(json.dumps(precision, indent=2), encoding="utf-8")
    # Tramos por quintiles del costo observado. Como el 29 % cuesta justo la tarifa (R$ 434,99),
    # los tramos no quedan del mismo tamaño; por eso se rotulan con su rango y no como Q1...Q5.
    tramos = pd.qcut(prueba["VAL_TOT"], 5)
    prueba["tramo_costo"] = tramos.map(
        lambda t: f"R$ {t.left:,.0f} a {t.right:,.0f}".replace(",", "."))
    por_grupo = []
    for g in ["region", "financiacion", "caracter", "uso_uci", "grupo_proc", "tramo_costo", "anio_cmpt"]:
        t = prueba.groupby(g, observed=True).agg(n=("VAL_TOT", "size"), costo_real=("VAL_TOT", "sum"),
                                                 err=("error_abs", "sum"))
        t["WAPE_%"] = (100 * t["err"] / t["costo_real"]).round(1)
        t = t.reset_index().rename(columns={g: "grupo"}).assign(variable=g)
        por_grupo.append(t[["variable", "grupo", "n", "WAPE_%"]])
    pd.concat(por_grupo).to_csv(SALIDAS / "error_por_grupo.csv", index=False)
    mensual = prueba.groupby("periodo")[["VAL_TOT", "pred"]].apply(lambda d: wape(d["VAL_TOT"], d["pred"]))
    mensual.rename("WAPE_%").round(2).to_csv(SALIDAS / "error_por_mes.csv")
    grafico_observado_predicho(prueba)

    # --- 4. SHAP del modelo final
    graficos_shap(modelo, x_p, prueba, pred)
    print(f"SHAP listo ({time.time() - t0:.0f} s)", flush=True)

    # --- 5. Robustez fuera del tiempo: modelo fijo y modelo reentrenado cada mes
    ent_t, pru_t = partir_temporal(datos)
    m_t, x_t, _ = entrenar_lgbm(ent_t, pru_t, FINALES, rondas=rondas)
    pru_t = pru_t.assign(pred_fijo=m_t.predict(x_t))
    filas = []
    for mes in sorted(pru_t["periodo"].unique()):
        ent_m, pru_m = partir_temporal(datos[datos["periodo"] <= mes], corte=mes)
        m_m, x_m, _ = entrenar_lgbm(ent_m, pru_m, FINALES, rondas=rondas)
        fijo = pru_t.loc[pru_t["periodo"] == mes]
        filas.append({"periodo": mes, "internaciones": len(pru_m),
                      "WAPE_modelo_fijo_%": round(wape(fijo["VAL_TOT"], fijo["pred_fijo"]), 2),
                      "WAPE_reentrenado_cada_mes_%": round(wape(pru_m["VAL_TOT"], m_m.predict(x_m)), 2),
                      "costo_real": round(pru_m["VAL_TOT"].sum(), 0)})
        print(f"  mes {mes} listo ({time.time() - t0:.0f} s)", flush=True)
    robustez = pd.DataFrame(filas)
    total = {"periodo": "jul-dic 2025", "internaciones": robustez["internaciones"].sum(),
             "WAPE_modelo_fijo_%": round(wape(pru_t["VAL_TOT"], pru_t["pred_fijo"]), 2),
             "WAPE_reentrenado_cada_mes_%": round(
                 (robustez["WAPE_reentrenado_cada_mes_%"] * robustez["costo_real"]).sum()
                 / robustez["costo_real"].sum(), 2),
             "costo_real": robustez["costo_real"].sum()}
    pd.concat([robustez, pd.DataFrame([total])]).to_csv(SALIDAS / "robustez_temporal.csv", index=False)
    print(f"listo en {time.time() - t0:.0f} s", flush=True)


if __name__ == "__main__":
    main()
