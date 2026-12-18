"""Página Resumen: filtros, indicadores (tarjetas), 4 gráficos interactivos y tabla descargable."""
import plotly.express as px
import streamlit as st

import cache
import ui

e = ui.cargar_ejecuciones()
f = ui.sidebar_filtros(e)

st.title("💊 Comparador de precios: analgésicos, antipiréticos y antiinflamatorios")
ui.encabezado_datos(f.ejecucion, e)

por_com = cache.productos_por_comercio(f)
if por_com.empty:
    ui.sin_datos()
    st.stop()

# ----------------------------------------------------------------------------- Indicadores
st.subheader("Indicadores")
fila = e[e.ejecucion_id == f.ejecucion].iloc[0]
previa = ui.ejecucion_previa(e, f.ejecucion)
promo = cache.pct_promocion(f)
ahorro = cache.ahorro_maximo(f.ejecucion)
cambios = cache.resumen_cambios(previa, f.ejecucion) if previa else None
med = cache.mediana_por_subcategoria(f)
n_comp = len(cache.productos_comparables(f.ejecucion))

c = st.columns(3)
with c[0].container(border=True):
    st.metric("Última ejecución", ui.fecha(fila.fecha), help=f"Ejecución {f.ejecucion}")
    st.caption(f"Estado: {fila.estado} · {fila.comercios} comercios")
with c[1].container(border=True):
    st.metric("Productos filtrados", f"{int(por_com.productos.sum()):,}".replace(",", "."))
    st.caption(f"{int(por_com.observaciones.sum()):,} observaciones · ejecución {f.ejecucion}".replace(",", "."))
with c[2].container(border=True):
    st.metric("Productos en promoción", ui.pct(promo))
    st.caption("Porcentaje de las observaciones filtradas con precio menor al de lista")
c = st.columns(3)
with c[0].container(border=True):
    st.metric("Ahorro máximo entre comercios (COP)", ui.cop(ahorro["ahorro_cop"]) if ahorro else "—")
    st.caption((f"{ui.pct(ahorro['ahorro_pct'])} de ahorro en: {ahorro['producto'][:55]}") if ahorro
               else "Sin presentaciones comparables")
with c[1].container(border=True):
    st.metric("Cambios de precio (vs. ejecución anterior)",
              "—" if cambios is None else cambios["subio"] + cambios["bajo"])
    st.caption("Sin ejecución anterior para comparar." if cambios is None else
               f"{cambios['subio']} subieron · {cambios['bajo']} bajaron · {previa} → {f.ejecucion}")
with c[2].container(border=True):
    st.metric("Presentaciones comparables", n_comp)
    st.caption("Presentes en los 3 comercios con precio · unidades: empaque")

col1, col2 = st.columns(2)
with col1:
    fig = px.bar(por_com, x="comercio", y="productos", color="comercio", color_discrete_map=ui.COLOR, text="productos",
                 category_orders={"comercio": ui.ORDEN}, labels={"productos": "Productos (anuncios)", "comercio": ""})
    ui.mostrar(ui.fig_estilo(fig, 330, "Productos por comercio").update_layout(showlegend=False))
with col2:
    if med.empty:
        ui.sin_datos("Sin subcategorías para los filtros elegidos.")
    else:
        fig = px.bar(med, x="mediana", y="subcategoria", orientation="h", text=med.mediana.map(ui.cop),
                     labels={"mediana": "Mediana del precio (COP)", "subcategoria": ""},
                     color_discrete_sequence=["#56718a"])
        ui.mostrar(ui.fig_estilo(fig, 330, "Mediana de precio por subcategoría (COP)").update_layout(showlegend=False))

# ----------------------------------------------------------------------------- Gráficos
st.subheader("Gráficos")
t1, t2, t3, t4 = st.tabs(["Evolución del precio", "Precio por unidad", "Distribución de precios", "Mayores ahorros"])

