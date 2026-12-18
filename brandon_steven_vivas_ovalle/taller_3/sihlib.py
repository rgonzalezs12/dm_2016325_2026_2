"""Funciones de calidad de datos, construcción de variables y modelamiento (Taller 3)."""
import numpy as np
import pandas as pd
from config import *

# ----------------------------------------------------------------------------------------
# Listas de variables según el diccionario SIH-RD
# ----------------------------------------------------------------------------------------
MONETARY = ["VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
            "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "VAL_UTI", "VAL_UCI",
            "US_TOT", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "TOT_PT_SP"]
# Identificadores / campos administrativos sin valor predictivo legítimo
IDENTIFIERS = ["N_AIH", "CGC_HOSP", "CNPJ_MANT", "SEQUENCIA", "REMESSA", "NUM_PROC", "CPF_AUT",
               "GESTOR_CPF", "GESTOR_DT", "GESTOR_COD", "SEQ_AIH5", "AUD_JUST", "SIS_JUST", "CEP",
               "NASC", "HOMONIMO", "UF_ZI"]
# Campos que el diccionario declara descontinuados
DISCONTINUED = ["UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL", "UTI_INT_IN", "UTI_INT_AN", "UTI_INT_AL",
                "UTI_INT_TO", "DIAG_SECUN", "NATUREZA", "RUBRICA", "FONTE_ORC"]
# Solo se diligencian en tipos de internación que no son I83 (esterilización, gestación)
ONLY_OTHER_AIH = ["NUM_FILHOS", "INSTRU", "CONTRACEP1", "CONTRACEP2", "IND_VDRL", "GESTRISCO",
                  "INSC_PN", "CID_NOTIF", "ETNIA", "CNAER", "VINCPREV", "CBOR"]
DOWNLOAD_META = ["UF_ARCHIVO", "ANO_ARCHIVO", "MES_ARCHIVO"]

UF_CODE = {"11": "RO", "12": "AC", "13": "AM", "14": "RR", "15": "PA", "16": "AP", "17": "TO",
           "21": "MA", "22": "PI", "23": "CE", "24": "RN", "25": "PB", "26": "PE", "27": "AL",
           "28": "SE", "29": "BA", "31": "MG", "32": "ES", "33": "RJ", "35": "SP", "41": "PR",
           "42": "SC", "43": "RS", "50": "MS", "51": "MT", "52": "GO", "53": "DF"}
REGION = {**{u: "Norte" for u in ["RO", "AC", "AM", "RR", "PA", "AP", "TO"]},
          **{u: "Nordeste" for u in ["MA", "PI", "CE", "RN", "PB", "PE", "AL", "SE", "BA"]},
          **{u: "Sudeste" for u in ["MG", "ES", "RJ", "SP"]},
          **{u: "Sur" for u in ["PR", "SC", "RS"]},
          **{u: "Centro-Oeste" for u in ["MS", "MT", "GO", "DF"]}}
SEXO = {"1": "Masculino", "3": "Femenino", "0": "Ignorado", "9": "Ignorado"}
RACA = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla", "05": "Indígena",
        "99": "Sin información"}
CAR_INT = {"01": "Electiva", "02": "Urgencia", "03": "Accidente trabajo", "04": "Accidente trayecto",
           "05": "Accidente tránsito", "06": "Lesión/envenenamiento"}
ESPEC = {"01": "Quirúrgica", "02": "Obstétrica", "03": "Clínica", "04": "Crónica",
         "05": "Psiquiatría", "06": "Neumología sanitaria", "07": "Pediátrica",
         "08": "Rehabilitación", "09": "Hospital-día quirúrgico"}
COMPLEX = {"01": "Atención básica", "02": "Media", "03": "Alta"}
NATJUR_GRP = {"1": "Pública", "2": "Empresarial/privada", "3": "Sin fines de lucro/filantrópica",
              "4": "Persona física", "5": "Organización internacional"}
