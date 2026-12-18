"""Un solo comando: reconstruye índices y tablas nuevas."""
import os, sqlite3, joblib, pandas as pd, texto as T
from sklearn.decomposition import NMF
from sklearn.metrics import silhouette_score
d = T.cargar()
con = sqlite3.connect("comparador_precios.sqlite")
d[["anuncio_id","marca","contenido","unidad","paquetes","variante"]].to_sql("atributos_texto", con, if_exists="replace", index=False)
P = T.emparejar(d).assign(metodo="char_tfidf+reglas", estado="propuesta")
for archivo in ["pares_revisados.csv", "pares_canasta.csv"]:  # 1 correcto, 0 incorrecto, vacío sin revisar
    if not os.path.exists(archivo): continue
    for r in pd.read_csv(archivo).dropna(subset=["correcto"]).itertuples():
        P.loc[(P.anuncio_a == r.anuncio_a) & (P.anuncio_b == r.anuncio_b), "estado"] = "validada" if r.correcto == 1 else "rechazada"
P.to_sql("emparejamientos_auto", con, if_exists="replace", index=False)
con.close()
joblib.dump(T.Buscador(d), "buscador.joblib", compress=3)

# Temas: NMF; k elegido por silueta coseno
b = T.Buscador(d)
res = []
for k in range(6, 15):
    m = NMF(k, init="nndsvd", max_iter=500)
    W = m.fit_transform(b.X)
    res.append((silhouette_score(b.X, W.argmax(1), metric="cosine"), k, W, m.components_))
_, k, W, H = max(res, key=lambda r: r[0])
voc = b.tfidf.get_feature_names_out()
nombres = [", ".join(voc[h.argsort()[::-1][:3]]) for h in H]
con = sqlite3.connect("comparador_precios.sqlite")
d.assign(tema=[nombres[i] for i in W.argmax(1)])[["anuncio_id", "tema"]].to_sql("temas", con, if_exists="replace", index=False)
pd.DataFrame([(k, s) for s, k, *_ in res], columns=["k", "silueta"]).to_sql("temas_seleccion", con, if_exists="replace", index=False)
con.close()
