"""
limpieza.py
-----------
Limpieza, construcción de variables, partición train/test e identificación de proxies.

Módulo de funciones: no imprime ni guarda archivos; cada función recibe un DataFrame
y devuelve el resultado (y, cuando aplica, una tabla de control para el informe).
El documento taller_3.qmd las llama en orden.

Todas las operaciones de limpieza son deterministas, fila por fila (no aprenden
parámetros de los datos), por eso se aplican a toda la base ANTES de la partición.
La evidencia de proxies que usa la variable objetivo se calcula SOLO con train.
"""

import os
import urllib.request

import numpy as np
import pandas as pd
from sklearn.model_selection import train_test_split

# ---------------------------------------------------------------------------
# Constantes y diccionarios de decodificación (fuente: documentación SIH/DATASUS)
# ---------------------------------------------------------------------------
UFS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT", "PA",
       "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"]

REGION = {**dict.fromkeys(["AC", "AM", "AP", "PA", "RO", "RR", "TO"], "Norte"),
          **dict.fromkeys(["AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE"], "Nordeste"),
          **dict.fromkeys(["ES", "MG", "RJ", "SP"], "Sudeste"),
          **dict.fromkeys(["PR", "RS", "SC"], "Sur"),
          **dict.fromkeys(["DF", "GO", "MS", "MT"], "Centro-Oeste")}

SEXO = {1: "Masculino", 2: "Femenino", 3: "Femenino"}
RACA_COR = {1: "Blanca", 2: "Negra", 3: "Parda", 4: "Amarilla", 5: "Indígena", 99: "Sin información"}
CAR_INT = {1: "Electiva", 2: "Urgencia", 3: "Accidente laboral", 4: "Accidente de trayecto",
           5: "Otro accidente de trabajo", 6: "Otras lesiones/envenenamientos"}
ESPEC = {1: "Quirúrgica", 2: "Obstétrica", 3: "Clínica", 4: "Crónicos", 5: "Psiquiatría",
         7: "Pediatría", 8: "Rehabilitación", 14: "Hospital día salud mental",
         87: "Salud mental (clínico)"}
DESENLACE = {1: "Alta", 2: "Permanencia", 3: "Transferencia", 4: "Óbito", 5: "Cierre administrativo"}
SUSTANCIA = {"F10": "Alcohol", "F11": "Opioides", "F12": "Cannabinoides", "F13": "Sedantes/hipnóticos",
             "F14": "Cocaína", "F15": "Otros estimulantes", "F16": "Alucinógenos", "F17": "Tabaco",
             "F18": "Solventes volátiles", "F19": "Múltiples drogas"}
CUADRO = {"0": "Intoxicación aguda", "1": "Uso nocivo", "2": "Síndrome de dependencia",
          "3": "Abstinencia", "4": "Abstinencia con delirio", "5": "Trastorno psicótico",
          "6": "Síndrome amnésico", "7": "Trastorno residual/tardío", "8": "Otros trastornos",
          "9": "No especificado"}

CAPITALES = ["110020", "120040", "130260", "140010", "150140", "160030", "172100", "211130",
             "221100", "230440", "240810", "250750", "261160", "270430", "280030", "292740",
             "310620", "320530", "330455", "355030", "410690", "420540", "431490", "500270",
             "510340", "520870", "530010"]

URL_IBGE = "https://ftp.ibge.gov.br/Estimativas_de_Populacao/Estimativas_2025/POP2025_20260113.xls"

CODIGOS_TEXTO = ["N_AIH", "DIAG_PRINC", "PROC_REA", "PROC_SOLIC", "MUNIC_RES", "MUNIC_MOV",
                 "CNES", "CEP", "ETNIA", "CBOR", "CNAER"] + [f"DIAGSEC{i}" for i in range(1, 10)]

IDENTIFICADORES = ["CGC_HOSP", "CNPJ_MANT", "CPF_AUT", "GESTOR_CPF", "GESTOR_COD", "GESTOR_DT",
                   "REMESSA", "SEQUENCIA", "SEQ_AIH5", "CEP", "NASC", "AUD_JUST", "SIS_JUST", "UF_ZI"]
AUXILIARES = ["ANO_CMPT", "MES_CMPT", "ANO_ARCHIVO", "MES_ARCHIVO", "UF_ARCHIVO", "IDENT",
              "IDADE", "COD_IDADE", "TIENE_INICIAL", "CORTADA_INICIO", "ABIERTA_FINAL", "DIAG_SECUN"]
