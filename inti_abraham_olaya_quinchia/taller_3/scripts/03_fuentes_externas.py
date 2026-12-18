"""
03_fuentes_externas.py
======================
Descarga y prepara las fuentes externas que se integran a la base:

1. IBGE - Localidades: municipio, UF, región, región intermediaria
   (API servicodados.ibge.gov.br). Permite decodificar MUNIC_RES y MUNIC_MOV.
2. IBGE - SIDRA tabla 6579: población residente estimada por municipio
   (2024 y 2025).
3. CNES (vía PySUS): características de cada hospital en diciembre de 2024
   (mitad del periodo de estudio):
   - LT (leitos): camas existentes, camas SUS y camas de UCI por establecimiento.
   - ST (establecimientos): tipo de unidad, naturaleza jurídica, nivel de atención.

4. SIGTAP (Tabla Unificada de Procedimientos del SUS, competencia 2024-12,
   FTP ftp2.datasus.gov.br/pub/sistemas/tup/downloads): nombre de cada
   procedimiento, días de permanencia esperados y valores de referencia; y
   nombres de los códigos CIE-10.

Salidas (data/external/, ignorada por git):
- municipios.parquet, poblacion.parquet, cnes_hospital.parquet,
  sigtap_procedimientos.parquet, sigtap_cid.parquet
"""
from __future__ import annotations

import json
import shutil
import time
import urllib.request
from pathlib import Path

import pandas as pd

BASE = Path(__file__).resolve().parents[1]
EXT = BASE / "data" / "external"
UFS = ["AC", "AL", "AM", "AP", "BA", "CE", "DF", "ES", "GO", "MA", "MG", "MS",
       "MT", "PA", "PB", "PE", "PI", "PR", "RJ", "RN", "RO", "RR", "RS", "SC",
       "SE", "SP", "TO"]
CNES_ANIO, CNES_MES = 2024, 12

# Códigos de cama (CODLEITO) del CNES que corresponden a UCI/UTI
# (74-86: UTI adulto/pediátrica/neonatal/quemados/coronaria I-III; 51-52 UTI COVID)
CODLEITO_UTI = {"51", "52", "74", "75", "76", "77", "78", "79", "80", "81",
                "82", "83", "85", "86"}


def get_json(url: str, reintentos: int = 4):
    for i in range(reintentos):
        try:
            with urllib.request.urlopen(url, timeout=120) as r:
                return json.loads(r.read().decode("utf-8"))
        except Exception:  # noqa: BLE001
            time.sleep(5 * (i + 1))
    raise RuntimeError(f"No se pudo descargar {url}")


def municipios() -> None:
    js = get_json("https://servicodados.ibge.gov.br/api/v1/localidades/municipios?view=nivelado")
    m = pd.DataFrame(js)
    out = pd.DataFrame({
        "cod_mun7": m["municipio-id"].astype(str),
        "cod_mun6": m["municipio-id"].astype(str).str[:6],
        "municipio": m["municipio-nome"],
        "uf": m["UF-sigla"],
        "regiao": m["regiao-nome"],
        "regiao_intermediaria": m["regiao-intermediaria-nome"],
    })
    out.to_parquet(EXT / "municipios.parquet", index=False)
    print(f"Municipios IBGE: {len(out):,}")


def poblacion() -> None:
    js = get_json("https://apisidra.ibge.gov.br/values/t/6579/n6/all/v/9324/p/2024,2025")
    p = pd.DataFrame(js[1:])
    p = p.rename(columns={"D1C": "cod_mun7", "D3N": "anio", "V": "poblacion"})
    p["poblacion"] = pd.to_numeric(p["poblacion"], errors="coerce")
    p["cod_mun6"] = p["cod_mun7"].str[:6]
    p["anio"] = p["anio"].astype(int)
    p[["cod_mun6", "anio", "poblacion"]].to_parquet(EXT / "poblacion.parquet", index=False)
    print(f"Población IBGE: {len(p):,} filas municipio-año")


