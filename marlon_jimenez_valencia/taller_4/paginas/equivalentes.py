"""
Página Equivalentes (Taller 4, §6): los grupos del emparejamiento automático.

Cada grupo es una misma presentación vendida en varios comercios, encontrada sin EAN, SKU ni
la correspondencia manual: similitud de n-gramas de caracteres del nombre y la presentación,
más reglas sobre los atributos (principio activo, concentración, forma, contenido y marca).
"""
import streamlit as st

import db
import interfaz

st.title("Equivalentes entre comercios")
st.markdown("El emparejamiento automático propone qué anuncios de comercios distintos son la "
            "**misma presentación**. Aquí puedes revisar cada grupo con su precio en cada comercio, "
            "el puntaje de similitud y el estado de cada par.")

with interfaz.protegido():
    interfaz.fecha_de_los_datos()
    ejecuciones = db.ejecuciones()
    filas = {f.id_ejecucion: f._asdict() for f in ejecuciones.itertuples()}
    ids = list(filas)
    por_defecto = db.ejecucion_por_defecto()
    id_ejecucion = st.selectbox("Ejecución (precios del mismo momento)", ids,
                                index=ids.index(por_defecto) if por_defecto in ids else 0,
                                format_func=lambda i: interfaz.etiqueta_ejecucion(filas[i]))
    grupos = db.grupos_resumen(id_ejecucion)
    if grupos.empty:
        interfaz.sin_datos("Todavía no hay emparejamientos. Corre `python reconstruir_texto.py`.")
        st.stop()

    c1, c2, c3, c4 = st.columns(4)
    c1.metric("Grupos", interfaz.numero(len(grupos)), border=True)
    c2.metric("En los 3 comercios", interfaz.numero((grupos["n_comercios"] == 3).sum()), border=True)
    c3.metric("En 2 o más comercios", interfaz.numero((grupos["n_comercios"] >= 2).sum()), border=True)
    c4.metric("Nuevos en la canasta", interfaz.numero(((grupos["validado"] == 1)
                                                       & (grupos["es_comparable"] == 0)).sum()),
              border=True, help="Validados en los 3 comercios y distintos de P01-P10.")

    c1, c2, c3 = st.columns([2, 1, 1])
    buscar = c1.text_input("Filtrar grupos por texto", max_chars=db.LARGO_MAXIMO_TEXTO,
                           placeholder="p. ej. amoxicilina o bactrim")
    solo_tres = c2.toggle("Solo en los 3 comercios", value=True)
    solo_validados = c3.toggle("Solo validados", value=False)
    buscar = db.validar_texto(buscar).lower()
    vista = grupos
    if buscar:
        vista = vista[vista["descripcion"].str.lower().str.contains(buscar, regex=False)]
    if solo_tres:
        vista = vista[vista["n_comercios"] == 3]
    if solo_validados:
        vista = vista[vista["validado"] == 1]
    if vista.empty:
        interfaz.sin_datos("Ningún grupo cumple esas condiciones.")
        st.stop()

    vista = vista.assign(estado=vista["validado"].map({1: "Validado", 0: "Por revisar"}),
                         ahorro_pct=100 * (vista["precio_maximo"] - vista["precio_minimo"]) / vista["precio_maximo"])
    interfaz.tabla(vista[["id_grupo", "descripcion", "n_comercios", "estado", "precio_minimo",
                          "precio_maximo", "ahorro_pct"]], hide_index=True, width="stretch", height=360,
                   column_config={"id_grupo": "Grupo",
                                  "descripcion": st.column_config.TextColumn("Presentación", width="large"),
                                  "n_comercios": "Comercios", "estado": "Estado",
                                  "precio_minimo": interfaz.columna_cop("Precio más bajo (COP)"),
                                  "precio_maximo": interfaz.columna_cop("Precio más alto (COP)"),
                                  "ahorro_pct": st.column_config.Column(
                                      "Ahorro posible", help="Diferencia entre el precio más alto y el "
                                                             "más bajo, sobre el más alto.")})

    st.subheader("Detalle de un grupo")
    nombres = dict(zip(vista["id_grupo"], vista["descripcion"]))
    id_grupo = st.selectbox("Grupo", list(nombres), format_func=lambda g: f"{g} · {nombres[g]}")
    miembros = db.miembros_grupo(id_grupo, id_ejecucion)
    miembros["unidad"] = miembros["unidad"].map(lambda u: f"COP por {u}" if isinstance(u, str) else None)
    interfaz.tabla(miembros.drop(columns=["id_anuncio"]), hide_index=True, width="stretch",
                   column_config={
                       "comercio": "Comercio", "texto": st.column_config.TextColumn("Anuncio", width="large"),
                       "precio": interfaz.columna_cop("Precio (COP)"),
                       "precio_unitario": interfaz.columna_cop("Precio por unidad (COP)"),
                       "unidad": "Unidad", "disponibilidad": "Disponibilidad",
                       "url_producto": st.column_config.LinkColumn("Anuncio", display_text="Abrir")})
    interfaz.tabla(db.pares_grupo(id_grupo), hide_index=True, width="stretch", column_config={
        "comercio_a": "Comercio", "anuncio_a": "Anuncio", "comercio_b": "Comercio",
        "anuncio_b": "Anuncio", "puntaje": "Similitud", "estado": "Estado",
        "fuente_estado": "Validado por"})
    st.caption("Similitud: coseno entre los n-gramas de caracteres del nombre y la presentación "
               "(1 = el mismo texto). Un par se propone si cumple las reglas de atributos, si es el "
               "más parecido en las dos direcciones y si su similitud supera el umbral.")

    with st.expander("Estado de todos los pares propuestos"):
        interfaz.tabla(db.resumen_emparejamiento(), hide_index=True, width="stretch",
                       column_config={"estado": "Estado", "fuente_estado": "Validado por",
                                      "pares": "Pares", "puntaje_promedio": "Similitud promedio"})
