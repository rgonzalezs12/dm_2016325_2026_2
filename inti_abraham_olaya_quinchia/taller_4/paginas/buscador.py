"""paginas/buscador.py - Buscador en lenguaje natural (Taller 4). Sin SQL: usa db.py, texto.py y recursos.py."""

import time

import pandas as pd
import streamlit as st

import db
import recursos
import texto
from filtros import cop, panel_lateral

DB = db.DB_PATH

st.title("Buscador")
st.caption("Escribe lo que buscas con tus palabras: «champú anticaspa 400», «cuchillas mach3 x4», «gel nivea». "
           "El ranking se calcula con representaciones numéricas del texto de los anuncios (BM25 o TF-IDF), "
           "no con un filtro de coincidencia exacta.")

_, parametros = panel_lateral(DB, con_busqueda=False, con_temas=True)
bus = recursos.buscador()

OPCIONES = {**texto.ESTRATEGIAS, "todas": "Comparar las tres lado a lado"}
c1, c2, c3 = st.columns([3, 2, 1])
consulta = c1.text_input("¿Qué buscas?", max_chars=100, key="consulta",
                         placeholder="Ej.: repuestos gillette mach3 x 4")
estrategia = c2.selectbox("Estrategia de recuperación", list(OPCIONES), format_func=OPCIONES.get, key="estrategia")
k = c3.radio("Resultados", [5, 10, 20], horizontal=True, key="k")

if st.session_state.get("ultima_consulta") != consulta:          # nueva consulta: se vuelve a corregir
    st.session_state["corregir"] = True
    st.session_state["ultima_consulta"] = consulta

if not consulta or not consulta.strip():
    st.info("Escribe una consulta para buscar entre los anuncios de todos los comercios.")
    st.stop()

prep = bus.preparar(consulta, corregir=st.session_state["corregir"])
if prep["cambios"] and st.session_state["corregir"]:
    a, b = st.columns([4, 1])
    a.markdown(f"Se buscó: **{prep['corregida']}**  ·  (escribiste: *{prep['original']}*)")
    if b.button("Buscar el texto original"):
        st.session_state["corregir"] = False
        st.rerun()
elif not st.session_state["corregir"]:
    a, b = st.columns([4, 1])
    a.markdown(f"Se buscó el texto original: **{prep['original']}**")
    if b.button("Usar la corrección"):
        st.session_state["corregir"] = True
        st.rerun()
if prep["expandida"] != prep["corregida"]:
    st.caption(f"Sinónimos agregados: {prep['expandida'][len(prep['corregida']):].strip()}")

permitidos = db.obtener_ids_filtrados(DB, parametros)
if not permitidos:
    st.warning("Ningún anuncio cumple los filtros del panel lateral. Quita algún filtro.")
    st.stop()

COLS = {"posicion": "#", "puntaje": "Puntaje", "comercio": "Comercio", "nombre_original": "Anuncio",
        "marca_extraida": "Marca", "presentacion": "Presentación", "precio": "Último precio (COP)",
        "fecha": "Fecha del precio", "precio_unitario": "Precio por unidad", "mejor": "Menor precio por unidad",
        "url": "Enlace"}


def tabla(estr):
    t0 = time.perf_counter()
    res, p = bus.buscar(consulta, estr, k, permitidos, corregir=st.session_state["corregir"])
    ms = (time.perf_counter() - t0) * 1000
    if not bus.hay_relevantes(res, estr, p):
        return None, ms
    datos = db.obtener_anuncios(DB, tuple(res["anuncio_id"]))
    df = res.merge(datos, on="anuncio_id", how="left")
    df["presentacion"] = [f"{c:g} {u}" if pd.notna(c) and u else "—" for c, u in zip(df["contenido"], df["unidad"])]
    df["fecha"] = df["fecha_consulta"].str.slice(0, 10)
    df["precio_unitario_txt"] = [f"{cop(v) if v >= 100 else '$' + format(v, '.1f').replace('.', ',')} / {u}"
                                 if pd.notna(v) else "—" for v, u in zip(df["precio_unitario"], df["unidad"])]
    # Menor precio por unidad entre los resultados, POR UNIDAD (nunca se mezclan mL, g y unidad)
    df["mejor"] = ""
    for u, g in df.dropna(subset=["precio_unitario"]).groupby("unidad"):
        df.loc[g["precio_unitario"].idxmin(), "mejor"] = f"✔ más barato por {u}"
    df["precio_unitario"] = df["precio_unitario_txt"]
    return df[list(COLS)].rename(columns=COLS), ms


CONF = {"Enlace": st.column_config.LinkColumn("Enlace", display_text="Ver anuncio"),
        "Último precio (COP)": st.column_config.NumberColumn(format="$ %d"),
        "Puntaje": st.column_config.NumberColumn(format="%.3f")}

estrategias = list(texto.ESTRATEGIAS) if estrategia == "todas" else [estrategia]
cols = st.columns(len(estrategias)) if len(estrategias) > 1 else [st.container()]
for col, estr in zip(cols, estrategias):
    with col:
        if len(estrategias) > 1:
            st.subheader(texto.ESTRATEGIAS[estr])
        df, ms = tabla(estr)
        if df is None:
            st.warning("Ningún anuncio parece relevante para esta consulta: los mejores resultados no contienen "
                       "al menos la mitad de sus palabras (o su similitud es muy baja). Prueba con otras palabras "
                       "o revisa la ortografía.")
        else:
            st.dataframe(df, hide_index=True, use_container_width=True, column_config=CONF)
        st.caption(f"Tiempo de respuesta: {ms:.0f} ms · {texto.ESTRATEGIAS[estr]}")

st.caption("Precio por unidad = último precio observado / contenido extraído del nombre (mL, g o unidad). "
           "La marca de «más barato» compara solo resultados con la misma unidad. Los precios son los de la fecha "
           "indicada y pueden haber cambiado.")
