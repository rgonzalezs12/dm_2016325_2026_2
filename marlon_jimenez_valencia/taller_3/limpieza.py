"""Calidad de datos, limpieza y construcción de variables para las internaciones K42.

Lo usa taller_3.qmd y también modelos.py. Las funciones devuelven tablas para mostrar en el
documento, así cada decisión queda con su evidencia.

Uso:  python limpieza.py      (después de extraer.py y descarga_fuentes.py)
"""
from pathlib import Path

import numpy as np
import pandas as pd

AQUI = Path(__file__).parent
BRUTO = AQUI / "datos" / "k42_bruto.parquet"
LIMPIO = AQUI / "datos" / "k42_limpio.parquet"
CARPETA_CNES = Path.home() / "pysus" / "downloads" / "ducklake" / "cnes"
CARPETA_IBGE = Path.home() / "pysus" / "downloads" / "ducklake" / "ibge"

# ---------------------------------------------------------------- decodificación (DATASUS)
# Códigos tomados del diccionario del curso, de la documentación del SIH (tablas .cnv de
# TabWin) y de las funciones process_sih() y process_cnes() del paquete microdatasus.
UF_CODIGO = {
    "11": "RO", "12": "AC", "13": "AM", "14": "RR", "15": "PA", "16": "AP", "17": "TO",
    "21": "MA", "22": "PI", "23": "CE", "24": "RN", "25": "PB", "26": "PE", "27": "AL",
    "28": "SE", "29": "BA", "31": "MG", "32": "ES", "33": "RJ", "35": "SP", "41": "PR",
    "42": "SC", "43": "RS", "50": "MS", "51": "MT", "52": "GO", "53": "DF",
}
REGION = {"1": "Norte", "2": "Nordeste", "3": "Sudeste", "4": "Sur", "5": "Centro-Oeste"}
SEXO = {"1": "Masculino", "3": "Femenino"}
RAZA = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla", "05": "Indígena"}
CARACTER = {"01": "Electiva", "02": "Urgencia", "03": "Accidente de trabajo",
            "04": "Accidente de trayecto", "05": "Otros accidentes de tránsito",
            "06": "Otras lesiones por causas externas"}
ESPECIALIDAD = {"01": "Quirúrgica", "02": "Obstétrica", "03": "Clínica", "04": "Crónicos",
                "05": "Psiquiatría", "06": "Tisiología", "07": "Pediátrica",
                "08": "Rehabilitación", "09": "Hospital día (quirúrgica)",
                "10": "Hospital día (sida)", "11": "Hospital día (fibrosis quística)",
                "12": "Hospital día (intercurrencia)", "13": "Hospital día (geriatría)",
                "14": "Hospital día (salud mental)"}
COMPLEJIDAD = {"01": "Atención básica", "02": "Media complejidad", "03": "Alta complejidad"}
FINANCIACION = {"01": "Atención básica (PAB)", "02": "Asistencia farmacéutica",
                "04": "FAEC", "05": "Incentivo MAC", "06": "MAC",
                "07": "Vigilancia en salud"}
# En estos archivos GESTAO viene como 1/2 (no E/M): 2 siempre coincide con un gestor estatal
GESTION = {"1": "Municipal", "2": "Estatal"}
# Capítulo de la CIE-10 según la letra del código (D y H se parten más abajo)
CAPITULO_CIE10 = {"A": "I", "B": "I", "C": "II", "D": "II", "E": "IV", "F": "V", "G": "VI",
                  "H": "VII", "I": "IX", "J": "X", "K": "XI", "L": "XII", "M": "XIII", "N": "XIV",
                  "O": "XV", "P": "XVI", "Q": "XVII", "R": "XVIII", "S": "XIX", "T": "XIX",
                  "U": "XXII", "V": "XX", "W": "XX", "X": "XX", "Y": "XX", "Z": "XXI"}
