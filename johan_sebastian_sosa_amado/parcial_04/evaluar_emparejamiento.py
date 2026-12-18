"""
Evaluación del emparejamiento automático.

1. Precisión, recall y F1 según el umbral de coseno, frente a los pares de
   referencia (revision/pares_referencia.csv: los 13 comparables en los tres
   comercios y los pares con el mismo EAN, revisados a mano). Se cuentan los
   pares entre anuncios que están en la referencia: un par propuesto entre
   ellos que no es de la referencia cuenta como error.
2. Revisión a mano de pares propuestos fuera de la referencia
   (revision/pares_revisados.csv). La primera vez se crea con 30 pares
   repartidos en todo el rango de coseno y la columna mismo_producto vacía.
   Los propuestos que no entraron en esa muestra se revisaron después
   (revision/pares_propuestos_revisados.csv).
3. Productos que quedan en los tres comercios y en dos.

    python evaluar_emparejamiento.py
    python evaluar_emparejamiento.py --propuestos   (además crea la planilla de
        los pares propuestos que aún no se revisaron a mano)

Escribe revision/curva_emparejamiento.csv. El EAN solo se lee aquí, para la
referencia; el emparejamiento (texto.py) no lo usa.
"""

import sqlite3
import sys
from contextlib import closing
from pathlib import Path

import pandas as pd

import construir_indices
import texto
from db import RUTA_BASE
from preparar_referencias import ean_de_fabricante

CARPETA_REVISION = Path(__file__).resolve().parent / "revision"
ARCHIVO_REVISADOS = CARPETA_REVISION / "pares_revisados.csv"
ARCHIVO_PROPUESTOS_REVISADOS = CARPETA_REVISION / "pares_propuestos_revisados.csv"
UMBRALES = [0.0, 0.05, 0.1, 0.15, 0.2, 0.25, 0.3, 0.35, 0.4, 0.5, 0.6, 0.7, 0.8, 0.9]
PARES_A_REVISAR = 30


def leer_referencia():
    ref = pd.read_csv(CARPETA_REVISION / "pares_referencia.csv", sep=";", encoding="utf-8-sig", dtype=str)
    ref = ref[ref["mismo_producto"].str.strip().str.lower() == "si"]
    positivos = {texto.clave_par(a, b) for a, b in zip(ref["anuncio_a"], ref["anuncio_b"])}
    anuncios = set(ref["anuncio_a"].astype(int)) | set(ref["anuncio_b"].astype(int))
    return positivos, anuncios


def curva(candidatos, positivos, anuncios):
    dentro = candidatos[candidatos["anuncio_a"].isin(anuncios) & candidatos["anuncio_b"].isin(anuncios)]
    es_positivo = [texto.clave_par(a, b) in positivos for a, b in zip(dentro["anuncio_a"], dentro["anuncio_b"])]
    dentro = dentro.assign(positivo=es_positivo)
    filas = []
    for umbral in UMBRALES:
        propuestos = texto.proponer_pares(dentro, umbral)
        aciertos = int(propuestos["positivo"].sum())
        precision = aciertos / len(propuestos) if len(propuestos) else float("nan")
        recall = aciertos / len(positivos)
        f1 = 2 * precision * recall / (precision + recall) if aciertos else 0.0
        filas.append({"umbral": umbral, "propuestos_en_referencia": len(propuestos), "aciertos": aciertos,
                      "precision": round(precision, 3), "recall": round(recall, 3), "f1": round(f1, 3),
                      "propuestos_en_toda_la_categoria": len(texto.proponer_pares(candidatos, umbral))})
    return pd.DataFrame(filas)


def no_encontrados(candidatos, positivos):
    """Pares de la referencia que las reglas rechazan, con el motivo."""
    clave = [texto.clave_par(a, b) for a, b in zip(candidatos["anuncio_a"], candidatos["anuncio_b"])]
    marcados = candidatos.assign(clave=clave)
    return marcados[marcados["clave"].isin(positivos) & ~marcados["cumple_reglas"]][
        ["anuncio_a", "comercio_a", "anuncio_b", "comercio_b", "coseno", "motivo_rechazo"]]


