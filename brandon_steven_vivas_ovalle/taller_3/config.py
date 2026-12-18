"""Configuración central del Taller 3 (Minería de Datos, UNAL 2016325).
Enfermedad: Várices de miembros inferiores, CID-10 I83 (I83.0, I83.1, I83.2, I83.9)."""
from pathlib import Path

ROOT = Path(__file__).resolve().parent
DATA_RAW = ROOT / "data" / "raw"          # un parquet filtrado por UF-mes (NO va al repo)
DATA_TMP = ROOT / "data" / "tmp"          # descargas temporales (se borran)
DATA_PROC = ROOT / "data" / "processed"   # base analítica (NO va al repo)
OUT = ROOT / "outputs"
FIG = OUT / "figures"
TAB = OUT / "tables"
for p in (DATA_RAW, DATA_TMP, DATA_PROC, FIG, TAB):
    p.mkdir(parents=True, exist_ok=True)

CID_PREFIX = "I83"
YEARS = [2024, 2025]
MONTHS = list(range(1, 13))
UFS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS", "MT", "PA",
       "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC", "SE", "SP", "TO"]
SEED = 42
TARGET = "VAL_TOT"
WAPE_GOAL = 15.0  # %