# Naturaleza jurídica (primer dígito del código de 4 dígitos de la CONCLA/IBGE)
NAT_JUR_GRUPO = {"1": "Administración pública", "2": "Entidad empresarial",
                 "3": "Entidad sin fines de lucro", "4": "Persona física"}
# Motivo de salida (COBRANCA): el primer dígito dice el tipo de desenlace
DESENLACE = {"1": "Alta", "2": "Permanencia (cierre de la AIH)", "3": "Transferencia",
             "4": "Óbito", "5": "Cierre administrativo"}
# Tipo de UCI (MARCA_UTI)
TIPO_UCI = {"00": "Sin UCI", "01": "Más de un tipo", "74": "UCI adulto", "75": "UCI adulto",
            "76": "UCI adulto", "77": "UCI pediátrica", "78": "UCI pediátrica",
            "79": "UCI pediátrica", "80": "UCI neonatal", "81": "UCI neonatal",
            "82": "UCI neonatal", "83": "UCI de quemados", "85": "UCI coronaria",
            "86": "UCI coronaria"}
# Régimen contractual del hospital (REGCT)
REGIMEN_CONTRACTUAL = {"0000": "Sin regla contractual",
                       "7102": "Sin crédito en media complejidad hospitalaria",
                       "7104": "Sin crédito en alta complejidad hospitalaria",
                       "7105": "Sin crédito en procedimientos FAEC",
                       "7106": "Sin crédito total, excepto FAEC",
                       "7109": "Sin crédito total (MEC)",
                       "7110": "Estructura del Ministerio de Salud (sin crédito total)",
                       "7113": "Sin crédito total, incluido FAEC (otros federales)"}
# Tipo de establecimiento del CNES (TP_UNID)
TIPO_UNIDAD = {"05": "Hospital general", "07": "Hospital especializado",
               "15": "Unidad mixta", "62": "Hospital día", "36": "Clínica especializada",
               "20": "Urgencias general", "21": "Urgencias especializada",
               "73": "Pronto atendimiento"}
# Camas de UCI en el CNES (CODLEITO): UCI adulto, pediátrica, neonatal, quemados,
# coronaria y las de COVID-19.
CAMAS_UCI = ["51", "52", "74", "75", "76", "77", "78", "79", "80", "81", "82", "83", "85", "86"]

# ------------------------------------------------------------------- grupos de columnas
IDENTIFICADORES = ["N_AIH", "CGC_HOSP", "CNPJ_MANT", "CEP", "NASC", "CPF_AUT", "GESTOR_CPF",
                   "SEQUENCIA", "REMESSA", "SEQ_AIH5", "AUD_JUST", "SIS_JUST", "GESTOR_DT",
                   "ARCHIVO"]
# Variables que contienen, reconstruyen o expresan en otra unidad el costo (sección 4.3)
PROXIES = ["VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
           "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC", "VAL_UTI", "US_TOT",
           "VAL_SH_FED", "VAL_SP_FED", "VAL_SH_GES", "VAL_SP_GES", "VAL_UCI", "TOT_PT_SP"]
# Cantidades que se facturan (no son valores en reales, pero se revisan en la sección 4.3)
CANTIDADES_FACTURADAS = ["QT_DIARIAS", "DIAR_ACOM"]
NUMERICAS = PROXIES + CANTIDADES_FACTURADAS + ["VAL_TOT", "IDADE", "DIAS_PERM", "UTI_MES_TO",
                                               "UTI_INT_TO", "NUM_FILHOS"]
VACIOS = ["", "0", "00", "000", "0000", "00000", "000000", "nan", "None"]


def cargar_bruto():
    """Lee la extracción K42 y convierte a número las columnas de valores y conteos."""
    df = pd.read_parquet(BRUTO)
    for c in NUMERICAS:
        if c in df:
            df[c] = pd.to_numeric(df[c], errors="coerce")
    return df


def cobertura():
    """Filas totales y K42 por estado y mes (sale de extraer.py)."""
    return pd.read_csv(AQUI / "salidas" / "cobertura.csv")


