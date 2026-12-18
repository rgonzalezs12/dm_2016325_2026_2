"""Construcción de variables e identificación de proxies"""

from __future__ import annotations

import numpy as np
import pandas as pd
from sklearn.model_selection import train_test_split

import comun
import config

CATALOGO = [
    ("N_AIH", "clave", "-", "texto", "SIH", "Número de la AIH (identifica la internación)"),
    ("VAL_TOT", "objetivo", "-", "numérica", "SIH", "Valor total pagado por el SUS (R$)"),
    ("edad", "paciente", "ingreso", "numérica", "SIH", "Edad en años (IDADE y COD_IDADE)"),
    ("grupo_edad", "paciente", "ingreso", "categórica", "SIH", "Grupo de edad"),
    ("sexo", "paciente", "ingreso", "categórica", "SIH", "Sexo"),
    ("raza_cor", "paciente", "ingreso", "categórica", "SIH", "Raza o color"),
    ("region_res", "municipio", "ingreso", "categórica", "SIH", "Región de residencia"),
    ("fuera_municipio", "municipio", "ingreso", "binaria", "SIH",
     "1 si se internó fuera de su municipio de residencia"),
    ("fuera_uf", "municipio", "ingreso", "binaria", "SIH", "1 si se internó fuera de su estado"),
    ("log_pob_mun_res", "municipio", "ingreso", "numérica", "IBGE",
     "Logaritmo de la población del municipio de residencia"),
    ("log_pob_mun_hosp", "municipio", "ingreso", "numérica", "IBGE",
     "Logaritmo de la población del municipio del hospital"),
    ("capital_hosp", "municipio", "ingreso", "binaria", "SIH", "1 si el hospital está en una capital"),
    ("uf_hosp", "hospital", "ingreso", "categórica", "SIH", "Estado del hospital"),
    ("region_hosp", "hospital", "ingreso", "categórica", "SIH", "Región del hospital"),
    ("cnes", "hospital", "ingreso", "categórica", "SIH", "Hospital (código CNES)"),
    ("nat_jur_grupo", "hospital", "ingreso", "categórica", "SIH",
     "Naturaleza jurídica del hospital (pública, empresarial, sin fines de lucro)"),
    ("gestao", "hospital", "ingreso", "categórica", "SIH", "Tipo de gestión (estatal o municipal)"),
    ("tp_unid", "hospital", "ingreso", "categórica", "CNES", "Tipo de establecimiento"),
    ("camas_total", "hospital", "ingreso", "numérica", "CNES", "Camas existentes en el hospital"),
    ("camas_uti", "hospital", "ingreso", "numérica", "CNES", "Camas de UCI en el hospital"),
    ("pct_camas_sus", "hospital", "ingreso", "numérica", "CNES", "Porcentaje de camas del SUS"),
    ("anio_inter", "internación", "ingreso", "numérica", "SIH", "Año de la internación"),
    ("mes_inter", "internación", "ingreso", "numérica", "SIH", "Mes de la internación"),
    ("dia_semana_inter", "internación", "ingreso", "categórica", "SIH",
     "Día de la semana de la internación"),
    ("car_int", "internación", "ingreso", "categórica", "SIH", "Carácter (electiva o urgencia)"),
    ("espec", "internación", "ingreso", "categórica", "SIH", "Especialidad de la cama"),
    ("proc_solic", "internación", "ingreso", "categórica", "SIH", "Procedimiento solicitado (SIGTAP)"),
    ("dx_sub", "internación", "ingreso", "categórica", "SIH", "Subcategoría del diagnóstico E66"),
    ("proc_rea", "internación", "alta", "categórica", "SIH", "Procedimiento realizado (SIGTAP)"),
    ("cambio_proc", "internación", "alta", "binaria", "SIH",
     "1 si el procedimiento realizado difiere del solicitado"),
    ("complex", "internación", "alta", "categórica", "SIH", "Complejidad del procedimiento"),
    ("financ", "internación", "alta", "categórica", "SIH", "Tipo de financiación (MAC o FAEC)"),
    ("faec_tp", "internación", "alta", "categórica", "SIH", "Subtipo de financiación FAEC"),
    ("dias_perm", "internación", "alta", "numérica", "SIH", "Días de permanencia"),
    ("uso_uti", "internación", "alta", "binaria", "SIH", "1 si usó UCI"),
    ("dias_uti", "internación", "alta", "numérica", "SIH", "Días en UCI"),
    ("uso_uti_int", "internación", "alta", "binaria", "SIH", "1 si usó unidad intermedia"),
    ("desenlace", "internación", "alta", "categórica", "SIH",
     "Desenlace (alta, transferencia, muerte, permanencia)"),
    ("muerte", "internación", "alta", "binaria", "SIH", "1 si murió en la internación"),
    ("n_diag_sec", "internación", "alta", "numérica", "SIH", "Número de diagnósticos secundarios"),
    ("cap_diag_sec1", "internación", "alta", "categórica", "SIH",
     "Capítulo CID-10 del primer diagnóstico secundario"),
    ("com_diabetes", "internación", "alta", "binaria", "SIH", "Diabetes como diagnóstico secundario"),
    ("com_hipertension", "internación", "alta", "binaria", "SIH",
     "Hipertensión como diagnóstico secundario"),
    ("com_apnea_sueno", "internación", "alta", "binaria", "SIH",
     "Apnea del sueño como diagnóstico secundario"),
    ("com_dislipidemia", "internación", "alta", "binaria", "SIH",
     "Dislipidemia como diagnóstico secundario"),
    ("com_higado_graso", "internación", "alta", "binaria", "SIH",
     "Hígado graso como diagnóstico secundario"),
    ("rezago_cobro", "internación", "alta", "numérica", "SIH",
     "Meses entre la salida y la competencia en que se pagó la AIH"),
    ("VAL_SH", "proxy", "-", "numérica", "SIH", "Valor de servicios hospitalarios"),
    ("VAL_SP", "proxy", "-", "numérica", "SIH", "Valor de servicios profesionales"),
    ("VAL_UTI", "proxy", "-", "numérica", "SIH", "Valor de UCI"),
    ("VAL_UCI", "proxy", "-", "numérica", "SIH", "Valor de UCI (nueva codificación)"),
    ("VAL_SH_FED", "proxy", "-", "numérica", "SIH", "Complemento federal de servicios hospitalarios"),
    ("VAL_SP_FED", "proxy", "-", "numérica", "SIH", "Complemento federal de servicios profesionales"),
    ("VAL_SH_GES", "proxy", "-", "numérica", "SIH", "Complemento del gestor de servicios hospitalarios"),
    ("VAL_SP_GES", "proxy", "-", "numérica", "SIH", "Complemento del gestor de servicios profesionales"),
    ("US_TOT", "proxy", "-", "numérica", "SIH", "Valor total en dólares"),
    ("QT_DIARIAS", "proxy", "-", "numérica", "SIH", "Cantidad de diarias pagadas"),
    ("DIAR_ACOM", "proxy", "-", "numérica", "SIH", "Diarias de acompañante pagadas"),
    ("grupo_estancia", "descriptiva", "-", "categórica", "SIH", "Días de permanencia agrupados"),
    ("tipo_uti", "descriptiva", "-", "categórica", "SIH", "Tipo de UCI utilizada"),
    ("grupo_proc", "descriptiva", "-", "categórica", "SIH",
     "Grupo del procedimiento realizado (bariátrica, plástica, múltiples, clínica, otra)"),
    ("uf_res", "descriptiva", "-", "categórica", "SIH", "Estado de residencia"),
    ("extremo_alto", "descriptiva", "-", "binaria", "SIH", "Costo extremo alto (escala log)"),
    ("competencia", "descriptiva", "-", "texto", "SIH", "Año y mes de competencia (AAAAMM)"),
]
CATALOGO_DF = pd.DataFrame(CATALOGO, columns=["variable", "grupo", "momento", "tipo", "fuente",
                                              "descripcion"])


