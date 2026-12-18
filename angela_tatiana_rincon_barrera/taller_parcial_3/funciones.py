"""Funciones y tablas de decodificación compartidas por los scripts y el informe.

Las categorías se decodifican según la documentación del SIH/DATASUS
(Informe Técnico del SIH-RD) y la tabla de municipios del IBGE.
"""

import numpy as np
import pandas as pd

# --- Estados (código IBGE de los dos primeros dígitos del municipio) --------

UF_IBGE = {
    "11": "RO", "12": "AC", "13": "AM", "14": "RR", "15": "PA", "16": "AP", "17": "TO",
    "21": "MA", "22": "PI", "23": "CE", "24": "RN", "25": "PB", "26": "PE", "27": "AL",
    "28": "SE", "29": "BA", "31": "MG", "32": "ES", "33": "RJ", "35": "SP", "41": "PR",
    "42": "SC", "43": "RS", "50": "MS", "51": "MT", "52": "GO", "53": "DF",
}
REGION_IBGE = {"1": "Norte", "2": "Nordeste", "3": "Sudeste", "4": "Sur", "5": "Centro-Oeste"}

# --- Variables categóricas del SIH-RD ----------------------------------------

SEXO = {"1": "Masculino", "2": "Femenino", "3": "Femenino", "0": "Ignorado", "9": "Ignorado"}

RACA_COR = {"01": "Blanca", "02": "Negra", "03": "Parda", "04": "Amarilla",
            "05": "Indígena", "99": "Sin información"}

CAR_INT = {"01": "Electiva", "02": "Urgencia", "03": "Accidente en el trabajo",
           "04": "Accidente en el trayecto al trabajo", "05": "Accidente de tránsito",
           "06": "Otras lesiones y envenenamientos"}

ESPEC = {"01": "Quirúrgica", "02": "Obstétrica", "03": "Clínica", "04": "Crónica",
         "05": "Psiquiátrica", "06": "Tisiología", "07": "Pediátrica",
         "08": "Rehabilitación", "09": "Hospital de día"}

COMPLEX = {"01": "Atención básica", "02": "Media complejidad", "03": "Alta complejidad"}

NAT_JUR_GRUPO = {"1": "Administración pública", "2": "Entidad empresarial (privada)",
                 "3": "Entidad sin fines de lucro (filantrópica)", "4": "Persona física",
                 "5": "Organización internacional"}

# Subcategorías CIE-10 de S72 (fractura del fémur)
S72_SUBCAT = {"0": "Cuello del fémur", "1": "Pertrocantérica", "2": "Subtrocantérica",
              "3": "Diáfisis", "4": "Extremidad distal", "7": "Fracturas múltiples",
              "8": "Otras partes", "9": "Parte no especificada"}


def decodificar(serie, mapa, otro="Otro / sin dato"):
    """Decodifica una serie de códigos; normaliza ceros a la izquierda."""
    s = serie.astype("string").str.strip()
    largo = max(len(k) for k in mapa)
    s = s.str.zfill(largo)
    return s.map(mapa).fillna(otro)


def desenlace(cobranca):
    """Agrupa el motivo de salida (COBRANCA) en categorías."""
    c = cobranca.astype("string").str.strip().str.zfill(2).str[0]
    return c.map({"1": "Alta", "2": "Permanencia", "3": "Transferencia",
                  "4": "Óbito", "5": "Cierre administrativo",
                  "6": "Alta (otras)"}).fillna("Otro / sin dato")


def tipo_uci(marca):
    """Agrupa el tipo de UCI (MARCA_UTI)."""
    m = pd.to_numeric(marca, errors="coerce").fillna(0).astype(int)
    return np.select(
        [m == 0, m.between(74, 76), m.between(77, 79), m.between(80, 82), m == 83, m.between(84, 86)],
        ["Sin UCI", "UCI adulto", "UCI infantil", "UCI neonatal", "UCI quemados", "UCI coronaria"],
        default="Otra UCI",
    )


def capitulo_cie(codigo):
    """Capítulo CIE-10 (abreviado) de un diagnóstico secundario."""
    c = codigo.astype("string").str.strip().str.upper()
    letra = c.str[0]
    num = pd.to_numeric(c.str[1:3], errors="coerce")
    caida = ((letra == "W") & (num <= 19)).fillna(False).astype(bool)
    mapa = {
        "A": "Infecciosas", "B": "Infecciosas", "C": "Neoplasias", "D": "Sangre / neoplasias",
        "E": "Endocrinas y metabólicas", "F": "Mentales", "G": "Sistema nervioso",
        "H": "Ojo y oído", "I": "Circulatorio", "J": "Respiratorio", "K": "Digestivo",
        "L": "Piel", "M": "Osteomuscular", "N": "Genitourinario", "O": "Embarazo",
        "P": "Perinatales", "Q": "Congénitas", "R": "Síntomas y signos",
        "S": "Traumatismos", "T": "Traumatismos", "V": "Causa externa: transporte",
        "W": "Causa externa: otros accidentes", "X": "Causa externa: otras",
        "Y": "Causa externa: otras", "Z": "Factores de salud", "U": "Códigos especiales",
    }
    cap = letra.map(mapa)
    cap = cap.mask(caida, "Causa externa: caída (W00-W19)")
    return cap.fillna("Sin diagnóstico secundario")


def wape(y, yhat):
    """Error porcentual absoluto ponderado, en %."""
    y = np.asarray(y, dtype=float)
    yhat = np.asarray(yhat, dtype=float)
    return 100 * np.abs(y - yhat).sum() / np.abs(y).sum()
