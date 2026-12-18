"""
construir_objetos.py - Reconstruye con UN comando todos los objetos de texto del Taller 4.

    python construir_objetos.py                 # usa comparador_precios.sqlite de esta carpeta
    python construir_objetos.py --db otra.sqlite

Lee la base (sin modificar los textos originales) y escribe:
  Tablas nuevas en la base
    corpus_texto          texto procesado y diagnóstico de cada anuncio del corpus
    gazetteer_marcas      variantes de marca y su forma canónica
    atributos_texto       marca, contenido, unidad, unidades, variante y códigos extraídos por reglas
    emparejamientos_auto  pares propuestos entre comercios (puntaje, método, estado)
    temas                 temas NMF (nombre y términos)
    anuncio_tema          tema asignado a cada anuncio
  Archivos en objetos/
    buscador.joblib       vectorizadores, vocabularios, ids y gazetteer
    X_palabras.npz, W_bm25.npz, X_char.npz, W_temas.npz   matrices dispersas
    metadatos.json        dimensiones, densidad, umbral del emparejamiento, k de temas, tiempos

La aplicación solo LEE estos objetos (st.cache_resource): no reconstruye vocabulario ni matrices al buscar.
El botón «Actualizar precios» del Taller 2 llama a reconstruir() al terminar, de modo que los anuncios
nuevos entran al buscador, al emparejamiento y a los temas.
"""

import argparse
import json
import os
import sqlite3
import time
from contextlib import closing
from datetime import datetime, timedelta, timezone

import joblib
import numpy as np
import pandas as pd
import scipy.sparse as sp
from sklearn.decomposition import NMF
from sklearn.feature_extraction.text import CountVectorizer, TfidfVectorizer

import texto as T

BASE_DIR = os.path.dirname(os.path.abspath(__file__))
DB_PATH = os.environ.get("COMPARADOR_DB") or os.path.join(BASE_DIR, "comparador_precios.sqlite")
OBJ_DIR = os.path.join(BASE_DIR, "objetos")
REF_DIR = os.path.join(BASE_DIR, "referencia")
TZ = timezone(timedelta(hours=-5))
SEMILLA = 2026

# Parámetros documentados en el informe
MIN_DF, MAX_DF = 2, 0.5                 # filtrado por frecuencia del vocabulario de palabras
CHAR_NGRAM = (3, 5)
UMBRAL_PAR_MIN = 0.30                   # se guardan candidatos desde aquí (curva de umbral)
UMBRAL_PAR = 0.65                       # umbral escogido con la referencia y la revisión manual (informe, sección 5.1)
K_CANDIDATOS = (4, 6, 8, 10, 12, 14, 16)
K_TEMAS = 8                             # escogido por coherencia NPMI + interpretabilidad (informe, sección 6)
TEXTO_CORTO = 5                         # documentos con menos de 5 tokens se consideran muy cortos


def ahora():
    return datetime.now(TZ).isoformat(timespec="seconds")


# -----------------------------------------------------------------------------
# Corpus
# -----------------------------------------------------------------------------
def leer_corpus(con):
    """Unidad de análisis: el ANUNCIO (no la observación) de los comercios del análisis (tabla seleccion),
    sin los excluidos de la categoría en los talleres anteriores."""
    return pd.read_sql_query("""
        SELECT a.id AS anuncio_id, c.nombre AS comercio, a.nombre_original, a.descripcion_original,
               a.marca_original, a.categoria_sitio, a.subcategoria AS subcategoria_t2, a.url
          FROM anuncios a JOIN comercios c ON c.id = a.comercio_id
         WHERE a.excluido = 0 AND a.comercio_id IN (SELECT comercio_id FROM seleccion)
         ORDER BY a.id""", con)


_ES = set("de la el en y con para por los las del una un que se sin su al es".split())
_EN = set("the and with for of to your is it this from that you on in by are".split())


def idioma(texto_plano):
    """Heurística simple (sin dependencias): proporción de palabras vacías españolas frente a inglesas."""
    toks = T.sin_tildes(texto_plano).lower().split()
    es = sum(w in _ES for w in toks)
    en = sum(w in _EN for w in toks)
    if es + en < 3:
        return "indeterminado"
    return "ingles" if en > es else "espanol"


