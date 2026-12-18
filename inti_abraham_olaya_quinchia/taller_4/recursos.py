"""recursos.py - Carga única (st.cache_resource) de los objetos de texto precalculados.

La aplicación nunca reconstruye vocabularios ni matrices al buscar: lee los archivos de objetos/ que escribe
construir_objetos.py. Después de «Actualizar precios», app.py reconstruye los objetos y llama a
st.cache_resource.clear() para que esta función vuelva a leerlos.
"""

import os

import streamlit as st

import construir_objetos
import db
import texto


@st.cache_resource(show_spinner="Cargando las representaciones del buscador...")
def buscador():
    if not os.path.exists(os.path.join(construir_objetos.OBJ_DIR, "buscador.joblib")):
        construir_objetos.reconstruir(db.DB_PATH, verbose=False)
    return texto.Buscador(construir_objetos.cargar_objetos(db.DB_PATH))
