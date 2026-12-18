"""descarga.py - Descarga REPRODUCIBLE del SIH-RD (DATASUS) con PySUS: 27 estados x 24 meses (2024 y 2025).

Qué hace
  * Para cada (UF, año, mes) obtiene el archivo SIH-RD con `pysus.sih(...)`, conserva SOLO las internaciones cuyo
    diagnóstico principal pertenece a la enfermedad elegida (config.CID_PREFIJOS) y las guarda en un parquet pequeño en
    datos/filtrado/. El archivo completo no se conserva (cientos de archivos no caben cómodamente en memoria ni disco).
  * Es REANUDABLE: lo ya descargado con éxito se salta (use --rehacer para repetirlo).
  * Escribe datos/manifiesto_descarga.csv con, por archivo, filas totales del SIH, filas de la enfermedad, estado y error.
    Ese manifiesto es la base de la verificación de completitud (27 estados x 24 meses = 648 archivos).
  * Los datos NO van al repositorio (datos/ está en .gitignore).

Uso
  python descarga.py                       # todo
  python descarga.py --ufs SP RJ --anios 2025 --meses 1 2     # un subconjunto
  python descarga.py --verificar           # solo lista los archivos que PySUS ve para SP/2025/01 (diagnóstico)
  python descarga.py --reintentar-fallidos
La descarga completa son cientos de archivos: puede tardar varias horas según la conexión.
"""
from __future__ import annotations

import argparse
import time
import warnings

import pandas as pd

import config

COLUMNAS_OBLIGATORIAS = ("DIAG_PRINC", "VAL_TOT")


def archivo_destino(uf: str, anio: int, mes: int):
    return config.DIR_FILTRADO / f"{uf}_{anio}{mes:02d}.parquet"


def a_texto(df: pd.DataFrame) -> pd.DataFrame:
    """Todo a texto: esquema uniforme entre cientos de archivos; los tipos se convierten en la limpieza."""
    out = df.copy()
    for c in out.columns:
        s = out[c]
        out[c] = s.astype("string").where(s.notna(), None).astype(object)
    return out


def filtrar_enfermedad(df: pd.DataFrame) -> pd.DataFrame:
    dx = df["DIAG_PRINC"].astype("string").str.strip().str.upper()
    return df[dx.str.slice(0, 3).isin(config.CID_PREFIJOS)]


def obtener_archivo(uf: str, anio: int, mes: int) -> pd.DataFrame:
    import pysus
    ultimo = None
    for grupo in (config.GRUPO_SIH, None):               # si el catálogo no reconoce el grupo, se prueba sin él
        try:
            df = pysus.sih(uf, anio, mes, group=grupo, as_dataframe=True, show_progress=False)
            if df is not None and len(df):
                return df
        except Exception as e:                           # noqa: BLE001 - se reporta en el manifiesto
            ultimo = e
    raise RuntimeError(f"sin datos para {uf} {anio}-{mes:02d}" + (f": {ultimo}" if ultimo else ""))


def descargar_uno(uf: str, anio: int, mes: int) -> dict:
    fila = {"uf": uf, "anio": anio, "mes": mes, "estado": "ok", "filas_total": 0, "filas_enfermedad": 0, "error": "",
            "segundos": 0.0}
    t0 = time.time()
    try:
        df = obtener_archivo(uf, anio, mes)
        df.columns = [str(c).upper() for c in df.columns]
        faltan = [c for c in COLUMNAS_OBLIGATORIAS if c not in df.columns]
        if faltan:
            raise RuntimeError(f"faltan columnas obligatorias {faltan}; columnas recibidas: {list(df.columns)[:15]}...")
        fila["filas_total"] = len(df)
        sel = filtrar_enfermedad(df)
        sel = sel.assign(UF_DESCARGA=uf, ANO_DESCARGA=anio, MES_DESCARGA=mes)
        config.DIR_FILTRADO.mkdir(parents=True, exist_ok=True)
        a_texto(sel).to_parquet(archivo_destino(uf, anio, mes), index=False)
        fila["filas_enfermedad"] = len(sel)
    except Exception as e:                               # noqa: BLE001
        fila.update(estado="fallido", error=str(e)[:300])
    fila["segundos"] = round(time.time() - t0, 1)
    return fila


