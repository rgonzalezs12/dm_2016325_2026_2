"""03_limpieza.py

Calidad de datos, limpieza y construcción de variables de las internaciones
por fractura de fémur (S72) descargadas con 01_descarga.R.

Entrada:  datos/crudos/S72_<UF>_<AAAAMM>.csv.gz
          datos/cnes_camas.csv (opcional, de 02_cnes_camas.R)
Salida:   datos/procesados/fractura_femur.parquet
          salidas/tablas/*.csv y salidas/tablas/flujo_limpieza.json

Uso: python 03_limpieza.py   (desde la carpeta taller_3)
"""

import json
import re
from pathlib import Path

import numpy as np
import pandas as pd

import funciones as fn

CRUDOS = Path("datos/crudos")
PROCESADOS = Path("datos/procesados")
TABLAS = Path("salidas/tablas")
PROCESADOS.mkdir(parents=True, exist_ok=True)
TABLAS.mkdir(parents=True, exist_ok=True)

flujo = {}   # número de registros después de cada decisión

# --------------------------------------------------------------------------
# 1. Lectura de los 648 archivos (27 estados x 24 meses)
# --------------------------------------------------------------------------

archivos = sorted(CRUDOS.glob("S72_*.csv.gz"))
if not archivos:
    raise SystemExit("No hay archivos en datos/crudos. Corra primero 01_descarga.R")

partes = []
for a in archivos:
    m = re.match(r"S72_([A-Z]{2})_(\d{4})(\d{2})\.csv\.gz", a.name)
    d = pd.read_csv(a, dtype=str, keep_default_na=False, na_values=[""], encoding="cp850")
    d["archivo_uf"], d["archivo_anio"], d["archivo_mes"] = m.group(1), int(m.group(2)), int(m.group(3))
    partes.append(d)
crudos = pd.concat(partes, ignore_index=True)
flujo["registros_descargados"] = len(crudos)

# --------------------------------------------------------------------------
# 2. Completitud: 27 estados x 24 meses
# --------------------------------------------------------------------------

ufs = sorted(fn.UF_IBGE.values())
esperado = pd.MultiIndex.from_product([ufs, [2024, 2025], range(1, 13)],
                                      names=["uf", "anio", "mes"]).to_frame(index=False)
conteo = (crudos.groupby(["archivo_uf", "archivo_anio", "archivo_mes"]).size()
          .rename("registros").reset_index()
          .rename(columns={"archivo_uf": "uf", "archivo_anio": "anio", "archivo_mes": "mes"}))
completitud = esperado.merge(conteo, how="left", on=["uf", "anio", "mes"])
completitud["archivo_presente"] = completitud.apply(
    lambda r: (CRUDOS / f"S72_{r.uf}_{r.anio}{r.mes:02d}.csv.gz").exists(), axis=1)
completitud["registros"] = completitud["registros"].fillna(0).astype(int)
completitud.to_csv(TABLAS / "completitud_uf_mes.csv", index=False)
flujo["archivos_esperados"] = len(esperado)
flujo["archivos_presentes"] = int(completitud["archivo_presente"].sum())
flujo["uf_mes_sin_registros"] = int((completitud["registros"] == 0).sum())

# --------------------------------------------------------------------------
# 3. Auditoría de columnas: vacías, constantes, identificadores
# --------------------------------------------------------------------------

diccionario = pd.read_csv("diccionario_sih_rd.csv")
numericas = diccionario.loc[diccionario["tipo"] == "Numérico", "variable"].tolist()

identificadores = ["N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "NASC", "CPF_AUT", "GESTOR_CPF",
                   "SEQUENCIA", "REMESSA", "INSC_PN", "SEQ_AIH5", "AUD_JUST", "SIS_JUST",
                   "NUM_PROC", "UF_ZI", "GESTOR_DT"]
