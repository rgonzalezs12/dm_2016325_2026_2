"""Crea hojas de revisión manual (no sobrescribe las ya creadas)."""
import os, sqlite3, pandas as pd, texto as T
d = T.cargar(); b = T.Buscador(d)
def guardar(x, f):
    if not os.path.exists(f): x.to_csv(f, index=False)
Q = ["pañitos humedos", "champu bebe", "crema antipanalitiz", "shampoo 400 ml", "jabones", "crema johnson avena 400 ml", "protector solar adulto", "pañal etapa 3"]
guardar(pd.DataFrame([(q, m, i, r.anuncio_id, r.nombre_original, "") for q in Q for m in ("bm25", "tfidf")
    for i, r in enumerate(b.buscar(b.corregir(q), m, 5).itertuples(), 1)],
    columns=["consulta", "estrategia", "posición".replace("ó","o"), "anuncio_id", "nombre", "relevante"]), "evaluacion_consultas.csv")
P = pd.read_sql("select * from emparejamientos_auto", sqlite3.connect("comparador_precios.sqlite"))
n = d.set_index("anuncio_id").nombre_original
P = P.sort_values("puntaje"); P = pd.concat([P.head(15), P.tail(15), P.iloc[15:-15].sample(15, random_state=1)])
guardar(P[["anuncio_a", "anuncio_b", "puntaje"]].assign(nombre_a=n[P.anuncio_a].values, nombre_b=n[P.anuncio_b].values, correcto=""), "pares_revisados.csv")
a = pd.concat([d[d.comparable == 1], d[d.comparable != 1].sample(30, random_state=1)])
guardar(a[["anuncio_id", "nombre_original", "marca", "contenido", "unidad", "paquetes", "variante"]].assign(marca_ok="", contenido_ok="", paquetes_ok="", variante_ok=""), "atributos_revisar.csv")
