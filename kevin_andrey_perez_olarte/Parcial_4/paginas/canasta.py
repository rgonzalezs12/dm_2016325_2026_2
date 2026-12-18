"""Página Canasta: costo por comercio, mínimo comprando donde es más barato y ahorro."""
import pandas as pd
import plotly.express as px
import streamlit as st

import cache
import db
import ui

e = ui.cargar_ejecuciones()
st.title("🛒 Canasta de productos")
validas = e[(e.estado == "completa") & (e.observaciones > 0)]
if validas.empty:
    validas = e
ejec = ui.selector_ejecucion(validas, "can_ejec", "Ejecución (todos los precios son de la misma)")
ui.encabezado_datos(ejec, e)

comp = cache.productos_comparables(ejec)
if comp.empty:
    ui.sin_datos("No hay presentaciones comparables en esta ejecución.")
    st.stop()
nombres = {r.producto_id: f"{r.descripcion[:75]} ({r.contenido_valor:g} {r.contenido_unidad})" for r in comp.itertuples()}
# --- Taller 4: productos que el análisis de texto identificó en los 3 comercios (grupos equivalentes) ---------------
extra = pd.DataFrame()
if db.tablas_texto_existen():
    cA, cB = st.columns(2)
    usar_t4 = cA.checkbox("Agregar equivalentes identificados por texto (validados a mano)", value=True, key="can_t4",
                          help="Grupos de anuncios en los 3 comercios con misma marca, variante, contenido y unidades, "
                               "confirmados en la revisión manual. Son productos que el Taller 2 no tenía como comparables.")
    sin_rev = cB.checkbox("Incluir también los propuestos SIN revisar", value=False, key="can_t4_prop",
                          help="Salen del emparejamiento automático y pueden tener errores.") if usar_t4 else False
    if usar_t4:
        extra = cache.grupos_canasta(ejec, bool(sin_rev))
        if sin_rev:
            st.warning("Incluye grupos sin revisar: el precio comparado podría no ser de exactamente la misma presentación.")
if not extra.empty:
    for gid, g in extra.groupby("producto_id"):
        ref = g.iloc[0]
        cont = "" if pd.isna(ref.contenido_total) else f" ({ref.contenido_total:g} {ref.contenido_unidad})"
        marca = "" if ref.estado_grupo == "validado" else " [sin revisar]"
        nombres[f"g{gid}"] = f"{ref.nombre_original[:70]}{cont} · identificado por texto{marca}"
elegidos = st.multiselect("Productos de la canasta", list(nombres), format_func=nombres.get,
                          placeholder="Elija una o más presentaciones comparables", key="can_prod")
if not elegidos:
    st.info("Elija al menos un producto para calcular la canasta.")
    st.stop()

st.markdown("**Cantidad de cada producto**")
cantidades = {}
cols = st.columns(3)
for i, pid in enumerate(elegidos):
    cantidades[pid] = cols[i % 3].number_input(nombres[pid][:55], min_value=1, max_value=99, value=1, step=1,
                                               key=f"can_cant_{pid}")

ids_t2 = tuple(x for x in elegidos if not str(x).startswith("g"))
ids_t4 = [int(str(x)[1:]) for x in elegidos if str(x).startswith("g")]
precios = cache.precios_canasta(ejec, ids_t2)
if ids_t4 and not extra.empty:
    t4 = extra[extra.producto_id.isin(ids_t4)]
    t4 = pd.DataFrame({"producto_id": "g" + t4.producto_id.astype(str), "descripcion": t4.groupby("producto_id").nombre_original.transform("first"),
                       "comercio": t4.comercio, "comercio_nombre": t4.comercio_nombre, "precio": t4.precio})
    precios = pd.concat([precios, t4], ignore_index=True)
todos = list(cache.comercios().nombre)
res = db.calcular_canasta(precios, cantidades, todos)

st.subheader("Costo por comercio")
cols = st.columns(len(res["por_comercio"]))
for col, r in zip(cols, res["por_comercio"].itertuples()):
    with col.container(border=True):
        if r.completo:
            st.metric(r.comercio, ui.cop(r.costo))
        else:
            st.metric(r.comercio, "Incompleta")
            st.caption("Le falta: " + "; ".join(x[:40] for x in r.faltantes))
if res["sin_precio"]:
    st.warning("Estos productos no tienen precio en ningún comercio y no se calcula el mínimo: "
               + "; ".join(x[:50] for x in res["sin_precio"]))
elif res["minimo"] is not None:
    st.subheader("Comprando cada producto donde es más barato")
    st.metric("Costo mínimo de la canasta (COP)", ui.cop(res["minimo"]))
    if not res["ahorro"].empty:
        a = res["ahorro"].assign(costo_txt=res["ahorro"].costo.map(ui.cop))
        fig = px.bar(a, x="comercio", y="costo", color="comercio", color_discrete_map=ui.COLOR, text="costo_txt",
                     category_orders={"comercio": ui.ORDEN}, labels={"costo": "Total de la canasta (COP)", "comercio": ""})
        fig.add_hline(y=res["minimo"], line_dash="dash", annotation_text=f"Mínimo mezclando comercios: {ui.cop(res['minimo'])}")
        ui.mostrar(ui.fig_estilo(fig, 380, "Canasta completa en un solo comercio vs. mínimo").update_layout(showlegend=False))
        st.dataframe(a.drop(columns="costo_txt"), hide_index=True, width="stretch", column_config={
            "comercio": "Comprar todo en", "costo": st.column_config.NumberColumn("Total (COP)", format="$%.0f"),
            "ahorro_cop": st.column_config.NumberColumn("Ahorro si se reparte (COP)", format="$%.0f"),
            "ahorro_pct": st.column_config.NumberColumn("Ahorro (%)", format="%.1f")})
    det = res["detalle_minimo"].assign(empate=lambda d: d.empate.map({True: "Sí", False: "No"}))
    st.dataframe(det.drop(columns="producto_id"), hide_index=True, width="stretch", column_config={
        "descripcion": "Producto", "comercio_nombre": "Dónde comprar",
        "precio": st.column_config.NumberColumn("Precio (COP)", format="$%.0f"), "cantidad": "Cantidad",
        "subtotal": st.column_config.NumberColumn("Subtotal (COP)", format="$%.0f"), "empate": "Empate en el mínimo"})
st.warning("⚠️ El resultado **no incluye envío, mínimos de compra ni las condiciones de las promociones**, y los precios "
           "son los de la fecha de captura. No es una recomendación terapéutica.")
