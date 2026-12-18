"""Equivalentes: los anuncios de otros comercios que el emparejamiento
automático propone como el mismo producto, con su puntaje, precio y estado."""

import pandas as pd
import streamlit as st

import texto
import ui

st.title("Productos equivalentes entre comercios")
ui.aviso_fecha()
filtros = st.session_state["filtros"]

if not ui.db.tablas_de_texto_listas():
    st.error("La base no tiene las tablas del emparejamiento. Ejecute `python construir_indices.py`.")
    st.stop()

detalle = ui.detalle_anuncios(filtros["recoleccion_id"])
pares = ui.emparejamientos()

st.write(
    f"Dos anuncios de comercios distintos se proponen como el mismo producto si tienen la misma marca, tipo, "
    f"talla y contenido total (y la misma línea y absorción cuando los dos las dicen) y la similitud coseno de "
    f"sus textos es al menos {texto.UMBRAL_EMPAREJAMIENTO:g}. El EAN, el SKU y los productos comparables no se usan para "
    "proponer pares. «Validada» o «rechazada» quiere decir que el par se revisó a mano.")

# Resumen: pares y productos que quedan en dos o tres comercios.
validados = texto.productos_equivalentes(pares)
todos = texto.productos_equivalentes(pares, estados=("validada", "propuesta"))
c1, c2, c3, c4 = st.columns(4)
c1.metric("Pares propuestos", len(pares))
c2.metric("Pares validados a mano", int((pares["estado"] == "validada").sum()))
c3.metric("Productos en los 3 comercios", todos.loc[todos["comercios_grupo"] == 3, "grupo"].nunique(),
          f"{validados.loc[validados['comercios_grupo'] == 3, 'grupo'].nunique()} con pares validados",
          delta_color="off", delta_arrow="off")
c4.metric("Productos en 2 comercios", todos.loc[todos["comercios_grupo"] == 2, "grupo"].nunique(),
          f"{validados.loc[validados['comercios_grupo'] == 2, 'grupo'].nunique()} con pares validados",
          delta_color="off", delta_arrow="off")

st.subheader("Equivalentes de un anuncio")
con_pares = set(pares["anuncio_a"]) | set(pares["anuncio_b"])
opciones = detalle[detalle["anuncio_id"].isin(con_pares) & detalle["comercio"].isin(filtros["comercios"])]
if ui.sin_datos(opciones, "Ningún anuncio de los comercios elegidos tiene equivalentes propuestos."):
    st.stop()
etiquetas = {f.anuncio_id: f"{ui.NOMBRES.get(f.comercio, f.comercio)} | {f.nombre}" for f in opciones.itertuples()}
elegido = st.selectbox("Anuncio", list(etiquetas), format_func=etiquetas.get, key="e_anuncio")

propio = detalle[detalle["anuncio_id"] == elegido].iloc[0]
st.caption(f"Marca: {propio['marca'] or 'sin dato'} | tipo: {propio['tipo'] or 'sin dato'} | "
           f"talla: {propio['talla'] or 'sin dato'} | línea: {propio['linea'] or 'sin dato'} | "
           f"contenido: {'' if pd.isna(propio['contenido_total']) else f'{propio.contenido_total:g}'} "
           f"{propio['unidad'] or ''} | precio: {ui.cop(propio['precio'])} COP")

equivalentes = ui.db.equivalentes_de(int(elegido)).merge(detalle, on="anuncio_id", how="left")
equivalentes = equivalentes.assign(
    comercio=lambda d: d["comercio"].map(lambda c: ui.NOMBRES.get(c, c)),
    puntaje=lambda d: d["puntaje"].map(lambda v: f"{v:.3f}".replace(".", ",")),
    fecha_precio=lambda d: d["fecha_precio"].map(ui.fecha_corta))
st.dataframe(ui.formato_tabla(equivalentes, con_decimal=["precio_unitario"]), hide_index=True,
             width="stretch", placeholder="",
             column_order=["comercio", "nombre", "puntaje", "estado", "precio", "fecha_precio",
                           "precio_unitario", "unidad", "url"],
             column_config={"comercio": "Comercio", "nombre": "Nombre", "puntaje": "Similitud coseno",
                            "estado": "Estado", "precio": "Precio (COP)", "fecha_precio": "Fecha del precio",
                            "precio_unitario": "Precio por unidad (COP)", "unidad": "Unidad",
                            "url": st.column_config.LinkColumn("Anuncio", display_text="abrir")})

st.subheader("Todos los pares propuestos")
nombres = detalle.set_index("anuncio_id")["nombre"]
lista = pares.assign(nombre_a=pares["anuncio_a"].map(nombres), nombre_b=pares["anuncio_b"].map(nombres),
                     comercio_a=pares["comercio_a"].map(ui.NOMBRES), comercio_b=pares["comercio_b"].map(ui.NOMBRES),
                     puntaje=pares["puntaje"].round(3))
estados = st.multiselect("Estado", ["validada", "propuesta", "rechazada"],
                         default=["validada", "propuesta", "rechazada"], key="e_estados")
st.dataframe(lista[lista["estado"].isin(estados)], hide_index=True, width="stretch", placeholder="",
             column_order=["comercio_a", "nombre_a", "comercio_b", "nombre_b", "puntaje", "jaccard", "estado"],
             column_config={"comercio_a": "Comercio A", "nombre_a": "Anuncio A", "comercio_b": "Comercio B",
                            "nombre_b": "Anuncio B", "puntaje": "Coseno", "jaccard": "Jaccard",
                            "estado": "Estado"})
st.caption("Los productos con pares validados en los tres comercios se pueden agregar a la canasta.")