def perfil_columnas(df):
    """Para cada columna: % vacío, número de valores distintos y la clasificación usada."""
    filas = []
    for c in df.columns:
        s = df[c]
        vacio = s.isna() | s.astype(str).str.strip().isin(VACIOS)
        if c in ["MORTE", "MARCA_UTI", "UTI_MES_TO", "UTI_INT_TO"]:  # aquí 0 quiere decir "no"
            vacio = s.isna() | (s.astype(str).str.strip() == "")
        n_dist = s.nunique(dropna=True)
        if c in IDENTIFICADORES:
            clase = "identificador"
        elif c in PROXIES:
            clase = "proxy del costo"
        elif c == "VAL_TOT":
            clase = "objetivo"
        elif n_dist <= 1:
            clase = "constante"
        elif vacio.mean() > 0.99:
            clase = "casi vacía (>99 %)"
        else:
            clase = "candidata"
        filas.append({"variable": c, "pct_vacio": round(100 * vacio.mean(), 2),
                      "distintos": n_dist, "clase": clase})
    return pd.DataFrame(filas)


def edad_en_anios(idade, cod_idade):
    """COD_IDADE: 2 = días, 3 = meses, 4 = años, 5 = años después de 100 (se suma 100)."""
    idade = pd.to_numeric(idade, errors="coerce")
    cod = cod_idade.astype(str).str.strip()
    edad = pd.Series(np.nan, index=idade.index)
    edad[cod == "2"] = idade[cod == "2"] / 365.25
    edad[cod == "3"] = idade[cod == "3"] / 12
    edad[cod == "4"] = idade[cod == "4"]
    edad[cod == "5"] = idade[cod == "5"] + 100
    return edad


def revisar_edad(df):
    """Cuántas internaciones hay en cada unidad de edad y si la edad cuadra con NASC."""
    edad = edad_en_anios(df["IDADE"], df["COD_IDADE"])
    nacimiento = pd.to_datetime(df["NASC"], format="%Y%m%d", errors="coerce")
    entrada = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    edad_nasc = (entrada - nacimiento).dt.days / 365.25
    dif = (edad - edad_nasc).abs()
    unidades = df["COD_IDADE"].astype(str).map({"2": "días", "3": "meses", "4": "años",
                                                "5": "años (+100)"})
    tabla = unidades.value_counts().rename_axis("unidad").reset_index(name="internaciones")
    resumen = {"edad_desconocida": int(edad.isna().sum()),
               "pct_edad_cuadra_con_NASC_(±1 año)": round(100 * (dif <= 1).mean(), 2),
               "edad_mayor_110": int((edad > 110).sum())}
    return tabla, resumen


def revisar_fechas(df):
    """Compara DIAS_PERM con la diferencia DT_SAIDA - DT_INTER."""
    ent = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    sal = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    dif = (sal - ent).dt.days
    return pd.DataFrame({
        "chequeo": ["DT_INTER inválida", "DT_SAIDA inválida", "salida antes de la entrada",
                    "DIAS_PERM = salida - entrada", "difiere en 1 día", "difiere en más de 1 día",
                    "internación iniciada en 2023 (procesada en 2024)"],
        "internaciones": [ent.isna().sum(), sal.isna().sum(), (dif < 0).sum(),
                          (dif == df["DIAS_PERM"]).sum(),
                          ((dif - df["DIAS_PERM"]).abs() == 1).sum(),
                          ((dif - df["DIAS_PERM"]).abs() > 1).sum(),
                          (ent.dt.year == 2023).sum()]})


def rezago_competencia(df):
    """Meses entre la salida del paciente y la competencia en que se procesó la AIH."""
    sal = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    comp = pd.to_numeric(df["ANO_CMPT"]) * 12 + pd.to_numeric(df["MES_CMPT"])
    rezago = comp - (sal.dt.year * 12 + sal.dt.month)
    return rezago.value_counts().sort_index().rename_axis("meses").reset_index(name="internaciones")


