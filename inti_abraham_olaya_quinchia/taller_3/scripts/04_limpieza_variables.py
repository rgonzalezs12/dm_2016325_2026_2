"""
04_limpieza_variables.py
========================
Limpieza de la población de estudio (neumonía, CIE-10 J12-J18) y construcción
de variables. Cada decisión queda registrada en una bitácora.

Entrada : data/interim/neumonia_raw.parquet  (salida de 02)
          data/external/*.parquet           (salida de 03)
Salidas : data/processed/neumonia.parquet          base limpia, una fila por internación
          resultados/tablas/clasificacion_columnas.csv  decisión sobre las 113 columnas
          resultados/tablas/bitacora_limpieza.csv       filas antes/después de cada paso
          resultados/tablas/calidad_*.csv               evidencias de calidad de datos
"""
from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

BASE = Path(__file__).resolve().parents[1]
INTERIM = BASE / "data" / "interim"
EXT = BASE / "data" / "external"
PROC = BASE / "data" / "processed"
TABLAS = BASE / "resultados" / "tablas"

bitacora: list[dict] = []


def log(paso: str, antes: int, despues: int, detalle: str) -> None:
    bitacora.append(dict(paso=paso, filas_antes=antes, filas_despues=despues,
                         eliminadas=antes - despues, detalle=detalle))
    print(f"- {paso}: {antes:,} -> {despues:,}  ({detalle})")


# ---------------------------------------------------------------------------
# 1. Clasificación de las columnas
# ---------------------------------------------------------------------------
IDENTIFICADORES = {
    "N_AIH": "Número de la AIH: se usa para detectar registros repetidos y luego se descarta",
    "CNES": "Código del hospital: se conserva solo como llave para unir el CNES y para el historial del hospital",
    "CGC_HOSP": "CNPJ del hospital: redundante con CNES",
    "CNPJ_MANT": "CNPJ de la mantenedora: identificador",
    "CEP": "Código postal del paciente: dato cuasi-identificador; se usa MUNIC_RES",
    "NASC": "Fecha de nacimiento: dato personal; solo se usa para validar la edad",
    "CPF_AUT": "CPF del autorizador: identificador (vacío)",
    "GESTOR_CPF": "CPF del gestor: identificador",
    "INSC_PN": "Inscripción prenatal: identificador",
    "SEQUENCIA": "Secuencial del registro en el lote: administrativo",
    "REMESSA": "Nombre del lote enviado: administrativo",
    "NUM_PROC": "Número de procesamiento: descontinuado",
    "ARCHIVO": "Archivo de origen: control interno",
}
PROXY_MONETARIAS = {
    "VAL_SH": "Componente del costo: VAL_TOT = VAL_SH + VAL_SP",
    "VAL_SP": "Componente del costo: VAL_TOT = VAL_SH + VAL_SP",
    "VAL_UTI": "Valor de UCI en reales: está contenido en VAL_SH",
    "VAL_UCI": "Valor de UCI coronaria/neonatal en reales",
    "US_TOT": "Es VAL_TOT expresado en dólares",
    "VAL_SH_FED": "Complemento federal del valor (reales)",
    "VAL_SP_FED": "Complemento federal del valor (reales)",
    "VAL_SH_GES": "Complemento del gestor (reales)",
    "VAL_SP_GES": "Complemento del gestor (reales)",
    "TOT_PT_SP": "Puntos de servicios profesionales (unidad de pago)",
}
PROXY_CANTIDADES_FACTURADAS = {
    "QT_DIARIAS": "Cantidad de diarias pagadas: unidad de facturación",
    "DIAR_ACOM": "Diarias de acompañante pagadas: unidad de facturación",
}
DESCONTINUADAS = ["VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
                  "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC",
                  "UTI_MES_IN", "UTI_MES_AN", "UTI_MES_AL", "UTI_INT_IN",
                  "UTI_INT_AN", "UTI_INT_AL", "DIAG_SECUN", "NATUREZA", "RUBRICA"]