def variables_de(momentos: tuple[str, ...]) -> list[str]:
    c = CATALOGO_DF
    return c.loc[c["momento"].isin(momentos), "variable"].tolist()


def categoricas() -> list[str]:
    return CATALOGO_DF.loc[CATALOGO_DF["tipo"] == "categórica", "variable"].tolist()


def proxies() -> list[str]:
    return CATALOGO_DF.loc[CATALOGO_DF["grupo"] == "proxy", "variable"].tolist()


# -- construcción de la base

def _texto(serie: pd.Series, sin_dato: str = "Sin información") -> pd.Series:
    s = serie.astype("string")
    s = s.mask(s.str.startswith("Código", na=False) | s.isna(), sin_dato)
    return s


def _poblacion(municipios: pd.Series, anios: pd.Series, poblacion: pd.DataFrame) -> pd.Series:
    pob = poblacion.copy()
    pob["cod_mun6"] = pob["cod_mun6"].astype(str)
    clave = pd.DataFrame({"cod_mun6": municipios.astype(str).str[:6].values,
                          "anio": anios.fillna(config.ANIOS_POBLACION[0]).clip(
                              min(config.ANIOS_POBLACION), max(config.ANIOS_POBLACION)).astype(int).values})
    unido = clave.merge(pob[["cod_mun6", "anio", "poblacion"]], on=["cod_mun6", "anio"], how="left")
    return pd.Series(unido["poblacion"].values, index=municipios.index)


