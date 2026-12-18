"""paginas/temas.py - Agrupación de la categoría por temas (NMF) y comparación con las categorías de los sitios."""

import pandas as pd
import plotly.express as px
import streamlit as st

import db

DB = db.DB_PATH

st.title("Temas de la categoría")
st.caption("Grupos descubiertos con NMF sobre el TF-IDF de los nombres de los anuncios, sin usar las categorías "
           "de los sitios. Cada anuncio pertenece al tema de mayor peso. Los temas también se pueden usar como "
           "filtro en el Buscador.")

temas, comp = db.obtener_temas(DB)
if temas.empty:
    st.info("Aún no hay temas. Ejecuta `python construir_objetos.py`.")
    st.stop()

colores = dict(zip(sorted(comp["comercio"].dropna().unique()), px.colors.qualitative.Set2))
c1, c2 = st.columns(2)
with c1:
    st.subheader("Composición por comercio")
    n = comp.groupby(["tema", "comercio"]).size().reset_index(name="anuncios")
    modo = st.radio("Escala", ["Anuncios", "% dentro del comercio"], horizontal=True)
    if modo != "Anuncios":
        n["anuncios"] = 100 * n["anuncios"] / n.groupby("comercio")["anuncios"].transform("sum")
    fig = px.bar(n, y="tema", x="anuncios", color="comercio", orientation="h", color_discrete_map=colores,
                 labels={"anuncios": "Anuncios" if modo == "Anuncios" else "% de los anuncios del comercio", "tema": ""})
    fig.update_layout(height=480, yaxis={"categoryorder": "total ascending"})
    st.plotly_chart(fig, use_container_width=True)
with c2:
    st.subheader("Precio típico por tema y comercio")
    med = comp.dropna(subset=["precio"]).groupby(["tema", "comercio"])["precio"].median().reset_index(name="mediana")
    fig = px.scatter(med, x="mediana", y="tema", color="comercio", color_discrete_map=colores, log_x=True,
                     labels={"mediana": "Precio mediano (COP, escala log)", "tema": ""})
    fig.update_traces(marker={"size": 12})
    fig.update_layout(height=480)
    st.plotly_chart(fig, use_container_width=True)
    st.caption("Mediana del último precio observado; los anuncios agotados sin precio no entran.")

st.subheader("Términos representativos")
st.dataframe(temas.rename(columns={"tema_id": "Tema", "nombre": "Nombre", "terminos": "Términos (raíces)",
                                   "npmi": "Coherencia NPMI"}), hide_index=True, use_container_width=True,
             column_config={"Coherencia NPMI": st.column_config.NumberColumn(format="%.3f")})

st.subheader("Temas frente a categorías de los sitios")
cruce = db.obtener_temas_vs_categorias(DB)
com = st.selectbox("Comercio", sorted(cruce["comercio"].unique()))
tab = pd.crosstab(cruce.loc[cruce["comercio"] == com, "tema"], cruce.loc[cruce["comercio"] == com, "categoria_sitio"])
st.dataframe(tab, use_container_width=True)
st.caption("Filas: temas encontrados; columnas: categoría con la que el comercio publica el anuncio.")