PROGRAMAS_ESPECIFICOS = {
    "NUM_FILHOS": "Solo AIH de esterilización", "INSTRU": "Solo AIH de esterilización",
    "CONTRACEP1": "Solo AIH de esterilización", "CONTRACEP2": "Solo AIH de esterilización",
    "GESTRISCO": "Solo gestación", "IND_VDRL": "Solo parto", "CID_NOTIF": "Solo gestación/planificación",
    "SEQ_AIH5": "Solo AIH de larga permanencia", "CBOR": "Ocupación: casi siempre vacía",
    "CNAER": "Solo accidentes de trabajo", "VINCPREV": "Solo accidentes de trabajo",
}
ADMINISTRATIVAS_POSTERIORES = {
    "AUD_JUST": "Justificación de auditoría (posterior al pago)",
    "SIS_JUST": "Justificación del sistema (posterior al pago)",
    "GESTOR_COD": "Motivo de autorización del gestor", "GESTOR_TP": "Tipo de gestor que autoriza",
    "GESTOR_DT": "Fecha de autorización", "FAEC_TP": "Subtipo de financiación FAEC",
    "REGCT": "Regla contractual", "HOMONIMO": "Indicador de homónimo", "INFEHOSP": "Vacío en la base",
    "UF_ZI": "Municipio gestor: redundante con el municipio del hospital",
    "NACIONAL": "Nacionalidad: >99 % brasileños",
    "ETNIA": "Etnia indígena: solo se diligencia para RACA_COR=05",
    "CID_ASSO": "CID de causa asociada: casi siempre vacío", "CID_MORTE": "CID de muerte: solo si hubo óbito (posterior)",
    "TPDISEC1": "Tipo de diagnóstico secundario", "TPDISEC2": "Tipo de diagnóstico secundario",
    "TPDISEC3": "", "TPDISEC4": "", "TPDISEC5": "", "TPDISEC6": "", "TPDISEC7": "", "TPDISEC8": "", "TPDISEC9": "",
    "MARCA_UCI": "Marca de UCI coronaria/neonatal: casi constante",
    "FONTE_ORC": "Fuente presupuestaria: columna nueva que solo aparece desde 2025 (archivos con 114 columnas)",
}
USADAS_PARA_DERIVAR = {
    "IDADE": "Se convierte a edad en años con COD_IDADE", "COD_IDADE": "Unidad de la edad",
    "DT_INTER": "Mes, día de la semana y duración", "DT_SAIDA": "Duración y consistencia",
    "DIAGSEC1": "Comorbilidades y capítulo del diagnóstico secundario",
    **{f"DIAGSEC{i}": "Número de diagnósticos secundarios y comorbilidades" for i in range(2, 10)},
    "MUNIC_RES": "UF/región de residencia, población y atención fuera del municipio",
    "MUNIC_MOV": "UF/región del hospital y población del municipio",
    "ANO_CMPT": "Competencia (año) de la AIH", "MES_CMPT": "Competencia (mes) de la AIH",
    "IDENT": "Tipo de AIH: se usa para consolidar internaciones de larga permanencia",
    "PROC_SOLIC": "Se compara con el procedimiento realizado (cambio de procedimiento)",
    "MORTE": "Desenlace (redundante con COBRANCA 41-43)",
}
PREDICTORAS = {
    "SEXO": "Paciente", "RACA_COR": "Paciente", "DIAG_PRINC": "Diagnóstico",
    "PROC_REA": "Procedimiento realizado (tabla SIGTAP)", "ESPEC": "Especialidad de la cama",
    "CAR_INT": "Carácter de la internación", "COBRANCA": "Motivo de salida", "NAT_JUR": "Hospital",
    "GESTAO": "Hospital", "COMPLEX": "Complejidad", "FINANC": "Tipo de financiación",
    "MARCA_UTI": "Tipo de UCI usada", "UTI_MES_TO": "Días de UCI (utilización)",
    "UTI_INT_TO": "Días en unidad intermedia (utilización)", "DIAS_PERM": "Días de permanencia",
    "VAL_TOT": "VARIABLE OBJETIVO",
}


