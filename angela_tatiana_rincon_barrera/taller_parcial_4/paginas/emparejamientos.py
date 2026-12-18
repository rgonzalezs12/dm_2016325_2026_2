import pandas as pd
import streamlit as st

import componentes as ui
import datos_cache as dc
import db
import texto as tx

st.title("Equivalentes entre comercios")
st.caption("El programa propone, para cada anuncio, el mismo producto (marca, variante y contenido) en los otros "
           "comercios a partir del texto de los anuncios. No usa EAN, registro INVIMA, SKU ni la correspondencia manual.")

estado = dc.estado_texto()
if not estado.get("disponible"):
    st.error("Los emparejamientos no se han calculado. Ejecute `python reconstruir_objetos.py`.")
    st.stop()

anuncios = dc.anuncios_texto()
pares = dc.pares_emparejamiento()
resumen = dc.resumen_emparejamientos().set_index("estado")["pares"].to_dict()
grupos = tx.grupos_de_pares(zip(pares["clave_a"], pares["clave_b"]))
n_com = pd.Series([len({k.split("|")[0] for k in g}) for g in grupos], dtype=int)

k1, k2, k3, k4 = st.columns(4)
with k1:
    ui.tarjeta("Pares propuestos", ui.numero(sum(resumen.values())),
               f"Umbral de similitud {ui.numero(estado.get('umbral_emparejamiento', tx.UMBRAL_EMPAREJAMIENTO), 2)}")
with k2:
    ui.tarjeta("Productos en los 3 comercios", ui.numero((n_com == 3).sum()), "Grupos propuestos (sin rechazados)")
with k3:
    ui.tarjeta("Productos en al menos 2 comercios", ui.numero((n_com >= 2).sum()), "Grupos propuestos (sin rechazados)")
with k4:
    ui.tarjeta("Revisados a mano", ui.numero(resumen.get("validada", 0) + resumen.get("rechazada", 0)),
               f"{resumen.get('validada', 0)} validados · {resumen.get('rechazada', 0)} rechazados")

f = st.session_state.get("filtros")
disponibles = anuncios
if f is not None:
    validos = dc.claves_filtradas(f)
    disponibles = anuncios.merge(validos, on=["comercio", "id_producto_comercio"])
con_pares = set(pares["clave_a"]) | set(pares["clave_b"])
disponibles = disponibles.assign(clave=disponibles["comercio"] + "|" + disponibles["id_producto_comercio"].astype(str))
solo_con = st.toggle("Mostrar solo anuncios con equivalentes propuestos", value=True)
if solo_con:
    disponibles = disponibles[disponibles["clave"].isin(con_pares)]
if disponibles.empty:
    ui.sin_datos()
    st.stop()

opciones = disponibles.sort_values(["nombre_original", "comercio"])
etiquetas = dict(zip(opciones["comercio"] + " · " + opciones["nombre_original"], opciones["clave"]))
elegido = st.selectbox("Anuncio", list(etiquetas), help="Escriba parte del nombre para buscar en la lista.")
comercio, id_producto = etiquetas[elegido].split("|", 1)
base = anuncios[(anuncios["comercio"] == comercio) & (anuncios["id_producto_comercio"].astype(str) == id_producto)].iloc[0]

st.markdown(f"**{base['nombre_original']}** — {comercio} · {base['marca'] or 'marca sin identificar'} · "
            f"{base['presentacion'] or 'presentación sin identificar'} · {ui.cop(base['precio_actual'])} "
            f"({ui.fecha(base['fecha_hora_consulta'])})")

eq = dc.emparejamientos_de(comercio, id_producto)
if eq.empty:
    st.info("El método no propone equivalentes para este anuncio: ningún anuncio de otro comercio cumple las reglas "
            "de marca, contenido y variante con una similitud suficiente.", icon=":material/link_off:")
else:
    eq["unidad"] = eq["contenido_unidad"].map({"ml": "mL", "g": "g", "und": "unidad"})
    eq["fecha"] = eq["fecha_hora_consulta"].map(ui.fecha)
    vista = eq[["comercio", "nombre_original", "puntaje", "estado", "precio_actual", "fecha", "precio_por_unidad",
                "unidad", "nota", "url"]]
    st.dataframe(ui.formato_tabla(vista, cop_cols=["precio_actual"], cop1_cols=["precio_por_unidad"]),
                 hide_index=True, width="stretch",
                 column_config={"comercio": "Comercio", "nombre_original": st.column_config.TextColumn("Equivalente", width="large"),
                                "puntaje": st.column_config.NumberColumn("Similitud", format="%.3f"),
                                "estado": "Estado", "precio_actual": "Último precio (COP)", "fecha": "Fecha",
                                "precio_por_unidad": "COP por unidad", "unidad": "Unidad", "nota": "Nota de la revisión",
                                "url": st.column_config.LinkColumn("Enlace", display_text="Ver anuncio")})

    with st.expander("Revisar un emparejamiento"):
        st.caption("La revisión se guarda en la base. En el despliegue gratuito los cambios se pierden al reiniciar "
                   "la aplicación; la referencia permanente está en revision/pares_revisados.csv.")
        ids = dict(zip(eq["comercio"] + " · " + eq["nombre_original"], eq["id_emparejamiento"]))
        par = st.selectbox("Par", list(ids))
        nuevo = st.radio("Estado", ["validada", "rechazada", "propuesta"], horizontal=True)
        if st.button("Guardar revisión", icon=":material/save:"):
            try:
                with db.conectar() as con:
                    db.actualizar_estado_emparejamiento(con, ids[par], nuevo)
                dc.limpiar_cache()
                st.success("Revisión guardada.")
                st.rerun()
            except Exception:
                st.error("No fue posible guardar la revisión (la base puede estar en modo de solo lectura).")

st.caption("Los productos con emparejamientos validados en los tres comercios aparecen en la página «Canasta». "
           "Para incorporarlos después de validar nuevos pares, use «Recalcular índices de texto».")
ui.nota_fecha_datos()