CLAVE = {"N_AIH", "VAL_TOT", "MORTE", "N_REGISTROS", "LARGA_PERM", "USO_UTI", "DIAS_PERM"}


# ---------------------------------------------------------------------------
# 1. Lectura y cobertura
# ---------------------------------------------------------------------------
def leer_registros(ruta):
    """Lee la base de AIH F10-F19. Los códigos se leen como texto (ceros a la izquierda)."""
    df = pd.read_csv(ruta, low_memory=False, dtype={c: "string" for c in CODIGOS_TEXTO})
    for c in ["DT_INTER", "DT_SAIDA", "NASC"]:
        df[c] = pd.to_datetime(df[c], errors="coerce")
    return df


def celdas_vacias(df):
    """Combinaciones UF x año x mes (del archivo de origen) sin registros F10-F19."""
    conteo = df.groupby(["UF_ARCHIVO", "ANO_ARCHIVO", "MES_ARCHIVO"]).size()
    rejilla = pd.MultiIndex.from_product([UFS, [2024, 2025], range(1, 13)],
                                         names=["UF_ARCHIVO", "ANO_ARCHIVO", "MES_ARCHIVO"])
    conteo = conteo.reindex(rejilla, fill_value=0)
    return conteo[conteo == 0].reset_index(name="registros")


# ---------------------------------------------------------------------------
# 2. Registros repetidos y agregación a internaciones
# ---------------------------------------------------------------------------
def diagnostico_repetidos(df):
    """Cifras para entender por qué se repite N_AIH."""
    frec = df["N_AIH"].value_counts()
    cifras = pd.Series({
        "filas idénticas": df.duplicated().sum(),
        "misma AIH en el mismo mes de competencia": df.duplicated(["N_AIH", "ANO_CMPT", "MES_CMPT"]).sum(),
        "internaciones con más de un registro": (frec > 1).sum(),
        "filas de esas internaciones": frec[frec > 1].sum(),
        "máximo de registros por internación": frec.max(),
    }, name="n")
    cruce = pd.crosstab(df["IDENT"], df["N_AIH"].duplicated(keep=False)
                        .map({False: "N_AIH único", True: "N_AIH repetido"}), margins=True)
    return cifras, cruce


def agregar_internaciones(df):
    """
    Una fila por N_AIH. Montos, diarias y días de UTI se suman (cada AIH mensual cobra
    una parte); fechas: primera entrada y última salida; desenlace: último registro;
    resto de atributos: primer registro.
    """
    df = df.drop_duplicates().sort_values(["N_AIH", "ANO_CMPT", "MES_CMPT", "SEQUENCIA"]).copy()
    df["_es_inicial"] = df["IDENT"].eq(1)
    df["_es_larga"] = df["IDENT"].eq(5)
    df["_uti"] = df["UTI_MES_TO"].gt(0) | ~df["MARCA_UTI"].isin([0, 99])

    suma = [c for c in df.columns if c.startswith("VAL_")] + \
           [c for c in ["US_TOT", "QT_DIARIAS", "UTI_MES_TO", "DIAR_ACOM"] if c in df.columns]
    g = df.groupby("N_AIH", sort=False)
    agregado = g[suma].sum().join(g.agg(
        DT_INTER=("DT_INTER", "min"), DT_SAIDA=("DT_SAIDA", "max"),
        DIAS_PERM_SUMA=("DIAS_PERM", "sum"), MORTE=("MORTE", "max"),
        COBRANCA=("COBRANCA", "last"), N_REGISTROS=("IDENT", "size"),
        TIENE_INICIAL=("_es_inicial", "max"), LARGA_PERM=("_es_larga", "max"),
        USO_UTI=("_uti", "max"),
    ))
    primero = g.head(1).set_index("N_AIH")
    primero = primero.drop(columns=[c for c in primero.columns
                                    if c in agregado.columns or c.startswith("_") or c == "DIAS_PERM"])
    return primero.join(agregado).reset_index().copy()


# ---------------------------------------------------------------------------
# 3. Definición de la población (exclusiones)
# ---------------------------------------------------------------------------
def excluir_incompletas(base):
    """Excluye internaciones cortadas al inicio (sin AIH inicial) o abiertas al final (permanencia)."""
    base = base.copy()
    base["CORTADA_INICIO"] = ~base["TIENE_INICIAL"].astype(bool)
    base["ABIERTA_FINAL"] = base["COBRANCA"].between(21, 29)
    tabla = pd.crosstab(base["CORTADA_INICIO"], base["ABIERTA_FINAL"], margins=True)
    return base[~base["CORTADA_INICIO"] & ~base["ABIERTA_FINAL"]].copy(), tabla