CAP_CID = {"A": "I", "B": "I", "C": "II", "E": "IV", "F": "V", "G": "VI", "I": "IX", "J": "X",
           "K": "XI", "L": "XII", "M": "XIII", "N": "XIV", "O": "XV", "P": "XVI", "Q": "XVII",
           "R": "XVIII", "S": "XIX", "T": "XIX", "V": "XX", "W": "XX", "X": "XX", "Y": "XX",
           "Z": "XXI"}


def cid_chapter(code):
    if code is None or pd.isna(code):
        return "Sin"
    c = str(code).strip().upper()
    if len(c) < 3 or c in ("0000", "0"):
        return "Sin"
    if c[0] == "D":
        return "II" if int(c[1:3] or 0) < 50 else "III"
    if c[0] == "H":
        return "VII" if int(c[1:3] or 0) < 60 else "VIII"
    return CAP_CID.get(c[0], "Otro")


# ----------------------------------------------------------------------------------------
# Carga y auditoría
# ----------------------------------------------------------------------------------------
def load_raw():
    files = sorted(DATA_RAW.glob("RD_*.parquet"))
    if not files:
        raise FileNotFoundError("Ejecute primero 01_download.py")
    return pd.concat([pd.read_parquet(f) for f in files], ignore_index=True)


def column_audit(df, empty_thr=0.95):
    """pct_missing (NaN, vacío, ceros de relleno), n_unique y bandera de acción por columna."""
    rows = []
    for c in df.columns:
        s = df[c].astype("string").str.strip()
        miss = (s.isna() | (s == "")).mean()
        rows.append(dict(variable=c, pct_missing=round(100 * miss, 2), n_unique=s.nunique(dropna=True)))
    a = pd.DataFrame(rows)
    a["bandera"] = np.select(
        [a.pct_missing >= 100 * empty_thr, a.n_unique <= 1],
        ["vacía (≥95 % faltante)", "constante"], default="")
    a["rol"] = np.select(
        [a.variable.isin(IDENTIFIERS), a.variable.isin(MONETARY), a.variable.isin(DISCONTINUED),
         a.variable.isin(ONLY_OTHER_AIH), a.variable.isin(DOWNLOAD_META)],
        ["identificador/administrativo", "monetaria (proxy potencial)", "descontinuada",
         "solo otros tipos de AIH", "metadato de descarga"], default="candidata")
    return a.sort_values("pct_missing", ascending=False).reset_index(drop=True)


def completeness(manifest):
    """Matriz UF x (año-mes) con el número de internaciones I83; marca archivos ausentes."""
    m = manifest.copy()
    m["ym"] = m["year"].astype(str) + "-" + m["month"].astype(str).str.zfill(2)
    full = m.pivot_table(index="uf", columns="ym", values="n_cid", aggfunc="sum")
    expected = len(UFS) * len(YEARS) * len(MONTHS)
    return full, dict(archivos_esperados=expected, archivos_ok=int((m.status == "ok").sum()),
                      sin_archivo=int((m.status == "sin_archivo").sum()),
                      uf_mes_con_cero_I83=int((m.n_cid == 0).sum()))


# ----------------------------------------------------------------------------------------
# Limpieza
# ----------------------------------------------------------------------------------------
NUMERIC = ["UTI_MES_TO", "DIAR_ACOM", "QT_DIARIAS", "IDADE", "DIAS_PERM", "MORTE", "ANO_CMPT",
           "MES_CMPT", "VAL_TOT"] + MONETARY


