"""Descarga reproducible de SIH-RD (AIH reducida) para los 27 estados y los 24 meses de 2024-2025.

Descarga directa por FTP del DATASUS (ftp.datasus.gov.br, archivos RD<UF><AA><MM>.dbc), sin PySUS.
Cada archivo se descomprime (.dbc -> .dbf), se filtra de inmediato DIAG_PRINC ~ I83 leyendo el .dbf
de forma vectorizada, se guarda solo esa fracción en parquet y se borran los temporales. Así los
datos nunca caben "completos" en memoria. Es reanudable y deja data/raw/_manifest.csv.

Requiere:  pip install datasus-dbc      (convierte .dbc a .dbf)

Uso:
    python 01_download.py                                          # todo
    python 01_download.py --ufs AC RR --years 2024 --months 1 2    # prueba rápida
"""
import argparse, ftplib, re, shutil, time
from concurrent.futures import ProcessPoolExecutor, as_completed
from datetime import datetime
import numpy as np
import pandas as pd
from config import *

FTP_HOST, FTP_DIR = "ftp.datasus.gov.br", "/dissemin/publicos/SIHSUS/200801_/Dados"


def dbc_to_dbf(src, dst):
    try:
        import datasus_dbc
        datasus_dbc.decompress(str(src), str(dst))
    except ImportError:
        try:
            from pyreaddbc import dbc2dbf
            dbc2dbf(str(src), str(dst))
        except ImportError:
            raise SystemExit("Falta el descompresor: ejecute  pip install datasus-dbc")


def read_dbf_filtered(path, prefix=CID_PREFIX):
    """Lee un .dbf de ancho fijo y devuelve (n_registros, DataFrame solo con DIAG_PRINC que empieza por prefix)."""
    buf = open(path, "rb").read()
    nrec = int.from_bytes(buf[4:8], "little"); hsize = int.from_bytes(buf[8:10], "little")
    rlen = int.from_bytes(buf[10:12], "little")
    fields, pos, off = [], 32, 1
    while buf[pos] != 0x0D:
        name = buf[pos:pos + 11].split(b"\x00")[0].decode("latin-1").upper()
        ln = buf[pos + 16]; fields.append((name, off, ln)); off += ln; pos += 32
    n = min(nrec, (len(buf) - hsize) // rlen)
    arr = np.frombuffer(buf, dtype=np.uint8, count=n * rlen, offset=hsize).reshape(n, rlen)
    d = next(f for f in fields if f[0] == "DIAG_PRINC")
    pre = np.frombuffer(prefix.encode(), dtype=np.uint8)
    mask = (arr[:, d[1]:d[1] + len(pre)] == pre).all(axis=1) & (arr[:, 0] != 0x2A)
    sub = arr[mask]
    cols = {}
    for name, o, ln in fields:
        raw = np.ascontiguousarray(sub[:, o:o + ln]).view(f"S{ln}").ravel()
        cols[name] = pd.Series(np.char.decode(raw, "latin-1"), dtype="string").str.strip()
    return n, pd.DataFrame(cols)


def process(uf, year, month, remote_files, retries=4):
    """Descarga + descomprime + filtra UN UF-mes (puede haber varios archivos). Corre en un proceso aparte."""
    tmp = DATA_TMP / f"{uf}_{year}{month:02d}"; tmp.mkdir(parents=True, exist_ok=True)
    try:
        if not remote_files:
            return dict(uf=uf, year=year, month=month, status="sin_archivo", n_total=0, n_cid=0)
        parts, n_total = [], 0
        for rf in remote_files:
            for attempt in range(1, retries + 1):
                try:
                    dbc = tmp / rf
                    f = ftplib.FTP(FTP_HOST, timeout=120); f.login(); f.set_pasv(True); f.cwd(FTP_DIR)
                    with open(dbc, "wb") as fh:
                        f.retrbinary(f"RETR {rf}", fh.write)
                    f.quit(); break
                except Exception as e:
                    if attempt == retries:
                        raise
                    time.sleep(5 * attempt)
            dbf = tmp / (rf.rsplit(".", 1)[0] + ".dbf")
            dbc_to_dbf(dbc, dbf)
            n, sub = read_dbf_filtered(dbf); n_total += n; parts.append(sub)
        sub = pd.concat(parts, ignore_index=True)
        sub["UF_ARCHIVO"], sub["ANO_ARCHIVO"], sub["MES_ARCHIVO"] = uf, year, month
        sub.to_parquet(DATA_RAW / f"RD_{uf}_{year}{month:02d}_{CID_PREFIX}.parquet", index=False)
        return dict(uf=uf, year=year, month=month, status="ok", n_total=n_total, n_cid=len(sub))
    finally:
        shutil.rmtree(tmp, ignore_errors=True)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--ufs", nargs="*", default=UFS)
    ap.add_argument("--years", nargs="*", type=int, default=YEARS)
    ap.add_argument("--months", nargs="*", type=int, default=MONTHS)
    ap.add_argument("--workers", type=int, default=3)
    a = ap.parse_args()

    manifest_path = DATA_RAW / "_manifest.csv"
    rows = pd.read_csv(manifest_path).to_dict("records") if manifest_path.exists() else []
    done = {(r["uf"], r["year"], r["month"]) for r in rows if r["status"] in ("ok", "sin_archivo")}

    f = ftplib.FTP(FTP_HOST, timeout=120); f.login(); f.set_pasv(True); f.cwd(FTP_DIR)
    listing = f.nlst(); f.quit()
    print(f"Archivos en el FTP: {len(listing)}")

    jobs = []
    for uf in a.ufs:
        for year in a.years:
            for month in a.months:
                if (uf, year, month) in done:
                    continue
                pat = re.compile(rf"^RD{uf}{str(year)[2:]}{month:02d}[a-z]?\.dbc$", re.I)
                jobs.append((uf, year, month, sorted(x for x in listing if pat.match(x))))
    print(f"Pendientes: {len(jobs)}")

    with ProcessPoolExecutor(max_workers=a.workers) as ex:
        futs = {ex.submit(process, *j): j for j in jobs}
        for i, fu in enumerate(as_completed(futs), 1):
            j = futs[fu]
            try:
                r = fu.result(); r["ts"] = datetime.now().isoformat(); rows.append(r)
                print(f"[{i}/{len(jobs)}] {j[0]} {j[1]}-{j[2]:02d}: {r['status']} (I83: {r['n_cid']} de {r['n_total']})")
            except Exception as e:
                print(f"[{i}/{len(jobs)}] {j[0]} {j[1]}-{j[2]:02d}: ERROR {type(e).__name__}: {e}")
            pd.DataFrame(rows).to_csv(manifest_path, index=False)

    m = pd.DataFrame(rows)
    print(m.groupby("status").size()); print("Internaciones I83 totales:", int(m["n_cid"].sum()))
    print("Si hubo ERRORES, vuelva a ejecutar el mismo comando: solo reintenta lo pendiente.")


if __name__ == "__main__":
    main()