def procesar_corpus(df):
    out = pd.DataFrame({"anuncio_id": df["anuncio_id"], "comercio": df["comercio"]})
    desc_plana = df["descripcion_original"].fillna("").map(T.quitar_html)
    out["texto_titulo"] = [T.documento_titulo(n, m) for n, m in zip(df["nombre_original"], df["marca_original"])]
    out["texto_busqueda"] = [T.documento_busqueda(n, m, d) for n, m, d in
                             zip(df["nombre_original"], df["marca_original"], df["descripcion_original"])]
    out["n_tokens_nombre"] = df["nombre_original"].fillna("").map(lambda s: len(T.tokenizar(s)))
    out["n_tokens_completo"] = [len(T.tokenizar(f"{n} {d}")) for n, d in zip(df["nombre_original"].fillna(""), desc_plana)]
    out["tiene_descripcion"] = (desc_plana.str.len() > 0).astype(int)
    out["descripcion_corta"] = (desc_plana.str.split().str.len().fillna(0) < 10).astype(int)
    out["texto_muy_corto"] = (out["n_tokens_completo"] < TEXTO_CORTO).astype(int)
    out["tiene_html"] = df["descripcion_original"].fillna("").map(T.tiene_html).astype(int)
    out["tiene_emoji"] = (df["nombre_original"].fillna("") + " " + df["descripcion_original"].fillna("")).map(T.tiene_emoji).astype(int)
    out["idioma"] = (df["nombre_original"].fillna("") + " " + desc_plana).map(idioma)
    # repetidos: mismo nombre normalizado dentro del mismo comercio
    clave = out["comercio"] + "|" + out["texto_titulo"]
    out["repetido_en_comercio"] = clave.duplicated(keep=False).astype(int)
    return out


# -----------------------------------------------------------------------------
# Atributos
# -----------------------------------------------------------------------------
def extraer_todos(df):
    gaz = T.construir_gazetteer(df["marca_original"].fillna(""))
    patron = T._patron_gazetteer(gaz)
    filas = [T.extraer_atributos(n, m, gaz, patron) for n, m in zip(df["nombre_original"], df["marca_original"])]
    at = pd.DataFrame(filas)
    at.insert(0, "anuncio_id", df["anuncio_id"].values)
    at.insert(1, "comercio", df["comercio"].values)
    frec = pd.Series([T.norm_marca(m) for m in df["marca_original"].fillna("")]).value_counts()
    gz = pd.DataFrame({"variante": list(gaz), "canonica": list(gaz.values())})
    gz["frecuencia"] = gz["variante"].map(frec).fillna(0).astype(int)
    return at, gaz, gz


# -----------------------------------------------------------------------------
# Referencia del emparejamiento (solo para EVALUAR: nunca entra al método)
# -----------------------------------------------------------------------------
def pares_referencia(con, ids_corpus, revisada=True):
    """Pares positivos de la referencia del emparejamiento.
    revisada=True (por defecto): los pares de referencia/revision_referencia.csv marcados como misma
    presentación (1) en la revisión manual de los comparables del Taller 2 y de los pares con el mismo EAN.
    revisada=False: los pares sin revisar de los productos comparables del Taller 2."""
    ruta = os.path.join(REF_DIR, "revision_referencia.csv")
    if revisada and os.path.exists(ruta):
        rv = pd.read_csv(ruta)
        rv = rv[rv["misma_presentacion"] == 1]
        return {tuple(sorted((int(a), int(b)))) for a, b in zip(rv["anuncio_a"], rv["anuncio_b"])
                if a in ids_corpus and b in ids_corpus}
    df = pd.read_sql_query("""SELECT a.id, a.comercio_id, a.producto_id FROM anuncios a
                               JOIN productos p ON p.id = a.producto_id
                              WHERE p.comparable = 1 AND a.excluido = 0
                                AND a.comercio_id IN (SELECT comercio_id FROM seleccion)""", con)
    df = df[df["id"].isin(ids_corpus)]
    pares = set()
    for _, g in df.groupby("producto_id"):
        r = g.to_dict("records")
        for i in range(len(r)):
            for j in range(i + 1, len(r)):
                if r[i]["comercio_id"] != r[j]["comercio_id"]:
                    pares.add(tuple(sorted((int(r[i]["id"]), int(r[j]["id"])))))
    return pares


