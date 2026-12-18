"""config.py - Parámetros únicos del Taller 3 (enfermedad, años, rutas, particiones). Todo lo demás los importa de aquí."""
import os
from pathlib import Path

AQUI = Path(__file__).resolve().parent

# ----- Enfermedad (CIE-10, diagnóstico principal DIAG_PRINC) -------------------------------------------------
ENFERMEDAD = "Desprendimiento y desgarro de la retina"
CID_PREFIJOS = ("H33",)                   # H33.0-H33.5, registrado en la planilla del curso a nombre de la autora
MIN_INTERNACIONES = 10_000                # exigido por el enunciado (suma de los dos años, todo Brasil)

# ----- Descarga ----------------------------------------------------------------------------------------------
ANIOS = (2024, 2025)
MESES = tuple(range(1, 13))
UFS = ("AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT", "PA", "PB", "PE", "PI", "PR",
       "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO")        # 27 unidades federativas
GRUPO_SIH = "RD"                                                    # AIH reducida

REGION = {**{u: "Norte" for u in ("AC", "AP", "AM", "PA", "RO", "RR", "TO")},
          **{u: "Nordeste" for u in ("AL", "BA", "CE", "MA", "PB", "PE", "PI", "RN", "SE")},
          **{u: "Centro-Oeste" for u in ("DF", "GO", "MT", "MS")},
          **{u: "Sudeste" for u in ("ES", "MG", "RJ", "SP")},
          **{u: "Sul" for u in ("PR", "RS", "SC")}}

# ----- Rutas (los datos NO van al repositorio) ----------------------------------------------------------------
DIR_DATOS = Path(os.environ.get("TALLER3_DATOS", AQUI / "datos"))
DIR_FILTRADO = DIR_DATOS / "filtrado"            # un parquet por UF-año-mes con solo la enfermedad
DIR_SALIDAS = Path(os.environ.get("TALLER3_SALIDAS", AQUI / "salidas"))
DIR_TABLAS, DIR_FIGURAS, DIR_MODELOS = DIR_SALIDAS / "tablas", DIR_SALIDAS / "figuras", DIR_SALIDAS / "modelos"
MANIFIESTO = DIR_DATOS / "manifiesto_descarga.csv"
DATASET_LIMPIO = DIR_DATOS / "internaciones_limpias.parquet"
DICCIONARIOS = (AQUI / "diccionario_sih_rd.xlsx", AQUI / "diccionario_sih_rd.csv")   # el archivo que entrega el curso

# ----- Modelamiento --------------------------------------------------------------------------------------------
SEMILLA = 42
META_WAPE = 15.0                                 # % exigido
# Partición TEMPORAL por competencia (índice de mes = (ANO_CMPT-2024)*12 + MES_CMPT): entrenamiento < validación < prueba
VALIDACION_DESDE, PRUEBA_DESDE = 19, 22          # validación: jul-sep 2025; prueba: oct-dic 2025
INCLUIR_PROC_REA = True                          # ver sección de proxies del documento