with t1:
    comp = cache.productos_comparables(f.ejecucion)
    if comp.empty:
        ui.sin_datos("No hay presentaciones comparables en esta ejecución.")
    else:
        nombres = {r.producto_id: f"{r.descripcion[:70]} ({r.contenido_valor:g} {r.contenido_unidad})"
                   for r in comp.itertuples()}
        pid = st.selectbox("Presentación comparable", list(nombres), format_func=nombres.get, key="evo_prod")
        s = cache.serie_precio(pid, f.comercios)
        if s.empty:
            ui.sin_datos("Sin precios para esa presentación y los comercios elegidos.")
        else:
            fig = px.line(s, x="fecha_hora", y="precio", color="comercio", markers=True, color_discrete_map=ui.COLOR,
                          category_orders={"comercio": ui.ORDEN}, labels={"fecha_hora": "Fecha de consulta", "precio": "Precio (COP)"})
            ui.mostrar(ui.fig_estilo(fig, 400, "Precio de la presentación por comercio (COP)"))
            n = s.ejecucion_id.nunique()
            if n < 2:
                st.info(f"Solo hay {n} ejecución en la base, por eso cada comercio muestra un punto. La serie se completa "
                        "al actualizar los precios en otra fecha (página *Actualizar datos*).")

with t2:
    unidades = cache.unidades_comparables(f.ejecucion)
    if not unidades:
        ui.sin_datos("No hay presentaciones comparables con contenido legible.")
    else:
        u = st.radio("Unidad de contenido (no se mezclan unidades)", unidades, horizontal=True, key="pu_unidad")
        d = cache.precio_unitario_comparables(f.ejecucion, u, f.comercios)
        if d.empty:
            ui.sin_datos()
        else:
            d["producto"] = d.producto.str.slice(0, 55)
            fig = px.bar(d, y="producto", x="precio_unitario", color="comercio", barmode="group", orientation="h",
                         color_discrete_map=ui.COLOR, category_orders={"comercio": ui.ORDEN},
                         labels={"precio_unitario": f"COP por {u}", "producto": ""})
            ui.mostrar(ui.fig_estilo(fig, max(380, 26 * d.producto.nunique() * max(1, d.comercio.nunique())),
                                     f"Precio por {u} de cada presentación comparable (COP)"))

with t3:
    d = cache.distribucion_precios(f)
    escala = st.checkbox("Escala logarítmica", value=True, key="dist_log")
    fig = px.box(d, x="comercio", y="precio", color="comercio", points="all", color_discrete_map=ui.COLOR,
                 category_orders={"comercio": ui.ORDEN}, hover_data=["producto"],
                 labels={"precio": "Precio del empaque (COP)", "comercio": ""}, log_y=escala)
    ui.mostrar(ui.fig_estilo(fig, 440, "Distribución de precios de la categoría por comercio (COP)").update_layout(showlegend=False))

with t4:
    st.markdown("**Pregunta del consumidor:** *¿en qué presentaciones vale más la pena fijarse en el comercio?* "
                "Muestra las 15 presentaciones comparables con mayor diferencia entre el comercio más caro y el más barato.")
    b = cache.brechas(f.ejecucion).head(15).iloc[::-1]
    if b.empty:
        ui.sin_datos("No hay presentaciones comparables.")
    else:
        b = b.assign(producto=b.descripcion.str.slice(0, 55),
                     etiqueta=[f"{p:.1f} % ({ui.cop(c)})" for p, c in zip(b.ahorro_pct, b.ahorro_cop)])
        fig = px.bar(b, x="ahorro_pct", y="producto", orientation="h", text="etiqueta", hover_data=["mas_barato"],
                     labels={"ahorro_pct": "Ahorro (%) = (P máx − P mín) / P máx", "producto": ""},
                     color_discrete_sequence=["#56718a"])
        fig.update_traces(textposition="outside", cliponaxis=False)
        ui.mostrar(ui.fig_estilo(fig, 520, "Mayores brechas de precio entre comercios").update_layout(showlegend=False))

# ----------------------------------------------------------------------------- Tabla
st.subheader("Productos filtrados")
tabla = cache.tabla_productos(f)
st.caption(f"{len(tabla)} filas · precios en COP; precio unitario en COP por la unidad indicada (mL, g o unidad).")
st.dataframe(tabla, hide_index=True, width="stretch", height=420, column_config={
    "comercio": "Comercio", "producto": "Producto", "marca": "Marca", "presentacion": "Presentación",
    "precio": st.column_config.NumberColumn("Precio (COP)", format="$%.0f"),
    "precio_unitario": st.column_config.NumberColumn("Precio unitario (COP)", format="$%.2f"),
    "unidad_precio": "Unidad", "promocion": "Promoción", "disponibilidad": "Disponibilidad",
    "fecha_consulta": "Fecha de consulta",
    "enlace": st.column_config.LinkColumn("Anuncio", display_text="Ver anuncio")})
st.download_button("⬇️ Descargar CSV de lo filtrado", tabla.to_csv(index=False).encode("utf-8-sig"),
                   file_name=f"productos_{f.ejecucion}.csv", mime="text/csv")