def revisar_duplicados(df):
    """Cuántas AIH aparecen más de una vez y de qué tipo (IDENT)."""
    rep = df[df["N_AIH"].duplicated(keep=False)]
    return pd.DataFrame({
        "chequeo": ["registros", "N_AIH distintos", "registros con N_AIH repetido",
                    "N_AIH repetidos", "registros IDENT=1 (AIH principal)",
                    "registros IDENT=5 (larga permanencia)"],
        "valor": [len(df), df["N_AIH"].nunique(), len(rep), rep["N_AIH"].nunique(),
                  (df["IDENT"].astype(str) == "1").sum(), (df["IDENT"].astype(str) == "5").sum()]})


def limpiar(df):
    """Aplica las decisiones de limpieza y devuelve (datos, bitácora de filas eliminadas)."""
    bitacora = [("Internaciones K42 extraídas (27 UF x 24 meses)", len(df))]

    # 1. Una fila por internación: si una AIH se repite (reprocesamiento en otra competencia),
    #    se conserva el último registro procesado, que es el que refleja lo que se pagó.
    df = df.sort_values(["ANO_CMPT", "MES_CMPT"]).drop_duplicates("N_AIH", keep="last")
    bitacora.append(("Después de quitar AIH repetidas (se deja la última competencia)", len(df)))

    # 2. Solo AIH principales (IDENT = 1): las de continuación/larga permanencia no son
    #    internaciones nuevas.
    df = df[df["IDENT"].astype(str) == "1"]
    bitacora.append(("Solo AIH principal (IDENT = 1)", len(df)))

    # 3. Costo: se excluyen costos nulos o no positivos (no hay nada que predecir).
    df = df[df["VAL_TOT"].notna() & (df["VAL_TOT"] > 0)]
    bitacora.append(("Con VAL_TOT > 0", len(df)))

    # 4. Fechas válidas y salida no anterior a la entrada.
    df = df.copy()
    df["fecha_inter"] = pd.to_datetime(df["DT_INTER"], format="%Y%m%d", errors="coerce")
    df["fecha_salida"] = pd.to_datetime(df["DT_SAIDA"], format="%Y%m%d", errors="coerce")
    df = df[df["fecha_inter"].notna() & df["fecha_salida"].notna()
            & (df["fecha_salida"] >= df["fecha_inter"])]
    bitacora.append(("Con fechas válidas y salida >= entrada", len(df)))

    # 5. Edad conocida.
    df["edad"] = edad_en_anios(df["IDADE"], df["COD_IDADE"])
    df = df[df["edad"].notna() & (df["edad"] <= 110)]
    bitacora.append(("Con edad conocida (0 a 110 años)", len(df)))

    # Los valores extremos de VAL_TOT NO se eliminan: son internaciones reales (UCI,
    # complicaciones, varias cirugías) y el WAPE justamente pesa más los costos altos.
    return df, pd.DataFrame(bitacora, columns=["paso", "internaciones"])


