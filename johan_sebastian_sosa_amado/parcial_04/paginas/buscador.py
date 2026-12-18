"""Buscador en lenguaje natural sobre los anuncios: dos estrategias de
ranking (TF-IDF con coseno y BM25), corrección de la consulta y precio por
unidad de contenido."""

import time

import pandas as pd
import streamlit as st

import texto
import ui

st.title("Buscador")
ui.aviso_fecha()
filtros = st.session_state["filtros"]

if not ui.db.tablas_de_texto_listas():
    st.error("La base no tiene las tablas del buscador. Ejecute `python construir_indices.py`.")
    st.stop()

indice = ui.buscador()
detalle = ui.detalle_anuncios(filtros["recoleccion_id"])

c1, c2, c3 = st.columns([3, 2, 1])
consulta = c1.text_input("¿Qué busca?", max_chars=ui.db.LARGO_MAXIMO_BUSQUEDA,
                         placeholder="por ejemplo: tena pants talla L", key="b_consulta")
modo = c2.radio("Estrategia", texto.ESTRATEGIAS + ["Las dos, lado a lado"], key="b_estrategia")
n = c3.selectbox("Resultados", [5, 10, 20], key="b_n")
corregir = st.checkbox("Corregir errores de digitación", value=True, key="b_corregir")

try:
    consulta = ui.db.validar_busqueda(consulta)
except ValueError as error:
    st.warning(str(error))
    st.stop()
if not consulta:
    st.info("Escriba una consulta. Puede incluir marca, tipo, talla, línea o cantidad, "
            "por ejemplo: «pañal adulto x 21» o «toallitas humedas».")
    st.stop()

# Corrección de la consulta: se muestra lo que se buscó y se puede volver al texto original.
buscada = consulta
if st.session_state.get("b_ultima_consulta") != consulta:
    # Una consulta nueva vuelve a buscarse corregida.
    st.session_state.pop("b_original", None)
    st.session_state["b_ultima_consulta"] = consulta
if corregir:
    corregida, cambios = texto.corregir_consulta(consulta, indice["vocabulario_palabras"],
                                                 indice["protegidas"])
    if cambios:
        if st.session_state.get("b_original") == consulta:
            st.caption(f"Se buscó el texto original: «{consulta}».")
            if st.button(f"Buscar «{corregida}»"):
                st.session_state.pop("b_original", None)
                st.rerun()
        else:
            buscada = corregida
            cambio = ", ".join(f"{a} → {b}" for a, b in cambios)
            st.info(f"Se buscó: «{corregida}» ({cambio}).")
            if st.button(f"Buscar «{consulta}» sin corregir"):
                st.session_state["b_original"] = consulta
                st.rerun()

# Lo que pide la consulta, leído con las mismas reglas que los atributos de los anuncios.
pedidos = texto.atributos_de_consulta(buscada, ui.variantes_marca())
NOMBRES_ATRIBUTOS = {"marca": "marca", "tipo": "tipo", "forma": "forma", "talla_equivalente": "talla",
                     "linea": "línea", "absorcion": "absorción", "contenido_total": "contenido",
                     "unidad": "unidad"}
sin_coincidencia = texto.palabras_sin_coincidencia(indice, buscada)
if sin_coincidencia:
    st.warning("Estas palabras no aparecen en ningún anuncio de la categoría: "
               + ", ".join(f"«{p}»" for p in sin_coincidencia)
               + ". Los resultados solo coinciden con el resto de la consulta.")
if pedidos:
    st.caption("La consulta pide: " + ", ".join(
        f"{NOMBRES_ATRIBUTOS[k]} {v:g}" if isinstance(v, float) else f"{NOMBRES_ATRIBUTOS[k]} {v}"
        for k, v in pedidos.items()) + ".")

# Filtros del panel lateral que aplican a los anuncios.
permitidos = detalle[detalle["comercio"].isin(filtros["comercios"])]
if filtros["subcategorias"]:
    permitidos = permitidos[permitidos["subcategoria"].isin(filtros["subcategorias"])]
if filtros["marcas"]:
    permitidos = permitidos[permitidos["marca_tienda"].isin(filtros["marcas"])]
if filtros["precio_min"] is not None:
    permitidos = permitidos[permitidos["precio"] >= filtros["precio_min"]]
if filtros["precio_max"] is not None:
    permitidos = permitidos[permitidos["precio"] <= filtros["precio_max"]]
if filtros["solo_promociones"]:
    permitidos = permitidos[permitidos["promocion"] == 1]
if filtros["solo_comparables"]:
    permitidos = permitidos[permitidos["producto_id"].notna()]
if filtros["texto"]:
    # Igual que en las demás páginas: cada palabra en el nombre o en la presentación original.
    for palabra in filtros["texto"].split():
        en_nombre = permitidos["nombre_original"].fillna("").str.contains(palabra, case=False, regex=False)
        en_presentacion = permitidos["presentacion_original"].fillna("").str.contains(palabra, case=False,
                                                                                    regex=False)
        permitidos = permitidos[en_nombre | en_presentacion]