def construir(df: pd.DataFrame, camas: pd.DataFrame, poblacion: pd.DataFrame) -> pd.DataFrame:
    out = pd.DataFrame(index=df.index)
    out["N_AIH"] = df["N_AIH"].astype("string")
    out["VAL_TOT"] = df["VAL_TOT"].astype(float)

    out["edad"] = df["EDAD_ANIOS"].astype(float).round(1)
    out["grupo_edad"] = pd.cut(out["edad"], [0, 18, 30, 40, 50, 60, 70, 200], right=False,
                               labels=["<18", "18-29", "30-39", "40-49", "50-59", "60-69", "70+"]
                               ).astype("string").fillna("Sin información")
    out["sexo"] = _texto(df["SEXO_DESC"], "Ignorado")
    out["raza_cor"] = _texto(df["RACA_COR_DESC"])

    out["uf_hosp"] = config.uf_de_municipio(df["MUNIC_MOV"]).fillna("Sin información")
    out["region_hosp"] = config.region_de_municipio(df["MUNIC_MOV"]).fillna("Sin información")
    out["uf_res"] = config.uf_de_municipio(df["MUNIC_RES"]).fillna("Sin información")
    out["region_res"] = config.region_de_municipio(df["MUNIC_RES"]).fillna("Sin información")
    out["capital_hosp"] = df["MUNIC_MOV"].astype("string").str[:6].isin(config.CAPITALES).astype(int)
    out["fuera_municipio"] = (df["MUNIC_RES"].astype("string").str[:6] !=
                              df["MUNIC_MOV"].astype("string").str[:6]).astype(int)
    out["fuera_uf"] = (out["uf_res"] != out["uf_hosp"]).astype(int)
    anio = df["DT_INTER"].dt.year
    out["log_pob_mun_res"] = np.log(_poblacion(df["MUNIC_RES"], anio, poblacion))
    out["log_pob_mun_hosp"] = np.log(_poblacion(df["MUNIC_MOV"], anio, poblacion))

    out["anio_inter"] = anio
    out["mes_inter"] = df["DT_INTER"].dt.month
    dias = ["lunes", "martes", "miércoles", "jueves", "viernes", "sábado", "domingo"]
    out["dia_semana_inter"] = df["DT_INTER"].dt.dayofweek.map(dict(enumerate(dias))).astype("string")
    competencia = df["ANO_CMPT"].astype(float) * 12 + df["MES_CMPT"].astype(float)
    salida = df["DT_SAIDA"].dt.year * 12 + df["DT_SAIDA"].dt.month
    out["rezago_cobro"] = competencia - salida
    out["competencia"] = (df["ANO_CMPT"].astype("Int64").astype("string") +
                          df["MES_CMPT"].astype("Int64").astype("string").str.zfill(2))

    car = _texto(df["CAR_INT_DESC"])
    out["car_int"] = car.where(car.isin(["Eletivo", "Urgência", "Sin información"]), "Accidente o lesión")
    out["espec"] = _texto(df["ESPEC_DESC"])
    out["proc_solic"] = df["PROC_SOLIC"].astype("string").str.strip().fillna("Sin información")
    out["proc_rea"] = df["PROC_REA"].astype("string").str.strip().fillna("Sin información")
    out["cambio_proc"] = (out["proc_solic"] != out["proc_rea"]).astype(int)
    out["grupo_proc"] = out["proc_rea"].map(config.grupo_procedimiento).astype("string")
    out["dx_sub"] = df["DIAG_PRINC"].astype("string").str[:4]
    out["complex"] = _texto(df["COMPLEX_DESC"])
    out["financ"] = _texto(df["FINANC_DESC"])
    out["faec_tp"] = _texto(df["FAEC_TP_DESC"], "No aplica")

    out["cnes"] = df["CNES"].astype("string")
    out["nat_jur_grupo"] = _texto(df["NAT_JUR_GRUPO"])
    out["gestao"] = _texto(df["GESTAO_DESC"])
    c = camas.copy()
    c["CNES"] = c["CNES"].astype(str).str.zfill(7)
    c = c.set_index("CNES")
    out["camas_total"] = out["cnes"].map(c["camas_total"]).astype(float)
    out["camas_uti"] = out["cnes"].map(c["camas_uti"]).astype(float)
    out["pct_camas_sus"] = (100 * out["cnes"].map(c["camas_sus"]).astype(float) /
                            out["camas_total"].replace(0, np.nan)).clip(0, 100)
    tp = c["tp_unid"].astype("string").pipe(config.normalizar_codigo).map(config.TP_UNID)
    out["tp_unid"] = out["cnes"].map(tp).astype("string").fillna("Sin información")

    out["dias_perm"] = df["DIAS_PERM"].astype(float)
    out["grupo_estancia"] = pd.cut(out["dias_perm"], [-1, 0, 1, 2, 4, 7, 14, 10_000],
                                   labels=["0", "1", "2", "3-4", "5-7", "8-14", "15+"]
                                   ).astype("string").fillna("Sin información")
    out["dias_uti"] = df["UTI_MES_TO"].astype(float).fillna(0)
    marca = config.normalizar_codigo(df["MARCA_UTI"])
    out["uso_uti"] = ((out["dias_uti"] > 0) | (marca.notna() & (marca != "0"))).astype(int)
    out["tipo_uti"] = _texto(df["MARCA_UTI_DESC"]).where(out["uso_uti"] == 1, "No usó UCI")
    out["uso_uti_int"] = (df["UTI_INT_TO"].astype(float).fillna(0) > 0).astype(int)
    out["desenlace"] = df["DESENLACE"].astype("string").fillna("Sin información")
    out["muerte"] = ((config.normalizar_codigo(df["MORTE"]) == "1") |
                     (out["desenlace"] == "Muerte")).astype(int)

    columnas_sec = [f"DIAGSEC{i}" for i in range(1, 10) if f"DIAGSEC{i}" in df.columns]
    secs = pd.DataFrame({c: config.limpiar_cid(df[c]) for c in columnas_sec}, index=df.index)
    out["n_diag_sec"] = secs.notna().sum(axis=1)
    primero = secs.bfill(axis=1).iloc[:, 0] if columnas_sec else pd.Series(pd.NA, index=df.index)
    out["cap_diag_sec1"] = config.capitulo_cid(primero).fillna("Sin diagnóstico secundario")
    for nombre, prefijos in config.COMORBILIDADES.items():
        tiene = pd.Series(False, index=df.index)
        for c in columnas_sec:
            tiene |= secs[c].str.startswith(prefijos, na=False)
        out[f"com_{nombre}"] = tiene.astype(int)

    for col, tabla in config.TRADUCCIONES.items():
        out[col] = out[col].replace(tabla)

    for c in proxies():
        out[c] = df[c].astype(float)
    out["extremo_alto"] = df["EXTREMO_ALTO"].astype(int)
    return out[[v for v in CATALOGO_DF["variable"] if v in out.columns]]


