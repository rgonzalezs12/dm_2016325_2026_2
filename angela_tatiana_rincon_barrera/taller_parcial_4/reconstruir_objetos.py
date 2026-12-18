"""
Reconstruye con un solo comando todos los objetos de texto del Taller 4 a partir de la base:

    python reconstruir_objetos.py

1. Corpus: un documento por anuncio de la categoría (tabla documentos_texto).
2. Gazetteer de marcas y atributos extraídos con reglas (marcas_gazetteer, atributos_texto).
3. Buscador: índice BM25, TF-IDF de n-gramas de caracteres y corrector (modelos/buscador.joblib).
4. Emparejamiento entre comercios (emparejamientos_auto, productos_auto, productos_auto_anuncios),
   conservando las revisiones manuales de revision/pares_revisados.csv.
5. Temas: K-means sobre LSA (temas, temas_anuncio).

No modifica las tablas del Taller 2 ni el texto original de los anuncios.
"""

from __future__ import annotations

import argparse
import json
import time
from datetime import datetime
from pathlib import Path
from typing import Dict, Optional

import joblib
import numpy as np
import pandas as pd
from sklearn.cluster import KMeans
from sklearn.decomposition import TruncatedSVD
from sklearn.feature_extraction.text import TfidfVectorizer
from sklearn.preprocessing import normalize

import corpus as cp
import db
import texto as tx

BASE_DIR = Path(__file__).resolve().parent
DIR_MODELOS = BASE_DIR / "modelos"
DIR_REVISION = BASE_DIR / "revision"
ARCHIVO_BUSCADOR = DIR_MODELOS / "buscador.joblib"
SEMILLA = 2026
N_TEMAS = 10
N_COMPONENTES_LSA = 30
METODO_EMPAREJAMIENTO = "coseno TF-IDF char 3-5 (nombre) + reglas de atributos"


# ---------------------------------------------------------------------
# Piezas reutilizadas por el documento taller_4.qmd
# ---------------------------------------------------------------------
def preparar_corpus(con) -> Dict[str, object]:
    r = cp.construir_corpus(con)
    c = r["corpus"]
    gaz = tx.construir_gazetteer(c["marca_original"], alias_manual=tx.ALIAS_MARCAS)
    gaz = tx.marcar_laboratorios(gaz, c)
    atributos = pd.DataFrame([tx.extraer_atributos(n, f, p, m, gaz) for n, f, p, m in
                              zip(c["nombre_norm"], c["ficha_norm"], c["presentacion_norm"], c["marca_original"])])
    atributos.insert(0, "comercio", c["comercio"].to_numpy())
    atributos.insert(1, "id_producto_comercio", c["id_producto_comercio"].to_numpy())
    return {"corpus": c, "excluidos": r["excluidos"], "gazetteer": gaz, "atributos": atributos}


def matriz_emparejamiento(c: pd.DataFrame):
    """TF-IDF de n-gramas de caracteres del nombre (la representación evaluada para emparejar)."""
    vec = tx.vectorizador_caracteres(min_df=1)
    return vec, vec.fit_transform(c["nombre_original"])


def referencia_pares(c: pd.DataFrame, archivo_ean: Path = DIR_REVISION / "referencia_ean_revisada.csv") -> pd.DataFrame:
    """Pares de referencia: comparables del Taller 1 y anuncios con el mismo EAN revisados a mano."""
    pares = set()
    for _, g in c[c["id_producto_comun"].notna()].groupby("id_producto_comun"):
        claves = sorted(g["clave"])
        pares |= {(a, b) for i, a in enumerate(claves) for b in claves[i + 1:]}
    origen = {p: "comparable" for p in pares}
    if archivo_ean.exists():
        ean = pd.read_csv(archivo_ean)
        for a, b in zip(ean.loc[ean["valido"] == 1, "clave_a"], ean.loc[ean["valido"] == 1, "clave_b"]):
            p = tuple(sorted((a, b)))
            origen[p] = origen.get(p, "ean")
            pares.add(p)
    claves_corpus = set(c["clave"])
    filas = [(a, b, origen[(a, b)]) for a, b in sorted(pares) if a in claves_corpus and b in claves_corpus]
    return pd.DataFrame(filas, columns=["clave_a", "clave_b", "origen"])


