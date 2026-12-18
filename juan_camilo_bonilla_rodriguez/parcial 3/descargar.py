import argparse
import asyncio
from itertools import product
from pathlib import Path

import pandas as pd
import pyarrow.parquet as pq
from pysus.api.client import PySUS
from pysus.api.types import FTP

UFS = "AC AL AP AM BA CE DF ES GO MA MT MS MG PA PB PR PE PI RJ RN RS RO RR SC SP SE TO".split()
CARPETA = Path.home() / "datos_sih_taller3" / "g43_g44"


def filtrar(ruta, nombre, uf, anio, mes):
    archivo = pq.ParquetFile(ruta)
    if archivo.metadata.num_rows == 0:
        raise ValueError(f"Fuente vacía: {nombre}")
    partes = []
    for lote in archivo.iter_batches(batch_size=8192):
        datos = lote.to_pandas()
        for columna, esperado in [("ANO_CMPT", anio), ("MES_CMPT", mes)]:
            if not pd.to_numeric(datos[columna], errors="raise").eq(esperado).all():
                raise ValueError(f"Competencia incoherente: {nombre}")
        cid = datos["DIAG_PRINC"].astype("string").str.strip().str.upper()
        partes.append(datos.loc[cid.str.startswith(("G43", "G44"), na=False)])
    cohorte = pd.concat(partes, ignore_index=True)
    cohorte["UF_ARCHIVO"] = uf
    temporal = CARPETA / f"{nombre}.tmp"
    cohorte.to_parquet(temporal, index=False)
    temporal.replace(CARPETA / f"{nombre}.parquet")
    return archivo.metadata.num_rows, len(cohorte)


async def descargar(ufs, anios, meses):
    CARPETA.mkdir(parents=True, exist_ok=True)
    esperados = {f"RD{uf}{anio % 100:02d}{mes:02d}": (uf, anio, mes)
                 for uf, anio, mes in product(ufs, anios, meses)}
    async with PySUS() as cliente:
        archivos = await cliente.query(client=FTP, dataset="sih", group="RD", state=ufs,
                                       year=anios, month=meses)
        catalogo = {Path(str(a.path)).stem.upper(): a for a in archivos}
        faltan = esperados.keys() - catalogo.keys()
        if faltan:
            raise ValueError(f"Faltantes del catálogo: {sorted(faltan)}")
        limite = asyncio.Semaphore(8)

        async def procesar(nombre):
            async with limite:
                uf, anio, mes = esperados[nombre]
                ficha = CARPETA / f"{nombre}.csv"
                if ficha.exists() and (CARPETA / f"{nombre}.parquet").exists():
                    return
                for intento in range(3):
                    try:
                        local = await cliente.download(catalogo[nombre], timeout=240)
                        total, casos = filtrar(local.path, nombre, uf, anio, mes)
                        fila = dict(archivo=nombre, uf=uf, anio=anio, mes=mes, fuente=total, cohorte=casos)
                        temporal = ficha.with_suffix(".csv.tmp")
                        pd.DataFrame([fila]).to_csv(temporal, index=False)
                        temporal.replace(ficha)
                        print(nombre, total, casos, flush=True)
                        return
                    except Exception:
                        if intento == 2:
                            raise
                        await asyncio.sleep(2 ** intento)
        resultados = await asyncio.gather(*(procesar(n) for n in esperados), return_exceptions=True)
        errores = [str(r) for r in resultados if isinstance(r, Exception)]
        if errores:
            raise RuntimeError(errores)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--uf", choices=UFS)
    parser.add_argument("--anio", choices=(2024, 2025), type=int)
    parser.add_argument("--mes", choices=range(1, 13), type=int)
    args = parser.parse_args()
    asyncio.run(descargar([args.uf] if args.uf else UFS, [args.anio] if args.anio else [2024, 2025],
                          [args.mes] if args.mes else list(range(1, 13))))
