import pandas as pd
import plotly.express as px
import streamlit as st

import componentes as ui
import datos_cache as dc

st.title("Temas de la categoría")
st.caption("Grupos de anuncios formados por la similitud de su texto (K-means sobre LSA de los nombres, sin marcas, "
           "tamaños ni envases), sin usar las categorías de los sitios.")

if not dc.estado_texto().get("disponible"):
    st.error("Los temas no se han calculado. Ejecute `python reconstruir_objetos.py`.")
    st.stop()

anuncios = dc.anuncios_texto()
f = st.session_state.get("filtros")
if f is not None:
    anuncios = anuncios.merge(dc.claves_filtradas(f), on=["comercio", "id_producto_comercio"])
if anuncios.empty:
    ui.sin_datos()
    st.stop()

comp = (anuncios.groupby(["nombre_tema", "comercio"]).size().rename("anuncios").reset_index())
orden = anuncios["nombre_tema"].value_counts().index.tolist()
fig = px.bar(comp, y="nombre_tema", x="anuncios", color="comercio", orientation="h",
             color_discrete_map=ui.COLORES_COMERCIO, category_orders={"nombre_tema": orden, "comercio": ui.ORDEN_COMERCIOS},
             labels={"nombre_tema": "Tema", "anuncios": "Anuncios", "comercio": "Comercio"})
st.plotly_chart(ui.estilo_figura(fig, "Composición de cada tema por comercio", "Número de anuncios · haga clic en "
                                 "la leyenda para ocultar un comercio", alto=460), width="stretch")

precios = (anuncios.groupby(["nombre_tema", "comercio"])["precio_actual"].median().rename("mediana").reset_index())
fig2 = px.scatter(precios, x="mediana", y="nombre_tema", color="comercio", size_max=12,
                  color_discrete_map=ui.COLORES_COMERCIO, category_orders={"nombre_tema": orden, "comercio": ui.ORDEN_COMERCIOS},
                  labels={"mediana": "Precio mediano (COP)", "nombre_tema": "Tema", "comercio": "Comercio"})
fig2.update_traces(marker={"size": 12})
fig2.update_xaxes(tickprefix="$ ")
st.plotly_chart(ui.estilo_figura(fig2, "Precio típico de cada tema por comercio", "Mediana del último precio observado (COP)",
                                 alto=460), width="stretch")

tema = st.selectbox("Ver los anuncios de un tema", orden)
sel = anuncios[anuncios["nombre_tema"] == tema]
st.caption(f"{len(sel)} anuncios · categoría propia de cada comercio en la última columna.")
st.dataframe(ui.formato_tabla(sel[["comercio", "nombre_original", "marca", "presentacion", "precio_actual",
                                   "categoria_comercio", "url"]], cop_cols=["precio_actual"]),
             hide_index=True, width="stretch",
             column_config={"comercio": "Comercio", "nombre_original": st.column_config.TextColumn("Anuncio", width="large"),
                            "marca": "Marca", "presentacion": "Presentación", "precio_actual": "Último precio (COP)",
                            "categoria_comercio": "Categoría del comercio",
                            "url": st.column_config.LinkColumn("Enlace", display_text="Ver anuncio")})
ui.nota_fecha_datos()
