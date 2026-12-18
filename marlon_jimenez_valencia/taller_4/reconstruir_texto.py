"""
reconstruir_texto.py — Reconstruye con un solo comando todo el procesamiento de texto del
Taller 4 a partir de la base del Taller 2:

    python reconstruir_texto.py

Pasos:
  1. Lee el corpus (cada anuncio con su última observación) de comparador_precios.sqlite.
  2. Arma el gazetteer de marcas y extrae los atributos con reglas.
  3. Construye las representaciones del buscador (TF-IDF de palabras y BM25) y las guarda en
     objetos/ (matrices dispersas .npz y vectorizadores .joblib).
  4. Empareja anuncios entre comercios (n-gramas de caracteres + reglas) y arma los grupos.
  5. Agrupa los anuncios en temas (LSA + K-means, k elegido con la silueta).
  6. Escribe las tablas nuevas (esquema_texto.sql). Nunca toca las tablas de los talleres 1 y 2.

La página "Actualizar precios" de la aplicación llama a reconstruir() después de cada
actualización, así el buscador, los equivalentes y los temas quedan al día.
"""
from __future__ import annotations

import argparse
import json
import sqlite3
import time
from datetime import datetime, timedelta, timezone
from pathlib import Path

import joblib
import numpy as np
import pandas as pd
from scipy import sparse

import texto

BASE_DIR = Path(__file__).resolve().parent
DB_PATH = BASE_DIR / "comparador_precios.sqlite"
ESQUEMA_TEXTO = BASE_DIR / "esquema_texto.sql"
PARES_REVISADOS = BASE_DIR / "evaluacion" / "pares_revisados.csv"
TABLAS = ["documentos_texto", "gazetteer_marcas", "atributos_texto", "emparejamientos_auto",
          "grupos_auto", "temas_anuncios", "temas"]
COLOMBIA = timezone(timedelta(hours=-5))
CONSULTAS_DE_PRUEBA = ["amoxicilina 500", "acetaminofen", "albendazol suspension",
                       "fluconazol 150 mg", "antibiotico para niños"]


def ahora() -> str:
    return datetime.now(COLOMBIA).isoformat(timespec="seconds")


def revision_manual(ruta: Path = PARES_REVISADOS) -> dict[tuple[str, str], str]:
    """Pares revisados a mano: {(a, b): 'si' | 'no'} (las filas sin decisión se ignoran)."""
    if not ruta.exists():
        return {}
    r = pd.read_csv(ruta, dtype=str).fillna("")
    r = r[r["mismo_producto"].str.strip().str.lower().isin(["si", "sí", "no"])]
    return {(a, b): ("no" if m.strip().lower() == "no" else "si")
            for a, b, m in zip(r["id_anuncio_a"], r["id_anuncio_b"], r["mismo_producto"])}


def estado_de_los_pares(pares: pd.DataFrame, corpus: pd.DataFrame, revisados: dict) -> pd.DataFrame:
    """
    Estado de cada par propuesto. DECISIÓN: 'validada' si la revisión manual dice que es el
    mismo producto o, si no se revisó, si los dos anuncios tienen el mismo EAN válido;
    'rechazada' si la revisión manual dice que no; 'propuesta' en los demás casos. El EAN solo
    se usa aquí, para validar lo que el método ya propuso: nunca para proponer un par.
    """
    ean = dict(zip(corpus["id_anuncio"], corpus["ean"].where(corpus["ean_valido"] == 1)))
    estados, fuentes = [], []
    for a, b in zip(pares["id_anuncio_a"], pares["id_anuncio_b"]):
        decision = revisados.get((a, b))
        if decision == "si":
            estados.append("validada"); fuentes.append("revisión manual")
        elif decision == "no":
            estados.append("rechazada"); fuentes.append("revisión manual")
        elif ean.get(a) and ean.get(a) == ean.get(b):
            estados.append("validada"); fuentes.append("EAN coincide")
        else:
            estados.append("propuesta"); fuentes.append(None)
    return pares.assign(estado=estados, fuente_estado=fuentes)


def descripcion_grupo(fila: dict) -> str:
    """Nombre legible de un grupo: marca, concentración, forma y contenido."""
    partes = [str(fila.get("marca") or "").title(), fila.get("concentracion"),
              str(fila.get("forma") or "").lower() if isinstance(fila.get("forma"), str) else ""]
    if fila.get("contenido_total") is not None and not pd.isna(fila.get("contenido_total")):
        partes.append(f"x {texto._numero_corto(float(fila['contenido_total']))} {fila.get('unidad')}")
    principio = str(fila.get("principio_activo") or "").lower()
    return f"{principio} · " + " ".join(p for p in partes if isinstance(p, str) and p)


