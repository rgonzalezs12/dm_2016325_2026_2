"""filtros.py - Panel lateral de filtros del Taller 2, compartido por las páginas Resumen y Buscador (Taller 4).

Los widgets usan claves de st.session_state, así que los filtros elegidos se conservan al cambiar de página.
"""

import pandas as pd
import streamlit as st

import db


def cop(v):
    """Formato de moneda colombiana: $12.900."""
    return "—" if v is None or pd.isna(v) else "$" + f"{v:,.0f}".replace(",", ".")


def panel_lateral(DB, con_busqueda=True, con_temas=False):
    """Dibuja los filtros del Taller 2 en la barra lateral y devuelve el dict `parametros` de db.py.
    con_busqueda: muestra el filtro de texto LIKE del Taller 2 (el buscador del Taller 4 no lo necesita).
    con_temas: agrega el filtro por tema (Taller 4)."""
    filtros = db.obtener_filtros(DB)
    with st.sidebar:
        st.header("Filtros")
        comercios = st.multiselect("Comercio", filtros["comercios"], key="f_comercios")
        subcategorias = st.multiselect("Subcategoría", filtros["subcategorias"], key="f_subcategorias")
        marcas = st.multiselect("Marca", filtros["marcas"], key="f_marcas")
        tope = max(int(filtros["precio_max"]), 1000)
        precio_min, precio_max = st.slider("Rango de precio (COP)", 0, tope, (0, tope), step=1000, key="f_precio")
        fechas = st.date_input("Rango de fechas de consulta", value=(), help="Vacío = todas las fechas", key="f_fechas")
        busqueda = st.text_input("Buscar en nombre o texto del anuncio", max_chars=60, key="f_busqueda") if con_busqueda else ""
        temas = []
        if con_temas:
            tdf, _ = db.obtener_temas(DB)
            nombres = dict(zip(tdf["tema_id"], tdf["nombre"]))
            temas = st.multiselect("Tema (agrupación automática)", list(nombres), format_func=nombres.get, key="f_temas")
        solo_promo = st.checkbox("Solo promociones", key="f_promo")
        solo_comp = st.checkbox("Solo comparables", key="f_comp")

    parametros = {"comercios": comercios, "subcategorias": subcategorias, "marcas": marcas,
                  "precio_min": precio_min if precio_min > 0 else None,
                  "precio_max": precio_max if precio_max < tope else None,
                  "busqueda": busqueda, "solo_promocion": solo_promo, "solo_comparables": solo_comp}
    if temas:
        parametros["temas"] = temas
    if len(fechas) == 2:      # st.date_input devuelve () / (inicio,) / (inicio, fin)
        parametros["fecha_desde"] = f"{fechas[0]}T00:00:00"
        parametros["fecha_hasta"] = f"{fechas[1]}T23:59:59"
    return filtros, parametros
