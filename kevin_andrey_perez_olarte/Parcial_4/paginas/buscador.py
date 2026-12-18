"""Página Buscador: búsqueda por texto sobre nombre y descripción con tres estrategias, corrección de la consulta,
filtros del panel lateral y precio por unidad comparable."""
import re

import pandas as pd
import streamlit as st

import cache
import db
import texto as T
import ui

e = ui.cargar_ejecuciones()
f = ui.sidebar_filtros(e)
st.title("🔍 Buscador de productos")
ui.encabezado_datos(f.ejecucion, e)

if not db.tablas_texto_existen():
    st.error("Faltan las tablas de texto. Ejecute `python construir_objetos.py` (o use «Actualizar datos»).")
    st.stop()
try:
    indice = cache.indice_busqueda(cache.info_objetos().get("huella_corpus", ""))
except FileNotFoundError as exc:
    st.error(str(exc))
    st.stop()

c1, c2, c3 = st.columns([4, 2, 1])
consulta = c1.text_input("¿Qué busca?", max_chars=80, key="bus_q",
                         placeholder="p. ej. paracetamol 500 tabletas, gel para dolor muscular, ibuprofen 400")
estrategia = c2.selectbox("Estrategia de búsqueda", list(T.ESTRATEGIAS), index=3, format_func=T.ESTRATEGIAS.get, key="bus_est")
k = c3.number_input("Resultados", 3, 30, 10, key="bus_k")
st.caption("La búsqueda respeta los filtros del panel lateral (comercio, marca, precio, promoción…). "
           "El cuadro de texto del panel lateral es el filtro simple por subcadena de Taller 2; este buscador es independiente.")

if not consulta.strip():
    st.info("Escriba una consulta para buscar. Ejemplos: *dolex niños jarabe*, *advil max 400*, *diclofenaco gel*.")
    st.stop()
if not re.search(r"[a-zñ]{2,}", T.normalizar(consulta)):
    st.warning("La consulta no tiene ninguna palabra (solo números, símbolos o palabras muy comunes). Escriba el nombre, el principio activo o la marca.")
    st.stop()

permitidos = cache.anuncios_permitidos(f)
if not permitidos:
    ui.sin_datos()
    st.stop()
res = T.buscar(indice, consulta, estrategia, int(k), True, permitidos)
if res["cambios"]:
    st.info("Se buscó **" + res["consulta_normalizada"] + "**. Corregido: " +
            ", ".join(f"«{a}» → «{b}»" for a, b in res["cambios"]) +
            ". Si no es lo que quería, reescriba la palabra con otra ortografía.")
r = res["resultados"]
if r.empty:
    st.warning("Ningún anuncio es suficientemente parecido a la consulta (con los filtros actuales). "
               "Pruebe con otras palabras, quite filtros o cambie de estrategia.")
    st.stop()
datos = cache.anuncios_con_precio(tuple(r.anuncio_id), f.ejecucion)
tabla = r.merge(datos, on="anuncio_id", how="left")
tabla["precio_unitario"] = tabla.precio / tabla.contenido_total.where(tabla.contenido_total > 0)
tabla["unidad"] = tabla.contenido_unidad.replace({"": None})
tabla["contenido"] = tabla.apply(lambda x: "" if pd.isna(x.contenido_total) else f"{x.contenido_total:g} {x.contenido_unidad}", axis=1)
st.subheader(f"{len(tabla)} resultado(s) · {T.ESTRATEGIAS[estrategia]}")
st.dataframe(
    tabla[["posicion", "puntaje", "comercio_nombre", "nombre_original", "marca_texto", "contenido", "precio", "precio_unitario",
           "unidad", "en_promocion", "enlace"]],
    hide_index=True, width="stretch", column_config={
        "posicion": "N.º", "puntaje": st.column_config.NumberColumn("Puntaje", format="%.3f", help="Mayor = más parecido a la consulta"),
        "comercio_nombre": "Comercio", "nombre_original": "Producto", "marca_texto": "Marca (extraída)",
        "contenido": "Contenido", "precio": st.column_config.NumberColumn("Precio (COP)", format="$%.0f"),
        "precio_unitario": st.column_config.NumberColumn("Precio por unidad", format="$%.1f",
                                                           help="Precio ÷ contenido, solo comparable entre filas con la misma unidad"),
        "unidad": "Unidad", "en_promocion": st.column_config.CheckboxColumn("Promoción"),
        "enlace": st.column_config.LinkColumn("Ver en el comercio", display_text="abrir")})
st.caption("El precio por unidad solo se compara entre resultados con la **misma unidad** (unidad, ml o g). "
           "El contenido sale de reglas sobre el texto: cuando no aparece queda vacío en lugar de inventarse.")
sin_cont = tabla.contenido_total.isna().sum()
if sin_cont:
    st.caption(f"{sin_cont} resultado(s) sin contenido identificable: no tienen precio por unidad.")
st.download_button("Descargar resultados (CSV)", tabla.drop(columns=["unidad"]).to_csv(index=False).encode("utf-8-sig"),
                   "resultados_busqueda.csv", "text/csv")