def crear_revision(candidatos, positivos, corpus, con):
    """30 pares que cumplen las reglas, fuera de la referencia, repartidos por coseno."""
    clave = [texto.clave_par(a, b) for a, b in zip(candidatos["anuncio_a"], candidatos["anuncio_b"])]
    fuera = candidatos.assign(clave=clave)
    fuera = fuera[fuera["cumple_reglas"] & ~fuera["clave"].isin(positivos)].sort_values(
        "coseno", ascending=False).reset_index(drop=True)
    paso = max(1, len(fuera) / PARES_A_REVISAR)
    elegidos = fuera.iloc[sorted({int(i * paso) for i in range(min(PARES_A_REVISAR, len(fuera)))})]
    datos = corpus.set_index("anuncio_id")
    url = pd.read_sql_query("SELECT anuncio_id, url FROM anuncios", con).set_index("anuncio_id")["url"]
    tabla = pd.DataFrame({
        "anuncio_a": elegidos["anuncio_a"], "comercio_a": elegidos["comercio_a"],
        "nombre_a": elegidos["anuncio_a"].map(datos["nombre_texto"]),
        "presentacion_a": elegidos["anuncio_a"].map(datos["presentacion_texto"]),
        "url_a": elegidos["anuncio_a"].map(url),
        "anuncio_b": elegidos["anuncio_b"], "comercio_b": elegidos["comercio_b"],
        "nombre_b": elegidos["anuncio_b"].map(datos["nombre_texto"]),
        "presentacion_b": elegidos["anuncio_b"].map(datos["presentacion_texto"]),
        "url_b": elegidos["anuncio_b"].map(url),
        "coseno": elegidos["coseno"], "mismo_producto": None, "observacion": None})
    tabla.to_csv(ARCHIVO_REVISADOS, index=False, sep=";", encoding="utf-8-sig")
    return len(fuera), tabla


def crear_revision_propuestos(emparejamientos, corpus, con, archivo):
    """Planilla con los pares propuestos (estado "propuesta") que aún no se revisaron a mano."""
    pendientes = emparejamientos[emparejamientos["estado"] == "propuesta"].sort_values("puntaje", ascending=False)
    datos = corpus.set_index("anuncio_id")
    url = pd.read_sql_query("SELECT anuncio_id, url FROM anuncios", con).set_index("anuncio_id")["url"]
    tabla = pd.DataFrame({
        "anuncio_a": pendientes["anuncio_a"], "comercio_a": pendientes["comercio_a"],
        "nombre_a": pendientes["anuncio_a"].map(datos["nombre_texto"]),
        "presentacion_a": pendientes["anuncio_a"].map(datos["presentacion_texto"]),
        "url_a": pendientes["anuncio_a"].map(url),
        "anuncio_b": pendientes["anuncio_b"], "comercio_b": pendientes["comercio_b"],
        "nombre_b": pendientes["anuncio_b"].map(datos["nombre_texto"]),
        "presentacion_b": pendientes["anuncio_b"].map(datos["presentacion_texto"]),
        "url_b": pendientes["anuncio_b"].map(url),
        "coseno": pendientes["puntaje"].round(4), "mismo_producto": None, "observacion": None})
    tabla.to_csv(archivo, index=False, sep=";", encoding="utf-8-sig")
    return tabla


def leer_todos_revisados():
    """Pares revisados a mano fuera de la referencia: la muestra de 30 y los propuestos que faltaban."""
    tablas = [pd.read_csv(ruta, sep=";", encoding="utf-8-sig")
              for ruta in [ARCHIVO_REVISADOS, ARCHIVO_PROPUESTOS_REVISADOS] if ruta.exists()]
    todos = pd.concat(tablas, ignore_index=True)
    return todos.drop_duplicates(subset=["anuncio_a", "anuncio_b"])


def precision_propuestos(emparejamientos, positivos):
    """Estado de todos los pares propuestos fuera de la referencia (validada, rechazada, propuesta)."""
    clave = [texto.clave_par(a, b) for a, b in zip(emparejamientos["anuncio_a"], emparejamientos["anuncio_b"])]
    fuera = emparejamientos[[k not in positivos for k in clave]]
    return fuera["estado"].value_counts()


