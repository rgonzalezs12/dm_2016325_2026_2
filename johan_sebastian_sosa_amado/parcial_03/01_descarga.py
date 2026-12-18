"""
Descarga del SIH-RD (AIH reducida) de los 27 estados de Brasil para los 24
meses de 2024 y 2025, y construcción de la base de internaciones por asma.

Cada archivo (estado y mes) se descarga con PySUS, se filtra de inmediato por
diagnóstico principal J45 o J46 y solo esas filas se guardan en SQLite. La
tabla control_descarga registra cada archivo procesado: cuántas filas tenía,
cuántas eran de asma, qué columnas traía y si terminó bien. Si el proceso se
interrumpe, al volver a ejecutarlo continúa con los archivos pendientes.

Uso (PowerShell, con el entorno activado, desde esta carpeta):
    python 01_descarga.py --prueba      un solo archivo (AC, enero de 2024)
    python 01_descarga.py               los 648 archivos
"""

import argparse
import shutil
import sqlite3
import time
from datetime import datetime
from pathlib import Path

import pandas as pd
import pysus

ESTADOS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG",
           "MS", "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR",
           "RS", "SC", "SE", "SP", "TO"]
ANIOS = [2024, 2025]
MESES = list(range(1, 13))

CODIGOS_CID = ("J45", "J46")

CARPETA_DATOS = Path("datos")
BASE = CARPETA_DATOS / "sih_asma.sqlite"
DICCIONARIO = Path("diccionario_sih_rd.csv")

TABLA_DATOS = "internaciones_asma"
TABLA_CONTROL = "control_descarga"

INTENTOS = 3
PAUSA_ENTRE_ARCHIVOS = 1


def columnas_diccionario():
    """Las 114 variables del SIH-RD, en el orden del diccionario."""
    return pd.read_csv(DICCIONARIO)["variable"].str.upper().tolist()


def nombre_archivo(estado, anio, mes):
    """Nombre con el que DATASUS publica el archivo, por ejemplo RDSP2401."""
    return f"RD{estado}{anio % 100:02d}{mes:02d}"


def archivos_terminados(con):
    """Archivos que ya quedaron bien en una ejecución anterior."""
    existe = pd.read_sql_query(
        "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
        con, params=(TABLA_CONTROL,))
    if existe.empty:
        return set()
    hechos = pd.read_sql_query(
        f"SELECT archivo FROM {TABLA_CONTROL} WHERE estado = 'ok'", con)
    return set(hechos["archivo"])


def borrar_descargados(rutas):
    """Borra del disco los archivos que PySUS dejó en su carpeta de caché."""
    cache = Path(pysus.CACHEPATH).resolve()
    for ruta in rutas:
        ruta = Path(ruta).resolve()
        if cache not in ruta.parents:
            continue
        if ruta.is_dir():
            shutil.rmtree(ruta, ignore_errors=True)
        elif ruta.exists():
            ruta.unlink()


def descargar(estado, anio, mes):
    """
    Descarga un archivo del SIH-RD y lo devuelve como DataFrame.

    Primero usa el espejo de PySUS; si falla, baja directo del FTP de DATASUS.
    Devuelve también la fuente usada y las rutas descargadas.
    """
    ultimo_error = None
    for fuente in ("catalog", "origin"):
        for intento in range(1, INTENTOS + 1):
            try:
                rutas = pysus.ftp.sih(state=estado, year=anio, month=mes,
                                      group="RD", source=fuente,
                                      show_progress=False)
                if not rutas:
                    raise FileNotFoundError("PySUS no encontró el archivo")
                partes = [pd.read_parquet(ruta) for ruta in rutas]
                return pd.concat(partes, ignore_index=True), fuente, rutas
            except Exception as error:
                ultimo_error = error
                print(f"    intento {intento} ({fuente}) falló: {error}")
                time.sleep(5 * intento)
    raise RuntimeError(f"no se pudo descargar: {ultimo_error}")


def filtrar_asma(datos, columnas):
    """Filas con diagnóstico principal J45 o J46, con las columnas del diccionario como texto."""
    datos.columns = datos.columns.str.upper()
    diagnostico = datos["DIAG_PRINC"].astype("string").str.strip().str.upper()
    asma = datos[diagnostico.str.startswith(CODIGOS_CID, na=False)]
    asma = asma.reindex(columns=columnas)
    return asma.astype("string")


