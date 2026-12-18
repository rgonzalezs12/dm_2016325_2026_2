"""Buscador local con los mismos modelos que utiliza el informe."""
import pandas as pd
import streamlit as st

from integracion_texto import (
    asignaciones_temas, exigir_modelos, ficha_resultado, grupos_validados,
    guardar_revision, indices_filtrados, mapas, pares_guardados, tabla_resultados,
)
from ui import csv_filtrado, tabla

st.subheader('Buscar productos en lenguaje natural')
st.write('Busca por producto, marca, variante o presentación. Los resultados conservan el nombre de la tienda y el último precio observado.')
modelos = exigir_modelos()
filters = dict(st.session_state['filtros'])
query = st.text_input('¿Qué producto buscas?', placeholder='Por ejemplo: desodorante rexona clinical 48 g', max_chars=240, key='t4_consulta')
cols = st.columns([2, 1])
with cols[0]:
    strategy = st.selectbox('Estrategia de búsqueda', ['tfidf', 'bm25'], format_func=lambda x: {'tfidf': 'TF-IDF · similitud coseno', 'bm25': 'BM25 · frecuencia y longitud'}[x])
with cols[1]:
    k = st.selectbox('Cantidad de resultados', [5, 10, 20], index=1)
topic_names = {x['tema']: x.get('nombre_tema', str(x['tema'])) for x in asignaciones_temas(modelos)}
topics = st.multiselect('Temas descubiertos (opcional)', sorted(topic_names), format_func=topic_names.get)
if not st.checkbox('Limitar a los anuncios presentes en la captura seleccionada', key='limitar_captura_busqueda'):
    filters.pop('ejecucion', None)
st.caption('Por defecto se busca en el histórico completo, con un último precio por anuncio. Se aplican los demás filtros laterales. Para reproducir la evaluación, restablece los filtros y selecciona 5 resultados.')
if not query.strip():
    st.info('Escribe un producto para ver resultados ordenados por relevancia.')
    st.stop()
corrected = modelos['indice'].corregir(query, modelos.get('gazetteer'))
use_original = st.checkbox('Buscar el texto original', value=False, key='t4_original') if corrected.casefold() != query.strip().casefold() else False
searched = query.strip() if use_original else corrected
st.write('**Se buscó**', searched)
if corrected.casefold() != query.strip().casefold():
    st.caption('Corrección sugerida: ' + corrected + '. Puedes activar la opción de texto original para deshacerla.')
indices = indices_filtrados(modelos, filters, topics)
results = modelos['indice'].buscar(searched, estrategia=strategy, k=k, indices=indices)
if not results:
    st.info('No hay resultados relevantes con esa consulta y esos filtros. Prueba otra presentación o amplía los filtros.')
    st.stop()
df = tabla_resultados(results, modelos)
visible = df.drop(columns=['id_anuncio'])
styled = visible.style.format({'puntaje': '{:.4f}', 'precio': '{:,.0f}', 'precio_unitario': '{:,.2f}'}, na_rep='Sin dato')
styled = styled.apply(lambda row: ['background-color: #E2F4EA; font-weight: 600' if row['menor_precio_por_unidad'] else '' for _ in row], axis=1)
st.dataframe(styled, hide_index=True, width='stretch', column_config={
    'url': st.column_config.LinkColumn('Anuncio', display_text='Abrir tienda'),
    'precio': st.column_config.NumberColumn('Último precio (COP)'),
    'precio_unitario': st.column_config.NumberColumn('COP por g / mL / unidad'),
    'menor_precio_por_unidad': st.column_config.CheckboxColumn('Menor precio dentro de su unidad'),
})
st.caption('Verde: menor precio por unidad de contenido entre los resultados mostrados, calculado por separado para g, mL y unidad. La igualdad de unidad no garantiza igualdad de formulación; revisa marca y variante antes de comparar. Los puntajes de TF-IDF y BM25 tienen escalas diferentes.')
st.download_button('Descargar resultados de búsqueda', csv_filtrado(visible), 'resultados_busqueda.csv', 'text/csv')

st.subheader('Equivalentes propuestos y revisión')
rows, attrs = mapas(modelos)
choices = list(df.id_anuncio)
selected = st.selectbox('Selecciona un anuncio', choices,
    format_func=lambda x: rows[x].get('comercio_nombre', rows[x]['comercio']) + ' · ' + rows[x]['nombre_original'])