def armar_grupos(pares: pd.DataFrame, atributos: pd.DataFrame, corpus: pd.DataFrame) -> pd.DataFrame:
    """Grupos con los pares no rechazados; validado = todos sus pares validados y 3 comercios."""
    vigentes = pares[pares["estado"] != "rechazada"]
    grupos = texto.grupos_de_pares(vigentes, atributos)
    if grupos.empty:
        return pd.DataFrame(columns=["id_grupo", "id_anuncio", "id_comercio", "sku_comercio",
                                     "n_comercios", "consistente", "validado", "es_comparable",
                                     "descripcion"])
    miembros = dict(zip(grupos["id_anuncio"], grupos["id_grupo"]))
    vigentes = vigentes.assign(grupo=vigentes["id_anuncio_a"].map(miembros))
    todos_validados = vigentes.groupby("grupo")["estado"].agg(lambda s: (s == "validada").all())
    grupos["validado"] = (grupos["id_grupo"].map(todos_validados).fillna(False)
                          & grupos["consistente"] & (grupos["comercios"] == 3)).astype(int)
    # es_comparable solo evita repetir en la canasta un producto que ya está como P01-P10
    comparable = corpus.set_index("id_anuncio")["id_producto"].notna()
    grupos["es_comparable"] = grupos.groupby("id_grupo")["id_anuncio"].transform(
        lambda s: int(comparable.reindex(s).fillna(False).any()))
    attr = atributos.set_index("id_anuncio")
    desc = {g: descripcion_grupo(attr.loc[s.iloc[0]].to_dict())
            for g, s in grupos.groupby("id_grupo")["id_anuncio"]}
    grupos["descripcion"] = grupos["id_grupo"].map(desc)
    grupos["sku_comercio"] = grupos["id_anuncio"].str.split(":", n=1).str[1]
    grupos["consistente"] = grupos["consistente"].astype(int)
    return grupos.rename(columns={"comercios": "n_comercios"})[
        ["id_grupo", "id_anuncio", "id_comercio", "sku_comercio", "n_comercios", "consistente",
         "validado", "es_comparable", "descripcion"]]