def precision_revisados(revisados, umbral=texto.UMBRAL_EMPAREJAMIENTO):
    marcados = revisados[revisados["mismo_producto"].fillna("").astype(str).str.strip() != ""].copy()
    marcados["correcto"] = marcados["mismo_producto"].str.strip().str.lower() == "si"
    marcados["sobre_umbral"] = marcados["coseno"] >= umbral
    return marcados.groupby("sobre_umbral")["correcto"].agg(pares="size", correctos="sum")


def precision_por_umbral(revisados, umbrales=UMBRALES):
    """Precisión de los pares revisados a mano que quedan en cada umbral."""
    marcados = revisados[revisados["mismo_producto"].fillna("").astype(str).str.strip() != ""]
    correcto = marcados["mismo_producto"].str.strip().str.lower() == "si"
    filas = []
    for umbral in umbrales:
        dentro = marcados["coseno"] >= umbral
        if dentro.any():
            filas.append({"umbral": umbral, "pares": int(dentro.sum()), "correctos": int(correcto[dentro].sum()),
                          "precision": round(correcto[dentro].mean(), 3)})
    return pd.DataFrame(filas)


def errores_por_linea(revisados, atributos):
    """Pares revisados según si los dos anuncios dicen la línea o a uno le falta."""
    linea = atributos.set_index("anuncio_id")["linea"]
    marcados = revisados[revisados["mismo_producto"].fillna("").astype(str).str.strip() != ""].copy()
    marcados["correcto"] = marcados["mismo_producto"].str.strip().str.lower() == "si"
    dos = marcados["anuncio_a"].map(linea).notna() & marcados["anuncio_b"].map(linea).notna()
    marcados["linea"] = dos.map({True: "los dos la dicen", False: "a uno le falta"})
    return marcados.groupby("linea")["correcto"].agg(pares="size", correctos="sum").reset_index()


def productos_nuevos(emparejamientos, con, estados=("validada",)):
    """
    Grupos de anuncios equivalentes que no contienen ningún comparable, con el
    número de comercios con anuncio y con precio en alguna recolección.
    """
    grupos = texto.productos_equivalentes(emparejamientos, estados)
    datos = pd.read_sql_query("""
        SELECT a.anuncio_id, a.producto_id, c.nombre AS comercio,
               EXISTS (SELECT 1 FROM v_observaciones AS o
                       WHERE o.anuncio_id = a.anuncio_id AND o.precio IS NOT NULL) AS con_precio
        FROM   anuncios AS a JOIN comercios AS c ON c.comercio_id = a.comercio_id;
    """, con)
    tabla = grupos.merge(datos, on="anuncio_id")
    resumen = tabla.groupby("grupo").agg(
        comparables=("producto_id", lambda s: ", ".join(sorted(s.dropna().unique()))),
        comercios=("comercio", "nunique"),
        comercios_con_precio=("comercio", lambda s: s[tabla.loc[s.index, "con_precio"] == 1].nunique()),
        anuncios=("anuncio_id", "size"))
    return resumen


def desacuerdos_ean(emparejamientos, con, positivos, revisados):
    """Pares propuestos cuyos dos anuncios traen EAN de fabricante y el EAN es distinto."""
    ean = pd.read_sql_query("SELECT anuncio_id, ean FROM anuncios", con).set_index("anuncio_id")["ean"]
    ean = ean.where(ean.apply(ean_de_fabricante))
    pares = emparejamientos.assign(ean_a=emparejamientos["anuncio_a"].map(ean),
                                   ean_b=emparejamientos["anuncio_b"].map(ean))
    pares = pares.dropna(subset=["ean_a", "ean_b"])
    pares = pares[pares["ean_a"] != pares["ean_b"]].copy()
    marcas = {texto.clave_par(a, b): str(m).strip().upper()
              for a, b, m in zip(revisados["anuncio_a"], revisados["anuncio_b"], revisados["mismo_producto"])}
    clave = [texto.clave_par(a, b) for a, b in zip(pares["anuncio_a"], pares["anuncio_b"])]
    pares["revision"] = [
        "referencia (mismo producto)" if k in positivos else
        "revisado: mismo producto" if marcas.get(k) == "SI" else
        "revisado: distinto" if marcas.get(k) == "NO" else "sin revisar" for k in clave]
    return pares


