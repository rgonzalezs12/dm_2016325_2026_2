"""Reconstrucción local reproducible. No importa ni ejecuta el scraper.

Uso: python build_artifacts.py [--db comparador_precios.sqlite]
Las revisiones humanas se preservan por identidad del anuncio/par/resultado.
"""
from __future__ import annotations
import argparse
import csv
import gzip
import hashlib
import json
import os
from pathlib import Path
import random
import sqlite3
import time
os.environ.setdefault('LOKY_MAX_CPU_COUNT', '2')
from datetime import datetime, timezone
import joblib
import numpy as np
import texto
from legado.capturas import leer

ROOT = Path(__file__).resolve().parent
CONSULTAS = [
    ('literal', 'jabon protex avena', 'Jabón de la marca Protex, variante Avena; cualquier tamaño.'),
    ('abreviatura', 'dte rexona', 'Desodorante o antitranspirante Rexona; dte abrevia desodorante.'),
    ('error', 'desodorante rexnoa', 'Desodorante o antitranspirante Rexona; rexnoa es un error de digitación.'),
    ('presentacion', 'jabon x 3 110 g', 'Paquete de tres jabones, cada barra de 110 g (330 g totales).'),
    ('general', 'talco', 'Talco corporal o para pies dentro de la categoría; excluir desodorante en crema o aerosol.'),
    ('especifica', 'rexona clinical men 48 g', 'Rexona Clinical Men, presentación de 48 g; excluir Women y Sport Strength.'),
    ('fuera_categoria', 'computador portatil', 'Computador portátil. Ningún anuncio de higiene corporal es relevante.'),
    ('fallo', 'desodorante sin aluminio', 'Desodorante que declare explícitamente ausencia de aluminio. Mencionar aluminio como ingrediente no es relevante.'),
]

def _json(path, value):
    path.write_text(json.dumps(value, ensure_ascii=False, indent=2, default=_serializar), encoding='utf-8')

def _serializar(value):
    if isinstance(value, np.generic): return value.item()
    if isinstance(value, np.ndarray): return value.tolist()
    if isinstance(value, (set, tuple)): return list(value)
    if isinstance(value, Path): return str(value)
    raise TypeError(type(value).__name__)

def guardar_csv(path, rows, fields, claves=(), revisar=()):
    """Preserva únicamente anotaciones explícitas que siguen en la muestra actual."""
    anteriores = {}
    if path.exists() and claves:
        with path.open(encoding='utf-8-sig', newline='') as f:
            anteriores = {tuple(r.get(k, '') for k in claves): r for r in csv.DictReader(f)}
    with path.open('w', encoding='utf-8-sig', newline='') as f:
        w = csv.DictWriter(f, fields, extrasaction='ignore'); w.writeheader()
        for row in rows:
            r = dict(row)
            old = anteriores.get(tuple(str(r.get(k, '')) for k in claves), {})
            for k in revisar:
                if old.get(k, '') != '': r[k] = old[k]
            w.writerow(r)

def categorias_archivadas(rows, base_dir, db_path=None):
    """Lectura de evidencia archivada de los mismos anuncios; nunca recolecta.

    Se usa SKU exclusivamente para enlazar la evidencia de clasificación, no como
    entrada del modelo. Las categorías no entran en documentos, ranking o clustering.
    """
    cache, salida, existentes = {}, [], {}
    if db_path:
        with sqlite3.connect(Path(db_path).resolve().as_uri()+'?mode=ro', uri=True) as con:
            con.row_factory=sqlite3.Row
            if con.execute("SELECT 1 FROM sqlite_master WHERE type='table' AND name='categorias_originales_texto'").fetchone():
                existentes={r['id_anuncio']:dict(r) for r in con.execute('SELECT * FROM categorias_originales_texto')}
    for r in rows:
        rel = r.get('archivo_raw', '')
        previa=existentes.get(r['id_anuncio'])
        if previa and previa['archivo_raw']==rel and previa['categoria_original']!='No recuperada':
            salida.append(previa)
            continue
        if rel not in cache:
            path = (base_dir / rel).resolve()
            mapping = {}
            raw = (base_dir / 'raw').resolve()
            archivo = None
            if path.is_relative_to(raw):
                try:
                    archivo = leer(path, raw)
                except FileNotFoundError:
                    pass
            if archivo is not None:
                body = gzip.decompress(archivo)
                meta = json.loads(leer(path.with_suffix('.meta.json'), raw))
                if hashlib.sha256(body).hexdigest() != meta.get('sha256'):
                    raise ValueError(f'Hash de evidencia no coincide: {rel}')
                for product in json.loads(body):
                    categories = product.get('categories') or []
                    # Las rutas completas del comercio se conservan sin reinterpretar.
                    for item in product.get('items', []):
                        mapping[str(item.get('itemId'))] = categories
            cache[rel] = mapping
        cats = cache[rel].get(str(r['sku']), [])
        salida.append({'id_anuncio': r['id_anuncio'], 'comercio': r['comercio'],
                       'categoria_original': max(cats, key=len) if cats else 'No recuperada',
                       'rutas_originales': json.dumps(cats, ensure_ascii=False),
                       'archivo_raw': rel})
    return salida