def curva_umbral(atributos, candidatos, referencia, claves, umbrales=np.arange(0.05, 0.96, 0.05)) -> pd.DataFrame:
    filas = []
    for u in umbrales:
        p = tx.proponer_emparejamientos(atributos, candidatos, float(u))
        ev = tx.evaluar_emparejamiento(p, referencia, claves)
        filas.append({"umbral": round(float(u), 2), "propuestos": len(p), **ev})
    return pd.DataFrame(filas)


def temas(c: pd.DataFrame, gaz: tx.Gazetteer, k: int = N_TEMAS):
    analizador = tx.AnalizadorTemas(tx.palabras_de_marcas(gaz))
    vec = TfidfVectorizer(analyzer=analizador, min_df=3, max_df=0.5, sublinear_tf=True, dtype=np.float32)
    X = vec.fit_transform(c["nombre_original"])
    svd = TruncatedSVD(N_COMPONENTES_LSA, random_state=SEMILLA)
    Z = normalize(svd.fit_transform(X))
    km = KMeans(k, n_init=20, random_state=SEMILLA).fit(Z)
    return {"vectorizador": vec, "X": X, "svd": svd, "Z": Z, "kmeans": km, "etiquetas": km.labels_}


NOMBRE_POR_TERMINO = {   # término principal del grupo -> nombre del tema (revisado con los ejemplos de cada grupo)
    "infantil": "Protectores infantiles",
    "spray": "Sprays, brumas y aceites en spray",
    "barra": "Barras y sticks",
    "oil": "Control de brillo (oil control)", "control": "Control de brillo (oil control)",
    "fluido": "Fluidos ligeros",
    "gel": "Geles",
    "crema": "Cremas",
    "fusion": "Texturas acuosas (fusion water)", "water": "Texturas acuosas (fusion water)",
    "color": "Con color y aclarantes", "aclarante": "Con color y aclarantes",
    "facial": "Faciales (el nombre dice «facial»)",
    "claro": "Tonos claros", "medio": "Tonos medios",
    "age": "Antiedad y reparadores", "repair": "Antiedad y reparadores",
    "piel": "Pieles sensibles, mixtas o grasas", "sensible": "Pieles sensibles, mixtas o grasas",
}


def nombrar_tema(terminos, usados) -> str:
    """Nombre del tema según su término principal; si ya se usó, según el siguiente término."""
    for t in terminos:
        nombre = NOMBRE_POR_TERMINO.get(t)
        if nombre and nombre not in usados:
            return nombre
    return "Otros: " + ", ".join(terminos[:3])


# ---------------------------------------------------------------------
# Reconstrucción completa
# ---------------------------------------------------------------------
def _pares_revisados(archivo: Path = DIR_REVISION / "pares_revisados.csv") -> pd.DataFrame:
    if not archivo.exists():
        return pd.DataFrame(columns=["clave_a", "clave_b", "correcto", "comentario"])
    return pd.read_csv(archivo)


