"""Descarga del SIH-RD filtrado a E66 y de las camas del CNES y la población del IBGE"""

import asyncio
import os
import re
import shutil
from pathlib import Path

import pandas as pd
import pyarrow as pa
import pyarrow.compute as pc
import pyarrow.dataset as pads
import requests

import config

PATRON_ARCHIVO = re.compile(r"RD([A-Z]{2})(\d{2})(\d{2})", re.IGNORECASE)
URL_SIDRA = "https://apisidra.ibge.gov.br/values/t/6579/n6/all/v/9324/p/{anios}/f/c"


def importar_pysus():
    os.environ["PYSUS_CACHEPATH"] = str(config.CACHE_PYSUS)
    import pysus
    return pysus


def a_parquet(ruta: Path) -> Path:
    if ruta.suffix.lower() != ".dbc":
        return ruta
    from pysus.api.extensions import ExtensionFactory

    async def convertir():
        archivo = await ExtensionFactory.instantiate(ruta)
        parquet = await archivo.to_parquet()
        return Path(parquet.path)

    return asyncio.run(convertir())


def borrar(ruta: Path) -> None:
    if ruta.is_dir():
        shutil.rmtree(ruta)
    else:
        ruta.unlink()


# -- SIH-RD

def filtrar(ruta: Path) -> tuple[pd.DataFrame, int, int]:
    datos = pads.dataset(str(ruta), format="parquet")
    diag = pc.utf8_upper(pc.utf8_trim_whitespace(pads.field("DIAG_PRINC").cast(pa.string())))
    filtro = None
    for prefijo in config.CID_PREFIJOS:
        e = pc.starts_with(diag, pattern=prefijo)
        filtro = e if filtro is None else filtro | e
    sub = datos.to_table(filter=filtro).to_pandas().astype("string")
    return sub, datos.count_rows(), len(datos.schema.names)


def descargar_sih() -> None:
    pysus = importar_pysus()
    filas = []
    for uf in config.UFS:
        for anio in config.ANIOS:
            archivos = pysus.ftp.sih(state=uf, year=anio, month=list(config.MESES),
                                     group="RD", source="catalog")
            for ruta in archivos.paths:
                ruta = Path(ruta)
                _, aa, mm = PATRON_ARCHIVO.search(ruta.name).groups()
                mes = int(mm)
                parquet = a_parquet(ruta)
                sub, total, n_col = filtrar(parquet)
                sub.to_parquet(config.SIH_FILTRADO / f"RD{uf}{aa}{mm}.parquet", index=False)
                filas.append({"uf": uf, "anio": anio, "mes": mes, "archivo": ruta.name,
                              "estado": "ok", "filas_total": total,
                              "filas_filtradas": len(sub), "columnas": n_col})
                borrar(parquet)
                if parquet != ruta:
                    borrar(ruta)
                print(f"{uf} {anio}-{mes:02d}: {total:,} filas, {len(sub):,} de obesidad")
    manifiesto = pd.DataFrame(filas).sort_values(["uf", "anio", "mes"])
    manifiesto.to_csv(config.MANIFIESTO, index=False)
    print(f"{len(manifiesto)} archivos, {manifiesto['filas_total'].sum():,} filas, "
          f"{manifiesto['filas_filtradas'].sum():,} de obesidad")


# -- CNES e IBGE

def resumir_camas(df: pd.DataFrame) -> pd.DataFrame:
    d = pd.DataFrame({"CNES": df["CNES"].astype("string").str.strip().str.zfill(7)})
    d["codleito"] = config.normalizar_codigo(df["CODLEITO"])
    d["qt_exist"] = pd.to_numeric(df["QT_EXIST"], errors="coerce").fillna(0)
    d["qt_sus"] = pd.to_numeric(df["QT_SUS"], errors="coerce").fillna(0)
    d["uti"] = d["codleito"].isin(config.CODLEITO_UTI)
    d["uti_adulto"] = d["codleito"].isin(config.CODLEITO_UTI_ADULTO)
    for col in ("TP_UNID", "CODUFMUN", "NAT_JUR"):
        d[col.lower()] = df[col].astype("string").str.strip()
    g = d.groupby("CNES")
    camas = pd.DataFrame({
        "camas_total": g["qt_exist"].sum(),
        "camas_sus": g["qt_sus"].sum(),
        "camas_uti": d[d["uti"]].groupby("CNES")["qt_exist"].sum(),
        "camas_uti_adulto": d[d["uti_adulto"]].groupby("CNES")["qt_exist"].sum(),
        "tp_unid": g["tp_unid"].first(),
        "codufmun": g["codufmun"].first(),
        "nat_jur_cnes": g["nat_jur"].first(),
    })
    camas[["camas_uti", "camas_uti_adulto"]] = camas[["camas_uti", "camas_uti_adulto"]].fillna(0)
    return camas.reset_index()


def descargar_cnes() -> None:
    pysus = importar_pysus()
    anio, mes = config.MES_CNES
    partes = []
    for uf in config.UFS:
        archivos = pysus.ftp.cnes(state=uf, year=anio, month=mes, group="LT", source="catalog")
        for ruta in archivos.paths:
            parquet = a_parquet(Path(ruta))
            lt = pads.dataset(str(parquet), format="parquet").to_table().to_pandas()
            partes.append(resumir_camas(lt))
            borrar(parquet)
        print(f"CNES {uf} listo")
    camas = pd.concat(partes, ignore_index=True).drop_duplicates("CNES")
    camas.to_parquet(config.EXTERNOS / "cnes_camas.parquet", index=False)


def descargar_poblacion() -> None:
    anios = ",".join(str(a) for a in config.ANIOS_POBLACION)
    respuesta = requests.get(URL_SIDRA.format(anios=anios),
                             headers={"Accept": "application/json"}, timeout=300)
    respuesta.raise_for_status()
    pob = pd.DataFrame(respuesta.json()[1:])
    pob = pob.rename(columns={"D1C": "cod_ibge7", "D3C": "anio", "V": "poblacion"})
    pob = pob[["cod_ibge7", "anio", "poblacion"]]
    pob["poblacion"] = pd.to_numeric(pob["poblacion"], errors="coerce")
    pob["anio"] = pob["anio"].astype(int)
    pob["cod_mun6"] = pob["cod_ibge7"].str[:6]
    pob.to_parquet(config.EXTERNOS / "poblacion_municipios.parquet", index=False)
    print(f"IBGE: población de {pob['cod_mun6'].nunique():,} municipios")


if __name__ == "__main__":
    config.crear_carpetas()
    descargar_sih()
    descargar_cnes()
    descargar_poblacion()