with st.expander("¿Por qué aparece en esta posición?"):
    hit = next(r for r in results if r["id_anuncio"] == selected)
    aportes = modelos["indice"].explicar(searched, strategy, hit["indice"])
    columnas = st.columns(3)
    columnas[0].metric("Posición", choices.index(selected)+1)
    columnas[1].metric("Puntaje", f"{hit['puntaje']:.5f}")
    columnas[2].metric("Términos coincidentes", f"{sum(e['aporte']>0 for e in aportes)} de {len(aportes)}")
    if strategy == "tfidf":
        st.write("TF-IDF multiplica el peso de cada palabra o bigrama en la consulta por su peso en el anuncio. La suma de esos aportes es el coseno.")
    else:
        st.write("BM25 suma el aporte de cada palabra distinta. Da menos peso a las repeticiones sucesivas y ajusta el resultado por la longitud del anuncio.")
    st.dataframe(pd.DataFrame(aportes).style.format({"peso consulta":"{:.5f}", "peso anuncio":"{:.5f}", "aporte":"{:.5f}"}), hide_index=True, width="stretch")
    st.caption("La columna «anuncios» cuenta el catálogo completo. Un cero indica un término ausente del índice. Una coincidencia parcial puede omitir una condición como «sin aluminio».")
    st.text(modelos["docs"][hit["indice"]])
pairs = [p for p in pares_guardados() if selected in {p['id_anuncio_a'], p['id_anuncio_b']}]
if not pairs:
    st.info('Este anuncio no tiene equivalentes que superen el umbral y las reglas estrictas de atributos.')
else:
    equivalents = []
    for pair in pairs:
        other = pair['id_anuncio_b'] if pair['id_anuncio_a'] == selected else pair['id_anuncio_a']
        if other in rows:
            equivalents.append({'id_equivalente': other, 'puntaje': pair['puntaje'], 'estado': pair['estado'],
                                **ficha_resultado(rows[other], attrs.get(other, {}))})
    tabla(equivalents, 'equivalentes_propuestos')
    st.caption('Una propuesta no es una equivalencia comprobada. Valida únicamente tras contrastar marca, variante, contenido total y unidades del paquete en ambos anuncios.')
    for pair in pairs:
        other = pair['id_anuncio_b'] if pair['id_anuncio_a'] == selected else pair['id_anuncio_a']
        if other not in rows:
            continue
        key = '_'.join(sorted((selected, other)))
        with st.expander('Revisar: ' + rows[other]['nombre_original'] + ' · ' + rows[other].get('comercio_nombre', rows[other]['comercio'])):
            a, b = st.columns(2)
            with a:
                st.write('**Anuncio seleccionado**')
                st.write(rows[selected]['nombre_original'])
                st.json({x: attrs.get(selected, {}).get(x) for x in ['marca', 'contenido_total', 'unidad', 'unidades_empaque', 'variante']})
            with b:
                st.write('**Equivalente propuesto**')
                st.write(rows[other]['nombre_original'])
                st.json({x: attrs.get(other, {}).get(x) for x in ['marca', 'contenido_total', 'unidad', 'unidades_empaque', 'variante']})
            estados = ['propuesta', 'validada', 'rechazada']
            state = st.selectbox('Resultado de tu revisión', estados, index=estados.index(pair['estado']), key='estado_' + key)
            if st.button('Guardar revisión', key='guardar_' + key):
                guardar_revision(selected, other, state)
                st.success('Revisión guardada en SQLite.')
                st.rerun()
    groups = grupos_validados(modelos)
    eligible = {key: value for key, value in groups.items() if selected in value['anuncios']}
    if eligible:
        group = st.selectbox('Grupo validado en los tres comercios', list(eligible), format_func=lambda x: eligible[x]['nombre'] + ' · ' + eligible[x]['presentacion'])
        if st.button('Agregar grupo validado a Mi carrito', type='primary'):
            st.session_state['auto_carrito'] = sorted(set(st.session_state.get('auto_carrito', [])) | {group})
            st.success('Grupo agregado. Abre Mi carrito para indicar la cantidad y comparar los tres comercios.')
    else:
        st.info('Para añadir un producto nuevo al carrito deben estar validados los tres pares entre Colsubsidio, Cafam y La Rebaja.')
