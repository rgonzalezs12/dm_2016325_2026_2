"""Página Equivalentes: para un anuncio, los de los otros comercios que son la misma presentación (según el
emparejamiento automático por texto + reglas) con su estado de revisión."""
import pandas as pd
import streamlit as st

import cache
import db
import ui

e = ui.cargar_ejecuciones()
f = ui.sidebar_filtros(e)
st.title("🔗 Equivalentes entre comercios")
ui.encabezado_datos(f.ejecucion, e)
if not db.tablas_texto_existen():
    st.error("Faltan las tablas de texto. Ejecute `python construir_objetos.py`.")
    st.stop()

permitidos = cache.anuncios_permitidos(f)
if not permitidos:
    ui.sin_datos()
    st.stop()
anuncios = cache.anuncios_con_precio(tuple(permitidos), f.ejecucion).sort_values(["nombre_original", "comercio"])
nombres = {r.anuncio_id: f"{r.nombre_original[:70]} · {r.comercio_nombre}" for r in anuncios.itertuples()}
elegido = st.selectbox("Producto de partida", list(nombres), format_func=nombres.get, key="eq_ancla",
                       index=None, placeholder="Escriba para buscar entre los productos filtrados")
if elegido is None:
    st.info("Elija un producto para ver sus equivalentes en los otros comercios.")
    st.stop()
pares = cache.pares_de_anuncio(int(elegido))
base = anuncios[anuncios.anuncio_id == elegido].iloc[0]
st.markdown(f"**{base.nombre_original}** — {base.comercio_nombre} — {ui.cop(base.precio)}"
            + ("" if pd.isna(base.contenido_total) else f" — {base.contenido_total:g} {base.contenido_unidad}"))
if pares.empty:
    st.warning("No se encontró ningún equivalente con suficiente seguridad: o no se vende en los otros comercios o el texto "
               "no alcanza para confirmarlo. Pruebe el Buscador.")
    st.stop()
otros = cache.anuncios_con_precio(tuple(pares.otro), f.ejecucion)
t = pares.merge(otros, left_on="otro", right_on="anuncio_id", how="left")
t["precio_dif"] = t.precio - base.precio
t["estado_txt"] = t.estado.map({"validada": "✅ validada a mano", "propuesta": "🟡 propuesta (sin revisar)",
                                "rechazada": "❌ rechazada en la revisión"})
st.dataframe(t[["comercio_nombre", "nombre_original", "contenido_total", "contenido_unidad", "precio", "precio_dif", "puntaje",
                "estado_txt", "nota"]], hide_index=True, width="stretch", column_config={
    "comercio_nombre": "Comercio", "nombre_original": "Producto equivalente", "contenido_total": "Contenido",
    "contenido_unidad": "Unidad", "precio": st.column_config.NumberColumn("Precio (COP)", format="$%.0f"),
    "precio_dif": st.column_config.NumberColumn("Diferencia vs. el elegido", format="$%.0f"),
    "puntaje": st.column_config.NumberColumn("Similitud", format="%.2f"), "estado_txt": "Estado", "nota": "Por qué"})
if t.contenido_total.isna().any() or pd.isna(base.contenido_total):
    st.caption("Si un comercio no dice el contenido, el par queda como *propuesta*: no se afirma que sea la misma presentación.")