def clean(raw):
    """Devuelve (df_limpio, bitácora de filas) aplicando las decisiones documentadas en el informe."""
    log = [("registros descargados (DIAG_PRINC ~ I83)", len(raw))]
    df = raw.copy()
    for c in [c for c in NUMERIC if c in df.columns]:
        df[c] = pd.to_numeric(df[c].astype("string").str.strip().str.replace(",", ".", regex=False),
                              errors="coerce")
    df["DIAG_PRINC"] = df["DIAG_PRINC"].astype("string").str.strip().str.upper()
    df = df[df["DIAG_PRINC"].str.startswith(CID_PREFIX, na=False)]
    log.append(("tras verificar CID principal I83", len(df)))

    # 1) duplicados exactos
    n0 = len(df); df = df.drop_duplicates(); log.append(("tras eliminar duplicados exactos", len(df)))
    # 2) misma AIH en más de un registro: se conserva el último procesamiento (año/mes de
    #    competencia y secuencial), que es el que el SUS dejó vigente tras reprocesos.
    sort_cols = [c for c in ["ANO_CMPT", "MES_CMPT", "SEQUENCIA"] if c in df.columns]
    if "SEQUENCIA" in df.columns:
        df["SEQUENCIA"] = pd.to_numeric(df["SEQUENCIA"], errors="coerce")
    dup_aih = int(df.duplicated("N_AIH", keep=False).sum())
    df = df.sort_values(sort_cols).drop_duplicates("N_AIH", keep="last")
    log.append((f"tras conservar un registro por N_AIH ({dup_aih} filas involucradas)", len(df)))

    # 3) edad en años
    cod = df["COD_IDADE"].astype("string").str.strip()
    idade = df["IDADE"]
    df["edad_anios"] = np.select(
        [cod == "4", cod == "3", cod == "2", cod == "1", cod == "5"],
        [idade, idade / 12, idade / 365.25, idade / 8760, 100 + idade], default=np.nan)
    bad_age = df["edad_anios"].isna() | (df["edad_anios"] < 0) | (df["edad_anios"] > 120)
    df = df[~bad_age]; log.append(("tras eliminar edades inválidas", len(df)))

    # 4) fechas
    df["DT_INTER"] = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    df["DT_SAIDA"] = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    bad_dates = df["DT_INTER"].isna() | df["DT_SAIDA"].isna() | (df["DT_SAIDA"] < df["DT_INTER"])
    df = df[~bad_dates]; log.append(("tras eliminar fechas inválidas o salida < ingreso", len(df)))
    df["dias_calc"] = (df["DT_SAIDA"] - df["DT_INTER"]).dt.days
    df["dias_inconsistente"] = (df["dias_calc"] != df["DIAS_PERM"]).astype(int)

    # 5) costos
    n_zero = int((df["VAL_TOT"].fillna(0) <= 0).sum())
    df = df[df["VAL_TOT"] > 0]
    log.append((f"tras eliminar VAL_TOT nulo o ≤ 0 ({n_zero})", len(df)))
    # Los valores extremos NO se eliminan: son costos reales y la meta (WAPE) se calcula sobre ellos.
    return df.reset_index(drop=True), pd.DataFrame(log, columns=["paso", "filas"])


# ----------------------------------------------------------------------------------------
# Construcción de variables
# ----------------------------------------------------------------------------------------
def rare_to_other(s, min_n=30):
    vc = s.value_counts()
    keep = vc[vc >= min_n].index
    return s.where(s.isin(keep), "OTRO")