def escribir_diccionario(resumen: pd.DataFrame, n: int) -> None:
    nombres = {"clave": "Clave", "objetivo": "Variable objetivo", "paciente": "Paciente",
               "municipio": "Municipio", "hospital": "Hospital", "internación": "Internación",
               "proxy": "Candidatas a proxy (no entran al modelo final)",
               "descriptiva": "Solo para el análisis descriptivo"}
    lineas = [
        "# Diccionario de datos",
        "",
        "Base analítica `datos/procesados/base_analitica.parquet`: una fila por internación por "
        f"obesidad (CID-10 E66), con {comun.numero(n)} internaciones. Se genera con `variables.py` "
        "a partir del catálogo de ese archivo, y este documento también se genera desde ahí.",
        "",
        "- **Momento**: *ingreso* = se conoce al autorizar la internación; *alta* = se conoce al "
        "cerrar la cuenta. Los modelos al ingreso solo usan las primeras.",
        "- **Fuente**: SIH = SIH-RD de DATASUS; CNES = CNES-LT de diciembre de 2025; IBGE = "
        "población estimada (SIDRA, tabla 6579).",
        "",
    ]
    for grupo, nombre in nombres.items():
        g = resumen[resumen["grupo"] == grupo]
        if g.empty:
            continue
        lineas += [f"## {nombre}", "", "| Variable | Tipo | Momento | Fuente | Descripción | % faltante |",
                   "|---|---|---|---|---|---|"]
        for _, f in g.iterrows():
            falt = "" if pd.isna(f["pct_faltante"]) else f"{f['pct_faltante']:.1f}".replace(".", ",")
            lineas.append(f"| `{f['variable']}` | {f['tipo']} | {f['momento']} | {f['fuente']} | "
                          f"{f['descripcion']} | {falt} |")
        lineas.append("")
    lineas += [
        "## Otros archivos",
        "",
        "| Archivo | Contenido |",
        "|---|---|",
        "| `datos/sih_e66/RD<UF><AA><MM>.parquet` | Internaciones E66 de cada archivo SIH-RD, con sus "
        "114 columnas originales como texto |",
        "| `datos/procesados/base_limpia.parquet` | Base después de la limpieza (columnas originales "
        "convertidas, decodificadas con sufijo `_DESC`, edad en años, una fila por AIH) |",
        "| `datos/externos/cnes_camas.parquet` | Camas por establecimiento (CNES-LT) |",
        "| `datos/externos/poblacion_municipios.parquet` | Población estimada por municipio |",
        "| `resultados/descarga_manifiesto.csv` | Estado y filas de cada uno de los 648 archivos |",
        "| `diccionario_sih_rd.csv` | Descripción de las 114 variables originales del SIH-RD |",
        "",
    ]
    (config.CARPETA / "diccionario_datos.md").write_text("\n".join(lineas), encoding="utf-8")


