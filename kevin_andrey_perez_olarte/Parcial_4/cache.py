"""cache.py - Caché de resultados repetidos (st.cache_data) sobre las funciones de db.py.
`invalidar()` se llama al terminar una actualización para que indicadores, gráficos y tablas se recalculen."""
import streamlit as st

import db
import construir_objetos
import texto


def _c(fn):
    return st.cache_data(show_spinner=False, max_entries=256)(fn)


ejecuciones = _c(db.ejecuciones)
ejecuciones_detalle = _c(db.ejecuciones_detalle)
comercios = _c(db.comercios)
opciones_filtros = _c(db.opciones_filtros)
productos_por_comercio = _c(db.productos_por_comercio)
pct_promocion = _c(db.pct_promocion)
mediana_por_subcategoria = _c(db.mediana_por_subcategoria)
brechas = _c(db.brechas)
ahorro_maximo = _c(db.ahorro_maximo)
tabla_productos = _c(db.tabla_productos)
distribucion_precios = _c(db.distribucion_precios)
productos_comparables = _c(db.productos_comparables)
serie_precio = _c(db.serie_precio)
unidades_comparables = _c(db.unidades_comparables)
precio_unitario_comparables = _c(db.precio_unitario_comparables)
comparar_ejecuciones = _c(db.comparar_ejecuciones)
resumen_cambios = _c(db.resumen_cambios)
resumen_ejecucion = _c(db.resumen_ejecucion)
precios_canasta = _c(db.precios_canasta)
disponibilidad_resumen = _c(db.disponibilidad_resumen)
rechazadas = _c(db.rechazadas)
correcciones = _c(db.correcciones)
raw_claves = _c(db.raw_claves)
anuncios_permitidos = _c(db.anuncios_permitidos)
anuncios_con_precio = _c(db.anuncios_con_precio)
pares_de_anuncio = _c(db.pares_de_anuncio)
grupos_canasta = _c(db.grupos_canasta)
temas = _c(db.temas)
temas_de_anuncios = _c(db.temas_de_anuncios)
atributos_texto = _c(db.atributos_texto)
info_objetos = _c(db.info_objetos)


@st.cache_resource(show_spinner="Cargando el índice de búsqueda…")
def indice_busqueda(huella: str = ""):
    """Índice TF-IDF/BM25/LSA precalculado (objetos/indice.joblib). `huella` fuerza la recarga cuando se reconstruye."""
    return construir_objetos.cargar_indice()


def invalidar() -> None:
    st.cache_data.clear()
    st.cache_resource.clear()
