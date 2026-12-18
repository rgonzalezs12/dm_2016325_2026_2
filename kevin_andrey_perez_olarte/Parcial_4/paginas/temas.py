"""Página Temas: agrupación automática de los anuncios (K-means sobre LSA) y su relación con las categorías de origen."""
import plotly.express as px
import streamlit as st

import cache
import db
import ui

e = ui.cargar_ejecuciones()
f = ui.sidebar_filtros(e)
st.title("🧩 Temas de los anuncios")
ui.encabezado_datos(f.ejecucion, e)
if not db.tablas_texto_existen():
    st.error("Faltan las tablas de texto. Ejecute `python construir_objetos.py`.")
    st.stop()
st.markdown("Los anuncios se agruparon automáticamente según las palabras de su nombre y descripción (TF-IDF → LSA → K-means). "
            "Los nombres de los temas se pusieron a mano mirando los términos más representativos.")
tm = cache.temas()
permitidos = set(cache.anuncios_permitidos(f))
ta = cache.temas_de_anuncios(f.ejecucion)
ta = ta[ta.anuncio_id.isin(permitidos)]
if ta.empty:
    ui.sin_datos()
    st.stop()
resumen = ta.groupby(["tema", "tema_nombre"]).agg(anuncios=("anuncio_id", "count"), precio_mediano=("precio", "median")).reset_index()
resumen = resumen.merge(tm[["tema", "terminos"]], on="tema")
fig = px.bar(resumen.sort_values("anuncios"), x="anuncios", y="tema_nombre", orientation="h", text="anuncios",
             labels={"anuncios": "Anuncios (con los filtros actuales)", "tema_nombre": ""})
ui.mostrar(ui.fig_estilo(fig, 420, "Anuncios por tema"))
st.dataframe(resumen[["tema_nombre", "anuncios", "precio_mediano", "terminos"]], hide_index=True, width="stretch", column_config={
    "tema_nombre": "Tema", "anuncios": "Anuncios", "precio_mediano": st.column_config.NumberColumn("Precio mediano (COP)", format="$%.0f"),
    "terminos": "Términos más representativos"})
sel = st.selectbox("Ver los anuncios de un tema", resumen.tema_nombre, index=None, placeholder="Elija un tema", key="tem_sel")
if sel:
    st.dataframe(ta[ta.tema_nombre == sel][["comercio_nombre", "nombre_original", "precio"]].sort_values("nombre_original"),
                 hide_index=True, width="stretch", column_config={
        "comercio_nombre": "Comercio", "nombre_original": "Producto", "precio": st.column_config.NumberColumn("Precio (COP)", format="$%.0f")})
cr = ta.groupby(["tema_nombre", "comercio_nombre"]).size().reset_index(name="anuncios")
fig2 = px.bar(cr, x="tema_nombre", y="anuncios", color="comercio_nombre", color_discrete_map=ui.COLOR, barmode="group",
              labels={"tema_nombre": "", "anuncios": "Anuncios", "comercio_nombre": "Comercio"})
ui.mostrar(ui.fig_estilo(fig2, 420, "Temas por comercio"))