def reconstruir(db_path: Path | str = DB_PATH, carpeta: Path | str = texto.CARPETA_OBJETOS,
                k_temas: int | None = None, verbose: bool = True) -> dict:
    """Corre todo el procesamiento y devuelve un resumen (también queda en objetos/manifiesto.json)."""
    tiempos, t0 = {}, time.perf_counter()

    def marca(paso):
        nonlocal t0
        tiempos[paso] = round(time.perf_counter() - t0, 3)
        if verbose:
            print(f"  {paso}: {tiempos[paso]} s")
        t0 = time.perf_counter()

    carpeta = Path(carpeta)
    con = sqlite3.connect(db_path)
    try:
        corpus = texto.leer_corpus(con)
        marca("leer corpus")
        gazetteer = texto.construir_gazetteer(corpus)
        atributos = texto.extraer_atributos_corpus(corpus, gazetteer)
        marca("gazetteer y atributos")

        buscador = texto.Buscador.desde_corpus(corpus, atributos, gazetteer)
        buscador.guardar(carpeta)
        marca("TF-IDF, BM25 y vocabulario")

        vec_car, matriz_car = texto.construir_caracteres(corpus["texto_emparejamiento"])
        joblib.dump(vec_car, carpeta / "vectorizador_caracteres.joblib")
        sparse.save_npz(carpeta / "matriz_caracteres.npz", matriz_car)
        candidatos = texto.candidatos_emparejamiento(atributos, matriz_car)
        pares = texto.elegir_pares(candidatos, texto.UMBRAL_EMPAREJAMIENTO)
        pares = estado_de_los_pares(pares, corpus, revision_manual())
        grupos = armar_grupos(pares, atributos, corpus)
        marca("emparejamiento y grupos")

        vec_temas, x_temas, svd, z = texto.construir_temas_base(corpus["documento"],
                                                                texto.palabras_de_marcas(gazetteer))
        etiquetas, modelo, siluetas, k = texto.temas_del_corpus(x_temas, z, k_temas)
        terminos = texto.terminos_por_tema(x_temas, etiquetas, vec_temas)
        nombres = texto.nombrar_temas(etiquetas, atributos, terminos)
        joblib.dump({"vectorizador": vec_temas, "svd": svd, "kmeans": modelo, "siluetas": siluetas},
                    carpeta / "temas.joblib")
        marca("temas (LSA + K-means)")

        fecha = ahora()
        tablas = {
            "documentos_texto": pd.DataFrame({
                "id_anuncio": corpus["id_anuncio"], "id_comercio": corpus["id_comercio"],
                "sku_comercio": corpus["sku_comercio"], "documento": corpus["documento"],
                "documento_normalizado": [texto.normalizar(d) for d in corpus["documento"]],
                "tokens": [" ".join(texto.tokenizar(d)) for d in corpus["documento"]],
                "n_tokens": [len(texto.tokenizar(d)) for d in corpus["documento"]],
                "texto_emparejamiento": corpus["texto_emparejamiento"],
                "descripcion_limpia": corpus["descripcion_limpia"].replace("", None),
                "largo_descripcion": corpus["descripcion_original"].str.len()}),
            "gazetteer_marcas": gazetteer[["variante", "marca", "frecuencia", "similitud"]],
            "atributos_texto": atributos.assign(
                sku_comercio=atributos["id_anuncio"].str.split(":", n=1).str[1], fecha=fecha)[
                ["id_anuncio", "id_comercio", "sku_comercio", "principio_activo",
                 "subcategoria_texto", "marca", "concentracion", "forma", "forma_grupo", "variante",
                 "unidades", "contenido_unitario", "contenido_total", "unidad", "fecha"]],
            "emparejamientos_auto": pares.assign(
                metodo=texto.METODO_EMPAREJAMIENTO, umbral=texto.UMBRAL_EMPAREJAMIENTO, fecha=fecha)[
                ["id_anuncio_a", "id_anuncio_b", "comercio_a", "comercio_b", "puntaje", "metodo",
                 "umbral", "estado", "fuente_estado", "fecha"]],
            "grupos_auto": grupos,
            "temas": pd.DataFrame({"id_tema": list(nombres), "nombre": list(nombres.values()),
                                   "terminos": [", ".join(terminos[t]) for t in nombres],
                                   "n_anuncios": [int((etiquetas == t).sum()) for t in nombres]}),
            "temas_anuncios": pd.DataFrame({"id_anuncio": corpus["id_anuncio"],
                                            "id_tema": etiquetas.astype(int)}),
        }
        # Todo en una transacción: o se escriben todas las tablas o ninguna
        con.executescript(ESQUEMA_TEXTO.read_text(encoding="utf-8"))
        with con:
            for nombre in TABLAS:
                con.execute(f"DELETE FROM {nombre}")
            for nombre in reversed(TABLAS):
                tabla = tablas[nombre]
                columnas = ", ".join(tabla.columns)
                marcas = ", ".join("?" * len(tabla.columns))
                filas = [tuple(None if (isinstance(v, float) and np.isnan(v)) or v is pd.NA else
                               (v.item() if hasattr(v, "item") else v) for v in fila)
                         for fila in tabla.itertuples(index=False)]
                con.executemany(f"INSERT INTO {nombre} ({columnas}) VALUES ({marcas})", filas)
        marca("tablas nuevas en la base")
    finally:
        con.close()

    # Tiempo de respuesta del buscador ya cargado desde objetos/
    b = texto.Buscador(carpeta)
    respuesta = {}
    for estrategia in texto.ESTRATEGIAS:
        inicio = time.perf_counter()
        for consulta in CONSULTAS_DE_PRUEBA:
            b.buscar(consulta, estrategia, k=10)
        respuesta[estrategia] = round(1000 * (time.perf_counter() - inicio) / len(CONSULTAS_DE_PRUEBA), 1)

    resumen = {
        "fecha": ahora(),
        "anuncios": len(corpus),
        "vocabulario_terminos": len(b.tfidf.vocabulary_),
        "matriz_tfidf": {"forma": list(b.matriz_tfidf.shape), "no_ceros": int(b.matriz_tfidf.nnz),
                         "densidad": round(b.matriz_tfidf.nnz / np.prod(b.matriz_tfidf.shape), 5)},
        "matriz_caracteres": {"forma": list(matriz_car.shape), "no_ceros": int(matriz_car.nnz)},
        "marcas_gazetteer": int(gazetteer["marca"].nunique()),
        "pares_propuestos": len(pares),
        "pares_por_estado": pares["estado"].value_counts().to_dict(),
        "grupos": int(grupos["id_grupo"].nunique()) if len(grupos) else 0,
        "grupos_3_comercios": int(grupos.loc[grupos["n_comercios"] == 3, "id_grupo"].nunique()) if len(grupos) else 0,
        "grupos_validados_canasta": int(grupos.loc[(grupos["validado"] == 1) & (grupos["es_comparable"] == 0),
                                                   "id_grupo"].nunique()) if len(grupos) else 0,
        "k_temas": k,
        "tiempos_construccion_s": tiempos,
        "tiempo_consulta_ms": respuesta,
        "archivos_kb": {f.name: round(f.stat().st_size / 1024, 1) for f in sorted(carpeta.iterdir())
                        if f.name != "manifiesto.json"},
    }
    (carpeta / "manifiesto.json").write_text(json.dumps(resumen, ensure_ascii=False, indent=2),
                                             encoding="utf-8")
    return resumen


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__.split("\n\n")[0])
    parser.add_argument("--db", default=str(DB_PATH), help="base SQLite (por defecto la del taller)")
    parser.add_argument("--k-temas", type=int, default=None, help="número de temas (por defecto, el de mayor silueta)")
    args = parser.parse_args()
    inicio = time.perf_counter()
    print("Reconstruyendo el procesamiento de texto...")
    r = reconstruir(args.db, k_temas=args.k_temas)
    print(json.dumps({c: r[c] for c in ["anuncios", "vocabulario_terminos", "pares_propuestos",
                                         "pares_por_estado", "grupos", "grupos_3_comercios",
                                         "grupos_validados_canasta", "k_temas", "tiempo_consulta_ms"]},
                     ensure_ascii=False, indent=2))
    print(f"Listo en {time.perf_counter() - inicio:.1f} s")
