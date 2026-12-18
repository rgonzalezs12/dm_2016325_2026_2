"""Temas: grupos de anuncios que salen de K-means sobre TF-IDF, con su
composición por comercio, su precio típico y la comparación con las
subcategorías que usa cada tienda."""

import pandas as pd
import plotly.express as px
import streamlit as st

import ui

st.title("Temas de los anuncios")
ui.aviso_fecha()
filtros = st.session_state["filtros"]

if not ui.db.tablas_de_texto_listas():
    st.error("La base no tiene la tabla de temas. Ejecute `python construir_indices.py`.")
    st.stop()

terminos = ui.temas_terminos()
detalle = ui.detalle_anuncios(filtros["recoleccion_id"])
detalle = detalle[detalle["comercio"].isin(filtros["comercios"])].assign(
    comercio=lambda d: d["comercio"].map(lambda c: ui.NOMBRES.get(c, c)))

st.write("Los temas se forman con K-means sobre los vectores TF-IDF de los anuncios, sin mirar las "
         "subcategorías de las tiendas. Cada tema se describe con los términos de más peso en su centro.")
st.dataframe(terminos, hide_index=True, width="stretch",
             column_order=["nombre_tema", "anuncios", "terminos"],
             column_config={"nombre_tema": "Tema", "anuncios": "Anuncios", "terminos": "Términos principales"})

st.subheader("Composición por comercio")
conteo = detalle.groupby(["nombre_tema", "comercio"], as_index=False).size()
fig = px.bar(conteo, x="size", y="nombre_tema", color="comercio", orientation="h",
             color_discrete_map=ui.COLORES_VISIBLES,
             labels={"size": "Anuncios", "nombre_tema": "Tema", "comercio": "Comercio"})
st.plotly_chart(ui.estilo(fig), width="stretch")

st.subheader("Precio típico por unidad")
unidad = st.radio("Unidad", ["unidad", "mL"], horizontal=True, key="t_unidad")
precios = detalle[(detalle["unidad"] == unidad) & detalle["precio_unitario"].notna()]
if not ui.sin_datos(precios, "No hay precios por unidad de esa unidad con los filtros elegidos."):
    fig = px.box(precios, x="precio_unitario", y="nombre_tema", color="comercio", points="all",
                 color_discrete_map=ui.COLORES_VISIBLES, hover_data=["nombre"],
                 labels={"precio_unitario": f"Precio por {unidad} (COP)", "nombre_tema": "Tema",
                         "comercio": "Comercio"})
    st.plotly_chart(ui.estilo(fig), width="stretch")
    mediana = precios.pivot_table(index="nombre_tema", columns="comercio", values="precio_unitario",
                                  aggfunc="median")
    st.caption(f"Mediana del precio por {unidad} (COP)")
    st.dataframe(ui.formato_tabla(mediana.reset_index()), hide_index=True, width="stretch", placeholder="",
                 column_config={"nombre_tema": "Tema"})

st.subheader("Temas frente a las subcategorías de cada tienda")
cruce = pd.crosstab([detalle["comercio"], detalle["subcategoria"].str.strip("/").str.split("/").str[-1]],
                    detalle["nombre_tema"])
cruce.index.names = ["Comercio", "Subcategoría de la tienda"]
st.dataframe(cruce, width="stretch")

st.subheader("Anuncios de un tema")
tema = st.selectbox("Tema", terminos["nombre_tema"], key="t_tema")
st.dataframe(detalle[detalle["nombre_tema"] == tema], hide_index=True, width="stretch", placeholder="",
             column_order=["comercio", "nombre", "marca", "tipo", "precio", "precio_unitario", "unidad", "url"],
             column_config={"comercio": "Comercio", "nombre": "Nombre", "marca": "Marca", "tipo": "Tipo",
                            "precio": "Precio (COP)", "precio_unitario": "Precio por unidad (COP)",
                            "unidad": "Unidad", "url": st.column_config.LinkColumn("Anuncio", display_text="abrir")})
