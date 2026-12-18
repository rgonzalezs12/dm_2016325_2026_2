"""Página Cambios de precio: compara dos ejecuciones (mismo anuncio, mismo comercio)."""
import plotly.express as px
import streamlit as st

import cache
import ui

e = ui.cargar_ejecuciones()
st.title("📈 Cambios de precio entre ejecuciones")

validas = e[(e.estado != "fallida") & (e.observaciones > 0)]
if len(validas) < 2:
    st.info("La base tiene **una sola ejecución**, así que todavía no hay nada que comparar. Para ver cambios de precio, "
            "vaya a **Actualizar datos** y haga una nueva captura en otra fecha (las observaciones nuevas se agregan sin "
            "borrar las anteriores).")
    st.stop()

ids = list(validas.ejecucion_id)
c1, c2, c3 = st.columns(3)
with c1:
    nueva = ui.selector_ejecucion(validas, "cam_nueva", "Ejecución nueva", ids[0])
with c2:
    resto = validas[validas.ejecucion_id < nueva]
    if resto.empty:
        st.warning("No hay una ejecución anterior a la elegida.")
        st.stop()
    anterior = ui.selector_ejecucion(resto, "cam_ant", "Ejecución anterior", str(resto.ejecucion_id.iloc[0]))
with c3:
    umbral = st.slider("Umbral de variación grande (%)", 1, 50, 10, key="cam_umbral")

com = cache.comercios()
sel = st.multiselect("Comercio", list(com.nombre), placeholder="Todos", key="cam_com")
claves = tuple(com.comercio[com.nombre.isin(sel)]) if sel else ()
d = cache.comparar_ejecuciones(anterior, nueva, float(umbral), claves)
st.caption(f"Se compara el mismo anuncio en el mismo comercio entre {ui.fecha(validas[validas.ejecucion_id == anterior].fecha.iloc[0])} "
           f"({anterior}) y {ui.fecha(validas[validas.ejecucion_id == nueva].fecha.iloc[0])} ({nueva}). Precios en COP.")
if d.empty:
    ui.sin_datos("No hay datos para esas ejecuciones y comercios.")
    st.stop()

n = d.tipo.value_counts()
cols = st.columns(5)
for col, (k, t) in zip(cols, [("subio", "Subieron"), ("bajo", "Bajaron"), ("igual", "Sin cambio"), ("nuevo", "Nuevos"),
                              ("no_observado", "No observados")]):
    with col.container(border=True):
        st.metric(t, int(n.get(k, 0)))
st.caption("**No observado** = el anuncio no apareció en la ejecución nueva; no significa que esté agotado ni retirado.")
st.metric("Variaciones grandes (|cambio| ≥ umbral)", int(d.grande.sum()))

cambios = d[d.tipo.isin(["subio", "bajo"])]
if not cambios.empty:
    fig = px.histogram(cambios, x="variacion_pct", nbins=30, color="comercio", color_discrete_map=ui.COLOR,
                       labels={"variacion_pct": "Variación del precio (%)", "count": "Anuncios"})
    ui.mostrar(ui.fig_estilo(fig, 320, "Distribución de las variaciones de precio"))

cfg = {"comercio": "Comercio", "producto": "Producto", "marca": "Marca",
       "precio_anterior": st.column_config.NumberColumn("Precio anterior (COP)", format="$%.0f"),
       "precio_nuevo": st.column_config.NumberColumn("Precio nuevo (COP)", format="$%.0f"),
       "variacion_cop": st.column_config.NumberColumn("Cambio (COP)", format="$%.0f"),
       "variacion_pct": st.column_config.NumberColumn("Cambio (%)", format="%.1f"),
       "grande": st.column_config.CheckboxColumn("Grande"),
       "enlace": st.column_config.LinkColumn("Anuncio", display_text="Ver anuncio")}
tabs = st.tabs(["Subieron", "Bajaron", "Nuevos", "No observados"])
for tab, tipo in zip(tabs, ["subio", "bajo", "nuevo", "no_observado"]):
    with tab:
        x = d[d.tipo == tipo].drop(columns="tipo")
        if x.empty:
            st.info("Ningún anuncio en esta categoría.")
            continue
        x = x.assign(grande=x.grande.astype(bool))
        if tipo in ("subio", "bajo"):
            x = x.sort_values("variacion_pct", ascending=(tipo == "bajo"))
        st.dataframe(x, hide_index=True, width="stretch", column_config=cfg)