def validar_fechas(base):
    """Recalcula días de permanencia desde las fechas y excluye fechas inválidas."""
    base = base.copy()
    base["DIAS_PERM"] = (base["DT_SAIDA"] - base["DT_INTER"]).dt.days
    invalidas = base["DT_INTER"].isna() | base["DT_SAIDA"].isna() | (base["DIAS_PERM"] < 0)
    dif = (base["DIAS_PERM"] - base["DIAS_PERM_SUMA"]).abs()
    resumen = pd.Series({
        "fechas faltantes o salida antes del ingreso": invalidas.sum(),
        "días calculados = DIAS_PERM registrado": (dif == 0).sum(),
        "diferencia de 1 día": (dif == 1).sum(),
        "diferencia mayor a 1 día": (dif > 1).sum(),
    }, name="n")
    return base[~invalidas].copy(), resumen


def excluir_costo_nulo(base):
    """Excluye internaciones con VAL_TOT <= 0; devuelve su distribución por especialidad."""
    nulos = base["VAL_TOT"] <= 0
    por_espec = base.loc[nulos, "ESPEC"].map(ESPEC).fillna("Otra").value_counts().rename("n")
    return base[~nulos].copy(), por_espec


# ---------------------------------------------------------------------------
# 4. Edad, decodificación y variables derivadas
# ---------------------------------------------------------------------------
def calcular_edad(base):
    """Edad en años desde IDADE y COD_IDADE (1 h, 2 días, 3 meses, 4 años, 5 = +100 años)."""
    base = base.copy()
    factor = base["COD_IDADE"].map({1: 1 / 8760, 2: 1 / 365.25, 3: 1 / 12, 4: 1, 5: 1})
    base["EDAD"] = base["IDADE"] * factor + np.where(base["COD_IDADE"].eq(5), 100, 0)
    edad_nasc = (base["DT_INTER"] - base["NASC"]).dt.days / 365.25
    control = pd.Series({
        "edad faltante": base["EDAD"].isna().sum(),
        "difiere más de 1 año de la edad según NASC": ((base["EDAD"] - edad_nasc).abs() > 1).sum(),
    }, name="n")
    base["GRUPO_EDAD"] = pd.cut(base["EDAD"], [-0.01, 17, 29, 44, 59, 200],
                                labels=["0-17", "18-29", "30-44", "45-59", "60+"])
    return base, control


