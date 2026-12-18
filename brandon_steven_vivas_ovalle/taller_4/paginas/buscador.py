import sqlite3, joblib, pandas as pd, streamlit as st, texto as T, servicios as sv

@st.cache_resource
def cargar():
    return joblib.load("buscador.joblib")

b = cargar()
C = {1: "Éxito", 2: "Jumbo", 3: "Olímpica"}
st.title("Buscador")
q = st.text_input("¿Qué buscas?")
metodo = st.radio("Estrategia", ["bm25", "tfidf", "lado a lado"], horizontal=True)
k = st.selectbox("Resultados", [5, 10, 20])
if q:
    c = b.corregir(q)
    if c != T.tokens(q) and not st.checkbox("Buscar el texto original"):
        st.info(f"Se buscó: {c}")
        q = c
    visibles = sv.consultar("tabla_productos", sv.filtros_actuales(), "nombre", False)
    metodos = ["bm25", "tfidf"] if metodo == "lado a lado" else [metodo]
    for col, m in zip(st.columns(len(metodos)), metodos):
        r = b.buscar(q, m, len(b.d))
        r = r[r.url.isin(visibles.get("url", []))].head(k)
        col.subheader(m)
        if r.empty:
            col.warning("Ningún anuncio es relevante.")
            continue
        col.dataframe(r.assign(posicion=range(1, len(r) + 1), comercio=r.comercio_id.map(C))[
            ["posicion", "puntaje", "comercio", "nombre_original", "marca", "contenido", "unidad", "precio", "fecha_consulta", "precio_unitario", "url"]],
            hide_index=True, column_config={"url": st.column_config.LinkColumn("enlace")})
        for u, g in r.dropna(subset=["precio_unitario"]).groupby("unidad"):
            x = g.loc[g.precio_unitario.idxmin()]
            col.success(f"Menor precio por {u}: {x.nombre_original} (COP {x.precio_unitario:,.0f})")
else:
    st.caption("Escribe una consulta.")

con = sqlite3.connect("comparador_precios.sqlite")
P = pd.read_sql("select * from emparejamientos_auto", con)
temas = pd.read_sql("select * from temas", con)
con.close()
d = b.d.set_index("anuncio_id")
st.header("Equivalentes en otros comercios")
ids = sorted(set(P.anuncio_a) | set(P.anuncio_b), key=lambda i: d.nombre_original[i])
a = st.selectbox("Anuncio", ids, format_func=lambda i: f"{d.nombre_original[i]} · {C[d.comercio_id[i]]}")
eq = P[(P.anuncio_a == a) | (P.anuncio_b == a)]
o = eq.anuncio_b.where(eq.anuncio_a == a, eq.anuncio_a)
st.dataframe(d.loc[o, ["nombre_original", "precio", "precio_unitario"]].assign(
    comercio=d.comercio_id[o].map(C), puntaje=eq.puntaje.values, estado=eq.estado.values), hide_index=True)
st.header("Temas")
t = temas.merge(b.d, on="anuncio_id").assign(comercio=lambda x: x.comercio_id.map(C))
st.bar_chart(pd.crosstab(t.tema, t.comercio), horizontal=True)
st.dataframe(t.groupby("tema").precio.median().rename("precio mediano"))
tema = st.selectbox("Ver anuncios del tema", sorted(t.tema.unique()))
st.dataframe(t[t.tema == tema][["comercio", "nombre_original", "precio"]], hide_index=True)
