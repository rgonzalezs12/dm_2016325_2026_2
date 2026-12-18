import time

import numpy as np
import pandas as pd
import streamlit as st

import componentes as ui
import datos_cache as dc
import texto as tx

st.title("Buscador de productos")
st.caption("Escriba lo que busca con sus propias palabras. El ranking se calcula sobre la representación numérica del "
           "texto de cada anuncio (nombre, presentación y ficha técnica) y respeta los filtros del panel lateral.")

estado = dc.estado_texto()
buscador = dc.buscador_actual()
if not estado.get("disponible") or buscador is None:
    st.error("Los objetos del buscador no existen todavía. Ejecute `python reconstruir_objetos.py` en la carpeta "
             "de la aplicación o use el botón de la página «Actualizar datos».")
    st.stop()
if estado.get("desactualizado"):
    st.warning("La base recibió anuncios después de la última reconstrucción del índice. Use «Recalcular índices de "
               "texto» en la página «Actualizar datos» para incluirlos.", icon=":material/update:")

ETIQUETAS = {"bm25": "BM25 (palabras)", "tfidf_char": "TF-IDF de n-gramas de caracteres", "ambas": "Ver las dos lado a lado"}
UNIDADES = {"ml": "mL", "g": "g", "und": "unidad"}

if "consulta_original" not in st.session_state:
    st.session_state["consulta_original"] = False

with st.form("busqueda"):
    c1, c2, c3 = st.columns([3, 1.4, 0.8])
    consulta = c1.text_input("¿Qué busca?", max_chars=80, placeholder="Ej.: bloqueador niños spray 200 ml")
    estrategia = c2.selectbox("Estrategia", list(ETIQUETAS), format_func=ETIQUETAS.get)
    k = c3.selectbox("Resultados", [5, 10, 20], index=1)
    enviado = st.form_submit_button("Buscar", type="primary", icon=":material/search:")
if enviado:
    st.session_state["consulta_original"] = False

f = st.session_state.get("filtros")
anuncios = dc.anuncios_texto()
claves = buscador.claves
permitidos = None
if f is not None:
    validos = dc.claves_filtradas(f)
    llave = set(zip(validos["comercio"], validos["id_producto_comercio"].astype(str)))
    permitidos = np.array([(c, str(i)) in llave for c, i in zip(claves["comercio"], claves["id_producto_comercio"])])


def mostrar(estr: str, corregir: bool):
    inicio = time.perf_counter()
    r = buscador.buscar(consulta, estr, k=k, permitidos=permitidos, corregir=corregir)
    ms = (time.perf_counter() - inicio) * 1000
    if r["mensaje"] == "vacia":
        st.info("Escriba una consulta para buscar.", icon=":material/keyboard:")
        return None
    if r["cambios"]:
        st.markdown(f"Se buscó: **{r['consulta_usada']}** "
                    f"({', '.join(f'«{a}» → «{b}»' for a, b in r['cambios'])})")
    if r["mensaje"] == "sin_resultados":
        st.info("Ningún anuncio de la categoría es relevante para esta consulta con los filtros actuales. "
                "Revise la ortografía, use otras palabras o quite filtros.", icon=":material/search_off:")
        return r
    res = r["resultados"].merge(anuncios, on=["comercio", "id_producto_comercio"], how="left")
    res["unidad"] = res["contenido_unidad"].map(UNIDADES)
    res["mejor"] = tx.mas_barato_por_unidad(res, "precio_por_unidad", "contenido_unidad")
    res["opcion"] = np.where(res["mejor"], "★ Menor precio por " + res["unidad"].fillna(""), "")
    res["fecha"] = res["fecha_hora_consulta"].map(ui.fecha)
    vista = res[["posicion", "puntaje", "opcion", "comercio", "nombre_original", "marca", "presentacion",
                 "precio_actual", "fecha", "precio_por_unidad", "unidad", "url"]]
    st.dataframe(ui.formato_tabla(vista, cop_cols=["precio_actual"], cop1_cols=["precio_por_unidad"]),
                 hide_index=True, width="stretch",
                 column_config={"posicion": "Posición",
                                "puntaje": st.column_config.NumberColumn("Puntaje", format="%.3f"),
                                "opcion": "Menor precio unitario", "comercio": "Comercio",
                                "nombre_original": st.column_config.TextColumn("Anuncio", width="large"),
                                "marca": "Marca", "presentacion": "Presentación", "precio_actual": "Último precio (COP)",
                                "fecha": "Fecha del precio", "precio_por_unidad": "COP por unidad de contenido",
                                "unidad": "Unidad", "url": st.column_config.LinkColumn("Enlace", display_text="Ver anuncio")})
    st.caption(f"Respuesta en {ms:.0f} ms · {len(res)} resultados · El precio unitario se compara solo entre anuncios "
               f"de la misma unidad (mL, g o unidad).")
    return r


if enviado and not consulta.strip():
    st.info("La consulta está vacía: escriba lo que busca, por ejemplo «protector solar infantil spray».",
            icon=":material/keyboard:")
elif consulta:
    usar_original = st.session_state["consulta_original"]
    if estrategia == "ambas":
        col_a, col_b = st.columns(2)
        with col_a:
            st.subheader(ETIQUETAS["bm25"])
            r = mostrar("bm25", not usar_original)
        with col_b:
            st.subheader(ETIQUETAS["tfidf_char"])
            mostrar("tfidf_char", not usar_original)
    else:
        r = mostrar(estrategia, not usar_original)
    if r is not None and r.get("cambios") and not usar_original:
        if st.button(f"Buscar el texto original: «{consulta}»", icon=":material/undo:"):
            st.session_state["consulta_original"] = True
            st.rerun()
    elif usar_original:
        st.caption(f"Búsqueda sin corrección ortográfica: «{consulta}».")

with st.expander("Cómo funciona"):
    st.markdown(
        "- **BM25** puntúa los anuncios que contienen las palabras de la consulta, premia las palabras poco frecuentes "
        "y no favorece a los anuncios largos.\n"
        "- **TF-IDF de n-gramas de caracteres** compara fragmentos de 3 a 5 letras: tolera abreviaturas, plurales y "
        "errores, pero puede acercar palabras que solo se parecen por escritura.\n"
        "- Antes de buscar, la consulta se normaliza (minúsculas, sin tildes, unidades como «200ml» y FPS como «fps50») "
        "y se corrigen palabras que no existen en el corpus con la distancia de edición. No se corrigen marcas, números "
        "ni palabras de menos de 4 letras.\n"
        "- El índice está precalculado (`modelos/buscador.joblib`); la aplicación no lo reconstruye en cada búsqueda.")
ui.nota_fecha_datos()
