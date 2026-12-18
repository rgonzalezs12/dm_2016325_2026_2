"""Calidad de datos, limpieza, construcción de variables y evidencia de proxies."""
import json
import pandas as pd
from config import *
import sihlib as S

raw = S.load_raw()
manifest = pd.read_csv(DATA_RAW / "_manifest.csv")

# 1) completitud 27 UF x 24 meses
mat, comp = S.completeness(manifest)
mat.to_csv(TAB / "completitud_uf_mes.csv"); json.dump(comp, open(TAB / "completitud_resumen.json", "w"), indent=1)
print("Completitud:", comp)
n_total_I83 = len(raw)
assert n_total_I83 >= 10_000, f"Solo {n_total_I83} internaciones: el taller exige >= 10.000"

# 2) auditoría de columnas (vacías, constantes, identificadores, descontinuadas)
audit = S.column_audit(raw); audit.to_csv(TAB / "auditoria_columnas.csv", index=False)

# 3) limpieza
clean, log = S.clean(raw); log.to_csv(TAB / "bitacora_limpieza.csv", index=False); print(log)

# 4) valores extremos de VAL_TOT (se reportan, no se eliminan)
q = clean["VAL_TOT"].quantile([.5, .9, .99, .999, 1]); q.to_csv(TAB / "cuantiles_valtot.csv")
iqr = clean["VAL_TOT"].quantile(.75) - clean["VAL_TOT"].quantile(.25)
lim = clean["VAL_TOT"].quantile(.75) + 3 * iqr
pd.Series({"limite_extremo_Q3+3IQR": lim, "n_extremos": int((clean.VAL_TOT > lim).sum()),
           "pct_extremos": 100 * (clean.VAL_TOT > lim).mean()}).to_csv(TAB / "extremos_valtot.csv")

# 5) variables y proxies
X = S.build_features(clean)
X["fecha_ingreso"] = clean["DT_INTER"].values
X["dias_inconsistente"] = clean["dias_inconsistente"].values
X["ANO_CMPT"] = clean["ANO_CMPT"].values; X["MES_CMPT"] = clean["MES_CMPT"].values
ev, ident = S.proxy_evidence(clean, X)
ev.to_csv(TAB / "proxies_evidencia.csv", index=False); ident.to_csv(TAB / "proxies_identidades.csv")
print(ev); print(ident)

# 6) faltantes de la base analítica (para el análisis descriptivo)
X.drop(columns=S.MONETARY, errors="ignore").isna().mean().mul(100).round(2).rename("pct_faltante") \
    .to_csv(TAB / "faltantes_base_analitica.csv")
X.to_parquet(DATA_PROC / "i83_analitica.parquet", index=False)
print("Base analítica:", X.shape)