def _persistir(db_path, rows, docs, attrs, pares, temas, categorias):
    with sqlite3.connect(db_path) as con:
        con.executescript('''
        CREATE TABLE IF NOT EXISTS anuncios_texto(
          id_anuncio TEXT PRIMARY KEY, comercio TEXT NOT NULL, sku TEXT NOT NULL,
          observacion_id INTEGER NOT NULL, texto_procesado TEXT NOT NULL,
          UNIQUE(comercio,sku));
        CREATE TABLE IF NOT EXISTS atributos_texto(
          id_anuncio TEXT PRIMARY KEY, marca TEXT, contenido_total REAL, unidad TEXT,
          unidades_empaque INTEGER, variante TEXT);
        CREATE TABLE IF NOT EXISTS emparejamientos_auto(
          id_anuncio_a TEXT NOT NULL,id_anuncio_b TEXT NOT NULL,puntaje REAL NOT NULL,
          metodo TEXT NOT NULL,estado TEXT NOT NULL DEFAULT 'propuesta'
          CHECK(estado IN ('propuesta','validada','rechazada')),
          PRIMARY KEY(id_anuncio_a,id_anuncio_b));
        CREATE TABLE IF NOT EXISTS revisiones_emparejamiento(
          id_anuncio_a TEXT NOT NULL,id_anuncio_b TEXT NOT NULL,estado TEXT NOT NULL,
          fecha TEXT NOT NULL,PRIMARY KEY(id_anuncio_a,id_anuncio_b));
        CREATE TABLE IF NOT EXISTS temas_texto(
          id_anuncio TEXT PRIMARY KEY,tema INTEGER NOT NULL,nombre_tema TEXT NOT NULL);
        CREATE TABLE IF NOT EXISTS categorias_originales_texto(
          id_anuncio TEXT PRIMARY KEY,comercio TEXT,categoria_original TEXT,
          rutas_originales TEXT,archivo_raw TEXT);
        ''')
        # Archivar decisiones antes de regenerar incluso si el par deja de proponerse.
        con.execute("INSERT OR REPLACE INTO revisiones_emparejamiento SELECT id_anuncio_a,id_anuncio_b,estado,datetime('now') FROM emparejamientos_auto WHERE estado!='propuesta'")
        con.execute("DELETE FROM revisiones_emparejamiento WHERE EXISTS (SELECT 1 FROM emparejamientos_auto p WHERE p.id_anuncio_a=revisiones_emparejamiento.id_anuncio_a AND p.id_anuncio_b=revisiones_emparejamiento.id_anuncio_b AND p.estado='propuesta')")
        estados = {(a,b): s for a,b,s in con.execute('SELECT id_anuncio_a,id_anuncio_b,estado FROM revisiones_emparejamiento')}
        for table in ('anuncios_texto','atributos_texto','emparejamientos_auto','temas_texto','categorias_originales_texto'):
            con.execute(f'DELETE FROM {table}')
        con.executemany('INSERT INTO anuncios_texto VALUES(?,?,?,?,?)', [(r['id_anuncio'],r['comercio'],r['sku'],r['id'],d) for r,d in zip(rows,docs)])
        con.executemany('INSERT INTO atributos_texto VALUES(?,?,?,?,?,?)',[(a['id_anuncio'],a.get('marca'),a.get('contenido_total'),a.get('unidad'),a.get('unidades_empaque'),a.get('variante')) for a in attrs])
        for p in pares: p['estado'] = estados.get((p['id_anuncio_a'],p['id_anuncio_b']), 'propuesta')
        con.executemany('INSERT INTO emparejamientos_auto VALUES(?,?,?,?,?)',[(p['id_anuncio_a'],p['id_anuncio_b'],p['puntaje'],p['metodo'],p['estado']) for p in pares])
        con.executemany('INSERT INTO temas_texto VALUES(?,?,?)',[(r['id_anuncio'],int(r['tema']),r['nombre_tema']) for r in temas['asignaciones']])
        con.executemany('INSERT INTO categorias_originales_texto VALUES(?,?,?,?,?)',[(r['id_anuncio'],r['comercio'],r['categoria_original'],r['rutas_originales'],r['archivo_raw']) for r in categorias])