def main_variables() -> pd.DataFrame:
    config.crear_carpetas()
    limpia = pd.read_parquet(config.PROCESADOS / "base_limpia.parquet")
    camas = pd.read_parquet(config.EXTERNOS / "cnes_camas.parquet")
    poblacion = pd.read_parquet(config.EXTERNOS / "poblacion_municipios.parquet")
    base = construir(limpia, camas, poblacion)
    base.to_parquet(config.PROCESADOS / "base_analitica.parquet", index=False)

    resumen = CATALOGO_DF.copy()
    resumen["pct_faltante"] = resumen["variable"].map(
        lambda v: round(100 * base[v].isna().mean(), 2) if v in base.columns else np.nan)
    resumen["valores_distintos"] = resumen["variable"].map(
        lambda v: int(base[v].nunique()) if v in base.columns else np.nan)
    resumen.to_csv(config.TABLAS / "variables_catalogo.csv", index=False)
    escribir_diccionario(resumen, len(base))

    print(f"Base analítica: {len(base):,} internaciones y {base.shape[1]} columnas")
    return base


# -- variables proxy

COMPLEMENTOS = ["VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"]

DECISIONES = {
    "VAL_SH": ("Eliminar", "Es una parte del valor total: lo contiene."),
    "VAL_SP": ("Eliminar", "Es una parte del valor total: lo contiene."),
    "US_TOT": ("Eliminar", "Es el mismo valor total expresado en dólares."),
    "VAL_UTI": ("Eliminar", "Es la parte del pago que corresponde a la UCI: contiene parte del costo."),
    "VAL_UCI": ("Eliminar", "Valor de cuidados intermedios: parte del pago."),
    "VAL_SH_FED": ("Eliminar", "Complemento que se suma al pago."),
    "VAL_SP_FED": ("Eliminar", "Complemento que se suma al pago."),
    "VAL_SH_GES": ("Eliminar", "Complemento que se suma al pago."),
    "VAL_SP_GES": ("Eliminar", "Complemento que se suma al pago."),
    "QT_DIARIAS": ("Eliminar", "Es una cantidad de pago (diarias pagadas): multiplicada por la "
                   "tarifa reconstruye parte del valor. La estancia ya está en días de permanencia."),
    "DIAR_ACOM": ("Eliminar", "Es una cantidad de pago (diarias de acompañante)."),
    "dias_perm": ("Conservar", "Es una característica clínica de la internación (cuánto duró), no un "
                  "valor pagado; el enunciado la pide como factor del costo. Se informa el modelo sin ella."),
    "dias_uti": ("Conservar", "Describe el uso de UCI, que el enunciado pide analizar como factor del "
                 "costo; no es un valor pagado. Como el SUS paga la UCI por día, se informa el modelo sin ella."),
    "proc_rea": ("Conservar", "Dice qué se hizo (la cirugía). Fija la tarifa base, pero no contiene el "
                 "pago; se compara con el modelo al ingreso, que usa el procedimiento solicitado."),
    "faec_tp": ("Conservar", "Dice por qué programa se financió la internación (se define al autorizarla, "
                "con la serie de AIH del programa). Algunos programas pagan un complemento, pero la "
                "variable no trae el valor: es una regla administrativa que el modelo debe aprender."),
}


