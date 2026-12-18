"""app.py - Punto de entrada de la aplicación (Streamlit multipágina).  Ejecutar:  streamlit run app.py"""
import streamlit as st

st.set_page_config(page_title="Comparador de precios · Analgésicos", page_icon="💊", layout="wide")

paginas = st.navigation([
    st.Page("paginas/resumen.py", title="Resumen y filtros", icon="📊", default=True),
    st.Page("paginas/cambios.py", title="Cambios de precio", icon="📈"),
    st.Page("paginas/buscador.py", title="Buscador", icon="🔍"),
    st.Page("paginas/equivalentes.py", title="Equivalentes", icon="🔗"),
    st.Page("paginas/temas.py", title="Temas", icon="🧩"),
    st.Page("paginas/canasta.py", title="Canasta", icon="🛒"),
    st.Page("paginas/actualizar.py", title="Actualizar datos", icon="🔄"),
    st.Page("paginas/datos.py", title="Origen y calidad de los datos", icon="🔎"),
])
paginas.run()