def decodificar(base):
    """Traduce los códigos a categorías legibles."""
    base = base.copy()
    base["SEXO"] = base["SEXO"].map(SEXO).fillna("Sin información")
    base["RACA_COR"] = base["RACA_COR"].map(RACA_COR).fillna("Sin información")
    base["CAR_INT"] = base["CAR_INT"].map(CAR_INT).fillna("Otro")
    base["ESPEC"] = base["ESPEC"].map(ESPEC).fillna("Otra")
    base["DESENLACE"] = (base["COBRANCA"] // 10).map(DESENLACE).fillna("Otro")
    base.loc[base["MORTE"].eq(1), "DESENLACE"] = "Óbito"
    base["SUSTANCIA"] = base["DIAG_PRINC"].str[:3].map(SUSTANCIA)
    base["CUADRO"] = base["DIAG_PRINC"].str[3:4].map(CUADRO).fillna("Sin cuarto carácter")
    base["UF"] = base["UF_ARCHIVO"]
    base["REGION"] = base["UF"].map(REGION)
    return base


def construir_variables(base):
    """Variables de calendario, desplazamiento y diagnósticos secundarios."""
    base = base.copy()
    base["ANO_INTER"] = base["DT_INTER"].dt.year
    base["MES_INTER"] = base["DT_INTER"].dt.month
    base["DIA_SEMANA_INTER"] = base["DT_INTER"].dt.dayofweek          # 0 = lunes
    base["FUERA_MUNIC"] = (base["MUNIC_RES"] != base["MUNIC_MOV"]).astype(int)
    cols = [f"DIAGSEC{i}" for i in range(1, 10) if f"DIAGSEC{i}" in base.columns]
    dsec = base[cols].replace({"": pd.NA, "0": pd.NA})
    base["N_DIAG_SEC"] = dsec.notna().sum(axis=1)
    base["TIENE_DIAG_SEC"] = (base["N_DIAG_SEC"] > 0).astype(int)
    base["CAPITULO_DIAG_SEC"] = dsec.bfill(axis=1).iloc[:, 0].str[:1].fillna("Ninguno")
    return base.drop(columns=cols)


def _a_numero(serie):
    num = pd.to_numeric(serie, errors="coerce")
    texto = serie.astype(str).str.replace(r"\(.*?\)", "", regex=True).str.replace(r"\D", "", regex=True)
    return num.fillna(pd.to_numeric(texto, errors="coerce"))


def leer_ibge(ruta):
    """Población municipal IBGE (1/7/2025), indexada por el código de 6 dígitos del SIH."""
    if not os.path.exists(ruta):
        urllib.request.urlretrieve(URL_IBGE, ruta)
    hojas = pd.read_excel(ruta, sheet_name=None, header=None)
    hoja = next(h for nombre, h in hojas.items() if "MUNIC" in nombre.upper())
    fila = hoja.index[hoja.astype(str).apply(lambda r: r.str.contains("COD. MUNIC").any(), axis=1)][0]
    pob = hoja.iloc[fila + 1:, :5].copy()
    pob.columns = ["UF_IBGE", "COD_UF", "COD_MUNIC", "NOMBRE_MUNIC", "POBLACION"]
    for c in ["COD_UF", "COD_MUNIC", "POBLACION"]:
        pob[c] = _a_numero(pob[c])
    pob = pob.dropna(subset=["COD_UF", "COD_MUNIC", "POBLACION"])
    pob["MUNIC6"] = (pob["COD_UF"].astype(int).astype(str).str.zfill(2)
                     + pob["COD_MUNIC"].astype(int).astype(str).str.zfill(5)).str[:6]
    return pob.set_index("MUNIC6")


def agregar_ibge(base, pob):
    """Población del municipio del hospital y de residencia, y si el hospital está en una capital."""
    base = base.copy()
    base["POB_MUNIC_HOSP"] = base["MUNIC_MOV"].map(pob["POBLACION"])
    base["POB_MUNIC_RES"] = base["MUNIC_RES"].map(pob["POBLACION"])
    base["HOSP_EN_CAPITAL"] = base["MUNIC_MOV"].isin(CAPITALES).astype(int)
    control = pd.Series({
        "municipios en la tabla IBGE": len(pob),
        "capitales encontradas": pob.index.isin(CAPITALES).sum(),
        "sin población (municipio del hospital)": base["POB_MUNIC_HOSP"].isna().sum(),
        "sin población (municipio de residencia)": base["POB_MUNIC_RES"].isna().sum(),
    }, name="n")
    return base, control


# ---------------------------------------------------------------------------
# 5. Columnas vacías, constantes e identificadores
# ---------------------------------------------------------------------------
def quitar_columnas(base):
    """Elimina columnas constantes, identificadores y auxiliares. Devuelve la tabla de calidad."""
    calidad = pd.DataFrame({
        "pct_faltante": base.isna().mean(),
        "pct_cero": base.eq(0).mean(),
        "n_distintos": base.nunique(dropna=True),
    }).round(3)
    constantes = [c for c in calidad.index[calidad["n_distintos"] <= 1] if c not in CLAVE]
    eliminar = sorted(set(constantes + [c for c in IDENTIFICADORES + AUXILIARES if c in base.columns]))
    motivo = pd.Series({c: ("constante" if c in constantes else
                            "identificador / texto libre" if c in IDENTIFICADORES else "auxiliar")
                        for c in eliminar}, name="motivo")
    return base.drop(columns=eliminar), calidad, motivo



# ---------------------------------------------------------------------------
# 5b. Valores faltantes en general (todas las columnas, no solo el costo)
# ---------------------------------------------------------------------------
# Categorías que, en la base ya decodificada, significan "sin dato"
CATEGORIAS_SIN_DATO = ["Sin información", "Otra", "Otro", "Sin cuarto carácter"]


def resumen_faltantes(df, categorias=CATEGORIAS_SIN_DATO):
    """
    Faltantes de TODAS las columnas de `df`. Cuenta tres formas de "sin dato":
    celdas vacías (NaN), texto vacío y categorías que codifican la ausencia
    (por defecto CATEGORIAS_SIN_DATO). Devuelve solo las columnas con algún faltante,
    de mayor a menor porcentaje.
    """
    def es_texto(c):
        return (pd.api.types.is_string_dtype(c) or pd.api.types.is_object_dtype(c)
                or isinstance(c.dtype, pd.CategoricalDtype))

    nan = df.isna().sum()
    vacio = pd.Series(0, index=df.columns)
    sin_dato = pd.Series(0, index=df.columns)
    for col in df.columns:
        if es_texto(df[col]):
            texto = df[col].astype("string")
            vacio[col] = int(texto.str.strip().eq("").sum())
            sin_dato[col] = int(texto.isin(categorias).sum())

    t = pd.DataFrame({"n_NaN": nan, "n_texto_vacio": vacio, "n_categoria_sin_dato": sin_dato})
    t["n_faltante"] = t.sum(axis=1)
    t["% faltante"] = (100 * t["n_faltante"] / len(df)).round(2)
    return t[t["n_faltante"] > 0].sort_values("% faltante", ascending=False)

# ---------------------------------------------------------------------------
# 6. Partición train / test
# ---------------------------------------------------------------------------
def particionar(base, prop_test=0.2, semilla=2025):
    """
    Agrega la columna PARTICION ('train'/'test'). Partición aleatoria, estratificada por
    deciles de log(VAL_TOT) para que la distribución del costo sea similar en ambos conjuntos.
    """
    base = base.copy()
    estratos = pd.qcut(np.log(base["VAL_TOT"]), q=10, labels=False, duplicates="drop")
    idx_train, idx_test = train_test_split(base.index, test_size=prop_test,
                                           random_state=semilla, stratify=estratos)
    base["PARTICION"] = "train"
    base.loc[idx_test, "PARTICION"] = "test"
    control = base.groupby("PARTICION")["VAL_TOT"].describe(percentiles=[0.25, 0.5, 0.75, 0.95]).round(1)
    return base, control


# ---------------------------------------------------------------------------
# Todo el flujo de preparación en una sola llamada
# ---------------------------------------------------------------------------
def preparar_base(ruta_datos, ruta_ibge):
    """
    Ejecuta la limpieza completa. Devuelve la base de internaciones (con la columna
    PARTICION) y un diccionario `reporte` con las tablas de control de cada paso.
    """
    reporte, bitacora = {}, []

    df = leer_registros(ruta_datos)
    bitacora.append(("Registros AIH leídos", len(df)))
    reporte["faltantes_registros"] = resumen_faltantes(df)
    reporte["celdas_vacias"] = celdas_vacias(df)
    reporte["repetidos"], reporte["ident_repetidos"] = diagnostico_repetidos(df)

    base = agregar_internaciones(df)
    bitacora.append(("Internaciones (N_AIH únicos)", len(base)))
    base, reporte["incompletas"] = excluir_incompletas(base)
    bitacora.append(("Internaciones completas", len(base)))
    base, reporte["fechas"] = validar_fechas(base)
    bitacora.append(("Con fechas válidas", len(base)))
    base, reporte["costo_nulo"] = excluir_costo_nulo(base)
    bitacora.append(("Con costo positivo (población de estudio)", len(base)))

    base, reporte["edad"] = calcular_edad(base)
    base = construir_variables(decodificar(base))
    pob = leer_ibge(ruta_ibge)
    base, reporte["ibge"] = agregar_ibge(base, pob)
    reporte["capitales"] = pob.loc[pob.index.intersection(CAPITALES), "NOMBRE_MUNIC"].tolist()
    base, reporte["calidad"], reporte["eliminadas"] = quitar_columnas(base)
    reporte["faltantes_base"] = resumen_faltantes(base)

    base, reporte["particion"] = particionar(base)
    reporte["bitacora"] = pd.DataFrame(bitacora, columns=["paso", "filas"])
    return base, reporte


# ---------------------------------------------------------------------------
# 7. Identificación de proxies (la evidencia que usa VAL_TOT se calcula con TRAIN)
# ---------------------------------------------------------------------------
COMPONENTES = ["VAL_SH", "VAL_SP", "VAL_SADT", "VAL_RN", "VAL_ACOMP", "VAL_ORTP", "VAL_SANGUE",
               "VAL_SADTSR", "VAL_TRANSP", "VAL_OBSANG", "VAL_PED1AC"]
CANDIDATAS_PROXY = ["VAL_UTI", "VAL_SH_FED", "VAL_SH_GES", "VAL_SP_FED", "VAL_SP_GES", "US_TOT",
                    "DIAS_PERM", "DIAS_PERM_SUMA", "QT_DIARIAS", "UTI_MES_TO", "DIAR_ACOM", "N_REGISTROS"]

# Cuándo se conoce cada variable: al ingreso, solo al alta, o si es parte del costo
MOMENTO = {
    **dict.fromkeys(["SEXO", "GRUPO_EDAD", "EDAD", "RACA_COR", "CAR_INT", "ESPEC", "SUSTANCIA",
                     "CUADRO", "UF", "REGION", "CNES", "GESTAO", "NAT_JUR", "PROC_SOLIC",
                     "FUERA_MUNIC", "HOSP_EN_CAPITAL", "POB_MUNIC_HOSP", "POB_MUNIC_RES",
                     "MES_INTER", "DIA_SEMANA_INTER", "ANO_INTER"], "ingreso"),
    **dict.fromkeys(["PROC_REA", "TIENE_DIAG_SEC", "N_DIAG_SEC", "CAPITULO_DIAG_SEC", "DESENLACE",
                     "USO_UTI", "LARGA_PERM", "DIAS_PERM", "UTI_MES_TO", "QT_DIARIAS", "DIAR_ACOM",
                     "N_REGISTROS"], "alta"),
    **dict.fromkeys(COMPONENTES + ["VAL_UTI", "VAL_SH_FED", "VAL_SH_GES", "VAL_SP_FED",
                                   "VAL_SP_GES", "US_TOT"], "parte del costo"),
}
# Códigos que, aunque sean números, son categorías
CATEGORICAS_NUMERICAS = {"NAT_JUR", "GESTAO", "MES_INTER", "DIA_SEMANA_INTER", "ANO_INTER",
                         "FUERA_MUNIC", "HOSP_EN_CAPITAL", "TIENE_DIAG_SEC", "USO_UTI", "LARGA_PERM"}


def evidencia_suma(datos):
    """¿Los componentes reconstruyen VAL_TOT? ¿US_TOT es VAL_TOT en dólares?"""
    comp = [c for c in COMPONENTES if c in datos.columns]
    dif = (datos["VAL_TOT"] - datos[comp].sum(axis=1)).abs()
    tasa = (datos["VAL_TOT"] / datos["US_TOT"]).replace([np.inf, -np.inf], np.nan)
    return pd.Series({
        "componentes presentes": ", ".join(comp),
        "% con VAL_TOT = suma de componentes (dif < R$0,01)": round(100 * (dif < 0.01).mean(), 2),
        "diferencia máxima (R$)": round(dif.max(), 2),
        "VAL_TOT / US_TOT: mediana": round(tasa.median(), 3),
        "VAL_TOT / US_TOT: p25": round(tasa.quantile(0.25), 3),
        "VAL_TOT / US_TOT: p75": round(tasa.quantile(0.75), 3),
    }, name="valor")


def correlaciones_proxy(train):
    """Correlación de Pearson y Spearman de cada candidata con VAL_TOT (solo train)."""
    cand = [c for c in COMPONENTES + CANDIDATAS_PROXY if c in train.columns]
    return pd.DataFrame({
        "Pearson": train[cand].corrwith(train["VAL_TOT"]),
        "Spearman": train[cand].corrwith(train["VAL_TOT"], method="spearman"),
    }).round(3).sort_values("Spearman", ascending=False)


def asociacion(train):
    """
    Asociación de cada variable con log(VAL_TOT) (solo train): η² para categóricas,
    ρ² de Spearman para numéricas. Incluye cuándo se conoce cada variable.
    """
    log_y = np.log(train["VAL_TOT"])
    sst = ((log_y - log_y.mean()) ** 2).sum()
    filas = []
    for v, momento in MOMENTO.items():
        if v not in train.columns:
            continue
        x = train[v]
        if pd.api.types.is_numeric_dtype(x) and v not in CATEGORICAS_NUMERICAS and x.nunique() > 12:
            filas.append((v, momento, "numérica", x.nunique(), x.corr(log_y, method="spearman") ** 2))
        else:
            g = log_y.groupby(x, observed=True)
            filas.append((v, momento, "categórica", x.nunique(),
                          (g.size() * (g.mean() - log_y.mean()) ** 2).sum() / sst))
    return (pd.DataFrame(filas, columns=["variable", "se conoce", "tipo", "n_valores", "η² / ρ²"])
              .sort_values("η² / ρ²", ascending=False).round(3).reset_index(drop=True))