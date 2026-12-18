"""validacion.py - Reglas explícitas que debe cumplir una observación ANTES de insertarse (Taller 2, Módulo 1).

Reglas por observación (con `pandera`):
  1. precio numérico y mayor que cero;
  2. comercio, SKU, URL y fecha y hora de consulta presentes (la fecha y hora en ISO 8601 con zona horaria);
  3. ausencia de observaciones duplicadas en la misma ejecución (mismo comercio y SKU).
Regla por ejecución (`cobertura_comparables`):
  4. presencia de los productos comparables de referencia en cada comercio.

Las observaciones que no pasan NO se insertan: se devuelven con el motivo para registrarlas en la tabla
`observaciones_rechazadas`. También hay validación de las entradas de texto de la aplicación (`validar_texto`).
"""
from __future__ import annotations

import re
import sqlite3
from typing import Optional

import pandas as pd
import pandera.pandas as pa

ISO_8601 = r"^\d{4}-\d{2}-\d{2}T\d{2}:\d{2}:\d{2}(\.\d+)?([+-]\d{2}:\d{2}|Z)$"
MIN_COMPARABLES = 8          # mínimo exigido por el enunciado (ocho productos presentes en todos los comercios)

ESQUEMA = pa.DataFrameSchema(
    {
        "precio": pa.Column(float, checks=pa.Check.gt(0), nullable=False, coerce=True),
        "comercio": pa.Column(str, checks=pa.Check.str_length(min_value=1), nullable=False),
        "sku_comercio": pa.Column(str, checks=pa.Check.str_length(min_value=1), nullable=False),
        "url": pa.Column(str, checks=pa.Check.str_length(min_value=1), nullable=False),
        "fecha_hora": pa.Column(str, checks=pa.Check.str_matches(ISO_8601), nullable=False),
    },
    strict=False,
)
_CAMPOS = ["precio", "comercio", "sku_comercio", "url", "fecha_hora"]


def _motivo(columna: str, chequeo: str) -> str:
    chequeo = str(chequeo)
    if columna == "precio":
        return "precio no mayor que cero" if "greater_than" in chequeo else "precio ausente o no numérico"
    if columna == "fecha_hora" and "str_matches" in chequeo:
        return "fecha_hora sin formato ISO 8601 con zona horaria"
    return f"{columna} ausente"


def validar_observaciones(df: pd.DataFrame) -> tuple[pd.DataFrame, pd.DataFrame]:
    """Devuelve (validas, rechazadas). `rechazadas` conserva las columnas de entrada y añade `motivo`."""
    if df is None or df.empty:
        cols = list(df.columns) if df is not None else []
        return pd.DataFrame(columns=cols), pd.DataFrame(columns=cols + ["motivo"])
    df = df.reset_index(drop=True).copy()
    for c in _CAMPOS:                                    # una columna ausente = regla incumplida, no un error de programa
        if c not in df.columns:
            df[c] = None
    df["precio"] = pd.to_numeric(df["precio"], errors="coerce")
    for c in ("comercio", "sku_comercio", "url", "fecha_hora"):   # '' y None cuentan como ausentes
        df[c] = df[c].astype(object).where(df[c].notna() & (df[c].astype(str).str.strip() != ""), None)

    motivos: dict[int, list[str]] = {}
    try:
        ESQUEMA.validate(df, lazy=True)
    except pa.errors.SchemaErrors as err:
        for _, f in err.failure_cases.iterrows():
            if pd.isna(f["index"]):
                continue
            motivos.setdefault(int(f["index"]), []).append(_motivo(str(f["column"]), f["check"]))

    dup = df.duplicated(subset=["comercio", "sku_comercio"], keep="first") & df["sku_comercio"].notna()
    for i in df.index[dup]:                              # se conserva la primera aparición
        motivos.setdefault(int(i), []).append("observación duplicada en la misma ejecución")

    malas = sorted(motivos)
    rechazadas = df.loc[malas].copy()
    rechazadas["motivo"] = ["; ".join(dict.fromkeys(motivos[i])) for i in malas]
    validas = df.drop(index=malas).reset_index(drop=True)
    validas["precio"] = validas["precio"].astype(float)
    return validas, rechazadas.reset_index(drop=True)


def comparables_de_referencia(con: sqlite3.Connection, excluir_ejecucion: Optional[str] = None) -> set[str]:
    """Productos que fueron comparables en alguna ejecución ANTERIOR (la referencia contra la que se mide la nueva)."""
    filas = con.execute("""SELECT DISTINCT co.producto_id FROM obs_comparable oc
                           JOIN observaciones o ON o.obs_id = oc.obs_id
                           JOIN correspondencia co ON co.anuncio_id = o.anuncio_id
                           WHERE oc.comparable = 1 AND oc.ejecucion_id <> ?""", (excluir_ejecucion or "",)).fetchall()
    return {r[0] for r in filas if r[0]}


def cobertura_comparables(con: sqlite3.Connection, ejecucion_id: str, referencia: Optional[set] = None,
                          minimo: int = MIN_COMPARABLES) -> dict:
    """Regla 4: ¿están en la ejecución los productos comparables de referencia en cada comercio?

    Devuelve {'n_referencia', 'faltantes': {comercio: [producto_id, ...]}, 'cumple': {comercio: bool}}.
    Un comercio cumple si tiene al menos min(minimo, n_referencia) de los productos de referencia, con precio.
    Sin referencia (primera ejecución), no se reporta faltante alguno."""
    ref = set(referencia or set())
    comercios = [r[0] for r in con.execute(
        "SELECT comercio FROM ejecuciones WHERE ejecucion_id = ? AND estado <> 'fallida'", (ejecucion_id,))]
    faltantes, cumple = {}, {}
    for c in comercios:
        vistos = {r[0] for r in con.execute(
            "SELECT DISTINCT producto_id FROM v_observaciones WHERE ejecucion_id = ? AND comercio = ? "
            "AND producto_id IS NOT NULL AND precio IS NOT NULL", (ejecucion_id, c))}
        falta = sorted(ref - vistos)
        if falta:
            faltantes[c] = falta
        cumple[c] = (len(ref) - len(falta)) >= min(minimo, len(ref))
    return {"n_referencia": len(ref), "faltantes": faltantes, "cumple": cumple}


# ---------------------------------------------------------------------------------------------
# Entradas de texto del usuario (Taller 2, Módulo 4)
# ---------------------------------------------------------------------------------------------
MAX_BUSQUEDA = 60
_PERMITIDOS = re.compile(r"[^0-9A-Za-zÁÉÍÓÚÜÑáéíóúüñ\s%.,+\-/]")


def validar_texto(texto: Optional[str], max_len: int = MAX_BUSQUEDA) -> str:
    """Limpia una entrada de texto: recorta la longitud, quita caracteres no permitidos y espacios repetidos.
    Aun así el valor se pasa SIEMPRE como parámetro (?) a la consulta, nunca concatenado."""
    if not texto:
        return ""
    limpio = _PERMITIDOS.sub(" ", str(texto)[:max_len])
    return re.sub(r"\s+", " ", limpio).strip()
