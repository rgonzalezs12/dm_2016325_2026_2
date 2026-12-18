"""
features.py
===========
Definición única de los conjuntos de variables y de la partición
entrenamiento / validación / prueba, compartida por los scripts 06, 07 y 08.
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

BASE = Path(__file__).resolve().parents[1]
PROC = BASE / "data" / "processed"
SEMILLA = 2026

# Partición fuera de tiempo (out-of-time) por mes de competencia:
#   entrenamiento: 2024-01 a 2025-06 | validación: 2025-07 a 2025-09 | prueba: 2025-10 a 2025-12
FIN_ENTRENAMIENTO = "2025-06-01"
FIN_VALIDACION = "2025-09-01"

# --- variables categóricas y numéricas del modelo final ---------------------
CATEGORICAS = [
    "proc_rea_top", "tipo_uti", "especialidad_cama", "caracter_internacion", "motivo_salida",
    "COBRANCA", "uf_hospital", "region_hospital", "sexo", "raza_color", "naturaleza_hospital",
    "gestion_hospital", "complejidad", "financiacion", "DIAG_PRINC", "cap_diag_sec1",
    "tipo_unidad", "estacion",
]
NUM_PACIENTE = ["edad_anios", "n_diag_sec", "dx_sepsis", "dx_insuf_respiratoria", "dx_covid",
                "dx_epoc_asma", "dx_insuf_cardiaca", "dx_hipertension", "dx_diabetes", "dx_renal",
                "dx_neoplasia", "dx_desnutricion", "dx_neurologica"]
NUM_INTERNACION = ["DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO", "prop_dias_uti", "uso_uti",
                   "proc_cambio", "dias_esperados_sigtap", "exceso_dias_sigtap", "obito",
                   "mes_inter", "dia_semana_inter", "fin_semana_inter"]
NUM_GEO = ["fuera_municipio", "fuera_uf", "capital_hospital", "log_pob_mun_hospital",
           "log_pob_mun_residencia"]
NUM_HOSPITAL = ["camas_total", "camas_sus", "camas_uti", "hospital_con_uti",
                "hosp_volumen", "hosp_costo_hist", "hosp_pct_uci_hist"]
NUMERICAS = NUM_PACIENTE + NUM_INTERNACION + NUM_GEO + NUM_HOSPITAL
FINALES = CATEGORICAS + NUMERICAS

# Variables descartadas por ser proxy del costo (se usan solo en 06 como evidencia)
PROXIES_MONETARIAS = ["VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                      "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"]
PROXIES_FACTURACION = ["QT_DIARIAS", "DIAR_ACOM", "sigtap_vl_sh", "sigtap_vl_sp"]

# Escenarios para discutir qué se puede predecir según la información disponible
ESCENARIOS = {
    "A. Al ingreso (ex ante)": [c for c in FINALES if c not in {
        "DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO", "prop_dias_uti", "uso_uti", "tipo_uti",
        "motivo_salida", "COBRANCA", "obito", "exceso_dias_sigtap", "proc_cambio", "proc_rea_top"}]
        + ["proc_solic_top"],
    "B. Sin días de UCI ni estancia": [c for c in FINALES if c not in {
        "DIAS_PERM", "UTI_MES_TO", "UTI_INT_TO", "prop_dias_uti", "exceso_dias_sigtap"}],
    "C. Sin días de UCI (con estancia y tipo de UCI)": [c for c in FINALES if c not in {
        "UTI_MES_TO", "UTI_INT_TO", "prop_dias_uti"}],
    "D. Modelo final (sin proxies)": FINALES,
    "E. Final + proxies de facturación": FINALES + ["QT_DIARIAS", "DIAR_ACOM"],
    "F. Final + proxies monetarias (NO válido)": FINALES + PROXIES_MONETARIAS,
}


def cargar() -> pd.DataFrame:
    df = pd.read_parquet(PROC / "neumonia.parquet")
    df["log_pob_mun_hospital"] = np.log1p(df["poblacion_mun_hospital"])
    df["log_pob_mun_residencia"] = np.log1p(df["poblacion_mun_residencia"])
    df["particion"] = np.where(df["competencia"] <= FIN_ENTRENAMIENTO, "entrenamiento",
                               np.where(df["competencia"] <= FIN_VALIDACION, "validacion", "prueba"))
    return df


def preparar(df: pd.DataFrame, entrenamiento_mask: pd.Series, min_freq: int = 200) -> pd.DataFrame:
    """Variables que dependen de los datos de entrenamiento (sin fuga de información):

    - proc_rea_top / proc_solic_top: procedimientos con < min_freq casos en
      entrenamiento se agrupan en "Otros".
    - Historial del hospital (hosp_*): volumen, costo mediano histórico y % de
      UCI calculados SOLO con entrenamiento. Dentro de entrenamiento se usa un
      esquema fuera de pliegue (5 pliegues) para que una internación no vea su
      propio costo. Hospitales con pocos casos se suavizan hacia la mediana global.
    """
    df = df.copy()
    tr = df[entrenamiento_mask]
    for src, dst in [("PROC_REA", "proc_rea_top"), ("PROC_SOLIC", "proc_solic_top")]:
        frec = tr[src].value_counts()
        validos = set(frec[frec >= min_freq].index)
        df[dst] = np.where(df[src].isin(validos), df[src], "Otros")

    k = 20.0  # fuerza del suavizado
    glob_log = np.log(tr["VAL_TOT"]).median()
    glob_uci = tr["uso_uti"].mean()

    def stats(sub: pd.DataFrame) -> pd.DataFrame:
        g = sub.assign(lv=np.log(sub["VAL_TOT"])).groupby("CNES")
        s = pd.DataFrame({"n": g.size(), "lv": g["lv"].median(), "uci": g["uso_uti"].mean()})
        s["hosp_costo_hist"] = np.exp((s["n"] * s["lv"] + k * glob_log) / (s["n"] + k))
        s["hosp_pct_uci_hist"] = (s["n"] * s["uci"] + k * glob_uci) / (s["n"] + k)
        s["hosp_volumen"] = s["n"]
        return s[["hosp_volumen", "hosp_costo_hist", "hosp_pct_uci_hist"]]

    cols = ["hosp_volumen", "hosp_costo_hist", "hosp_pct_uci_hist"]
    out = pd.DataFrame(index=df.index, columns=cols, dtype=float)
    # fuera de entrenamiento: estadísticas de todo el entrenamiento
    full = stats(tr)
    fuera = ~entrenamiento_mask
    out.loc[fuera, cols] = df.loc[fuera, ["CNES"]].join(full, on="CNES")[cols].values
    # dentro de entrenamiento: fuera de pliegue
    rng = np.random.RandomState(SEMILLA)
    pliegue = pd.Series(rng.randint(0, 5, len(tr)), index=tr.index)
    for f in range(5):
        st = stats(tr[pliegue != f])
        idx = pliegue.index[pliegue == f]
        out.loc[idx, cols] = df.loc[idx, ["CNES"]].join(st, on="CNES")[cols].values
    out["hosp_volumen"] = out["hosp_volumen"].fillna(0)
    out["hosp_costo_hist"] = out["hosp_costo_hist"].fillna(np.exp(glob_log))
    out["hosp_pct_uci_hist"] = out["hosp_pct_uci_hist"].fillna(glob_uci)
    df[cols] = out.astype(float)
    return df


def matriz(df: pd.DataFrame, columnas: list[str]) -> pd.DataFrame:
    X = df[columnas].copy()
    for c in columnas:
        if c in CATEGORICAS or c in ("proc_solic_top",) or X[c].dtype == object:
            X[c] = X[c].astype(str).astype("category")
        else:
            X[c] = pd.to_numeric(X[c], errors="coerce").astype(float)
    return X


def alinear_categorias(X_ref: pd.DataFrame, X: pd.DataFrame) -> pd.DataFrame:
    """Usa las categorías del conjunto de entrenamiento en otro conjunto."""
    X = X.copy()
    for c in X_ref.columns:
        if isinstance(X_ref[c].dtype, pd.CategoricalDtype):
            X[c] = pd.Categorical(X[c].astype(str), categories=X_ref[c].cat.categories)
    return X


def wape(y, p) -> float:
    y, p = np.asarray(y, float), np.asarray(p, float)
    return 100 * np.abs(y - p).sum() / y.sum()