def pares_ean(con, ids_corpus):
    """Pares de anuncios de comercios distintos que comparten EAN (referencia adicional, revisada en el informe)."""
    df = pd.read_sql_query("""SELECT a.id, a.comercio_id, a.ean FROM anuncios a
                              WHERE a.excluido = 0 AND length(a.ean) >= 8
                                AND a.comercio_id IN (SELECT comercio_id FROM seleccion)""", con)
    df = df[df["id"].isin(ids_corpus)]
    pares = set()
    for _, g in df.groupby("ean"):
        r = g.to_dict("records")
        for i in range(len(r)):
            for j in range(i + 1, len(r)):
                if r[i]["comercio_id"] != r[j]["comercio_id"]:
                    pares.add(tuple(sorted((int(r[i]["id"]), int(r[j]["id"])))))
    return pares


def leer_revisados():
    ruta = os.path.join(REF_DIR, "pares_revisados.csv")
    if not os.path.exists(ruta):
        return {}
    rv = pd.read_csv(ruta)
    return {tuple(sorted((int(a), int(b)))): int(c) for a, b, c in
            zip(rv["anuncio_a"], rv["anuncio_b"], rv["correcto"]) if pd.notna(c)}


# -----------------------------------------------------------------------------
# Temas
# -----------------------------------------------------------------------------
def ajustar_temas(textos_titulo, k=K_TEMAS, candidatos=K_CANDIDATOS):
    vec = TfidfVectorizer(analyzer=T.analizador_temas, min_df=3, max_df=0.3, sublinear_tf=True)
    X = vec.fit_transform(textos_titulo)
    terms = vec.get_feature_names_out()
    Xb = (X > 0).astype(np.float64)
    idx = {t: i for i, t in enumerate(terms)}
    eval_k = []
    modelos = {}
    for kk in sorted(set(candidatos) | {k}):
        m = NMF(n_components=kk, init="nndsvda", random_state=SEMILLA, max_iter=600)
        W = m.fit_transform(X)
        top = T.terminos_por_tema(m.components_, terms, 10)
        coh = T.coherencia_npmi(top, Xb, idx)
        eval_k.append({"k": kk, "npmi": float(np.nanmean(coh)), "error_reconstruccion": float(m.reconstruction_err_)})
        modelos[kk] = (m, W, top, coh)
    m, W, top, coh = modelos[k]
    return vec, X, m, W, top, coh, pd.DataFrame(eval_k)


def nombrar_temas(top):
    """Nombres revisados a mano (referencia/nombres_temas.csv). Si el corpus cambió y un tema ya no se
    parece al nombrado (Jaccard de términos < 0,3), recibe un nombre automático con sus 3 primeros términos."""
    ruta = os.path.join(REF_DIR, "nombres_temas.csv")
    ref = pd.read_csv(ruta) if os.path.exists(ruta) else pd.DataFrame(columns=["nombre", "terminos"])
    nombres = []
    for terms in top:
        s = set(terms)
        mejor, jac = None, 0.0
        for nom, tt in zip(ref["nombre"], ref["terminos"]):
            st_ = set(str(tt).split(", "))
            j = len(s & st_) / len(s | st_) if s | st_ else 0
            if j > jac:
                mejor, jac = nom, j
        nombres.append(mejor if jac >= 0.3 else "Tema: " + ", ".join(terms[:3]))
    return nombres