def _plantillas(out, rows, attrs, indice, pares, candidatos, umbral):
    by_id = {r['id_anuncio']: r for r in rows}
    ar = {r['id_anuncio']: r for r in attrs}
    comparables = [r for r in rows if r.get('producto_comun')]
    otros = [r for r in rows if not r.get('producto_comun')]
    muestra = comparables + random.Random(2026).sample(otros, min(30,len(otros)))
    fields = ['id_anuncio','comercio','nombre_original','presentacion_original','texto_evidencia','es_comparable']
    attributes = ['marca','contenido_total','unidad','unidades_empaque','variante']
    fields += [f'{a}_predicho' for a in attributes] + [f'{a}_real' for a in attributes] + ['revisado','observaciones']
    records=[]
    for r in muestra:
        records.append({**{k:r.get(k) for k in fields if k in r}, 'texto_evidencia':texto.texto_documento(r),
            'es_comparable':int(bool(r.get('producto_comun'))), **{f'{k}_predicho':ar[r['id_anuncio']].get(k) for k in attributes}, 'revisado':0})
    guardar_csv(out/'evaluacion_atributos.csv',records,fields,('id_anuncio',),tuple(f'{a}_real' for a in attributes)+('revisado','observaciones'))
    # Selección estratificada: altos y cercanos al umbral, discrepancias EAN solo para evaluar.
    externos=[p for p in pares if not (by_id[p['id_anuncio_a']].get('producto_comun') or by_id[p['id_anuncio_b']].get('producto_comun'))]
    discrepantes=[]
    for p in externos:
        ea,eb=(texto._ean_referencia(by_id[p['id_anuncio_'+lado]].get('ean')) for lado in 'ab')
        if ea and eb and ea!=eb: discrepantes.append(p)
    elegidos={}
    for subset in (discrepantes[:10], sorted(externos,key=lambda p:p['puntaje'],reverse=True)[:10],sorted(externos,key=lambda p:abs(p['puntaje']-umbral))[:10],externos):
        for p in subset:
            if len(elegidos)>=max(30,min(len(discrepantes),40)): break
            elegidos[(p['id_anuncio_a'],p['id_anuncio_b'])]=p
    cercanos=sorted(externos,key=lambda p:abs(p['puntaje']-umbral))[:10]
    altos=sorted(externos,key=lambda p:p['puntaje'],reverse=True)[:10]
    pf=['id_anuncio_a','id_anuncio_b','comercio_a','comercio_b','nombre_a','nombre_b','texto_a','texto_b','puntaje','estrato','ean_a','ean_b','equivalente','observaciones']
    pr=[]
    for p in elegidos.values():
        a,b=by_id[p['id_anuncio_a']],by_id[p['id_anuncio_b']]
        pr.append({**p,'comercio_a':a['comercio'],'comercio_b':b['comercio'],'nombre_a':a['nombre_original'],'nombre_b':b['nombre_original'],'texto_a':texto.texto_documento(a),'texto_b':texto.texto_documento(b),'ean_a':a.get('ean'),'ean_b':b.get('ean'),'estrato':'discrepancia_ean' if p in discrepantes else ('cercano_umbral' if p in cercanos else 'alto' if p in altos else 'adicional')})
    guardar_csv(out/'evaluacion_pares.csv',pr,pf,('id_anuncio_a','id_anuncio_b'),('equivalente','observaciones'))
    evaluacion,detalles,criterios=[],[],[]
    for case,q,criterion in CONSULTAS:
        corregida=indice.corregir(q, indice.marcas)
        criterios.append({'caso':case,'consulta':q,'consulta_ejecutada':corregida,'criterio_relevancia':criterion})
        for strategy in ('tfidf','bm25'):
            result=indice.buscar(corregida,strategy,5)
            # Siempre cinco posiciones: huecos de recuperación se documentan, relevancia 0.
            for rank in range(1,6):
                hit=result[rank-1] if rank<=len(result) else None
                item={'consulta':q,'estrategia':strategy,'posicion':rank,'id_anuncio':hit['id_anuncio'] if hit else '', 'relevante':'' if hit else 0}
                evaluacion.append(item)
                r=by_id[item['id_anuncio']] if hit else {}
                detalles.append({**item,'caso':case,'consulta_ejecutada':corregida,'criterio_relevancia':criterion,'nombre_original':r.get('nombre_original','SIN RESULTADO'),'comercio':r.get('comercio',''),'puntaje':hit['puntaje'] if hit else 0,'texto_evidencia':texto.texto_documento(r) if r else ''})
    guardar_csv(out/'evaluacion_consultas.csv',evaluacion,['consulta','estrategia','posicion','id_anuncio','relevante'],('consulta','estrategia','posicion','id_anuncio'),('relevante',))
    guardar_csv(out/'resultados_consultas.csv',detalles,['consulta','estrategia','posicion','id_anuncio','caso','consulta_ejecutada','criterio_relevancia','comercio','nombre_original','puntaje','texto_evidencia'])
    guardar_csv(out/'criterios_consultas.csv',criterios,['caso','consulta','consulta_ejecutada','criterio_relevancia'])
    return {'atributos':len(records),'pares':len(pr),'pares_disponibles_fuera_comparables':len(externos),'consultas':len(evaluacion)}