def main():
    with closing(sqlite3.connect(RUTA_BASE)) as con:
        r = construir_indices.construir(con, guardar_buscador=False)
        candidatos, corpus = r["candidatos"], r["corpus"]
        positivos, anuncios = leer_referencia()
        pd.set_option("display.width", 200)

        tabla = curva(candidatos, positivos, anuncios)
        tabla.to_csv(CARPETA_REVISION / "curva_emparejamiento.csv", index=False, sep=";", encoding="utf-8-sig")
        print(f"Pares de referencia: {len(positivos)}; anuncios en la referencia: {len(anuncios)}")
        print(f"Umbral elegido: {texto.UMBRAL_EMPAREJAMIENTO}\n")
        print(tabla.to_string(index=False))
        print("\nPares de la referencia que las reglas rechazan:")
        print(no_encontrados(candidatos, positivos).to_string(index=False))

        if not ARCHIVO_REVISADOS.exists():
            total, revision = crear_revision(candidatos, positivos, corpus, con)
            print(f"\nPares que cumplen las reglas fuera de la referencia: {total}. "
                  f"Creado {ARCHIVO_REVISADOS.name} con {len(revision)} para revisar a mano.")
        else:
            revisados = pd.read_csv(ARCHIVO_REVISADOS, sep=";", encoding="utf-8-sig")
            print(f"\nRevisión a mano de pares fuera de la referencia ({ARCHIVO_REVISADOS.name}):")
            print(precision_revisados(revisados).to_string())
            print("\nPrecisión de los pares revisados según el umbral:")
            print(precision_por_umbral(revisados).to_string(index=False))
            print("\nPares revisados según la línea:")
            print(errores_por_linea(revisados, r["atributos"]).to_string(index=False))

        nuevos = productos_nuevos(r["emparejamientos"], con)
        nuevos = nuevos[nuevos["comparables"] == ""]
        print("\nProductos nuevos (grupos validados sin comparables): en 3 comercios",
              (nuevos["comercios"] == 3).sum(), "| en 2 comercios", (nuevos["comercios"] == 2).sum(),
              "| en 3 comercios con precio en los 3", (nuevos["comercios_con_precio"] == 3).sum())
        if ARCHIVO_REVISADOS.exists():
            estados = precision_propuestos(r["emparejamientos"], positivos)
            print("\nTodos los pares propuestos fuera de la referencia:", estados.to_dict(),
                  "| precisión de los revisados", round(estados.get("validada", 0)
                  / (estados.get("validada", 0) + estados.get("rechazada", 0)), 3))
            dif = desacuerdos_ean(r["emparejamientos"], con, positivos, leer_todos_revisados())
            print(f"\nPares propuestos con EAN de fabricante distinto: {len(dif)}")
            print(dif["revision"].value_counts().to_string())

    if "--propuestos" in sys.argv:
        with closing(sqlite3.connect(RUTA_BASE)) as con:
            tabla = crear_revision_propuestos(r["emparejamientos"], corpus, con,
                                              CARPETA_REVISION / "pares_propuestos_por_revisar.csv")
        print(f"\nCreado pares_propuestos_por_revisar.csv con {len(tabla)} pares propuestos sin revisar.")

    emparejamientos = r["emparejamientos"]
    for estados, titulo in [(("validada",), "con pares validados"),
                            (("validada", "propuesta"), "con pares validados o propuestos")]:
        grupos = texto.productos_equivalentes(emparejamientos, estados)
        por_grupo = grupos.groupby("grupo")["comercios_grupo"].first().value_counts()
        print(f"\nProductos {titulo}: en 3 comercios {por_grupo.get(3, 0)}, en 2 comercios {por_grupo.get(2, 0)}")


if __name__ == "__main__":
    main()
