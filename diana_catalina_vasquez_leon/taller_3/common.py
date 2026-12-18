"""Funciones y rutas compartidas por los scripts 02-05."""
import os
from pathlib import Path

import numpy as np
import pandas as pd

DATA = Path(os.environ.get("DATA_DIR", "data"))        # datos (NO van al repositorio)
SALIDAS = Path(os.environ.get("OUT_DIR", "salidas"))   # tablas y figuras pequeñas (sí van)
SALIDAS.mkdir(parents=True, exist_ok=True)

# Columnas vacías, constantes o descontinuadas detectadas en la auditoría (script 02)
COLS_VACIAS = [
    "IDENT", "UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL", "UTI_INT_IN", "UTI_INT_AN", "UTI_INT_AL",
    "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP",
    "VAL_OBSANG", "VAL_PED1AC", "DIAG_SECUN", "NATUREZA", "RUBRICA", "NUM_PROC", "TOT_PT_SP",
    "CPF_AUT", "GESTRISCO", "SEQ_AIH5", "GESTOR_DT", "INFEHOSP", "CID_ASSO", "CID_MORTE",
    "FONTE_ORC",  # solo existe desde marzo de 2025
]
# Variables proxy del costo (contienen, reconstruyen o expresan VAL_TOT en otra unidad)
PROXIES = ["US_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI",
           "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"]

NUMS = ["edad", "mes", "dow", "fuera_mun", "dias", "uti_dias", "uti_int", "n_diagsec", "vol_hosp"]
CATS_BASE = ["SEXO", "RACA_COR", "uf", "CAR_INT", "ESPEC", "NAT_JUR", "GESTAO", "REGCT",
             "COBRANCA", "MORTE", "MARCA_UTI", "DIAG_PRINC", "cap_sec"]
CATS_PROC = ["PROC_REA", "COMPLEX", "FINANC", "FAEC_TP"]

REGION = {**{k: "Norte" for k in range(11, 18)}, **{k: "Nordeste" for k in range(21, 30)},
          **{k: "Sudeste" for k in range(31, 36)}, **{k: "Sul" for k in range(41, 44)},
          **{k: "Centro-Oeste" for k in range(50, 54)}}


def wape(y, p):
    y, p = np.asarray(y, float), np.asarray(p, float)
    return 100 * np.abs(y - p).sum() / y.sum()


def build_features(df: pd.DataFrame) -> pd.DataFrame:
    """Limpieza y construcción de variables. Devuelve un DataFrame nuevo."""
    df = df.drop(columns=[c for c in COLS_VACIAS if c in df.columns]).copy()
    n = lambda c: pd.to_numeric(df[c], errors="coerce")
    df["y"] = n("VAL_TOT")

    # edad en años según COD_IDADE (2 días, 3 meses, 4 años, 5 = más de 100 años)
    idade, cod = n("IDADE"), df["COD_IDADE"].astype(str)
    edad = pd.Series(np.nan, index=df.index)
    edad[cod == "4"] = idade[cod == "4"]
    edad[cod == "3"] = idade[cod == "3"] / 12
    edad[cod == "2"] = idade[cod == "2"] / 365
    edad[cod == "5"] = idade[cod == "5"] + 100
    df["edad"] = edad.clip(0, 110)          # se acotan edades implausibles (máx. observado: 127)

    # fechas
    df["f_inter"] = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    df["f_saida"] = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    df["mes"] = df["f_inter"].dt.month
    df["dow"] = df["f_inter"].dt.dayofweek
    df["dias"] = n("DIAS_PERM")

    # geografía
    df["uf"] = df["MUNIC_MOV"].astype(str).str[:2]
    df["region"] = pd.to_numeric(df["uf"], errors="coerce").map(REGION)
    df["fuera_mun"] = (df["MUNIC_RES"].astype(str) != df["MUNIC_MOV"].astype(str)).astype(int)
    df["cnes"] = df["CNES"].astype(str)
    df["munic"] = df["MUNIC_MOV"].astype(str)
    df["vol_hosp"] = df.groupby("CNES")["CNES"].transform("size")   # solo conteos, no usa el costo

    # UCI y diagnósticos secundarios
    df["uti_dias"] = n("UTI_MES_TO").fillna(0)
    df["uti_int"] = n("UTI_INT_TO").fillna(0)
    sec = [f"DIAGSEC{i}" for i in range(1, 10) if f"DIAGSEC{i}" in df.columns]
    df["n_diagsec"] = sum(df[c].fillna("").astype(str).str.strip().ne("").astype(int) for c in sec)
    df["cap_sec"] = df["DIAGSEC1"].fillna("").astype(str).str[:1].replace("", "-")

    # procedimiento agrupado (5 más frecuentes + "otro")
    top5 = df["PROC_REA"].value_counts().head(5).index
    df["proc_grp"] = np.where(df["PROC_REA"].isin(top5), df["PROC_REA"].astype(str), "otro")
    return df


def make_X(df: pd.DataFrame, scenario: str):
    """Matriz de predictores. scenario: A, B, C o FINAL (= B + hospital y municipio)."""
    cats = [c for c in CATS_BASE if c in df.columns]
    if scenario == "B":
        cats += ["proc_grp"]
    elif scenario == "C":
        cats += [c for c in CATS_PROC if c in df.columns]
    elif scenario == "FINAL":
        cats += ["proc_grp", "cnes", "munic"]
    X = df[NUMS + cats].copy()
    for c in cats:
        X[c] = X[c].fillna("NA").astype(str).astype("category")
    return X, NUMS, cats