def build_features(df):
    X = pd.DataFrame(index=df.index)
    X["edad_anios"] = df["edad_anios"]
    X["grupo_edad"] = pd.cut(df["edad_anios"], [-1, 17, 29, 44, 59, 74, 200],
                             labels=["<18", "18-29", "30-44", "45-59", "60-74", "75+"]).astype("string")
    X["sexo"] = df["SEXO"].astype("string").str.strip().map(SEXO).fillna("Ignorado")
    X["raza_color"] = df["RACA_COR"].astype("string").str.strip().str.zfill(2).map(RACA).fillna("Sin información")
    uf = df["MUNIC_MOV"].astype("string").str[:2].map(UF_CODE)
    X["uf_hospital"] = uf.fillna("NA")
    X["region_hospital"] = uf.map(REGION).fillna("NA")
    X["mes_ingreso"] = df["DT_INTER"].dt.month
    X["dia_semana_ingreso"] = df["DT_INTER"].dt.dayofweek
    X["anio_ingreso"] = df["DT_INTER"].dt.year
    X["fuera_municipio"] = (df["MUNIC_RES"].astype("string").str.strip() !=
                            df["MUNIC_MOV"].astype("string").str.strip()).astype(int)
    X["fuera_uf"] = (df["MUNIC_RES"].astype("string").str[:2] != df["MUNIC_MOV"].astype("string").str[:2]).astype(int)
    X["dx_principal"] = df["DIAG_PRINC"].str[:4]                      # I830, I831, I832, I839
    sec = [c for c in [f"DIAGSEC{i}" for i in range(1, 10)] if c in df.columns]
    if sec:
        S = df[sec].apply(lambda s: s.astype("string").str.strip().replace({"": pd.NA, "0000": pd.NA}))
        X["n_dx_secundarios"] = S.notna().sum(axis=1)
        X["tiene_dx_secundario"] = (X["n_dx_secundarios"] > 0).astype(int)
        X["capitulo_dx_sec"] = S[sec[0]].map(cid_chapter)
    X["car_int"] = df["CAR_INT"].astype("string").str.strip().str.zfill(2).map(CAR_INT).fillna("Otro")
    X["especialidad_cama"] = df["ESPEC"].astype("string").str.strip().str.zfill(2).map(ESPEC).fillna("Otra")
    X["complejidad"] = df["COMPLEX"].astype("string").str.strip().str.zfill(2).map(COMPLEX).fillna("Otra")
    nj = df["NAT_JUR"].astype("string").str.strip()
    X["naturaleza_juridica"] = nj.str[0].map(NATJUR_GRP).fillna("Otra")
    X["gestion"] = df["GESTAO"].astype("string").str.strip().fillna("NA")
    X["financiacion"] = df["FINANC"].astype("string").str.strip().fillna("NA")
    X["regimen_contrato"] = df["REGCT"].astype("string").str.strip().fillna("NA")
    X["tipo_aih"] = df["IDENT"].astype("string").str.strip().fillna("NA")
    X["dias_perm"] = df["DIAS_PERM"]
    X["dias_uci"] = df["UTI_MES_TO"].fillna(0)
    X["uso_uci"] = (X["dias_uci"] > 0).astype(int)
    X["dias_acompanante"] = df["DIAR_ACOM"].fillna(0) if "DIAR_ACOM" in df else 0
    X["murio"] = (df["MORTE"].fillna(0) > 0).astype(int)
    cob = df["COBRANCA"].astype("string").str.strip().str[0]
    X["desenlace"] = cob.map({"1": "Alta", "2": "Permanencia", "3": "Óbito", "4": "Óbito",
                              "5": "Cierre administrativo", "6": "Alta madre/RN"}).fillna("Otro")
    X["infeccion_hosp"] = df["INFEHOSP"].astype("string").str.strip().fillna("NA") if "INFEHOSP" in df else "NA"
    X["hospital_cnes"] = rare_to_other(df["CNES"].astype("string").str.strip().fillna("NA"))
    X["municipio_hospital"] = rare_to_other(df["MUNIC_MOV"].astype("string").str.strip().fillna("NA"))
    X["proc_realizado"] = rare_to_other(df["PROC_REA"].astype("string").str.strip().fillna("NA"), 20)
    X["proc_solicitado"] = rare_to_other(df["PROC_SOLIC"].astype("string").str.strip().fillna("NA"), 20)
    X["y"] = df["VAL_TOT"].values
    # monetarias: se conservan APARTE para el análisis de proxies (no entran al modelo final)
    for c in [c for c in MONETARY if c in df.columns]:
        X[c] = df[c]
    X["N_AIH"] = df["N_AIH"].values
    X["UF_ARCHIVO"] = df["UF_ARCHIVO"].values
    return X


