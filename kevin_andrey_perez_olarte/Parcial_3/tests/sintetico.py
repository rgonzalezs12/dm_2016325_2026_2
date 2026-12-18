"""Datos SINTÉTICOS solo para probar que el código corre. NO son datos del SUS y NUNCA se usan para reportar resultados."""
import numpy as np
import pandas as pd

import config

PROCS = {"0405030010": ("vitrectomía (sintético)", 1400.0), "0405030020": ("cerclaje/retinopexia (sintético)", 900.0),
         "0405030030": ("fotocoagulación (sintético)", 350.0), "0405030040": ("otro procedimiento (sintético)", 1100.0)}


def generar(n: int = 30000, semilla: int = 0) -> pd.DataFrame:
    r = np.random.default_rng(semilla)
    uf = r.choice(config.UFS, n)
    t = r.integers(1, 25, n)                                    # competencia 1..24
    anio, mes = 2024 + (t - 1) // 12, (t - 1) % 12 + 1
    proc = r.choice(list(PROCS), n, p=[.45, .3, .15, .1])
    base = np.array([PROCS[p][1] for p in proc])
    edad = np.clip(r.gamma(3.0, 9.0, n), 0, 95)
    dias = np.clip(np.round(r.gamma(2.0, 1.6, n) + (base > 1000) * 1.2), 1, 60).astype(int)
    uti = np.where(r.random(n) < 0.06, r.integers(1, 12, n), 0)
    hosp = r.integers(1, 300, n)
    ruido = r.lognormal(0, 0.12, n)
    val_sh = (0.6 * base + 85 * dias) * ruido
    val_sp = 0.3 * base * ruido
    val_uti = uti * 950.0
    tot = val_sh + val_sp + val_uti
    d = pd.DataFrame({
        "N_AIH": [f"{35000000000 + i}" for i in range(n)], "UF_DESCARGA": uf, "ANO_DESCARGA": anio.astype(str),
        "MES_DESCARGA": mes.astype(str), "ANO_CMPT": anio.astype(str), "MES_CMPT": [f"{m:02d}" for m in mes],
        "DIAG_PRINC": r.choice(["H330", "H331", "H332", "H333", "H334", "H335"], n, p=[.45, .05, .1, .1, .2, .1]),
        "PROC_REA": proc, "PROC_SOLIC": proc, "SEXO": r.choice(["1", "3"], n), "RACA_COR": r.choice(["01", "02", "03", "04", "99"], n),
        "CAR_INT": r.choice(["01", "02"], n, p=[.7, .3]), "ESPEC": r.choice(["01", "03"], n, p=[.9, .1]),
        "COMPLEX": "02", "IDENT": "1", "MORTE": np.where(r.random(n) < 0.004, "1", "0"),
        "IDADE": edad.round().astype(int).astype(str), "COD_IDADE": "4", "DIAS_PERM": dias.astype(str),
        "UTI_MES_TO": uti.astype(str), "UTI_INT_TO": "0", "MUNIC_RES": r.integers(110000, 119999, n).astype(str),
        "CNES": pd.Series(hosp).astype(str).str.zfill(7).to_numpy(), "DIAGSEC1": r.choice(["", "", "", "E119", "I10", "J189"], n),
        "VAL_SH": val_sh.round(2).astype(str), "VAL_SP": val_sp.round(2).astype(str), "VAL_UTI": val_uti.round(2).astype(str),
        "VAL_SADT": "0", "VAL_RN": "0", "VAL_ACOMP": "0", "VAL_ORTP": "0", "VAL_SANGUE": "0", "VAL_SADTSR": "0",
        "VAL_TRANSP": "0", "VAL_OBSANG": "0", "VAL_PED1AC": "0",
        "VAL_TOT": tot.round(2).astype(str), "US_TOT": (tot / 5.4).round(2).astype(str),
        "TOT_PT_SP": (val_sp * 3).round(0).astype(str), "CPF_AUT": "", "NACIONAL": "10", "CGC_HOSP": pd.Series(hosp).astype(str).str.zfill(14).to_numpy(),
    })
    d["MUNIC_MOV"] = np.where(r.random(n) < 0.85, d["MUNIC_RES"], (r.integers(110000, 119999, n)).astype(str))
    d["DT_INTER"] = [f"{a}{m:02d}{r.integers(1, 28):02d}" for a, m in zip(anio, mes)]
    ini = pd.to_datetime(d["DT_INTER"], format="%Y%m%d")
    d["DT_SAIDA"] = (ini + pd.to_timedelta(dias, unit="D")).dt.strftime("%Y%m%d")
    # ---- problemas de calidad inyectados ----
    k = r.choice(n, 150, replace=False); d.loc[k, "DIAS_PERM"] = (dias[k] + 5).astype(str)          # DIAS_PERM incoherente
    k = r.choice(n, 40, replace=False); d.loc[k, "DT_SAIDA"] = (ini.iloc[k] - pd.to_timedelta(2, unit="D")).dt.strftime("%Y%m%d")
    k = r.choice(n, 60, replace=False); d.loc[k, "IDADE"] = "6"; d.loc[k, "COD_IDADE"] = "3"      # 6 meses
    k = r.choice(n, 30, replace=False); d.loc[k, "VAL_TOT"] = "0"                                  # costo cero
    k = r.choice(n, 5, replace=False); d.loc[k, "VAL_TOT"] = "250000.00"                           # extremos
    dup = d.sample(80, random_state=1)
    d = pd.concat([d, dup], ignore_index=True)                                                    # duplicados exactos
    cont = d.sample(50, random_state=2).copy(); cont["IDENT"] = "5"; cont["VAL_TOT"] = "500.00"; cont["VAL_SH"] = "500.00"
    d = pd.concat([d, cont], ignore_index=True)                                                   # continuación (misma N_AIH)
    return d.sample(frac=1, random_state=3).reset_index(drop=True)
