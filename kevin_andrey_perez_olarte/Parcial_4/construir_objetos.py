"""construir_objetos.py - Taller 4: construye TODO lo precalculado a partir de la base del Taller 2.

    python construir_objetos.py            # lee comparador_precios.sqlite y escribe objetos/ + tablas nuevas

Entradas : tabla `anuncios` (+ `clasificacion`) de la base del Taller 2 y los archivos de `referencia/`.
Salidas  : objetos/indice.joblib (TF-IDF, BM25, LSA, vocabulario, gazetteer) y, en la MISMA base, tablas nuevas:
           documentos_texto, atributos_texto, emparejamientos_auto, grupos_equivalentes, temas, temas_anuncio,
           objetos_info.  No modifica ninguna tabla del Taller 2.
Es determinista (semilla fija) y se puede volver a ejecutar cuando la base cambie (la app lo hace desde «Actualizar»).
"""
from __future__ import annotations

import hashlib
import json
import sqlite3
from datetime import datetime
from pathlib import Path

import joblib
import numpy as np
import pandas as pd

import db
import texto as T

AQUI = Path(__file__).resolve().parent
DIR_OBJETOS = AQUI / "objetos"
VERSION = "taller4-1"
UMBRAL_EMPAREJAMIENTO = 0.30      # elegido con la curva de la sección 5 del informe (referencia de pares)
ESTRICTO = False                  # False: contenido o línea desconocidos NO descartan el par (queda como «propuesta»)
K_TEMAS = 8                       # elegido con silueta + interpretabilidad (sección 6 del informe)


def _huella(df: pd.DataFrame) -> str:
    h = hashlib.sha1()
    for a, n, d in zip(df.anuncio_id, df.nombre_original.fillna(""), df.descripcion_original.fillna("")):
        h.update(f"{a}|{n}|{d[:200]}".encode("utf-8"))
    return h.hexdigest()[:16]


def _estados_pares(pares: pd.DataFrame) -> pd.DataFrame:
    """Estado de cada par: validada (revisión manual lo confirma), rechazada (revisión lo descarta) o propuesta."""
    estado = {}
    ref = AQUI / "referencia" / "pares_referencia.csv"
    if ref.exists():
        r = pd.read_csv(ref)
        for x in r.itertuples():
            estado[(x.anuncio_a, x.anuncio_b)] = ("validada", "Referencia revisada a mano (EAN/Taller 2)") if x.en_referencia == 1 \
                else ("rechazada", x.revision)
    rev = AQUI / "referencia" / "pares_revisados.csv"
    if rev.exists():
        r = pd.read_csv(rev)
        for x in r.itertuples():
            a, b = sorted((int(x.anuncio_a), int(x.anuncio_b)))
            estado[(a, b)] = {"si": ("validada", f"Revisión de pares propuestos: {x.motivo}"),
                              "no": ("rechazada", f"Revisión de pares propuestos: {x.motivo}"),
                              "incierto": ("propuesta", f"Revisado, sin confirmar: {x.motivo}")}[x.decision]
    est, nota = [], []
    for a, b in zip(pares.anuncio_a, pares.anuncio_b):
        e, n = estado.get((a, b), ("propuesta", "Sin revisar"))
        est.append(e)
        nota.append(n)
    out = pares.copy()
    out["estado"], out["nota"] = est, nota
    return out