def reconstruir(db_path: Path = db.DB_PATH, aviso=print) -> Dict[str, object]:
    t0 = time.perf_counter()
    ahora = db.ahora()
    DIR_MODELOS.mkdir(exist_ok=True)
    with db.conectar(db_path) as con:
        db.inicializar_bd(con)
        datos = preparar_corpus(con)
        c, gaz, at = datos["corpus"], datos["gazetteer"], datos["atributos"]
        aviso(f"Corpus: {len(c)} anuncios de la categoría ({len(datos['excluidos'])} excluidos).")

        # 1-2. Documentos, gazetteer y atributos
        docs = c[["comercio", "id_producto_comercio", "clave", "nombre_original", "presentacion_util", "ficha_texto",
                  "descripcion_texto", "texto_doc", "texto_largo", "texto_doc_norm", "categoria_comercio"]].copy()
        docs["n_palabras_doc"] = docs["texto_doc_norm"].str.split().str.len()
        docs["n_palabras_descripcion"] = docs["descripcion_texto"].map(lambda t: len(tx.normalizar(t).split()))
        docs["fecha_calculo"] = ahora
        docs.to_sql("documentos_texto", con, if_exists="replace", index=False)
        at.assign(fecha_calculo=ahora).to_sql("atributos_texto", con, if_exists="replace", index=False)
        pd.DataFrame([{"marca_escrita": k, "marca_canonica": v, "es_laboratorio": int(v in gaz.laboratorios)}
                      for k, v in gaz.canonica.items()]).to_sql("marcas_gazetteer", con, if_exists="replace", index=False)

        # 3. Buscador (objetos precalculados)
        tokens = [tx.tokenizar(t) for t in c["texto_doc"]]
        bm25 = tx.construir_bm25(tokens)
        vec_char = tx.vectorizador_caracteres(min_df=2)
        m_char = vec_char.fit_transform(c["texto_doc"])
        corrector = tx.construir_corrector(c["texto_largo_norm"], protegidas=gaz.canonica.keys())
        buscador = tx.Buscador(claves=c[["comercio", "id_producto_comercio"]].reset_index(drop=True), bm25=bm25,
                               vectorizador_char=vec_char, matriz_char=m_char.tocsr(), corrector=corrector)
        joblib.dump(buscador, ARCHIVO_BUSCADOR, compress=3)
        aviso(f"Buscador: vocabulario BM25 de {len(bm25.vocabulario)} términos; TF-IDF de caracteres de "
              f"{m_char.shape[1]} n-gramas.")

        # 4. Emparejamiento (sin EAN, INVIMA, SKU ni correspondencia manual como entrada)
        _, m_nombre = matriz_emparejamiento(c)
        cand = tx.candidatos_emparejamiento(at, m_nombre)
        prop = tx.proponer_emparejamientos(at, cand, tx.UMBRAL_EMPAREJAMIENTO)
        revisados = _pares_revisados()
        estado_rev = {}
        for a, b, ok, nota in zip(revisados["clave_a"], revisados["clave_b"], revisados["correcto"],
                                  revisados.get("comentario", [""] * len(revisados))):
            estado_rev[frozenset((a, b))] = ("validada" if int(ok) == 1 else "rechazada", nota)
        # Revisiones hechas en la aplicación (se conservan al reconstruir)
        previas = pd.read_sql("""SELECT comercio_a || '|' || id_producto_a AS a, comercio_b || '|' || id_producto_b AS b,
                                        estado, nota FROM emparejamientos_auto WHERE estado <> 'propuesta'""", con)
        for a, b, est, nota in zip(previas["a"], previas["b"], previas["estado"], previas["nota"]):
            estado_rev.setdefault(frozenset((a, b)), (est, nota))
        claves = c["clave"].to_numpy()
        filas = []
        for i, j, s in zip(prop["i"], prop["j"], prop["similitud"]):
            a, b = sorted((claves[i], claves[j]))
            est, nota = estado_rev.get(frozenset((a, b)), ("propuesta", None))
            filas.append((*a.split("|", 1), *b.split("|", 1), round(float(s), 4), METODO_EMPAREJAMIENTO, est, ahora,
                          ahora if est != "propuesta" else None, nota))
        # Pares revisados a mano que el método no propone se guardan con su estado (no se pierden)
        propuestos = {frozenset((claves[i], claves[j])) for i, j in zip(prop["i"], prop["j"])}
        sim = {frozenset((claves[i], claves[j])): s for i, j, s in zip(cand["i"], cand["j"], cand["similitud"])}
        for par, (est, nota) in estado_rev.items():
            if par not in propuestos and all(k in set(claves) for k in par):
                a, b = sorted(par)
                filas.append((*a.split("|", 1), *b.split("|", 1), round(float(sim.get(par, 0.0)), 4),
                              "revisión manual (no propuesto por el método)", est, ahora, ahora, nota))
        con.execute("DELETE FROM emparejamientos_auto")
        con.executemany("""INSERT INTO emparejamientos_auto (comercio_a, id_producto_a, comercio_b, id_producto_b,
                           puntaje, metodo, estado, fecha_calculo, fecha_revision, nota)
                           VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?)""", filas)
        n_validos = _productos_auto(con, c, at)
        aviso(f"Emparejamiento: {len(prop)} pares propuestos (umbral {tx.UMBRAL_EMPAREJAMIENTO}); "
              f"{n_validos} productos nuevos con emparejamientos validados en los tres comercios.")

        # 5. Temas
        t = temas(c, gaz)
        terminos = tx.terminos_por_grupo(t["X"], t["etiquetas"], t["vectorizador"].get_feature_names_out(), 8)
        usados, nombres = [], {}
        for g in sorted(terminos, key=lambda g: -np.sum(t["etiquetas"] == g)):
            if np.mean(t["etiquetas"] == g) > 0.3:      # grupo residual: nombres sin palabras distintivas
                nombres[g] = "Sin rasgo distintivo en el nombre"
            else:
                nombres[g] = nombrar_tema(terminos[g], usados)
            usados.append(nombres[g])
        pd.DataFrame([{"id_tema": g, "nombre_tema": nombres[g], "terminos": ", ".join(terminos[g]),
                       "n_anuncios": int(np.sum(t["etiquetas"] == g))} for g in sorted(terminos)]) \
            .to_sql("temas", con, if_exists="replace", index=False)
        pd.DataFrame({"comercio": c["comercio"], "id_producto_comercio": c["id_producto_comercio"],
                      "id_tema": t["etiquetas"].astype(int)}).to_sql("temas_anuncio", con, if_exists="replace", index=False)

        duracion = time.perf_counter() - t0
        meta = {"fecha_calculo": ahora, "n_documentos": int(len(c)), "n_excluidos": int(len(datos["excluidos"])),
                "observaciones_max_id": int(con.execute("SELECT MAX(id_observacion) FROM observaciones").fetchone()[0] or 0),
                "umbral_emparejamiento": tx.UMBRAL_EMPAREJAMIENTO, "n_temas": N_TEMAS,
                "segundos_reconstruccion": round(duracion, 1)}
        pd.DataFrame({"clave": list(meta), "valor": [json.dumps(v) for v in meta.values()]}) \
            .to_sql("objetos_texto", con, if_exists="replace", index=False)
        con.commit()
    aviso(f"Objetos reconstruidos en {duracion:.1f} s.")
    return meta


