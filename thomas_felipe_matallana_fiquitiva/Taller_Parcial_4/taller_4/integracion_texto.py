"""Adaptadores de interfaz y persistencia del Taller 4.

Los algoritmos de texto se importan de texto.py; este módulo solo carga los
artefactos, aplica filtros de presentación y conecta revisiones con la canasta.
"""
from itertools import combinations
from pathlib import Path
import hashlib
import os
import sqlite3

import pandas as pd
import streamlit as st

import db
from identidad import normalizar_marca

ROOT = Path(__file__).resolve().parent


@st.cache_resource(show_spinner=False)
def _leer_artefacto(path, mtime_ns, size):
    import joblib
    # Solo cargar el artefacto local que acompaña a esta entrega, nunca uploads.
    return joblib.load(path)


def obtener_modelos():
    """Carga una vez por versión del archivo; no ajusta modelos por consulta."""
    override = os.environ.get('T4_ARTIFACTS')
    if not override and Path(db.DB).resolve() != (ROOT / 'comparador_precios.sqlite').resolve():
        return None
    path = Path(override) if override else ROOT / 'artifacts' / 'modelos.joblib'
    if path.is_dir():
        path = path / 'modelos.joblib'
    if not path.exists():
        return None
    stat = path.stat()
    return _leer_artefacto(str(path.resolve()), stat.st_mtime_ns, stat.st_size)


def exigir_modelos():
    modelos = obtener_modelos()
    if modelos is None:
        st.info('Primero reconstruye los modelos desde SQLite en Actualizar datos, o ejecuta python build_artifacts.py.')
        st.stop()
    return modelos


def reconstruir_modelos():
    from build_artifacts import build
    result = build(db_path=db.DB, output_dir=ROOT)
    _leer_artefacto.clear()
    st.cache_data.clear()
    return result


def mapas(modelos):
    rows = {r['id_anuncio']: r for r in modelos['rows']}
    attrs = {r['id_anuncio']: r for r in modelos['attrs']}
    return rows, attrs


def asignaciones_temas(modelos):
    temas = modelos.get('temas', {})
    return temas.get('asignaciones', []) if isinstance(temas, dict) else []


def indices_filtrados(modelos, filtros, temas=None):
    """Captura limita presencia; precios/textos son los últimos observados."""
    from texto import normalizar_texto
    rows, attrs = mapas(modelos)
    presentes = None
    if filtros.get('ejecucion'):
        with sqlite3.connect(db.DB) as con:
            presentes = set(con.execute('SELECT comercio,sku FROM observaciones WHERE ejecucion=? AND incluido=1 AND descartada=0', (filtros['ejecucion'],)))
    tema_por_id = {r['id_anuncio']: r.get('tema') for r in asignaciones_temas(modelos)}
    selected = []
    for i, row in enumerate(modelos['rows']):
        a = attrs.get(row['id_anuncio'], {})
        if presentes is not None and (row['comercio'], row['sku']) not in presentes:
            continue
        if filtros.get('comercio') is not None and row['comercio'] not in filtros['comercio']:
            continue
        if filtros.get('subcategoria') and row.get('subcategoria') not in filtros['subcategoria']:
            continue
        if filtros.get('marca') and normalizar_marca(a.get('marca') or '') not in {normalizar_marca(x) for x in filtros['marca']}:
            continue
        if filtros.get('productos') and row.get('producto_comun') not in filtros['productos']:
            continue
        if filtros.get('comparable') and not row.get('producto_comun'):
            continue
        if filtros.get('disponibilidad') and row.get('disponibilidad') not in filtros['disponibilidad']:
            continue
        if filtros.get('promocion') and row.get('promocion') != 1:
            continue
        precio = row.get('precio')
        if filtros.get('min_precio') is not None and (precio is None or precio < filtros['min_precio']):
            continue
        if filtros.get('max_precio') is not None and (precio is None or precio > filtros['max_precio']):
            continue
        if filtros.get('desde') and row['fecha_hora'][:10] < str(filtros['desde']):
            continue
        if filtros.get('hasta') and row['fecha_hora'][:10] > str(filtros['hasta']):
            continue
        if filtros.get('busqueda') and normalizar_texto(filtros['busqueda']) not in normalizar_texto(modelos['docs'][i]):
            continue
        if temas and tema_por_id.get(row['id_anuncio']) not in temas:
            continue
        selected.append(i)
    return selected


def presentacion(atributos):
    valor = atributos.get('contenido_total')
    unidad = atributos.get('unidad')
    n = atributos.get('unidades_empaque')
    if valor is None or not unidad:
        return 'Sin contenido verificable'
    texto = f'{valor:g} {unidad}'
    if n:
        texto += f' · {int(n)} unidad(es) por paquete'
    return texto


def ficha_resultado(row, atributos):
    total = atributos.get('contenido_total')
    precio = row.get('precio')
    return {
        'comercio': row.get('comercio_nombre', row['comercio']),
        'nombre': row['nombre_original'],
        'marca': atributos.get('marca'),
        'presentacion_extraida': presentacion(atributos),
        'variante': atributos.get('variante'),
        'precio': precio,
        'fecha': row.get('fecha_hora'),
        'precio_unitario': precio / total if precio is not None and total and total > 0 else None,
        'unidad': atributos.get('unidad'),
        'disponibilidad': row.get('disponibilidad'),
        'url': row.get('url'),
    }


