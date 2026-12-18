"""02_prepara.py: auditoría de calidad, limpieza y construcción de variables.
Entrada : DATA_DIR/k35_all.parquet (unión de los 648 archivos de 01_descarga.py)
Salidas : DATA_DIR/k35_model.parquet y salidas/calidad_*.csv"""
import pandas as pd
from common import DATA, SALIDAS, COLS_VACIAS, PROXIES, build_features


def auditar(df):
    n = len(df)
    aud = pd.DataFrame({"col": df.columns,
                        "nulos_pct": [round(df[c].isna().mean() * 100, 1) for c in df.columns],
                        "n_unicos": [df[c].nunique(dropna=True) for c in df.columns]})
    aud.to_csv(SALIDAS / "calidad_columnas.csv", index=False)
    y = pd.to_numeric(df["VAL_TOT"], errors="coerce")
    resumen = {
        "filas": n, "columnas": df.shape[1],
        "columnas_vacias_o_constantes": int((aud.n_unicos <= 1).sum()),
        "n_aih_repetidos": int(n - df["N_AIH"].nunique()),
        "val_tot_nulo_o_cero": int((y.isna() | (y <= 0)).sum()),
        "val_tot_p50": y.quantile(.5), "val_tot_media": y.mean(),
        "val_tot_p99": y.quantile(.99), "val_tot_p999": y.quantile(.999), "val_tot_max": y.max(),
    }
    pd.Series(resumen).to_csv(SALIDAS / "calidad_resumen.csv", header=["valor"])
    return resumen


def evidencia_proxies(df):
    n = lambda c: pd.to_numeric(df[c], errors="coerce").fillna(0)
    y = pd.to_numeric(df["VAL_TOT"], errors="coerce")
    cols = [c for c in PROXIES if c in df.columns]
    corr = {c: round(y.corr(n(c)), 4) for c in cols}
    suma = n("VAL_SH") + n("VAL_SP") + n("VAL_UTI")
    extra = {"filas_con_diferencia_>0.01": int(((y - suma).abs() > 0.01).sum()),
             "razon_VAL_TOT/US_TOT_mediana": float((y / n("US_TOT").replace(0, float("nan"))).median()),
             "filas_VAL_UTI>0": int((n("VAL_UTI") > 0).sum())}
    pd.concat([pd.Series(corr, name="correlacion_con_VAL_TOT"),
               pd.Series(extra, name="otras_evidencias")], axis=1).to_csv(SALIDAS / "proxies_evidencia.csv")
    return corr, extra


def revisar_fechas(df):
    d = df.copy()
    fi = pd.to_datetime(d["DT_INTER"], format="%Y%m%d", errors="coerce")
    fs = pd.to_datetime(d["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    dias = (fs - fi).dt.days
    out = {"fechas_nulas": int(fi.isna().sum() + fs.isna().sum()),
           "salida_antes_de_ingreso": int((dias < 0).sum()),
           "DIAS_PERM_distinto_de_fechas": int((pd.to_numeric(d["DIAS_PERM"], errors="coerce") != dias).sum())}
    pd.Series(out).to_csv(SALIDAS / "calidad_fechas.csv", header=["valor"])
    return out


if __name__ == "__main__":
    raw = pd.read_parquet(DATA / "k35_all.parquet")
    print(auditar(raw)); print(revisar_fechas(raw)); print(evidencia_proxies(raw))
    df = build_features(raw)
    df.to_parquet(DATA / "k35_model.parquet", index=False)
    print("Guardado:", DATA / "k35_model.parquet", df.shape)
