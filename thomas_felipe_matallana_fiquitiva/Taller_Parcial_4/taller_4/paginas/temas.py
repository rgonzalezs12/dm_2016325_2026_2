"""Exploración de los grupos de texto precalculados."""
import pandas as pd
import plotly.express as px
import streamlit as st
from integracion_texto import asignaciones_temas, exigir_modelos, indices_filtrados
from ui import figura, tabla

st.subheader('Temas descubiertos en los anuncios')
st.write('Los grupos se construyen a partir del texto de los anuncios. Las categorías comerciales no intervienen en el ajuste.')
modelos = exigir_modelos()
assign = pd.DataFrame(asignaciones_temas(modelos))
if assign.empty:
    st.info('No hay asignaciones temáticas. Reconstruye los artefactos desde SQLite.')
    st.stop()
filtros = dict(st.session_state['filtros'])
if not st.checkbox('Limitar a los anuncios presentes en la captura seleccionada', key='limitar_captura_temas'):
    filtros.pop('ejecucion', None)
selected = indices_filtrados(modelos, filtros)
data = pd.DataFrame([modelos['rows'][i] for i in selected])
if data.empty:
    st.info('No hay anuncios que cumplan los filtros laterales.')
    st.stop()
data = data.merge(assign[['id_anuncio', 'tema', 'nombre_tema']], on='id_anuncio', how='inner')
columnas = st.columns(4)
columnas[0].metric('Anuncios visibles', len(data))
for columna, (clave, etiqueta) in zip(columnas[1:], [('cafam','Cafam'), ('colsubsidio','Colsubsidio'), ('larebaja','La Rebaja')]):
    columna.metric(etiqueta, int(data.comercio.eq(clave).sum()))
counts = data.groupby(['nombre_tema', 'comercio_nombre']).size().reset_index(name='anuncios')
figura(px.bar(counts, x='nombre_tema', y='anuncios', color='comercio_nombre', barmode='stack', labels={'nombre_tema': 'Tema', 'comercio_nombre': 'Comercio'}), 'Número de anuncios')
prices = data.groupby(['nombre_tema', 'comercio_nombre']).precio.median().reset_index(name='precio_mediano')
figura(px.bar(prices, x='nombre_tema', y='precio_mediano', color='comercio_nombre', barmode='group', labels={'nombre_tema': 'Tema', 'comercio_nombre': 'Comercio'}), 'Precio mediano (COP)')
st.caption('El precio mediano describe los anuncios del grupo; no compara formulaciones ni presentaciones equivalentes. Se usan los últimos precios observados y los filtros laterales.')
topic_names = dict(zip(assign.tema, assign.nombre_tema))
topic = st.selectbox('Explorar un tema', sorted(data.tema.unique().tolist()), format_func=topic_names.get)
sample = data[data.tema == topic].sort_values(['comercio_nombre', 'nombre_original'])
topics = modelos['temas']
grupo = next(g for g in topics['grupos'] if g['tema']==topic)
st.write("**Términos representativos** · " + " · ".join(grupo['terminos'][:8]))
st.caption(f"{len(sample)} anuncios visibles de {grupo['n_anuncios']} en el grupo completo. El modelo se ajustó sobre los títulos de todo el corpus.")
tabla(sample[['comercio_nombre', 'nombre_original', 'subcategoria', 'precio', 'fecha_hora', 'url']].to_dict('records'), 'anuncios_tema')
with st.expander('¿Por qué se eligieron estos grupos?'):
    st.write(f"**K = {topics['k_elegido']}** · {topics['criterio']}")
    st.caption("Una silueta cercana a cero indica solapamiento. El Jaccard medio aumenta cuando las palabras principales tienden a aparecer en los mismos títulos.")
    st.dataframe(pd.DataFrame(topics['seleccion_k']).style.format({"silueta":"{:.4f}", "jaccard_medio":"{:.4f}", "inercia":"{:.2f}"}, na_rep="—"), hide_index=True, width='stretch')
    st.markdown("**Anuncios cercanos al centro del grupo seleccionado**")
    st.dataframe([{'Comercio': e['comercio'], 'Título': e['nombre_original']} for e in grupo['ejemplos']], hide_index=True, width='stretch')
st.subheader('Temas y secciones originales por comercio')
st.caption('Las rutas provienen de las fichas archivadas del mismo anuncio. Se conserva la ruta más larga cuando hay varias. La clasificación del Taller 2 se muestra por separado.')
cross = data.groupby(['comercio_nombre','categoria_original','nombre_tema']).size().unstack(fill_value=0)
st.dataframe(cross, width='stretch')
with st.expander('Ver también la clasificación del Taller 2'):
    tabla(data.groupby(['comercio_nombre','nombre_tema','subcategoria']).size().reset_index(name='anuncios').to_dict('records'), 'cruce_temas_subcategorias')
