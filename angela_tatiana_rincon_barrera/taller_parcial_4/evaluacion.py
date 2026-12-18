"""Evaluaciones del Taller 4 que usa el documento: atributos, emparejamiento y buscador."""

from __future__ import annotations

from pathlib import Path

import numpy as np
import pandas as pd

import texto as tx

DIR_REVISION = Path(__file__).resolve().parent / "revision"


def _igual_num(a, b, tol=0.02):
    if pd.isna(a) and pd.isna(b):
        return True
    if pd.isna(a) or pd.isna(b):
        return False
    return abs(float(a) - float(b)) <= tol * max(abs(float(a)), abs(float(b)), 1e-9)


def _igual_txt(a, b):
    a = None if pd.isna(a) or a == "" else str(a)
    b = None if pd.isna(b) or b == "" else str(b)
    return a == b


def evaluar_atributos(atributos: pd.DataFrame, gaz: tx.Gazetteer,
                      archivo: Path = DIR_REVISION / "referencia_atributos.csv") -> dict:
    """Compara los atributos extraídos con la referencia revisada a mano (exactitud por atributo)."""
    ref = pd.read_csv(archivo, dtype={"id_producto_comercio": str})
    d = ref.merge(atributos, on=["comercio", "id_producto_comercio"], how="left")
    def canon(m):
        if not isinstance(m, str):
            return None
        c = gaz.canonica.get(tx.clave_marca(m), tx.clave_marca(m))
        return tx._nucleo_marca(c)
    d["ok_marca"] = [canon(r) == canon(e) for r, e in zip(d["marca_ref"], d["marca_clave"])]
    d["ok_contenido"] = [_igual_num(r, e) and (str(u) == str(eu)) for r, e, u, eu in
                         zip(d["contenido_ref"], d["contenido_total"], d["unidad_ref"], d["contenido_unidad"])]
    d["ok_unidades"] = [int(r) == int(e) for r, e in zip(d["n_unidades_ref"], d["n_unidades"])]
    d["ok_fps"] = [_igual_num(r, e) for r, e in zip(d["fps_ref"], d["fps"])]
    d["ok_color"] = [_igual_txt(r, e) for r, e in zip(d["color_ref"], d["color"])]
    d["ok_tono"] = [_igual_txt(r, e) for r, e in zip(d["tono_ref"], d["tono"])]
    cols = ["ok_marca", "ok_contenido", "ok_unidades", "ok_fps", "ok_color", "ok_tono"]
    resumen = d.groupby("tipo_muestra")[cols].mean().T
    resumen["total"] = d[cols].mean()
    return {"detalle": d, "exactitud": resumen}


def metricas_buscador(marcas: pd.DataFrame, consultas: list, k: int = 5) -> pd.DataFrame:
    """Precision@k y rango recíproco por consulta y estrategia (0 si no hay resultados relevantes en los k primeros)."""
    filas = []
    for q in consultas:
        for e in sorted(marcas["estrategia"].unique()):
            m = marcas[(marcas["consulta"] == q) & (marcas["estrategia"] == e)].sort_values("posicion").head(k)
            rel = m.loc[m["relevante"] == 1, "posicion"]
            filas.append({"consulta": q, "estrategia": e, "resultados": len(m), "relevantes": int(m["relevante"].sum()),
                          "precision_5": m["relevante"].sum() / k, "rr_5": 1 / rel.min() if len(rel) else 0.0})
    return pd.DataFrame(filas)