def leer_manifiesto() -> pd.DataFrame:
    if config.MANIFIESTO.exists():
        return pd.read_csv(config.MANIFIESTO, dtype={"error": str}).fillna({"error": ""})
    return pd.DataFrame(columns=["uf", "anio", "mes", "estado", "filas_total", "filas_enfermedad", "error", "segundos"])


def guardar_manifiesto(m: pd.DataFrame) -> None:
    config.DIR_DATOS.mkdir(parents=True, exist_ok=True)
    m.sort_values(["anio", "mes", "uf"]).to_csv(config.MANIFIESTO, index=False)


def verificar_completitud(m: pd.DataFrame) -> dict:
    """¿Están los 27 estados y los 24 meses? Devuelve faltantes y el total de internaciones de la enfermedad."""
    esperados = {(u, a, mm) for u in config.UFS for a in config.ANIOS for mm in config.MESES}
    ok = m[m.estado == "ok"]
    presentes = set(zip(ok.uf, ok.anio.astype(int), ok.mes.astype(int)))
    faltan = sorted(esperados - presentes)
    return {"esperados": len(esperados), "ok": len(presentes & esperados), "faltantes": faltan,
            "internaciones_enfermedad": int(ok.filas_enfermedad.sum()),
            "cumple_minimo": int(ok.filas_enfermedad.sum()) >= config.MIN_INTERNACIONES}


def main() -> None:
    ap = argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter)
    ap.add_argument("--ufs", nargs="*", default=list(config.UFS))
    ap.add_argument("--anios", nargs="*", type=int, default=list(config.ANIOS))
    ap.add_argument("--meses", nargs="*", type=int, default=list(config.MESES))
    ap.add_argument("--rehacer", action="store_true", help="vuelve a descargar aunque ya exista")
    ap.add_argument("--reintentar-fallidos", action="store_true")
    ap.add_argument("--verificar", action="store_true", help="lista lo que PySUS ve para SP/2025/01 y termina")
    a = ap.parse_args()
    warnings.filterwarnings("ignore")
    if a.verificar:
        import pysus
        print(pysus.list_files("SIH", group=config.GRUPO_SIH, state="SP", year=2025, month=1))
        return
    m = leer_manifiesto()
    hechos = set() if a.rehacer else set(map(tuple, m[m.estado == "ok"][["uf", "anio", "mes"]].astype(object).values.tolist()))
    pendientes = [(u, y, mm) for y in a.anios for mm in a.meses for u in a.ufs if (u, y, mm) not in hechos]
    print(f"{len(pendientes)} archivos por descargar ({len(hechos)} ya completos).")
    for i, (u, y, mm) in enumerate(pendientes, 1):
        fila = descargar_uno(u, y, mm)
        m = pd.concat([m[~((m.uf == u) & (m.anio == y) & (m.mes == mm))], pd.DataFrame([fila])], ignore_index=True)
        guardar_manifiesto(m)                            # se guarda en cada archivo: se puede interrumpir y reanudar
        print(f"[{i}/{len(pendientes)}] {u} {y}-{mm:02d}: {fila['estado']} total={fila['filas_total']} "
              f"enfermedad={fila['filas_enfermedad']} {fila['error']}")
    v = verificar_completitud(m)
    print(f"\nCompletitud: {v['ok']}/{v['esperados']} archivos · internaciones de la enfermedad: {v['internaciones_enfermedad']:,}")
    if v["faltantes"]:
        print("FALTAN:", v["faltantes"][:20], "..." if len(v["faltantes"]) > 20 else "")
        print("Ejecute de nuevo `python descarga.py` (retoma lo pendiente).")
    elif not v["cumple_minimo"]:
        print(f"ATENCIÓN: menos de {config.MIN_INTERNACIONES:,} internaciones: elija otra enfermedad en config.py.")


if __name__ == "__main__":
    main()