def relaciones_exactas(df: pd.DataFrame) -> pd.DataFrame:
    combos = {
        "VAL_SH + VAL_SP": ["VAL_SH", "VAL_SP"],
        "VAL_SH + VAL_SP + VAL_UTI": ["VAL_SH", "VAL_SP", "VAL_UTI"],
        "VAL_SH + VAL_SP + complementos": ["VAL_SH", "VAL_SP"] + COMPLEMENTOS,
        "VAL_SH + VAL_SP + VAL_UTI + complementos": ["VAL_SH", "VAL_SP", "VAL_UTI"] + COMPLEMENTOS,
    }
    filas = []
    for nombre, cols in combos.items():
        cols = [c for c in cols if c in df.columns]
        suma = df[cols].fillna(0).sum(axis=1)
        dif = (df["VAL_TOT"] - suma).abs()
        filas.append({"relacion": f"VAL_TOT = {nombre}",
                      "pct_exacta_al_centavo": round(100 * (dif <= 0.01).mean(), 2),
                      "pct_diferencia_hasta_1_real": round(100 * (dif <= 1).mean(), 2),
                      "correlacion": round(float(np.corrcoef(df["VAL_TOT"], suma)[0, 1]), 4)})
    return pd.DataFrame(filas)


def correlaciones(df: pd.DataFrame, numericas: list[str], categoricas: list[str]) -> pd.DataFrame:
    filas = []
    total = ((df["VAL_TOT"] - df["VAL_TOT"].mean()) ** 2).sum()
    for c in numericas:
        if c not in df.columns:
            continue
        x = df[c].astype(float)
        fila = {"variable": c, "pct_distinto_de_cero": round(100 * (x.fillna(0) != 0).mean(), 2),
                "pearson": np.nan, "spearman": np.nan, "eta2": np.nan}
        if x.nunique() > 1:
            fila["pearson"] = round(float(x.corr(df["VAL_TOT"])), 4)
            fila["spearman"] = round(float(x.corr(df["VAL_TOT"], method="spearman")), 4)
        filas.append(fila)
    for c in categoricas:
        if c not in df.columns:
            continue
        medias = df.groupby(df[c].astype("string"))["VAL_TOT"].transform("mean")
        dentro = ((df["VAL_TOT"] - medias) ** 2).sum()
        filas.append({"variable": c, "pct_distinto_de_cero": np.nan, "pearson": np.nan,
                      "spearman": np.nan, "eta2": round(float(1 - dentro / total), 4)})
    return pd.DataFrame(filas)