CATEGORICAL = ["grupo_edad", "sexo", "raza_color", "uf_hospital", "region_hospital", "dx_principal",
               "capitulo_dx_sec", "car_int", "especialidad_cama", "complejidad", "naturaleza_juridica",
               "gestion", "financiacion", "regimen_contrato", "tipo_aih", "desenlace", "infeccion_hosp",
               "hospital_cnes", "municipio_hospital", "proc_realizado", "proc_solicitado"]
PROC_VARS = ["proc_realizado", "proc_solicitado"]
# conjuntos de variables por escenario
def feature_sets(X):
    base = [c for c in X.columns if c not in MONETARY + ["y", "N_AIH", "UF_ARCHIVO", "fecha_ingreso", "ANO_CMPT", "MES_CMPT"]]
    mon = [c for c in MONETARY if c in X.columns and X[c].notna().any() and X[c].nunique() > 1]
    return {"A_con_proxies_monetarios": base + mon,
            "B_sin_monetarias": base,
            "C_sin_monetarias_ni_procedimiento": [c for c in base if c not in PROC_VARS]}


# ----------------------------------------------------------------------------------------
# Proxies de costo
# ----------------------------------------------------------------------------------------
def proxy_evidence(df_clean, X):
    """Evidencia numérica: relaciones exactas, correlación y razón con VAL_TOT."""
    rows = []
    y = X["y"]
    for c in [c for c in MONETARY if c in X.columns]:
        v = X[c]
        if v.notna().sum() < 10:
            rows.append(dict(variable=c, corr_pearson=np.nan, corr_spearman=np.nan, pct_igual_a_VALTOT=np.nan,
                             pct_no_cero=0.0)); continue
        rows.append(dict(variable=c,
                         corr_pearson=y.corr(v), corr_spearman=y.corr(v, method="spearman"),
                         pct_igual_a_VALTOT=100 * (np.abs(y - v) < 0.01).mean(),
                         pct_no_cero=100 * (v.fillna(0) != 0).mean()))
    ev = pd.DataFrame(rows).sort_values("corr_spearman", ascending=False)
    # identidades contables
    ident = {}
    if {"VAL_SH", "VAL_SP"} <= set(X.columns):
        ident["VAL_TOT = VAL_SH + VAL_SP (exacto, ±0,01)"] = 100 * (np.abs(y - (X.VAL_SH.fillna(0) + X.VAL_SP.fillna(0))) < 0.01).mean()
        ident["VAL_TOT = VAL_SH + VAL_SP + VAL_UTI (±0,01)"] = 100 * (np.abs(y - (X.VAL_SH.fillna(0) + X.VAL_SP.fillna(0) + X.get("VAL_UTI", 0).fillna(0))) < 0.01).mean() if "VAL_UTI" in X else np.nan
    if "US_TOT" in X and X["US_TOT"].notna().any():
        ratio = (X["US_TOT"] / y)
        g = ratio.groupby([df_clean["ANO_CMPT"].values, df_clean["MES_CMPT"].values])
        ident["US_TOT/VAL_TOT: desv. estándar dentro de mes (≈0 ⇒ solo cambio de moneda)"] = float(g.std().mean())
    return ev, pd.Series(ident, name="valor").to_frame()


# ----------------------------------------------------------------------------------------
# Métricas y modelos
# ----------------------------------------------------------------------------------------
def wape(y, p):
    y, p = np.asarray(y, float), np.asarray(p, float)
    return 100 * np.abs(y - p).sum() / y.sum()


def metrics(y, p):
    y, p = np.asarray(y, float), np.asarray(p, float)
    ss = ((y - p) ** 2).sum(); st = ((y - y.mean()) ** 2).sum()
    return dict(WAPE=wape(y, p), MAE=np.abs(y - p).mean(), RMSE=np.sqrt(((y - p) ** 2).mean()),
                R2=1 - ss / st if st > 0 else np.nan)