def resultados(estrategia):
    inicio = time.perf_counter()
    ranking = texto.buscar(indice, buscada, estrategia, n, permitidos["anuncio_id"])
    milisegundos = 1000 * (time.perf_counter() - inicio)
    tabla = ranking.merge(detalle, on="anuncio_id", how="left")
    # Menor precio por unidad entre los resultados relevantes (los que cumplen lo
    # que pide la consulta), sin mezclar unidades.
    relevante = texto.cumple_consulta(tabla, pedidos)
    tabla["cumple"] = relevante.map({True: "sí", False: ""}) if pedidos else ""
    minimo = tabla[relevante].groupby("unidad")["precio_unitario"].transform("min")
    tabla["menor_por_unidad"] = (relevante & (tabla["precio_unitario"] == minimo.reindex(tabla.index))
                                 ).map({True: "sí", False: ""})
    tabla["comercio"] = tabla["comercio"].map(lambda c: ui.NOMBRES.get(c, c))
    tabla["puntaje"] = tabla["puntaje"].map(lambda v: f"{v:.3f}".replace(".", ","))
    tabla["fecha_precio"] = tabla["fecha_precio"].map(ui.fecha_corta)
    # Presentación que publica la tienda y contenido extraído del texto.
    tabla["presentacion"] = tabla["presentacion"].fillna("").str.strip()
    tabla["contenido"] = ["" if pd.isna(c) else f"{c:g} {'unidades' if u == 'unidad' else u}"
                          for c, u in zip(tabla["contenido_total"], tabla["unidad"])]
    return tabla, milisegundos


def mostrar(tabla, milisegundos, estrategia):
    st.subheader(estrategia)
    if tabla.empty:
        st.info("Ningún anuncio contiene las palabras de la consulta (o los filtros del panel los dejan por "
                "fuera). Pruebe con otras palabras o con menos filtros.")
        return
    cuantos = "1 resultado" if len(tabla) == 1 else f"{len(tabla)} resultados"
    if pedidos:
        st.caption(f"{cuantos} en {milisegundos:.0f} ms. «Cumple la consulta» marca los resultados que tienen "
                   "todo lo que la consulta pide; «Menor por unidad» marca el menor precio por unidad de "
                   "contenido entre ellos, comparando solo la misma unidad.")
        if (tabla["cumple"] == "").all():
            st.warning("Ningún resultado cumple lo que pide la consulta; se muestran los anuncios más "
                       "parecidos. Revise la consulta o los filtros del panel.")
    else:
        st.caption(f"{cuantos} en {milisegundos:.0f} ms. La consulta no pide marca, tipo, talla, línea ni "
                   "cantidad, así que «Menor por unidad» compara todos los resultados (solo la misma unidad).")
    st.dataframe(ui.formato_tabla(tabla, con_decimal=["precio_unitario"]),
                 hide_index=True, width="stretch", placeholder="",
                 column_order=["posicion", "puntaje", "comercio", "nombre", "marca", "presentacion", "contenido",
                               "precio", "fecha_precio", "precio_unitario", "unidad"]
                              + (["cumple"] if pedidos else []) + ["menor_por_unidad", "url"],
                 column_config={
                     "posicion": "Posición", "puntaje": "Puntaje", "comercio": "Comercio", "nombre": "Nombre",
                     "marca": "Marca extraída", "presentacion": "Presentación (tienda)",
                     "contenido": "Contenido extraído", "precio": "Último precio (COP)",
                     "fecha_precio": "Fecha del precio", "precio_unitario": "Precio por unidad (COP)",
                     "unidad": "Unidad", "cumple": "Cumple la consulta", "menor_por_unidad": "Menor por unidad",
                     "url": st.column_config.LinkColumn("Anuncio", display_text="abrir")})
    if (tabla["precio_anterior"] == 1).any():
        st.caption("Algunos anuncios no tienen precio en la recolección elegida: se muestra su último precio "
                   "conocido con su fecha.")


if modo == "Las dos, lado a lado":
    columnas = st.columns(2)
    for columna, estrategia in zip(columnas, texto.ESTRATEGIAS):
        with columna:
            mostrar(*resultados(estrategia), estrategia)
else:
    mostrar(*resultados(modo), modo)

with st.expander("Cómo se ordenan los resultados"):
    st.markdown(
        "La consulta pasa por la misma normalización que los anuncios (minúsculas, sin tildes, número unido a "
        "su unidad, sin palabras vacías y raíz de cada palabra). **TF-IDF + coseno** compara el vector de la "
        "consulta con el de cada anuncio. **BM25** suma el peso de cada palabra de la consulta, con un límite "
        "para las palabras repetidas y una penalización para los anuncios largos. Solo se muestran anuncios "
        "con puntaje mayor que cero. El precio por unidad divide el precio entre el contenido total que se "
        "leyó del texto del anuncio.")