def _ajustar(entrena, valida, columnas, categoricas):
    X_e, cats = comun.preparar_X(entrena, columnas, categoricas)
    X_v, _ = comun.preparar_X(valida, columnas, categoricas, cats)
    modelo = comun.ModeloLGBM(objetivo="log", n_estimators=400).fit(X_e, entrena["VAL_TOT"])
    return modelo, X_e, X_v


def con_y_sin(entrenamiento: pd.DataFrame) -> pd.DataFrame:
    entrena, valida = train_test_split(entrenamiento, test_size=0.2, random_state=config.SEMILLA)
    entrena = entrena.assign(volumen_hospital=comun.volumen_hospital(entrena, entrena))
    valida = valida.assign(volumen_hospital=comun.volumen_hospital(entrena, valida))
    final = variables_de(("ingreso", "alta")) + ["volumen_hospital"]
    ingreso = variables_de(("ingreso",)) + ["volumen_hospital"]
    cats = categoricas()
    experimentos = {
        "Modelo final (sin proxies)": final,
        "+ VAL_SH y VAL_SP": final + ["VAL_SH", "VAL_SP"],
        "+ US_TOT": final + ["US_TOT"],
        "+ VAL_UTI": final + ["VAL_UTI"],
        "+ complementos (FED y GES)": final + COMPLEMENTOS,
        "+ QT_DIARIAS": final + ["QT_DIARIAS"],
        "+ DIAR_ACOM": final + ["DIAR_ACOM"],
        "- dias_perm": [c for c in final if c != "dias_perm"],
        "- dias_uti y uso_uti": [c for c in final if c not in ("dias_uti", "uso_uti")],
        "- dias_perm, dias_uti y uso_uti": [c for c in final if c not in
                                            ("dias_perm", "dias_uti", "uso_uti")],
        "- proc_rea (queda proc_solic)": [c for c in final if c not in ("proc_rea", "cambio_proc")],
        "- faec_tp y financ": [c for c in final if c not in ("faec_tp", "financ")],
        "Solo variables conocidas al ingreso": ingreso,
    }
    filas = []
    for nombre, columnas in experimentos.items():
        columnas = [c for c in columnas if c in entrena.columns and entrena[c].notna().any()]
        modelo, _, X_v = _ajustar(entrena, valida, columnas, cats)
        filas.append({"experimento": nombre, "variables": len(columnas),
                      "wape_validacion": round(comun.wape(valida["VAL_TOT"], modelo.predict(X_v)), 2)})
    tabla = pd.DataFrame(filas)
    base = tabla.loc[0, "wape_validacion"]
    tabla["cambio_vs_final"] = (tabla["wape_validacion"] - base).round(2)
    return tabla


def shap_con_proxies(entrenamiento: pd.DataFrame, n_muestra: int = 3000) -> pd.DataFrame:
    entrena, valida = train_test_split(entrenamiento, test_size=0.2, random_state=config.SEMILLA)
    entrena = entrena.assign(volumen_hospital=comun.volumen_hospital(entrena, entrena))
    valida = valida.assign(volumen_hospital=comun.volumen_hospital(entrena, valida))
    columnas = variables_de(("ingreso", "alta")) + ["volumen_hospital"] + \
        [c for c in proxies() if c in entrena.columns and entrena[c].notna().any()]
    modelo, _, X_v = _ajustar(entrena, valida, columnas, categoricas())
    muestra = X_v.sample(min(n_muestra, len(X_v)), random_state=config.SEMILLA)
    contrib = modelo.modelo_.predict(muestra, pred_contrib=True)[:, :-1]
    peso = pd.Series(np.abs(contrib).mean(axis=0), index=muestra.columns)
    tabla = (100 * peso / peso.sum()).sort_values(ascending=False).round(2)
    tabla = tabla.rename_axis("variable").reset_index(name="pct_importancia_shap")
    tabla["es_candidata"] = tabla["variable"].isin(list(DECISIONES))
    tabla["wape_validacion_con_proxies"] = round(
        comun.wape(valida["VAL_TOT"], modelo.predict(X_v)), 2)
    return tabla


