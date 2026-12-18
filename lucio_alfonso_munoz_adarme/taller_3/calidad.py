"""Limpieza y calidad de la base SIH-RD E66"""

from __future__ import annotations

import re

import numpy as np
import pandas as pd

import config

NUMERICAS = [
    "UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL", "UTI_MES_TO", "UTI_INT_IN", "UTI_INT_AN",
    "UTI_INT_AL", "UTI_INT_TO", "DIAR_ACOM", "QT_DIARIAS", "VAL_SH", "VAL_SP", "VAL_SADT",
    "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG",
    "VAL_PED1AC", "VAL_TOT", "VAL_UTI", "US_TOT", "IDADE", "DIAS_PERM", "TOT_PT_SP",
    "NUM_FILHOS", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI",
]
FECHAS = ["DT_INTER", "DT_SAIDA", "NASC", "GESTOR_DT"]

IDENTIFICADORES = {
    "N_AIH": "Número de la AIH: clave de la internación (se conserva como clave, no entra al modelo)",
    "CGC_HOSP": "CNPJ del hospital: el hospital ya está identificado por CNES",
    "CNPJ_MANT": "CNPJ de la mantenedora: identificador administrativo",
    "CEP": "Código postal del paciente: dato personal, la residencia ya está en MUNIC_RES",
    "NASC": "Fecha de nacimiento: dato personal; solo se usa para verificar la edad",
    "CPF_AUT": "CPF del autorizador: identificador de una persona",
    "GESTOR_CPF": "CPF del gestor: identificador de una persona",
    "SEQUENCIA": "Secuencial del registro en la remesa: orden de envío",
    "REMESSA": "Número de la remesa: lote de envío",
    "INSC_PN": "Inscripción en el prenatal: identificador de la gestante",
    "AUD_JUST": "Texto libre de auditoría",
    "SIS_JUST": "Texto libre del establecimiento",
}

SE_CONSERVAN = {
    "CNES": "Identifica el hospital: se usa como categoría y para unir el CNES",
    "MUNIC_RES": "Municipio de residencia: se derivan UF, región, población y si se internó fuera",
    "MUNIC_MOV": "Municipio del hospital: se derivan UF, región, capital y población",
    "DT_INTER": "Fecha de internación: mes, día de la semana y coherencia de fechas",
    "DT_SAIDA": "Fecha de salida: coherencia de fechas",
    "DIAG_PRINC": "Diagnóstico principal: define la población y la subcategoría de E66",
    "ANO_CMPT": "Año de competencia: control de completitud y rezago de cobro",
    "MES_CMPT": "Mes de competencia: control de completitud y rezago de cobro",
    "VAL_TOT": "Variable objetivo",
    "IDENT": "Tipo de AIH: necesario para tratar las AIH repetidas",
}

CANDIDATAS_PROXY = [
    "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES",
    "VAL_SP_GES", "US_TOT", "QT_DIARIAS", "DIAR_ACOM", "TOT_PT_SP", "VAL_SADT", "VAL_RN",
    "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE", "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
]

_CERO = re.compile(r"^0+(\.0+)?$")


# -- carga y completitud

def cargar_crudos(carpeta=config.SIH_FILTRADO) -> pd.DataFrame:
    partes = []
    for ruta in sorted(carpeta.glob("RD*.parquet")):
        df = pd.read_parquet(ruta).astype("string")
        df["ARCHIVO"] = ruta.stem
        partes.append(df)
    return pd.concat(partes, ignore_index=True)