def construir_variables(df):
    """Variables derivadas que se usan en el descriptivo y en el modelo."""
    d = pd.DataFrame(index=df.index)
    d["VAL_TOT"] = df["VAL_TOT"]
    d["anio"] = df["fecha_inter"].dt.year
    d["anio_cmpt"] = pd.to_numeric(df["ANO_CMPT"])
    d["mes_cmpt"] = pd.to_numeric(df["MES_CMPT"])
    d["periodo"] = d["anio_cmpt"] * 100 + d["mes_cmpt"]
    d["mes_inter"] = df["fecha_inter"].dt.month
    d["dia_semana"] = df["fecha_inter"].dt.dayofweek  # 0 = lunes
    d["fin_de_semana"] = (d["dia_semana"] >= 5).astype(int)

    mun_hosp = df["MUNIC_MOV"].astype(str).str[:6]
    mun_res = df["MUNIC_RES"].astype(str).str[:6]
    d["uf"] = mun_hosp.str[:2].map(UF_CODIGO)
    d["region"] = mun_hosp.str[:1].map(REGION)
    d["uf_residencia"] = mun_res.str[:2].map(UF_CODIGO)
    d["fuera_municipio"] = (mun_hosp != mun_res).astype(int)
    d["fuera_estado"] = (mun_hosp.str[:2] != mun_res.str[:2]).astype(int)
    d["municipio_hosp"] = mun_hosp
    d["municipio_res"] = mun_res

    d["edad"] = df["edad"].round(1)
    d["grupo_edad"] = pd.cut(df["edad"], [0, 1, 5, 15, 40, 60, 75, 200], right=False,
                             labels=["<1", "1-4", "5-14", "15-39", "40-59", "60-74", "75+"])
    d["sexo"] = df["SEXO"].astype(str).map(SEXO).fillna("Ignorado")
    d["raza"] = df["RACA_COR"].astype(str).str.zfill(2).map(RAZA).fillna("Sin información")
    d["caracter"] = df["CAR_INT"].astype(str).str.zfill(2).map(CARACTER).fillna("Otro")
    d["especialidad"] = df["ESPEC"].astype(str).str.zfill(2).map(ESPECIALIDAD).fillna("Otra")
    d["complejidad"] = df["COMPLEX"].astype(str).str.zfill(2).map(COMPLEJIDAD).fillna("Otra")
    d["financiacion"] = df["FINANC"].astype(str).str.zfill(2).map(FINANCIACION).fillna("Otra")
    # El subtipo FAEC queda con su código: 040080 no está en la tabla de microdatasus
    d["subtipo_faec"] = df["FAEC_TP"].astype(str).str.strip().replace({"": "No es FAEC"})
    d["gestion"] = df["GESTAO"].astype(str).str.strip().map(GESTION).fillna("Otra")
    d["nat_juridica"] = df["NAT_JUR"].astype(str).str[:1].map(NAT_JUR_GRUPO).fillna("Sin dato")
    d["nat_juridica_codigo"] = df["NAT_JUR"].astype(str)
    d["regimen_contractual"] = df["REGCT"].astype(str).map(REGIMEN_CONTRACTUAL).fillna("Otro")

    d["diag_princ"] = df["DIAG_PRINC"].astype(str).str[:4]
    # DIAG_SECUN está vacío en toda la base (campo descontinuado): se usa DIAGSEC1
    sec = df["DIAGSEC1"].astype(str).str.strip()
    sec = sec.where(~sec.isin(["", "0000", "nan", "None"]), None)
    d["tiene_diag_sec"] = sec.notna().astype(int)
    cap = sec.str[:1].map(CAPITULO_CIE10)
    # D50-D89 es el capítulo III y H60-H95 el VIII
    cap = cap.mask(sec.str[:3].between("D50", "D89"), "III").mask(sec.str[:3].between("H60", "H95"), "VIII")
    d["capitulo_diag_sec"] = cap.fillna("Ninguno")
    extra = df[[f"DIAGSEC{i}" for i in range(1, 10)]].astype(str).apply(
        lambda s: s.str.strip().replace({"": None, "0000": None, "nan": None, "None": None}))
    d["n_diag_sec"] = extra.notna().sum(axis=1)

    d["proc_rea"] = df["PROC_REA"].astype(str)
    d["proc_solic"] = df["PROC_SOLIC"].astype(str)
    d["proc_cambio"] = (d["proc_rea"] != d["proc_solic"]).astype(int)
    d["grupo_proc"] = d["proc_rea"].str[:4]

    d["dias_perm"] = df["DIAS_PERM"]
    d["dias_uci"] = df["UTI_MES_TO"].fillna(0)
    d["uso_uci"] = (d["dias_uci"] > 0).astype(int)
    d["tipo_uci"] = df["MARCA_UTI"].astype(str).str.zfill(2).map(TIPO_UCI).fillna("Otra")
    d["dias_uci_intermedia"] = df["UTI_INT_TO"].fillna(0)
    d["muerte"] = pd.to_numeric(df["MORTE"], errors="coerce").fillna(0).astype(int)
    d["desenlace"] = df["COBRANCA"].astype(str).str[:1].map(DESENLACE).fillna("Otro")
    d["cnes"] = df["CNES"].astype(str)

    # Tamaño del hospital para esta enfermedad: internaciones K42 que atendió en el periodo.
    d["volumen_hospital"] = d.groupby("cnes")["cnes"].transform("size")
    return d