def _productos_auto(con, c: pd.DataFrame, at: pd.DataFrame) -> int:
    """Productos nuevos para la canasta: grupos con emparejamientos validados en los tres comercios."""
    val = pd.read_sql("""SELECT comercio_a || '|' || id_producto_a AS a, comercio_b || '|' || id_producto_b AS b
                         FROM emparejamientos_auto WHERE estado = 'validada'""", con)
    con.execute("DELETE FROM productos_auto_anuncios")
    con.execute("DELETE FROM productos_auto")
    comercios = set(c["comercio"])
    info = at.assign(clave=c["clave"].to_numpy(), nombre=c["nombre_original"].to_numpy(),
                     comparable=c["id_producto_comun"].notna().to_numpy()).set_index("clave")
    n = 0
    for grupo in tx.grupos_de_pares(zip(val["a"], val["b"])):
        por_comercio = {k.split("|")[0] for k in grupo}
        if por_comercio != comercios or len(grupo) != len(comercios) or info.loc[list(grupo), "comparable"].all():
            continue
        filas = info.loc[sorted(grupo)]
        ref = filas.iloc[0]
        n += 1
        id_auto = f"AUTO_{n:03d}"
        legibles = [n for n in filas["nombre"] if not n.isupper()] or list(filas["nombre"])
        nombre = min(legibles, key=len)      # nombre más corto que no esté escrito todo en mayúsculas
        con.execute("""INSERT INTO productos_auto VALUES (?, ?, ?, ?, ?, ?, ?)""",
                    (id_auto, nombre, ref["marca"], ref["presentacion"], ref["contenido_total"],
                     ref["contenido_unidad"], len(grupo)))
        con.executemany("INSERT INTO productos_auto_anuncios VALUES (?, ?, ?)",
                        [(id_auto, *k.split("|", 1)) for k in sorted(grupo)])
    return n


def cargar_buscador(archivo: Path = ARCHIVO_BUSCADOR) -> Optional[tx.Buscador]:
    return joblib.load(archivo) if Path(archivo).exists() else None


if __name__ == "__main__":
    argparse.ArgumentParser(description=__doc__, formatter_class=argparse.RawDescriptionHelpFormatter).parse_args()
    reconstruir()
