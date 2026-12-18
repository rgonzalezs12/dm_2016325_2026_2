"""
Página Buscador (Taller 4, §5).

El ranking lo hace texto.Buscador con los objetos precalculados (se cargan una sola vez con
st.cache_resource en db.buscador()). La página:
  * corrige la consulta y muestra "se buscó: ..." con la opción de buscar lo escrito;
  * deja elegir la estrategia o compararlas lado a lado, y cuántos resultados ver;
  * respeta los filtros de la barra lateral (comercio, periodo, subcategoría, marca, precio);
  * marca el más barato por unidad SIN mezclar unidades (tabletas con tabletas, mL con mL);
  * muestra los equivalentes de un resultado en los otros comercios.
"""
import pandas as pd
import streamlit as st

import db
import interfaz
import texto

EJEMPLOS = ["amoxicilina 500", "albendazol suspension", "fluconazol 150 mg", "antiparasitario",
            "klaricid", "amoxisilina", "tab cefalexina"]
COMPARAR = "Comparar las tres lado a lado"


def _sin_corregir() -> None:
    st.session_state["b_corregir"] = False


def _usar_ejemplo(ejemplo: str) -> None:
    st.session_state["b_consulta"] = ejemplo
    st.session_state["b_corregir"] = True


def resultados(consulta: str, estrategia: str, k: int, corregir: bool,
               anuncios: pd.DataFrame) -> tuple[pd.DataFrame, dict, int]:
    """Ranking con los datos de cada anuncio. Devuelve también cuántos hay sin filtros."""
    b = db.buscador()
    todos, info = b.buscar(consulta, estrategia, k=None, corregir=corregir)
    filtrados = todos[todos["id_anuncio"].isin(anuncios["id_anuncio"])].head(k).copy()
    filtrados["posicion"] = range(1, len(filtrados) + 1)
    tabla = filtrados.merge(anuncios, on="id_anuncio", how="left")
    return tabla, info, len(todos)


def mostrar_mensaje_vacio(info: dict, total_sin_filtros: int, estrategia: str) -> None:
    if total_sin_filtros > 0:
        st.warning(f"Hay {total_sin_filtros} anuncios relacionados con «{info['consulta_usada']}», "
                   "pero ninguno pasa los filtros de la barra lateral. Prueba con menos filtros.",
                   icon=":material/filter_alt_off:")
    elif not info.get("fuera_del_catalogo") and estrategia != "hibrida":
        # La consulta sí es de la categoría (se reconoce un principio, una subcategoría o una
        # marca), pero sus palabras no están escritas en ningún anuncio
        st.warning(f"Ningún anuncio contiene las palabras de «{info['consulta_usada']}», así que "
                   f"{texto.ESTRATEGIAS[estrategia]} no encuentra nada. Prueba la estrategia "
                   "**híbrida**, que también busca por el principio activo y la subcategoría "
                   "(por ejemplo, *antimicótico* o *antiparasitario*).",
                   icon=":material/search_off:")
    else:
        if info.get("fuera_del_catalogo"):
            st.caption("Ninguna de estas palabras aparece en los anuncios: "
                       + ", ".join(info["palabras_desconocidas"]) + ".")
        st.warning(f"No encontramos productos relacionados con «{info['consulta_usada']}». La "
                   "aplicación solo tiene **antiinfecciosos de uso sistémico** (antibióticos, "
                   "antimicóticos, antiparasitarios y antivirales). Revisa la ortografía o busca por "
                   "el principio activo, por ejemplo *amoxicilina* o *albendazol*.",
                   icon=":material/search_off:")


st.title("Buscador")
st.markdown("Escribe un producto como lo escribirías en una droguería: el principio activo, la "
            "marca, la concentración o la presentación. El buscador corrige errores de escritura, "
            "entiende abreviaturas (*tab*, *susp*, *cap*) y ordena los anuncios de los tres "
            "comercios por relevancia.")