proxies = ["VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "VAL_SH_FED", "VAL_SP_FED",
           "VAL_SH_GES", "VAL_SP_GES", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP",
           "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "TOT_PT_SP"]

filas = []
for col in diccionario["variable"]:
    if col not in crudos.columns:
        filas.append({"variable": col, "presente": False})
        continue
    s = crudos[col]
    s_txt = s.astype("string").str.strip()
    vacio = s.isna() | (s_txt == "")
    if col in numericas:
        num = pd.to_numeric(s, errors="coerce")
        vacio = vacio | num.fillna(0).eq(0)
    n_unicos = s_txt[~(s.isna() | (s_txt == ""))].nunique()
    filas.append({"variable": col, "presente": True,
                  "pct_vacio_o_cero": round(100 * vacio.mean(), 2),
                  "valores_distintos": int(n_unicos)})
columnas = pd.DataFrame(filas).merge(diccionario, on="variable", how="left")


def decision(r):
    if not r["presente"]:
        return "No viene en los archivos"
    if r["variable"] == "VAL_TOT":
        return "Variable objetivo"
    if r["variable"] in proxies:
        return "Proxy del costo: no se usa en el modelo"
    if r["pct_vacio_o_cero"] >= 99.5 or r["valores_distintos"] <= 1:
        return "Vacía o constante: se elimina"
    if r["variable"] in identificadores:
        return "Identificador: no se usa en el modelo"
    if r["grupo"] in ("Planificación familiar", "Gestación"):
        return "Solo aplica a otros tipos de internación: se elimina"
    return "Se conserva"


columnas["decision"] = columnas.apply(decision, axis=1)
columnas.to_csv(TABLAS / "auditoria_columnas.csv", index=False)

# --------------------------------------------------------------------------
# 4. Tipos de datos
# --------------------------------------------------------------------------

df = crudos.copy()
for col in numericas:
    if col in df.columns:
        df[col] = pd.to_numeric(df[col], errors="coerce")

# --------------------------------------------------------------------------
# 5. Registros repetidos de una misma internación (N_AIH)
# --------------------------------------------------------------------------

vars_presentes = [c for c in diccionario["variable"] if c in df.columns]
flujo["filas_identicas"] = int(df.duplicated(subset=vars_presentes).sum())
df = df.drop_duplicates(subset=vars_presentes)

ident = df["IDENT"].astype("string").str.strip()
flujo["aih_tipo_5_larga_permanencia"] = int((ident == "5").sum())
flujo["aih_tipo_3_continuacion"] = int((ident == "3").sum())
df = df[ident.isin(["1"]) | ident.isna()]   # se conserva la AIH principal

df["competencia"] = df["ANO_CMPT"].fillna(0).astype(int) * 100 + df["MES_CMPT"].fillna(0).astype(int)
repetidas = df["N_AIH"].duplicated(keep=False)
flujo["registros_con_n_aih_repetido"] = int(repetidas.sum())
flujo["n_aih_repetidos"] = int(df.loc[repetidas, "N_AIH"].nunique())
# una AIH puede reprocesarse en un mes posterior (corrección o reapresentación):
# se conserva la versión de la competencia más reciente
df = df.sort_values("competencia").drop_duplicates("N_AIH", keep="last")
flujo["despues_de_duplicados"] = len(df)

# --------------------------------------------------------------------------
# 6. Edad en años
# --------------------------------------------------------------------------

cod_idade = df["COD_IDADE"].astype("string").str.strip()
idade = df["IDADE"]
df["edad"] = np.select(
    [cod_idade == "2", cod_idade == "3", cod_idade == "4", cod_idade == "5"],
    [idade / 365.25, idade / 12, idade, 100 + idade],
    default=np.nan,
)
df.loc[(df["edad"] < 0) | (df["edad"] > 120), "edad"] = np.nan
flujo["edad_faltante"] = int(df["edad"].isna().sum())
df["grupo_edad"] = pd.cut(df["edad"], [-0.1, 17, 39, 59, 69, 79, 89, 130],
                          labels=["0-17", "18-39", "40-59", "60-69", "70-79", "80-89", "90+"])

# --------------------------------------------------------------------------
# 7. Fechas y días de permanencia
# --------------------------------------------------------------------------

df["fecha_inter"] = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
df["fecha_salida"] = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
df["dias_calculados"] = (df["fecha_salida"] - df["fecha_inter"]).dt.days
df["dias_coherentes"] = df["dias_calculados"] == df["DIAS_PERM"]

flujo["fechas_invalidas"] = int(df[["fecha_inter", "fecha_salida"]].isna().any(axis=1).sum())
flujo["salida_antes_de_inter"] = int((df["dias_calculados"] < 0).sum())
flujo["pct_dias_coherentes"] = round(100 * df["dias_coherentes"].mean(), 2)
flujo["dif_dias_mediana_incoherentes"] = float(
    (df["DIAS_PERM"] - df["dias_calculados"])[~df["dias_coherentes"]].median()
) if (~df["dias_coherentes"]).any() else 0.0

df = df[df["fecha_inter"].notna() & df["fecha_salida"].notna() & (df["dias_calculados"] >= 0)]
# las fechas son el registro primario; DIAS_PERM se recalcula a partir de ellas
df["dias_estancia"] = df["dias_calculados"]
flujo["despues_de_fechas"] = len(df)

# --------------------------------------------------------------------------
# 8. Costo: valores nulos y extremos de VAL_TOT
# --------------------------------------------------------------------------

flujo["val_tot_nulo_o_cero"] = int((df["VAL_TOT"].isna() | (df["VAL_TOT"] <= 0)).sum())
df = df[df["VAL_TOT"] > 0]

log_val = np.log(df["VAL_TOT"])
q1, q3 = log_val.quantile([0.25, 0.75])
df["costo_extremo"] = (log_val > q3 + 3 * (q3 - q1)) | (log_val < q1 - 3 * (q3 - q1))
flujo["costos_extremos"] = int(df["costo_extremo"].sum())
flujo["registros_finales"] = len(df)
# los extremos se conservan: son pagos reales (estancias largas, UCI,
# complicaciones). El modelo se ajusta en escala logarítmica para que no
# dominen el entrenamiento.

# --------------------------------------------------------------------------
# 9. Decodificación y construcción de variables
# --------------------------------------------------------------------------

df["sexo"] = fn.decodificar(df["SEXO"], fn.SEXO)
df["raza_color"] = fn.decodificar(df["RACA_COR"], fn.RACA_COR)
df["caracter_inter"] = fn.decodificar(df["CAR_INT"], fn.CAR_INT)
df["especialidad"] = fn.decodificar(df["ESPEC"], fn.ESPEC)
df["complejidad"] = fn.decodificar(df["COMPLEX"], fn.COMPLEX)
df["naturaleza"] = df["NAT_JUR"].astype("string").str.strip().str[0].map(fn.NAT_JUR_GRUPO).fillna("Otro / sin dato")
df["gestion"] = df["GESTAO"].astype("string").str.strip().fillna("Sin dato")
df["desenlace"] = fn.desenlace(df["COBRANCA"])
df["murio"] = (pd.to_numeric(df["MORTE"], errors="coerce").fillna(0) == 1).astype(int)

df["dias_uci"] = df["UTI_MES_TO"].fillna(0)
df["uso_uci"] = (df["dias_uci"] > 0).astype(int)
df["tipo_uci"] = fn.tipo_uci(df["MARCA_UTI"])

mov = df["MUNIC_MOV"].astype("string").str.strip()
res = df["MUNIC_RES"].astype("string").str.strip()
df["uf"] = mov.str[:2].map(fn.UF_IBGE).fillna(df["archivo_uf"])
df["region"] = mov.str[0].map(fn.REGION_IBGE).fillna("Sin dato")
df["fuera_municipio"] = (mov != res).fillna(False).astype(int)
df["fuera_estado"] = (mov.str[:2] != res.str[:2]).fillna(False).astype(int)

df["anio"] = df["fecha_inter"].dt.year
df["mes"] = df["fecha_inter"].dt.month
df["dia_semana"] = df["fecha_inter"].dt.dayofweek.map(
    {0: "Lunes", 1: "Martes", 2: "Miércoles", 3: "Jueves", 4: "Viernes", 5: "Sábado", 6: "Domingo"})
df["fin_de_semana"] = (df["fecha_inter"].dt.dayofweek >= 5).astype(int)

diag = df["DIAG_PRINC"].astype("string").str.strip().str.upper()
df["subcategoria_s72"] = diag.str[3].map(fn.S72_SUBCAT).fillna("Parte no especificada")

sec = [c for c in [f"DIAGSEC{i}" for i in range(1, 10)] if c in df.columns]
sec_validos = df[sec].apply(lambda s: s.astype("string").str.strip().replace({"": pd.NA, "0000": pd.NA}))
df["n_diag_secundarios"] = sec_validos.notna().sum(axis=1)
df["tiene_diag_secundario"] = (df["n_diag_secundarios"] > 0).astype(int)
df["capitulo_diag_sec1"] = fn.capitulo_cie(sec_validos[sec[0]]) if sec else "Sin diagnóstico secundario"
df["caida_registrada"] = sec_validos.apply(
    lambda s: s.str.match(r"^W(0\d|1\d)", na=False)).any(axis=1).astype(int)

df["procedimiento"] = df["PROC_REA"].astype("string").str.strip()
df["proc_grupo"] = df["procedimiento"].str[:6]     # grupo + subgrupo + forma SIGTAP
df["proc_cambiado"] = (df["PROC_REA"] != df["PROC_SOLIC"]).fillna(False).astype(int)
df["acompanante"] = (df["DIAR_ACOM"].fillna(0) > 0).astype(int)
df["infeccion_hosp"] = (df["INFEHOSP"].astype("string").str.strip() == "1").fillna(False).astype(int)

# volumen del hospital: internaciones S72 por establecimiento en el período
df["CNES"] = df["CNES"].astype("string").str.strip()
df["volumen_hospital"] = df.groupby("CNES")["N_AIH"].transform("count")

# camas del establecimiento (CNES-LT), si se descargó
archivo_cnes = Path("datos/cnes_camas.csv")
if archivo_cnes.exists():
    camas = pd.read_csv(archivo_cnes, dtype={"CNES": str})
    camas["CNES"] = camas["CNES"].str.strip().str.zfill(7)
    df["CNES"] = df["CNES"].str.zfill(7)
    df = df.merge(camas, on="CNES", how="left")
    flujo["pct_con_camas_cnes"] = round(100 * df["camas_total"].notna().mean(), 2)
else:
    df["camas_total"] = np.nan
    df["camas_uci"] = np.nan

# --------------------------------------------------------------------------
# 10. Guardado
# --------------------------------------------------------------------------

conservar = [c for c in columnas.loc[columnas["decision"].isin(
    ["Se conserva", "Variable objetivo", "Proxy del costo: no se usa en el modelo"]), "variable"]
    if c in df.columns]
derivadas = ["edad", "grupo_edad", "fecha_inter", "fecha_salida", "dias_calculados",
             "dias_coherentes", "dias_estancia", "costo_extremo", "sexo", "raza_color",
             "caracter_inter", "especialidad", "complejidad", "naturaleza", "gestion",
             "desenlace", "murio", "dias_uci", "uso_uci", "tipo_uci", "uf", "region",
             "fuera_municipio", "fuera_estado", "anio", "mes", "dia_semana", "fin_de_semana",
             "subcategoria_s72", "n_diag_secundarios", "tiene_diag_secundario",
             "capitulo_diag_sec1", "caida_registrada", "procedimiento", "proc_grupo",
             "proc_cambiado", "acompanante", "infeccion_hosp", "volumen_hospital",
             "camas_total", "camas_uci", "competencia", "N_AIH"]
salida = df[list(dict.fromkeys(conservar + derivadas))].reset_index(drop=True)
salida.to_parquet(PROCESADOS / "fractura_femur.parquet", index=False)

with open(TABLAS / "flujo_limpieza.json", "w", encoding="utf-8") as f:
    json.dump(flujo, f, ensure_ascii=False, indent=2)

print(json.dumps(flujo, ensure_ascii=False, indent=2))
print("Base final:", salida.shape)