def clasificar_columnas(cols: list[str], perfil: pd.DataFrame) -> pd.DataFrame:
    perf = perfil.set_index("variable")
    filas = []
    for c in cols:
        if c in IDENTIFICADORES:
            cat, dec, raz = "Identificador", "Eliminar", IDENTIFICADORES[c]
            if c in ("N_AIH", "CNES"):
                dec = "Usar como llave"
        elif c in PROXY_MONETARIAS:
            cat, dec, raz = "Proxy del costo (monetaria)", "Eliminar", PROXY_MONETARIAS[c]
        elif c in PROXY_CANTIDADES_FACTURADAS:
            cat, dec, raz = "Proxy del costo (unidad de facturación)", "Eliminar", PROXY_CANTIDADES_FACTURADAS[c]
        elif c in DESCONTINUADAS:
            cat, dec, raz = "Descontinuada / vacía", "Eliminar", "Campo descontinuado en el diccionario"
        elif c in PROGRAMAS_ESPECIFICOS:
            cat, dec, raz = "Solo para ciertos tipos de AIH", "Eliminar", PROGRAMAS_ESPECIFICOS[c]
        elif c in ADMINISTRATIVAS_POSTERIORES:
            cat, dec, raz = "Administrativa / casi constante", "Eliminar", ADMINISTRATIVAS_POSTERIORES[c] or "Tipo de diagnóstico secundario"
        elif c in USADAS_PARA_DERIVAR:
            cat, dec, raz = "Insumo de variables derivadas", "Transformar", USADAS_PARA_DERIVAR[c]
        elif c in PREDICTORAS:
            cat, dec, raz = "Predictora", "Conservar", PREDICTORAS[c]
        else:
            cat, dec, raz = "Otra", "Revisar", ""
        p = perf.loc[c] if c in perf.index else None
        filas.append(dict(
            variable=c, categoria=cat, decision=dec, justificacion=raz,
            pct_vacio=None if p is None else p["pct_vacio"],
            pct_vacio_o_cero=None if p is None else p["pct_vacio_o_cero"],
            n_distintos=None if p is None else p["n_distintos"],
            pct_valor_mas_frecuente=None if p is None else p["pct_valor_mas_frecuente"],
        ))
    out = pd.DataFrame(filas)
    out["constante"] = out["pct_valor_mas_frecuente"] >= 99.5
    return out


# ---------------------------------------------------------------------------
# 2. Diccionarios de decodificación (documentación DATASUS / SIH)
# ---------------------------------------------------------------------------
SEXO = {"1": "Masculino", "2": "Femenino", "3": "Femenino", "0": "Ignorado", "9": "Ignorado"}
RACA = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla", "05": "Indígena",
        "99": "Sin información", "00": "Sin información"}
CAR_INT = {"01": "Electiva", "02": "Urgencia", "03": "Accidente de trabajo", "04": "Accidente de trayecto",
           "05": "Accidente de tránsito", "06": "Otras lesiones/envenenamientos"}
ESPEC = {"01": "Quirúrgica", "02": "Obstétrica", "03": "Clínica", "04": "Crónicos", "05": "Psiquiatría",
         "06": "Neumología sanitaria", "07": "Pediátrica", "08": "Rehabilitación", "09": "Hospital día quirúrgico",
         "10": "Hospital día SIDA", "13": "Hospital día geriatría", "87": "Salud mental (clínica)"}
MARCA_UTI = {"00": "Sin UCI", "01": "Más de un tipo", "74": "UCI I", "75": "UCI adulto II",
             "76": "UCI adulto III", "77": "UCI pediátrica I", "78": "UCI pediátrica II",
             "79": "UCI pediátrica III", "80": "UCI neonatal I", "81": "UCI neonatal II",
             "82": "UCI neonatal III", "83": "UCI quemados", "85": "UCI coronaria II",
             "86": "UCI coronaria III", "51": "UCI adulto COVID", "52": "UCI pediátrica COVID",
             "99": "UCI donante"}
COMPLEX = {"01": "Atención básica", "02": "Media complejidad", "03": "Alta complejidad"}
FINANC = {"01": "Atención básica (PAB)", "04": "FAEC", "05": "Incentivo MAC", "06": "Media y alta complejidad (MAC)"}
GESTAO = {"1": "Estatal", "2": "Municipal"}


def grupo_cobranca(c: str) -> str:
    c = str(c).zfill(2)
    return {"1": "Alta", "2": "Permanencia", "3": "Transferencia", "4": "Óbito",
            "5": "Encerramiento administrativo", "6": "Alta (madre/puérpera)",
            "7": "Alta (madre/puérpera)", "8": "Otros", "9": "Otros"}.get(c[0], "Otros")


def grupo_natjur(c: str) -> str:
    c = str(c)
    return {"1": "Pública", "2": "Privada empresarial", "3": "Sin fines de lucro (filantrópica)",
            "4": "Persona física", "5": "Organización internacional"}.get(c[:1], "Sin información")


