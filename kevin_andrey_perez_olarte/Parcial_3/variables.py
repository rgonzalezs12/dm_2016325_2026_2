"""variables.py - Decodificación, edad, fechas y construcción de variables del SIH-RD.

Las tablas de decodificación siguen la documentación del DATASUS (layout del SIH-RD). Si en `diccionario_sih_rd.csv`
hay diferencias, ese archivo manda: ajuste los diccionarios de este módulo. Un código sin decodificar se deja como
«código X» (no se descarta información)."""
from __future__ import annotations

import numpy as np
import pandas as pd

import config

SEXO = {"1": "Masculino", "3": "Femenino"}          # 0 y 9 = ignorado (diccionario del curso)
RACA = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla", "05": "Indígena", "99": "Sin información"}
CAR_INT = {"01": "Electiva", "02": "Urgencia", "03": "Accidente en el trabajo", "04": "Accidente en el trayecto al trabajo",
           "05": "Otro accidente de tránsito", "06": "Lesión/envenenamiento (agente químico o físico)"}
ESPEC = {"01": "Cirugía", "02": "Obstetricia", "03": "Clínica médica", "04": "Crónicos", "05": "Psiquiatría",
         "06": "Neumología sanitaria", "07": "Pediatría", "08": "Rehabilitación"}
COMPLEX = {"01": "Atención básica", "02": "Mediana complejidad", "03": "Alta complejidad"}
IDENT = {"1": "AIH principal", "3": "AIH de continuación", "5": "AIH de larga permanencia"}      # diccionario del curso
MORTE = {"0": "Alta", "1": "Fallecimiento"}


def decodificar(serie: pd.Series, tabla: dict, ancho: int | None = None, ignorar: tuple = ()) -> pd.Series:
    """Mapea códigos a etiquetas; un código fuera de la tabla queda como «código X»; vacío -> NaN."""
    s = serie.astype("string").str.strip()
    if ancho:
        s = s.str.zfill(ancho)
    vac = s.isna() | (s == "") | (s.str.lower() == "nan") | s.isin(list(ignorar))
    out = s.map(tabla).astype("object")
    sin = out.isna() & ~vac
    out[sin] = "código " + s[sin]
    out[vac] = np.nan
    return out


def edad_en_anios(idade, cod_idade) -> pd.Series:
    """Edad en años según COD_IDADE (diccionario del curso: 2 días, 3 meses, 4 años, 5 más de 100 años). Otra unidad -> NaN."""
    i = pd.to_numeric(idade, errors="coerce")
    c = pd.to_numeric(cod_idade, errors="coerce")
    out = np.select([c == 4, c == 3, c == 2, c == 5], [i, i / 12.0, i / 365.25, 100 + i], default=np.nan)
    return pd.Series(out, index=i.index, dtype="float64")


def grupo_edad(edad: pd.Series) -> pd.Series:
    cortes = [-0.001, 1, 5, 10, 15, 20, 30, 40, 50, 60, 70, 80, 200]
    et = ["<1", "1-4", "5-9", "10-14", "15-19", "20-29", "30-39", "40-49", "50-59", "60-69", "70-79", "80+"]
    return pd.cut(edad, cortes, labels=et).astype("object")


def parsear_fecha(serie: pd.Series) -> pd.Series:
    """Acepta AAAAMMDD (formato DBC) o texto ISO. Fecha inválida -> NaT."""
    s = serie.astype("string").str.strip().str.slice(0, 10)
    comp = s.str.fullmatch(r"\d{8}").fillna(False)
    a = pd.to_datetime(s.where(comp), format="%Y%m%d", errors="coerce")
    b = pd.to_datetime(s.where(~comp), errors="coerce")
    return a.fillna(b)


# ----- Capítulos de la CIE-10 ------------------------------------------------------------------------------
_CAPITULOS = [("A00", "B99", "I Infecciosas"), ("C00", "D48", "II Neoplasias"), ("D50", "D89", "III Sangre/inmunidad"),
              ("E00", "E90", "IV Endocrinas/metabólicas"), ("F00", "F99", "V Mentales"), ("G00", "G99", "VI Sistema nervioso"),
              ("H00", "H59", "VII Ojo"), ("H60", "H95", "VIII Oído"), ("I00", "I99", "IX Circulatorio"),
              ("J00", "J99", "X Respiratorio"), ("K00", "K93", "XI Digestivo"), ("L00", "L99", "XII Piel"),
              ("M00", "M99", "XIII Osteomuscular"), ("N00", "N99", "XIV Genitourinario"), ("O00", "O99", "XV Embarazo/parto"),
              ("P00", "P96", "XVI Perinatal"), ("Q00", "Q99", "XVII Malformaciones"), ("R00", "R99", "XVIII Síntomas"),
              ("S00", "T98", "XIX Traumatismos"), ("V01", "Y98", "XX Causas externas"), ("Z00", "Z99", "XXI Factores de salud"),
              ("U00", "U99", "XXII Códigos especiales")]