def build(db_path=None, output_dir=None):
    start=time.perf_counter()
    out=Path(output_dir or ROOT).resolve();out.mkdir(parents=True,exist_ok=True)
    path=Path(db_path or out/'comparador_precios.sqlite').resolve()
    artifacts=out/'artifacts';artifacts.mkdir(exist_ok=True)
    rows=texto.cargar_corpus(path)
    if not rows: raise ValueError('No hay anuncios elegibles para construir el corpus.')
    docs,attrs,gazetteer=texto.preparar_corpus(rows)
    indice=texto.IndiceBusqueda(docs,rows=rows)
    indice.marcas=gazetteer
    candidatos=texto.proponer_pares(rows,docs,attrs,umbral=0.0)
    curva=texto.evaluar_emparejamiento(candidatos,rows,[.20,.25,.30,.35,.40,.45,.50,.55,.60,.65,.70,.75,.8,.85,.9])
    umbral=texto.elegir_umbral(curva)
    pares=[p for p in candidatos if p['puntaje']+1e-7>=umbral]
    from threadpoolctl import threadpool_limits
    with threadpool_limits(limits=1):
        temas=texto.temas_corpus(rows,docs)
    categorias=categorias_archivadas(rows,path.parent,path)
    for r,cat in zip(rows,categorias):
        r['categoria_original']=cat['categoria_original']
    _persistir(path,rows,docs,attrs,pares,temas,categorias)
    revision=hashlib.sha256(json.dumps(rows,sort_keys=True,ensure_ascii=False,default=str).encode()).hexdigest()
    bundle={'rows':rows,'docs':docs,'attrs':attrs,'gazetteer':gazetteer,'indice':indice,'temas':temas,'umbral':umbral,'db_path':path.name,'fuente_firma':revision,'version':2}
    joblib.dump(bundle,artifacts/'modelos.tmp',compress=3)
    os.replace(artifacts/'modelos.tmp',artifacts/'modelos.joblib')
    samples=_plantillas(out,rows,attrs,indice,pares,candidatos,umbral)
    tiempos=[]
    for strategy in ('tfidf','bm25'):
        elapsed=[]
        for _ in range(10):
            for _,q,_ in CONSULTAS:
                t=time.perf_counter();corrected=indice.corregir(q,gazetteer);indice.buscar(corrected,strategy,20);elapsed.append(1000*(time.perf_counter()-t))
        tiempos.append({'estrategia':strategy,'consultas_medidas':len(elapsed),'promedio_ms':float(np.mean(elapsed)),'p95_ms':float(np.percentile(elapsed,95))})
    with sqlite3.connect(path) as con:
        integrity=con.execute('PRAGMA integrity_check').fetchone()[0]
        counts=dict(con.execute("SELECT comercio,COUNT(*) FROM observaciones GROUP BY comercio").fetchall())
        total=con.execute('SELECT COUNT(*) FROM observaciones').fetchone()[0]
        excl=con.execute('''SELECT COUNT(*),SUM(excluido),SUM(descartado),SUM(excluido AND descartado),SUM(excluido OR descartado) FROM (SELECT comercio,sku,MAX(incluido=0) excluido,MAX(descartada=1) descartado FROM observaciones GROUP BY comercio,sku)''').fetchone()
    metrics={'fecha_construccion_utc':datetime.now(timezone.utc).isoformat(),'observaciones':total,'observaciones_comercio':counts,
      'anuncios_antes_exclusion':excl[0],'excluidos_categoria':excl[1],'descartados_historicos':excl[2],'interseccion_exclusiones':excl[3],'excluidos_total':excl[4],
      'corpus':texto.estadisticas_corpus(rows,docs),'impacto_vocabulario':texto.impacto_vocabulario(rows),
      'vectores':indice.estadisticas(),'rendimiento':tiempos,'umbral':umbral,'curva_emparejamiento':curva,
      'referencia':texto.referencia_emparejamiento(rows),'pares_candidatos':len(candidatos),'pares_propuestos':len(pares),'muestras':samples,
      'cobertura_atributos':{key:sum(a.get(key) is not None and a.get(key)!='' for a in attrs) for key in ['marca','contenido_total','unidad','unidades_empaque','variante']},
      'temas':temas,'categorias_originales_recuperadas':sum(r['categoria_original']!='No recuperada' for r in categorias),
      'integridad':integrity,'segundos_construccion':time.perf_counter()-start,'fuente_firma':revision}
    # Separar la salida original del modelo de la decisión sobre cada propuesta.
    metrics['grupos_iniciales']=texto.resumir_cobertura_emparejamiento([dict(p,estado='propuesta') for p in pares],rows)
    metrics['grupos_emparejados']=texto.resumir_cobertura_emparejamiento(pares,rows)
    metrics['validacion_producto']=texto.validar_umbral_por_producto(candidatos,rows,[r['umbral'] for r in curva])
    metrics['poda_vocabulario']=indice.diagnostico_frecuencia()
    for nombre, registros in [('validacion_producto', metrics['validacion_producto']['pliegues']),
                                ('poda_vocabulario',metrics['poda_vocabulario']),
                                ('seleccion_k',temas['seleccion_k']), ('impacto_vocabulario',metrics['impacto_vocabulario'])]:
        if registros:
            guardar_csv(artifacts/f'{nombre}.csv',registros,list(registros[0]))
    metrics['curva_ean']=texto.curva_ean(candidatos,rows,[r['umbral'] for r in curva])
    metrics['grupos_validados']=texto.resumir_cobertura_emparejamiento(pares,rows,'validada')
    guardar_csv(artifacts/'curva_ean.csv',metrics['curva_ean'],list(metrics['curva_ean'][0]))
    _json(artifacts/'informe_datos.json',metrics)
    guardar_csv(artifacts/'curva_emparejamiento.csv',curva,list(curva[0]) if curva else ['umbral'])
    guardar_csv(artifacts/'atributos_extraidos.csv',attrs,list(attrs[0]))
    guardar_csv(artifacts/'categorias_originales.csv',categorias,list(categorias[0]))
    guardar_csv(artifacts/'temas.csv',temas['asignaciones'],list(temas['asignaciones'][0]))
    for file in list(artifacts.glob('*')) + list(out.glob('*')):
        if file.is_file() and file.stat().st_size>=100_000_000: raise ValueError(f'Archivo supera 100 MB: {file}')
    print(json.dumps({'anuncios':len(rows),'pares':len(pares),'umbral':umbral,'segundos':round(metrics['segundos_construccion'],2),'integridad':integrity},ensure_ascii=False))
    return metrics

if __name__=='__main__':
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument('--db',type=Path);parser.add_argument('--output',type=Path)
    args=parser.parse_args();build(args.db,args.output)