def capitulo_cie(cod: str) -> str | None:
    """Capítulo CIE-10 a partir de la letra y los dos dígitos."""
    if not isinstance(cod, str) or len(cod) < 3 or not cod[0].isalpha():
        return None
    letra, num = cod[0].upper(), cod[1:3]
    if not num.isdigit():
        return None
    n = int(num)
    if letra in "AB":
        return "I Infecciosas"
    if letra == "C" or (letra == "D" and n <= 48):
        return "II Neoplasias"
    if letra == "D":
        return "III Sangre"
    if letra == "E":
        return "IV Endocrinas"
    if letra == "F":
        return "V Mentales"
    if letra == "G":
        return "VI Nervioso"
    if letra == "H":
        return "VII-VIII Ojo/oído"
    if letra == "I":
        return "IX Circulatorio"
    if letra == "J":
        return "X Respiratorio"
    if letra == "K":
        return "XI Digestivo"
    if letra == "L":
        return "XII Piel"
    if letra == "M":
        return "XIII Osteomuscular"
    if letra == "N":
        return "XIV Genitourinario"
    if letra == "O":
        return "XV Embarazo"
    if letra == "P":
        return "XVI Perinatal"
    if letra == "Q":
        return "XVII Congénitas"
    if letra == "R":
        return "XVIII Síntomas"
    if letra in "ST":
        return "XIX Lesiones"
    if letra in "VWXY":
        return "XX Causas externas"
    if letra == "Z":
        return "XXI Factores de contacto"
    if letra == "U":
        return "XXII Códigos especiales (COVID-19)"
    return None


# Comorbilidades / complicaciones relevantes clínicamente para el costo
COMORBILIDADES = {
    "dx_sepsis": r"^A4[01]|^R65",
    "dx_insuf_respiratoria": r"^J96|^J80",
    "dx_covid": r"^U07|^B342",
    "dx_epoc_asma": r"^J4[0-7]",
    "dx_insuf_cardiaca": r"^I50",
    "dx_hipertension": r"^I1[0-5]",
    "dx_diabetes": r"^E1[0-4]",
    "dx_renal": r"^N1[7-9]",
    "dx_neoplasia": r"^C",
    "dx_desnutricion": r"^E4[0-6]",
    "dx_neurologica": r"^G|^I6[0-9]|^F0[0-3]",
}