def bajar_cnes(grupo: str, uf: str) -> pd.DataFrame:
    import pysus

    for i in range(4):
        try:
            f = pysus.ftp.cnes(uf, CNES_ANIO, CNES_MES, group=grupo, show_progress=False)
            src = Path(str(f[0].path))
            df = pd.read_parquet(src)
            df["UF_ARQ"] = uf
            src.unlink(missing_ok=True)
            return df
        except Exception as e:  # noqa: BLE001
            err = e
            time.sleep(5 * (i + 1))
    raise RuntimeError(f"CNES {grupo} {uf}: {err!r}")


def cnes() -> None:
    lt = pd.concat([bajar_cnes("LT", uf) for uf in UFS], ignore_index=True)
    st = pd.concat([bajar_cnes("ST", uf) for uf in UFS], ignore_index=True)
    lt["QT_EXIST"] = pd.to_numeric(lt["QT_EXIST"], errors="coerce").fillna(0)
    lt["QT_SUS"] = pd.to_numeric(lt["QT_SUS"], errors="coerce").fillna(0)
    lt["es_uti"] = lt["CODLEITO"].astype(str).str.zfill(2).isin(CODLEITO_UTI)
    camas = lt.groupby("CNES").agg(
        camas_total=("QT_EXIST", "sum"),
        camas_sus=("QT_SUS", "sum"),
    )
    camas["camas_uti"] = lt[lt["es_uti"]].groupby("CNES")["QT_EXIST"].sum()
    camas["camas_uti_sus"] = lt[lt["es_uti"]].groupby("CNES")["QT_SUS"].sum()
    camas = camas.fillna(0).reset_index()

    cols = [c for c in ["CNES", "TP_UNID", "NIV_HIER", "ESFERA_A", "NAT_JUR",
                        "TPGESTAO", "VINC_SUS", "ATIVIDAD", "CLIENTEL", "TURNO_AT",
                        "PF_PJ", "QTLEITP1", "QTLEITP2", "QTLEITP3"] if c in st.columns]
    st = st[cols].drop_duplicates("CNES")
    hosp = st.merge(camas, on="CNES", how="outer")
    hosp.to_parquet(EXT / "cnes_hospital.parquet", index=False)
    print(f"CNES: {len(hosp):,} establecimientos, {int((hosp['camas_total'] > 0).sum()):,} con camas")


def sigtap() -> None:
    import io
    import zipfile
    from ftplib import FTP

    ftp = FTP("ftp2.datasus.gov.br", timeout=300)
    ftp.login()
    ftp.cwd("/pub/sistemas/tup/downloads")
    nombre = sorted(n for n in ftp.nlst() if n.startswith("TabelaUnificada_202412"))[-1]
    buf = io.BytesIO()
    ftp.retrbinary(f"RETR {nombre}", buf.write)
    ftp.quit()
    z = zipfile.ZipFile(buf)

    def leer(tabla: str) -> pd.DataFrame:
        lay = pd.read_csv(io.StringIO(z.read(f"{tabla}_layout.txt").decode("latin-1")))
        colspecs = [(i - 1, f) for i, f in zip(lay["Inicio"], lay["Fim"])]
        return pd.read_fwf(io.StringIO(z.read(f"{tabla}.txt").decode("latin-1")),
                           colspecs=colspecs, names=list(lay["Coluna"]), dtype=str)

    proc = leer("tb_procedimento")
    for c in ["QT_DIAS_PERMANENCIA", "QT_TEMPO_PERMANENCIA"]:
        proc[c] = pd.to_numeric(proc[c], errors="coerce")
    for c in ["VL_SH", "VL_SA", "VL_SP"]:  # vienen en centavos
        proc[c] = pd.to_numeric(proc[c], errors="coerce") / 100
    proc = proc[["CO_PROCEDIMENTO", "NO_PROCEDIMENTO", "TP_COMPLEXIDADE",
                 "QT_DIAS_PERMANENCIA", "VL_SH", "VL_SP"]]
    proc.to_parquet(EXT / "sigtap_procedimientos.parquet", index=False)
    cid = leer("tb_cid")[["CO_CID", "NO_CID"]]
    cid.to_parquet(EXT / "sigtap_cid.parquet", index=False)
    print(f"SIGTAP {nombre}: {len(proc):,} procedimientos, {len(cid):,} CID")


def main() -> None:
    EXT.mkdir(parents=True, exist_ok=True)
    municipios()
    poblacion()
    sigtap()
    cnes()


if __name__ == "__main__":
    main()