def _mapa_capitulos() -> dict:
    m = {}
    for a, b, nombre in _CAPITULOS:
        for letra in sorted({a[0], b[0]}):
            for n in range(100):
                cod = f"{letra}{n:02d}"
                if a <= cod <= b:
                    m[cod] = nombre
    return m


_MAP_CAP = _mapa_capitulos()


def capitulo_cid10(codigos: pd.Series) -> pd.Series:
    """Capítulo CIE-10 a partir de los 3 primeros caracteres del código. Vacío o inválido -> NaN."""
    return codigos.astype("string").str.strip().str.upper().str.slice(0, 3).map(_MAP_CAP).astype("object")


# ----- Construcción de variables ---------------------------------------------------------------------------
def columnas_dx_secundario(df: pd.DataFrame) -> list[str]:
    return [c for c in df.columns if c.startswith("DIAGSEC") and not c.startswith("DIAGSEC_")
            and not c.startswith("TPDISEC")] + [c for c in ("DIAG_SECUN",) if c in df.columns]


def construir_variables(df: pd.DataFrame) -> pd.DataFrame:
    """Agrega las variables derivadas (no modifica las originales)."""
    d = df.copy()
    d["edad_anios"] = edad_en_anios(d.get("IDADE"), d.get("COD_IDADE"))
    d["grupo_edad"] = grupo_edad(d["edad_anios"])
    d["sexo"] = decodificar(d.get("SEXO"), SEXO, ignorar=("0", "9"))
    d["raza_color"] = decodificar(d.get("RACA_COR"), RACA, ancho=2)
    d["caracter_internacion"] = decodificar(d.get("CAR_INT"), CAR_INT, ancho=2)
    d["especialidad_cama"] = decodificar(d.get("ESPEC"), ESPEC, ancho=2)
    d["complejidad"] = decodificar(d.get("COMPLEX"), COMPLEX, ancho=2)
    d["tipo_aih"] = decodificar(d.get("IDENT"), IDENT)
    d["desenlace"] = decodificar(d.get("MORTE"), MORTE)
    d["uf"] = d["UF_DESCARGA"] if "UF_DESCARGA" in d else np.nan
    d["region"] = d["uf"].map(config.REGION)
    d["mes_inter"] = d["fecha_inter"].dt.month
    d["dia_semana_inter"] = d["fecha_inter"].dt.dayofweek
    d["anio_competencia"] = pd.to_numeric(d.get("ANO_CMPT"), errors="coerce")
    d["mes_competencia"] = pd.to_numeric(d.get("MES_CMPT"), errors="coerce")
    d["t_competencia"] = (d["anio_competencia"] - config.ANIOS[0]) * 12 + d["mes_competencia"]
    mr, mm = d.get("MUNIC_RES"), d.get("MUNIC_MOV")
    if mr is not None and mm is not None:
        a, b = mr.astype("string").str.strip(), mm.astype("string").str.strip()
        d["fuera_municipio_residencia"] = np.where(a.isna() | b.isna(), np.nan, (a != b).astype(float))
    sec = columnas_dx_secundario(d)
    if sec:
        s = d[sec].apply(lambda c: c.astype("string").str.strip().replace({"": pd.NA, "0000": pd.NA, "nan": pd.NA}))
        d["n_dx_secundarios"] = s.notna().sum(axis=1)
        d["tiene_dx_secundario"] = (d["n_dx_secundarios"] > 0).astype(int)
        primero = s.bfill(axis=1).iloc[:, 0]
        d["cap_dx_secundario"] = capitulo_cid10(primero).fillna("Sin dx secundario")
    dx = d["DIAG_PRINC"].astype("string").str.strip().str.upper()
    d["dx_princ_3"], d["dx_princ_4"] = dx.str.slice(0, 3), dx.str.slice(0, 4)
    proc = d.get("PROC_REA").astype("string").str.strip() if "PROC_REA" in d else None
    if proc is not None:
        d["proc_grupo"], d["proc_subgrupo"] = proc.str.slice(0, 2), proc.str.slice(0, 4)
    # según el diccionario: UTI_MES_TO = total de días en UCI; UTI_INT_TO = total de días en unidad INTERMEDIA
    if "UTI_MES_TO" in d:
        d["uti_dias"] = pd.to_numeric(d["UTI_MES_TO"], errors="coerce").fillna(0)
        d["usa_uti"] = (d["uti_dias"] > 0).astype(int)
    if "UTI_INT_TO" in d:
        d["uti_intermedia_dias"] = pd.to_numeric(d["UTI_INT_TO"], errors="coerce").fillna(0)
    tu = [c for c in ("MARCA_UTI", "MARCA_UCI") if c in d]
    if tu:
        t = d[tu[0]].astype("string").str.strip()
        for c in tu[1:]:
            t = t.where(t.notna() & ~t.isin(["", "0", "00"]), d[c].astype("string").str.strip())
        d["tipo_uci"] = t.where(~t.isin(["", "0", "00"]), "sin UCI")
    return d