def tabla_resultados(resultados, modelos):
    rows, attrs = mapas(modelos)
    records = []
    for position, result in enumerate(resultados, 1):
        identifier = result['id_anuncio']
        records.append({'posicion': position, 'puntaje': result['puntaje'], 'id_anuncio': identifier,
                        **ficha_resultado(rows[identifier], attrs.get(identifier, {}))})
    df = pd.DataFrame(records)
    if not df.empty:
        df['menor_precio_por_unidad'] = False
        for _, block in df.dropna(subset=['precio_unitario', 'unidad']).groupby('unidad'):
            df.loc[block.index, 'menor_precio_por_unidad'] = block.precio_unitario.eq(block.precio_unitario.min())
    return df


def pares_guardados():
    with sqlite3.connect(db.DB) as con:
        con.row_factory = sqlite3.Row
        if not con.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='emparejamientos_auto'").fetchone():
            return []
        return [dict(r) for r in con.execute('SELECT id_anuncio_a,id_anuncio_b,puntaje,metodo,estado FROM emparejamientos_auto')]


def guardar_revision(a, b, estado):
    if estado not in {'propuesta', 'validada', 'rechazada'}:
        raise ValueError('Estado de revisión no válido')
    with sqlite3.connect(db.DB) as con:
        changed = con.execute('UPDATE emparejamientos_auto SET estado=? WHERE (id_anuncio_a=? AND id_anuncio_b=?) OR (id_anuncio_a=? AND id_anuncio_b=?)', (estado, a, b, b, a)).rowcount
        if changed != 1:
            raise ValueError('No se encontró exactamente un par para guardar la revisión')
    st.cache_data.clear()


def grupos_validados(modelos):
    """Triángulos completos: una oferta por tienda y las tres aristas validadas.

    No basta la transitividad A-B y B-C. Se exige validación explícita A-C.
    Los ocho productos manuales ya cubiertos se conservan en su flujo original.
    """
    rows, attrs = mapas(modelos)
    edge = {tuple(sorted((p['id_anuncio_a'], p['id_anuncio_b']))): p for p in pares_guardados() if p['estado'] == 'validada'}
    neighbors = {}
    for a, b in edge:
        if a in rows and b in rows:
            neighbors.setdefault(a, set()).add(b)
            neighbors.setdefault(b, set()).add(a)
    required = {r['comercio'] for r in modelos['rows']}
    found = {}
    for a in sorted(neighbors):
        for b, c in combinations(sorted(neighbors[a]), 2):
            ids = tuple(sorted((a, b, c)))
            if len(set(ids)) != 3 or tuple(sorted((b, c))) not in edge:
                continue
            offers = [rows[x] for x in ids]
            if {r['comercio'] for r in offers} != required or len(required) != 3:
                continue
            common = {r.get('producto_comun') for r in offers}
            if len(common) == 1 and None not in common and '' not in common:
                continue
            key = 'auto_' + hashlib.sha256('|'.join(ids).encode()).hexdigest()[:14]
            aa = attrs.get(ids[0], {})
            found[key] = {'id': key, 'nombre': offers[0]['nombre_original'], 'marca': aa.get('marca'),
                          'presentacion': presentacion(aa), 'anuncios': ids,
                          'puntaje_minimo': min(edge[tuple(sorted(pair))]['puntaje'] for pair in combinations(ids, 2))}
    return found


def canasta_ampliada(run, cantidades, modelos, grupos=None):
    """Agrega ofertas revisadas al cálculo original sin modificar sus tablas."""
    if any(not isinstance(q, int) or not 1 <= q <= 100 for q in cantidades.values()):
        raise ValueError('Las cantidades deben ser enteros entre 1 y 100')
    manual = {p: q for p, q in cantidades.items() if not p.startswith('auto_')}
    automaticas = {p: q for p, q in cantidades.items() if p.startswith('auto_')}
    result = db.canasta(run, manual)
    if not automaticas:
        return result
    grupos = grupos if grupos is not None else grupos_validados(modelos)
    if set(automaticas) - set(grupos):
        raise ValueError('La canasta contiene un grupo que ya no está validado en las tres tiendas')
    rows, _ = mapas(modelos)
    stores = db.consultar('SELECT id,nombre FROM comercios ORDER BY id')
    if manual:
        totals = {r['comercio']: dict(r) for r in result['tiendas']}
    else:
        totals = {s['id']: {'comercio': s['id'], 'nombre': s['nombre'], 'cubiertos': 0, 'requeridos': 0, 'total': 0., 'faltantes': None} for s in stores}
    divisions = list(result['division'])
    for key, qty in automaticas.items():
        group = grupos[key]
        offers = {}
        for identifier in group['anuncios']:
            r = rows[identifier]
            found = db.consultar("SELECT precio FROM v_catalogo WHERE ejecucion=? AND comercio=? AND sku=? AND disponibilidad='disponible' ORDER BY fecha_hora DESC,id DESC LIMIT 1", (run, r['comercio'], r['sku']))
            if found:
                offers[r['comercio']] = found[0]['precio']
        for store in stores:
            t = totals[store['id']]
            t['requeridos'] += 1
            if store['id'] in offers:
                t['cubiertos'] += 1
                if t['total'] is not None:
                    t['total'] += qty * offers[store['id']]
            else:
                t['total'] = None
                t['faltantes'] = '; '.join(x for x in [t.get('faltantes'), group['nombre']] if x)
        minimum = min(offers.values(), default=None)
        divisions.append({'producto_comun': key, 'nombre': group['nombre'], 'cantidad': qty,
                          'precio_minimo': minimum, 'subtotal': minimum * qty if minimum is not None else None,
                          'tiendas': ', '.join(s['nombre'] for s in stores if minimum is not None and offers.get(s['id']) == minimum)})
    return {'tiendas': sorted(totals.values(), key=lambda r: (r['total'] is None, r['total'] or 0)),
            'division': divisions,
            'total_dividido': sum(r['subtotal'] for r in divisions) if divisions and all(r['subtotal'] is not None for r in divisions) else None}