def main() -> None:
    PROC.mkdir(parents=True, exist_ok=True)
    TABLAS.mkdir(parents=True, exist_ok=True)

    df = pd.read_parquet(INTERIM / "neumonia_raw.parquet")
    for c in df.columns:
        if df[c].dtype == object:
            df[c] = df[c].astype(str).str.strip()
    df = df.copy()  # desfragmentar
    n0 = len(df)
    log("Población inicial", n0, n0, "DIAG_PRINC en J12-J18, competencias 2024-01 a 2025-12, 27 UF")

    # --- clasificación de columnas -------------------------------------
    perfil = pd.read_csv(TABLAS / "perfil_columnas.csv")
    clas = clasificar_columnas(list(df.columns), perfil)
    clas.to_csv(TABLAS / "clasificacion_columnas.csv", index=False)

    # --- tipos numéricos ------------------------------------------------
    num = ["VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "DIAS_PERM",
           "UTI_MES_TO", "UTI_INT_TO", "QT_DIARIAS", "DIAR_ACOM", "IDADE",
           "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES"]
    for c in num:
        df[c] = pd.to_numeric(df[c], errors="coerce")
    df["DT_INTER_D"] = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    df["DT_SAIDA_D"] = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    df["NASC_D"] = pd.to_datetime(df["NASC"], format="%Y%m%d", errors="coerce")
    df["competencia"] = pd.to_datetime(df["ANO_CMPT"] + df["MES_CMPT"] + "01", format="%Y%m%d")

    # --- costos nulos o cero ---------------------------------------------
    calidad_val = pd.DataFrame({
        "indicador": ["VAL_TOT nulo", "VAL_TOT = 0", "VAL_TOT < 0",
                      "VAL_TOT != VAL_SH + VAL_SP (dif > R$1)"],
        "registros": [int(df["VAL_TOT"].isna().sum()), int((df["VAL_TOT"] == 0).sum()),
                      int((df["VAL_TOT"] < 0).sum()),
                      int(((df["VAL_TOT"] - df["VAL_SH"] - df["VAL_SP"]).abs() > 1).sum())],
    })
    calidad_val.to_csv(TABLAS / "calidad_val_tot.csv", index=False)
    antes = len(df)
    df = df[df["VAL_TOT"].notna() & (df["VAL_TOT"] > 0)].copy()
    log("Costo nulo o cero", antes, len(df),
        "Se eliminan AIH sin valor pagado: no aportan información sobre el costo a predecir")

    # --- registros repetidos de una misma internación (N_AIH) ------------
    dup_mask = df["N_AIH"].duplicated(keep=False)
    rep = (df[dup_mask].groupby("N_AIH")
           .agg(registros=("N_AIH", "size"), tipos=("IDENT", lambda s: "-".join(sorted(s.unique()))))
           .value_counts().reset_index(name="internaciones"))
    rep.to_csv(TABLAS / "calidad_naih_repetidos.csv", index=False)
    exactos = int(df.drop(columns=["ARCHIVO"]).duplicated().sum())
    resumen_dup = pd.DataFrame({
        "indicador": ["Registros con N_AIH repetido", "N_AIH distintos repetidos",
                      "Filas idénticas en todas las columnas", "Registros IDENT=5 (larga permanencia)"],
        "valor": [int(dup_mask.sum()), int(df.loc[dup_mask, "N_AIH"].nunique()), exactos,
                  int((df["IDENT"] == "5").sum())],
    })
    resumen_dup.to_csv(TABLAS / "calidad_duplicados.csv", index=False)

    # Decisión: una internación larga se factura en varias AIH mensuales (IDENT=1
    # y luego IDENT=5 con el mismo N_AIH). El "costo final de la internación" es
    # la suma de todas ellas, así que se consolidan en una sola fila:
    #   - valores y días de UCI se suman; la fecha de salida es la última;
    #   - las características se toman de la primera AIH (IDENT=1 si existe);
    #   - el desenlace (COBRANCA, MORTE) se toma de la última AIH.
    antes = len(df)
    df = df.sort_values(["N_AIH", "IDENT", "competencia"])
    unicos = df[~dup_mask.loc[df.index]].copy()
    unicos["n_aih_registros"] = 1
    grupos = df[dup_mask.loc[df.index]]
    if len(grupos):
        suma = ["VAL_TOT", "VAL_SH", "VAL_SP", "VAL_UTI", "VAL_UCI", "US_TOT", "UTI_MES_TO",
                "UTI_INT_TO", "QT_DIARIAS", "DIAR_ACOM", "VAL_SH_FED", "VAL_SP_FED",
                "VAL_SH_GES", "VAL_SP_GES"]
        g = grupos.groupby("N_AIH", sort=False)
        primero = g.head(1).set_index("N_AIH")
        ultimo = grupos.sort_values(["N_AIH", "DT_SAIDA_D", "competencia"]).groupby("N_AIH").tail(1).set_index("N_AIH")
        cons = primero.copy()
        cons[suma] = g[suma].sum()
        cons["DT_INTER_D"] = g["DT_INTER_D"].min()
        cons["DT_SAIDA_D"] = g["DT_SAIDA_D"].max()
        for c in ["COBRANCA", "MORTE", "competencia", "ANO_CMPT", "MES_CMPT", "ARCHIVO", "DT_SAIDA"]:
            cons[c] = ultimo[c]
        cons["DIAS_PERM"] = (cons["DT_SAIDA_D"] - cons["DT_INTER_D"]).dt.days
        cons["n_aih_registros"] = g.size()
        df = pd.concat([unicos, cons.reset_index()], ignore_index=True)
    log("Consolidación por N_AIH", antes, len(df),
        "Las AIH de continuación (IDENT=5) de una misma internación se suman en una sola fila")

    # --- fechas y días de permanencia ------------------------------------
    dif = (df["DT_SAIDA_D"] - df["DT_INTER_D"]).dt.days
    cal_fechas = pd.DataFrame({
        "indicador": ["DT_INTER inválida", "DT_SAIDA inválida", "DT_SAIDA < DT_INTER",
                      "DIAS_PERM = DT_SAIDA - DT_INTER", "DIAS_PERM distinto de la diferencia",
                      "DT_INTER anterior a 2023-01-01", "Permanencia > 365 días"],
        "registros": [int(df["DT_INTER_D"].isna().sum()), int(df["DT_SAIDA_D"].isna().sum()),
                      int((dif < 0).sum()), int((df["DIAS_PERM"] == dif).sum()),
                      int((df["DIAS_PERM"] != dif).sum()),
                      int((df["DT_INTER_D"] < "2023-01-01").sum()), int((dif > 365).sum())],
    })
    cal_fechas.to_csv(TABLAS / "calidad_fechas.csv", index=False)
    antes = len(df)
    df = df[df["DT_INTER_D"].notna() & df["DT_SAIDA_D"].notna() & (dif >= 0)].copy()
    log("Fechas inválidas", antes, len(df), "Se eliminan fechas no interpretables o salida antes del ingreso")
    # Si DIAS_PERM no coincide con la diferencia de fechas, se recalcula desde las fechas
    df["DIAS_PERM"] = (df["DT_SAIDA_D"] - df["DT_INTER_D"]).dt.days

    # --- edad -----------------------------------------------------------
    factor = df["COD_IDADE"].map({"2": 1 / 365.25, "3": 1 / 12, "4": 1.0, "5": 1.0})
    df["edad_anios"] = df["IDADE"] * factor
    df.loc[df["COD_IDADE"] == "5", "edad_anios"] = df["IDADE"] + 100
    edad_nasc = (df["DT_INTER_D"] - df["NASC_D"]).dt.days / 365.25
    cal_edad = pd.DataFrame({
        "indicador": ["COD_IDADE=2 (días)", "COD_IDADE=3 (meses)", "COD_IDADE=4 (años)",
                      "COD_IDADE=5 (100+ años)", "Otro código", "Edad nula",
                      "|edad(IDADE) - edad(NASC)| > 1 año"],
        "registros": [int((df["COD_IDADE"] == c).sum()) for c in ["2", "3", "4", "5"]]
        + [int((~df["COD_IDADE"].isin(["2", "3", "4", "5"])).sum()), int(df["edad_anios"].isna().sum()),
           int(((df["edad_anios"] - edad_nasc).abs() > 1).sum())],
    })
    cal_edad.to_csv(TABLAS / "calidad_edad.csv", index=False)
    # Si la edad declarada es nula o incoherente, se usa la calculada con NASC
    malo = df["edad_anios"].isna() | ((df["edad_anios"] - edad_nasc).abs() > 1)
    df.loc[malo & edad_nasc.between(0, 120), "edad_anios"] = edad_nasc
    antes = len(df)
    df = df[df["edad_anios"].between(0, 120)].copy()
    log("Edad", antes, len(df), "Edad unificada en años (IDADE+COD_IDADE), validada con NASC")

    # --- decodificación ---------------------------------------------------
    df["sexo"] = df["SEXO"].map(SEXO).fillna("Ignorado")
    df["raza_color"] = df["RACA_COR"].map(RACA).fillna("Sin información")
    df["caracter_internacion"] = df["CAR_INT"].map(CAR_INT).fillna("Otro")
    df["especialidad_cama"] = df["ESPEC"].map(ESPEC).fillna("Otra")
    df["tipo_uti"] = df["MARCA_UTI"].map(MARCA_UTI).fillna("Otra UCI")
    df["complejidad"] = df["COMPLEX"].map(COMPLEX).fillna("Otra")
    df["financiacion"] = df["FINANC"].map(FINANC).fillna("Otra")
    df["gestion_hospital"] = df["GESTAO"].map(GESTAO).fillna("Otra")
    df["motivo_salida"] = df["COBRANCA"].map(grupo_cobranca)
    df["naturaleza_hospital"] = df["NAT_JUR"].map(grupo_natjur)
    df["obito"] = ((df["MORTE"] == "1") | df["COBRANCA"].str.startswith("4")).astype(int)

    # --- tiempo -----------------------------------------------------------
    df["anio_cmpt"] = df["competencia"].dt.year
    df["mes_cmpt"] = df["competencia"].dt.month
    df["mes_inter"] = df["DT_INTER_D"].dt.month
    df["dia_semana_inter"] = df["DT_INTER_D"].dt.dayofweek  # 0 = lunes
    df["fin_semana_inter"] = (df["dia_semana_inter"] >= 5).astype(int)
    df["estacion"] = df["mes_inter"].map(
        lambda m: "Otoño (mar-may)" if m in (3, 4, 5) else "Invierno (jun-ago)" if m in (6, 7, 8)
        else "Primavera (sep-nov)" if m in (9, 10, 11) else "Verano (dic-feb)")

    # --- edad en grupos -----------------------------------------------------
    df["grupo_edad"] = pd.cut(df["edad_anios"], [-0.01, 0.999, 4.999, 14.999, 39.999, 59.999, 79.999, 200],
                              labels=["<1", "1-4", "5-14", "15-39", "40-59", "60-79", "80+"]).astype(str)

    # --- diagnóstico principal y secundarios ------------------------------
    df["diag_cat3"] = df["DIAG_PRINC"].str[:3]
    df["tipo_neumonia"] = df["diag_cat3"].map({
        "J12": "Viral", "J13": "Bacteriana (neumococo)", "J14": "Bacteriana (H. influenzae)",
        "J15": "Bacteriana (otras)", "J16": "Otros microorganismos",
        "J17": "En enfermedades clasificadas en otra parte", "J18": "Organismo no especificado"})
    sec_cols = [f"DIAGSEC{i}" for i in range(1, 10)]
    sec = df[sec_cols].replace({"": np.nan, "0000": np.nan, "nan": np.nan, "None": np.nan})
    df["n_diag_sec"] = sec.notna().sum(axis=1)
    df["tiene_diag_sec"] = (df["n_diag_sec"] > 0).astype(int)
    df["cap_diag_sec1"] = sec["DIAGSEC1"].map(capitulo_cie).fillna("Sin diagnóstico secundario")
    todos = sec.fillna("").agg(" ".join, axis=1)
    for nombre, patron in COMORBILIDADES.items():
        pat = "|".join(f"(?:^|\\s){p.lstrip('^')}" for p in patron.split("|"))
        df[nombre] = todos.str.contains(pat, regex=True).astype(int)

    # --- procedimiento -------------------------------------------------------
    df["proc_cambio"] = (df["PROC_SOLIC"] != df["PROC_REA"]).astype(int)
    df["proc_grupo"] = df["PROC_REA"].str[:4]
    sig = pd.read_parquet(EXT / "sigtap_procedimientos.parquet")
    sig = sig.rename(columns={"CO_PROCEDIMENTO": "PROC_REA", "NO_PROCEDIMENTO": "procedimiento",
                              "QT_DIAS_PERMANENCIA": "dias_esperados_sigtap",
                              "VL_SH": "sigtap_vl_sh", "VL_SP": "sigtap_vl_sp"})
    df = df.merge(sig[["PROC_REA", "procedimiento", "dias_esperados_sigtap", "sigtap_vl_sh", "sigtap_vl_sp"]],
                  on="PROC_REA", how="left")
    df["exceso_dias_sigtap"] = df["DIAS_PERM"] - df["dias_esperados_sigtap"]

    # --- UCI y estancia --------------------------------------------------------
    df["uso_uti"] = ((df["MARCA_UTI"] != "00") | (df["UTI_MES_TO"] > 0)).astype(int)
    df["prop_dias_uti"] = (df["UTI_MES_TO"] / df["DIAS_PERM"].clip(lower=1)).clip(upper=1)
    df["uso_unidad_intermedia"] = (df["UTI_INT_TO"] > 0).astype(int)
    df["larga_permanencia"] = (df["n_aih_registros"] > 1).astype(int)

    # --- geografía (IBGE) ------------------------------------------------------
    mun = pd.read_parquet(EXT / "municipios.parquet")
    pob = pd.read_parquet(EXT / "poblacion.parquet")
    pob = pob.sort_values("anio").groupby("cod_mun6", as_index=False).last()  # estimación más reciente
    mh = mun.rename(columns={"cod_mun6": "MUNIC_MOV", "uf": "uf_hospital", "regiao": "region_hospital",
                             "municipio": "municipio_hospital",
                             "regiao_intermediaria": "region_intermedia_hospital"})
    mr = mun.rename(columns={"cod_mun6": "MUNIC_RES", "uf": "uf_residencia", "regiao": "region_residencia"})
    df = df.merge(mh[["MUNIC_MOV", "uf_hospital", "region_hospital", "municipio_hospital",
                      "region_intermedia_hospital"]], on="MUNIC_MOV", how="left")
    df = df.merge(mr[["MUNIC_RES", "uf_residencia", "region_residencia"]], on="MUNIC_RES", how="left")
    df = df.merge(pob.rename(columns={"cod_mun6": "MUNIC_MOV", "poblacion": "poblacion_mun_hospital"})
                  [["MUNIC_MOV", "poblacion_mun_hospital"]], on="MUNIC_MOV", how="left")
    df = df.merge(pob.rename(columns={"cod_mun6": "MUNIC_RES", "poblacion": "poblacion_mun_residencia"})
                  [["MUNIC_RES", "poblacion_mun_residencia"]], on="MUNIC_RES", how="left")
    df["fuera_municipio"] = (df["MUNIC_RES"] != df["MUNIC_MOV"]).astype(int)
    df["fuera_uf"] = (df["uf_residencia"] != df["uf_hospital"]).astype(int)
    df["capital_hospital"] = df["municipio_hospital"].isin([
        "Rio Branco", "Maceió", "Macapá", "Manaus", "Salvador", "Fortaleza", "Brasília", "Vitória",
        "Goiânia", "São Luís", "Cuiabá", "Campo Grande", "Belo Horizonte", "Belém", "João Pessoa",
        "Curitiba", "Recife", "Teresina", "Rio de Janeiro", "Natal", "Porto Alegre", "Porto Velho",
        "Boa Vista", "Florianópolis", "São Paulo", "Aracaju", "Palmas"]).astype(int)

    # --- hospital (CNES) ----------------------------------------------------------
    hosp = pd.read_parquet(EXT / "cnes_hospital.parquet")
    hosp["CNES"] = hosp["CNES"].astype(str).str.zfill(7)
    df["CNES"] = df["CNES"].astype(str).str.zfill(7)
    keep = ["CNES", "camas_total", "camas_sus", "camas_uti", "camas_uti_sus"]
    if "TP_UNID" in hosp.columns:
        keep.append("TP_UNID")
    df = df.merge(hosp[keep], on="CNES", how="left")
    df["tipo_unidad"] = df.get("TP_UNID", pd.Series(index=df.index, dtype=str)).map({
        "05": "Hospital general", "07": "Hospital especializado", "15": "Unidad mixta",
        "62": "Hospital día", "20": "Pronto socorro general", "21": "Pronto socorro especializado"}).fillna("Otro / sin dato")
    df["hospital_con_uti"] = (df["camas_uti"].fillna(0) > 0).astype(int)
    df["cnes_encontrado"] = df["camas_total"].notna().astype(int)

    # --- valores extremos (solo se marcan) ----------------------------------------
    q1, q3 = df["VAL_TOT"].quantile([0.25, 0.75])
    lim_iqr = q3 + 3 * (q3 - q1)
    df["extremo_val_tot"] = (df["VAL_TOT"] > lim_iqr).astype(int)
    pd.DataFrame({
        "indicador": ["Q1", "Q3", "Límite Q3 + 3·IQR", "Registros sobre el límite", "% sobre el límite",
                      "% del gasto total sobre el límite", "P99", "P99.9", "Máximo"],
        "valor": [q1, q3, lim_iqr, int(df["extremo_val_tot"].sum()), 100 * df["extremo_val_tot"].mean(),
                  100 * df.loc[df["extremo_val_tot"] == 1, "VAL_TOT"].sum() / df["VAL_TOT"].sum(),
                  df["VAL_TOT"].quantile(0.99), df["VAL_TOT"].quantile(0.999), df["VAL_TOT"].max()],
    }).to_csv(TABLAS / "calidad_extremos.csv", index=False)
    log("Valores extremos", len(df), len(df),
        "No se eliminan: son internaciones reales (UCI y estancias largas); se marcan y se usa pérdida L1")

    # --- guardar ---------------------------------------------------------------
    drop = ["NASC", "NASC_D", "CEP", "CPF_AUT", "GESTOR_CPF", "CGC_HOSP", "CNPJ_MANT",
            "INSC_PN", "REMESSA", "SEQUENCIA"] + sec_cols
    df = df.drop(columns=[c for c in drop if c in df.columns])
    df.to_parquet(PROC / "neumonia.parquet", index=False)
    pd.DataFrame(bitacora).to_csv(TABLAS / "bitacora_limpieza.csv", index=False)
    print(f"Base limpia: {len(df):,} internaciones, {df.shape[1]} columnas")


if __name__ == "__main__":
    main()
