"""Rutas y funciones compartidas por los scripts del Taller 3."""

import sqlite3
from pathlib import Path

import numpy as np
import pandas as pd

CARPETA_DATOS = Path("datos")
BASE = CARPETA_DATOS / "sih_asma.sqlite"
CARPETA_RESULTADOS = Path("resultados")
CARPETA_FIGURAS = Path("figuras")
SEMILLA = 42

REGIONES = {
    "1": "Norte", "2": "Nordeste", "3": "Sudeste", "4": "Sur", "5": "Centro-Oeste",
}
UF_CODIGO = {
    "11": "RO", "12": "AC", "13": "AM", "14": "RR", "15": "PA", "16": "AP", "17": "TO",
    "21": "MA", "22": "PI", "23": "CE", "24": "RN", "25": "PB", "26": "PE", "27": "AL",
    "28": "SE", "29": "BA", "31": "MG", "32": "ES", "33": "RJ", "35": "SP", "41": "PR",
    "42": "SC", "43": "RS", "50": "MS", "51": "MT", "52": "GO", "53": "DF",
}


def conectar():
    CARPETA_RESULTADOS.mkdir(exist_ok=True)
    CARPETA_FIGURAS.mkdir(exist_ok=True)
    return sqlite3.connect(BASE)


def wape(observado, predicho):
    """Error porcentual ponderado: 100 * suma |y - y_hat| / suma y."""
    observado = np.asarray(observado, dtype=float)
    predicho = np.asarray(predicho, dtype=float)
    return 100 * np.abs(observado - predicho).sum() / observado.sum()


# Variables del modelo. Escenario A: lo que se sabe al ingreso. Escenario B: A más
# lo que se conoce al alta (estancia, UCI, desenlace y procedimiento realizado).
NUMERICAS_A = ["edad", "anio_internacion", "mes_internacion", "fin_de_semana",
               "fuera_municipio", "fuera_estado", "n_diag_secundarios", "sec_neumonia",
               "sec_insuficiencia_respiratoria", "camas_total", "camas_sus", "camas_uci",
               "volumen_hospital"]
CATEGORICAS_A = ["sexo", "raza", "caracter", "especialidad", "diag_subcodigo", "region",
                 "uf_hospital", "dia_semana", "capitulo_diag_secundario",
                 "proc_solicitado_grupo", "nat_juridica", "gestion", "regimen_contractual"]
NUMERICAS_B = NUMERICAS_A + ["dias_perm", "uci_dias", "murio", "cambio_procedimiento"]
CATEGORICAS_B = CATEGORICAS_A + ["uci_tipo", "salida", "proc_realizado_grupo"]
ESCENARIOS = {"A_ingreso": (NUMERICAS_A, CATEGORICAS_A),
              "B_alta": (NUMERICAS_B, CATEGORICAS_B)}


def agregar_volumen_hospital(entrenamiento, *otros):
    """Internaciones por asma de cada hospital, contadas solo en entrenamiento."""
    volumen = entrenamiento["CNES"].value_counts()
    for tabla in (entrenamiento, *otros):
        tabla["volumen_hospital"] = tabla["CNES"].map(volumen).fillna(0)


def matriz_lightgbm(tabla, numericas, categoricas, categorias=None):
    """Variables para LightGBM: numéricas tal cual y categóricas como tipo category."""
    X = tabla[numericas + categoricas].copy()
    for columna in categoricas:
        if categorias is None:
            X[columna] = X[columna].astype("category")
        else:
            X[columna] = pd.Categorical(X[columna], categories=categorias[columna])
    return X


def categorias_de(X, categoricas):
    return {columna: X[columna].cat.categories for columna in categoricas}