def bootstrap_wape(y, p, B=1000, seed=SEED):
    rng = np.random.default_rng(seed); y, p = np.asarray(y), np.asarray(p); n = len(y)
    w = [wape(y[i], p[i]) for i in (rng.integers(0, n, n) for _ in range(B))]
    return np.percentile(w, [2.5, 97.5])


def normalize_dtypes(X):
    """Tras leer el parquet: categóricas a str (NA -> 'NA') y numéricas a float64 (sin tipos nullable)."""
    X = X.copy()
    for c in X.columns:
        if c in CATEGORICAL:
            X[c] = X[c].astype("string").fillna("NA").astype(str)
        elif pd.api.types.is_numeric_dtype(X[c]) or pd.api.types.is_bool_dtype(X[c]):
            X[c] = X[c].astype("float64")
    return X


def split_idx(n, seed=SEED, test=0.2, val=0.1):
    rng = np.random.default_rng(seed); idx = rng.permutation(n)
    n_te, n_va = int(n * test), int(n * val)
    return idx[n_te + n_va:], idx[n_te:n_te + n_va], idx[:n_te]   # train, val, test


def to_lgb_frame(X, cols, cats_universe=None):
    """DataFrame con categorías (dtype category) y numéricas, apto para LightGBM."""
    Z = X[cols].copy()
    for c in cols:
        if c in CATEGORICAL:
            Z[c] = pd.Categorical(Z[c].astype("string").fillna("NA").astype(str))
    return Z


def sk_pipeline(cols, kind):
    from sklearn.compose import ColumnTransformer
    from sklearn.pipeline import Pipeline
    from sklearn.preprocessing import OneHotEncoder, OrdinalEncoder, StandardScaler
    from sklearn.impute import SimpleImputer
    from sklearn.linear_model import Ridge
    from sklearn.ensemble import RandomForestRegressor
    cat = [c for c in cols if c in CATEGORICAL]; num = [c for c in cols if c not in CATEGORICAL]
    if kind == "ridge":
        pre = ColumnTransformer([
            ("num", Pipeline([("imp", SimpleImputer(strategy="median")), ("sc", StandardScaler())]), num),
            ("cat", OneHotEncoder(handle_unknown="infrequent_if_exist", min_frequency=30), cat)])
        return Pipeline([("pre", pre), ("m", Ridge(alpha=1.0))])
    pre = ColumnTransformer([
        ("num", SimpleImputer(strategy="median"), num),
        ("cat", OrdinalEncoder(handle_unknown="use_encoded_value", unknown_value=-1), cat)])
    return Pipeline([("pre", pre), ("m", RandomForestRegressor(
        n_estimators=300, min_samples_leaf=3, max_features=0.5, n_jobs=-1, random_state=SEED))])


LGB_PARAMS = dict(n_estimators=4000, learning_rate=0.05, num_leaves=63, min_child_samples=20,
                  subsample=0.8, subsample_freq=1, colsample_bytree=0.8, reg_lambda=1.0,
                  cat_smooth=10, min_data_per_group=20, random_state=SEED, verbose=-1, n_jobs=-1)


def fit_lgbm(Ztr, ytr, Zva, yva, objective="log"):
    import lightgbm as lgb
    if objective == "log":
        m = lgb.LGBMRegressor(objective="regression", **LGB_PARAMS)
        m.fit(Ztr, np.log1p(ytr), eval_set=[(Zva, np.log1p(yva))], eval_metric="l1",
              callbacks=[lgb.early_stopping(100, verbose=False)])
        return m, (lambda Z: np.expm1(m.predict(Z)))
    m = lgb.LGBMRegressor(objective="regression_l1", **LGB_PARAMS)
    m.fit(Ztr, ytr, eval_set=[(Zva, yva)], eval_metric="l1",
          callbacks=[lgb.early_stopping(100, verbose=False)])
    return m, (lambda Z: m.predict(Z))