with interfaz.protegido():
    interfaz.fecha_de_los_datos()
    f = interfaz.filtros_activos()

    c1, c2, c3 = st.columns([3, 2, 1])
    consulta = c1.text_input("¿Qué buscas?", max_chars=db.LARGO_MAXIMO_TEXTO, key="b_consulta",
                             placeholder="p. ej. amoxicilina 500 mg capsulas")
    opciones = [COMPARAR] + list(texto.ESTRATEGIAS)
    estrategia = c2.selectbox("Estrategia", opciones, index=opciones.index("hibrida"),
                              format_func=lambda e: texto.ESTRATEGIAS.get(e, e), key="b_estrategia",
                              help="BM25 y TF-IDF ordenan por las palabras de la consulta. La "
                                   "híbrida suma a BM25 los atributos que reconoce en la consulta "
                                   "(principio activo, subcategoría, marca, concentración, forma y "
                                   "contenido).")
    k = c3.selectbox("Resultados", [5, 10, 20], index=1, key="b_k")
    corregir = st.toggle("Corregir errores de escritura", value=True, key="b_corregir")

    try:
        consulta = db.validar_texto(consulta)
    except db.EntradaInvalida as e:
        st.error(str(e))
        st.stop()
    if not consulta:
        st.caption("Ejemplos:")
        with st.container(horizontal=True):
            for ejemplo in EJEMPLOS:
                st.button(ejemplo, on_click=_usar_ejemplo, args=(ejemplo,))
        st.stop()

    anuncios = db.anuncios_para_buscar(f)
    grupos = db.grupos_por_anuncio()
    estrategias = list(texto.ESTRATEGIAS) if estrategia == COMPARAR else [estrategia]
    salida = {e: resultados(consulta, e, k, corregir, anuncios) for e in estrategias}
    info = next(iter(salida.values()))[1]

    if info["cambios"]:
        c1, c2 = st.columns([3, 1])
        c1.info(f"Se buscó: **{info['consulta_usada']}** (escribiste «{consulta}»).",
                icon=":material/spellcheck:")
        c2.button(f"Buscar «{consulta}»", on_click=_sin_corregir, width="stretch",
                  help="Busca exactamente lo que escribiste, sin corregir.")
    elif not corregir:
        st.caption(f"Se buscó exactamente «{consulta}», sin corrección.")

    # ---------------- Lado a lado ----------------
    if estrategia == COMPARAR:
        st.subheader("Las tres estrategias lado a lado")
        columnas = st.columns(len(estrategias))
        for col, e in zip(columnas, estrategias):
            tabla, _, total = salida[e]
            with col:
                st.markdown(f"**{texto.ESTRATEGIAS[e]}**")
                if tabla.empty:
                    mostrar_mensaje_vacio(info, total, e)
                    continue
                interfaz.tabla(tabla[["posicion", "comercio", "nombre", "precio"]], hide_index=True,
                               width="stretch", column_config={
                                   "posicion": st.column_config.NumberColumn("#", width="small"),
                                   "comercio": "Comercio", "precio": interfaz.columna_cop("Precio"),
                                   "nombre": st.column_config.TextColumn("Anuncio", width="medium")})
        st.caption("Elige una sola estrategia arriba para ver el precio por unidad, el más barato y "
                   "los equivalentes de cada resultado.")
        st.stop()

    # ---------------- Una estrategia ----------------
    tabla, info, total = salida[estrategia]
    if tabla.empty:
        mostrar_mensaje_vacio(info, total, estrategia)
        st.stop()

    tabla["mas_barato"] = texto.mas_barato_por_unidad(tabla)
    tabla = tabla.merge(grupos, on="id_anuncio", how="left")
    tabla["equivalentes"] = [f"{g} ({int(n)} comercios)" if pd.notna(g) else "—"
                             for g, n in zip(tabla["id_grupo"], tabla["n_comercios"])]
    tabla["unidad_precio"] = tabla["unidad"].map(lambda u: f"COP por {u}" if isinstance(u, str) else None)
    tabla["disponibilidad"] = tabla["disponibilidad"].str.capitalize()

    st.subheader(f"{len(tabla)} resultados · {texto.ESTRATEGIAS[estrategia]}")
    if estrategia != "bm25" and tabla["puntaje"].max() < 0.2:
        st.warning("Los resultados tienen poca relación con la consulta (puntaje bajo). Puede que "
                   "el producto no esté en la categoría.", icon=":material/help:")

    # Más barato por unidad: una tarjeta por cada unidad presente (no se mezclan unidades)
    baratos = tabla[tabla["mas_barato"] != ""]
    if not baratos.empty:
        columnas = st.columns(min(len(baratos), 3))
        for col, fila in zip(columnas, baratos.drop_duplicates("unidad").itertuples()):
            col.metric(f"Más barato · {interfaz.UNIDADES.get(fila.unidad, fila.unidad)}",
                       interfaz.cop(fila.precio_unitario), border=True)
            col.caption(f"{fila.comercio} · {fila.nombre}")
    else:
        st.caption("Ningún resultado disponible tiene precio por unidad para comparar.")

    columnas = ["posicion", "comercio", "nombre", "precio", "precio_unitario", "unidad_precio",
                "mas_barato", "disponibilidad", "equivalentes", "puntaje", "url_producto"]
    interfaz.tabla(tabla[columnas], hide_index=True, width="stretch", column_config={
        "posicion": st.column_config.NumberColumn("#", width="small"),
        "comercio": "Comercio", "nombre": st.column_config.TextColumn("Anuncio", width="large"),
        "precio": interfaz.columna_cop("Precio (COP)"),
        "precio_unitario": interfaz.columna_cop("Precio por unidad (COP)",
                                                "Precio dividido por el contenido total."),
        "unidad_precio": "Unidad", "mas_barato": "Más barato",
        "disponibilidad": "Disponibilidad",
        "equivalentes": st.column_config.TextColumn(
            "Equivalentes", help="Grupo del emparejamiento automático: la misma presentación en "
                                 "otros comercios."),
        "puntaje": st.column_config.NumberColumn("Puntaje", format="%.3f",
                                                 help="Relevancia según la estrategia elegida."),
        "url_producto": st.column_config.LinkColumn("Anuncio", display_text="Abrir")})
    st.caption("El más barato se marca dentro de cada unidad (tableta, mL o g) y solo entre los "
               "anuncios disponibles: nunca se compara un precio por mL con uno por tableta.")

    # ---------------- Equivalentes de un resultado ----------------
    con_grupo = tabla.dropna(subset=["id_grupo"])
    if not con_grupo.empty:
        st.subheader("Equivalentes en los otros comercios")
        opciones = dict(zip(con_grupo["id_anuncio"],
                            [f"{p}. {c} · {n}" for p, c, n in
                             zip(con_grupo["posicion"], con_grupo["comercio"], con_grupo["nombre"])]))
        elegido = st.selectbox("Resultado", list(opciones), format_func=opciones.get, key="b_equiv")
        id_grupo = con_grupo.loc[con_grupo["id_anuncio"] == elegido, "id_grupo"].iloc[0]
        ejecucion = db.ejecucion_por_defecto()
        miembros = db.miembros_grupo(id_grupo, ejecucion)
        miembros["unidad"] = miembros["unidad"].map(lambda u: f"COP por {u}" if isinstance(u, str) else None)
        interfaz.tabla(miembros.drop(columns=["id_anuncio"]), hide_index=True, width="stretch",
                       column_config={
                           "comercio": "Comercio", "texto": st.column_config.TextColumn("Anuncio", width="large"),
                           "precio": interfaz.columna_cop("Precio (COP)"),
                           "precio_unitario": interfaz.columna_cop("Precio por unidad (COP)"),
                           "unidad": "Unidad", "disponibilidad": "Disponibilidad",
                           "url_producto": st.column_config.LinkColumn("Anuncio", display_text="Abrir")})
        pares = db.pares_grupo(id_grupo)
        interfaz.tabla(pares, hide_index=True, width="stretch", column_config={
            "comercio_a": "Comercio", "anuncio_a": "Anuncio", "comercio_b": "Comercio",
            "anuncio_b": "Anuncio", "puntaje": st.column_config.NumberColumn("Similitud", format="%.3f"),
            "estado": "Estado", "fuente_estado": "Validado por"})
        st.caption(f"Grupo {id_grupo}. Precios de la ejecución {ejecucion}. Estado: *propuesta* (el "
                   "método la encontró y nadie la ha revisado), *validada* (revisión manual o el "
                   "mismo EAN) o *rechazada* (revisión manual).")
