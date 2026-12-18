"""
Página Temas (Taller 4, §7): grupos de anuncios encontrados solo con el texto (LSA + K-means)
y su comparación con las subcategorías del Taller 2.
"""
import plotly.express as px
import streamlit as st

import db
import interfaz

st.title("Temas")
st.markdown("Los temas se encontraron **solo con el texto** de los anuncios (sin las categorías "
            "de los comercios): TF-IDF sin marcas, laboratorios, formas ni números, reducido con LSA "
            "y agrupado con K-means. El nombre de cada tema es la subcategoría más común en él y sus "
            "términos más representativos.")

with interfaz.protegido():
    interfaz.fecha_de_los_datos()
    f = interfaz.filtros_activos()
    lista = db.temas()
    if lista.empty:
        interfaz.sin_datos("Todavía no hay temas. Corre `python reconstruir_texto.py`.")
        st.stop()
    composicion = db.temas_por_comercio(f)
    if composicion.empty:
        interfaz.sin_datos()
        st.stop()

    orden = (composicion.groupby("tema")["anuncios"].sum().sort_values(ascending=True).index.tolist())
    st.subheader("Composición de cada tema por comercio")
    fig = px.bar(composicion, y="tema", x="anuncios", color="comercio", orientation="h",
                 color_discrete_map=interfaz.COLORES,
                 category_orders={"tema": orden, "comercio": interfaz.ORDEN_COMERCIOS},
                 custom_data=["comercio", "precio_promedio"])
    fig.update_traces(hovertemplate="%{y}<br>%{customdata[0]}: %{x} anuncios<br>"
                                    "Precio promedio: $ %{customdata[1]:,.0f}<extra></extra>")
    interfaz.estilo(fig, "", "Anuncios", formato_y=None)
    fig.update_layout(height=max(420, 26 * len(orden)))
    interfaz.mostrar_grafico(fig, composicion, {"id_tema": "Tema", "tema": "Nombre",
                                                "comercio": "Comercio", "anuncios": "Anuncios",
                                                "precio_promedio": interfaz.columna_cop("Precio promedio (COP)")})

    anuncios = db.anuncios_de_temas(f)
    st.subheader("Precio típico de cada tema")
    st.caption("Mediana del precio por unidad dentro de cada tema y unidad (no se mezclan "
               "tabletas con mL).")
    tipico = (anuncios.dropna(subset=["precio_unitario", "unidad"])
              .groupby(["tema", "unidad"], as_index=False)
              .agg(anuncios=("precio_unitario", "size"), mediana_precio_unitario=("precio_unitario", "median"),
                   mediana_precio=("precio", "median")))
    interfaz.tabla(tipico.sort_values(["unidad", "mediana_precio_unitario"]), hide_index=True,
                   width="stretch", column_config={
                       "tema": "Tema", "unidad": "Unidad", "anuncios": "Anuncios",
                       "mediana_precio_unitario": interfaz.columna_cop("Mediana del precio por unidad (COP)"),
                       "mediana_precio": interfaz.columna_cop("Mediana del precio (COP)")})

    st.subheader("Anuncios de un tema")
    nombres = dict(zip(lista["id_tema"], lista["nombre"]))
    tema = st.selectbox("Tema", list(nombres), format_func=lambda t: f"{t} · {nombres[t]}")
    fila = lista[lista["id_tema"] == tema].iloc[0]
    st.caption(f"Términos más representativos: {fila['terminos'] or '—'}")
    interfaz.tabla(anuncios.loc[anuncios["id_tema"] == tema,
                                ["comercio", "nombre", "subcategoria", "precio", "precio_unitario",
                                 "unidad", "url_producto"]],
                   hide_index=True, width="stretch", column_config={
                       "comercio": "Comercio", "nombre": st.column_config.TextColumn("Anuncio", width="large"),
                       "subcategoria": "Subcategoría (Taller 2)",
                       "precio": interfaz.columna_cop("Precio (COP)"),
                       "precio_unitario": interfaz.columna_cop("Precio por unidad (COP)"),
                       "unidad": "Unidad",
                       "url_producto": st.column_config.LinkColumn("Anuncio", display_text="Abrir")})

    st.subheader("Temas frente a las subcategorías del Taller 2")
    cruce = db.temas_vs_subcategorias()
    tabla = cruce.pivot_table(index="tema", columns="subcategoria", values="anuncios",
                              fill_value=0, aggfunc="sum")
    fig = px.imshow(tabla, text_auto=True, aspect="auto", color_continuous_scale="Blues",
                    labels={"x": "Subcategoría", "y": "Tema", "color": "Anuncios"})
    fig.update_layout(height=max(420, 26 * len(tabla)), margin=dict(l=10, r=10, t=30, b=10))
    interfaz.mostrar_grafico(fig, cruce, {"id_tema": "Tema", "tema": "Nombre",
                                          "subcategoria": "Subcategoría", "anuncios": "Anuncios"})
    st.caption("Cada celda es el número de anuncios del tema en esa subcategoría (todos los "
               "anuncios, sin los filtros). Si un tema cae casi todo en una subcategoría, el texto y "
               "la clasificación del Taller 2 coinciden.")
