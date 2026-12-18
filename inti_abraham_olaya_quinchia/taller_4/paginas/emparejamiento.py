"""paginas/emparejamiento.py - Equivalentes de un anuncio en los otros comercios (Taller 4)."""

import pandas as pd
import streamlit as st

import db
from filtros import cop

DB = db.DB_PATH

st.title("Emparejamiento automático entre comercios")
st.caption("Para cada anuncio, el sistema propone el anuncio más parecido de cada uno de los otros comercios "
           "(similitud coseno de n-gramas de caracteres del nombre) que además cumple las reglas de misma "
           "presentación: misma marca, contenido, unidades y variante compatible. No usa EAN, SKU ni la "
           "correspondencia manual.")

res = db.obtener_resumen_emparejamiento(DB)
if res.empty:
    st.info("Aún no hay emparejamientos. Ejecuta `python construir_objetos.py`.")
    st.stop()
tot = res.groupby("estado")["pares"].sum()
m = st.columns(4)
m[0].metric("Pares sobre el umbral", int(res["pares"].sum()))
m[1].metric("Validados", int(tot.get("validada", 0)))
m[2].metric("Propuestos (sin revisar)", int(tot.get("propuesta", 0)))
m[3].metric("Rechazados en la revisión", int(tot.get("rechazada", 0)))

texto_b = st.text_input("Busca el anuncio por su nombre", max_chars=60, placeholder="Ej.: venus breeze")
lista = db.buscar_anuncios_por_nombre(DB, texto_b)
if lista.empty:
    st.info("Ningún anuncio coincide con ese nombre.")
    st.stop()
etiquetas = {r.anuncio_id: f"{r.comercio} · {r.nombre_original[:90]} ({r.n_pares} equivalentes)"
             for r in lista.itertuples()}
aid = st.selectbox("Anuncio", list(etiquetas), format_func=etiquetas.get)

base = db.obtener_anuncios(DB, (int(aid),))
if not base.empty:
    b = base.iloc[0]
    pres = f"{b.contenido:g} {b.unidad}" if pd.notna(b.contenido) and b.unidad else "sin presentación explícita"
    st.markdown(f"**{b.nombre_original}** · {b.comercio} · marca: {b.marca_extraida or '—'} · {pres} · "
                f"último precio {cop(b.precio)} ({str(b.fecha_consulta)[:10]})")

eq = db.obtener_equivalentes(DB, int(aid))
if eq.empty:
    st.info("Sin equivalentes propuestos en los otros comercios: ningún anuncio superó el umbral de similitud "
            "y las reglas de misma presentación.")
    st.stop()
eq["Presentación"] = [f"{c:g} {u}" if pd.notna(c) and u else "—" for c, u in zip(eq["contenido"], eq["unidad"])]
eq["Precio por unidad"] = [f"{cop(v) if v >= 100 else '$' + format(v, '.1f')} / {u}" if pd.notna(v) else "—"
                           for v, u in zip(eq["precio_unitario"], eq["unidad"])]
vista = eq.rename(columns={"comercio": "Comercio", "nombre_original": "Anuncio equivalente", "puntaje": "Puntaje",
                           "precio": "Último precio (COP)", "estado": "Estado", "url": "Enlace"})
st.dataframe(vista[["Comercio", "Anuncio equivalente", "Puntaje", "Estado", "Presentación", "Último precio (COP)",
                    "Precio por unidad", "Enlace"]],
             hide_index=True, use_container_width=True, column_config={
                 "Enlace": st.column_config.LinkColumn("Enlace", display_text="Ver anuncio"),
                 "Último precio (COP)": st.column_config.NumberColumn(format="$ %d"),
                 "Puntaje": st.column_config.NumberColumn(format="%.3f")})
st.caption("Estados: **validada** = confirmada en la referencia revisada a mano o en la revisión de pares; "
           "**propuesta** = sobre el umbral, sin revisar; **rechazada** = revisada a mano y descartada. "
           "Los productos con equivalentes validados en todos los comercios pueden agregarse a la canasta.")