def tabla_decisiones(relaciones, corr, experimentos, shap_tabla) -> pd.DataFrame:
    corr = corr.set_index("variable")
    pesos = shap_tabla.set_index("variable")["pct_importancia_shap"]
    exp = experimentos.set_index("experimento")["cambio_vs_final"]
    exactas = relaciones.set_index("relacion")["pct_exacta_al_centavo"]
    experimento_de = {
        "VAL_SH": "+ VAL_SH y VAL_SP", "VAL_SP": "+ VAL_SH y VAL_SP", "US_TOT": "+ US_TOT",
        "VAL_UTI": "+ VAL_UTI", "VAL_SH_FED": "+ complementos (FED y GES)",
        "VAL_SP_FED": "+ complementos (FED y GES)", "VAL_SH_GES": "+ complementos (FED y GES)",
        "VAL_SP_GES": "+ complementos (FED y GES)", "QT_DIARIAS": "+ QT_DIARIAS",
        "DIAR_ACOM": "+ DIAR_ACOM", "dias_perm": "- dias_perm", "dias_uti": "- dias_uti y uso_uti",
        "proc_rea": "- proc_rea (queda proc_solic)", "faec_tp": "- faec_tp y financ",
    }
    filas = []
    for variable, (decision, justificacion) in DECISIONES.items():
        evidencia = []
        if variable in ("VAL_SH", "VAL_SP") or variable in COMPLEMENTOS:
            evidencia.append("VAL_SH + VAL_SP + complementos = VAL_TOT al centavo en "
                             f"{exactas.get('VAL_TOT = VAL_SH + VAL_SP + complementos', np.nan)} % "
                             "de las internaciones")
        if variable in corr.index and pd.notna(corr.loc[variable, "pearson"]):
            evidencia.append(f"correlación de Pearson {corr.loc[variable, 'pearson']}, "
                             f"Spearman {corr.loc[variable, 'spearman']}")
        elif variable in corr.index and pd.notna(corr.loc[variable, "eta2"]):
            evidencia.append(f"las medias por categoría explican {100 * corr.loc[variable, 'eta2']:.1f} % "
                             f"de la varianza del costo")
        elif variable in corr.index:
            evidencia.append("columna sin variación (siempre cero o vacía)")
        if variable in experimento_de and experimento_de[variable] in exp.index:
            evidencia.append(f"cambio del WAPE de validación ({experimento_de[variable]}): "
                             f"{exp[experimento_de[variable]]:+.2f} puntos")
        if variable in pesos.index:
            evidencia.append(f"{pesos[variable]} % del peso SHAP en el modelo con proxies")
        filas.append({"variable": variable, "decision": decision,
                      "evidencia": "; ".join(evidencia), "justificacion": justificacion})
    return pd.DataFrame(filas)


def main_proxies() -> pd.DataFrame:
    config.crear_carpetas()
    base = pd.read_parquet(config.PROCESADOS / "base_analitica.parquet")
    base["conjunto"] = comun.particion(base)
    entrenamiento = base[base["conjunto"] == "entrenamiento"].copy()

    relaciones = relaciones_exactas(entrenamiento)
    relaciones.to_csv(config.TABLAS / "proxies_relaciones.csv", index=False)
    numericas = [c for c in DECISIONES if c not in ("proc_rea", "faec_tp")]
    corr = correlaciones(entrenamiento, numericas, ["proc_rea", "proc_solic", "faec_tp", "cnes"])
    corr.to_csv(config.TABLAS / "proxies_correlaciones.csv", index=False)
    experimentos = con_y_sin(entrenamiento)
    experimentos.to_csv(config.TABLAS / "proxies_con_y_sin.csv", index=False)
    shap_tabla = shap_con_proxies(entrenamiento)
    decisiones = tabla_decisiones(relaciones, corr, experimentos, shap_tabla)
    decisiones.to_csv(config.TABLAS / "proxies_decisiones.csv", index=False)
    print(experimentos.to_string(index=False))
    return decisiones


def main() -> pd.DataFrame:
    main_variables()
    return main_proxies()


if __name__ == "__main__":
    main()