# -----------------------------------------------------------------------------
# Orquestador
# -----------------------------------------------------------------------------
def reconstruir(db_path=DB_PATH, obj_dir=OBJ_DIR, verbose=True):
    t0 = time.perf_counter()
    log = (lambda *a: print(*a, flush=True)) if verbose else (lambda *a: None)
    os.makedirs(obj_dir, exist_ok=True)
    meta = {"construido": ahora(), "db": os.path.basename(db_path)}

    with closing(sqlite3.connect(db_path)) as con:
        df = leer_corpus(con)
        log(f"Corpus: {len(df)} anuncios")
        corpus = procesar_corpus(df)
        at, gaz, gz = extraer_todos(df)
        log(f"Atributos extraídos; gazetteer con {gz['canonica'].nunique()} marcas canónicas")

        # --- Representaciones del buscador --------------------------------------
        t = time.perf_counter()
        rep = T.construir_representaciones(corpus["texto_busqueda"], corpus["texto_titulo"], MIN_DF, MAX_DF, CHAR_NGRAM)
        vec_p, X_p, W_bm25, vec_ch, X_ch = rep["vec_palabras"], rep["X_palabras"], rep["W_bm25"], rep["vec_char"], rep["X_char"]
        # vocabulario sin límite de frecuencia mínima para medir el efecto del filtrado
        vocab_total = len(CountVectorizer(analyzer=T.analizador_palabras).fit(corpus["texto_busqueda"]).vocabulary_)
        meta["representaciones"] = {
            "tfidf_palabras": {"docs": X_p.shape[0], "dimension": X_p.shape[1], "vocab_sin_filtro": vocab_total,
                               "min_df": MIN_DF, "max_df": MAX_DF, "nnz": int(X_p.nnz),
                               "densidad": X_p.nnz / (X_p.shape[0] * X_p.shape[1])},
            "bm25": {"dimension": W_bm25.shape[1], "k1": 1.5, "b": 0.75, "nnz": int(W_bm25.nnz)},
            "tfidf_caracteres": {"dimension": X_ch.shape[1], "ngram": list(CHAR_NGRAM), "min_df": MIN_DF,
                                 "nnz": int(X_ch.nnz), "densidad": X_ch.nnz / (X_ch.shape[0] * X_ch.shape[1])},
            "segundos": round(time.perf_counter() - t, 2)}
        texto_completo = [T.normalizar(f"{n or ''} {d or ''}", unidades=False)
                          for n, d in zip(df["nombre_original"], df["descripcion_original"])]
        vocab_corr = T.construir_vocabulario(texto_completo, min_frec=2)
        log(f"Representaciones: palabras {X_p.shape}, caracteres {X_ch.shape}")

        # --- Emparejamiento --------------------------------------------------------
        t = time.perf_counter()
        pares = T.proponer_pares(at, X_ch, umbral_min=UMBRAL_PAR_MIN)
        ids = set(df["anuncio_id"].astype(int))
        ref = pares_referencia(con, ids)
        ean = pares_ean(con, ids)
        revisados = leer_revisados()
        claves = list(zip(pares["anuncio_a"], pares["anuncio_b"]))
        pares["en_referencia"] = [int(k in ref) for k in claves]
        pares["comparte_ean"] = [int(k in ean) for k in claves]       # solo para evaluar, nunca como entrada
        # propuesta = par MUTUO (cada anuncio es el mejor candidato del otro en su comercio) sobre el umbral
        pares["sobre_umbral"] = ((pares["puntaje"] >= UMBRAL_PAR) & pares["mutuo"]).astype(int)

        def estado(k, sobre):
            if k in revisados:
                return "validada" if revisados[k] == 1 else "rechazada"
            if k in ref:
                return "validada"
            return "propuesta" if sobre else "candidata"
        pares["estado"] = [estado(k, s) for k, s in zip(claves, pares["sobre_umbral"])]
        pares["metodo"] = f"coseno char_wb{CHAR_NGRAM} + reglas de atributos"
        pares["fecha"] = ahora()
        umbrales = np.round(np.arange(0.30, 0.96, 0.05), 2)
        curva = pd.concat([pd.DataFrame([T.evaluar_pares(pares, ref, u, solo_mutuos=True) for u in umbrales]).assign(mutuos=1),
                           pd.DataFrame([T.evaluar_pares(pares, ref, u) for u in umbrales]).assign(mutuos=0)])
        meta["emparejamiento"] = {"umbral": UMBRAL_PAR, "pares_candidatos": len(pares),
                                  "pares_sobre_umbral": int(pares["sobre_umbral"].sum()),
                                  "pares_referencia": len(ref), "pares_ean": len(ean),
                                  "segundos": round(time.perf_counter() - t, 2)}
        log(f"Emparejamiento: {len(pares)} candidatos, {int(pares['sobre_umbral'].sum())} sobre el umbral")

        # --- Temas --------------------------------------------------------------
        t = time.perf_counter()
        vec_t, X_t, nmf, W_t, top, coh, eval_k = ajustar_temas(corpus["texto_titulo"])
        nombres = nombrar_temas(top)
        tema = W_t.argmax(axis=1)
        peso = W_t.max(axis=1)
        tema = np.where(peso > 0, tema, -1)              # sin términos del vocabulario de temas
        temas_df = pd.DataFrame({"tema_id": range(len(top)), "nombre": nombres,
                                 "terminos": [", ".join(x) for x in top], "npmi": coh})
        temas_df = pd.concat([temas_df, pd.DataFrame([{"tema_id": -1, "nombre": "Sin tema (texto sin términos frecuentes)",
                                                       "terminos": "", "npmi": np.nan}])], ignore_index=True)
        anuncio_tema = pd.DataFrame({"anuncio_id": df["anuncio_id"], "tema_id": tema, "peso": peso})
        meta["temas"] = {"metodo": "NMF sobre TF-IDF de unigramas del nombre", "k": K_TEMAS,
                         "dimension": X_t.shape[1], "evaluacion_k": eval_k.to_dict("records"),
                         "segundos": round(time.perf_counter() - t, 2)}
        log(f"Temas: k={K_TEMAS}, NPMI medio {np.nanmean(coh):.3f}")

        # --- Escritura en la base (tablas propias; los textos originales no se tocan) -----------
        with con:
            corpus.to_sql("corpus_texto", con, if_exists="replace", index=False)
            gz.to_sql("gazetteer_marcas", con, if_exists="replace", index=False)
            at.to_sql("atributos_texto", con, if_exists="replace", index=False)
            pares[["anuncio_a", "anuncio_b", "comercio_a", "comercio_b", "puntaje", "mutuo", "sobre_umbral",
                   "metodo", "estado", "en_referencia", "comparte_ean", "fecha"]].to_sql(
                "emparejamientos_auto", con, if_exists="replace", index=False)
            temas_df.to_sql("temas", con, if_exists="replace", index=False)
            anuncio_tema.to_sql("anuncio_tema", con, if_exists="replace", index=False)
            for sql in ("CREATE INDEX IF NOT EXISTS ix_atr_id ON atributos_texto(anuncio_id)",
                        "CREATE INDEX IF NOT EXISTS ix_emp_a ON emparejamientos_auto(anuncio_a)",
                        "CREATE INDEX IF NOT EXISTS ix_emp_b ON emparejamientos_auto(anuncio_b)",
                        "CREATE INDEX IF NOT EXISTS ix_tema_id ON anuncio_tema(anuncio_id)",
                        "CREATE INDEX IF NOT EXISTS ix_corpus_id ON corpus_texto(anuncio_id)"):
                con.execute(sql)

    # --- Archivos ---------------------------------------------------------------
    joblib.dump({"ids": df["anuncio_id"].to_numpy(np.int64), "vec_palabras": vec_p,
                 "vocab_bm25": vec_p.vocabulary_, "vec_char": vec_ch, "gazetteer": gaz,
                 "vocab_correccion": vocab_corr, "vec_temas": vec_t, "nmf": nmf},
                os.path.join(obj_dir, "buscador.joblib"), compress=3)
    sp.save_npz(os.path.join(obj_dir, "X_palabras.npz"), X_p)
    sp.save_npz(os.path.join(obj_dir, "W_bm25.npz"), sp.csc_matrix(W_bm25))
    sp.save_npz(os.path.join(obj_dir, "X_char.npz"), X_ch)
    sp.save_npz(os.path.join(obj_dir, "W_temas.npz"), sp.csr_matrix(W_t))
    curva.to_csv(os.path.join(obj_dir, "curva_umbral.csv"), index=False)
    meta["segundos_total"] = round(time.perf_counter() - t0, 2)
    with open(os.path.join(obj_dir, "metadatos.json"), "w", encoding="utf-8") as f:
        json.dump(meta, f, ensure_ascii=False, indent=2)
    log(f"Listo en {meta['segundos_total']} s")
    return meta


def cargar_objetos(db_path=DB_PATH, obj_dir=OBJ_DIR):
    """Carga los objetos precalculados (los usa la app con st.cache_resource y el informe)."""
    o = joblib.load(os.path.join(obj_dir, "buscador.joblib"))
    o["X_palabras"] = sp.load_npz(os.path.join(obj_dir, "X_palabras.npz")).tocsr()
    o["W_bm25"] = sp.load_npz(os.path.join(obj_dir, "W_bm25.npz")).tocsc()
    o["X_char"] = sp.load_npz(os.path.join(obj_dir, "X_char.npz")).tocsr()
    uri = "file:" + os.path.abspath(db_path).replace("\\", "/") + "?mode=ro"
    with closing(sqlite3.connect(uri, uri=True)) as con:
        at = pd.read_sql_query("SELECT * FROM atributos_texto", con).set_index("anuncio_id")
    o["atributos"] = at.reindex(o["ids"])
    return o


if __name__ == "__main__":
    ap = argparse.ArgumentParser(description=__doc__.split("\n")[1])
    ap.add_argument("--db", default=DB_PATH)
    args = ap.parse_args()
    reconstruir(args.db)