def completitud(manifiesto: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    esperado = pd.MultiIndex.from_product([config.UFS, config.ANIOS, config.MESES],
                                          names=["uf", "anio", "mes"]).to_frame(index=False)
    m = manifiesto[["uf", "anio", "mes", "estado", "filas_total", "filas_filtradas"]].copy()
    m[["anio", "mes"]] = m[["anio", "mes"]].astype(int)
    tabla = esperado.merge(m, on=["uf", "anio", "mes"], how="left")
    tabla["estado"] = tabla["estado"].fillna("sin descargar")
    ok = tabla["estado"] == "ok"
    resumen = pd.DataFrame([
        {"indicador": "Archivos esperados (27 UF x 24 meses)", "valor": len(tabla)},
        {"indicador": "Archivos procesados", "valor": int(ok.sum())},
        {"indicador": "Estados con los 24 meses", "valor":
            int(tabla[ok].groupby("uf").size().eq(len(config.ANIOS) * len(config.MESES)).sum())},
        {"indicador": "Meses con los 27 estados", "valor":
            int(tabla[ok].groupby(["anio", "mes"]).size().eq(len(config.UFS)).sum())},
        {"indicador": "Internaciones en los archivos completos (todas las causas)",
         "valor": int(pd.to_numeric(tabla["filas_total"], errors="coerce").sum())},
        {"indicador": "Internaciones con diagnóstico principal E66",
         "valor": int(pd.to_numeric(tabla["filas_filtradas"], errors="coerce").sum())},
        {"indicador": "Archivos con cero filas", "valor":
            int((pd.to_numeric(tabla["filas_total"], errors="coerce") == 0).sum())},
    ])
    return tabla, resumen


# -- perfil de columnas

def perfil_columnas(df: pd.DataFrame, diccionario: pd.DataFrame) -> pd.DataFrame:
    filas = []
    n = len(df)
    dic = diccionario.set_index("variable")
    for col in diccionario["variable"]:
        if col not in df.columns:
            filas.append({"variable": col, "presente": False, "pct_vacio": 100.0})
            continue
        s = df[col].astype("string").str.strip()
        vacio = s.isna() | (s == "")
        no_vacio = s[~vacio]
        cero = no_vacio.str.match(_CERO.pattern)
        frecuencias = no_vacio.value_counts()
        filas.append({
            "variable": col,
            "presente": True,
            "pct_vacio": round(100 * vacio.mean(), 2),
            "pct_cero": round(100 * cero.sum() / n, 2),
            "n_unicos": int(no_vacio.nunique()),
            "valor_frecuente": frecuencias.index[0] if len(frecuencias) else pd.NA,
            "pct_valor_frecuente": round(100 * frecuencias.iloc[0] / n, 2) if len(frecuencias) else 0,
        })
    p = pd.DataFrame(filas)
    p["grupo"] = p["variable"].map(dic["grupo"])
    p["descripcion"] = p["variable"].map(dic["descripcion"])
    p[["decision", "motivo"]] = p.apply(_decidir, axis=1, result_type="expand")
    return p


def _decidir(fila) -> tuple[str, str]:
    var, desc = fila["variable"], str(fila["descripcion"])
    if var == "N_AIH":
        return "conservar como clave", "Número de la AIH: identifica la internación; no entra al modelo"
    if var in SE_CONSERVAN:
        return "conservar", SE_CONSERVAN[var]
    if var in IDENTIFICADORES:
        return "eliminar (identificador)", IDENTIFICADORES[var]
    if not fila["presente"] or fila["pct_vacio"] >= 100:
        return "eliminar (vacía)", "No tiene ningún valor"
    if fila["pct_vacio"] + fila["pct_cero"] >= 100:
        return "eliminar (vacía)", "Solo tiene ceros o vacíos"
    if var in CANDIDATAS_PROXY:
        return "evaluar como proxy", "Valor o cantidad pagada: se revisa en la sección de proxies"
    if fila["n_unicos"] <= 1:
        return "eliminar (constante)", f"Un solo valor ({fila['valor_frecuente']})"
    if "descontinuado" in desc:
        return "eliminar (descontinuado)", "Campo descontinuado según la documentación"
    if fila["grupo"] in ("Planificación familiar", "Gestación"):
        return "eliminar (no aplica)", "Solo se llena en esterilización o gestación"
    if fila["pct_valor_frecuente"] >= 99.5:
        return "eliminar (casi constante)", (f"{fila['pct_valor_frecuente']} % de las filas "
                                             f"tienen el mismo valor")
    return "conservar", "Puede describir al paciente, al hospital o a la internación"


# -- tipos edad y fechas

def a_numero(serie: pd.Series) -> pd.Series:
    s = serie.astype("string").str.strip().str.replace(",", ".", regex=False)
    return pd.to_numeric(s, errors="coerce")


def a_fecha(serie: pd.Series) -> pd.Series:
    s = serie.astype("string").str.strip().str.replace(r"[^0-9]", "", regex=True).str[:8]
    return pd.to_datetime(s, format="%Y%m%d", errors="coerce")


def convertir_tipos(df: pd.DataFrame) -> pd.DataFrame:
    df = df.copy()
    for col in NUMERICAS:
        if col in df.columns:
            df[col] = a_numero(df[col])
    for col in FECHAS:
        if col in df.columns:
            df[col] = a_fecha(df[col])
    for col in ("ANO_CMPT", "MES_CMPT"):
        df[col] = a_numero(df[col]).astype("Int64")
    for col in ("MUNIC_RES", "MUNIC_MOV", "CNES"):
        df[col] = df[col].astype("string").str.strip()
    df["CNES"] = df["CNES"].str.zfill(7)
    df["IDENT"] = config.normalizar_codigo(df["IDENT"])
    df["DIAG_PRINC"] = config.limpiar_cid(df["DIAG_PRINC"])
    return df


def edad_en_anios(idade: pd.Series, cod_idade: pd.Series) -> pd.Series:
    idade = pd.to_numeric(idade, errors="coerce")
    cod = config.normalizar_codigo(cod_idade)
    edad = pd.Series(np.nan, index=idade.index, dtype="float64")
    edad = edad.mask(cod == "2", idade / 365.25)
    edad = edad.mask(cod == "3", idade / 12)
    edad = edad.mask(cod == "4", idade)
    edad = edad.mask(cod == "5", 100 + idade)
    return edad


def revisar_edad(df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    df = df.copy()
    df["EDAD_ANIOS"] = edad_en_anios(df["IDADE"], df["COD_IDADE"])
    edad_fechas = (df["DT_INTER"] - df["NASC"]).dt.days / 365.25
    dif = (df["EDAD_ANIOS"] - edad_fechas).abs()
    unidades = config.normalizar_codigo(df["COD_IDADE"]).map(config.COD_IDADE) \
        .replace(config.UNIDADES_EDAD).fillna("Sin dato")
    tabla = unidades.value_counts().rename_axis("unidad").reset_index(name="internaciones")
    tabla["tipo"] = "Unidad de COD_IDADE"
    extra = pd.DataFrame([
        {"tipo": "Revisión", "unidad": "Edad faltante", "internaciones": int(df["EDAD_ANIOS"].isna().sum())},
        {"tipo": "Revisión", "unidad": "Edad fuera de 0 a 115 años",
         "internaciones": int(((df["EDAD_ANIOS"] < 0) | (df["EDAD_ANIOS"] > 115)).sum())},
        {"tipo": "Revisión", "unidad": "Difiere más de 1 año de la edad calculada con NASC y DT_INTER",
         "internaciones": int((dif > 1).sum())},
        {"tipo": "Revisión", "unidad": "Coincide (diferencia de hasta 1 año)",
         "internaciones": int((dif <= 1).sum())},
    ])
    reemplazar = (df["EDAD_ANIOS"].isna() | (df["EDAD_ANIOS"] < 0) | (df["EDAD_ANIOS"] > 115)) & \
        edad_fechas.between(0, 115)
    df.loc[reemplazar, "EDAD_ANIOS"] = edad_fechas[reemplazar]
    extra = pd.concat([extra, pd.DataFrame([{"tipo": "Decisión", "unidad":
                       "Edad tomada de NASC y DT_INTER por faltar o ser imposible",
                       "internaciones": int(reemplazar.sum())}])])
    return df, pd.concat([tabla, extra], ignore_index=True)[["tipo", "unidad", "internaciones"]]


def revisar_fechas(df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    df = df.copy()
    dias_fechas = (df["DT_SAIDA"] - df["DT_INTER"]).dt.days
    dif = df["DIAS_PERM"] - dias_fechas
    fin_competencia = pd.to_datetime(dict(year=df["ANO_CMPT"], month=df["MES_CMPT"], day=1),
                                     errors="coerce") + pd.offsets.MonthEnd(0)
    df["DIAS_FECHAS"] = dias_fechas
    revision = {
        "DT_INTER faltante o inválida": df["DT_INTER"].isna(),
        "DT_SAIDA faltante o inválida": df["DT_SAIDA"].isna(),
        "DT_SAIDA anterior a DT_INTER": dias_fechas < 0,
        "DIAS_PERM igual a la diferencia de fechas": dif == 0,
        "DIAS_PERM difiere en 1 día": dif.abs() == 1,
        "DIAS_PERM difiere en más de 1 día": dif.abs() > 1,
        "DIAS_PERM faltante": df["DIAS_PERM"].isna(),
        "Internación iniciada antes de 2023": df["DT_INTER"] < "2023-01-01",
        "Salida posterior al mes de competencia": df["DT_SAIDA"] > fin_competencia,
    }
    tabla = pd.DataFrame([{"revision": k, "internaciones": int(v.fillna(False).sum())}
                          for k, v in revision.items()])
    tabla["porcentaje"] = (100 * tabla["internaciones"] / len(df)).round(2)
    return df, tabla


# -- AIH repetidas

SUMAR_EN_CONTINUACION = ["VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT",
                         "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES",
                         "UTI_MES_TO", "UTI_INT_TO", "DIAS_PERM", "QT_DIARIAS", "DIAR_ACOM"]


def tratar_repetidas(df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    columnas = [c for c in df.columns if c != "ARCHIVO"]
    exactas = df.duplicated(subset=columnas, keep="first")
    d = df.loc[~exactas].copy()
    d["_orden_ident"] = d["IDENT"].map({"1": 0}).fillna(1)
    d["_competencia"] = d["ANO_CMPT"].astype("float") * 100 + d["MES_CMPT"].astype("float")
    repetida = d["N_AIH"].duplicated(keep=False)
    unicas = d.loc[~repetida]
    grupos = d.loc[repetida]
    con_continuacion = grupos.groupby("N_AIH")["IDENT"].transform(lambda s: s.isin(["3", "5"]).any())

    cont = grupos.loc[con_continuacion].sort_values(["N_AIH", "_orden_ident", "_competencia"])
    if len(cont):
        base = cont.groupby("N_AIH", sort=False).first()
        sumas = cont.groupby("N_AIH", sort=False)[[c for c in SUMAR_EN_CONTINUACION
                                                    if c in cont.columns]].sum(min_count=1)
        ultimo = cont.sort_values(["N_AIH", "_competencia"]).groupby("N_AIH", sort=False)[
            ["COBRANCA", "MORTE", "ANO_CMPT", "MES_CMPT"]].last()
        base.update(sumas)
        base.update(ultimo)
        base["DT_INTER"] = cont.groupby("N_AIH")["DT_INTER"].min()
        base["DT_SAIDA"] = cont.groupby("N_AIH")["DT_SAIDA"].max()
        base["N_REGISTROS"] = cont.groupby("N_AIH").size()
        agregadas = base.reset_index()
    else:
        agregadas = d.iloc[0:0].assign(N_REGISTROS=pd.Series(dtype="int64"))

    repres = grupos.loc[~con_continuacion].sort_values(["N_AIH", "_competencia"])
    n_repres = repres.groupby("N_AIH").size()
    ultimas = repres.groupby("N_AIH", sort=False).tail(1).copy()
    ultimas["N_REGISTROS"] = ultimas["N_AIH"].map(n_repres)

    unicas = unicas.assign(N_REGISTROS=1)
    salida = pd.concat([unicas, agregadas, ultimas], ignore_index=True)
    salida = salida.drop(columns=["_orden_ident", "_competencia"])
    tabla = pd.DataFrame([
        {"caso": "Registros leídos", "registros": len(df), "aih": df["N_AIH"].nunique()},
        {"caso": "Filas idénticas eliminadas", "registros": int(exactas.sum()), "aih": pd.NA},
        {"caso": "AIH con un solo registro", "registros": len(unicas), "aih": len(unicas)},
        {"caso": "AIH con tramos de continuación o larga permanencia (se suman)",
         "registros": int(con_continuacion.sum()), "aih": cont["N_AIH"].nunique() if len(cont) else 0},
        {"caso": "AIH presentadas en más de una competencia (se deja la más reciente)",
         "registros": len(repres), "aih": repres["N_AIH"].nunique()},
        {"caso": "Internaciones resultantes", "registros": len(salida), "aih": salida["N_AIH"].nunique()},
    ])
    return salida, tabla


# -- costos nulos y extremos

def revisar_costos(df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame, pd.DataFrame]:
    v = df["VAL_TOT"]
    nulo = v.isna()
    cero = v == 0
    negativo = v < 0
    log_v = np.log(v.where(v > 0))
    grupo = df["PROC_REA"].astype("string")
    tamano = grupo.map(grupo.value_counts())
    q1 = log_v.groupby(grupo).transform(lambda s: s.quantile(0.25))
    q3 = log_v.groupby(grupo).transform(lambda s: s.quantile(0.75))
    g1, g3 = log_v.quantile([0.25, 0.75])
    q1 = q1.where(tamano >= 30, g1)
    q3 = q3.where(tamano >= 30, g3)
    alto = log_v > q3 + 3 * (q3 - q1)
    bajo = log_v < q1 - 3 * (q3 - q1)
    p999 = float(v[v > 0].quantile(0.999))
    tabla = pd.DataFrame([
        {"revision": "VAL_TOT faltante", "internaciones": int(nulo.sum())},
        {"revision": "VAL_TOT igual a 0", "internaciones": int(cero.sum())},
        {"revision": "VAL_TOT negativo", "internaciones": int(negativo.sum())},
        {"revision": "Extremo alto dentro de su procedimiento (Q3 + 3 RIC, escala log)",
         "internaciones": int(alto.sum())},
        {"revision": "Extremo bajo dentro de su procedimiento (Q1 - 3 RIC, escala log)",
         "internaciones": int(bajo.sum())},
        {"revision": f"Por encima del percentil 99,9 de toda la base (R$ {p999:,.0f})"
                     .replace(",", "."), "internaciones": int((v > p999).sum())},
    ])
    columnas = ["N_AIH", "VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "DIAS_PERM", "UTI_MES_TO",
                "PROC_REA", "CNES", "MUNIC_MOV", "COBRANCA", "ANO_CMPT", "MES_CMPT"]
    columnas = columnas + ["VAL_SH_FED", "VAL_SP_FED", "FAEC_TP"]
    extremos = df.loc[alto, [c for c in columnas if c in df.columns]] \
        .sort_values("VAL_TOT", ascending=False).head(30)
    limpia = df.loc[~(nulo | cero | negativo)].copy()
    limpia["EXTREMO_ALTO"] = alto.loc[limpia.index].fillna(False)
    return limpia, tabla, extremos


# -- decodificación

def decodificar_todo(df: pd.DataFrame) -> pd.DataFrame:
    df = df.copy()
    for col, tabla in config.TABLAS_SIH.items():
        if col in df.columns:
            df[f"{col}_DESC"] = config.decodificar(df[col], tabla)
    if "NAT_JUR" in df.columns:
        df["NAT_JUR_GRUPO"] = df["NAT_JUR"].astype("string").str.strip().str[:1] \
            .map(config.NAT_JUR_GRUPO)
    df["DESENLACE"] = config.normalizar_codigo(df["COBRANCA"]).map(config.grupo_cobranca)
    return df


# -- programa principal

def guardar(tabla: pd.DataFrame, nombre: str) -> None:
    tabla.to_csv(config.TABLAS / f"{nombre}.csv", index=False)


def main() -> pd.DataFrame:
    config.crear_carpetas()
    pasos = []
    manifiesto = pd.read_csv(config.MANIFIESTO, dtype={"uf": str})
    _, resumen_comp = completitud(manifiesto)
    guardar(resumen_comp, "calidad_completitud_resumen")

    crudo = cargar_crudos()
    pasos.append(("Registros con diagnóstico principal E66 en los 648 archivos", len(crudo)))
    diccionario = pd.read_csv(config.DICCIONARIO_SIH)
    perfil = perfil_columnas(crudo, diccionario)
    guardar(perfil, "calidad_columnas")

    df = convertir_tipos(crudo)
    df = decodificar_todo(df)

    df, _ = revisar_edad(df)
    df, _ = revisar_fechas(df)

    df, tabla_rep = tratar_repetidas(df)
    guardar(tabla_rep, "calidad_repetidas")
    pasos.append(("Internaciones después de tratar AIH repetidas", len(df)))

    invertidas = df["DT_SAIDA"] < df["DT_INTER"]
    df = df.loc[~invertidas.fillna(False)]
    pasos.append(("Sin internaciones con salida anterior a la entrada", len(df)))

    df, tabla_costos, _ = revisar_costos(df)
    guardar(tabla_costos, "calidad_costos")
    pasos.append(("Sin costos faltantes, cero o negativos (base limpia)", len(df)))

    guardar(pd.DataFrame(pasos, columns=["paso", "internaciones"]), "calidad_pasos")
    df.to_parquet(config.PROCESADOS / "base_limpia.parquet", index=False)
    print(f"Base limpia: {len(df):,} internaciones y {df.shape[1]} columnas")
    return df


if __name__ == "__main__":
    main()