def procesar_archivo(con, estado, anio, mes, columnas, borrar_cache):
    archivo = nombre_archivo(estado, anio, mes)
    inicio = time.time()
    registro = {
        "archivo": archivo, "estado_uf": estado, "anio": anio, "mes": mes,
        "filas_archivo": None, "filas_asma": None, "columnas_archivo": None,
        "columnas_faltantes": None, "columnas_extra": None, "fuente": None,
        "segundos": None, "estado": "fallo", "mensaje": None,
        "fecha_hora": None,
    }
    try:
        datos, fuente, rutas = descargar(estado, anio, mes)
        nombres = set(datos.columns.str.upper())
        asma = filtrar_asma(datos, columnas)
        asma.insert(0, "ARCHIVO", archivo)
        asma.insert(1, "UF_ARCHIVO", estado)

        if tabla_existe(con, TABLA_DATOS):
            con.execute(f"DELETE FROM {TABLA_DATOS} WHERE ARCHIVO = ?", (archivo,))
        asma.to_sql(TABLA_DATOS, con, if_exists="append", index=False)

        registro.update({
            "filas_archivo": len(datos),
            "filas_asma": len(asma),
            "columnas_archivo": len(nombres),
            "columnas_faltantes": ", ".join(c for c in columnas if c not in nombres),
            "columnas_extra": ", ".join(sorted(nombres - set(columnas))),
            "fuente": fuente,
            "estado": "ok",
        })
        if borrar_cache:
            borrar_descargados(rutas)
    except Exception as error:
        registro["mensaje"] = str(error)[:500]
    registro["segundos"] = round(time.time() - inicio, 1)
    registro["fecha_hora"] = datetime.now().isoformat(timespec="seconds")

    if tabla_existe(con, TABLA_CONTROL):
        con.execute(f"DELETE FROM {TABLA_CONTROL} WHERE archivo = ?", (archivo,))
    pd.DataFrame([registro]).to_sql(TABLA_CONTROL, con, if_exists="append", index=False)
    con.commit()
    return registro


def tabla_existe(con, nombre):
    fila = con.execute(
        "SELECT 1 FROM sqlite_master WHERE type = 'table' AND name = ?", (nombre,)
    ).fetchone()
    return fila is not None


def resumen(con):
    control = pd.read_sql_query(f"SELECT * FROM {TABLA_CONTROL}", con)
    ok = control[control["estado"] == "ok"]
    print("\nResumen")
    print(f"  Archivos procesados bien: {len(ok)} de {len(ESTADOS) * len(ANIOS) * len(MESES)}")
    fallidos = control[control["estado"] != "ok"]
    if not fallidos.empty:
        print("  Archivos con fallo (vuelva a ejecutar el script para reintentarlos):")
        print(fallidos[["archivo", "mensaje"]].to_string(index=False))
    por_anio = ok.groupby("anio")[["filas_archivo", "filas_asma"]].sum()
    print("\n  Internaciones por año (todas / asma):")
    print(por_anio.to_string())
    print(f"\n  Total de internaciones por asma: {int(ok['filas_asma'].sum()):,}")


def main():
    parser = argparse.ArgumentParser(description="Descarga del SIH-RD y filtro de asma")
    parser.add_argument("--prueba", action="store_true",
                        help="procesa un solo archivo (AC, enero de 2024)")
    parser.add_argument("--borrar-descargas", action="store_true",
                        help="borra cada archivo de la caché de PySUS después de filtrarlo")
    argumentos = parser.parse_args()

    if argumentos.prueba:
        tareas = [("AC", 2024, 1)]
    else:
        tareas = [(e, a, m) for a in ANIOS for m in MESES for e in ESTADOS]

    CARPETA_DATOS.mkdir(exist_ok=True)
    columnas = columnas_diccionario()
    con = sqlite3.connect(BASE)
    hechos = archivos_terminados(con)
    pendientes = [t for t in tareas if nombre_archivo(*t) not in hechos]
    print(f"Archivos: {len(tareas)} en total, {len(tareas) - len(pendientes)} ya hechos, "
          f"{len(pendientes)} pendientes")

    inicio = time.time()
    for numero, (estado, anio, mes) in enumerate(pendientes, start=1):
        registro = procesar_archivo(con, estado, anio, mes, columnas,
                                    borrar_cache=argumentos.borrar_descargas)
        if registro["estado"] == "ok":
            print(f"[{numero:>3}/{len(pendientes)}] {registro['archivo']}: "
                  f"{registro['filas_archivo']:,} internaciones, "
                  f"{registro['filas_asma']:,} de asma ({registro['segundos']} s)")
        else:
            print(f"[{numero:>3}/{len(pendientes)}] {registro['archivo']}: FALLO "
                  f"({registro['mensaje']})")
        time.sleep(PAUSA_ENTRE_ARCHIVOS)

    print(f"\nTiempo total: {(time.time() - inicio) / 60:.1f} minutos")
    resumen(con)
    con.close()


if __name__ == "__main__":
    main()