def construir(ruta_db=None, dir_objetos: Path = DIR_OBJETOS, verbose: bool = True) -> dict:
    ruta_db = Path(ruta_db) if ruta_db else db.RUTA_DB if hasattr(db, "RUTA_DB") else AQUI / "comparador_precios.sqlite"
    df = db.corpus_anuncios(ruta_db)
    corpus = T.construir_corpus(df)
    gaz = T.construir_gazetteer(df.marca_original, df.nombre_original)
    atr = T.atributos_corpus(corpus, gaz)
    indice = T.construir_indice(corpus, atr, gaz)
    pares = T.emparejar(indice, UMBRAL_EMPAREJAMIENTO, True, ESTRICTO)
    pares = _estados_pares(pares)
    com = dict(zip(corpus.anuncio_id, corpus.comercio))
    pares["comercio_a"] = pares.anuncio_a.map(com)
    pares["comercio_b"] = pares.anuncio_b.map(com)
    pares["umbral"] = UMBRAL_EMPAREJAMIENTO
    pares["reglas"] = pares.reglas.map(lambda r: json.dumps({k: v for k, v in r.items()}, ensure_ascii=False))
    pares.insert(0, "par_id", np.arange(1, len(pares) + 1))
    # grupos: los pares rechazados no unen anuncios
    est = {(a, b): e for a, b, e in zip(pares.anuncio_a, pares.anuncio_b, pares.estado)}
    grupos = T.grupos_equivalentes(pares, com, est)
    if len(grupos):
        pe = pares.set_index(["anuncio_a", "anuncio_b"]).estado
        def estado_grupo(g):
            ids = set(g.anuncio_id)
            es = [e for (a, b), e in pe.items() if a in ids and b in ids and e != "rechazada"]
            return "validado" if es and all(e == "validada" for e in es) else "propuesto"
        eg = grupos.groupby("grupo_id").apply(estado_grupo, include_groups=False)
        grupos["estado_grupo"] = grupos.grupo_id.map(eg)
    else:
        grupos["estado_grupo"] = []
    etiquetas, tm = T.temas_kmeans(indice, K_TEMAS)
    tm["nombre"] = tm.tema.map(T.nombrar_temas(tm))
    tema_anuncio = pd.DataFrame({"anuncio_id": indice.anuncio_id, "tema": etiquetas})
    docs = pd.DataFrame({"anuncio_id": corpus.anuncio_id, "comercio": corpus.comercio, "texto_normalizado": corpus.doc_norm,
                         "n_tokens": corpus.doc_tokens.map(len),
                         "tiene_descripcion": corpus.descripcion_original.fillna("").str.strip().ne("").astype(int),
                         "tenia_html": corpus.descripcion_original.map(T.contiene_html).astype(int),
                         "tenia_emoji": [int(T.contiene_emoji(a) or T.contiene_emoji(b))
                                         for a, b in zip(corpus.nombre_original, corpus.descripcion_original)],
                         "otro_idioma": corpus.descripcion_original.map(T.parece_ingles).astype(int),
                         "frases_plantilla": corpus.n_plantillas})
    info = {"version": VERSION, "creado": datetime.now().isoformat(timespec="seconds"), "n_anuncios": str(len(df)),
            "huella_corpus": _huella(df), "umbral_emparejamiento": str(UMBRAL_EMPAREJAMIENTO), "estricto": str(ESTRICTO),
            "k_temas": str(K_TEMAS), "estrategias": ",".join(T.ESTRATEGIAS)}
    dir_objetos.mkdir(exist_ok=True)
    joblib.dump(indice, dir_objetos / "indice.joblib", compress=3)
    with sqlite3.connect(ruta_db) as con:
        for t in ("documentos_texto", "atributos_texto", "emparejamientos_auto", "grupos_equivalentes", "temas",
                  "temas_anuncio", "objetos_info"):
            con.execute(f"DROP TABLE IF EXISTS {t}")
        docs.to_sql("documentos_texto", con, index=False)
        atr.to_sql("atributos_texto", con, index=False)
        pares.drop(columns=[]).to_sql("emparejamientos_auto", con, index=False)
        grupos.to_sql("grupos_equivalentes", con, index=False)
        tm.to_sql("temas", con, index=False)
        tema_anuncio.to_sql("temas_anuncio", con, index=False)
        pd.DataFrame({"clave": list(info), "valor": list(info.values())}).to_sql("objetos_info", con, index=False)
        con.execute("CREATE INDEX IF NOT EXISTS ix_atr_anuncio ON atributos_texto(anuncio_id)")
        con.execute("CREATE INDEX IF NOT EXISTS ix_grp_anuncio ON grupos_equivalentes(anuncio_id)")
        con.execute("CREATE INDEX IF NOT EXISTS ix_par_a ON emparejamientos_auto(anuncio_a)")
        con.execute("CREATE INDEX IF NOT EXISTS ix_par_b ON emparejamientos_auto(anuncio_b)")
    res = {"anuncios": len(df), "pares": len(pares), "pares_por_estado": pares.estado.value_counts().to_dict(),
           "grupos": int(grupos.grupo_id.nunique()) if len(grupos) else 0,
           "grupos_3_comercios": int(grupos[grupos.n_comercios == 3].grupo_id.nunique()) if len(grupos) else 0,
           "temas": tm[["tema", "nombre", "n_anuncios"]].to_dict("records"), "huella": info["huella_corpus"]}
    if verbose:
        print(json.dumps(res, indent=2, ensure_ascii=False, default=int))
    return res


def cargar_indice(dir_objetos: Path = DIR_OBJETOS) -> T.Indice:
    ruta = dir_objetos / "indice.joblib"
    if not ruta.exists():
        raise FileNotFoundError("Falta objetos/indice.joblib. Ejecute: python construir_objetos.py")
    return joblib.load(ruta)


if __name__ == "__main__":
    construir()
