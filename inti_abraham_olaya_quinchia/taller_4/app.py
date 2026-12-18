"""app.py - Punto de entrada multipágina (st.navigation). Sin SQL: usa db.py, actualizacion.py y construir_objetos.py.

Taller 4: se conservan las páginas del Taller 2 (Resumen, Cambios de precio, Canasta) y se agregan
Buscador, Emparejamiento y Temas, construidas a partir del texto de los anuncios (texto.py)."""

import streamlit as st

import actualizacion
import construir_objetos
import db

st.set_page_config(page_title="Comparador de precios", layout="wide")


def boton_actualizar():
    """Botón de la barra lateral: scraping por comercio con avance, tolerancia a fallas y resumen."""
    with st.sidebar:
        st.header("Actualización")
        offline = st.toggle("Modo sin conexión (usa raw/)", value=False)
        pulsado = st.button("Actualizar precios", type="primary", use_container_width=True)

    if not pulsado:
        return
    modo = "offline" if offline else "online"
    with st.status("Actualizando precios...", expanded=True) as estado:
        resumen, corrida = actualizacion.actualizar_todo(
            modo=modo, on_progress=lambda c, t: st.write(f"**{c}**: {t}"))
        fallidas = int((resumen["estado"] == "fallida").sum())
        estado.update(label=("Actualización terminada" if not fallidas else
                             f"Terminó con {fallidas} comercio(s) fallido(s)"),
                      state="complete" if not fallidas else "error")

    # Taller 4: los anuncios nuevos entran al buscador, al emparejamiento y a los temas
    with st.spinner("Reconstruyendo las representaciones de texto (buscador, emparejamiento y temas)..."):
        construir_objetos.reconstruir(db.DB_PATH, verbose=False)
    st.cache_data.clear()      # los indicadores y gráficos se recalculan con los datos nuevos
    st.cache_resource.clear()  # el buscador vuelve a leer los objetos de objetos/
    st.subheader(f"Resumen de la actualización ({corrida})")
    st.dataframe(resumen, use_container_width=True, hide_index=True)
    st.caption("Precios en COP, a la fecha y hora de esta consulta. "
               "'No observados' no significa agotado ni retirado.")


boton_actualizar()

pagina = st.navigation([
    st.Page("paginas/resumen.py", title="Resumen", default=True),
    st.Page("paginas/buscador.py", title="Buscador"),
    st.Page("paginas/emparejamiento.py", title="Emparejamiento"),
    st.Page("paginas/temas.py", title="Temas"),
    st.Page("paginas/cambios.py", title="Cambios de precio"),
    st.Page("paginas/canasta.py", title="Canasta"),
])
pagina.run()