def leer_cnes(grupo, columnas):
    """Junta los 27 archivos de un grupo del CNES (LT o ST) de junio de 2025."""
    partes = [pd.read_parquet(r, columns=columnas)
              for r in sorted(CARPETA_CNES.glob(f"{grupo}[A-Z][A-Z]2506.parquet"))]
    return pd.concat(partes, ignore_index=True)


def tabla_hospitales():
    """Una fila por hospital (CNES) con sus camas y su tipo de establecimiento."""
    camas = leer_cnes("LT", ["CNES", "TP_LEITO", "CODLEITO", "QT_EXIST", "QT_SUS"])
    for c in ["QT_EXIST", "QT_SUS"]:
        camas[c] = pd.to_numeric(camas[c], errors="coerce").fillna(0)
    es_uci = camas["CODLEITO"].astype(str).str.zfill(2).isin(CAMAS_UCI)
    es_cirugia = camas["TP_LEITO"].astype(str) == "1"
    camas["QT_UCI"] = camas["QT_EXIST"].where(es_uci, 0)
    camas["QT_CIRUGIA"] = camas["QT_EXIST"].where(es_cirugia, 0)
    hosp = camas.groupby("CNES").agg(camas_total=("QT_EXIST", "sum"),
                                     camas_sus=("QT_SUS", "sum"),
                                     camas_uci=("QT_UCI", "sum"),
                                     camas_cirugia=("QT_CIRUGIA", "sum"))
    ficha = leer_cnes("ST", ["CNES", "TP_UNID"]).drop_duplicates("CNES").set_index("CNES")
    hosp = hosp.join(ficha, how="outer")
    hosp["tipo_unidad"] = hosp["TP_UNID"].astype(str).str.zfill(2).map(TIPO_UNIDAD).fillna("Otro")
    return hosp.drop(columns="TP_UNID")


def tabla_poblacion():
    """Población estimada de cada municipio (IBGE): promedio de 2024 y 2025."""
    partes = []
    for ruta in sorted(CARPETA_IBGE.glob("POPTBR2[45].parquet")):
        p = pd.read_parquet(ruta)
        partes.append(pd.DataFrame({"municipio": p["MUNIC_RES"].astype(str).str[:6],
                                    "poblacion": pd.to_numeric(p["POPULACAO"], errors="coerce")}))
    return pd.concat(partes).groupby("municipio")["poblacion"].mean()


def agregar_fuentes(d):
    """Pega a cada internación las características del hospital (CNES) y del municipio (IBGE)."""
    d = d.join(tabla_hospitales(), on="cnes")
    d["tipo_unidad"] = d["tipo_unidad"].fillna("Sin dato en el CNES")
    poblacion = tabla_poblacion()
    d["poblacion_mun_hosp"] = d["municipio_hosp"].map(poblacion)
    d["poblacion_mun_res"] = d["municipio_res"].map(poblacion)
    return d


def preparar(guardar=True):
    """Corre todo y guarda datos/k42_limpio.parquet."""
    bruto = cargar_bruto()
    limpio, bitacora = limpiar(bruto)
    datos = construir_variables(limpio)
    datos = agregar_fuentes(datos)
    for c in PROXIES + CANTIDADES_FACTURADAS:
        datos[c] = limpio[c]
    if guardar:
        datos.to_parquet(LIMPIO)
        bitacora.to_csv(AQUI / "salidas" / "bitacora_limpieza.csv", index=False)
    return datos, bitacora


if __name__ == "__main__":
    datos, bitacora = preparar()
    print(bitacora.to_string(index=False))
    print(datos.shape)
